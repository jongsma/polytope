"""theme.py — shared colors, fonts, and UI constants for Groovy Box."""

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
