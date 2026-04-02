"""seq_grid.py — Sequencer grid, inline FX/velocity panels, and position bar."""

import tkinter as tk
import customtkinter as ctk
import numpy as np

from gui.theme import C, _f, ROW_FX, ROW_VEL
from sequencer import TRACKS, STEPS
from gui.seq_canvas import SeqCanvas, TRACK_COL, TLABEL


class SeqGrid:
    """Builds and owns the sequencer grid rows, inline panels, and position bar.

    Parameters
    ----------
    parent : tk widget
        Container widget to pack everything into.
    pattern : Pattern
        The current pattern object (read/written in-place).
    on_toggle : callable(track, step)
        Called when a step button is toggled.
    on_open_editor : callable(track)
        Called when a track label is clicked to open the editor.
    on_dirty : callable()
        Called whenever the pattern state changes.
    on_fx_change : callable(store, track, key, val, lbl)
        Called when an FX slider moves (cross-references editor panel sliders,
        so the owner handles the cross-sync logic).
    """

    def __init__(
        self,
        parent,
        pattern,
        on_toggle,
        on_open_editor,
        on_dirty,
        on_fx_change,
    ):
        self.pattern = pattern
        self._on_toggle = on_toggle
        self._on_open_editor = on_open_editor
        self._on_dirty = on_dirty
        self._on_fx_change = on_fx_change

        # Public state dicts
        self.seq_rows: dict = {}          # track -> SeqCanvas
        self.fx_sliders: dict = {}        # "rev_<t>" / "dly_<t>" / "vol_<t>" -> CTkSlider

        # Internal state
        self._inline_open: dict = {t: None for t in TRACKS}
        self._inline_frames: dict = {}
        self._vel_cvs: dict = {}
        self._vel_min_v: dict = {}
        self._vel_max_v: dict = {}
        self._choke_btns: dict = {}

        self._build_seq(parent)

    # ── Build ──────────────────────────────────

    def _build_seq(self, parent):
        for track in TRACKS:
            sc = SeqCanvas(
                parent=parent,
                track=track,
                pattern=self.pattern,
                on_toggle=self._on_toggle,
                on_open_editor=self._on_open_editor,
            )
            self.seq_rows[track] = sc
            sc.fx_btn.command = lambda t=track: self.toggle_inline(t, ROW_FX)

            inline = tk.Frame(parent, bg="#101010")
            self._inline_frames[track] = inline
            self._build_inline_fx(inline, track)
            self._build_inline_vel(inline, track)

        # Position bar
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
            hdr,
            text=f"  {TLABEL[track]}",
            font=_f(mono=True, size=9, bold=True),
            fg=TRACK_COL[track],
            bg="#171717",
        ).pack(side="left")
        tk.Label(
            hdr, text="FX SENDS", font=_f(mono=True, size=7), fg=C["dim"], bg="#171717"
        ).pack(side="left", padx=(6, 0))

        # Choke toggle (openhat only)
        if track == "openhat":
            choke_on = self.pattern.choke_on.get("openhat", True)
            cv = tk.StringVar(value="⚡ ON" if choke_on else "⚡ OFF")
            cb = tk.Button(
                hdr,
                textvariable=cv,
                font=_f(mono=True, size=7),
                fg="#ff9500" if choke_on else "#444444",
                bg="#1a1a1a",
                relief="flat",
                bd=0,
                cursor="hand2",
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
                inner,
                text=label,
                font=_f(mono=True, size=8),
                fg=col,
                bg="#171717",
                width=3,
            ).pack(side="left")
            vl = tk.Label(
                inner,
                text=f"{val:.2f}",
                font=_f(mono=True, size=8),
                fg=col,
                bg="#171717",
                width=4,
            )
            vl.pack(side="left")
            sl = ctk.CTkSlider(
                inner,
                from_=lo,
                to=hi,
                height=14,
                width=130,
                button_color=col,
                progress_color=col,
                command=lambda v, s=store, k=key, lbl=vl, t=track: self._on_fx_change(
                    s, t, k, v, lbl
                ),
            )
            sl.set(val)
            sl.pack(side="left", padx=(0, 12))
            self.fx_sliders[f"{store}_{track}"] = sl

    def _build_inline_vel(self, parent, track):
        frame = tk.Frame(parent, bg="#171717")
        frame.pack_forget()
        parent._vel_frame = frame

        ctrl = tk.Frame(frame, bg="#171717")
        ctrl.pack(fill="x", padx=8, pady=(4, 2))
        tk.Label(
            ctrl,
            text="VEL",
            font=_f(mono=True, size=8),
            fg=C["orange"],
            bg="#171717",
            width=3,
        ).pack(side="left")

        v_min = tk.DoubleVar(value=0.3)
        v_max = tk.DoubleVar(value=1.0)
        self._vel_min_v[track] = v_min
        self._vel_max_v[track] = v_max

        for lbl, var, lo, hi in [("min", v_min, 0.1, 0.9), ("max", v_max, 0.2, 1.0)]:
            tk.Label(
                ctrl, text=lbl, font=_f(mono=True, size=8), fg=C["dim"], bg="#171717"
            ).pack(side="left", padx=(8, 2))
            ctk.CTkSlider(
                ctrl,
                from_=lo,
                to=hi,
                variable=var,
                height=14,
                width=90,
                button_color=C["orange"],
                progress_color=C["orange"],
                command=lambda v, t=track: self._clamp_vel(t),
            ).pack(side="left", padx=(0, 6))

        tk.Button(
            ctrl,
            text="🎲",
            font=_f(mono=True, size=9),
            fg=C["orange"],
            bg="#1a1a1a",
            activebackground="#252525",
            relief="flat",
            bd=0,
            command=lambda t=track: self._rand_vel(t),
        ).pack(side="left", padx=(4, 0))

        cv = tk.Canvas(frame, height=40, bg="#171717", highlightthickness=0)
        cv.pack(fill="x", padx=8, pady=(0, 4))
        self._vel_cvs[track] = cv
        cv.bind("<Button-1>", lambda e, t=track: self._vel_click(e, t))
        cv.bind("<B1-Motion>", lambda e, t=track: self._vel_click(e, t))
        cv.bind("<Configure>", lambda e, t=track: self.draw_vel_bars(t))

    # ── Public API ─────────────────────────────

    def toggle_inline(self, track, row_type):
        """Toggle an inline panel (FX or VEL) open/closed for *track*."""
        current = self._inline_open[track]
        inline = self._inline_frames[track]
        if hasattr(inline, "_fx_frame"):
            inline._fx_frame.pack_forget()
        if hasattr(inline, "_vel_frame"):
            inline._vel_frame.pack_forget()
        inline.pack_forget()
        sc = self.seq_rows[track]
        sc.fx_btn.set_active(False)
        if current == row_type:
            self._inline_open[track] = None
        else:
            self._inline_open[track] = row_type
            inline.pack(fill="x", pady=(1, 2))
            if row_type == ROW_FX:
                inline._fx_frame.pack(fill="x")
                sc.fx_btn.set_active(True)

    def is_vel_open(self, track) -> bool:
        """Return True if the velocity panel is currently open for *track*."""
        return self._inline_open.get(track) == ROW_VEL

    def draw_vel_bars(self, track):
        """Redraw the velocity bar canvas for *track*."""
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
        """Draw the position indicator bar at *step* (-1 to clear)."""
        self.step_cv.delete("all")
        W = max(self.step_cv.winfo_width(), 920)
        w = W / STEPS
        for i in range(STEPS):
            x = i * w
            fill = (
                C["accent"] if i == step else ("#252525" if i % 4 == 0 else "#141414")
            )
            self.step_cv.create_rectangle(x + 1, 1, x + w - 1, 9, fill=fill, outline="")

    # ── Internal helpers ───────────────────────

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
