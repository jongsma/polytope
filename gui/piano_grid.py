"""
piano_grid.py — Mini piano keyboard for bass note editing.
3 octaves visible, click key → assign to selected steps.
"""
import tkinter as tk
import numpy as np
import platform

STEPS    = 16
WHITES   = ["C","D","E","F","G","A","B"]
BLACKS_ON= {"C","D","F","G","A"}   # whites that have a black key to their right
CHROMATIC= ["C","C#","D","D#","E","F","F#","G","G#","A","A#","B"]
BASS_NOTE_NAMES = [
    "C1","C#1","D1","D#1","E1","F1","F#1","G1","G#1","A1","A#1","B1",
    "C2","C#2","D2","D#2","E2","F2","F#2","G2","G#2","A2","A#2","B2",
    "C3","C#3","D3","D#3","E3","F3","F#3","G3","G#3","A3","A#3","B3",
]

C_BG    = "#0d0d0d"; C_PANEL = "#111111"; C_BORDER= "#222222"
C_ACCENT= "#ff5200"; C_DIM   = "#333333"; C_GREEN = "#6eff00"
C_WK    = "#c8c8c8"; C_WK_H  = "#ffffff"; C_WK_A  = "#6eff00"
C_BK    = "#181818"; C_BK_H  = "#2a2a2a"; C_BK_A  = "#3a6a00"

def _f(mono=False, size=10, bold=False):
    s = platform.system()
    fam = ("SF Mono" if s=="Darwin" else "Consolas") if mono else \
          ("SF Pro Display" if s=="Darwin" else "Segoe UI")
    return (fam, size, "bold") if bold else (fam, size)

SCALES = {
    "minor": [0,2,3,5,7,8,10],
    "major": [0,2,4,5,7,9,11],
    "pent":  [0,3,5,7,10],
    "blues": [0,3,5,6,7,10],
}

KW = 34   # white key width
KH = 68   # white key height
BW = 20   # black key width
BH = 42   # black key height
N_OCT = 3 # octaves shown


class PianoGrid(tk.Frame):
    def __init__(self, parent, pattern, on_dirty, **kwargs):
        super().__init__(parent, bg=C_PANEL, **kwargs)
        self.pattern   = pattern
        self.on_dirty  = on_dirty
        self._oct      = 2
        self._sel      = set(range(STEPS))   # selected steps (all by default)
        self._hover    = None

        self._build()

    # ─────────────────────────────────────────────
    def _build(self):
        self._build_toolbar()
        self._build_step_row()
        self._build_piano()

    def _build_toolbar(self):
        tb = tk.Frame(self, bg=C_PANEL); tb.pack(fill="x", padx=6, pady=(6,2))

        tk.Label(tb, text="OCT", font=_f(mono=True,size=8),
                 fg="#555555", bg=C_PANEL).pack(side="left", padx=(0,4))
        self._oct_btns = {}
        for o in [1,2,3]:
            b = tk.Button(tb, text=str(o), width=2,
                font=_f(mono=True,size=9,bold=True),
                fg=C_GREEN if o==self._oct else "#444444",
                bg="#1e1e1e", activebackground=C_GREEN, activeforeground="#090909",
                relief="flat", bd=0, cursor="hand2",
                command=lambda x=o: self._set_oct(x))
            b.pack(side="left", padx=1)
            self._oct_btns[o] = b

        tk.Label(tb, text=" │ ", font=_f(size=9), fg="#333333", bg=C_PANEL).pack(side="left")
        tk.Label(tb, text="SCALE", font=_f(mono=True,size=8),
                 fg="#555555", bg=C_PANEL).pack(side="left", padx=(0,4))

        for lbl, sc in [("Min","minor"),("Maj","major"),("Pent","pent"),("Blues","blues")]:
            tk.Button(tb, text=lbl, width=4,
                font=_f(mono=True,size=8), fg="#888888", bg="#1e1e1e",
                activebackground="#333333", activeforeground=C_GREEN,
                relief="flat", bd=0, cursor="hand2",
                command=lambda s=sc: self._fill_scale(s)
            ).pack(side="left", padx=1)

        tk.Label(tb, text=" │ ", font=_f(size=9), fg="#333333", bg=C_PANEL).pack(side="left")
        tk.Button(tb, text="🎲", width=2, font=_f(size=9),
            fg=C_GREEN, bg="#1e1e1e", activebackground="#333333",
            relief="flat", bd=0, cursor="hand2", command=self._rand
        ).pack(side="left", padx=2)
        tk.Button(tb, text="ALL", width=3, font=_f(mono=True,size=8),
            fg="#888888", bg="#1e1e1e", activebackground="#333333",
            relief="flat", bd=0, cursor="hand2", command=self._sel_all
        ).pack(side="left", padx=1)
        tk.Button(tb, text="ACT", width=3, font=_f(mono=True,size=8),
            fg="#888888", bg="#1e1e1e", activebackground="#333333",
            relief="flat", bd=0, cursor="hand2", command=self._sel_active
        ).pack(side="left", padx=1)

    def _build_step_row(self):
        sf = tk.Frame(self, bg=C_PANEL); sf.pack(fill="x", padx=6, pady=(0,3))
        self._step_btns = []
        for i in range(STEPS):
            note   = self.pattern.bass_notes[i]
            active = self.pattern.steps["bass"][i]
            sel    = i in self._sel
            b = tk.Button(sf, text=note[:2], width=2,
                font=_f(mono=True,size=7),
                fg="#090909" if sel else (C_GREEN if active else "#444444"),
                bg=C_GREEN if sel else ("#1a2a1a" if active else "#141414"),
                relief="flat", bd=0, cursor="hand2",
                command=lambda s=i: self._toggle_sel(s))
            b.grid(row=0, column=i, padx=1, pady=1, sticky="ew")
            sf.grid_columnconfigure(i, weight=1)
            self._step_btns.append(b)
        # Beat markers
        for i in range(0, STEPS, 4):
            tk.Frame(sf, bg=C_ACCENT, width=1, height=4).grid(
                row=1, column=i, columnspan=4, sticky="ew")

    def _build_piano(self):
        total_whites = len(WHITES) * N_OCT
        W = total_whites * KW + 2
        H = KH + 4
        self.cv = tk.Canvas(self, width=W, height=H,
                            bg=C_BG, highlightthickness=0, cursor="hand2")
        self.cv.pack(padx=6, pady=(0,6))
        self.cv.bind("<Button-1>", self._click)
        self.cv.bind("<Motion>",   self._hover_move)
        self.cv.bind("<Leave>",    lambda e: self._set_hover(None))
        self._draw_piano()

    # ─── Drawing ──────────────────────────────────

    def _active_notes(self):
        """Set of note names (e.g. 'C2') that are on active steps."""
        return {self.pattern.bass_notes[i]
                for i in range(STEPS) if self.pattern.steps["bass"][i]}

    def _draw_piano(self):
        self.cv.delete("all")
        active = self._active_notes()

        x = 1
        for oct_i in range(1, N_OCT+1):
            for wi, wn in enumerate(WHITES):
                note_full = f"{wn}{oct_i}"
                is_active  = note_full in active
                is_hover   = (self._hover == note_full)
                fill = C_WK_A if is_active else (C_WK_H if is_hover else C_WK)
                tag  = f"key_{note_full}"
                self.cv.create_rectangle(x, 2, x+KW-1, KH+2,
                    fill=fill, outline=C_BORDER, width=1, tags=tag)
                # Note label at bottom of white key
                lbl_col = "#090909" if not is_active else "#003300"
                self.cv.create_text(x+KW//2, KH-6,
                    text=wn if oct_i==2 else ("" if wi>0 else f"{wn}{oct_i}"),
                    fill=lbl_col, font=_f(mono=True,size=7), anchor="center",
                    tags=tag)
                x += KW

        # Black keys (drawn on top)
        x = 1
        for oct_i in range(1, N_OCT+1):
            wx = x
            for wi, wn in enumerate(WHITES):
                if wn in BLACKS_ON:
                    bn = f"{wn}#{oct_i}"
                    is_active = bn in active
                    is_hover  = (self._hover == bn)
                    fill = C_BK_A if is_active else (C_BK_H if is_hover else C_BK)
                    bx = wx + KW - BW//2
                    tag = f"key_{bn}"
                    self.cv.create_rectangle(bx, 2, bx+BW, BH+2,
                        fill=fill, outline="#000000", width=1, tags=tag)
                wx += KW
            x += KW * len(WHITES)

    def _key_at(self, mx, my):
        """Return note_full string for click position, or None."""
        # Check black keys first (on top)
        x = 1
        for oct_i in range(1, N_OCT+1):
            wx = x
            for wi, wn in enumerate(WHITES):
                if wn in BLACKS_ON:
                    bx = wx + KW - BW//2
                    if bx <= mx <= bx+BW and 2 <= my <= BH+2:
                        return f"{wn}#{oct_i}"
                wx += KW
            x += KW * len(WHITES)
        # White keys
        x = 1
        for oct_i in range(1, N_OCT+1):
            for wn in WHITES:
                if x <= mx <= x+KW-1 and 2 <= my <= KH+2:
                    return f"{wn}{oct_i}"
                x += KW

        return None

    # ─── Interaction ──────────────────────────────

    def _click(self, event):
        note = self._key_at(event.x, event.y)
        if not note: return
        if note not in BASS_NOTE_NAMES: return
        # Assign to all selected steps
        targets = self._sel if self._sel else set(range(STEPS))
        for s in targets:
            self.pattern.bass_notes[s] = note
        self._draw_piano()
        self._refresh_step_row()
        self.on_dirty()

    def _hover_move(self, event):
        note = self._key_at(event.x, event.y)
        self._set_hover(note)

    def _set_hover(self, note):
        if note != self._hover:
            self._hover = note
            self._draw_piano()

    def _toggle_sel(self, step):
        if step in self._sel: self._sel.discard(step)
        else:                 self._sel.add(step)
        self._refresh_step_row()

    def _sel_all(self):
        self._sel = set(range(STEPS))
        self._refresh_step_row()

    def _sel_active(self):
        self._sel = {i for i in range(STEPS) if self.pattern.steps["bass"][i]}
        self._refresh_step_row()

    def _set_oct(self, oct):
        self._oct = oct
        for o, b in self._oct_btns.items():
            b.configure(fg=C_GREEN if o==oct else "#444444")
        # Shift selected steps to new octave
        for s in self._sel:
            cur = self.pattern.bass_notes[s]
            root = cur[:-1] if not cur[-2].isdigit() else cur[:-2]
            new  = f"{root}{oct}"
            if new in BASS_NOTE_NAMES:
                self.pattern.bass_notes[s] = new
        self._draw_piano()
        self._refresh_step_row()
        self.on_dirty()

    def _fill_scale(self, scale_name):
        intervals = SCALES.get(scale_name, [0])
        # Use first selected step's note as root, or C+oct
        active_steps = sorted(self._sel or set(range(STEPS)))
        if active_steps:
            root_note = self.pattern.bass_notes[active_steps[0]]
            root_name = root_note[:-1]
        else:
            root_name = "C"
        if root_name not in CHROMATIC: root_name = "C"
        root_idx  = CHROMATIC.index(root_name)
        oct       = self._oct
        scale_notes = []
        for interval in intervals:
            chrom_idx = (root_idx + interval) % 12
            note_oct  = oct + (root_idx + interval) // 12
            note_oct  = min(3, max(1, note_oct))
            full = f"{CHROMATIC[chrom_idx]}{note_oct}"
            if full in BASS_NOTE_NAMES:
                scale_notes.append(full)
        if not scale_notes: return
        for i, s in enumerate(active_steps):
            self.pattern.bass_notes[s] = scale_notes[i % len(scale_notes)]
        self._draw_piano()
        self._refresh_step_row()
        self.on_dirty()

    def _rand(self):
        oct = self._oct
        candidates = [n for n in BASS_NOTE_NAMES if n.endswith(str(oct))]
        for s in (self._sel or set(range(STEPS))):
            self.pattern.bass_notes[s] = np.random.choice(candidates)
        self._draw_piano()
        self._refresh_step_row()
        self.on_dirty()

    def _refresh_step_row(self):
        for i, b in enumerate(self._step_btns):
            note   = self.pattern.bass_notes[i]
            active = self.pattern.steps["bass"][i]
            sel    = i in self._sel
            b.configure(
                text=note[:2] if "#" not in note else note[:3],
                fg="#090909" if sel else (C_GREEN if active else "#444444"),
                bg=C_GREEN if sel else ("#1a2a1a" if active else "#141414"))

    def refresh(self):
        self._draw_piano()
        self._refresh_step_row()
