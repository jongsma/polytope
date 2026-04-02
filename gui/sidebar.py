"""sidebar.py — Save and Clear button sidebar for Groovy Box."""

import customtkinter as ctk
from gui.theme import C, F_HEAD, F_MONO


class Sidebar:
    """A sidebar with save and clear buttons."""

    def __init__(self, parent, *, on_save, on_clear):
        """Initialize the sidebar.

        Args:
            parent: The parent widget.
            on_save: Callback when save button is clicked.
            on_clear: Callback when clear button is clicked.
        """
        # Spacer frame
        ctk.CTkFrame(parent, fg_color="transparent", height=10).pack()

        # Save button
        self._save_btn = ctk.CTkButton(
            parent,
            text="💾  SAVE",
            command=on_save,
            fg_color=C["accent"],
            hover_color="#c04000",
            text_color="white",
            font=F_HEAD,
            height=38,
            corner_radius=4,
        )
        self._save_btn.pack(fill="x", padx=10, pady=6)

        # Clear button
        ctk.CTkButton(
            parent,
            text="CLR",
            command=on_clear,
            fg_color=C["surface"],
            hover_color=C["border"],
            text_color=C["dim"],
            font=F_MONO,
            height=32,
            corner_radius=4,
        ).pack(fill="x", padx=10, pady=4)

    @property
    def save_btn(self):
        """Return the save button widget."""
        return self._save_btn