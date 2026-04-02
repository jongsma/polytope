"""app_shell.py — Main application coordinator for Groovy Box.

Owns Pattern, GaplessPlayer, and all interaction/playback/save logic.
Delegates UI building to TransportBar, SeqGrid, EditorPanel, and Sidebar.
"""

import copy
import os
import random
import threading
import time
from datetime import datetime
from tkinter import filedialog, messagebox

import customtkinter as ctk
import numpy as np
import tkinter as tk

import synths
from gui import theme
from gui.theme import C, ROW_FX, ROW_VEL
from sequencer import (
    Pattern,
    STEPS,
    TRACKS,
    GROOVE_STYLES,
    SR,
    BASS_NOTES,
    BASS_NOTE_NAMES,
    DELAY_PARAM_RANGES,
    DEFAULT_DENSITIES,
    EUCLIDEAN_DEFAULTS,
    random_pattern,
    euclidean_pattern,
    render_pattern,
)
from audio_engine import GaplessPlayer, write_wav_file
from gui.save_menu import (
    SaveMenu,
    build_drum_midi_events,
    build_bass_midi_events,
    _write_midi,
)
from gui.transport_bar import TransportBar
from gui.seq_grid import SeqGrid
from gui.editor_panel import EditorPanel
from gui.sidebar import Sidebar


class GroovyBoxApp:
    def __init__(self, root):
        theme.init_fonts()
        self.root = root
        self.root.title("GROOVY BOX")
        self.root.geometry("1300x880")
        self.root.minsize(1080, 760)
        self.root.configure(fg_color=C["bg"])

        self.pattern = Pattern()
        self.pattern.randomize()
        self.bpm = tk.DoubleVar(value=120.0)
        self.groove_v = tk.StringVar(value="Swing 65%")
        self.pat_sty = tk.StringVar(value="random")
        self.sel_track = tk.StringVar(value="kick")
        self.active_tab = tk.StringVar(value="SOUND")

        self.gains = {t: tk.DoubleVar(value=1.0) for t in TRACKS}
        self.mutes = {t: tk.BooleanVar(value=False) for t in TRACKS}

        self._stop_evt = threading.Event()
        self._playing = False
        self._player = None
        self._cache = [None, None]
        self._dirty = True

        self._build_ui()
        threading.Thread(target=self._bg_render, daemon=True).start()

    # ==================================================================
    #  UI BUILD
    # ==================================================================

    def _build_ui(self):
        # Title bar
        tb = tk.Frame(self.root, bg="#101010", height=62)
        tb.pack(fill="x")
        tb.pack_propagate(False)
        self._transport = TransportBar(
            tb,
            bpm_var=self.bpm,
            groove_var=self.groove_v,
            pat_sty_var=self.pat_sty,
            on_play_toggle=self._toggle_play,
            on_randomize=self._randomize,
            on_bpm_change=self._on_bpm,
            on_groove_change=self._on_groove,
        )

        # Sequencer — full width
        sf = tk.Frame(self.root, bg="#101010")
        sf.pack(fill="x")
        self._seq_grid = SeqGrid(
            sf,
            pattern=self.pattern,
            on_toggle=self._toggle,
            on_open_editor=self._open_editor,
            on_dirty=self._dirty_set,
            on_fx_change=self._on_fx_change,
        )

        # Bottom
        outer = ctk.CTkFrame(self.root, fg_color=C["bg"])
        outer.pack(fill="both", expand=True, padx=8, pady=(4, 0))
        bot = ctk.CTkFrame(outer, fg_color=C["bg"])
        bot.pack(fill="both", expand=True)

        ed_outer = ctk.CTkFrame(bot, fg_color=C["panel"], corner_radius=6)
        ed_outer.pack(side="left", fill="both", expand=True, padx=(0, 4))
        sidebar_frame = ctk.CTkFrame(
            bot, fg_color=C["panel"], corner_radius=6, width=222
        )
        sidebar_frame.pack(side="right", fill="y")
        sidebar_frame.pack_propagate(False)

        self._editor = EditorPanel(
            ed_outer,
            pattern=self.pattern,
            sel_track_var=self.sel_track,
            active_tab_var=self.active_tab,
            gains=self.gains,
            mutes=self.mutes,
            on_dirty=self._dirty_set,
            on_piano_dirty=self._on_piano_dirty,
        )
        self._editor.pack(fill="both", expand=True)

        self._sidebar = Sidebar(
            sidebar_frame,
            on_save=self._open_save_menu,
            on_clear=self._clear,
        )

    # ==================================================================
    #  Interactions
    # ==================================================================

    def _toggle(self, track, step):
        self.pattern.steps[track][step] = not self.pattern.steps[track][step]
        self._seq_grid.seq_rows[track].refresh()
        if self._editor.matrix and track == self.sel_track.get():
            self._editor.matrix.refresh()
        if track == "bass" and self.active_tab.get() == "PITCH":
            self._editor.refresh_pitch_grid()
        if self._seq_grid._inline_open.get(track) == ROW_VEL:
            self._seq_grid.draw_vel_bars(track)
        self._dirty_set()

    def _open_editor(self, track):
        prev = self.sel_track.get()
        self.sel_track.set(track)
        if self._editor.matrix:
            self._editor.matrix.set_track(track)
        if prev != track:
            self._seq_grid.seq_rows[prev].set_selected(False)
        self._seq_grid.seq_rows[track].set_selected(True)
        if track == "bass":
            self._editor.switch_tab("PITCH")
        else:
            self._editor.switch_tab("SOUND")
            self._editor.refresh_sound_editor(track)

    def _on_fx_change(self, store, track, key, val, lbl):
        val = float(val)
        lbl.configure(text=f"{val:.2f}")
        if store == "rev":
            self.pattern.reverb[key] = val
            if key in self._editor.r_sliders:
                self._editor.r_sliders[key].set(val)
        elif store == "dly":
            self.pattern.delay[key] = val
            if key in self._editor.d_sliders:
                self._editor.d_sliders[key].set(val)
        else:
            self.pattern.gains[track] = val
        self._dirty_set()

    def _on_piano_dirty(self):
        """Called when PianoGrid changes a note."""
        self._dirty_set()
        if "bass" in self._seq_grid.seq_rows:
            self._seq_grid.seq_rows["bass"].refresh()

    def _on_bpm(self, val):
        self._dirty_set()

    def _on_groove(self, val):
        self.pattern.groove_offsets = list(GROOVE_STYLES.get(val, [0.0] * STEPS))
        self._dirty_set()

    def _dirty_set(self):
        self._dirty = True

    def _randomize(self):
        self.pattern.randomize(style=self.pat_sty.get(), groove=self.groove_v.get())
        for sc in self._seq_grid.seq_rows.values():
            sc.refresh()
        if self._editor.matrix:
            self._editor.matrix.refresh()
        tab = self.active_tab.get()
        if tab == "SOUND":
            self._editor.refresh_sound_editor(self.sel_track.get())
        elif tab == "PITCH":
            self._editor.refresh_pitch_grid()
        for t in TRACKS:
            if self._seq_grid._inline_open.get(t) == ROW_VEL:
                self.root.after(
                    50, lambda tr=t: self._seq_grid.draw_vel_bars(tr)
                )
        self._dirty_set()

    def _clear(self):
        for t in TRACKS:
            self.pattern.steps[t] = [False] * STEPS
        for sc in self._seq_grid.seq_rows.values():
            sc.refresh()
        if self.active_tab.get() == "PITCH":
            self._editor.refresh_pitch_grid()
        for t in TRACKS:
            if self._seq_grid._inline_open.get(t) == ROW_VEL:
                self._seq_grid.draw_vel_bars(t)
        self._dirty_set()

    def _get_gains(self):
        return {
            t: 0.0 if self.mutes[t].get() else self.gains[t].get() for t in TRACKS
        }

    def _rand_track(self, track):
        if self.pat_sty.get() == "euclidean":
            p, s = EUCLIDEAN_DEFAULTS[track]
            self.pattern.steps[track] = euclidean_pattern(p, s)
        else:
            d = float(
                np.clip(
                    DEFAULT_DENSITIES[track] + np.random.uniform(-0.15, 0.15),
                    0.05,
                    0.95,
                )
            )
            self.pattern.steps[track] = random_pattern(d)
        self.pattern.velocities[track] = [
            float(np.clip(np.random.normal(0.8, 0.15), 0.3, 1.0))
            for _ in range(STEPS)
        ]
        if track == "bass":
            self.pattern._rand_bass()
            if self.active_tab.get() == "PITCH":
                self._editor.refresh_pitch_grid()
        self._seq_grid.seq_rows[track].refresh()
        if self._seq_grid._inline_open.get(track) == ROW_VEL:
            self._seq_grid.draw_vel_bars(track)
        self._dirty_set()

    def _on_reverb(self, param, val, lbl):
        self.pattern.reverb[param] = float(val)
        lbl.configure(text=f"{float(val):.2f}")
        track = param.replace("_wet", "")
        if f"rev_{track}" in self._seq_grid.fx_sliders:
            self._seq_grid.fx_sliders[f"rev_{track}"].set(float(val))
        self._dirty_set()

    def _on_delay_param(self, param, val, lbl):
        self.pattern.delay[param] = float(val)
        lbl.configure(text=f"{float(val):.2f}")
        self._dirty_set()

    def _on_delay_send(self, key, val, lbl):
        self.pattern.delay[key] = float(val)
        lbl.configure(text=f"{float(val):.2f}")
        track = key.replace("_send", "")
        if f"dly_{track}" in self._seq_grid.fx_sliders:
            self._seq_grid.fx_sliders[f"dly_{track}"].set(float(val))
        self._dirty_set()

    def _rand_sound(self):
        track = self.sel_track.get()
        self.pattern.randomize_sound(track)
        self._editor.refresh_sound_editor(track)
        self._dirty_set()

    def _rand_pitch(self):
        self.pattern.randomize_bass_pitch()
        self._editor.refresh_pitch_grid()
        self._dirty_set()

    def _rand_groove(self):
        chosen = random.choice(list(GROOVE_STYLES.keys()))
        self.groove_v.set(chosen)
        self._on_groove(chosen)

    def _rand_reverb(self):
        self.pattern.randomize_reverb()
        for p, sl in self._editor.r_sliders.items():
            v = self.pattern.reverb[p]
            sl.set(v)
            self._editor.r_vlbls[p].configure(text=f"{v:.2f}")
        self._dirty_set()

    def _rand_delay(self):
        for param, (lo, hi) in DELAY_PARAM_RANGES.items():
            self.pattern.delay[param] = float(np.random.uniform(lo, hi))
        for track in TRACKS:
            self.pattern.delay[f"{track}_send"] = float(
                np.random.uniform(0.0, 0.4)
            )
        for k, sl in self._editor.d_sliders.items():
            v = self.pattern.delay.get(k, 0.0)
            sl.set(v)
            self._editor.d_vlbls[k].configure(text=f"{v:.2f}")
        self._dirty_set()

    def _cycle_bass_note(self, step):
        cur = self.pattern.bass_notes[step]
        idx = (BASS_NOTE_NAMES.index(cur) + 1) % len(BASS_NOTE_NAMES)
        self.pattern.bass_notes[step] = BASS_NOTE_NAMES[idx]
        self._editor.refresh_pitch_grid()
        self._dirty_set()

    def _set_all_octave(self, oct_str):
        notes = [n for n in BASS_NOTE_NAMES if n.endswith(oct_str)]
        if not notes:
            return
        for i in range(STEPS):
            root = self.pattern.bass_notes[i][:-1]
            self.pattern.bass_notes[i] = next(
                (n for n in notes if n.startswith(root)), notes[0]
            )
        self._editor.refresh_pitch_grid()
        self._dirty_set()

    def _adj_bpm(self, d):
        v = float(np.clip(self.bpm.get() + d, 60, 200))
        self.bpm.set(v)
        self._on_bpm(v)

    # ==================================================================
    #  Playback
    # ==================================================================

    def _render_now(self):
        return render_pattern(
            self.pattern, bpm=self.bpm.get(), track_gains=self._get_gains()
        )

    def _toggle_play(self):
        if self._playing:
            self._stop()
        else:
            self._play()

    def _play(self):
        self._playing = True
        self._stop_evt.clear()
        self._transport.set_playing(True)
        threading.Thread(target=self._loop, daemon=True).start()

    def _stop(self):
        self._stop_evt.set()
        self._playing = False
        player = getattr(self, "_player", None)
        if player:
            player.stop()
            self._player = None
        self._transport.set_playing(False)
        self.root.after(80, lambda: self._seq_grid.draw_pos(-1))
        self.root.after(
            80,
            lambda: [
                sc.set_step(-1) for sc in self._seq_grid.seq_rows.values()
            ],
        )
        self.root.after(
            0, lambda: self._transport.status_label.configure(text="")
        )

    def _loop(self):
        """
        Gapless loop. Render runs in a separate continuous thread.
        The loop only pushes bars -- never waits for render.
        Parameter changes are picked up within 1 bar (no gap, no stop).
        """
        self._next_bar = None
        self._last_save_dir = None
        self._render_evt = threading.Event()
        self._render_evt.clear()

        def _render_worker():
            while not self._stop_evt.is_set():
                try:
                    snap = copy.deepcopy(self.pattern)
                    audio = render_pattern(
                        snap,
                        bpm=self.bpm.get(),
                        track_gains=self._get_gains(),
                    )
                    self._next_bar = audio
                    self._render_evt.set()
                except Exception:
                    pass
                while not self._dirty and not self._stop_evt.is_set():
                    time.sleep(0.02)
                self._dirty = False

        render_thread = threading.Thread(target=_render_worker, daemon=True)
        render_thread.start()

        # Wait for first render
        self.root.after(
            0,
            lambda: self._transport.status_label.configure(text="rendering..."),
        )
        self._render_evt.wait(timeout=5.0)
        self.root.after(
            0, lambda: self._transport.status_label.configure(text="")
        )

        if self._next_bar is None:
            player = None
        else:
            player = GaplessPlayer()
            self._player = player
            player.start()
            player.push(self._next_bar)
            player.push(self._next_bar)
            self._render_evt.clear()
            self._dirty = True

        bar_start = time.perf_counter()
        current = self._next_bar

        while not self._stop_evt.is_set():
            if player is None:
                time.sleep(0.1)
                continue

            bpm = self.bpm.get()
            step_dur = 60.0 / bpm / 4
            bar_dur = current.shape[0] / SR if current is not None else 2.0

            for step in range(STEPS):
                if self._stop_evt.is_set():
                    player.stop()
                    return
                self.root.after(
                    0,
                    lambda s=step: [
                        sc.set_step(s)
                        for sc in self._seq_grid.seq_rows.values()
                    ],
                )
                self.root.after(
                    0, lambda s=step: self._seq_grid.draw_pos(s)
                )
                nxt = bar_start + (step + 1) * step_dur
                slp = nxt - time.perf_counter()
                if slp > 0:
                    time.sleep(slp)

            if self._render_evt.is_set() and self._next_bar is not None:
                current = self._next_bar
                self._render_evt.clear()
                self.root.after(
                    0,
                    lambda: self._transport.status_label.configure(text=""),
                )

            player.push(current)
            bar_start += bar_dur

        player.stop()
        self._stop_evt.set()

    def _bg_render(self):
        self.root.after(
            100,
            lambda: self._seq_grid.seq_rows["kick"].set_selected(True),
        )
        self._cache[0] = self._render_now()
        self._dirty = False

    # ==================================================================
    #  Save / Export
    # ==================================================================

    def _open_save_menu(self):
        """Open floating save/export menu below the save button."""
        SaveMenu(self.root, self.root, self._sidebar.save_btn, self)

    def _get_save_dir(self):
        """Return last save dir or Desktop."""
        if getattr(self, "_last_save_dir", None) and os.path.isdir(
            self._last_save_dir
        ):
            return self._last_save_dir
        desk = os.path.join(os.path.expanduser("~"), "Desktop")
        return desk if os.path.isdir(desk) else os.path.expanduser("~")

    def _save_action(self, action):
        """Dispatch to correct save handler."""
        handlers = {
            "mix_wav": self._save_mix_wav,
            "stem_wav": self._save_stem_wav,
            "kit_wav": self._save_kit_wav,
            "mix_midi": self._save_mix_midi,
            "stem_midi": self._save_stem_midi,
        }
        handler = handlers.get(action)
        if handler:
            handler()

    # -- WAV exports ---------------------------------------------------

    def _save_mix_wav(self):
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = int(self.bpm.get())
        path = filedialog.asksaveasfilename(
            title="Save Full Mix WAV",
            initialdir=self._get_save_dir(),
            initialfile=f"groovy_mix_{bpm}bpm_{ts}.wav",
            defaultextension=".wav",
            filetypes=[("WAV", "*.wav")],
        )
        if not path:
            return
        self._last_save_dir = os.path.dirname(path)
        bar = self._render_now()
        looped = np.tile(bar, (4, 1))
        try:
            import soundfile as sf

            sf.write(path, looped, 44100, subtype="PCM_24")
        except Exception:
            write_wav_file(looped, path)
        dur = looped.shape[0] / 44100
        if self._playing:
            self._stop()
        messagebox.showinfo(
            "Saved",
            f"Saved: {os.path.basename(path)}\n{dur:.1f}s - 4 bars - {bpm} BPM",
        )

    def _save_stem_wav(self):
        """Save one WAV per track (stem export)."""
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = int(self.bpm.get())
        folder = filedialog.askdirectory(
            title="Choose folder for stems", initialdir=self._get_save_dir()
        )
        if not folder:
            return
        self._last_save_dir = folder
        saved = []
        for track in TRACKS:
            gains = {t: (1.0 if t == track else 0.0) for t in TRACKS}
            bar = render_pattern(
                self.pattern, bpm=float(self.bpm.get()), track_gains=gains
            )
            looped = np.tile(bar, (4, 1))
            path = os.path.join(folder, f"stem_{track}_{bpm}bpm_{ts}.wav")
            try:
                import soundfile as sf

                sf.write(path, looped, SR, subtype="PCM_24")
            except Exception:
                write_wav_file(looped, path)
            saved.append(track)
        if self._playing:
            self._stop()
        messagebox.showinfo(
            "Stems Saved", f"Saved {len(saved)} stems in:\n{folder}"
        )

    def _save_kit_wav(self):
        """Save one-shot WAV per drum sound (single hit at default params)."""
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        folder = filedialog.askdirectory(
            title="Choose folder for kit", initialdir=self._get_save_dir()
        )
        if not folder:
            return
        self._last_save_dir = folder
        kit_renders = {}
        p = self.pattern.params
        for track in ["kick", "snare", "hihat", "openhat", "clap"]:
            pp = p[track]
            if track == "kick":
                audio = synths.synth_kick(**pp)
            elif track == "snare":
                audio = synths.synth_snare(**pp)
            elif track in ("hihat", "openhat"):
                audio = synths.synth_hihat(
                    decay=pp["decay"],
                    base_freq=pp["base_freq"],
                    n_partials=max(1, int(pp["n_partials"])),
                    inharmonicity=pp["inharmonicity"],
                    plate_mode=pp["plate_mode"],
                    noise_color=pp["noise_color"],
                    drive=pp["drive"],
                )
            elif track == "clap":
                audio = synths.synth_clap(
                    n_layers=max(1, int(pp["n_layers"])),
                    spread_ms=pp["spread_ms"],
                    layer_decay=pp["layer_decay"],
                    body_decay=pp["body_decay"],
                    body_freq=pp["body_freq"],
                    drive=pp["drive"],
                    fold_amt=pp["fold_amt"],
                )
            stereo = np.stack([audio, audio], axis=-1)
            path = os.path.join(folder, f"kit_{track}_{ts}.wav")
            try:
                import soundfile as sf

                sf.write(path, stereo, SR, subtype="PCM_24")
            except Exception:
                write_wav_file(stereo, path)
            kit_renders[track] = path
        # Bass: one shot per unique note in pattern
        pp = p["bass"]
        unique_notes = list(
            set(
                self.pattern.bass_notes[i]
                for i in range(16)
                if self.pattern.steps["bass"][i]
            )
        )
        for note in unique_notes[:8]:
            hz = BASS_NOTES.get(note, 65.41)
            audio = synths.synth_bass(note_hz=hz, **{k: v for k, v in pp.items()})
            stereo = np.stack([audio, audio], axis=-1)
            path = os.path.join(folder, f"kit_bass_{note}_{ts}.wav")
            try:
                import soundfile as sf

                sf.write(path, stereo, SR, subtype="PCM_24")
            except Exception:
                write_wav_file(stereo, path)
        messagebox.showinfo(
            "Kit Saved",
            f"Saved {len(kit_renders) + len(unique_notes)} samples in:\n{folder}",
        )

    # -- MIDI exports --------------------------------------------------

    def _save_mix_midi(self):
        """All tracks in one MIDI file."""
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = float(self.bpm.get())
        path = filedialog.asksaveasfilename(
            title="Save MIDI",
            initialdir=self._get_save_dir(),
            initialfile=f"groovy_mix_{int(bpm)}bpm_{ts}.mid",
            defaultextension=".mid",
            filetypes=[("MIDI", "*.mid"), ("MIDI", "*.midi")],
        )
        if not path:
            return
        self._last_save_dir = os.path.dirname(path)
        drum_events = build_drum_midi_events(self.pattern, bpm)
        bass_events = build_bass_midi_events(self.pattern, bpm)
        all_tracks = list(drum_events.values())
        if bass_events:
            all_tracks.append(bass_events)
        _write_midi(path, all_tracks, bpm=bpm)
        if self._playing:
            self._stop()
        messagebox.showinfo("MIDI Saved", f"Saved: {os.path.basename(path)}")

    def _save_stem_midi(self):
        """One MIDI file per track."""
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = float(self.bpm.get())
        folder = filedialog.askdirectory(
            title="Choose folder for MIDI stems",
            initialdir=self._get_save_dir(),
        )
        if not folder:
            return
        self._last_save_dir = folder
        drum_events = build_drum_midi_events(self.pattern, bpm)
        for track, evts in drum_events.items():
            path = os.path.join(
                folder, f"midi_{track}_{int(bpm)}bpm_{ts}.mid"
            )
            _write_midi(path, [evts], bpm=bpm)
        bass_events = build_bass_midi_events(self.pattern, bpm)
        if bass_events:
            path = os.path.join(
                folder, f"midi_bass_{int(bpm)}bpm_{ts}.mid"
            )
            _write_midi(path, [bass_events], bpm=bpm)
        if self._playing:
            self._stop()
        messagebox.showinfo(
            "MIDI Stems Saved", f"Files saved in:\n{folder}"
        )

    # Legacy alias
    def _save_wav(self):
        self._save_mix_wav()
