"""
matrix_editor.py v3 — F-MTX (gate/vel/rev/dly) + S-MTX (synth params per step)
"""
import platform as _plat
def _f(mono=False, size=10, bold=False):
    s = _plat.system()
    fam = ("SF Mono" if s=="Darwin" else ("Consolas" if s=="Windows" else "DejaVu Sans Mono")) if mono \
          else ("SF Pro Display" if s=="Darwin" else ("Segoe UI" if s=="Windows" else "Ubuntu"))
    return (fam, size, "bold") if bold else (fam, size)

import tkinter as tk
import numpy as np
from sequencer import STEPS, BASS_NOTE_NAMES, TRACKS, PARAM_RANGES, PARAM_LABELS

MODE_FX  = "fx"
MODE_SYN = "syn"

TRACK_COL = {
    "kick":"#ff5200","snare":"#ffc800","hihat":"#00bfff",
    "openhat":"#33ddff","clap":"#b855ff","bass":"#6eff00",
}
TLABEL = {
    "kick":"KICK","snare":"SNARE","hihat":"HIHAT",
    "openhat":"OPEN","clap":"CLAP","bass":"BASS",
}

ROW_GATE=0; ROW_VEL=1; ROW_REV=2; ROW_DLY=3; ROW_PITCH=4
ROW_H=64; ROW_H_SYN=36; LABEL_W=80; PAD=2

C_BG="#0d0d0d"; C_PANEL="#111111"; C_BORDER="#252525"
C_ACCENT="#ff5200"; C_DIM="#282828"; C_TEXT="#666666"
C_GREEN="#6eff00"; C_PURPLE="#b855ff"; C_ORANGE="#ff9500"
C_LOCKED="#ff5200"

ROW_META = {
    ROW_GATE:  ("GATE",  "#c8c8c8", None),
    ROW_VEL:   ("VEL",   C_ORANGE,  None),
    ROW_REV:   ("REV",   C_PURPLE,  "rev"),
    ROW_DLY:   ("DLY",   C_ORANGE,  "dly"),
    ROW_PITCH: ("PITCH", C_GREEN,   None),
}

# S-MTX colours per row index
SYN_COLS = ["#ff6622","#ffc800","#00bfff","#6eff00",
            "#b855ff","#ff9500","#33ddff","#ff5588"]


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
        self._locked  = {ROW_REV: False, ROW_DLY: False}
        self._mode    = MODE_FX
        self._btn_x1  = 0; self._btn_y1 = 0
        self._btn_x2  = 0; self._btn_y2 = 0
        self._build()

    # ── Build ──────────────────────────────────────

    def _build(self):
        self._n_rows = self._row_count()
        self.grid_rowconfigure(0, weight=0)
        self.grid_columnconfigure(0, weight=0)
        self.grid_columnconfigure(1, weight=1)
        self.cv = tk.Canvas(self, bg=C_BG, highlightthickness=0,
                            height=self._n_rows*self._rh(), cursor="crosshair")
        self.cv.grid(row=0, column=1, sticky="ew")
        self._label_col = tk.Frame(self, bg=C_PANEL, width=LABEL_W)
        self._label_col.grid(row=0, column=0, sticky="ns")
        self._label_col.pack_propagate(False)
        self._build_label_col()
        self.cv.bind("<Button-1>",        self._on_press)
        self.cv.bind("<B1-Motion>",       self._on_drag)
        self.cv.bind("<ButtonRelease-1>", self._on_release)
        self.cv.bind("<Configure>",       lambda e: self._redraw())

    def _row_count(self):
        if self._mode == MODE_SYN:
            return len(self.pattern.syn_matrix_params.get(self._track, []))
        return 5 if self._track == "bass" else 4

    def _set_mode(self, mode):
        self._mode = mode
        self._n_rows = self._row_count()
        self.cv.configure(height=self._n_rows * self._rh())
        self._build_label_col()
        self._redraw()

    def set_track(self, track):
        self._track = track
        self._n_rows = self._row_count()
        self.cv.configure(height=self._n_rows * self._rh())
        self._build_label_col()
        self._redraw()

    def refresh(self):
        self._redraw()

    # ── Label column ───────────────────────────────

    def _build_label_col(self):
        for w in self._label_col.winfo_children():
            w.destroy()

        for row in range(self._n_rows):
            if self._mode == MODE_SYN:
                params = self.pattern.syn_matrix_params.get(self._track, [])
                param  = params[row] if row < len(params) else ""
                lbl    = PARAM_LABELS.get(param, param)[:8]
                col    = SYN_COLS[row % len(SYN_COLS)]
                lock_key = None
            else:
                lbl, col, lock_key = ROW_META[row]

            row_frame = tk.Frame(self._label_col, bg=C_PANEL, height=self._rh())
            row_frame.pack(fill="x")
            row_frame.pack_propagate(False)

            tk.Label(row_frame, text=lbl, font=_f(mono=True, size=8, bold=True),
                     fg=col, bg=C_PANEL, anchor="w"
                     ).pack(side="left", padx=(4,1), pady=4)

            # 🎲 random button
            rnd_cv = tk.Canvas(row_frame, width=22, height=22,
                bg=C_PANEL, highlightthickness=0, cursor="hand2")
            rnd_cv.create_text(11, 11, text="🎲",
                font=_f(size=8), fill="#555555", anchor="center", tags="ic")
            rnd_cv.bind("<Button-1>", lambda e, r=row: self._rand_row(r))
            rnd_cv.bind("<Enter>",  lambda e, c=rnd_cv, cl=col: c.itemconfig("ic", fill=cl))
            rnd_cv.bind("<Leave>",  lambda e, c=rnd_cv: c.itemconfig("ic", fill="#555555"))
            rnd_cv.pack(side="left", padx=1)

            if lock_key:
                locked = self._locked.get(row, False)
                lk_cv = tk.Canvas(row_frame, width=22, height=22,
                    bg=C_PANEL, highlightthickness=0, cursor="hand2")
                lk_cv.create_text(11, 11,
                    text="🔒" if locked else "🔓",
                    font=_f(size=8),
                    fill=C_LOCKED if locked else "#444444",
                    anchor="center", tags="lk")
                lk_cv.bind("<Button-1>", lambda e, r=row: self._toggle_lock(r))
                lk_cv.pack(side="left", padx=1)

    # ── Drawing ────────────────────────────────────

    def _cell_x(self, step, W): return step * W / STEPS
    def _rh(self):    return ROW_H_SYN if self._mode==MODE_SYN else ROW_H
    def _row_y(self, row):      return row * self._rh()

    def _redraw(self):
        self.cv.delete("all")
        W = self.cv.winfo_width()
        if W < 8: return
        track = self._track
        col   = TRACK_COL[track]
        pat   = self.pattern
        n     = self._n_rows
        ch    = n * self._rh()

        # Beat shading
        for i in range(STEPS):
            if i % 4 == 0:
                x = self._cell_x(i, W)
                self.cv.create_rectangle(x, 0, x+W/STEPS, ch, fill="#111111", outline="")

        # Grid lines
        for i in range(STEPS+1):
            self.cv.create_line(self._cell_x(i,W), 0,
                                self._cell_x(i,W), ch, fill=C_BORDER, width=1)
        for row in range(n+1):
            y = self._row_y(row)
            self.cv.create_line(0, y, W, y, fill=C_BORDER, width=1)

        # Beat numbers
        for i in range(STEPS):
            if i % 4 == 0:
                self.cv.create_text(self._cell_x(i,W)+4, PAD+2,
                    text=str(i//4+1), fill=C_ACCENT,
                    font=_f(mono=True,size=7,bold=True), anchor="nw")

        # Lock stripe (FX mode only)
        if self._mode == MODE_FX:
            for row in (ROW_REV, ROW_DLY):
                if row < n and self._locked.get(row, False):
                    ry = self._row_y(row)
                    self.cv.create_rectangle(0, ry, W, ry+2, fill=C_LOCKED, outline="")

        # Mode badge (top-right)
        bw = 34; gap = 2; bh = 14
        self._btn_x2  = W - 2
        self._btn_x1  = self._btn_x2 - bw*2 - gap
        self._btn_y1  = 2
        self._btn_y2  = 2 + bh
        # F-MTX
        fx_on = (self._mode == MODE_FX)
        self.cv.create_rectangle(self._btn_x1, self._btn_y1,
            self._btn_x1+bw, self._btn_y2,
            fill=C_ACCENT if fx_on else "#1a1a1a",
            outline=C_ACCENT, width=1)
        self.cv.create_text(self._btn_x1+bw//2, self._btn_y1+bh//2,
            text="F-MTX", fill="#090909" if fx_on else C_ACCENT,
            font=_f(mono=True,size=7,bold=True), anchor="center")
        # S-MTX
        syn_on = (self._mode == MODE_SYN)
        self.cv.create_rectangle(self._btn_x1+bw+gap, self._btn_y1,
            self._btn_x2, self._btn_y2,
            fill=C_GREEN if syn_on else "#1a1a1a",
            outline=C_GREEN, width=1)
        self.cv.create_text(self._btn_x1+bw+gap+bw//2, self._btn_y1+bh//2,
            text="S-MTX", fill="#090909" if syn_on else C_GREEN,
            font=_f(mono=True,size=7,bold=True), anchor="center")

        # Cells
        for row in range(n):
            for step in range(STEPS):
                self._draw_cell(row, step, col, pat, track, W)

    def _draw_cell(self, row, step, col, pat, track, W):
        cw = W / STEPS
        x1 = self._cell_x(step, W) + PAD
        x2 = self._cell_x(step, W) + cw - PAD
        y1 = self._row_y(row)
        y2 = self._row_y(row+1)
        active = pat.steps[track][step]

        # Background
        self.cv.create_rectangle(x1, y1, x2, y2,
            fill="#111111" if not active else _darken(col, 0.12),
            outline=C_BORDER, width=1)

        if self._mode == MODE_SYN:
            # ── S-MTX cell ──
            params = self.pattern.syn_matrix_params.get(track, [])
            if row >= len(params): return
            param  = params[row]
            cell_col = SYN_COLS[row % len(SYN_COLS)]
            syn_row = self.pattern.syn_steps.get(track, {}).get(param, {})
            if step in syn_row:
                norm = float(syn_row[step])
            else:
                lo, hi = PARAM_RANGES.get(track, {}).get(param, (0.0, 1.0))
                gv   = self.pattern.params.get(track, {}).get(param, lo)
                norm = float(np.clip((gv - lo) / (hi - lo + 1e-9), 0.0, 1.0))
            fill = cell_col if active else _darken(cell_col, 0.4)
            self._bar(x1, y1, x2, y2, val=norm, lo=0, hi=1,
                      fill=fill, active=active)
            return

        # ── F-MTX cells ──
        if row == ROW_GATE:
            if active:
                self.cv.create_rectangle(x1+1, y1+1, x2-1, y2-1, fill=col, outline="")
                self.cv.create_rectangle(x1+3, y1+3, x2-3, y2//2,
                    fill=_darken(col, 1.6), outline="")
            else:
                self.cv.create_rectangle(x1+1, y1+1, x2-1, y2-1,
                    fill="#1a1a1a", outline=C_BORDER, width=1)

        elif row == ROW_VEL:
            self._bar(x1, y1, x2, y2,
                      val=pat.velocities[track][step], lo=0, hi=1,
                      fill=C_ORANGE if active else "#2a1800", active=active)

        elif row == ROW_REV:
            self._bar(x1, y1, x2, y2,
                      val=pat.rev_steps[track][step]/0.5, lo=0, hi=1,
                      fill=C_PURPLE if active else "#18001a", active=active)

        elif row == ROW_DLY:
            self._bar(x1, y1, x2, y2,
                      val=pat.dly_steps[track][step], lo=0, hi=1,
                      fill=C_ORANGE if active else "#1a1000", active=active)

        elif row == ROW_PITCH:
            note = pat.bass_notes[step]
            self.cv.create_rectangle(x1, y1, x2, y2,
                fill=_darken(col, 0.4) if active else "#0a120a", outline="")
            self.cv.create_text((x1+x2)//2, (y1+y2)//2, text=note,
                fill=col if active else "#3a5a3a",
                font=_f(mono=True, size=9, bold=True), anchor="center")

    def _bar(self, x1, y1, x2, y2, val, lo, hi, fill, active):
        norm    = max(0.0, min(1.0, float(val)))
        pct     = int(norm * 100)
        bx1,bx2 = x1+3, x2-3
        by1,by2 = y1+2, y2-1
        inner_h = by2 - by1
        bar_h   = int(inner_h * norm)
        if norm > 0.001: bar_h = max(3, bar_h)
        self.cv.create_rectangle(bx1, by1, bx2, by2,
            fill="#111111", outline=C_BORDER, width=1)
        if bar_h > 0:
            self.cv.create_rectangle(bx1+1, by2-bar_h, bx2-1, by2-1,
                fill=fill, outline="", width=0)
        self.cv.create_text((x1+x2)//2, y1+7,
            text=f"{pct}%" if (active and norm > 0) else ("·" if not active else "0%"),
            fill=fill if active else "#333333",
            font=_f(mono=True, size=7), anchor="n")

    # ── Interaction ────────────────────────────────

    def _hit(self, x, y):
        W = self.cv.winfo_width()
        if W < 4: return None, None
        # Check button area
        if self._btn_y1 <= y <= self._btn_y2 and x >= self._btn_x1:
            return None, None
        step = int(x / (W / STEPS))
        row  = min(int(y / self._rh()), self._n_rows - 1)
        if 0 <= step < STEPS and 0 <= row < self._n_rows:
            return row, step
        return None, None

    def _on_press(self, event):
        # Mode toggle buttons
        if self._btn_y1 <= event.y <= self._btn_y2 and event.x >= self._btn_x1:
            bw = 34; gap = 2
            if event.x <= self._btn_x1 + bw:
                self._set_mode(MODE_FX); return
            else:
                self._set_mode(MODE_SYN); return
        row, step = self._hit(event.x, event.y)
        if row is None: return
        self._drag_row  = row
        self._drag_step = step
        self._drag_y0   = event.y
        self._drag_val0 = self._get_val(row, step)
        if self._mode == MODE_SYN: return
        if row == ROW_GATE:   self._toggle_gate(step)
        elif row == ROW_PITCH: self._cycle_pitch(step)

    def _on_drag(self, event):
        row = self._drag_row
        if row is None: return
        step = self._drag_step
        dy   = self._drag_y0 - event.y
        sens = 1.0 / (ROW_H * 2.0)
        if event.state & 0x0001: sens *= 0.1   # Shift = fine

        if self._mode == MODE_SYN:
            params = self.pattern.syn_matrix_params.get(self._track, [])
            if row >= len(params): return
            param    = params[row]
            new_norm = float(np.clip(self._drag_val0 + dy * sens, 0.0, 1.0))
            if self._locked.get(row, False):
                for s in range(STEPS):
                    self.pattern.syn_steps[self._track].setdefault(param, {})[s] = new_norm
            else:
                self.pattern.syn_steps[self._track].setdefault(param, {})[step] = new_norm
            self._redraw(); self.on_dirty(); return

        if row not in (ROW_VEL, ROW_REV, ROW_DLY): return
        track = self._track
        delta = dy * sens

        if row == ROW_VEL:
            nv = float(np.clip(self._drag_val0 + delta, 0.0, 1.0))
            if self._locked.get(row, False):
                for s in range(STEPS): self.pattern.velocities[track][s] = nv
            else: self.pattern.velocities[track][step] = nv

        elif row == ROW_REV:
            nv = float(np.clip(self._drag_val0 + delta*0.5, 0.0, 0.5))
            if self._locked.get(row, False): self.pattern.set_rev_steps_all(track, nv)
            else: self.pattern.rev_steps[track][step] = nv

        elif row == ROW_DLY:
            nv = float(np.clip(self._drag_val0 + delta, 0.0, 1.0))
            if self._locked.get(row, False): self.pattern.set_dly_steps_all(track, nv)
            else: self.pattern.dly_steps[track][step] = nv

        self._redraw(); self.on_dirty()

    def _on_release(self, event):
        self._drag_row = None

    def _get_val(self, row, step):
        t = self._track
        if self._mode == MODE_SYN:
            params = self.pattern.syn_matrix_params.get(t, [])
            if row >= len(params): return 0.0
            param   = params[row]
            syn_row = self.pattern.syn_steps.get(t, {}).get(param, {})
            if step in syn_row: return float(syn_row[step])
            lo, hi = PARAM_RANGES.get(t, {}).get(param, (0, 1))
            gv = self.pattern.params.get(t, {}).get(param, lo)
            return float(np.clip((gv-lo)/(hi-lo+1e-9), 0, 1))
        if row == ROW_VEL:   return self.pattern.velocities[t][step]
        if row == ROW_REV:   return self.pattern.rev_steps[t][step] / 0.5
        if row == ROW_DLY:   return self.pattern.dly_steps[t][step]
        return 0.0

    def _toggle_gate(self, step):
        t = self._track
        self.pattern.steps[t][step] = not self.pattern.steps[t][step]
        self._redraw(); self.on_dirty()

    def _cycle_pitch(self, step):
        cur = self.pattern.bass_notes[step]
        idx = (BASS_NOTE_NAMES.index(cur)+1) % len(BASS_NOTE_NAMES)
        self.pattern.bass_notes[step] = BASS_NOTE_NAMES[idx]
        self._redraw(); self.on_dirty()

    def _rand_row(self, row):
        t = self._track
        if self._mode == MODE_SYN:
            params = self.pattern.syn_matrix_params.get(t, [])
            if row < len(params):
                param = params[row]
                for s in range(STEPS):
                    self.pattern.syn_steps[t].setdefault(param, {})[s] = \
                        float(np.random.uniform(0.0, 1.0))
        elif row == ROW_VEL:
            self.pattern.randomize_velocities(t, 0.3, 1.0)
        elif row == ROW_REV:
            self.pattern.randomize_rev_steps(t, 0.0, 0.4)
        elif row == ROW_DLY:
            self.pattern.randomize_dly_steps(t, 0.0, 0.6)
        elif row == ROW_GATE:
            from sequencer import random_pattern, DEFAULT_DENSITIES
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
