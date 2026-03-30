"""
seq_canvas.py v2 — All-canvas sequencer, zero tk.Button usage.
Every interactive element is drawn on a Canvas — no system button borders.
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

STEPS = 16
C_PANEL   = "#101010"
C_ACCENT  = "#ff5200"
C_BORDER  = "#2a2a2a"
C_DIM     = "#444444"
C_LED_OFF = "#181818"
C_LED_BEAT= "#1e1e1e"

TRACK_COL = {
    "kick":"#ff5200","snare":"#ffc800","hihat":"#00bfff",
    "openhat":"#33ddff","clap":"#b855ff","bass":"#6eff00",
}
TLABEL = {
    "kick":"KICK","snare":"SNARE","hihat":"HIHAT",
    "openhat":"OPEN","clap":"CLAP","bass":"BASS",
}
TRACKS = ["kick","snare","hihat","openhat","clap","bass"]

LED_H  = 42   # step canvas height
LEFT_W = 160  # track name + M + S only


def _darken(hex_col, factor=0.5):
    h = hex_col.lstrip('#')
    r,g,b = int(h[0:2],16),int(h[2:4],16),int(h[4:6],16)
    return f"#{int(r*factor):02x}{int(g*factor):02x}{int(b*factor):02x}"


class CanvasButton:
    """A button drawn entirely on a tk.Canvas — no system chrome."""
    H = 36

    def __init__(self, parent, text, fg, command,
                 bg="#1a1a1a", width=48, hover_bg=None, font=None):
        self.command   = command
        self.fg        = fg
        self.bg        = bg
        self.hover_bg  = hover_bg or _darken(fg, 0.35)
        self.text      = text
        self._font     = font or _f(mono=True,size=9,bold=True)

        self.cv = tk.Canvas(parent, width=width, height=self.H,
                            bg=C_PANEL, highlightthickness=0, cursor="hand2")
        self._draw(False)
        self.cv.bind("<Enter>",    lambda e: self._draw(True))
        self.cv.bind("<Leave>",    lambda e: self._draw(False))
        self.cv.bind("<Button-1>", lambda e: self._click())

    def _draw(self, hover):
        self.cv.delete("all")
        fill = self.hover_bg if hover else self.bg
        w = int(self.cv["width"]); h = self.H
        r = 5
        # Rounded rect
        self.cv.create_arc(1,1,2*r,2*r, start=90, extent=90, fill=fill, outline=fill)
        self.cv.create_arc(w-2*r-1,1,w-1,2*r, start=0, extent=90, fill=fill, outline=fill)
        self.cv.create_arc(1,h-2*r-1,2*r,h-1, start=180, extent=90, fill=fill, outline=fill)
        self.cv.create_arc(w-2*r-1,h-2*r-1,w-1,h-1, start=270, extent=90, fill=fill, outline=fill)
        self.cv.create_rectangle(r,1,w-r,h-1, fill=fill, outline="")
        self.cv.create_rectangle(1,r,w-1,h-r, fill=fill, outline="")
        self.cv.create_text(w//2, h//2, text=self.text,
                            fill=self.fg if not hover else "#ffffff",
                            font=self._font, anchor="center")

    def _click(self):
        if self.command: self.command()

    def pack(self, **kw):
        self.cv.pack(**kw)

    def set_active(self, active: bool):
        """Toggle highlighted state (for FX/VEL open indicator)."""
        if active:
            self.bg = self.hover_bg
            self.fg = "#ffffff"
        else:
            self.bg = "#1a1a1a"
        self._draw(False)


class SeqCanvas:
    """One canvas row per track — all drawing, no tk.Button."""

    def __init__(self, parent, track, pattern,
                 on_toggle, on_open_editor):
        self.track    = track
        self.pattern  = pattern
        self.on_toggle= on_toggle
        self._cur     = -1
        col           = TRACK_COL[track]

        # Outer row frame
        self.row = tk.Frame(parent, bg=C_PANEL)
        self.row.pack(fill="x", pady=2)

        # ── Left control strip (all CanvasButtons)
        left = tk.Frame(self.row, bg=C_PANEL, width=LEFT_W)
        left.pack(side="left", fill="y")
        left.pack_propagate(False)

        # Track name button
        self._name_btn = CanvasButton(
            left, text=TLABEL[track], fg=col,
            bg="#1a1a1a", width=72,
            command=lambda: on_open_editor(track),
            font=_f(mono=True,size=9,bold=True),
        )
        self._name_btn.pack(side="left", padx=(2,2), pady=3)

        # MUTE button
        self.mute_btn = CanvasButton(
            left, text="M", fg="#888888",
            bg="#1a1a1a", width=32,
            command=None,
        )
        self.mute_btn.pack(side="left", padx=(0,2), pady=3)

        # SOLO button
        self.solo_btn = CanvasButton(
            left, text="S", fg="#ffc800",
            bg="#1a1a1a", width=32,
            command=None,
        )
        self.solo_btn.pack(side="left", padx=(0,2), pady=3)

        # MUTE button
        self.mute_btn = CanvasButton(
            left, text="M", fg="#888888",
            bg="#1a1a1a", width=24,
            command=None,
        )
        self.mute_btn.pack(side="left", padx=(0,2), pady=3)

        # SOLO button
        self.solo_btn = CanvasButton(
            left, text="S", fg="#ffc800",
            bg="#1a1a1a", width=24,
            command=None,
        )
        self.solo_btn.pack(side="left", padx=(0,2), pady=3)

        # ── Step canvas
        self.cv = tk.Canvas(self.row, height=LED_H, bg=C_PANEL,
                            highlightthickness=0, cursor="hand2")
        self.cv.pack(side="left", fill="x", expand=True, padx=(2,2))
        self.cv.bind("<Button-1>",  self._click)
        self.cv.bind("<Configure>", lambda e: self._redraw())

        self._fx_visible = False
        self._selected = False   # True = this is the active editor track

    # ── Drawing ───────────────────────────────────

    def _cell(self, i, W):
        w = W / STEPS
        return i*w, min((i+1)*w, W - 1)

    def _redraw(self):
        self.cv.delete("all")
        W = self.cv.winfo_width()
        if W < 4: return
        pad   = 2
        col   = TRACK_COL[self.track]
        dark  = _darken(col, 0.30)
        pat   = self.pattern
        track = self.track

        for i in range(STEPS):
            x1r, x2r = self._cell(i, W)
            # Hard-clamp to canvas — prevents white system border on last step
            x1 = max(0, int(x1r))
            x2 = min(W-1, int(x2r)-1)
            if x2 <= x1: continue

            is_beat = (i % 4 == 0)
            active  = pat.steps[track][i]
            is_cur  = (i == self._cur)
            vel     = pat.velocities[track][i]

            # Background — no outline (draw border manually)
            bg = C_LED_BEAT if is_beat else C_LED_OFF
            self.cv.create_rectangle(x1+pad, pad, x2-pad, LED_H-pad,
                fill=bg, outline="")
            # Manual 1px border (avoid system rendering artefacts)
            self.cv.create_rectangle(x1+pad, pad, x2-pad, LED_H-pad,
                fill="", outline=C_BORDER, width=1)

            # Gate fill
            dim_col = _darken(col, 0.45) if not self._selected else col
            gate_y2 = LED_H-pad-6

            if active and not is_cur:
                self.cv.create_rectangle(
                    x1+pad+2, pad+2, x2-pad-2, gate_y2,
                    fill=dim_col, outline="")
                if self._selected:
                    self.cv.create_rectangle(
                        x1+pad+3, pad+3, x2-pad-3, gate_y2-1,
                        fill=col, outline="")
            elif active and is_cur:
                self.cv.create_rectangle(
                    x1+pad+2, pad+2, x2-pad-2, gate_y2,
                    fill=col, outline="")
                self.cv.create_rectangle(
                    x1+pad, pad, x2-pad, LED_H-pad,
                    fill="", outline="#ffffff", width=2)
            elif is_cur and not active:
                self.cv.create_rectangle(
                    x1+pad+2, pad+2, x2-pad-2, gate_y2,
                    fill="#252525", outline="")
                self.cv.create_rectangle(
                    x1+pad, pad, x2-pad, LED_H-pad,
                    fill="", outline=C_ACCENT, width=2)

            # Beat number
            if is_beat:
                self.cv.create_text(
                    x1+pad+5, pad+3,
                    text=str(i//4+1),
                    fill="#090909" if active else C_ACCENT,
                    font=_f(mono=True,size=7,bold=True), anchor="nw")

            # Velocity bar (bottom strip)
            vx1 = x1+pad+2;  vx2 = x2-pad-2
            bar_w = max(1, int((vx2-vx1) * max(0, min(1, vel))))
            vy1 = LED_H-pad-5;  vy2 = LED_H-pad-1
            bar_col = (col if self._selected else _darken(col, 0.5)) if active else "#202020"
            self.cv.create_rectangle(vx1, vy1, vx2, vy2, fill="#0e0e0e", outline="")
            self.cv.create_rectangle(vx1, vy1, vx1+bar_w, vy2, fill=bar_col, outline="")

    def set_selected(self, selected: bool):
        self._selected = selected
        col = TRACK_COL[self.track]
        if selected:
            self._name_btn.bg = _darken(col, 0.40)
            self._name_btn.fg = "#ffffff"
        else:
            self._name_btn.bg = "#1a1a1a"
            self._name_btn.fg = col
        self._name_btn._draw(False)
        self._redraw()



    def set_step(self, step):
        self._cur = step
        self._redraw()

    def refresh(self):
        self._redraw()

    def _click(self, event):
        W = self.cv.winfo_width()
        if W < 4: return
        step = int(event.x / (W / STEPS))
        if 0 <= step < STEPS:
            self.on_toggle(self.track, step)
