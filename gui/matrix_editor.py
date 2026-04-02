"""
matrix_editor.py v2 — Per-step parameter editing with locker rows.

Rows:
  GATE  — click to toggle on/off
  VEL   — drag vertical per step (0–1)
  REV   — reverb send per step (0–0.5), draggable, lockable
  DLY   — delay send per step (0–1), draggable, lockable
  PITCH — bass only: click to cycle note

Each row has:
  - Row label (left)
  - 🎲 random button (label area)
  - 16 step cells (canvas)

"Locker" = a row can be LOCKED so dragging updates ALL steps at once
(global send). When unlocked, only the dragged step changes.
"""
import platform as _plat
def _f(mono=False, size=10, bold=False):
    """Cross-platform font tuple."""
    s = _plat.system()
    if mono:
        fam = "SF Mono" if s=="Darwin" else ("Consolas" if s=="Windows" else "DejaVu Sans Mono")
    else:
        fam = ("SF Pro Display" if s=="Darwin" else ("Segoe UI" if s=="Windows" else "Ubuntu"))
    w = "bold" if bold else "normal"
    return (fam, size, w) if bold else (fam, size)


import tkinter as tk
import numpy as np
from sequencer import STEPS, BASS_NOTE_NAMES, TRACKS

TRACK_COL = {
    "kick":"#ff5200","snare":"#ffc800","hihat":"#00bfff",
    "openhat":"#33ddff","clap":"#b855ff","bass":"#6eff00",
}
TLABEL = {
    "kick":"KICK","snare":"SNARE","hihat":"HIHAT",
    "openhat":"OPEN","clap":"CLAP","bass":"BASS",
}

# Row indices
ROW_GATE  = 0
ROW_VEL   = 1
ROW_REV   = 2
ROW_DLY   = 3
ROW_PITCH = 4

ROW_H    = 64   # height per row
LABEL_W  = 72   # left label + lock/rand buttons
PAD      = 2

C_BG      = "#0d0d0d"
C_PANEL   = "#111111"
C_BORDER  = "#252525"
C_ACCENT  = "#ff5200"
C_DIM     = "#282828"
C_TEXT    = "#666666"
C_GREEN   = "#6eff00"
C_PURPLE  = "#b855ff"
C_ORANGE  = "#ff9500"
C_LOCKED  = "#ff5200"   # lock indicator colour

ROW_META = {
    ROW_GATE:  ("GATE",  "#c8c8c8", None),
    ROW_VEL:   ("VEL",   C_ORANGE,  None),
    ROW_REV:   ("REV",   C_PURPLE,  "rev"),   # has lock
    ROW_DLY:   ("DLY",   C_ORANGE,  "dly"),   # has lock
    ROW_PITCH: ("PITCH", C_GREEN,   None),
}


def _darken(h, f=0.4):
    h=h.lstrip('#'); r,g,b=int(h[0:2],16),int(h[2:4],16),int(h[4:6],16)
    return f"#{min(255,int(r*f)):02x}{min(255,int(g*f)):02x}{min(255,int(b*f)):02x}"


class MatrixEditor(tk.Frame):
    def __init__(self, parent, pattern, on_dirty, **kwargs):
        super().__init__(parent, bg=C_PANEL, **kwargs)
        self.pattern  = pattern
        self.on_dirty = on_dirty
        self._track   = "kick"
        self._drag_row  = None
        self._drag_step = None
        self._drag_y0   = 0
        self._drag_val0 = 0.0
        # Lock state: True = drag updates ALL steps
        self._locked = {ROW_REV: False, ROW_DLY: False}
        self._build()

    # ─────────────────────────────────────────────
    #  Build
    # ─────────────────────────────────────────────

    def _build(self):
        self._n_rows = self._row_count()

        # Use grid so parent can stretch us
        self.grid_rowconfigure(0, weight=1)
        self.grid_columnconfigure(0, weight=0)
        self.grid_columnconfigure(1, weight=1)

        # Canvas FIRST (label_col _build references self.cv)
        self.cv = tk.Canvas(self, bg=C_BG, highlightthickness=0, cursor="crosshair")
        self.cv.grid(row=0, column=1, sticky="nsew")

        # Label column (fixed width)
        self._label_col = tk.Frame(self, bg=C_PANEL, width=LABEL_W)
        self._label_col.grid(row=0, column=0, sticky="ns")
        self._label_col.pack_propagate(False)
        self._build_label_col()
        self.cv.bind("<Button-1>",        self._on_press)
        self.cv.bind("<B1-Motion>",       self._on_drag)
        self.cv.bind("<ButtonRelease-1>", self._on_release)
        self.cv.bind("<Configure>",       lambda e: self._redraw())


    def _build_label_col(self):
        for w in self._label_col.winfo_children():
            w.destroy()
        # Track name header at top of label column
        col = TRACK_COL.get(self._track, "#ffffff")
        tk.Label(self._label_col,
            text=TLABEL.get(self._track, self._track),
            font=_f(mono=True, size=9, bold=True),
            fg=col, bg=C_PANEL, anchor="w",
        ).pack(fill="x", padx=6, pady=(4,2))
        tk.Frame(self._label_col, bg=col, height=1).pack(fill="x", padx=4, pady=(0,2))
        for row in range(self._n_rows):
            lbl, col, lock_key = ROW_META[row]
            h = ROW_H
            row_frame = tk.Frame(self._label_col, bg=C_PANEL, height=max(40,h))
            row_frame.pack(fill="x")
            row_frame.pack_propagate(False)

            # Row label
            tk.Label(row_frame, text=lbl, font=_f(mono=True,size=9,bold=True),
                     fg=col, bg=C_PANEL, width=4, anchor="w"
                     ).pack(side="left", padx=(6,2), pady=4)

            # 🎲 random button
            rnd = tk.Button(row_frame, text="🎲",
                font=_f(mono=True,size=9), fg="#666666", bg=C_PANEL,
                activebackground="#222222", activeforeground=col,
                relief="flat", bd=0, cursor="hand2",
                highlightthickness=0,
                command=lambda r=row: self._rand_row(r))
            rnd.pack(side="left", padx=1)

            # 🔒 lock button (only REV and DLY)
            if lock_key:
                locked = self._locked.get(row, False)
                lk = tk.Button(row_frame,
                    text="🔒" if locked else "🔓",
                    font=_f(mono=True,size=9),
                    fg=C_LOCKED if locked else "#444444",
                    bg=C_PANEL,
                    activebackground="#222222",
                    relief="flat", bd=0, cursor="hand2",
                    highlightthickness=0,
                    command=lambda r=row: self._toggle_lock(r))
                lk.pack(side="left", padx=1)
                # store ref for update
                row_frame._lock_btn = lk
                row_frame._row = row

    # ─────────────────────────────────────────────
    #  Public API
    # ─────────────────────────────────────────────

    def set_track(self, track: str):
        self._track = track
        new_n = self._row_count()
        if new_n != self._n_rows:
            self._n_rows = new_n
            ch = self._n_rows * ROW_H
            self.cv.configure(height=ch)
            self.configure(height=ch)
            self._build_label_col()
        self._redraw()


    def refresh(self):
        self._redraw()

    # ─────────────────────────────────────────────
    #  Drawing
    # ─────────────────────────────────────────────

    def _row_count(self):
        return 5 if self._track == "bass" else 4

    def _cell_x(self, step, W):
        return step * W / STEPS

    def _row_h(self):
        return ROW_H   # always fixed height per row

    def _row_y(self, row):
        return row * self._row_h()

    def _on_resize(self, event=None):
        """Recalculate ROW_H from available height and redraw."""
        global ROW_H
        H = self.cv.winfo_height()
        if H > 20 and self._n_rows > 0:
            ROW_H = max(40, (H - 4) // self._n_rows)
        self._redraw()

    def _redraw(self):
        self.cv.delete("all")
        W = self.cv.winfo_width()
        if W < 8: return
        track = self._track
        col   = TRACK_COL[track]
        pat   = self.pattern
        n     = self._n_rows
        rh    = self._row_h()
        ch    = n * rh

        # Beat column shading
        for i in range(STEPS):
            if i % 4 == 0:
                x = self._cell_x(i, W)
                self.cv.create_rectangle(x, 0, x + W/STEPS, ch,
                    fill="#111111", outline="")

        # Grid lines
        for i in range(STEPS+1):
            x = self._cell_x(i, W)
            self.cv.create_line(x, 0, x, ch, fill=C_BORDER, width=1)
        for row in range(n+1):
            y = self._row_y(row)
            self.cv.create_line(0, y, W, y, fill=C_BORDER, width=1)

        # Beat numbers
        for i in range(STEPS):
            if i % 4 == 0:
                x = self._cell_x(i, W) + 4
                self.cv.create_text(x, PAD+2,
                    text=str(i//4+1), fill=C_ACCENT,
                    font=_f(mono=True,size=7,bold=True), anchor="nw")

        # Lock indicator stripe on REV/DLY rows
        for row in (ROW_REV, ROW_DLY):
            if row < n and self._locked.get(row, False):
                ry = self._row_y(row)
                self.cv.create_rectangle(0, ry, W, ry+2,
                    fill=C_LOCKED, outline="")

        # Cells
        for row in range(n):
            for step in range(STEPS):
                self._draw_cell(row, step, col, pat, track, W)

    def _draw_cell(self, row, step, col, pat, track, W):
        cw   = W / STEPS
        rh   = self._row_h()
        x1   = self._cell_x(step, W) + PAD
        x2   = self._cell_x(step, W) + cw - PAD
        y1   = self._row_y(row) + PAD
        y2   = self._row_y(row) + rh - PAD
        active = pat.steps[track][step]
        dark   = _darken(col, 0.35)

        # Cell background
        self.cv.create_rectangle(x1, y1, x2, y2,
            fill="#111111" if not active else _darken(col, 0.12),
            outline="", width=0)

        if row == ROW_GATE:
            if active:
                # Full bright gate
                self.cv.create_rectangle(x1+1, y1+1, x2-1, y2-1,
                    fill=col, outline="")
                # Inner highlight
                self.cv.create_rectangle(x1+3, y1+3, x2-3, y2//2,
                    fill=_darken(col, 1.6) if col!="#ffffff" else "#e0e0e0",
                    outline="", stipple="")
            else:
                self.cv.create_rectangle(x1+1, y1+1, x2-1, y2-1,
                    fill=C_DIM, outline=C_BORDER, width=1)

        elif row == ROW_VEL:
            vel = pat.velocities[track][step]
            self._bar(x1, y1, x2, y2,
                      val=vel, lo=0, hi=1,
                      fill=C_ORANGE if active else "#2a1800",
                      active=active)

        elif row == ROW_REV:
            val = pat.rev_steps[track][step] / 0.5   # normalise to 0-1
            self._bar(x1, y1, x2, y2,
                      val=val, lo=0, hi=1,
                      fill=C_PURPLE if active else "#18001a",
                      active=active)

        elif row == ROW_DLY:
            val = pat.dly_steps[track][step]
            self._bar(x1, y1, x2, y2,
                      val=val, lo=0, hi=1,
                      fill=C_ORANGE if active else "#1a1000",
                      active=active)

        elif row == ROW_PITCH:
            note = pat.bass_notes[step]
            bg   = _darken(col, 0.4) if active else "#0a120a"
            self.cv.create_rectangle(x1, y1, x2, y2,
                fill=bg, outline="", width=0)
            self.cv.create_text((x1+x2)//2, (y1+y2)//2,
                text=note,
                fill=col if active else "#3a5a3a",
                font=_f(mono=True,size=9,bold=True), anchor="center")

    def _bar(self, x1, y1, x2, y2, val, lo, hi, fill, active):
        """Vertical bar with value label."""
        lbl_y   = y1 + 3
        top_y   = y1 + 15
        inner_h = y2 - top_y - 3
        bar_h   = max(1, int(inner_h * max(0.0, min(1.0, val))))
        pct     = int(val * 100)
        # Value % label at top of cell
        self.cv.create_text((x1+x2)//2, lbl_y,
            text=f"{pct}%" if active else "·",
            fill=fill if active else "#333333",
            font=_f(mono=True, size=7), anchor="n")
        # Bar track background
        self.cv.create_rectangle(x1+3, top_y, x2-3, y2-2,
            fill="#111111", outline=C_BORDER, width=1)
        # Bar fill (bottom-up)
        if bar_h > 1:
            self.cv.create_rectangle(x1+4, y2-bar_h-2, x2-4, y2-3,
                fill=fill, outline="", width=0)

    def _hit(self, x, y):
        W = self.cv.winfo_width()
        if W < 4: return None, None
        step = int(x / (W / STEPS))
        row  = int(y / self._row_h())
        if 0 <= step < STEPS and 0 <= row < self._n_rows:
            return row, step
        return None, None

    def _on_press(self, event):
        row, step = self._hit(event.x, event.y)
        if row is None: return
        self._drag_row  = row
        self._drag_step = step
        self._drag_y0   = event.y
        self._drag_val0 = self._get_val(row, step)

        if row == ROW_GATE:
            self._toggle_gate(step)
        elif row == ROW_PITCH:
            self._cycle_pitch(step)

    def _on_drag(self, event):
        row = self._drag_row
        if row not in (ROW_VEL, ROW_REV, ROW_DLY): return
        track = self._track
        step  = self._drag_step
        dy    = self._drag_y0 - event.y
        sens  = 1.0 / (ROW_H * 2.5)
        delta = dy * sens

        if row == ROW_VEL:
            new_val = float(np.clip(self._drag_val0 + delta, 0.0, 1.0))
            if self._locked.get(row, False):
                for s in range(STEPS):
                    self.pattern.velocities[track][s] = new_val
            else:
                self.pattern.velocities[track][step] = new_val

        elif row == ROW_REV:
            new_val = float(np.clip(self._drag_val0 + delta * 0.5, 0.0, 0.5))
            if self._locked.get(row, False):
                self.pattern.set_rev_steps_all(track, new_val)
            else:
                self.pattern.rev_steps[track][step] = new_val

        elif row == ROW_DLY:
            new_val = float(np.clip(self._drag_val0 + delta, 0.0, 1.0))
            if self._locked.get(row, False):
                self.pattern.set_dly_steps_all(track, new_val)
            else:
                self.pattern.dly_steps[track][step] = new_val

        self._redraw()
        self.on_dirty()

    def _on_release(self, event):
        self._drag_row = None

    def _get_val(self, row, step):
        t = self._track
        if row == ROW_VEL: return self.pattern.velocities[t][step]
        if row == ROW_REV: return self.pattern.rev_steps[t][step] / 0.5
        if row == ROW_DLY: return self.pattern.dly_steps[t][step]
        return 0.0

    def _toggle_gate(self, step):
        t = self._track
        self.pattern.steps[t][step] = not self.pattern.steps[t][step]
        self._redraw(); self.on_dirty()

    def _cycle_pitch(self, step):
        cur = self.pattern.bass_notes[step]
        idx = (BASS_NOTE_NAMES.index(cur) + 1) % len(BASS_NOTE_NAMES)
        self.pattern.bass_notes[step] = BASS_NOTE_NAMES[idx]
        self._redraw(); self.on_dirty()

    def _rand_row(self, row):
        t = self._track
        if row == ROW_VEL:
            self.pattern.randomize_velocities(t, 0.3, 1.0)
        elif row == ROW_REV:
            self.pattern.randomize_rev_steps(t, 0.0, 0.4)
        elif row == ROW_DLY:
            self.pattern.randomize_dly_steps(t, 0.0, 0.6)
        elif row == ROW_GATE:
            from sequencer import random_pattern, DEFAULT_DENSITIES
            import numpy as np
            d = float(np.clip(DEFAULT_DENSITIES[t]+np.random.uniform(-0.15,0.15),0.05,0.95))
            self.pattern.steps[t] = random_pattern(d)
            self.pattern.velocities[t] = [
                float(np.clip(np.random.normal(0.8,0.15),0.3,1.0)) for _ in range(STEPS)]
        elif row == ROW_PITCH and t == "bass":
            self.pattern.randomize_bass_pitch()
        self._redraw(); self.on_dirty()

    def _toggle_lock(self, row):
        self._locked[row] = not self._locked.get(row, False)
        self._build_label_col()
        self._redraw()
