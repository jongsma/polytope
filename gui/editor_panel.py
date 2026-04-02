"""editor_panel.py — EditorPanel widget: tab bar, MatrixEditor, and all editor panels."""

import customtkinter as ctk
import tkinter as tk

from gui import theme
from gui.theme import C, TABS, TAB_COL
from sequencer import TRACKS, STEPS
from gui.seq_canvas import TRACK_COL, TLABEL
from gui.matrix_editor import MatrixEditor
from gui.knob_panel import KnobPanel, FXKnobPanel
from gui.piano_grid import PianoGrid


class EditorPanel(ctk.CTkFrame):
    """Tab bar + MatrixEditor + stacked SOUND/PITCH/MIXER/REVERB/DELAY panels."""

    def __init__(
        self,
        parent,
        pattern,
        sel_track_var: tk.StringVar,
        active_tab_var: tk.StringVar,
        gains: dict,
        mutes: dict,
        on_dirty,
        on_piano_dirty,
        **kwargs,
    ):
        super().__init__(parent, fg_color="transparent", **kwargs)
        self.pattern = pattern
        self.sel_track = sel_track_var
        self.active_tab = active_tab_var
        self.gains = gains
        self.mutes = mutes
        self._dirty_set = on_dirty
        self._on_piano_dirty = on_piano_dirty

        # Widget registries
        self._tab_btns: dict[str, ctk.CTkButton] = {}
        self._mute_btns: dict[str, ctk.CTkButton] = {}
        self._r_sliders: dict[str, ctk.CTkSlider] = {}
        self._r_vlbls: dict[str, ctk.CTkLabel] = {}
        self._d_sliders: dict[str, ctk.CTkSlider] = {}
        self._d_vlbls: dict[str, ctk.CTkLabel] = {}

        # Subwidget handles (set by builders)
        self._matrix = None
        self._param_panel = None
        self._piano = None
        self._ed_track_lbl = None

        self._build(self)

    # ------------------------------------------------------------------
    # Properties
    # ------------------------------------------------------------------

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

    # ------------------------------------------------------------------
    # Build
    # ------------------------------------------------------------------

    def _build(self, parent):
        parent.grid_rowconfigure(0, weight=0)  # tab bar fixed
        parent.grid_rowconfigure(1, weight=2)  # matrix — 2/3
        parent.grid_rowconfigure(2, weight=1)  # param area — 1/3
        parent.grid_columnconfigure(0, weight=1)

        # Tab bar
        tabbar = ctk.CTkFrame(parent, fg_color=C["surface"], height=38, corner_radius=0)
        tabbar.grid(row=0, column=0, sticky="ew")
        tabbar.pack_propagate(False)
        self._ed_track_lbl = ctk.CTkLabel(
            tabbar, text="EDITOR  ·  KICK", font=theme.F_HEAD, text_color=C["accent"]
        )
        self._ed_track_lbl.pack(side="left", padx=12)
        tbf = ctk.CTkFrame(tabbar, fg_color="transparent")
        tbf.pack(side="right", padx=8)
        for tab in TABS:
            btn = ctk.CTkButton(
                tbf,
                text=tab,
                width=70,
                height=26,
                corner_radius=3,
                fg_color=C["surface"],
                text_color=C["dim"],
                font=theme.F_TRACK,
                command=lambda t=tab: self.switch_tab(t),
            )
            btn.pack(side="left", padx=2)
            self._tab_btns[tab] = btn

        # Matrix editor (fixed height)
        mat_wrap = ctk.CTkFrame(parent, fg_color=C["panel"], corner_radius=4)
        mat_wrap.grid(row=1, column=0, sticky="nsew", padx=6, pady=(4, 2))
        mat_wrap.grid_rowconfigure(0, weight=1)
        mat_wrap.grid_columnconfigure(0, weight=1)
        self._matrix = MatrixEditor(mat_wrap, self.pattern, on_dirty=self._dirty_set)
        self._matrix.grid(row=0, column=0, sticky="nsew")

        # Param area (scrollable, expands)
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
                panel.grid_rowconfigure(0, weight=1)  # KnobPanel fills row 0
            else:
                panel.grid_rowconfigure(1, weight=1)  # pitch has header row 0
            panel.grid_columnconfigure(0, weight=1)
            setattr(self, name, panel)
            builder(panel)

        self.switch_tab("SOUND")
        self.refresh_sound_editor("kick")

    # ------------------------------------------------------------------
    # Panel builders
    # ------------------------------------------------------------------

    def _make_sound_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._param_panel = KnobPanel(panel, self.pattern, on_dirty=self._dirty_set)
        self._param_panel.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_pitch_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._piano = PianoGrid(panel, self.pattern, on_dirty=self._on_piano_dirty)
        self._piano.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_mixer_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._build_mixer_panel(panel)

    def _make_reverb_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._reverb_knobs = FXKnobPanel(
            panel, self.pattern, "reverb", on_dirty=self._dirty_set
        )
        self._reverb_knobs.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_delay_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1)
        panel.grid_columnconfigure(0, weight=1)
        self._delay_knobs = FXKnobPanel(
            panel, self.pattern, "delay", on_dirty=self._dirty_set
        )
        self._delay_knobs.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _build_mixer_panel(self, parent):
        sf = ctk.CTkScrollableFrame(parent, fg_color="transparent")
        sf.grid(row=0, column=0, sticky="nsew", padx=10, pady=8)
        ctk.CTkLabel(
            sf, text="TRACK LEVELS", font=theme.F_HEAD, text_color=C["cyan"]
        ).pack(anchor="w", padx=4, pady=(0, 4))
        for track in TRACKS:
            row = ctk.CTkFrame(sf, fg_color="transparent")
            row.pack(fill="x", pady=2)
            mb = ctk.CTkButton(
                row,
                text="M",
                width=24,
                height=22,
                corner_radius=3,
                fg_color=C["surface"],
                hover_color=C["border"],
                text_color=C["dim"],
                font=theme.F_LABEL,
                command=lambda t=track: self._toggle_mute(t),
            )
            mb.pack(side="right", padx=(2, 0))
            self._mute_btns[track] = mb
            ctk.CTkLabel(
                row,
                text=TLABEL[track],
                width=48,
                font=theme.F_TRACK,
                text_color=TRACK_COL[track],
            ).pack(side="left")
            ctk.CTkSlider(
                row,
                from_=0,
                to=1.5,
                variable=self.gains[track],
                button_color=TRACK_COL[track],
                progress_color=TRACK_COL[track],
                height=14,
                command=lambda v: self._dirty_set(),
            ).pack(side="left", fill="x", expand=True, padx=4)

    # ------------------------------------------------------------------
    # Tab switching
    # ------------------------------------------------------------------

    def switch_tab(self, tab):
        # PITCH tab only relevant for bass — auto-redirect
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
        # Dim PITCH tab when non-bass selected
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

    # ------------------------------------------------------------------
    # Refresh helpers
    # ------------------------------------------------------------------

    def refresh_sound_editor(self, track):
        col = TRACK_COL[track]
        self._ed_track_lbl.configure(text=f"EDITOR  ·  {TLABEL[track]}", text_color=col)
        if hasattr(self, "_param_panel") and self._param_panel:
            self._param_panel.set_track(track)

    def refresh_pitch_grid(self):
        # Refresh piano grid if it exists
        if hasattr(self, "_piano") and self._piano:
            self._piano.refresh()
        # Legacy pitch btns (may not exist anymore)
        if not hasattr(self, "_pitch_btns"):
            return
        for step, btn in enumerate(self._pitch_btns):
            note = self.pattern.bass_notes[step]
            active = self.pattern.steps["bass"][step]
            btn.configure(
                text=note,
                fg_color=C["green"] if active else C["card"],
                text_color="#090909" if active else C["green"],
            )

    # ------------------------------------------------------------------
    # Internal helpers
    # ------------------------------------------------------------------

    def _toggle_mute(self, track):
        m = not self.mutes[track].get()
        self.mutes[track].set(m)
        self._mute_btns[track].configure(
            fg_color=C["accent"] if m else C["surface"],
            text_color=C["text"] if m else C["dim"],
        )
        self._dirty_set()
