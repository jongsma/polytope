"""
param_panel.py — Vertical-bar parameter editor.
Each parameter = a tall narrow bar (like a velocity fader).
Parameters grouped by category with colour coding.
Drag up/down to change value. Double-click to reset to default.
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
from sequencer import DEFAULT_PARAMS, PARAM_RANGES, PARAM_LABELS

# Category definitions per track
CATEGORIES = {
    "kick": [
        ("PITCH",   "#ff7722", ["body_freq","pitch_drop","pitch_time"]),
        ("BODY",    "#ff5200", ["body_decay","sub_level","hp_freq"]),
        ("CLICK",   "#ffaa44", ["click_tone","click_decay","click_level"]),
        ("FM/ANA",  "#ff6622", ["fm_ratio","fm_depth","fm_decay","analog_mix","analog_noise"]),
        ("CHARACTER","#ff3300",["drive","asym","tone_fold"]),
    ],
    "snare": [
        ("HEAD",    "#ffcc00", ["head_freq","head_freq2","coupling"]),
        ("DECAY",   "#ddaa00", ["head_decay","wire_decay","body_mode"]),
        ("WIRE",    "#ffee55", ["wire_tone","wire_mix","fold_amt"]),
        ("FM/ANA",  "#ff9933", ["fm_ratio","fm_depth","fm_decay","analog_mix"]),
        ("CROSS-MOD","#ffbb55",["am_depth","rm_depth"]),
        ("CHARACTER","#cc8800",["drive"]),
    ],
    "hihat": [
        ("PITCH",   "#22bbff", ["base_freq","n_partials","inharmonicity"]),
        ("TEXTURE", "#0099dd", ["plate_mode","noise_color"]),
        ("DECAY",   "#55ddff", ["decay"]),
        ("CHARACTER","#0077bb",["drive"]),
    ],
    "openhat": [
        ("PITCH",   "#44ddff", ["base_freq","n_partials","inharmonicity"]),
        ("TEXTURE", "#22bbee", ["plate_mode","noise_color"]),
        ("DECAY",   "#66eeff", ["decay"]),
        ("CHARACTER","#1199cc",["drive"]),
    ],
    "clap": [
        ("LAYERS",  "#cc66ff", ["n_layers","spread_ms","layer_decay"]),
        ("BODY",    "#aa44ee", ["body_decay","body_freq"]),
        ("CHARACTER","#dd88ff",["drive","fold_amt"]),
    ],
    "bass": [
        ("PITCH",   "#88ff22", ["pitch_bend","bend_time"]),
        ("STRING",  "#6eff00", ["ks_feedback","ks_brightness","harmonics"]),
        ("SUB",     "#aaff44", ["sub_level","sub_decay"]),
        ("BODY",    "#55cc00", ["body_decay","lp_cutoff"]),
        ("CHARACTER","#44aa00",["drive","asym"]),
    ],
}

TRACK_COL = {
    "kick":"#ff5200","snare":"#ffc800","hihat":"#00bfff",
    "openhat":"#33ddff","clap":"#b855ff","bass":"#6eff00",
}

BAR_W    = 38    # width of each parameter bar
BAR_GAP  = 4     # gap between bars
CAT_GAP  = 12    # gap between categories
PANEL_H  = 180   # total panel height
LABEL_H  = 28    # bottom label area
BAR_H    = PANEL_H - LABEL_H - 8  # actual bar height

C_BG     = "#0d0d0d"
C_PANEL  = "#111111"
C_BORDER = "#222222"
C_TEXT   = "#888888"
C_DIM    = "#333333"


def _darken(h, f=0.35):
    h=h.lstrip('#'); r,g,b=int(h[0:2],16),int(h[2:4],16),int(h[4:6],16)
    return f"#{min(255,int(r*f)):02x}{min(255,int(g*f)):02x}{min(255,int(b*f)):02x}"

def _lighten(h, f=1.5):
    h=h.lstrip('#'); r,g,b=int(h[0:2],16),int(h[2:4],16),int(h[4:6],16)
    return f"#{min(255,int(r*f)):02x}{min(255,int(g*f)):02x}{min(255,int(b*f)):02x}"


class ParamPanel(tk.Frame):
    """
    Horizontal row of vertical parameter bars.
    Bars are grouped into categories with a coloured header.
    """

    def __init__(self, parent, pattern, on_dirty, **kwargs):
        super().__init__(parent, bg=C_PANEL, **kwargs)
        self.pattern  = pattern
        self.on_dirty = on_dirty
        self._track   = "kick"
        self._drag_param = None
        self._drag_y0    = 0
        self._drag_val0  = 0.0
        self._hover_param= None

        # Canvas fills the frame
        self.cv = tk.Canvas(self, height=PANEL_H, bg=C_BG,
                            highlightthickness=0, cursor="sb_v_double_arrow")
        self.cv.pack(fill="both", expand=True)
        self.cv.bind("<Button-1>",        self._press)
        self.cv.bind("<B1-Motion>",       self._drag)
        self.cv.bind("<ButtonRelease-1>", self._release)
        self.cv.bind("<Double-Button-1>", self._reset)
        self.cv.bind("<Motion>",          self._hover)
        self.cv.bind("<Configure>",       lambda e: self._redraw())

    # ── Public ────────────────────────────────────────────

    def set_track(self, track):
        self._track = track
        self._redraw()

    def refresh(self):
        self._redraw()

    # ── Layout ────────────────────────────────────────────

    def _layout(self):
        """Returns list of (x, param_name, cat_col, cat_label) for current track."""
        cats = CATEGORIES.get(self._track, [])
        items = []
        x = CAT_GAP
        for cat_label, cat_col, params in cats:
            cat_start = x
            for i, param in enumerate(params):
                items.append((x, param, cat_col, cat_label if i==0 else None, cat_start))
                x += BAR_W + BAR_GAP
            x += CAT_GAP - BAR_GAP
        return items

    def _param_at(self, px):
        for x, param, col, _, _ in self._layout():
            if x <= px <= x + BAR_W:
                return param, col
        return None, None

    # ── Drawing ───────────────────────────────────────────

    def _redraw(self):
        self.cv.delete("all")
        W = self.cv.winfo_width()
        if W < 4: return

        track  = self._track
        cats   = CATEGORIES.get(track, [])
        params = self.pattern.params[track]
        ranges = PARAM_RANGES[track]
        items  = self._layout()

        # Category background bands
        cat_x = {}
        for cat_lbl, cat_col, ps in cats:
            xs = [x for x, p, c, cl, _ in items if p in ps]
            if xs:
                x1 = min(xs) - BAR_GAP//2
                x2 = max(xs) + BAR_W + BAR_GAP//2
                self.cv.create_rectangle(x1, 0, x2, PANEL_H,
                    fill=_darken(cat_col, 0.08), outline="")
                # Category label at top
                self.cv.create_text((x1+x2)//2, 7,
                    text=cat_lbl, fill=_darken(cat_col, 0.7),
                    font=_f(mono=True,size=7,bold=True), anchor="center")
                # Top border line
                self.cv.create_line(x1, 14, x2, 14,
                    fill=_darken(cat_col, 0.4), width=1)

        # Parameter bars
        for x, param, col, _, _ in items:
            val = params.get(param, 0.0)
            lo, hi = ranges.get(param, (0.0, 1.0))
            norm = np.clip((val - lo) / (hi - lo + 1e-9), 0.0, 1.0)

            y_top = 18
            y_bot = PANEL_H - LABEL_H
            bar_full_h = y_bot - y_top
            bar_h = max(2, int(bar_full_h * norm))

            is_hover = (param == self._hover_param)
            bar_col  = _lighten(col, 1.2) if is_hover else col
            bg_col   = _darken(col, 0.12)

            # Background track
            self.cv.create_rectangle(x, y_top, x+BAR_W, y_bot,
                fill=bg_col, outline=C_BORDER, width=1)

            # Filled bar (bottom up)
            if bar_h > 1:
                self.cv.create_rectangle(x+2, y_bot-bar_h, x+BAR_W-2, y_bot-1,
                    fill=bar_col, outline="")

            # Value text inside bar (top of fill)
            fmt = _fmt_val(val, lo, hi)
            self.cv.create_text(x+BAR_W//2, y_bot-bar_h-8,
                text=fmt, fill=bar_col if not is_hover else "#ffffff",
                font=_f(mono=True,size=7), anchor="center")

            # Parameter label below bar
            short = PARAM_LABELS.get(param, param)
            # Wrap long labels
            if len(short) > 8: short = short[:8]
            self.cv.create_text(x+BAR_W//2, y_bot+6,
                text=short, fill=col,
                font=_f(mono=True,size=7), anchor="n")

            # Drag indicator (if being dragged)
            if param == self._drag_param:
                self.cv.create_rectangle(x, y_top, x+BAR_W, y_bot,
                    fill="", outline="#ffffff", width=1)

        # Random button
        self.cv.create_text(W-12, 8, text="🎲",
            font=_f(mono=True,size=10), fill="#555555", anchor="ne",
            tags="rand_btn")
        self.cv.tag_bind("rand_btn", "<Button-1>", self._rand_all)

    # ── Interaction ───────────────────────────────────────

    def _press(self, event):
        param, col = self._param_at(event.x)
        if not param: return
        self._drag_param = param
        self._drag_y0    = event.y
        lo, hi = PARAM_RANGES[self._track].get(param, (0.0,1.0))
        self._drag_val0  = self.pattern.params[self._track].get(param, lo)

    def _drag(self, event):
        if not self._drag_param: return
        param = self._drag_param
        track = self._track
        lo, hi = PARAM_RANGES[track].get(param, (0.0,1.0))
        dy     = self._drag_y0 - event.y
        sens   = (hi - lo) / (BAR_H * 1.8)
        new_val = float(np.clip(self._drag_val0 + dy*sens, lo, hi))
        # Integer params
        if param in ("n_partials","n_layers"):
            new_val = float(round(new_val))
        self.pattern.params[track][param] = new_val
        self._redraw()
        self.on_dirty()

    def _release(self, event):
        self._drag_param = None

    def _reset(self, event):
        """Double-click: reset to default value."""
        param, _ = self._param_at(event.x)
        if not param: return
        default = DEFAULT_PARAMS.get(self._track,{}).get(param)
        if default is not None:
            self.pattern.params[self._track][param] = float(default)
            self._redraw()
            self.on_dirty()

    def _hover(self, event):
        param, _ = self._param_at(event.x)
        if param != self._hover_param:
            self._hover_param = param
            self._redraw()

    def _rand_all(self, event=None):
        track = self._track
        for param, (lo,hi) in PARAM_RANGES[track].items():
            if param in ("n_partials","n_layers"):
                val = float(np.random.randint(int(lo), int(hi)+1))
            else:
                val = float(np.random.uniform(lo, hi))
            self.pattern.params[track][param] = val
        self._redraw()
        self.on_dirty()


def _fmt_val(val, lo, hi):
    """Format value for display inside bar."""
    rng = hi - lo
    if rng <= 1.0:    return f"{val:.2f}"
    elif rng <= 10.0: return f"{val:.1f}"
    elif rng > 1000:  return f"{val:.0f}"
    else:             return f"{val:.1f}"
