"""
save_menu.py — Pop-up save menu for Groovy Box.

Options:
  💾 Full Mix WAV       — 4-bar stereo mixdown
  🥁 Per Track WAV      — one WAV per track (stem export)
  🎹 Kit WAV            — one-shot samples of all drum sounds
  🎵 Full Mix MIDI      — complete MIDI file (all tracks)
  🎹 Per Track MIDI     — one MIDI file per track
"""

import tkinter as tk
import os, wave, struct
import numpy as np
import platform

def _f(mono=False, size=10, bold=False):
    s = platform.system()
    fam = ("SF Mono" if s=="Darwin" else "Consolas") if mono else \
          ("SF Pro Display" if s=="Darwin" else "Segoe UI")
    return (fam, size, "bold") if bold else (fam, size)

C_BG     = "#111111"
C_HOVER  = "#1e1e1e"
C_BORDER = "#2a2a2a"
C_ACCENT = "#ff5200"
C_GREEN  = "#6eff00"
C_CYAN   = "#00bfff"
C_PURPLE = "#b855ff"
C_ORANGE = "#ff9500"
C_DIM    = "#555555"
C_TEXT   = "#cccccc"

MENU_ITEMS = [
    ("💾", "Full Mix WAV",     "Stereo mixdown, 4 bars",      C_ACCENT,  "mix_wav"),
    ("🥁", "Per Track WAV",    "Stem per drum/instrument",    C_CYAN,    "stem_wav"),
    ("🎛",  "Kit Samples WAV", "One-shot per drum sound",     C_GREEN,   "kit_wav"),
    ("🎵", "Full Mix MIDI",    "All tracks in één MIDI file", C_PURPLE,  "mix_midi"),
    ("🎹", "Per Track MIDI",   "MIDI file per track",         C_ORANGE,  "stem_midi"),
]


class SaveMenu(tk.Toplevel):
    """Floating save menu — appears below the save button."""

    def __init__(self, parent, root_window, btn_widget, app):
        super().__init__(root_window)
        self.app = app
        self.overrideredirect(True)   # no title bar
        self.configure(bg=C_BORDER)
        self.attributes("-topmost", True)

        # Position below the button
        bx = btn_widget.winfo_rootx()
        by = btn_widget.winfo_rooty() + btn_widget.winfo_height() + 2
        self.geometry(f"+{bx}+{by}")

        self._build()
        self.focus_set()
        self.bind("<FocusOut>", lambda e: self.destroy())
        self.bind("<Escape>",   lambda e: self.destroy())

    def _build(self):
        outer = tk.Frame(self, bg=C_BORDER, padx=1, pady=1)
        outer.pack()
        inner = tk.Frame(outer, bg=C_BG)
        inner.pack()

        tk.Label(inner, text="  SAVE / EXPORT",
            font=_f(mono=True,size=8,bold=True),
            fg=C_DIM, bg=C_BG, anchor="w"
        ).pack(fill="x", padx=10, pady=(8,4))

        tk.Frame(inner, bg=C_BORDER, height=1).pack(fill="x", padx=6)

        for icon, title, sub, col, action in MENU_ITEMS:
            row = tk.Frame(inner, bg=C_BG, cursor="hand2")
            row.pack(fill="x")

            tk.Label(row, text=icon, font=_f(size=14),
                bg=C_BG, width=3).pack(side="left", padx=(8,4), pady=8)

            txt = tk.Frame(row, bg=C_BG)
            txt.pack(side="left", fill="x", expand=True, pady=6)
            tk.Label(txt, text=title, font=_f(mono=True,size=9,bold=True),
                fg=col, bg=C_BG, anchor="w").pack(anchor="w")
            tk.Label(txt, text=sub, font=_f(size=8),
                fg=C_DIM, bg=C_BG, anchor="w").pack(anchor="w")

            # Hover effect
            def _enter(e, r=row): r.configure(bg=C_HOVER); [w.configure(bg=C_HOVER) for w in r.winfo_children()+sum([list(w.winfo_children()) for w in r.winfo_children()],[])]
            def _leave(e, r=row): r.configure(bg=C_BG); [w.configure(bg=C_BG) for w in r.winfo_children()+sum([list(w.winfo_children()) for w in r.winfo_children()],[])]
            def _click(e, a=action): self.destroy(); self.app._save_action(a)

            for widget in [row] + list(row.winfo_children()):
                widget.bind("<Enter>", _enter)
                widget.bind("<Leave>", _leave)
                widget.bind("<Button-1>", _click)

            tk.Frame(inner, bg=C_BORDER, height=1).pack(fill="x", padx=6)

        tk.Frame(inner, bg=C_BG, height=4).pack()


# ══════════════════════════════════════════════════════
#  MIDI export helpers
# ══════════════════════════════════════════════════════

# Standard GM drum note mapping
GM_DRUMS = {
    "kick":    36,   # Bass Drum 1
    "snare":   38,   # Snare
    "hihat":   42,   # Closed Hi-Hat
    "openhat": 46,   # Open Hi-Hat
    "clap":    39,   # Hand Clap
    "bass":    None, # handled separately (pitched)
}

def _var_len(val):
    """Encode integer as MIDI variable-length quantity."""
    result = []
    result.append(val & 0x7F)
    val >>= 7
    while val:
        result.append((val & 0x7F) | 0x80)
        val >>= 7
    return bytes(reversed(result))

def _midi_note(delta, note, vel, channel=9, on=True):
    status = (0x90 | channel) if on else (0x80 | channel)
    return _var_len(delta) + bytes([status, note & 0x7F, vel & 0x7F])

def _write_midi(path, tracks_events, bpm=120, ticks_per_beat=480):
    """Write a standard MIDI file (format 1 = multi-track)."""
    n_tracks = len(tracks_events) + 1   # +1 for tempo track

    # Header
    header = struct.pack(">4sIHHH", b"MThd", 6, 1, n_tracks, ticks_per_beat)

    def make_track(events):
        data = b"".join(events) + _var_len(0) + bytes([0xFF, 0x2F, 0x00])
        return struct.pack(">4sI", b"MTrk", len(data)) + data

    # Tempo track
    us_per_beat = int(60_000_000 / bpm)
    tempo_evt   = _var_len(0) + bytes([0xFF, 0x51, 0x03]) + \
                  struct.pack(">I", us_per_beat)[1:]
    tempo_track = make_track([tempo_evt])

    with open(path, "wb") as f:
        f.write(header + tempo_track)
        for evts in tracks_events:
            f.write(make_track(evts))


def build_drum_midi_events(pattern, bpm, track=None, ticks_per_beat=480):
    """
    Build MIDI events for drum tracks.
    track=None → all tracks; track="kick" → only kick etc.
    Returns list of event bytes.
    """
    from sequencer import STEPS, TRACKS, BASS_NOTES
    step_ticks = ticks_per_beat // 4   # 16th note = quarter / 4

    tracks_to_do = [track] if track else [t for t in TRACKS if t != "bass"]
    events_per_track = {}

    for trk in tracks_to_do:
        note = GM_DRUMS.get(trk)
        if note is None: continue
        evts   = []
        cursor = 0
        for step in range(STEPS * 4):   # 4 bars
            s = step % STEPS
            tick = step * step_ticks
            if pattern.steps[trk][s]:
                vel = int(pattern.velocities[trk][s] * 127)
                vel = max(1, min(127, vel))
                delta_on  = tick - cursor
                delta_off = step_ticks - 1
                evts.append(_midi_note(delta_on,  note, vel,   on=True))
                evts.append(_midi_note(delta_off, note, 0,     on=False))
                cursor = tick + step_ticks - 1
        events_per_track[trk] = evts

    return events_per_track


def build_bass_midi_events(pattern, bpm, ticks_per_beat=480):
    """Build pitched MIDI events for bass track (channel 1)."""
    from sequencer import STEPS, BASS_NOTES
    step_ticks = ticks_per_beat // 4
    note_map   = {name: int(round(12*np.log2(hz/440)+69))
                  for name,hz in BASS_NOTES.items()}
    # Program Change: GM patch 33 = Acoustic Bass (0-indexed=32)
    prog_change = _var_len(0) + bytes([0xC1, 32])   # channel 1, patch 32
    evts   = [prog_change]
    cursor = 0
    for repeat in range(4):
        for step in range(STEPS):
            tick = (repeat*STEPS + step) * step_ticks
            if pattern.steps["bass"][step]:
                note_name = pattern.bass_notes[step]
                midi_note = note_map.get(note_name, 36)
                vel       = int(pattern.velocities["bass"][step] * 127)
                vel       = max(1, min(127, vel))
                delta_on  = tick - cursor
                delta_off = step_ticks - 1
                evts.append(_midi_note(delta_on,  midi_note, vel, channel=1, on=True))
                evts.append(_midi_note(delta_off, midi_note, 0,   channel=1, on=False))
                cursor = tick + step_ticks - 1
    return evts
