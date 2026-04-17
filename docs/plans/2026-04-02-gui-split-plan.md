# GUI Split Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Split `gui.py` (~1,800 lines) into focused modules so each maps 1:1 to a future SwiftUI View.

**Architecture:** Extract logical sections from the monolithic `GroovyBoxApp` class into standalone modules. Each module receives references to the shared `Pattern`, callbacks, and tkinter variables. `app_shell.py` becomes the thin coordinator that owns state and wires everything together.

**Tech Stack:** Python 3.10+, customtkinter, tkinter

**Spec:** `docs/2026-04-02-swiftui-migration-design.md` (Phase 1)

---

## File Structure

After the split, the GUI layer will consist of:

| File | Responsibility | Creates/Modifies |
|---|---|---|
| `app_shell.py` | App entry coordination, Pattern ownership, render thread, playback loop | Create |
| `transport_bar.py` | Title bar with logos, play/stop, BPM, groove, pattern style, randomize | Create |
| `seq_grid.py` | Sequencer grid: 6 track rows, inline FX/velocity panels, position bar | Create |
| `sidebar.py` | Save button, CLR button (slim — most content moved to editor tabs) | Create |
| `editor_panel.py` | Tab bar, tab switching, hosts SOUND/PITCH/MIXER/REVERB/DELAY panels | Create |
| `theme.py` | Colors `C`, fonts `F_*`, `_init_fonts()`, `_f()`, `TABS`, `TAB_COL` | Create |
| `gui.py` | Remove — replaced entirely by above modules | Delete |
| `main.py` | Update import from `gui.GroovyBoxApp` to `app_shell.GroovyBoxApp` | Modify |
| `seq_canvas.py` | No changes (already standalone) | Unchanged |
| `matrix_editor.py` | No changes (already standalone) | Unchanged |
| `knob_panel.py` | No changes (already standalone) | Unchanged |
| `param_panel.py` | No changes (already standalone) | Unchanged |
| `piano_grid.py` | No changes (already standalone) | Unchanged |
| `save_menu.py` | No changes (already standalone) | Unchanged |

### Line count estimates

| Module | Approx lines | Source in gui.py |
|---|---|---|
| `theme.py` | ~70 | Lines 1-129 (imports, fonts, colors, constants) |
| `transport_bar.py` | ~120 | `_build_titlebar()` lines 215-372 |
| `seq_grid.py` | ~270 | `_build_seq()`, `_build_inline_fx/vel()`, `_toggle_inline()`, velocity/position methods, lines 374-641 |
| `editor_panel.py` | ~400 | `_build_matrix_editor()`, all `_make_*_panel()`, `_build_*_panel()`, `_switch_tab()`, pitch grid methods, lines 647-989 |
| `sidebar.py` | ~30 | `_build_sidebar()` lines 1165-1189 |
| `app_shell.py` | ~350 | `__init__`, `_build_ui`, interactions, playback, save/export, lines 131-177 + 1239-1796 |

---

## Task 1: Create `theme.py`

**Files:**
- Create: `theme.py`
- Read: `gui.py:1-129` (fonts, colors, constants)

- [ ] **Step 1: Create `theme.py` with colors, font helpers, and constants**

```python
"""theme.py — Shared colors, fonts, and UI constants for Groovy Box."""

import platform as _plat
import customtkinter as ctk


def _f(mono=False, size=10, bold=False):
    """Cross-platform font tuple."""
    s = _plat.system()
    if mono:
        fam = (
            "SF Mono"
            if s == "Darwin"
            else ("Consolas" if s == "Windows" else "DejaVu Sans Mono")
        )
    else:
        fam = (
            "SF Pro Display"
            if s == "Darwin"
            else ("Segoe UI" if s == "Windows" else "Ubuntu")
        )
    w = "bold" if bold else "normal"
    return (fam, size, w) if bold else (fam, size)


F_TITLE = F_HEAD = F_MONO = F_LABEL = F_BIG = F_TRACK = F_SMALL = None


def init_fonts():
    _s = _plat.system()
    _mono = (
        "SF Mono"
        if _s == "Darwin"
        else ("Consolas" if _s == "Windows" else "DejaVu Sans Mono")
    )
    _display = (
        "SF Pro Display"
        if _s == "Darwin"
        else ("Segoe UI" if _s == "Windows" else "Ubuntu")
    )
    _text = (
        "SF Pro Text"
        if _s == "Darwin"
        else ("Segoe UI" if _s == "Windows" else "Ubuntu")
    )
    global F_TITLE, F_HEAD, F_MONO, F_LABEL, F_BIG, F_TRACK, F_SMALL
    F_TITLE = ctk.CTkFont(family=_display, size=22, weight="bold")
    F_HEAD = ctk.CTkFont(family=_display, size=11, weight="bold")
    F_MONO = ctk.CTkFont(family=_mono, size=10)
    F_LABEL = ctk.CTkFont(family=_text, size=9)
    F_BIG = ctk.CTkFont(family=_display, size=22, weight="bold")
    F_TRACK = ctk.CTkFont(family=_mono, size=9, weight="bold")
    F_SMALL = ctk.CTkFont(family=_mono, size=8)


C = {
    "bg": "#090909",
    "panel": "#101010",
    "surface": "#171717",
    "card": "#1e1e1e",
    "border": "#262626",
    "text": "#bebebe",
    "dim": "#444444",
    "accent": "#ff5200",
    "cyan": "#00bfff",
    "green": "#6eff00",
    "yellow": "#ffc800",
    "purple": "#b855ff",
    "orange": "#ff9500",
    "led_off": "#1a1a1a",
    "vel_col": "#ff9500",
}

TABS = ["SOUND", "PITCH", "MIXER", "REVERB", "DELAY"]
TAB_COL = {
    "SOUND": C["accent"],
    "PITCH": C["green"],
    "MIXER": C["cyan"],
    "REVERB": C["purple"],
    "DELAY": C["orange"],
}

ROW_FX = "fx"
ROW_VEL = "vel"
```

- [ ] **Step 2: Verify the module imports cleanly**

Run: `python -c "from theme import C, init_fonts, TABS, TAB_COL, _f, ROW_FX, ROW_VEL; print('ok')"`
Expected: `ok`

- [ ] **Step 3: Commit**

```bash
git add theme.py
git commit -m "refactor: extract theme.py from gui.py (colors, fonts, constants)"
```

---

## Task 2: Create `transport_bar.py`

**Files:**
- Create: `transport_bar.py`
- Read: `gui.py:215-372` (`_build_titlebar`)

- [ ] **Step 1: Create `transport_bar.py`**

```python
"""transport_bar.py — Title bar with logos, transport controls, groove/pattern selectors."""

import os
import tkinter as tk
import customtkinter as ctk

from theme import C, _f, init_fonts as _fonts_ref
import theme

DIR = os.path.dirname(__file__)


class TransportBar:
    """Builds and manages the title/transport bar."""

    def __init__(self, parent, *, bpm_var, groove_var, pat_sty_var,
                 on_play_toggle, on_randomize, on_bpm_change, on_groove_change):
        self.parent = parent
        self.bpm = bpm_var
        self.groove_v = groove_var
        self.pat_sty = pat_sty_var
        self._on_play_toggle = on_play_toggle
        self._on_randomize = on_randomize
        self._on_bpm_change = on_bpm_change
        self._on_groove_change = on_groove_change

        self._play_btn = None
        self._bpm_lbl = None
        self._status = None

        self._build(parent)

    @property
    def play_btn(self):
        return self._play_btn

    @property
    def status_label(self):
        return self._status

    def _build(self, tb):
        from sequencer import GROOVE_STYLES

        # ── Left: drum logo + app name
        try:
            from PIL import Image

            gp = os.path.join(DIR, "logo.png")
            if os.path.exists(gp):
                img = Image.open(gp).resize((46, 46), Image.LANCZOS)
                self._glogo = ctk.CTkImage(
                    light_image=img, dark_image=img, size=(46, 46)
                )
                ctk.CTkLabel(
                    tb, image=self._glogo, text="", bg_color="#101010"
                ).pack(side="left", padx=(10, 6), pady=8)
        except Exception:
            pass
        ctk.CTkLabel(
            tb, text="GROOVY BOX", font=theme.F_TITLE,
            text_color=C["accent"], bg_color="#101010",
        ).pack(side="left", padx=(0, 10), pady=10)

        # ── Right: brand logo + version
        try:
            from PIL import Image

            bp = os.path.join(DIR, "brand_logo.png")
            if os.path.exists(bp):
                img2 = Image.open(bp)
                ow, oh = img2.size
                th = 44
                tw = int(ow * th / oh)
                img2 = img2.resize((tw, th), Image.LANCZOS)
                self._blogo = ctk.CTkImage(
                    light_image=img2, dark_image=img2, size=(tw, th)
                )
                ctk.CTkLabel(
                    tb, image=self._blogo, text="", bg_color="#101010"
                ).pack(side="right", padx=14, pady=9)
        except Exception:
            pass
        ctk.CTkLabel(
            tb, text="v10", font=theme.F_SMALL,
            text_color=C["dim"], bg_color="#101010",
        ).pack(side="right", padx=(0, 6))

        # ── Centre: transport controls
        centre = tk.Frame(tb, bg="#101010")
        centre.pack(side="left", fill="both", expand=True, padx=6)

        # Play/Stop
        self._play_btn = ctk.CTkButton(
            centre, text="▶  PLAY", command=self._on_play_toggle,
            fg_color=C["green"], hover_color="#50cc00",
            text_color="#090909", font=theme.F_HEAD,
            width=110, height=38, corner_radius=4,
        )
        self._play_btn.pack(side="left", padx=(0, 6), pady=6)

        # Randomize
        ctk.CTkButton(
            centre, text="🎲  RAND", command=self._on_randomize,
            fg_color=C["surface"], hover_color=C["border"],
            text_color=C["green"], font=theme.F_HEAD,
            width=96, height=38, corner_radius=4,
        ).pack(side="left", padx=(0, 12), pady=6)

        # BPM number + arrows
        bpm_f = tk.Frame(centre, bg="#101010")
        bpm_f.pack(side="left", pady=6)
        self._bpm_lbl = ctk.CTkLabel(
            bpm_f, text="120", font=theme.F_BIG,
            text_color=C["cyan"], width=56,
        )
        self._bpm_lbl.pack(side="left")
        arr = tk.Frame(bpm_f, bg="#101010")
        arr.pack(side="left", padx=2)
        for sym, d in [("▲", 1), ("▼", -1)]:
            ctk.CTkButton(
                arr, text=sym, width=26, height=18,
                fg_color=C["surface"], hover_color=C["border"],
                text_color=C["text"],
                command=lambda x=d: self._adj_bpm(x),
            ).pack()

        # BPM slider
        ctk.CTkSlider(
            centre, from_=60, to=200, variable=self.bpm,
            button_color=C["cyan"], progress_color=C["cyan"],
            height=14, width=120, command=self._on_bpm,
        ).pack(side="left", padx=(0, 12), pady=6)

        # Separator
        tk.Frame(centre, bg="#282828", width=1, height=40).pack(
            side="left", padx=6, pady=8
        )

        # Groove selector
        ctk.CTkLabel(
            centre, text="GROOVE", font=theme.F_SMALL,
            text_color=C["dim"], bg_color="#101010",
        ).pack(side="left", padx=(0, 3))
        ctk.CTkOptionMenu(
            centre, values=list(GROOVE_STYLES.keys()),
            variable=self.groove_v, width=110, height=30,
            fg_color=C["surface"], button_color=C["accent"],
            button_hover_color=C["border"], text_color=C["text"],
            font=theme.F_SMALL, command=self._on_groove_change,
        ).pack(side="left", padx=(0, 10), pady=6)

        # Pattern style
        ctk.CTkLabel(
            centre, text="PAT", font=theme.F_SMALL,
            text_color=C["dim"], bg_color="#101010",
        ).pack(side="left", padx=(0, 3))
        pf = tk.Frame(centre, bg="#101010")
        pf.pack(side="left", padx=(0, 8), pady=6)
        for lbl, v in [("Rnd", "random"), ("Euc", "euclidean")]:
            ctk.CTkRadioButton(
                pf, text=lbl, value=v, variable=self.pat_sty,
                font=theme.F_SMALL, text_color=C["text"],
                fg_color=C["accent"], width=60,
            ).pack(side="left", padx=2)

        # Status
        self._status = ctk.CTkLabel(
            centre, text="", font=theme.F_SMALL, text_color=C["dim"]
        )
        self._status.pack(side="left", padx=4)

    def _adj_bpm(self, d):
        import numpy as np
        v = float(np.clip(self.bpm.get() + d, 60, 200))
        self.bpm.set(v)
        self._on_bpm(v)

    def _on_bpm(self, val):
        self._bpm_lbl.configure(text=str(int(float(val))))
        self._on_bpm_change(val)

    def set_playing(self, playing):
        if playing:
            self._play_btn.configure(
                text="■  STOP", fg_color=C["accent"],
                hover_color="#c04000", text_color="white",
            )
        else:
            self._play_btn.configure(
                text="▶  PLAY", fg_color=C["green"],
                hover_color="#50cc00", text_color="#090909",
            )
```

- [ ] **Step 2: Verify the module imports cleanly**

Run: `python -c "from transport_bar import TransportBar; print('ok')"`
Expected: `ok`

- [ ] **Step 3: Commit**

```bash
git add transport_bar.py
git commit -m "refactor: extract transport_bar.py from gui.py"
```

---

## Task 3: Create `seq_grid.py`

**Files:**
- Create: `seq_grid.py`
- Read: `gui.py:374-641` (sequencer grid, inline FX/vel, position bar, velocity methods)

- [ ] **Step 1: Create `seq_grid.py`**

```python
"""seq_grid.py — Sequencer grid: 6 track rows with inline FX/velocity panels."""

import tkinter as tk
import customtkinter as ctk
import numpy as np

from theme import C, _f, ROW_FX, ROW_VEL
import theme
from sequencer import TRACKS, STEPS
from seq_canvas import SeqCanvas, TRACK_COL, TLABEL


class SeqGrid:
    """Builds and manages the 6-track sequencer grid with inline panels."""

    def __init__(self, parent, *, pattern, on_toggle, on_open_editor,
                 on_dirty, on_fx_change):
        self.pattern = pattern
        self._on_toggle = on_toggle
        self._on_open_editor = on_open_editor
        self._on_dirty = on_dirty
        self._on_fx_change = on_fx_change

        self._seq_rows: dict[str, SeqCanvas] = {}
        self._inline_open: dict[str, str | None] = {t: None for t in TRACKS}
        self._inline_frames: dict[str, tk.Frame] = {}
        self._fx_sliders: dict[str, ctk.CTkSlider] = {}
        self._vel_cvs: dict[str, tk.Canvas] = {}
        self._vel_min_v: dict[str, tk.DoubleVar] = {}
        self._vel_max_v: dict[str, tk.DoubleVar] = {}
        self._choke_btns: dict = {}

        self._build(parent)

    @property
    def seq_rows(self):
        return self._seq_rows

    @property
    def fx_sliders(self):
        return self._fx_sliders

    def _build(self, parent):
        for track in TRACKS:
            sc = SeqCanvas(
                parent=parent, track=track, pattern=self.pattern,
                on_toggle=self._on_toggle, on_open_editor=self._on_open_editor,
            )
            self._seq_rows[track] = sc
            sc.fx_btn.command = lambda t=track: self.toggle_inline(t, ROW_FX)

            inline = tk.Frame(parent, bg="#101010")
            self._inline_frames[track] = inline
            self._build_inline_fx(inline, track)
            self._build_inline_vel(inline, track)

        self.step_cv = tk.Canvas(parent, height=10, bg="#090909", highlightthickness=0)
        self.step_cv.pack(fill="x", padx=6, pady=(0, 4))
        self.draw_pos(-1)

    def _build_inline_fx(self, parent, track):
        frame = tk.Frame(parent, bg="#171717")
        frame.pack_forget()
        parent._fx_frame = frame

        hdr = tk.Frame(frame, bg="#171717")
        hdr.pack(fill="x", padx=8, pady=(4, 0))
        tk.Label(
            hdr, text=f"  {TLABEL[track]}",
            font=_f(mono=True, size=9, bold=True),
            fg=TRACK_COL[track], bg="#171717",
        ).pack(side="left")
        tk.Label(
            hdr, text="FX SENDS", font=_f(mono=True, size=7),
            fg=C["dim"], bg="#171717",
        ).pack(side="left", padx=(6, 0))

        if track == "openhat":
            choke_on = self.pattern.choke_on.get("openhat", True)
            cv = tk.StringVar(value="⚡ ON" if choke_on else "⚡ OFF")
            cb = tk.Button(
                hdr, textvariable=cv, font=_f(mono=True, size=7),
                fg="#ff9500" if choke_on else "#444444",
                bg="#1a1a1a", relief="flat", bd=0, cursor="hand2",
                command=lambda t=track, v=cv: self._toggle_choke(t, v),
            )
            cb.pack(side="right", padx=6)
            self._choke_btns[track] = {"btn": cb, "var": cv}

        inner = tk.Frame(frame, bg="#171717")
        inner.pack(fill="x", padx=8, pady=4)

        for label, key, col, store in [
            ("REV", f"{track}_wet", C["purple"], "rev"),
            ("DLY", f"{track}_send", C["orange"], "dly"),
            ("VOL", track, TRACK_COL[track], "vol"),
        ]:
            if store == "rev":
                val = self.pattern.reverb.get(key, 0.15)
                lo, hi = 0.0, 0.5
            elif store == "dly":
                val = self.pattern.delay.get(key, 0.0)
                lo, hi = 0.0, 1.0
            else:
                val = self.pattern.gains.get(key, 1.0)
                lo, hi = 0.0, 1.5

            tk.Label(
                inner, text=label, font=_f(mono=True, size=8),
                fg=col, bg="#171717", width=3,
            ).pack(side="left")
            vl = tk.Label(
                inner, text=f"{val:.2f}", font=_f(mono=True, size=8),
                fg=col, bg="#171717", width=4,
            )
            vl.pack(side="left")
            sl = ctk.CTkSlider(
                inner, from_=lo, to=hi, height=14, width=130,
                button_color=col, progress_color=col,
                command=lambda v, s=store, k=key, lbl=vl, t=track: self._on_fx_change(
                    s, t, k, v, lbl
                ),
            )
            sl.set(val)
            sl.pack(side="left", padx=(0, 12))
            self._fx_sliders[f"{store}_{track}"] = sl

    def _build_inline_vel(self, parent, track):
        frame = tk.Frame(parent, bg="#171717")
        frame.pack_forget()
        parent._vel_frame = frame

        ctrl = tk.Frame(frame, bg="#171717")
        ctrl.pack(fill="x", padx=8, pady=(4, 2))
        tk.Label(
            ctrl, text="VEL", font=_f(mono=True, size=8),
            fg=C["orange"], bg="#171717", width=3,
        ).pack(side="left")

        v_min = tk.DoubleVar(value=0.3)
        v_max = tk.DoubleVar(value=1.0)
        self._vel_min_v[track] = v_min
        self._vel_max_v[track] = v_max

        for lbl, var, lo, hi in [("min", v_min, 0.1, 0.9), ("max", v_max, 0.2, 1.0)]:
            tk.Label(
                ctrl, text=lbl, font=_f(mono=True, size=8),
                fg=C["dim"], bg="#171717",
            ).pack(side="left", padx=(8, 2))
            ctk.CTkSlider(
                ctrl, from_=lo, to=hi, variable=var, height=14, width=90,
                button_color=C["orange"], progress_color=C["orange"],
                command=lambda v, t=track: self._clamp_vel(t),
            ).pack(side="left", padx=(0, 6))

        tk.Button(
            ctrl, text="🎲", font=_f(mono=True, size=9),
            fg=C["orange"], bg="#1a1a1a", activebackground="#252525",
            relief="flat", bd=0,
            command=lambda t=track: self._rand_vel(t),
        ).pack(side="left", padx=(4, 0))

        cv = tk.Canvas(frame, height=40, bg="#171717", highlightthickness=0)
        cv.pack(fill="x", padx=8, pady=(0, 4))
        self._vel_cvs[track] = cv
        cv.bind("<Button-1>", lambda e, t=track: self._vel_click(e, t))
        cv.bind("<B1-Motion>", lambda e, t=track: self._vel_click(e, t))
        cv.bind("<Configure>", lambda e, t=track: self.draw_vel_bars(t))

    def toggle_inline(self, track, row_type):
        current = self._inline_open[track]
        inline = self._inline_frames[track]
        if hasattr(inline, "_fx_frame"):
            inline._fx_frame.pack_forget()
        if hasattr(inline, "_vel_frame"):
            inline._vel_frame.pack_forget()
        inline.pack_forget()
        sc = self._seq_rows[track]
        sc.fx_btn.set_active(False)
        if current == row_type:
            self._inline_open[track] = None
        else:
            self._inline_open[track] = row_type
            inline.pack(fill="x", pady=(1, 2))
            if row_type == ROW_FX:
                inline._fx_frame.pack(fill="x")
                sc.fx_btn.set_active(True)

    def draw_vel_bars(self, track):
        cv = self._vel_cvs.get(track)
        if not cv:
            return
        cv.delete("all")
        W = cv.winfo_width()
        H = 40
        if W < 2:
            return
        w = W / STEPS
        col = TRACK_COL[track]
        for i in range(STEPS):
            x = i * w
            vel = self.pattern.velocities[track][i]
            active = self.pattern.steps[track][i]
            fill = col if active else C["dim"]
            bar_h = max(2, int(vel * (H - 4)))
            cv.create_rectangle(x + 1, 0, x + w - 1, H, fill="#1a1a1a", outline="")
            cv.create_rectangle(
                x + 2, H - bar_h, x + w - 2, H - 1, fill=fill, outline=""
            )
            if i % 4 == 0:
                cv.create_line(x, 0, x, 4, fill=C["accent"], width=1)

    def draw_pos(self, step):
        self.step_cv.delete("all")
        W = max(self.step_cv.winfo_width(), 920)
        w = W / STEPS
        for i in range(STEPS):
            x = i * w
            fill = (
                C["accent"] if i == step
                else ("#252525" if i % 4 == 0 else "#141414")
            )
            self.step_cv.create_rectangle(
                x + 1, 1, x + w - 1, 9, fill=fill, outline=""
            )

    def is_vel_open(self, track):
        return self._inline_open.get(track) == ROW_VEL

    def _vel_click(self, event, track):
        cv = self._vel_cvs[track]
        W = cv.winfo_width()
        H = 40
        if W < 2:
            return
        step = int(event.x / (W / STEPS))
        if 0 <= step < STEPS:
            self.pattern.velocities[track][step] = float(
                np.clip(1.0 - event.y / H, 0.0, 1.0)
            )
            self.draw_vel_bars(track)
            self._on_dirty()

    def _rand_vel(self, track):
        lo = self._vel_min_v[track].get()
        hi = self._vel_max_v[track].get()
        self.pattern.randomize_velocities(track, lo, hi)
        self.draw_vel_bars(track)
        self._on_dirty()

    def _clamp_vel(self, track):
        lo = self._vel_min_v[track].get()
        hi = self._vel_max_v[track].get()
        if lo >= hi:
            self._vel_min_v[track].set(max(0.1, hi - 0.1))

    def _toggle_choke(self, track, lbl_var):
        current = self.pattern.choke_on.get(track, True)
        new_val = not current
        self.pattern.choke_on[track] = new_val
        lbl_var.set("⚡ ON" if new_val else "⚡ OFF")
        if track in self._choke_btns:
            self._choke_btns[track]["btn"].configure(
                fg="#ff9500" if new_val else "#444444"
            )
        self._on_dirty()
```

- [ ] **Step 2: Verify the module imports cleanly**

Run: `python -c "from seq_grid import SeqGrid; print('ok')"`
Expected: `ok`

- [ ] **Step 3: Commit**

```bash
git add seq_grid.py
git commit -m "refactor: extract seq_grid.py from gui.py"
```

---

## Task 4: Create `editor_panel.py`

**Files:**
- Create: `editor_panel.py`
- Read: `gui.py:647-989` (matrix editor setup, tab switching, all panel builders, pitch grid)

- [ ] **Step 1: Create `editor_panel.py`**

```python
"""editor_panel.py — Tab bar and SOUND/PITCH/MIXER/REVERB/DELAY editor panels."""

import tkinter as tk
import customtkinter as ctk
import numpy as np

from theme import C, TABS, TAB_COL
import theme
from sequencer import (
    TRACKS, STEPS, BASS_NOTE_NAMES,
    REVERB_RANGES, REVERB_LABELS,
    DEFAULT_DELAY, DELAY_PARAM_RANGES, DELAY_PARAM_LABELS,
)
from seq_canvas import TRACK_COL, TLABEL
from matrix_editor import MatrixEditor
from knob_panel import KnobPanel, FXKnobPanel
from piano_grid import PianoGrid


class EditorPanel:
    """Tab-based editor area: SOUND, PITCH, MIXER, REVERB, DELAY."""

    def __init__(self, parent, *, pattern, sel_track_var, active_tab_var,
                 gains, mutes, on_dirty, on_piano_dirty):
        self.pattern = pattern
        self.sel_track = sel_track_var
        self.active_tab = active_tab_var
        self.gains = gains
        self.mutes = mutes
        self._on_dirty = on_dirty
        self._on_piano_dirty = on_piano_dirty

        self._tab_btns: dict[str, ctk.CTkButton] = {}
        self._mute_btns: dict[str, ctk.CTkButton] = {}
        self._r_sliders: dict[str, ctk.CTkSlider] = {}
        self._r_vlbls: dict[str, ctk.CTkLabel] = {}
        self._d_sliders: dict[str, ctk.CTkSlider] = {}
        self._d_vlbls: dict[str, ctk.CTkLabel] = {}
        self._pitch_btns: list[ctk.CTkButton] = []
        self._matrix = None
        self._param_panel = None
        self._piano = None
        self._reverb_knobs = None
        self._delay_knobs = None
        self._ed_track_lbl = None

        self._build(parent)

    @property
    def matrix(self):
        return self._matrix

    @property
    def r_sliders(self):
        return self._r_sliders

    @property
    def d_sliders(self):
        return self._d_sliders

    @property
    def r_vlbls(self):
        return self._r_vlbls

    @property
    def d_vlbls(self):
        return self._d_vlbls

    def _build(self, parent):
        parent.grid_rowconfigure(0, weight=0)
        parent.grid_rowconfigure(1, weight=2)
        parent.grid_rowconfigure(2, weight=1)
        parent.grid_columnconfigure(0, weight=1)

        # Tab bar
        tabbar = ctk.CTkFrame(parent, fg_color=C["surface"], height=38, corner_radius=0)
        tabbar.grid(row=0, column=0, sticky="ew")
        tabbar.pack_propagate(False)
        self._ed_track_lbl = ctk.CTkLabel(
            tabbar, text="EDITOR  ·  KICK", font=theme.F_HEAD,
            text_color=C["accent"],
        )
        self._ed_track_lbl.pack(side="left", padx=12)
        tbf = ctk.CTkFrame(tabbar, fg_color="transparent")
        tbf.pack(side="right", padx=8)
        for tab in TABS:
            btn = ctk.CTkButton(
                tbf, text=tab, width=70, height=26, corner_radius=3,
                fg_color=C["surface"], text_color=C["dim"],
                font=theme.F_TRACK,
                command=lambda t=tab: self.switch_tab(t),
            )
            btn.pack(side="left", padx=2)
            self._tab_btns[tab] = btn

        # Matrix editor
        mat_wrap = ctk.CTkFrame(parent, fg_color=C["panel"], corner_radius=4)
        mat_wrap.grid(row=1, column=0, sticky="nsew", padx=6, pady=(4, 2))
        mat_wrap.grid_rowconfigure(0, weight=1)
        mat_wrap.grid_columnconfigure(0, weight=1)
        self._matrix = MatrixEditor(mat_wrap, self.pattern, on_dirty=self._on_dirty)
        self._matrix.grid(row=0, column=0, sticky="nsew")

        # Param area
        self._ed_content = ctk.CTkFrame(parent, fg_color="transparent")
        self._ed_content.grid(row=2, column=0, sticky="nsew")
        self._ed_content.grid_rowconfigure(0, weight=1)
        self._ed_content.grid_columnconfigure(0, weight=1)

        for name, builder in [
            ("_sound_panel", self._make_sound_panel),
            ("_pitch_panel", self._make_pitch_panel),
            ("_mixer_panel", self._make_mixer_panel),
            ("_reverb_panel", self._make_reverb_panel),
            ("_delay_panel", self._make_delay_panel),
        ]:
            panel = ctk.CTkFrame(self._ed_content, fg_color="transparent")
            panel.grid(row=0, column=0, sticky="nsew")
            if name in ("_mixer_panel", "_reverb_panel", "_delay_panel"):
                panel.grid_rowconfigure(0, weight=1)
            elif name == "_sound_panel":
                panel.grid_rowconfigure(0, weight=1)
            else:
                panel.grid_rowconfigure(1, weight=1)
            panel.grid_columnconfigure(0, weight=1)
            setattr(self, name, panel)
            builder(panel)

        self.switch_tab("SOUND")
        self.refresh_sound_editor("kick")

    def _make_sound_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._param_panel = KnobPanel(panel, self.pattern, on_dirty=self._on_dirty)
        self._param_panel.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_pitch_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._piano = PianoGrid(panel, self.pattern, on_dirty=self._on_piano_dirty)
        self._piano.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_mixer_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        sf = ctk.CTkScrollableFrame(panel, fg_color="transparent")
        sf.grid(row=0, column=0, sticky="nsew", padx=10, pady=8)
        ctk.CTkLabel(
            sf, text="TRACK LEVELS", font=theme.F_HEAD,
            text_color=C["cyan"],
        ).pack(anchor="w", padx=4, pady=(0, 4))
        for track in TRACKS:
            row = ctk.CTkFrame(sf, fg_color="transparent")
            row.pack(fill="x", pady=2)
            mb = ctk.CTkButton(
                row, text="M", width=24, height=22, corner_radius=3,
                fg_color=C["surface"], hover_color=C["border"],
                text_color=C["dim"], font=theme.F_LABEL,
                command=lambda t=track: self._toggle_mute(t),
            )
            mb.pack(side="right", padx=(2, 0))
            self._mute_btns[track] = mb
            ctk.CTkLabel(
                row, text=TLABEL[track], width=48,
                font=theme.F_TRACK, text_color=TRACK_COL[track],
            ).pack(side="left")
            ctk.CTkSlider(
                row, from_=0, to=1.5, variable=self.gains[track],
                button_color=TRACK_COL[track],
                progress_color=TRACK_COL[track], height=14,
                command=lambda v: self._on_dirty(),
            ).pack(side="left", fill="x", expand=True, padx=4)

    def _make_reverb_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._reverb_knobs = FXKnobPanel(
            panel, self.pattern, "reverb", on_dirty=self._on_dirty,
        )
        self._reverb_knobs.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_delay_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._delay_knobs = FXKnobPanel(
            panel, self.pattern, "delay", on_dirty=self._on_dirty,
        )
        self._delay_knobs.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def switch_tab(self, tab):
        if tab == "PITCH" and self.sel_track.get() != "bass":
            tab = "SOUND"
        self.active_tab.set(tab)
        panels = {
            "SOUND": self._sound_panel,
            "PITCH": self._pitch_panel,
            "MIXER": self._mixer_panel,
            "REVERB": self._reverb_panel,
            "DELAY": self._delay_panel,
        }
        for t, btn in self._tab_btns.items():
            if t not in TABS:
                continue
            if t == "PITCH" and self.sel_track.get() != "bass":
                btn.configure(fg_color=C["surface"], text_color="#2a2a2a")
            else:
                btn.configure(
                    fg_color=TAB_COL[t] if t == tab else C["surface"],
                    text_color="#090909" if t == tab else C["dim"],
                )
        for t, panel in panels.items():
            if t == tab:
                panel.lift()
            else:
                panel.lower()
        if tab == "SOUND":
            self.refresh_sound_editor(self.sel_track.get())
        elif tab == "PITCH":
            self.refresh_pitch_grid()

    def refresh_sound_editor(self, track):
        col = TRACK_COL[track]
        self._ed_track_lbl.configure(
            text=f"EDITOR  ·  {TLABEL[track]}", text_color=col,
        )
        if self._param_panel:
            self._param_panel.set_track(track)

    def refresh_pitch_grid(self):
        if self._piano:
            self._piano.refresh()
        if not self._pitch_btns:
            return
        for step, btn in enumerate(self._pitch_btns):
            note = self.pattern.bass_notes[step]
            active = self.pattern.steps["bass"][step]
            btn.configure(
                text=note,
                fg_color=C["green"] if active else C["card"],
                text_color="#090909" if active else C["green"],
            )

    def _toggle_mute(self, track):
        m = not self.mutes[track].get()
        self.mutes[track].set(m)
        self._mute_btns[track].configure(
            fg_color=C["accent"] if m else C["surface"],
            text_color=C["text"] if m else C["dim"],
        )
        self._on_dirty()
```

- [ ] **Step 2: Verify the module imports cleanly**

Run: `python -c "from editor_panel import EditorPanel; print('ok')"`
Expected: `ok`

- [ ] **Step 3: Commit**

```bash
git add editor_panel.py
git commit -m "refactor: extract editor_panel.py from gui.py"
```

---

## Task 5: Create `sidebar.py`

**Files:**
- Create: `sidebar.py`
- Read: `gui.py:1165-1189` (`_build_sidebar`)

- [ ] **Step 1: Create `sidebar.py`**

```python
"""sidebar.py — Sidebar with save and clear buttons."""

import customtkinter as ctk

from theme import C
import theme


class Sidebar:
    """Builds and manages the right sidebar."""

    def __init__(self, parent, *, on_save, on_clear):
        self._build(parent, on_save=on_save, on_clear=on_clear)

    def _build(self, parent, *, on_save, on_clear):
        ctk.CTkFrame(parent, fg_color="transparent", height=10).pack()
        self._save_btn = ctk.CTkButton(
            parent, text="💾  SAVE", command=on_save,
            fg_color=C["accent"], hover_color="#c04000",
            text_color="white", font=theme.F_HEAD,
            height=38, corner_radius=4,
        )
        self._save_btn.pack(fill="x", padx=10, pady=6)
        ctk.CTkButton(
            parent, text="CLR", command=on_clear,
            fg_color=C["surface"], hover_color=C["border"],
            text_color=C["dim"], font=theme.F_MONO,
            height=32, corner_radius=4,
        ).pack(fill="x", padx=10, pady=4)

    @property
    def save_btn(self):
        return self._save_btn
```

- [ ] **Step 2: Verify the module imports cleanly**

Run: `python -c "from sidebar import Sidebar; print('ok')"`
Expected: `ok`

- [ ] **Step 3: Commit**

```bash
git add sidebar.py
git commit -m "refactor: extract sidebar.py from gui.py"
```

---

## Task 6: Create `app_shell.py` and wire everything together

**Files:**
- Create: `app_shell.py`
- Modify: `main.py` (update import)
- Read: `gui.py` (remaining: `__init__`, `_build_ui`, interactions, playback, save/export)

- [ ] **Step 1: Create `app_shell.py`**

This is the coordinator. It owns `Pattern`, `GaplessPlayer`, and all the interaction/playback logic. It instantiates the extracted modules.

```python
"""app_shell.py — Groovy Box main application shell."""

import copy
import os
import random
import threading
import time
import tkinter as tk
from datetime import datetime
from tkinter import filedialog, messagebox

import customtkinter as ctk
import numpy as np

import synths
from theme import C, init_fonts, ROW_FX, ROW_VEL
import theme
from sequencer import (
    Pattern, STEPS, TRACKS, GROOVE_STYLES, SR, BASS_NOTES, BASS_NOTE_NAMES,
    DEFAULT_DENSITIES, EUCLIDEAN_DEFAULTS,
    random_pattern, euclidean_pattern, render_pattern,
)
from audio_engine import GaplessPlayer, write_wav_file
from seq_canvas import TRACK_COL, TLABEL
from save_menu import (
    SaveMenu, build_drum_midi_events, build_bass_midi_events, _write_midi,
)

from transport_bar import TransportBar
from seq_grid import SeqGrid
from editor_panel import EditorPanel
from sidebar import Sidebar


class GroovyBoxApp:
    def __init__(self, root):
        init_fonts()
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
        self._last_save_dir = None

        self._build_ui()
        threading.Thread(target=self._bg_render, daemon=True).start()

    def _build_ui(self):
        # Title bar / transport
        tb = tk.Frame(self.root, bg="#101010", height=62)
        tb.pack(fill="x")
        tb.pack_propagate(False)
        self._transport = TransportBar(
            tb, bpm_var=self.bpm, groove_var=self.groove_v,
            pat_sty_var=self.pat_sty, on_play_toggle=self._toggle_play,
            on_randomize=self._randomize, on_bpm_change=self._on_bpm,
            on_groove_change=self._on_groove,
        )

        # Sequencer grid
        sf = tk.Frame(self.root, bg="#101010")
        sf.pack(fill="x")
        self._seq_grid = SeqGrid(
            sf, pattern=self.pattern, on_toggle=self._toggle,
            on_open_editor=self._open_editor, on_dirty=self._dirty_set,
            on_fx_change=self._on_fx_change,
        )

        # Bottom: editor + sidebar
        outer = ctk.CTkFrame(self.root, fg_color=C["bg"])
        outer.pack(fill="both", expand=True, padx=8, pady=(4, 0))
        bot = ctk.CTkFrame(outer, fg_color=C["bg"])
        bot.pack(fill="both", expand=True)

        ed_outer = ctk.CTkFrame(bot, fg_color=C["panel"], corner_radius=6)
        ed_outer.pack(side="left", fill="both", expand=True, padx=(0, 4))
        sidebar_frame = ctk.CTkFrame(
            bot, fg_color=C["panel"], corner_radius=6, width=222,
        )
        sidebar_frame.pack(side="right", fill="y")
        sidebar_frame.pack_propagate(False)

        self._editor = EditorPanel(
            ed_outer, pattern=self.pattern, sel_track_var=self.sel_track,
            active_tab_var=self.active_tab, gains=self.gains,
            mutes=self.mutes, on_dirty=self._dirty_set,
            on_piano_dirty=self._on_piano_dirty,
        )
        self._sidebar = Sidebar(
            sidebar_frame, on_save=self._open_save_menu, on_clear=self._clear,
        )

    # ── Interactions ──────────────────────────

    def _toggle(self, track, step):
        self.pattern.steps[track][step] = not self.pattern.steps[track][step]
        self._seq_grid.seq_rows[track].refresh()
        if self._editor.matrix and track == self.sel_track.get():
            self._editor.matrix.refresh()
        if track == "bass" and self.active_tab.get() == "PITCH":
            self._editor.refresh_pitch_grid()
        if self._seq_grid.is_vel_open(track):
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
            if self._seq_grid.is_vel_open(t):
                self.root.after(50, lambda tr=t: self._seq_grid.draw_vel_bars(tr))
        self._dirty_set()

    def _clear(self):
        for t in TRACKS:
            self.pattern.steps[t] = [False] * STEPS
        for sc in self._seq_grid.seq_rows.values():
            sc.refresh()
        if self.active_tab.get() == "PITCH":
            self._editor.refresh_pitch_grid()
        for t in TRACKS:
            if self._seq_grid.is_vel_open(t):
                self._seq_grid.draw_vel_bars(t)
        self._dirty_set()

    def _get_gains(self):
        return {
            t: 0.0 if self.mutes[t].get() else self.gains[t].get()
            for t in TRACKS
        }

    # ── Playback ──────────────────────────────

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
        self._next_bar = None
        self._render_evt = threading.Event()
        self._render_evt.clear()

        def _render_worker():
            while not self._stop_evt.is_set():
                try:
                    snap = copy.deepcopy(self.pattern)
                    audio = render_pattern(
                        snap, bpm=self.bpm.get(), track_gains=self._get_gains()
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

        self.root.after(
            0,
            lambda: self._transport.status_label.configure(text="rendering…"),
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
            100, lambda: self._seq_grid.seq_rows["kick"].set_selected(True)
        )
        self._cache[0] = self._render_now()
        self._dirty = False

    # ── Save/Export ───────────────────────────

    def _open_save_menu(self):
        SaveMenu(self.root, self.root, self._sidebar.save_btn, self)

    def _get_save_dir(self):
        if self._last_save_dir and os.path.isdir(self._last_save_dir):
            return self._last_save_dir
        desk = os.path.join(os.path.expanduser("~"), "Desktop")
        return desk if os.path.isdir(desk) else os.path.expanduser("~")

    def _save_action(self, action):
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
        messagebox.showinfo("Stems Saved", f"Saved {len(saved)} stems in:\n{folder}")

    def _save_kit_wav(self):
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
                    decay=pp["decay"], base_freq=pp["base_freq"],
                    n_partials=max(1, int(pp["n_partials"])),
                    inharmonicity=pp["inharmonicity"],
                    plate_mode=pp["plate_mode"],
                    noise_color=pp["noise_color"], drive=pp["drive"],
                )
            elif track == "clap":
                audio = synths.synth_clap(
                    n_layers=max(1, int(pp["n_layers"])),
                    spread_ms=pp["spread_ms"],
                    layer_decay=pp["layer_decay"],
                    body_decay=pp["body_decay"],
                    body_freq=pp["body_freq"], drive=pp["drive"],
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

    def _save_mix_midi(self):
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
        ts = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = float(self.bpm.get())
        folder = filedialog.askdirectory(
            title="Choose folder for MIDI stems", initialdir=self._get_save_dir()
        )
        if not folder:
            return
        self._last_save_dir = folder
        drum_events = build_drum_midi_events(self.pattern, bpm)
        for track, evts in drum_events.items():
            path = os.path.join(folder, f"midi_{track}_{int(bpm)}bpm_{ts}.mid")
            _write_midi(path, [evts], bpm=bpm)
        bass_events = build_bass_midi_events(self.pattern, bpm)
        if bass_events:
            path = os.path.join(folder, f"midi_bass_{int(bpm)}bpm_{ts}.mid")
            _write_midi(path, [bass_events], bpm=bpm)
        if self._playing:
            self._stop()
        messagebox.showinfo("MIDI Stems Saved", f"Files saved in:\n{folder}")

    def _save_wav(self):
        self._save_mix_wav()
```

- [ ] **Step 2: Update `main.py` to import from `app_shell`**

Replace `from gui import GroovyBoxApp` with `from app_shell import GroovyBoxApp` in `main.py`.

Current `main.py`:
```python
from gui import GroovyBoxApp
```

Change to:
```python
from app_shell import GroovyBoxApp
```

- [ ] **Step 3: Run the app to verify it works**

Run: `python main.py`
Expected: App launches, sequencer grid visible, play/stop works, randomize works, tabs switch correctly.

- [ ] **Step 4: Run all tests**

Run: `python -m pytest tests/ -q`
Expected: All tests pass (tests use sequencer/synths/fx directly, not GUI).

- [ ] **Step 5: Commit**

```bash
git add app_shell.py main.py
git commit -m "refactor: extract app_shell.py and wire up split modules"
```

---

## Task 7: Remove old `gui.py`

**Files:**
- Delete: `gui.py`

- [ ] **Step 1: Verify no remaining imports of `gui.py`**

Run: `grep -r "from gui import\|import gui" --include="*.py" .`
Expected: No matches (only `main.py` previously imported from gui, now updated).

- [ ] **Step 2: Run the app one more time to confirm**

Run: `python main.py`
Expected: App works identically to before the split.

- [ ] **Step 3: Delete `gui.py` and commit**

```bash
git rm gui.py
git commit -m "refactor: remove gui.py — fully replaced by split modules"
```

---

## Task 8: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Mark the gui.py split as done**

Change:
```
- [ ] Split `gui.py` (63 KB) into smaller modules (transport, editor panels, sidebar, etc.)
```
To:
```
- [x] Split `gui.py` (63 KB) into smaller modules (transport, editor panels, sidebar, etc.)
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: mark gui.py split as done in TODO"
```
