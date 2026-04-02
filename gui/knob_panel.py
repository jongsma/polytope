"""
knob_panel.py — Rotary knob parameter editor.
All drawn on tk.Canvas — zero widget overhead.

Layout: categories as coloured groups, knobs in a single row.
Drag vertical to change value. Double-click to reset.
Hover shows value tooltip.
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
import math
from sequencer import DEFAULT_PARAMS, PARAM_RANGES, PARAM_LABELS
from gui.param_panel import CATEGORIES   # reuse category definitions

TRACK_COL = {
    "kick":"#ff5200","snare":"#ffc800","hihat":"#00bfff",
    "openhat":"#33ddff","clap":"#b855ff","bass":"#6eff00",
}

KNOB_R   = 18    # knob radius px
KNOB_W   = 48    # cell width per knob
KNOB_H   = 72    # cell height (knob + label + value)
CAT_GAP  = 14    # gap between categories
PAD_X    = 10    # left/right padding
PAD_Y    = 8     # top padding
ARC_START= 135   # 7-o-clock start, gap at BOTTOM
ARC_RANGE= 270   # 270° travel to 5-o-clock

C_BG     = "#0d0d0d"
C_PANEL  = "#111111"
C_TRACK  = "#1a1a1a"   # knob track ring background
C_TEXT   = "#777777"
C_DIM    = "#333333"
C_TIP    = "#222222"   # tooltip background


def _darken(h, f=0.35):
    h=h.lstrip('#'); r,g,b=int(h[0:2],16),int(h[2:4],16),int(h[4:6],16)
    return f"#{min(255,int(r*f)):02x}{min(255,int(g*f)):02x}{min(255,int(b*f)):02x}"

def _lighten(h, f=1.4):
    h=h.lstrip('#'); r,g,b=int(h[0:2],16),int(h[2:4],16),int(h[4:6],16)
    return f"#{min(255,int(r*f)):02x}{min(255,int(g*f)):02x}{min(255,int(b*f)):02x}"

def _fmt(val, lo, hi):
    rng = hi - lo
    if rng == 0: return "0"
    if rng <= 2:    return f"{val:.2f}"
    elif rng <= 20: return f"{val:.1f}"
    else:           return f"{int(round(val))}"

def _deg2rad(d):
    return d * math.pi / 180.0


class KnobPanel(tk.Frame):
    """Single-row rotary knob panel for synthesizer parameters."""

    PANEL_H = KNOB_H + PAD_Y * 2 + 16   # total panel height

    def __init__(self, parent, pattern, on_dirty, **kwargs):
        super().__init__(parent, bg=C_PANEL,
                         height=self.PANEL_H, **kwargs)
        self.pack_propagate(False)
        self.pattern  = pattern
        self.on_dirty = on_dirty
        self._track   = "kick"

        # Interaction state
        self._drag_param  = None
        self._drag_y0     = 0
        self._drag_val0   = 0.0
        self._hover_param = None
        self._tooltip_id  = None

        self.cv = tk.Canvas(self, bg=C_BG, highlightthickness=0,
                            cursor="sb_v_double_arrow")
        self.cv.pack(fill="both", expand=True)

        self.cv.bind("<Button-1>",        self._press)
        self.cv.bind("<B1-Motion>",       self._drag)
        self.cv.bind("<ButtonRelease-1>", self._release)
        self.cv.bind("<Double-Button-1>", self._reset)
        self.cv.bind("<Motion>",          self._motion)
        self.cv.bind("<Leave>",           self._leave)
        self.cv.bind("<Configure>",       lambda e: self._redraw())

    # ── Public ─────────────────────────────────────────

    def set_track(self, track):
        self._track = track
        self._drag_param = None
        self._hover_param = None
        self._redraw()

    def refresh(self):
        self._redraw()

    # ── Layout ─────────────────────────────────────────

    def _layout(self):
        """Returns list of (cx, cy, param, cat_col, cat_label_here)."""
        cats  = CATEGORIES.get(self._track, [])
        items = []
        x = PAD_X
        for cat_lbl, cat_col, params in cats:
            for i, param in enumerate(params):
                cx = x + KNOB_W // 2
                cy = PAD_Y + KNOB_H // 2
                items.append((cx, cy, param, cat_col,
                               cat_lbl if i == 0 else None))
                x += KNOB_W
            x += CAT_GAP
        return items

    def _total_width(self):
        cats  = CATEGORIES.get(self._track, [])
        total = PAD_X * 2
        for _, _, ps in cats:
            total += len(ps) * KNOB_W + CAT_GAP
        return total

    def _param_at(self, px, py):
        for cx, cy, param, col, _ in self._layout():
            if abs(px - cx) < KNOB_W//2:
                return param, col
        return None, None

    # ── Drawing ────────────────────────────────────────

    def _draw_knob(self, cx, cy, param, col, cat_col):
        track  = self._track
        val    = self.pattern.params[track].get(param, 0.0)
        lo, hi = PARAM_RANGES[track].get(param, (0.0, 1.0))
        norm   = float(np.clip((val - lo) / (hi - lo + 1e-9), 0.0, 1.0))

        is_hover = (param == self._hover_param)
        is_drag  = (param == self._drag_param)
        r        = KNOB_R

        # ── Category colour ring (outer)
        ring_col = _darken(cat_col, 0.45)
        self.cv.create_oval(cx-r-4, cy-r-4, cx+r+4, cy+r+4,
            fill=ring_col, outline="")

        # ── Knob body
        body_col = _darken(col, 0.22) if not is_hover else _darken(col, 0.35)
        self.cv.create_oval(cx-r, cy-r, cx+r, cy+r,
            fill=body_col, outline="")

        # ── Arc track (grey background arc)
        start_deg = ARC_START
        self._draw_arc(cx, cy, r-4, start_deg, ARC_RANGE,
                       C_DIM, width=3)

        # ── Arc fill (value)
        fill_deg = norm * ARC_RANGE
        if fill_deg > 1:
            arc_col = col if not is_drag else _lighten(col, 1.3)
            self._draw_arc(cx, cy, r-4, start_deg, fill_deg,
                           arc_col, width=3)

        # ── Pointer line
        pointer_angle = _deg2rad(start_deg + fill_deg)
        px2 = cx + (r-5) * math.cos(pointer_angle)
        py2 = cy - (r-5) * math.sin(pointer_angle)
        self.cv.create_line(cx, cy, px2, py2,
            fill="#ffffff" if is_drag else "#cccccc",
            width=2, capstyle="round")

        # ── Centre dot
        dot_r = 3
        self.cv.create_oval(cx-dot_r, cy-dot_r, cx+dot_r, cy+dot_r,
            fill=col, outline="")

        # ── Value below knob (small)
        fmt = _fmt(val, lo, hi)
        vy  = cy + r + 5
        self.cv.create_text(cx, vy,
            text=fmt,
            fill=col if is_hover else C_TEXT,
            font=_f(mono=True,size=7), anchor="n")

        # ── Parameter label (bottom)
        lbl = PARAM_LABELS.get(param, param)
        if len(lbl) > 7: lbl = lbl[:7]
        ly  = vy + 13
        self.cv.create_text(cx, ly,
            text=lbl,
            fill=_darken(cat_col, 0.8) if not is_hover else cat_col,
            font=_f(mono=True,size=7), anchor="n")

    def _draw_arc(self, cx, cy, r, start_deg, extent_deg, colour, width=2):
        """Draw an arc using line segments (reliable on all platforms)."""
        if extent_deg < 0.5: return
        steps  = max(12, int(extent_deg / 3))
        points = []
        for i in range(steps + 1):
            a   = _deg2rad(start_deg + i * extent_deg / steps)
            px  = cx + r * math.cos(a)
            py  = cy - r * math.sin(a)
            points.extend([px, py])
        if len(points) >= 4:
            self.cv.create_line(*points, fill=colour,
                                width=width, smooth=True, capstyle="round")

    def _redraw(self):
        self.cv.delete("all")
        W = self.cv.winfo_width()
        H = self.cv.winfo_height()
        if W < 4: return

        cats  = CATEGORIES.get(self._track, [])
        items = self._layout()

        # ── Category background bands + labels
        x = PAD_X
        for cat_lbl, cat_col, params in cats:
            bx1 = x - 4
            bx2 = x + len(params) * KNOB_W + 2
            self.cv.create_rectangle(bx1, 2, bx2, H-2,
                fill=_darken(cat_col, 0.06), outline="")
            # Top label
            mid = (bx1 + bx2) // 2
            self.cv.create_text(mid, 8,
                text=cat_lbl,
                fill=_darken(cat_col, 0.7),
                font=_f(mono=True,size=7,bold=True), anchor="center")
            # Top accent line
            self.cv.create_line(bx1+2, 14, bx2-2, 14,
                fill=_darken(cat_col, 0.5), width=1)
            x += len(params) * KNOB_W + CAT_GAP

        # ── Knobs
        for cx, cy, param, col, cat_lbl in items:
            self._draw_knob(cx, cy + 8, param, col, col)

        # ── Random button top-right
        self.cv.create_text(W - 8, 8,
            text="🎲", font=_f(mono=True,size=10),
            fill="#555555", anchor="ne", tags="rand_btn")
        self.cv.tag_bind("rand_btn", "<Button-1>",
                         lambda e: self._rand_all())

    # ── Interaction ────────────────────────────────────

    def _press(self, event):
        param, col = self._param_at(event.x, event.y)
        if not param: return
        self._drag_param = param
        self._drag_y0    = event.y
        lo, hi = PARAM_RANGES[self._track].get(param, (0.0, 1.0))
        self._drag_val0  = self.pattern.params[self._track].get(param, lo)

    def _drag(self, event):
        if not self._drag_param: return
        param = self._drag_param
        track = self._track
        lo, hi = PARAM_RANGES[track].get(param, (0.0, 1.0))
        dy   = self._drag_y0 - event.y
        # Sensitivity: full range = 120px drag
        sens = (hi - lo) / 120.0
        # Shift key = fine control
        if event.state & 0x0001:   # Shift held
            sens *= 0.1
        new_val = float(np.clip(self._drag_val0 + dy * sens, lo, hi))
        if param in ("n_partials", "n_layers"):
            new_val = float(round(new_val))
        self.pattern.params[track][param] = new_val
        self._redraw()
        self.on_dirty()

    def _release(self, event):
        self._drag_param = None

    def _reset(self, event):
        param, _ = self._param_at(event.x, event.y)
        if not param: return
        default = DEFAULT_PARAMS.get(self._track, {}).get(param)
        if default is not None:
            self.pattern.params[self._track][param] = float(default)
            self._redraw()
            self.on_dirty()

    def _motion(self, event):
        param, _ = self._param_at(event.x, event.y)
        if param != self._hover_param:
            self._hover_param = param
            self._redraw()

    def _leave(self, event):
        self._hover_param = None
        self._redraw()

    def _rand_all(self):
        track = self._track
        for param, (lo, hi) in PARAM_RANGES[track].items():
            if param in ("n_partials", "n_layers"):
                val = float(np.random.randint(int(lo), int(hi)+1))
            else:
                val = float(np.random.uniform(lo, hi))
            self.pattern.params[track][param] = val
        self._redraw()
        self.on_dirty()


# ══════════════════════════════════════════════════════════════
#  FX Knob Panel — for REVERB and DELAY parameters
# ══════════════════════════════════════════════════════════════

FX_CATEGORIES = {
    "reverb": [
        ("SEND",    "#b855ff", ["kick_wet","snare_wet","hihat_wet",
                                "openhat_wet","clap_wet","bass_wet"]),
        ("SPACE",   "#9933cc", ["rt60","pre_delay_ms","diffusion"]),
    ],
    "delay": [
        ("SEND",    "#ff9500", ["kick_send","snare_send","hihat_send",
                                "openhat_send","clap_send","bass_send"]),
        ("TIMING",  "#cc7700", ["time_ratio","feedback","wet"]),
    ],
}

FX_RANGES = {
    "reverb": {
        "kick_wet":(0.0,0.5),"snare_wet":(0.0,0.5),"hihat_wet":(0.0,0.5),
        "openhat_wet":(0.0,0.5),"clap_wet":(0.0,0.5),"bass_wet":(0.0,0.4),
        "rt60":(0.1,4.0),"pre_delay_ms":(0,60),"diffusion":(0.1,1.0),
    },
    "delay": {
        "kick_send":(0.0,1.0),"snare_send":(0.0,1.0),"hihat_send":(0.0,1.0),
        "openhat_send":(0.0,1.0),"clap_send":(0.0,1.0),"bass_send":(0.0,1.0),
        "time_ratio":(0.125,2.0),"feedback":(0.0,0.85),"wet":(0.0,1.0),
    },
}

FX_LABELS = {
    "kick_wet":"Kick","snare_wet":"Snare","hihat_wet":"HiHat",
    "openhat_wet":"Open","clap_wet":"Clap","bass_wet":"Bass",
    "rt60":"RT60","pre_delay_ms":"Pre-dly","diffusion":"Diffuse",
    "kick_send":"Kick","snare_send":"Snare","hihat_send":"HiHat",
    "openhat_send":"Open","clap_send":"Clap","bass_send":"Bass",
    "time_ratio":"Time","feedback":"Feedbk","wet":"Wet",
}

FX_DEFAULTS = {
    "reverb": {
        "kick_wet":0.06,"snare_wet":0.18,"hihat_wet":0.12,
        "openhat_wet":0.22,"clap_wet":0.20,"bass_wet":0.05,
        "rt60":0.9,"pre_delay_ms":12,"diffusion":0.7,
    },
    "delay": {
        "kick_send":0.0,"snare_send":0.0,"hihat_send":0.15,
        "openhat_send":0.10,"clap_send":0.08,"bass_send":0.0,
        "time_ratio":0.5,"feedback":0.35,"wet":0.25,
    },
}

TRACK_SEND_COL = {
    "kick_wet":"#ff5200","snare_wet":"#ffc800","hihat_wet":"#00bfff",
    "openhat_wet":"#33ddff","clap_wet":"#b855ff","bass_wet":"#6eff00",
    "kick_send":"#ff5200","snare_send":"#ffc800","hihat_send":"#00bfff",
    "openhat_send":"#33ddff","clap_send":"#b855ff","bass_send":"#6eff00",
}


class FXKnobPanel(tk.Frame):
    """Knob panel for REVERB or DELAY FX parameters."""

    PANEL_H = KNOB_H + PAD_Y * 2 + 20

    def __init__(self, parent, pattern, fx_type, on_dirty, **kwargs):
        super().__init__(parent, bg=C_PANEL, height=self.PANEL_H, **kwargs)
        self.pack_propagate(False)
        self.pattern  = pattern
        self.fx_type  = fx_type   # "reverb" or "delay"
        self.on_dirty = on_dirty

        self._drag_param  = None
        self._drag_y0     = 0
        self._drag_val0   = 0.0
        self._hover_param = None

        self.cv = tk.Canvas(self, bg=C_BG, highlightthickness=0,
                            cursor="sb_v_double_arrow")
        self.cv.pack(fill="both", expand=True)
        self.cv.bind("<Button-1>",        self._press)
        self.cv.bind("<B1-Motion>",       self._drag)
        self.cv.bind("<ButtonRelease-1>", self._release)
        self.cv.bind("<Double-Button-1>", self._reset)
        self.cv.bind("<Motion>",          self._motion)
        self.cv.bind("<Leave>",           self._leave)
        self.cv.bind("<Configure>",       lambda e: self._redraw())

    def _store(self):
        return self.pattern.reverb if self.fx_type=="reverb" else self.pattern.delay

    def _layout(self):
        cats  = FX_CATEGORIES[self.fx_type]
        items = []
        x = PAD_X
        for cat_lbl, cat_col, params in cats:
            for i, param in enumerate(params):
                cx = x + KNOB_W // 2
                cy = PAD_Y + KNOB_H // 2
                items.append((cx, cy, param, cat_col,
                               cat_lbl if i==0 else None))
                x += KNOB_W
            x += CAT_GAP
        return items

    def _param_at(self, px, py):
        for cx, cy, param, col, _ in self._layout():
            if abs(px-cx) < KNOB_W//2: return param, col
        return None, None

    def refresh(self): self._redraw()

    def _redraw(self):
        self.cv.delete("all")
        W = self.cv.winfo_width()
        if W < 4: return

        cats  = FX_CATEGORIES[self.fx_type]
        store = self._store()
        items = self._layout()

        # Category bands
        x = PAD_X
        for cat_lbl, cat_col, params in cats:
            bx1 = x-4; bx2 = x+len(params)*KNOB_W+2
            H   = self.cv.winfo_height() or self.PANEL_H
            self.cv.create_rectangle(bx1, 2, bx2, H-2,
                fill=_darken(cat_col, 0.06), outline="")
            mid = (bx1+bx2)//2
            self.cv.create_text(mid, 8, text=cat_lbl,
                fill=_darken(cat_col, 0.7),
                font=_f(mono=True,size=7,bold=True), anchor="center")
            self.cv.create_line(bx1+2, 14, bx2-2, 14,
                fill=_darken(cat_col, 0.5), width=1)
            x += len(params)*KNOB_W + CAT_GAP

        # Knobs
        for cx, cy, param, cat_col, _ in items:
            val    = store.get(param, 0.0)
            lo, hi = FX_RANGES[self.fx_type][param]
            norm   = float(np.clip((val-lo)/(hi-lo+1e-9), 0, 1))
            is_hover = (param==self._hover_param)
            is_drag  = (param==self._drag_param)
            r     = KNOB_R
            ky    = cy + 8

            # Use per-track colour for send knobs, category colour for others
            col = TRACK_SEND_COL.get(param, cat_col)

            # Outer ring
            self.cv.create_oval(cx-r-4, ky-r-4, cx+r+4, ky+r+4,
                fill=_darken(cat_col,0.45), outline="")
            # Body
            body_col = _darken(col,0.22) if not is_hover else _darken(col,0.38)
            self.cv.create_oval(cx-r, ky-r, cx+r, ky+r,
                fill=body_col, outline="")
            # Arc track
            self._arc(cx, ky, r-4, ARC_START, ARC_RANGE, C_DIM, 3)
            # Arc fill
            if norm > 0.005:
                arc_col = col if not is_drag else _lighten(col,1.3)
                self._arc(cx, ky, r-4, ARC_START, norm*ARC_RANGE, arc_col, 3)
            # Pointer
            import math
            a = _deg2rad(ARC_START + norm*ARC_RANGE)
            self.cv.create_line(cx, ky,
                cx+(r-5)*math.cos(a), ky-(r-5)*math.sin(a),
                fill="#ffffff" if is_drag else "#cccccc", width=2,
                capstyle="round")
            # Centre dot
            self.cv.create_oval(cx-3, ky-3, cx+3, ky+3, fill=col, outline="")
            # Value
            fmt = f"{val:.2f}" if (hi-lo)<=2 else (f"{int(val)}" if (hi-lo)>20 else f"{val:.1f}")
            self.cv.create_text(cx, ky+r+5, text=fmt,
                fill=col if is_hover else C_TEXT,
                font=_f(mono=True,size=7), anchor="n")
            # Label
            lbl = FX_LABELS.get(param, param)
            self.cv.create_text(cx, ky+r+17, text=lbl,
                fill=_darken(col,0.9) if is_hover else _darken(col,0.6),
                font=_f(mono=True,size=7), anchor="n")

        # Random button
        self.cv.create_text(W-8, 8, text="🎲",
            font=_f(size=10), fill="#555555", anchor="ne", tags="rand")
        self.cv.tag_bind("rand","<Button-1>", lambda e: self._rand_all())

    def _arc(self, cx, cy, r, start, extent, col, w):
        import math
        if extent < 0.5: return
        steps = max(12, int(extent/3))
        pts = []
        for i in range(steps+1):
            a = _deg2rad(start + i*extent/steps)
            pts += [cx+r*math.cos(a), cy-r*math.sin(a)]
        if len(pts) >= 4:
            self.cv.create_line(*pts, fill=col, width=w,
                                smooth=True, capstyle="round")

    def _press(self, event):
        param, _ = self._param_at(event.x, event.y)
        if not param: return
        self._drag_param = param
        self._drag_y0    = event.y
        lo, hi = FX_RANGES[self.fx_type][param]
        self._drag_val0  = self._store().get(param, lo)

    def _drag(self, event):
        if not self._drag_param: return
        param = self._drag_param
        lo, hi = FX_RANGES[self.fx_type][param]
        dy   = self._drag_y0 - event.y
        sens = (hi-lo)/120.0
        if event.state & 0x0001: sens *= 0.1
        new_val = float(np.clip(self._drag_val0 + dy*sens, lo, hi))
        self._store()[param] = new_val
        self._redraw(); self.on_dirty()

    def _release(self, event): self._drag_param = None

    def _reset(self, event):
        param, _ = self._param_at(event.x, event.y)
        if not param: return
        default = FX_DEFAULTS[self.fx_type].get(param)
        if default is not None:
            self._store()[param] = float(default)
            self._redraw(); self.on_dirty()

    def _motion(self, event):
        param, _ = self._param_at(event.x, event.y)
        if param != self._hover_param:
            self._hover_param = param; self._redraw()

    def _leave(self, event):
        self._hover_param = None; self._redraw()

    def _rand_all(self):
        store = self._store()
        for param,(lo,hi) in FX_RANGES[self.fx_type].items():
            if "send" in param or "wet" in param:
                store[param] = float(np.random.uniform(0.0, 0.4))
            else:
                store[param] = float(np.random.uniform(lo, hi))
        self._redraw(); self.on_dirty()
