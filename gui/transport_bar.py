"""transport_bar.py — Title bar and transport controls for Groovy Box."""

import os

import customtkinter as ctk
import tkinter as tk
import numpy as np

from gui import theme
from gui.theme import C
from sequencer import GROOVE_STYLES

DIR = os.path.dirname(__file__)


class TransportBar:
    """Builds and owns the title bar / transport strip.

    Parameters
    ----------
    parent : tk widget
        The frame that will contain the transport bar (the ``tb`` frame).
    bpm_var : tk.DoubleVar
        Shared BPM variable.
    groove_var : tk.StringVar
        Shared groove selector variable.
    pat_sty_var : tk.StringVar
        Shared pattern-style variable (``"random"`` / ``"euclidean"``).
    on_play_toggle : callable
        Called when the play/stop button is pressed.
    on_randomize : callable
        Called when the randomize button is pressed.
    on_bpm_change : callable(val)
        Called when BPM changes (from slider or arrows); receives the new
        float value.
    on_groove_change : callable(val)
        Called when groove selection changes; receives the new string value.
    """

    def __init__(
        self,
        parent,
        *,
        bpm_var,
        groove_var,
        pat_sty_var,
        on_play_toggle,
        on_randomize,
        on_bpm_change,
        on_groove_change,
    ):
        self._bpm_var = bpm_var
        self._groove_var = groove_var
        self._pat_sty_var = pat_sty_var
        self._on_play_toggle = on_play_toggle
        self._on_randomize = on_randomize
        self._on_bpm_change = on_bpm_change
        self._on_groove_change = on_groove_change

        self._play_btn = None
        self._bpm_lbl = None
        self._status = None
        self._glogo = None
        self._blogo = None

        self._build(parent)

    # ── Public properties ──────────────────────────────────────────────

    @property
    def play_btn(self):
        """The play/stop CTkButton widget."""
        return self._play_btn

    @property
    def status_label(self):
        """The status CTkLabel widget."""
        return self._status

    # ── Public methods ─────────────────────────────────────────────────

    def set_playing(self, playing: bool):
        """Toggle play/stop button appearance.

        Parameters
        ----------
        playing : bool
            ``True`` to show the stop state; ``False`` to show play state.
        """
        if playing:
            self._play_btn.configure(
                text="■  STOP",
                fg_color=C["accent"],
                hover_color="#ff7733",
            )
        else:
            self._play_btn.configure(
                text="▶  PLAY",
                fg_color=C["green"],
                hover_color="#50cc00",
            )

    # ── Internal methods ───────────────────────────────────────────────

    def _adj_bpm(self, d):
        v = float(np.clip(self._bpm_var.get() + d, 60, 200))
        self._bpm_var.set(v)
        self._on_bpm(v)

    def _on_bpm(self, val):
        self._bpm_lbl.configure(text=str(int(float(val))))
        self._on_bpm_change(val)

    # ── Build ──────────────────────────────────────────────────────────

    def _build(self, tb):
        # ── Left: drum logo + app name
        try:
            from PIL import Image

            gp = os.path.join(DIR, "logo.png")
            if os.path.exists(gp):
                img = Image.open(gp).resize((46, 46), Image.LANCZOS)
                self._glogo = ctk.CTkImage(
                    light_image=img, dark_image=img, size=(46, 46)
                )
                ctk.CTkLabel(tb, image=self._glogo, text="", bg_color="#101010").pack(
                    side="left", padx=(10, 6), pady=8
                )
        except Exception:
            pass
        ctk.CTkLabel(
            tb,
            text="GROOVY BOX",
            font=theme.F_TITLE,
            text_color=C["accent"],
            bg_color="#101010",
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
                ctk.CTkLabel(tb, image=self._blogo, text="", bg_color="#101010").pack(
                    side="right", padx=14, pady=9
                )
        except Exception:
            pass
        ctk.CTkLabel(
            tb, text="v10", font=theme.F_SMALL, text_color=C["dim"], bg_color="#101010"
        ).pack(side="right", padx=(0, 6))

        # ── Centre: transport (fills remaining space between logos)
        centre = tk.Frame(tb, bg="#101010")
        centre.pack(side="left", fill="both", expand=True, padx=6)

        # Play/Stop
        self._play_btn = ctk.CTkButton(
            centre,
            text="▶  PLAY",
            command=self._on_play_toggle,
            fg_color=C["green"],
            hover_color="#50cc00",
            text_color="#090909",
            font=theme.F_HEAD,
            width=110,
            height=38,
            corner_radius=4,
        )
        self._play_btn.pack(side="left", padx=(0, 6), pady=6)

        # Randomize
        ctk.CTkButton(
            centre,
            text="🎲  RAND",
            command=self._on_randomize,
            fg_color=C["surface"],
            hover_color=C["border"],
            text_color=C["green"],
            font=theme.F_HEAD,
            width=96,
            height=38,
            corner_radius=4,
        ).pack(side="left", padx=(0, 12), pady=6)

        # BPM number + arrows
        bpm_f = tk.Frame(centre, bg="#101010")
        bpm_f.pack(side="left", pady=6)
        self._bpm_lbl = ctk.CTkLabel(
            bpm_f, text="120", font=theme.F_BIG, text_color=C["cyan"], width=56
        )
        self._bpm_lbl.pack(side="left")
        arr = tk.Frame(bpm_f, bg="#101010")
        arr.pack(side="left", padx=2)
        for sym, d in [("▲", 1), ("▼", -1)]:
            ctk.CTkButton(
                arr,
                text=sym,
                width=26,
                height=18,
                fg_color=C["surface"],
                hover_color=C["border"],
                text_color=C["text"],
                command=lambda x=d: self._adj_bpm(x),
            ).pack()

        # BPM slider
        ctk.CTkSlider(
            centre,
            from_=60,
            to=200,
            variable=self._bpm_var,
            button_color=C["cyan"],
            progress_color=C["cyan"],
            height=14,
            width=120,
            command=self._on_bpm,
        ).pack(side="left", padx=(0, 12), pady=6)

        # Separator
        tk.Frame(centre, bg="#282828", width=1, height=40).pack(
            side="left", padx=6, pady=8
        )

        # Groove selector
        ctk.CTkLabel(
            centre, text="GROOVE", font=theme.F_SMALL, text_color=C["dim"], bg_color="#101010"
        ).pack(side="left", padx=(0, 3))
        ctk.CTkOptionMenu(
            centre,
            values=list(GROOVE_STYLES.keys()),
            variable=self._groove_var,
            width=110,
            height=30,
            fg_color=C["surface"],
            button_color=C["accent"],
            button_hover_color=C["border"],
            text_color=C["text"],
            font=theme.F_SMALL,
            command=self._on_groove_change,
        ).pack(side="left", padx=(0, 10), pady=6)

        # Pattern style
        ctk.CTkLabel(
            centre, text="PAT", font=theme.F_SMALL, text_color=C["dim"], bg_color="#101010"
        ).pack(side="left", padx=(0, 3))
        pf = tk.Frame(centre, bg="#101010")
        pf.pack(side="left", padx=(0, 8), pady=6)
        for lbl, v in [("Rnd", "random"), ("Euc", "euclidean")]:
            ctk.CTkRadioButton(
                pf,
                text=lbl,
                value=v,
                variable=self._pat_sty_var,
                font=theme.F_SMALL,
                text_color=C["text"],
                fg_color=C["accent"],
                width=60,
            ).pack(side="left", padx=2)

        # Status
        self._status = ctk.CTkLabel(
            centre, text="", font=theme.F_SMALL, text_color=C["dim"]
        )
        self._status.pack(side="left", padx=4)
