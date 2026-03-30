"""
audio_engine.py v6 — Gapless via sounddevice stream

sounddevice opent één continue audio stream naar de hardware.
Een callback levert samples op aanvraag (~5ms intervallen).
De loop wisselt tussen twee pre-rendered bars via een atomic swap.
Geen afplay, geen subprocess, geen startup gap.

Fallback: als sounddevice niet beschikbaar is, afplay ping-pong.
"""

import os, wave, subprocess, threading, time, tempfile, queue
import numpy as np

SR         = 44100
_CHANNELS  = 2
_SAMPWIDTH = 2

# ── Fallback slots (afplay) ───────────────────────────────────
_SLOT = [
    os.path.join(tempfile.gettempdir(), 'gbox_A.wav'),
    os.path.join(tempfile.gettempdir(), 'gbox_B.wav'),
]


def write_wav_file(audio: np.ndarray, path: str, sr: int = SR):
    """float32 stereo (N,2) → 16-bit WAV with triangular dither."""
    scale   = 32767.0
    dither  = (np.random.triangular(-1, 0, 1, audio.shape) / scale).astype(np.float32)
    i16 = np.clip((audio + dither) * scale, -32768, 32767).astype(np.int16)
    with wave.open(path, 'wb') as wf:
        wf.setnchannels(_CHANNELS)
        wf.setsampwidth(_SAMPWIDTH)
        wf.setframerate(sr)
        wf.writeframes(np.ascontiguousarray(i16).tobytes())


# ══════════════════════════════════════════════════════════════
#  sounddevice-based gapless player (preferred)
# ══════════════════════════════════════════════════════════════

class GaplessPlayer:
    """
    Streams audio continuously via sounddevice callback.
    Bar swaps are sample-accurate — zero gap guaranteed.

    Usage:
        player = GaplessPlayer()
        player.start()
        player.push(bar_audio)   # queue next bar
        player.stop()
    """

    def __init__(self):
        self._buf       = None        # current playback buffer (float32 N×2)
        self._pos       = 0           # read position in _buf
        self._next      = None        # next bar (swapped in atomically)
        self._lock      = threading.Lock()
        self._stream    = None
        self._running   = False
        self.error      = None
        self._sd        = None        # sounddevice module
        self._fallback  = None        # FallbackPlayer if sd not available
        self._q         = queue.Queue(maxsize=4)  # for push() before start

    def start(self) -> bool:
        try:
            import sounddevice as sd
            self._sd = sd
            self._running = True
            self._stream = sd.OutputStream(
                samplerate=SR,
                channels=_CHANNELS,
                dtype='float32',
                blocksize=512,           # ~12ms — smaller = lower latency
                latency='low',
                callback=self._callback,
                finished_callback=self._on_finish,
            )
            self._stream.start()
            # Drain queued pushes from before start
            while not self._q.empty():
                try:
                    audio = self._q.get_nowait()
                    if audio is not None:
                        with self._lock:
                            if self._buf is None:
                                self._buf = audio.astype(np.float32)
                                self._pos = 0
                            else:
                                self._next = audio.astype(np.float32)
                except: pass
            return True
        except Exception as e:
            # sounddevice not available — use afplay fallback
            self._fallback = _AfplayPlayer()
            self._fallback.start()
            # drain any queued pushes
            while not self._q.empty():
                try:
                    audio = self._q.get_nowait()
                    self._fallback.push(audio)
                except: pass
            return True

    def push(self, audio: np.ndarray):
        """Queue the next bar. Thread-safe."""
        if self._fallback:
            self._fallback.push(audio)
            return
        if not self._running:
            try: self._q.put_nowait(audio)
            except: pass
            return
        with self._lock:
            if self._buf is None:
                # First push: start playing immediately
                self._buf = audio.astype(np.float32)
                self._pos = 0
            else:
                # Queue as next bar — will be swapped in seamlessly
                self._next = audio.astype(np.float32)

    def stop(self):
        if self._fallback:
            self._fallback.stop()
            return
        self._running = False
        if self._stream:
            try:
                self._stream.stop()
                self._stream.close()
            except: pass
            self._stream = None

    @property
    def ok(self) -> bool:
        if self._fallback:
            return self._fallback.ok
        return self._running and self.error is None

    # ── sounddevice callback (called from audio thread, ~every 23ms) ──

    def _callback(self, outdata, frames, time_info, status):
        """
        Fill outdata with `frames` samples from _buf.
        When _buf is exhausted, swap in _next seamlessly.
        """
        # status.input_underflow etc — ignore, just fill with zeros if needed
        if not self._running or self._buf is None:
            outdata[:] = 0
            return

        with self._lock:
            buf = self._buf
            pos = self._pos
            written = 0

            while written < frames:
                remaining_in_buf = len(buf) - pos
                needed           = frames - written

                if remaining_in_buf <= 0:
                    # Current bar exhausted — swap to next
                    if self._next is not None:
                        self._buf = self._next
                        self._next = None
                        buf = self._buf
                        pos = 0
                        remaining_in_buf = len(buf)
                    else:
                        # No next bar ready — repeat last sample (tiny click prevention)
                        outdata[written:] = buf[-1] if len(buf) > 0 else 0
                        written = frames
                        break

                take = min(remaining_in_buf, needed)
                outdata[written:written+take] = buf[pos:pos+take]
                pos     += take
                written += take

            self._pos = pos

    def _on_finish(self):
        pass


# ══════════════════════════════════════════════════════════════
#  afplay fallback (macOS only, used if sounddevice missing)
# ══════════════════════════════════════════════════════════════

def _play_cmd(path: str) -> list:
    import sys, shutil
    if sys.platform == "darwin":
        return ["afplay", path]
    elif sys.platform == "win32":
        return ["powershell", "-c",
                f"(New-Object Media.SoundPlayer '{path}').PlaySync()"]
    else:
        for cmd in ["aplay", "paplay"]:
            if shutil.which(cmd):
                return [cmd, path]
        return ["aplay", path]

def _afplay(path):
    return subprocess.Popen(_play_cmd(path),
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def _kill(proc):
    if proc and proc.poll() is None:
        proc.terminate()
        try: proc.wait(timeout=0.5)
        except: proc.kill()

stop_proc = _kill


class _AfplayPlayer:
    """
    Fallback ping-pong afplay player.
    Writes a 4-bar WAV and starts next afplay with measured lead time.
    """

    def __init__(self):
        self._q       = queue.Queue(maxsize=8)
        self._thread  = None
        self._running = False
        self.error    = None
        self.lead_s   = 0.08
        self.ok       = True

    def start(self):
        # Measure latency
        def _cal():
            path = os.path.join(tempfile.gettempdir(), 'gbox_lat.wav')
            sil  = np.zeros((2205, 2), dtype=np.float32)
            write_wav_file(sil, path)
            t0 = time.perf_counter()
            p  = _afplay(path)
            time.sleep(0.05)
            _kill(p)
            self.lead_s = max(0.05, min(time.perf_counter()-t0+0.02, 0.18))
            try: os.unlink(path)
            except: pass
        threading.Thread(target=_cal, daemon=True).start()

        self._running = True
        self._thread  = threading.Thread(target=self._worker, daemon=True)
        self._thread.start()

    def push(self, audio):
        if not self._running: return
        try: self._q.put(audio, timeout=4.0)
        except queue.Full: pass

    def stop(self):
        self._running = False
        try: self._q.put_nowait(None)
        except: pass
        if self._thread:
            self._thread.join(timeout=2.0)

    def _worker(self):
        slot    = 0
        proc    = None
        bar_end = 0.0
        bars    = []           # rolling buffer of last 4 bars

        while self._running:
            try:
                audio = self._q.get(timeout=0.5)
            except queue.Empty:
                continue
            if audio is None:
                break

            bar_dur = audio.shape[0] / SR
            bars.append(audio)
            if len(bars) > 4: bars.pop(0)

            # Write 4 bars (or however many we have) as one long file
            combined = np.concatenate(bars, axis=0)
            path = _SLOT[slot]
            try:
                write_wav_file(combined, path)
            except Exception as e:
                self.error = str(e); break

            # Start new afplay lead_s before current bar_end
            wait_til = bar_end - self.lead_s
            now      = time.perf_counter()
            if wait_til > now:
                time.sleep(wait_til - now)

            try: new_proc = _afplay(path)
            except Exception as e: self.error=str(e); break

            _kill(proc)
            proc    = new_proc
            # bar_end advances by one bar
            bar_end = max(bar_end, time.perf_counter()) + bar_dur
            slot    = 1 - slot
            self._q.task_done()

        _kill(proc)
        self._running = False
