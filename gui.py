"""gui.py — Groovy Box v9  (canvas sequencer, fast)"""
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

import customtkinter as ctk
import tkinter as tk
from tkinter import filedialog, messagebox
import threading, numpy as np, time, os
from datetime import datetime

from sequencer import (Pattern, STEPS, TRACKS, GROOVE_STYLES,
                       PARAM_RANGES, PARAM_LABELS, BASS_NOTES, BASS_NOTE_NAMES,
                       REVERB_RANGES, REVERB_LABELS, DEFAULT_DELAY,
                       DELAY_PARAM_RANGES, DELAY_PARAM_LABELS,
                       DEFAULT_DENSITIES, EUCLIDEAN_DEFAULTS,
                       random_pattern, euclidean_pattern)
from seq_canvas import SeqCanvas, TRACK_COL, TLABEL
from matrix_editor import MatrixEditor
from knob_panel import KnobPanel, FXKnobPanel
from piano_grid import PianoGrid
from save_menu import SaveMenu, build_drum_midi_events, build_bass_midi_events, _write_midi
from param_panel import ParamPanel

F_TITLE=F_HEAD=F_MONO=F_LABEL=F_BIG=F_TRACK=F_SMALL=None
def _init_fonts():
    import platform as _p
    _s = _p.system()
    _mono    = "SF Mono"        if _s=="Darwin" else ("Consolas"  if _s=="Windows" else "DejaVu Sans Mono")
    _display = "SF Pro Display" if _s=="Darwin" else ("Segoe UI"  if _s=="Windows" else "Ubuntu")
    _text    = "SF Pro Text"    if _s=="Darwin" else ("Segoe UI"  if _s=="Windows" else "Ubuntu")
    global F_TITLE,F_HEAD,F_MONO,F_LABEL,F_BIG,F_TRACK,F_SMALL
    F_TITLE = ctk.CTkFont(family=_display, size=22, weight="bold")
    F_HEAD  = ctk.CTkFont(family=_display, size=11, weight="bold")
    F_MONO  = ctk.CTkFont(family=_mono,    size=10)
    F_LABEL = ctk.CTkFont(family=_text,    size=9)
    F_BIG   = ctk.CTkFont(family=_display, size=22, weight="bold")
    F_TRACK = ctk.CTkFont(family=_mono,    size=9,  weight="bold")
    F_SMALL = ctk.CTkFont(family=_mono,    size=8)

C = {
    "bg":"#090909","panel":"#101010","surface":"#171717","card":"#1e1e1e",
    "border":"#262626","text":"#bebebe","dim":"#444444",
    "accent":"#ff5200","cyan":"#00bfff","green":"#6eff00",
    "yellow":"#ffc800","purple":"#b855ff","orange":"#ff9500",
    "led_off":"#1a1a1a","vel_col":"#ff9500",
}
DIR=os.path.dirname(__file__)
TABS=["SOUND","PITCH","MIXER","REVERB","DELAY","S-MTX"]
TAB_COL={"SOUND":C["accent"],"PITCH":C["green"],"MIXER":C["cyan"],
          "REVERB":C["purple"],"DELAY":C["orange"],"S-MTX":C["green"]}
ROW_FX="fx"; ROW_VEL="vel"


class GroovyBoxApp:
    def __init__(self, root):
        _init_fonts()
        self.root=root; self.root.title("GROOVY BOX")
        self.root.geometry("1300x880"); self.root.minsize(1080,760)
        self.root.configure(fg_color=C["bg"])

        self.pattern  = Pattern(); self.pattern.randomize()
        self.bpm      = tk.DoubleVar(value=120.0)
        self.groove_v = tk.StringVar(value="Swing 65%")
        self.pat_sty  = tk.StringVar(value="random")
        self.sel_track= tk.StringVar(value="kick")
        self.active_tab=tk.StringVar(value="SOUND")

        self.gains = {t:tk.DoubleVar(value=1.0)   for t in TRACKS}
        self.mutes = {t:tk.BooleanVar(value=False) for t in TRACKS}
        self._solos: dict[str,bool] = {t:False for t in TRACKS}

        self._stop_evt=threading.Event()
        self._playing=False; self._player=None
        self._cache=[None,None]; self._dirty=True

        # Canvas sequencer rows
        self._seq_rows: dict[str,SeqCanvas] = {}

        self._mute_btns: dict[str,ctk.CTkButton]={}
        self._s_sliders: dict[str,ctk.CTkSlider]={}
        self._s_vlbls:   dict[str,ctk.CTkLabel]={}
        self._r_sliders: dict[str,ctk.CTkSlider]={}
        self._r_vlbls:   dict[str,ctk.CTkLabel]={}
        self._d_sliders: dict[str,ctk.CTkSlider]={}
        self._d_vlbls:   dict[str,ctk.CTkLabel]={}
        self._pitch_btns:list[ctk.CTkButton]=[]
        self._tab_btns:  dict[str,ctk.CTkButton]={}

        self._inline_open:  dict[str,str|None]={t:None for t in TRACKS}
        self._inline_frames:dict[str,tk.Frame]={}
        self._fx_sliders:   dict[str,ctk.CTkSlider]={}
        self._vel_cvs:      dict[str,tk.Canvas]={}
        self._vel_min_v:    dict[str,tk.DoubleVar]={}
        self._vel_max_v:    dict[str,tk.DoubleVar]={}

        self._build_ui()
        threading.Thread(target=self._bg_render,daemon=True).start()

    # ══════════════════════════════════════════
    #  UI BUILD
    # ══════════════════════════════════════════

    def _build_ui(self):
        # Title bar
        tb=tk.Frame(self.root,bg="#101010",height=62)
        tb.pack(fill="x"); tb.pack_propagate(False)
        self._build_titlebar(tb)

        # Sequencer — full width
        sf=tk.Frame(self.root,bg="#101010")
        sf.pack(fill="x")
        self._build_seq(sf)

        # Bottom
        outer=ctk.CTkFrame(self.root,fg_color=C["bg"])
        outer.pack(fill="both",expand=True,padx=8,pady=(4,0))
        bot=ctk.CTkFrame(outer,fg_color=C["bg"]); bot.pack(fill="both",expand=True)

        self._ed_outer=ctk.CTkFrame(bot,fg_color=C["panel"],corner_radius=6)
        self._ed_outer.pack(side="left",fill="both",expand=True,padx=(0,4))
        sidebar=ctk.CTkFrame(bot,fg_color=C["panel"],corner_radius=6,width=222)
        sidebar.pack(side="right",fill="y"); sidebar.pack_propagate(False)

        self._build_matrix_editor(self._ed_outer)
        self._build_sidebar(sidebar)

        # Transport is now in the title bar

    # ── Titlebar ──────────────────────────────

    def _build_titlebar(self, tb):
        # ── Left: drum logo + app name
        try:
            from PIL import Image
            gp = os.path.join(DIR, "logo.png")
            if os.path.exists(gp):
                img = Image.open(gp).resize((46,46), Image.LANCZOS)
                self._glogo = ctk.CTkImage(light_image=img, dark_image=img, size=(46,46))
                ctk.CTkLabel(tb, image=self._glogo, text="",
                             bg_color="#101010").pack(side="left", padx=(10,6), pady=8)
        except Exception: pass
        ctk.CTkLabel(tb, text="GROOVY BOX", font=F_TITLE,
                     text_color=C["accent"],
                     bg_color="#101010").pack(side="left", padx=(0,10), pady=10)

        # ── Right: brand logo + version
        try:
            from PIL import Image
            bp = os.path.join(DIR, "brand_logo.png")
            if os.path.exists(bp):
                img2 = Image.open(bp); ow,oh = img2.size
                th = 44; tw = int(ow*th/oh)
                img2 = img2.resize((tw,th), Image.LANCZOS)
                self._blogo = ctk.CTkImage(light_image=img2, dark_image=img2, size=(tw,th))
                ctk.CTkLabel(tb, image=self._blogo, text="",
                             bg_color="#101010").pack(side="right", padx=14, pady=9)
        except Exception: pass
        ctk.CTkLabel(tb, text="v10", font=F_SMALL,
                     text_color=C["dim"],
                     bg_color="#101010").pack(side="right", padx=(0,6))

        # ── Centre: transport (fills remaining space between logos)
        centre = tk.Frame(tb, bg="#101010")
        centre.pack(side="left", fill="both", expand=True, padx=6)

        # Play/Stop
        self._play_btn = ctk.CTkButton(
            centre, text="▶  PLAY", command=self._toggle_play,
            fg_color=C["green"], hover_color="#50cc00",
            text_color="#090909", font=F_HEAD,
            width=110, height=38, corner_radius=4)
        self._play_btn.pack(side="left", padx=(0,6), pady=6)

        # Randomize
        ctk.CTkButton(centre, text="🎲  RAND", command=self._randomize,
            fg_color=C["surface"], hover_color=C["border"],
            text_color=C["green"], font=F_HEAD,
            width=96, height=38, corner_radius=4,
        ).pack(side="left", padx=(0,12), pady=6)

        # BPM number + arrows
        bpm_f = tk.Frame(centre, bg="#101010"); bpm_f.pack(side="left", pady=6)
        self._bpm_lbl = ctk.CTkLabel(bpm_f, text="120",
            font=F_BIG, text_color=C["cyan"], width=56)
        self._bpm_lbl.pack(side="left")
        arr = tk.Frame(bpm_f, bg="#101010"); arr.pack(side="left", padx=2)
        for sym, d in [("▲",1),("▼",-1)]:
            ctk.CTkButton(arr, text=sym, width=26, height=18,
                fg_color=C["surface"], hover_color=C["border"],
                text_color=C["text"],
                command=lambda x=d: self._adj_bpm(x)).pack()

        # BPM slider
        ctk.CTkSlider(centre, from_=60, to=200, variable=self.bpm,
            button_color=C["cyan"], progress_color=C["cyan"],
            height=14, width=120,
            command=self._on_bpm,
        ).pack(side="left", padx=(0,12), pady=6)

        # Separator
        tk.Frame(centre, bg="#282828", width=1, height=40).pack(side="left", padx=6, pady=8)

        # Groove selector
        ctk.CTkLabel(centre, text="GROOVE", font=F_SMALL,
                     text_color=C["dim"], bg_color="#101010").pack(side="left", padx=(0,3))
        ctk.CTkOptionMenu(centre, values=list(GROOVE_STYLES.keys()),
            variable=self.groove_v, width=110, height=30,
            fg_color=C["surface"], button_color=C["accent"],
            button_hover_color=C["border"],
            text_color=C["text"], font=F_SMALL,
            command=self._on_groove,
        ).pack(side="left", padx=(0,10), pady=6)

        # Pattern style
        ctk.CTkLabel(centre, text="PAT", font=F_SMALL,
                     text_color=C["dim"], bg_color="#101010").pack(side="left", padx=(0,3))
        pf = tk.Frame(centre, bg="#101010"); pf.pack(side="left", padx=(0,8), pady=6)
        for lbl, v in [("Rnd","random"),("Euc","euclidean")]:
            ctk.CTkRadioButton(pf, text=lbl, value=v, variable=self.pat_sty,
                font=F_SMALL, text_color=C["text"], fg_color=C["accent"],
                width=60).pack(side="left", padx=2)

        # Status
        self._status = ctk.CTkLabel(centre, text="",
            font=F_SMALL, text_color=C["dim"])
        self._status.pack(side="left", padx=4)


    def _build_seq(self,parent):
        # Track rows — SeqCanvas handles all left buttons internally
        for track in TRACKS:
            sc=SeqCanvas(
                parent=parent,
                track=track,
                pattern=self.pattern,
                on_toggle=self._toggle,
                on_open_editor=self._open_editor,
            )
            self._seq_rows[track]=sc
            # Wire up callbacks
            sc.mute_btn.command = lambda t=track: self._toggle_mute(t)
            sc.solo_btn.command = lambda t=track: self._toggle_solo(t)

        # Position bar
        self.step_cv=tk.Canvas(parent,height=10,bg="#090909",highlightthickness=0)
        self.step_cv.pack(fill="x",padx=6,pady=(0,4))
        self._draw_pos(-1)



    def _build_inline_fx(self,parent,track):
        frame=tk.Frame(parent,bg="#141414"); frame.pack(fill="both", expand=True)
        parent._fx_frame=frame

        # Track name header in FX panel
        hdr=tk.Frame(frame,bg="#171717"); hdr.pack(fill="x",padx=8,pady=(4,0))
        tk.Label(hdr,text=f"  {TLABEL[track]}",
            font=_f(mono=True,size=9,bold=True),
            fg=TRACK_COL[track],bg="#171717").pack(side="left")
        tk.Label(hdr,text="FX SENDS",
            font=_f(mono=True,size=7),
            fg=C["dim"],bg="#171717").pack(side="left",padx=(6,0))

        # Choke toggle (openhat only)
        if track=="openhat":
            choke_on=self.pattern.choke_on.get("openhat",True)
            cv=tk.StringVar(value="⚡ ON" if choke_on else "⚡ OFF")
            cb=tk.Button(hdr,textvariable=cv,font=_f(mono=True,size=7),
                fg="#ff9500" if choke_on else "#444444",
                bg="#1a1a1a",relief="flat",bd=0,cursor="hand2",
                command=lambda t=track,v=cv:self._toggle_choke(t,v))
            cb.pack(side="right",padx=6)
            self._choke_btns=getattr(self,"_choke_btns",{})
            self._choke_btns[track]={"btn":cb,"var":cv}
        inner=tk.Frame(frame,bg="#171717"); inner.pack(fill="x",padx=8,pady=4)

        for label,key,col,store in [
            ("REV", f"{track}_wet",  C["purple"], "rev"),
            ("DLY", f"{track}_send", C["orange"],  "dly"),
            ("VOL", track,           TRACK_COL[track], "vol"),
        ]:
            if store=="rev":   val=self.pattern.reverb.get(key,0.15); lo,hi=0.0,0.5
            elif store=="dly": val=self.pattern.delay.get(key,0.0);   lo,hi=0.0,1.0
            else:              val=self.pattern.gains.get(key,1.0);   lo,hi=0.0,1.5

            tk.Label(inner,text=label,font=_f(mono=True,size=8),fg=col,bg="#171717",width=3).pack(side="left")
            vl=tk.Label(inner,text=f"{val:.2f}",font=_f(mono=True,size=8),fg=col,bg="#171717",width=4)
            vl.pack(side="left")
            sl=ctk.CTkSlider(inner,from_=lo,to=hi,height=14,width=130,
                button_color=col,progress_color=col,
                command=lambda v,s=store,k=key,l=vl,t=track:self._on_fx_change(s,t,k,v,l))
            sl.set(val); sl.pack(side="left",padx=(0,12))
            self._fx_sliders[f"{store}_{track}"]=sl

    # ── Inline VEL ────────────────────────────

    def _build_inline_vel(self,parent,track):
        frame=tk.Frame(parent,bg="#171717"); frame.pack_forget()
        parent._vel_frame=frame

        ctrl=tk.Frame(frame,bg="#171717"); ctrl.pack(fill="x",padx=8,pady=(4,2))
        tk.Label(ctrl,text="VEL",font=_f(mono=True,size=8),fg=C["orange"],bg="#171717",width=3).pack(side="left")

        v_min=tk.DoubleVar(value=0.3); v_max=tk.DoubleVar(value=1.0)
        self._vel_min_v[track]=v_min; self._vel_max_v[track]=v_max

        for lbl,var,lo,hi in [("min",v_min,0.1,0.9),("max",v_max,0.2,1.0)]:
            tk.Label(ctrl,text=lbl,font=_f(mono=True,size=8),fg=C["dim"],bg="#171717").pack(side="left",padx=(8,2))
            ctk.CTkSlider(ctrl,from_=lo,to=hi,variable=var,height=14,width=90,
                button_color=C["orange"],progress_color=C["orange"],
                command=lambda v,t=track:self._clamp_vel(t)
            ).pack(side="left",padx=(0,6))

        tk.Button(ctrl,text="🎲",font=_f(mono=True,size=9),fg=C["orange"],bg="#1a1a1a",
            activebackground="#252525",relief="flat",bd=0,
            command=lambda t=track:self._rand_vel(t)
        ).pack(side="left",padx=(4,0))

        cv=tk.Canvas(frame,height=40,bg="#171717",highlightthickness=0)
        cv.pack(fill="x",padx=8,pady=(0,4))
        self._vel_cvs[track]=cv
        cv.bind("<Button-1>",  lambda e,t=track:self._vel_click(e,t))
        cv.bind("<B1-Motion>", lambda e,t=track:self._vel_click(e,t))
        cv.bind("<Configure>", lambda e,t=track:self._draw_vel_bars(t))

    # ── Toggle inline ─────────────────────────

    def _toggle_inline(self,track,row_type):
        current=self._inline_open[track]
        sc=self._seq_rows[track]
        if current==row_type:
            # Toggle off
            self._inline_open[track]=None
            sc.hide_fx()
        else:
            # Close all other open FX panels first
            for t in TRACKS:
                if self._inline_open.get(t) and t!=track:
                    self._inline_open[t]=None
                    self._seq_rows[t].hide_fx()
            self._inline_open[track]=row_type
            if row_type==ROW_FX:
                inline=self._inline_frames[track]
                sc.show_fx(inline)   # inline is direct child of sc.fx_panel

    def _show_fx_in_row(self, track):
        """Show FX sliders directly in the sequencer row (right side)."""
        if not hasattr(self, '_fx_row_frames'):
            self._fx_row_frames = {}
        # Remove old frame if exists
        if track in self._fx_row_frames:
            try: self._fx_row_frames[track].destroy()
            except: pass
        sc  = self._seq_rows[track]
        col = TRACK_COL[track]
        # Create frame inside the step canvas area (overlay on right)
        frame = tk.Frame(sc.row, bg="#171717")
        frame.pack(side="right", padx=4, pady=2)
        self._fx_row_frames[track] = frame

        for label, key, fcol, store in [
            ("REV", f"{track}_wet",  C["purple"], "rev"),
            ("DLY", f"{track}_send", C["orange"],  "dly"),
            ("VOL", track,           col,           "vol"),
        ]:
            if store=="rev":   val=self.pattern.reverb.get(key,0.15); lo,hi=0.0,0.5
            elif store=="dly": val=self.pattern.delay.get(key,0.0);   lo,hi=0.0,1.0
            else:              val=self.pattern.gains.get(key,1.0);   lo,hi=0.0,1.5

            tk.Label(frame, text=label, font=_f(mono=True,size=7),
                fg=fcol, bg="#171717", width=3).pack(side="left")
            vl = tk.Label(frame, text=f"{val:.2f}", font=_f(mono=True,size=7),
                fg=fcol, bg="#171717", width=4)
            vl.pack(side="left")
            sl = ctk.CTkSlider(frame, from_=lo, to=hi, height=12, width=80,
                button_color=fcol, progress_color=fcol,
                command=lambda v,s=store,k=key,l=vl,t=track:
                    self._on_fx_change(s,t,k,v,l))
            sl.set(val); sl.pack(side="left", padx=(0,6))
            self._fx_sliders[f"{store}_{track}"] = sl

    def _on_fx_change(self,store,track,key,val,lbl):
        val=float(val); lbl.configure(text=f"{val:.2f}")
        if store=="rev":
            self.pattern.reverb[key]=val
            if key in self._r_sliders: self._r_sliders[key].set(val)
        elif store=="dly":
            self.pattern.delay[key]=val
            if key in self._d_sliders: self._d_sliders[key].set(val)
        else:
            self.pattern.gains[track]=val
        self._dirty_set()

    def _draw_vel_bars(self,track):
        cv=self._vel_cvs.get(track)
        if not cv: return
        cv.delete("all")
        W=cv.winfo_width(); H=40
        if W<2: return
        w=W/STEPS; col=TRACK_COL[track]
        for i in range(STEPS):
            x=i*w; vel=self.pattern.velocities[track][i]
            active=self.pattern.steps[track][i]
            fill=col if active else C["dim"]
            bar_h=max(2,int(vel*(H-4)))
            cv.create_rectangle(x+1,0,x+w-1,H,fill="#1a1a1a",outline="")
            cv.create_rectangle(x+2,H-bar_h,x+w-2,H-1,fill=fill,outline="")
            if i%4==0: cv.create_line(x,0,x,4,fill=C["accent"],width=1)

    def _vel_click(self,event,track):
        cv=self._vel_cvs[track]; W=cv.winfo_width(); H=40
        if W<2: return
        step=int(event.x/(W/STEPS))
        if 0<=step<STEPS:
            self.pattern.velocities[track][step]=float(np.clip(1.0-event.y/H,0.0,1.0))
            self._draw_vel_bars(track); self._dirty_set()

    def _rand_vel(self,track):
        lo=self._vel_min_v[track].get(); hi=self._vel_max_v[track].get()
        self.pattern.randomize_velocities(track,lo,hi)
        self._draw_vel_bars(track); self._dirty_set()

    def _clamp_vel(self,track):
        lo=self._vel_min_v[track].get(); hi=self._vel_max_v[track].get()
        if lo>=hi: self._vel_min_v[track].set(max(0.1,hi-0.1))

    def _draw_pos(self,step):
        self.step_cv.delete("all")
        W=max(self.step_cv.winfo_width(),920); w=W/STEPS
        for i in range(STEPS):
            x=i*w
            fill=C["accent"] if i==step else("#252525" if i%4==0 else "#141414")
            self.step_cv.create_rectangle(x+1,1,x+w-1,9,fill=fill,outline="")

    # ══════════════════════════════════════════
    #  Editor
    # ══════════════════════════════════════════

    def _build_matrix_editor(self, parent):
        parent.grid_rowconfigure(0, weight=0)   # tab bar fixed
        parent.grid_rowconfigure(1, weight=2)   # matrix — 2/3
        parent.grid_rowconfigure(2, weight=1)   # param area — 1/3
        parent.grid_columnconfigure(0, weight=1)

        # Tab bar
        tabbar = ctk.CTkFrame(parent, fg_color=C["surface"], height=38, corner_radius=0)
        tabbar.grid(row=0, column=0, sticky="ew")
        tabbar.pack_propagate(False)
        self._ed_track_lbl = ctk.CTkLabel(tabbar, text="EDITOR  ·  KICK",
                                           font=F_HEAD, text_color=C["accent"])
        self._ed_track_lbl.pack(side="left", padx=12)
        tbf = ctk.CTkFrame(tabbar, fg_color="transparent")
        tbf.pack(side="right", padx=8)
        for tab in TABS:
            btn = ctk.CTkButton(tbf, text=tab, width=58, height=26, corner_radius=3,
                fg_color=C["surface"], text_color=C["dim"], font=F_TRACK,
                command=lambda t=tab: self._switch_tab(t))
            btn.pack(side="left", padx=2)
            self._tab_btns[tab] = btn

        # Matrix editor (fixed height)
        mat_wrap = ctk.CTkFrame(parent, fg_color=C["panel"], corner_radius=4)
        mat_wrap.grid(row=1, column=0, sticky="ew", padx=6, pady=(4,14))
        mat_wrap.grid_columnconfigure(0, weight=1)
        self._matrix = MatrixEditor(mat_wrap, self.pattern, on_dirty=self._dirty_set)
        self._matrix.grid(row=0, column=0, sticky="ew", padx=4, pady=4)

        # Param area (scrollable, expands)
        self._ed_content = ctk.CTkFrame(parent, fg_color="transparent")
        self._ed_content.grid(row=2, column=0, sticky="nsew")
        self._ed_content.grid_rowconfigure(0, weight=1)
        self._ed_content.grid_columnconfigure(0, weight=1)

        for name, builder in [
            ("_sound_panel",  self._make_sound_panel),
            ("_pitch_panel",  self._make_pitch_panel),
            ("_mixer_panel",  self._make_mixer_panel),
            ("_reverb_panel", self._make_reverb_panel),
            ("_delay_panel",  self._make_delay_panel),
            ("_smtx_panel",   self._make_smtx_panel),
        ]:
            panel = ctk.CTkFrame(self._ed_content, fg_color="transparent")
            panel.grid(row=0, column=0, sticky="nsew")
            if name in ("_mixer_panel","_reverb_panel","_delay_panel","_smtx_panel"):
                panel.grid_rowconfigure(0, weight=1)
            elif name == "_sound_panel":
                panel.grid_rowconfigure(0, weight=1)
            else:
                panel.grid_rowconfigure(1, weight=1)
            panel.grid_columnconfigure(0, weight=1)
            setattr(self, name, panel)
            builder(panel)

        self._switch_tab("SOUND")
        self._refresh_sound_editor("kick")

    def _make_sound_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1); panel.grid_columnconfigure(0, weight=1)
        self._param_panel = KnobPanel(panel, self.pattern, on_dirty=self._dirty_set)
        self._param_panel.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_pitch_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1); panel.grid_columnconfigure(0, weight=1)
        self._piano = PianoGrid(panel, self.pattern, on_dirty=self._on_piano_dirty)
        self._piano.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_mixer_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1); panel.grid_columnconfigure(0, weight=1)
        self._build_mixer_panel(panel)

    def _make_reverb_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1); panel.grid_columnconfigure(0, weight=1)
        self._reverb_knobs = FXKnobPanel(panel, self.pattern, "reverb",
                                          on_dirty=self._dirty_set)
        self._reverb_knobs.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)

    def _make_delay_panel(self, panel):
        panel.grid_rowconfigure(0, weight=1); panel.grid_columnconfigure(0, weight=1)
        self._delay_knobs = FXKnobPanel(panel, self.pattern, "delay",
                                         on_dirty=self._dirty_set)
        self._delay_knobs.grid(row=0, column=0, sticky="nsew", padx=4, pady=4)


    def _make_smtx_panel(self, panel):
        """S-MTX tab — matrix switches to synth param mode."""
        panel.grid_rowconfigure(0, weight=1); panel.grid_columnconfigure(0, weight=1)
        ctk.CTkLabel(panel,
            text="S-MTX  ·  drag per step to morph synth params",
            font=F_LABEL, text_color=C["green"]).grid(row=0, column=0)

    def _switch_tab(self, tab):
        # PITCH only for bass
        if tab == "PITCH" and self.sel_track.get() != "bass":
            tab = "SOUND"
        # Matrix mode: S-MTX tab = syn params, all other tabs = fx matrix
        if hasattr(self,"_matrix"):
            self._matrix._set_mode("syn" if tab == "S-MTX" else "fx")
        self.active_tab.set(tab)
        panels = {"SOUND":self._sound_panel,"PITCH":self._pitch_panel,
                  "MIXER":self._mixer_panel,"REVERB":self._reverb_panel,
                  "DELAY":self._delay_panel,"S-MTX":self._smtx_panel}
        for t, btn in self._tab_btns.items():
            if t not in TABS: continue
            if t == "PITCH" and self.sel_track.get() != "bass":
                btn.configure(fg_color=C["surface"], text_color="#2a2a2a")
            else:
                btn.configure(fg_color=TAB_COL[t] if t==tab else C["surface"],
                              text_color="#090909" if t==tab else C["dim"])
        for t, panel in panels.items():
            if t==tab: panel.lift()
            else:      panel.lower()
        if tab=="SOUND":   self._refresh_sound_editor(self.sel_track.get())
        elif tab=="PITCH": self._refresh_pitch_grid()


    def _refresh_sound_editor(self, track):
        col = TRACK_COL[track]
        self._ed_track_lbl.configure(
            text=f"EDITOR  ·  {TLABEL[track]}", text_color=col)
        if hasattr(self, "_param_panel") and self._param_panel:
            self._param_panel.set_track(track)

    def _build_pitch_grid(self, parent):
        """
        Bass pitch editor:
        - Top row: root note selector (C D E F G A B)
        - Middle: octave selector (1 2 3)
        - Bottom: 16 step buttons showing current note, click to apply root+oct
        """
        outer = ctk.CTkFrame(parent, fg_color=C["surface"], corner_radius=4)
        outer.grid(row=1, column=0, sticky="nsew", padx=10, pady=(0,8))

        # ── Root note row
        rf = ctk.CTkFrame(outer, fg_color="transparent")
        rf.pack(fill="x", padx=8, pady=(8,2))
        ctk.CTkLabel(rf, text="ROOT", font=F_SMALL,
                     text_color=C["dim"]).pack(side="left", padx=(0,8))
        self._root_var = tk.StringVar(value="C")
        self._oct_var  = tk.StringVar(value="2")
        for note in ["C","D","E","F","G","A","B"]:
            ctk.CTkButton(rf, text=note, width=38, height=30, corner_radius=3,
                fg_color=C["card"], hover_color=C["green"],
                text_color=C["green"], font=F_TRACK,
                command=lambda n=note: self._set_root(n)
            ).pack(side="left", padx=2)
        # Sharps
        for note in ["C#","D#","F#","G#","A#"]:
            ctk.CTkButton(rf, text=note, width=34, height=30, corner_radius=3,
                fg_color=C["card"], hover_color="#446644",
                text_color="#668866", font=F_SMALL,
                command=lambda n=note: self._set_root(n)
            ).pack(side="left", padx=1)

        # ── Octave + tools row
        of = ctk.CTkFrame(outer, fg_color="transparent")
        of.pack(fill="x", padx=8, pady=2)
        ctk.CTkLabel(of, text="OCT", font=F_SMALL,
                     text_color=C["dim"]).pack(side="left", padx=(0,8))
        for oct in ["1","2","3"]:
            ctk.CTkButton(of, text=oct, width=38, height=28, corner_radius=3,
                fg_color=C["card"], hover_color=C["green"],
                text_color=C["green"], font=F_TRACK,
                command=lambda o=oct: self._set_octave(o)
            ).pack(side="left", padx=2)
        ctk.CTkLabel(of, text=" │ ", font=F_SMALL,
                     text_color=C["dim"]).pack(side="left")
        # Scale fill buttons
        for lbl, scale in [("Minor","minor"),("Major","major"),("Pent","pent")]:
            ctk.CTkButton(of, text=lbl, width=52, height=28, corner_radius=3,
                fg_color=C["surface"], hover_color=C["border"],
                text_color=C["dim"], font=F_SMALL,
                command=lambda s=scale: self._fill_scale(s)
            ).pack(side="left", padx=2)
        ctk.CTkButton(of, text="🎲", width=32, height=28, corner_radius=3,
            fg_color=C["surface"], hover_color=C["border"],
            text_color=C["green"], font=F_SMALL,
            command=self._rand_pitch
        ).pack(side="left", padx=2)

        # ── Step buttons row
        bf = ctk.CTkFrame(outer, fg_color="transparent")
        bf.pack(fill="x", padx=8, pady=(4,8))
        self._pitch_btns = []
        for step in range(STEPS):
            note = self.pattern.bass_notes[step]
            active = self.pattern.steps["bass"][step]
            btn = ctk.CTkButton(bf, text=note, width=50, height=44,
                corner_radius=3,
                fg_color=C["green"] if active else C["card"],
                hover_color=C["surface"],
                border_width=1, border_color=C["green"],
                font=F_SMALL,
                text_color="#090909" if active else C["green"],
                command=lambda s=step: self._step_pitch_click(s))
            btn.pack(side="left", padx=1)
            self._pitch_btns.append(btn)

    def _set_root(self, note):
        """Set all ACTIVE bass steps to note + current octave."""
        oct = self._oct_var.get() if hasattr(self,'_oct_var') else "2"
        full = f"{note}{oct}"
        from sequencer import BASS_NOTE_NAMES
        if full not in BASS_NOTE_NAMES: full = BASS_NOTE_NAMES[0]
        for i in range(STEPS):
            if self.pattern.steps["bass"][i]:
                self.pattern.bass_notes[i] = full
        self._refresh_pitch_grid(); self._dirty_set()

    def _set_octave(self, oct):
        """Shift all active bass steps to new octave."""
        if hasattr(self, '_oct_var'): self._oct_var.set(oct)
        from sequencer import BASS_NOTE_NAMES
        for i in range(STEPS):
            if self.pattern.steps["bass"][i]:
                cur = self.pattern.bass_notes[i]
                root = cur[:-1]
                self.pattern.bass_notes[i] = f"{root}{oct}" if f"{root}{oct}" in BASS_NOTE_NAMES else cur
        self._refresh_pitch_grid(); self._dirty_set()

    def _step_pitch_click(self, step):
        """Click a step: cycle to next note in chromatic scale."""
        from sequencer import BASS_NOTE_NAMES
        cur = self.pattern.bass_notes[step]
        idx = (BASS_NOTE_NAMES.index(cur)+1) % len(BASS_NOTE_NAMES)
        self.pattern.bass_notes[step] = BASS_NOTE_NAMES[idx]
        self._refresh_pitch_grid(); self._dirty_set()

    def _fill_scale(self, scale_type):
        """Fill active bass steps with notes from a scale."""
        import numpy as np
        from sequencer import BASS_NOTE_NAMES, BASS_NOTES
        root = getattr(self,'_root_var',None)
        root = root.get() if root else "C"
        oct  = getattr(self,'_oct_var',None)
        oct  = oct.get() if oct else "2"
        scales = {
            "minor": [0,2,3,5,7,8,10],
            "major": [0,2,4,5,7,9,11],
            "pent":  [0,3,5,7,10],
        }
        intervals = scales.get(scale_type,[0,2,4,7,9])
        # Build available notes from root+oct
        all_notes = list(BASS_NOTE_NAMES)
        # Find root index
        root_full = f"{root}{oct}"
        if root_full not in all_notes: root_full = all_notes[7]
        root_idx = all_notes.index(root_full)
        scale_notes = [all_notes[min(root_idx+i, len(all_notes)-1)]
                       for i in intervals if root_idx+i < len(all_notes)]
        if not scale_notes: return
        active_steps = [i for i in range(STEPS) if self.pattern.steps["bass"][i]]
        for i, step in enumerate(active_steps):
            self.pattern.bass_notes[step] = scale_notes[i % len(scale_notes)]
        self._refresh_pitch_grid(); self._dirty_set()


    def _refresh_pitch_grid(self):
        # Refresh piano grid if it exists
        if hasattr(self,'_piano') and self._piano:
            self._piano.refresh()
        # Legacy pitch btns (may not exist anymore)
        if not hasattr(self,'_pitch_btns'): return
        for step,btn in enumerate(self._pitch_btns):
            note=self.pattern.bass_notes[step]; active=self.pattern.steps["bass"][step]
            btn.configure(text=note,fg_color=C["green"] if active else C["card"],
                          text_color="#090909" if active else C["green"])

    def _build_mixer_panel(self,parent):
        sf=ctk.CTkScrollableFrame(parent,fg_color="transparent")
        sf.grid(row=0,column=0,sticky="nsew",padx=10,pady=8)
        ctk.CTkLabel(sf,text="TRACK LEVELS",font=F_HEAD,text_color=C["cyan"]).pack(anchor="w",padx=4,pady=(0,4))
        for track in TRACKS:
            row=ctk.CTkFrame(sf,fg_color="transparent"); row.pack(fill="x",pady=2)
            mb=ctk.CTkButton(row,text="M",width=24,height=22,corner_radius=3,
                fg_color=C["surface"],hover_color=C["border"],text_color=C["dim"],font=F_LABEL,
                command=lambda t=track:self._toggle_mute(t))
            mb.pack(side="right",padx=(2,0)); self._mute_btns[track]=mb
            ctk.CTkLabel(row,text=TLABEL[track],width=48,font=F_TRACK,
                         text_color=TRACK_COL[track]).pack(side="left")
            ctk.CTkSlider(row,from_=0,to=1.5,variable=self.gains[track],
                button_color=TRACK_COL[track],progress_color=TRACK_COL[track],height=14,
                command=lambda v:self._dirty_set()).pack(side="left",fill="x",expand=True,padx=4)

    def _build_reverb_panel(self,parent):
        hdr=ctk.CTkFrame(parent,fg_color="transparent"); hdr.pack(fill="x",padx=10,pady=(8,4))
        ctk.CTkLabel(hdr,text="REVERB",font=F_HEAD,text_color=C["purple"]).pack(side="left")
        ctk.CTkButton(hdr,text="🎲  Random",command=self._rand_reverb,
            fg_color=C["surface"],hover_color=C["border"],text_color=C["purple"],
            font=F_LABEL,height=26,corner_radius=4).pack(side="right")
        rev_sf=ctk.CTkScrollableFrame(parent,fg_color=C["surface"],corner_radius=4)
        rev_sf.pack(fill="both",expand=True,padx=10,pady=(0,8))
        for param,(lo,hi) in REVERB_RANGES.items():
            val=self.pattern.reverb[param]
            row=ctk.CTkFrame(rev_sf,fg_color="transparent"); row.pack(fill="x",pady=3,padx=6)
            ctk.CTkLabel(row,text=REVERB_LABELS[param],width=96,anchor="w",
                         font=F_LABEL,text_color=C["text"]).pack(side="left")
            vl=ctk.CTkLabel(row,text=f"{val:.2f}",width=52,font=F_MONO,text_color=C["purple"])
            vl.pack(side="right",padx=(0,2)); self._r_vlbls[param]=vl
            sl=ctk.CTkSlider(row,from_=lo,to=hi,height=14,
                button_color=C["purple"],progress_color=C["purple"],
                command=lambda v,p=param,l=vl:self._on_reverb(p,v,l))
            sl.set(val); sl.pack(side="left",fill="x",expand=True,padx=6); self._r_sliders[param]=sl

    def _build_delay_panel(self,parent):
        hdr=ctk.CTkFrame(parent,fg_color="transparent"); hdr.pack(fill="x",padx=10,pady=(8,4))
        ctk.CTkLabel(hdr,text="RHYTHM DELAY",font=F_HEAD,text_color=C["orange"]).pack(side="left")
        ctk.CTkButton(hdr,text="🎲  Random",command=self._rand_delay,
            fg_color=C["surface"],hover_color=C["border"],text_color=C["orange"],
            font=F_LABEL,height=26,corner_radius=4).pack(side="right")
        dly_sf=ctk.CTkScrollableFrame(parent,fg_color=C["surface"],corner_radius=4)
        dly_sf.pack(fill="both",expand=True,padx=10,pady=(0,8))
        ctk.CTkLabel(dly_sf,text="DELAY SETTINGS",font=F_LABEL,
                     text_color=C["dim"]).pack(anchor="w",padx=6,pady=(4,2))
        for param,(lo,hi) in DELAY_PARAM_RANGES.items():
            val=self.pattern.delay.get(param,DEFAULT_DELAY[param])
            row=ctk.CTkFrame(dly_sf,fg_color="transparent"); row.pack(fill="x",pady=3,padx=6)
            ctk.CTkLabel(row,text=DELAY_PARAM_LABELS[param],width=96,anchor="w",
                         font=F_LABEL,text_color=C["text"]).pack(side="left")
            vl=ctk.CTkLabel(row,text=f"{val:.2f}",width=52,font=F_MONO,text_color=C["orange"])
            vl.pack(side="right",padx=(0,2)); self._d_vlbls[param]=vl
            sl=ctk.CTkSlider(row,from_=lo,to=hi,height=14,
                button_color=C["orange"],progress_color=C["orange"],
                command=lambda v,p=param,l=vl:self._on_delay_param(p,v,l))
            sl.set(val); sl.pack(side="left",fill="x",expand=True,padx=6); self._d_sliders[param]=sl
        ctk.CTkLabel(dly_sf,text="SEND PER TRACK",font=F_LABEL,
                     text_color=C["dim"]).pack(anchor="w",padx=6,pady=(10,2))
        for track in TRACKS:
            send_key=f"{track}_send"; val=self.pattern.delay.get(send_key,0.0)
            row=ctk.CTkFrame(dly_sf,fg_color="transparent"); row.pack(fill="x",pady=2,padx=6)
            ctk.CTkLabel(row,text=TLABEL[track],width=48,font=F_TRACK,
                         text_color=TRACK_COL[track]).pack(side="left")
            vl=ctk.CTkLabel(row,text=f"{val:.2f}",width=46,font=F_MONO,text_color=C["orange"])
            vl.pack(side="right",padx=(0,2)); self._d_vlbls[send_key]=vl
            sl=ctk.CTkSlider(row,from_=0.0,to=1.0,height=14,
                button_color=C["orange"],progress_color=C["orange"],
                command=lambda v,k=send_key,l=vl:self._on_delay_send(k,v,l))
            sl.set(val); sl.pack(side="left",fill="x",expand=True,padx=4); self._d_sliders[send_key]=sl


    def _build_sidebar(self,parent):
        ctk.CTkFrame(parent,fg_color="transparent",height=6).pack()

        save_items = [
            ("💾  Mix WAV",     C["accent"],  "#c04000", "mix_wav"),
            ("🥁  Stems WAV",   "#1a6666",    "#145555", "stem_wav"),
            ("🎛   Kit WAV",    "#1a4a1a",    "#123a12", "kit_wav"),
            ("🎵  Mix MIDI",    "#3a1a5a",    "#2a1040", "mix_midi"),
            ("🎹  Stems MIDI",  "#4a2a1a",    "#361d0f", "stem_midi"),
        ]
        for text, fg, hover, action in save_items:
            ctk.CTkButton(parent, text=text,
                command=lambda a=action: self._save_action(a),
                fg_color=fg, hover_color=hover, text_color="white",
                font=F_LABEL, height=30, corner_radius=4,
                anchor="w",
            ).pack(fill="x", padx=10, pady=2)

        ctk.CTkFrame(parent,fg_color=C["border"],height=1).pack(fill="x",padx=10,pady=4)
        ctk.CTkButton(parent,text="CLR",command=self._clear,
            fg_color=C["surface"],hover_color=C["border"],text_color=C["dim"],
            font=F_MONO,height=28,corner_radius=4).pack(fill="x",padx=10,pady=2)

    def _lbl(self,p,t):
        ctk.CTkLabel(p,text=t,font=F_LABEL,text_color=C["dim"]).pack(padx=12,pady=(10,0),anchor="w")

    def _build_transport(self,parent):
        inner=ctk.CTkFrame(parent,fg_color="transparent"); inner.pack(expand=True)
        ctk.CTkButton(inner,text="🎲  RANDOMIZE",command=self._randomize,
            fg_color=C["surface"],hover_color=C["border"],text_color=C["green"],
            font=F_HEAD,width=150,height=38,corner_radius=4).pack(side="left",padx=6)
        ctk.CTkButton(inner,text="CLR",command=self._clear,
            fg_color=C["surface"],hover_color=C["border"],text_color=C["dim"],
            font=F_MONO,width=52,height=38,corner_radius=4).pack(side="left",padx=4)
        self._play_btn=ctk.CTkButton(inner,text="▶  PLAY",command=self._toggle_play,
            fg_color=C["green"],hover_color="#50cc00",text_color="#090909",
            font=F_HEAD,width=120,height=38,corner_radius=4)
        self._play_btn.pack(side="left",padx=10)
        self._status=ctk.CTkLabel(inner,text="",font=F_MONO,text_color=C["dim"])
        self._status.pack(side="left",padx=10)

    # ══════════════════════════════════════════
    #  Interactions
    # ══════════════════════════════════════════

    def _toggle(self,track,step):
        self.pattern.steps[track][step]=not self.pattern.steps[track][step]
        self._seq_rows[track].refresh()
        if self._matrix and track==self.sel_track.get(): self._matrix.refresh()
        if track=="bass" and self.active_tab.get()=="PITCH": self._refresh_pitch_grid()
        if self._inline_open.get(track)==ROW_VEL: self._draw_vel_bars(track)
        self._dirty_set()

    def _open_editor(self,track):
        prev = self.sel_track.get()
        self.sel_track.set(track)
        if self._matrix:
            self._matrix.set_track(track)
        if prev != track:
            self._seq_rows[prev].set_selected(False)
        self._seq_rows[track].set_selected(True)
        if track == "bass":
            self._switch_tab("PITCH")   # auto-show pitch grid for bass
        else:
            self._switch_tab("SOUND")
            self._refresh_sound_editor(track)

    def _rand_track(self,track):
        if self.pat_sty.get()=="euclidean":
            p,s=EUCLIDEAN_DEFAULTS[track]; self.pattern.steps[track]=euclidean_pattern(p,s)
        else:
            d=float(np.clip(DEFAULT_DENSITIES[track]+np.random.uniform(-0.15,0.15),0.05,0.95))
            self.pattern.steps[track]=random_pattern(d)
        self.pattern.velocities[track]=[float(np.clip(np.random.normal(0.8,0.15),0.3,1.0)) for _ in range(STEPS)]
        if track=="bass":
            self.pattern._rand_bass()
            if self.active_tab.get()=="PITCH": self._refresh_pitch_grid()
        self._seq_rows[track].refresh()
        if self._inline_open.get(track)==ROW_VEL: self._draw_vel_bars(track)
        self._dirty_set()

    def _on_param(self,param,val,lbl):
        self.pattern.params[self.sel_track.get()][param]=float(val)
        lbl.configure(text=f"{float(val):.2f}"); self._dirty_set()

    def _on_reverb(self,param,val,lbl):
        self.pattern.reverb[param]=float(val); lbl.configure(text=f"{float(val):.2f}")
        track=param.replace("_wet","")
        if f"rev_{track}" in self._fx_sliders: self._fx_sliders[f"rev_{track}"].set(float(val))
        self._dirty_set()

    def _on_delay_param(self,param,val,lbl):
        self.pattern.delay[param]=float(val); lbl.configure(text=f"{float(val):.2f}"); self._dirty_set()

    def _on_delay_send(self,key,val,lbl):
        self.pattern.delay[key]=float(val); lbl.configure(text=f"{float(val):.2f}")
        track=key.replace("_send","")
        if f"dly_{track}" in self._fx_sliders: self._fx_sliders[f"dly_{track}"].set(float(val))
        self._dirty_set()

    def _toggle_choke(self, track, lbl_var):
        current = self.pattern.choke_on.get(track, True)
        new_val = not current
        self.pattern.choke_on[track] = new_val
        lbl_var.set("⚡ ON" if new_val else "⚡ OFF")
        if track in getattr(self,"_choke_btns",{}):
            self._choke_btns[track]["btn"].configure(
                fg="#ff9500" if new_val else "#444444")
        self._dirty_set()

    def _rand_sound(self):
        track=self.sel_track.get(); self.pattern.randomize_sound(track)
        self._refresh_sound_editor(track); self._dirty_set()

    def _rand_pitch(self):
        self.pattern.randomize_bass_pitch()
        self._refresh_pitch_grid(); self._dirty_set()

    def _on_piano_dirty(self):
        """Called when PianoGrid changes a note."""
        self._dirty_set()
        # Also refresh seq canvas for bass
        if "bass" in self._seq_rows:
            self._seq_rows["bass"].refresh()

    def _rand_groove(self):
        import random; chosen=random.choice(list(GROOVE_STYLES.keys()))
        self.groove_v.set(chosen); self._on_groove(chosen)

    def _rand_reverb(self):
        self.pattern.randomize_reverb()
        for p,sl in self._r_sliders.items():
            v=self.pattern.reverb[p]; sl.set(v); self._r_vlbls[p].configure(text=f"{v:.2f}")
        self._dirty_set()

    def _rand_delay(self):
        for param,(lo,hi) in DELAY_PARAM_RANGES.items():
            self.pattern.delay[param]=float(np.random.uniform(lo,hi))
        for track in TRACKS:
            self.pattern.delay[f"{track}_send"]=float(np.random.uniform(0.0,0.4))
        for k,sl in self._d_sliders.items():
            v=self.pattern.delay.get(k,0.0); sl.set(v); self._d_vlbls[k].configure(text=f"{v:.2f}")
        self._dirty_set()

    def _cycle_bass_note(self,step):
        cur=self.pattern.bass_notes[step]; idx=(BASS_NOTE_NAMES.index(cur)+1)%len(BASS_NOTE_NAMES)
        self.pattern.bass_notes[step]=BASS_NOTE_NAMES[idx]
        self._refresh_pitch_grid(); self._dirty_set()

    def _set_all_octave(self,oct_str):
        notes=[n for n in BASS_NOTE_NAMES if n.endswith(oct_str)]
        if not notes: return
        for i in range(STEPS):
            root=self.pattern.bass_notes[i][:-1]
            self.pattern.bass_notes[i]=next((n for n in notes if n.startswith(root)),notes[0])
        self._refresh_pitch_grid(); self._dirty_set()

    def _adj_bpm(self,d):
        v=float(np.clip(self.bpm.get()+d,60,200)); self.bpm.set(v); self._on_bpm(v)

    def _on_bpm(self,val): self._bpm_lbl.configure(text=str(int(float(val)))); self._dirty_set()
    def _on_groove(self,val): self.pattern.groove_offsets=list(GROOVE_STYLES.get(val,[0.0]*STEPS)); self._dirty_set()
    def _dirty_set(self): self._dirty=True

    def _toggle_mute(self, track):
        m = not self.mutes[track].get()
        self.mutes[track].set(m)
        # Update seq canvas mute button
        sc = self._seq_rows.get(track)
        if sc:
            sc.mute_btn.set_active(m)
            sc.mute_btn.fg = "#ff3300" if m else "#888888"
            sc.mute_btn._draw(False)
        # Update mixer mute button if exists
        if track in self._mute_btns:
            self._mute_btns[track].configure(
                fg_color=C["accent"] if m else C["surface"],
                text_color=C["text"] if m else C["dim"])
        self._dirty_set()

    def _toggle_solo(self, track):
        """Solo: only this track plays, all others muted."""
        any_solo = any(self._solos.values())
        if self._solos[track]:
            # Un-solo: restore all
            self._solos[track] = False
            for t in TRACKS:
                self.mutes[t].set(False)
                sc = self._seq_rows.get(t)
                if sc:
                    sc.mute_btn.set_active(False)
                    sc.mute_btn.fg = "#888888"
                    sc.mute_btn._draw(False)
                    sc.solo_btn.set_active(False)
        else:
            # Solo this track
            for t in TRACKS:
                self._solos[t] = (t == track)
                is_muted = (t != track)
                self.mutes[t].set(is_muted)
                sc = self._seq_rows.get(t)
                if sc:
                    sc.mute_btn.set_active(is_muted)
                    sc.mute_btn.fg = "#ff3300" if is_muted else "#888888"
                    sc.mute_btn._draw(False)
                    sc.solo_btn.set_active(t == track)
        self._dirty_set()

    def _randomize(self):
        self.pattern.randomize(style=self.pat_sty.get(),groove=self.groove_v.get())
        for sc in self._seq_rows.values(): sc.refresh()
        if self._matrix: self._matrix.refresh()
        tab=self.active_tab.get()
        if tab=="SOUND": self._refresh_sound_editor(self.sel_track.get())
        elif tab=="PITCH": self._refresh_pitch_grid()
        for t in TRACKS:
            if self._inline_open.get(t)==ROW_VEL:
                self.root.after(50,lambda tr=t:self._draw_vel_bars(tr))
        self._dirty_set()

    def _clear(self):
        for t in TRACKS: self.pattern.steps[t]=[False]*STEPS
        for sc in self._seq_rows.values(): sc.refresh()
        if self.active_tab.get()=="PITCH": self._refresh_pitch_grid()
        for t in TRACKS:
            if self._inline_open.get(t)==ROW_VEL: self._draw_vel_bars(t)
        self._dirty_set()

    def _get_gains(self):
        any_solo = any(self._solos.values())
        return {t: (0.0 if (self.mutes[t].get() or
                    (any_solo and not self._solos[t]))
                    else self.gains[t].get())
                for t in TRACKS}

    # ══════════════════════════════════════════
    #  Playback
    # ══════════════════════════════════════════

    def _render_now(self):
        from sequencer import render_pattern
        return render_pattern(self.pattern,bpm=self.bpm.get(),track_gains=self._get_gains())

    def _toggle_play(self):
        if self._playing: self._stop()
        else: self._play()

    def _play(self):
        self._playing=True; self._stop_evt.clear()
        self._play_btn.configure(text="■  STOP",fg_color=C["accent"],
                                 hover_color="#c04000",text_color="white")
        threading.Thread(target=self._loop,daemon=True).start()

    def _stop(self):
        self._stop_evt.set(); self._playing=False
        player=getattr(self,"_player",None)
        if player: player.stop(); self._player=None
        self._play_btn.configure(text="▶  PLAY",fg_color=C["green"],
                                 hover_color="#50cc00",text_color="#090909")
        self.root.after(80,lambda:self._draw_pos(-1))
        self.root.after(80,lambda:[sc.set_step(-1) for sc in self._seq_rows.values()])
        self.root.after(0,lambda:self._status.configure(text=""))

    def _loop(self):
        """
        Gapless loop. Render runs in a separate continuous thread.
        The loop only pushes bars — never waits for render.
        Parameter changes are picked up within 1 bar (no gap, no stop).
        """
        from audio_engine import GaplessPlayer
        from sequencer import SR
        import copy

        # ── Render thread: always keeps _next_bar fresh ──────────────────
        # Uses a snapshot of pattern so GUI edits don't corrupt mid-render
        self._next_bar   = None
        self._last_save_dir = None  # remember last save folder
        self._render_evt = threading.Event()
        self._render_evt.clear()

        def _render_worker():
            while not self._stop_evt.is_set():
                # Snapshot pattern state (fast copy of data arrays)
                try:
                    audio = self._render_now()
                    self._next_bar = audio
                    self._render_evt.set()
                except Exception:
                    pass
                # Wait until dirty again or stop
                while not self._dirty and not self._stop_evt.is_set():
                    time.sleep(0.02)
                self._dirty = False

        render_thread = threading.Thread(target=_render_worker, daemon=True)
        render_thread.start()

        # Wait for first render
        self.root.after(0, lambda: self._status.configure(text="rendering…"))
        self._render_evt.wait(timeout=5.0)
        self.root.after(0, lambda: self._status.configure(text=""))

        if self._next_bar is None:
            player = None
        else:
            player = GaplessPlayer()
            self._player = player
            player.start()
            # Prime with two bars so ping-pong has no cold start gap
            player.push(self._next_bar)
            player.push(self._next_bar)
            self._render_evt.clear()
            self._dirty = True   # kick next render immediately

        bar_start = time.perf_counter()
        current   = self._next_bar

        while not self._stop_evt.is_set():
            if player is None:
                time.sleep(0.1); continue

            bpm      = self.bpm.get()
            step_dur = 60.0 / bpm / 4
            bar_dur  = current.shape[0] / SR if current is not None else 2.0

            # Animate LEDs — locked to wall clock
            for step in range(STEPS):
                if self._stop_evt.is_set():
                    player.stop(); return
                self.root.after(0,
                    lambda s=step: [sc.set_step(s) for sc in self._seq_rows.values()])
                self.root.after(0, lambda s=step: self._draw_pos(s))
                nxt = bar_start + (step + 1) * step_dur
                slp = nxt - time.perf_counter()
                if slp > 0:
                    time.sleep(slp)

            # Use latest render if available, else repeat current bar (no gap)
            if self._render_evt.is_set() and self._next_bar is not None:
                current = self._next_bar
                self._render_evt.clear()
                self.root.after(0, lambda: self._status.configure(text=""))

            # Push BEFORE advancing clock — guarantees no gap
            player.push(current)
            bar_start += bar_dur

        player.stop()
        self._stop_evt.set()   # signal render_worker to stop


    def _bg_render(self):
        # Mark kick as initially selected
        self.root.after(100, lambda: self._seq_rows["kick"].set_selected(True))
        self._cache[0]=self._render_now(); self._dirty=False

    def _open_save_menu(self):
        """Open floating save/export menu below the save button."""
        SaveMenu(self.root, self.root, self._save_btn, self)

    def _get_save_dir(self):
        """Return last save dir or Desktop."""
        if getattr(self,'_last_save_dir',None) and os.path.isdir(self._last_save_dir):
            return self._last_save_dir
        desk = os.path.join(os.path.expanduser("~"),"Desktop")
        return desk if os.path.isdir(desk) else os.path.expanduser("~")

    def _save_action(self, action):
        """Dispatch to correct save handler."""
        handlers = {
            "mix_wav":   self._save_mix_wav,
            "stem_wav":  self._save_stem_wav,
            "kit_wav":   self._save_kit_wav,
            "mix_midi":  self._save_mix_midi,
            "stem_midi": self._save_stem_midi,
        }
        handler = handlers.get(action)
        if handler: handler()

    # ── WAV exports ───────────────────────────────────────────

    def _save_mix_wav(self):
        from audio_engine import write_wav_file
        ts  = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = int(self.bpm.get())
        path = filedialog.asksaveasfilename(
            title="Save Full Mix WAV", initialdir=self._get_save_dir(),
            initialfile=f"groovy_mix_{bpm}bpm_{ts}.wav",
            defaultextension=".wav", filetypes=[("WAV","*.wav")])
        if not path: return
        self._last_save_dir = os.path.dirname(path)
        bar = self._render_now(); looped = np.tile(bar,(4,1))
        try:
            import soundfile as sf; sf.write(path, looped, 44100, subtype="PCM_24")
        except Exception: write_wav_file(looped, path)
        dur = looped.shape[0]/44100
        if self._playing: self._stop()
        messagebox.showinfo("Saved", f"Saved: {os.path.basename(path)}\n{dur:.1f}s - 4 bars - {bpm} BPM")

    def _save_stem_wav(self):
        """Save one WAV per track (stem export)."""
        from audio_engine import write_wav_file
        from sequencer import render_pattern, TRACKS, SR
        ts  = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = int(self.bpm.get())
        folder = filedialog.askdirectory(
            title="Choose folder for stems", initialdir=self._get_save_dir())
        if not folder: return
        self._last_save_dir = folder
        saved = []
        for track in TRACKS:
            # Render with only this track active
            gains = {t: (1.0 if t==track else 0.0) for t in TRACKS}
            bar   = render_pattern(self.pattern, bpm=float(self.bpm.get()),
                                   track_gains=gains)
            looped = np.tile(bar,(4,1))
            path   = os.path.join(folder, f"stem_{track}_{bpm}bpm_{ts}.wav")
            try:
                import soundfile as sf; sf.write(path, looped, SR, subtype="PCM_24")
            except: write_wav_file(looped, path)
            saved.append(track)
        if self._playing: self._stop()
        messagebox.showinfo("Stems Saved", f"Saved {len(saved)} stems in:\n{folder}")

    def _save_kit_wav(self):
        """Save one-shot WAV per drum sound (single hit at default params)."""
        from audio_engine import write_wav_file
        from sequencer import SR
        import synths
        ts     = datetime.now().strftime("%Y%m%d_%H%M%S")
        folder = filedialog.askdirectory(
            title="Choose folder for kit", initialdir=self._get_save_dir())
        if not folder: return
        self._last_save_dir = folder
        kit_renders = {}
        p = self.pattern.params
        from sequencer import PARAM_RANGES
        for track in ["kick","snare","hihat","openhat","clap"]:
            # Collect all unique synth param combinations across active steps
            syn_steps = getattr(self.pattern, 'syn_steps', {}).get(track, {})
            active_steps = [i for i in range(16) if self.pattern.steps[track][i]]
            if not active_steps: active_steps = [0]
            seen_combos = {}  # hash -> (pp, step)
            for step in active_steps:
                pp_step = dict(p[track])
                for param, step_vals in syn_steps.items():
                    if step in step_vals and param in pp_step:
                        lo, hi = PARAM_RANGES.get(track, {}).get(param, (0,1))
                        pp_step[param] = lo + float(step_vals[step]) * (hi - lo)
                combo_key = str(sorted(pp_step.items()))
                if combo_key not in seen_combos:
                    seen_combos[combo_key] = (pp_step, step)
            for combo_key, (pp, step) in seen_combos.items():
                step_sfx = f"_s{step}" if len(seen_combos) > 1 else ""
                if track=="kick":
                    audio = synths.synth_kick(**pp)
                elif track=="snare":
                    audio = synths.synth_snare(**pp)
                elif track in ("hihat","openhat"):
                    audio = synths.synth_hihat(
                        decay=pp["decay"], base_freq=pp["base_freq"],
                        n_partials=max(1,int(pp["n_partials"])),
                        inharmonicity=pp["inharmonicity"],
                        plate_mode=pp["plate_mode"],
                        noise_color=pp["noise_color"], drive=pp["drive"])
                elif track=="clap":
                    audio = synths.synth_clap(
                        n_layers=max(1,int(pp["n_layers"])),
                        spread_ms=pp["spread_ms"], layer_decay=pp["layer_decay"],
                        body_decay=pp["body_decay"], body_freq=pp["body_freq"],
                        drive=pp["drive"], fold_amt=pp["fold_amt"])
                stereo = np.stack([audio,audio],axis=-1)
                path   = os.path.join(folder, f"kit_{track}{step_sfx}_{ts}.wav")
                try:
                    import soundfile as sf; sf.write(path, stereo, SR, subtype="PCM_24")
                except: write_wav_file(stereo, path)
                kit_renders[f"{track}{step_sfx}"] = path
        # Bass: one shot per unique note in pattern
        from sequencer import BASS_NOTES
        pp = p["bass"]
        unique_notes = list(set(
            self.pattern.bass_notes[i]
            for i in range(16) if self.pattern.steps["bass"][i]))
        for note in unique_notes[:8]:   # max 8 unique notes
            hz    = BASS_NOTES.get(note, 65.41)
            audio = synths.synth_bass(note_hz=hz, **{k:v for k,v in pp.items()})
            stereo = np.stack([audio,audio],axis=-1)
            path   = os.path.join(folder, f"kit_bass_{note}_{ts}.wav")
            try:
                import soundfile as sf; sf.write(path, stereo, SR, subtype="PCM_24")
            except: write_wav_file(stereo, path)
        messagebox.showinfo("Kit Saved", f"Saved {len(kit_renders)+len(unique_notes)} samples in:\n{folder}")

    # ── MIDI exports ──────────────────────────────────────────

    def _save_mix_midi(self):
        """All tracks in one MIDI file."""
        ts  = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = float(self.bpm.get())
        path = filedialog.asksaveasfilename(
            title="Save MIDI", initialdir=self._get_save_dir(),
            initialfile=f"groovy_mix_{int(bpm)}bpm_{ts}.mid",
            defaultextension=".mid", filetypes=[("MIDI","*.mid"),("MIDI","*.midi")])
        if not path: return
        self._last_save_dir = os.path.dirname(path)
        drum_events = build_drum_midi_events(self.pattern, bpm)
        bass_events = build_bass_midi_events(self.pattern, bpm)
        all_tracks  = list(drum_events.values())
        if bass_events: all_tracks.append(bass_events)
        _write_midi(path, all_tracks, bpm=bpm)
        if self._playing: self._stop()
        messagebox.showinfo("MIDI Saved", f"Saved: {os.path.basename(path)}")

    def _save_stem_midi(self):
        """One MIDI file per track."""
        ts  = datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm = float(self.bpm.get())
        folder = filedialog.askdirectory(
            title="Choose folder for MIDI stems", initialdir=self._get_save_dir())
        if not folder: return
        self._last_save_dir = folder
        drum_events = build_drum_midi_events(self.pattern, bpm)
        for track, evts in drum_events.items():
            path = os.path.join(folder, f"midi_{track}_{int(bpm)}bpm_{ts}.mid")
            _write_midi(path, [evts], bpm=bpm)
        bass_events = build_bass_midi_events(self.pattern, bpm)
        if bass_events:
            path = os.path.join(folder, f"midi_bass_{int(bpm)}bpm_{ts}.mid")
            _write_midi(path, [bass_events], bpm=bpm)
        if self._playing: self._stop()
        messagebox.showinfo("MIDI Stems Saved", f"Files saved in:\n{folder}")

    # Legacy alias
    def _save_wav(self): self._save_mix_wav()


    def _stop(self):
        self._stop_evt.set(); self._playing=False
        player=getattr(self,"_player",None)
        if player: player.stop(); self._player=None
        self._play_btn.configure(text="▶  PLAY",fg_color=C["green"],
                                 hover_color="#50cc00",text_color="#090909")
        self.root.after(80,lambda:self._draw_pos(-1))
        self.root.after(80,lambda:[sc.set_step(-1) for sc in self._seq_rows.values()])
        self.root.after(0,lambda:self._status.configure(text=""))

    def _loop(self):
        """
        Gapless loop. Render runs in a separate continuous thread.
        The loop only pushes bars — never waits for render.
        Parameter changes are picked up within 1 bar (no gap, no stop).
        """
        from audio_engine import GaplessPlayer
        from sequencer import SR
        import copy

        # ── Render thread: always keeps _next_bar fresh ──────────────────
        # Uses a snapshot of pattern so GUI edits don't corrupt mid-render
        self._next_bar   = None
        self._last_save_dir = None  # remember last save folder
        self._render_evt = threading.Event()
        self._render_evt.clear()

        def _render_worker():
            while not self._stop_evt.is_set():
                # Snapshot pattern state (fast copy of data arrays)
                try:
                    audio = self._render_now()
                    self._next_bar = audio
                    self._render_evt.set()
                except Exception:
                    pass
                # Wait until dirty again or stop
                while not self._dirty and not self._stop_evt.is_set():
                    time.sleep(0.02)
                self._dirty = False

        render_thread = threading.Thread(target=_render_worker, daemon=True)
        render_thread.start()

        # Wait for first render
        self.root.after(0, lambda: self._status.configure(text="rendering…"))
        self._render_evt.wait(timeout=5.0)
        self.root.after(0, lambda: self._status.configure(text=""))

        if self._next_bar is None:
            player = None
        else:
            player = GaplessPlayer()
            self._player = player
            player.start()
            # Prime with two bars so ping-pong has no cold start gap
            player.push(self._next_bar)
            player.push(self._next_bar)
            self._render_evt.clear()
            self._dirty = True   # kick next render immediately

        bar_start = time.perf_counter()
        current   = self._next_bar

        while not self._stop_evt.is_set():
            if player is None:
                time.sleep(0.1); continue

            bpm      = self.bpm.get()
            step_dur = 60.0 / bpm / 4
            bar_dur  = current.shape[0] / SR if current is not None else 2.0

            # Animate LEDs — locked to wall clock
            for step in range(STEPS):
                if self._stop_evt.is_set():
                    player.stop(); return
                self.root.after(0,
                    lambda s=step: [sc.set_step(s) for sc in self._seq_rows.values()])
                self.root.after(0, lambda s=step: self._draw_pos(s))
                nxt = bar_start + (step + 1) * step_dur
                slp = nxt - time.perf_counter()
                if slp > 0:
                    time.sleep(slp)

            # Use latest render if available, else repeat current bar (no gap)
            if self._render_evt.is_set() and self._next_bar is not None:
                current = self._next_bar
                self._render_evt.clear()
                self.root.after(0, lambda: self._status.configure(text=""))

            # Push BEFORE advancing clock — guarantees no gap
            player.push(current)
            bar_start += bar_dur

        player.stop()
        self._stop_evt.set()   # signal render_worker to stop


    def _bg_render(self):
        # Mark kick as initially selected
        self.root.after(100, lambda: self._seq_rows["kick"].set_selected(True))
        self._cache[0]=self._render_now(); self._dirty=False

    def _save_wav(self):
        ts=datetime.now().strftime("%Y%m%d_%H%M%S")
        bpm=int(self.bpm.get()); name=f"groovy_{bpm}bpm_{ts}.wav"
        # Use last save folder, else Desktop, else home
        if self._last_save_dir and os.path.isdir(self._last_save_dir):
            default_dir = self._last_save_dir
        else:
            desktop = os.path.join(os.path.expanduser("~"),"Desktop")
            default_dir = desktop if os.path.isdir(desktop) else os.path.expanduser("~")
        path=filedialog.asksaveasfilename(
            title="Opslaan als WAV",initialdir=default_dir,initialfile=name,
            defaultextension=".wav",filetypes=[("WAV","*.wav"),("Alle","*.*")])
        if not path: return
        self._last_save_dir = os.path.dirname(path)  # remember for next time
        bar=self._render_now(); looped=np.tile(bar,(4,1))
        from audio_engine import write_wav_file
        try:
            import soundfile as sf; sf.write(path,looped,44100,subtype="PCM_24")
        except Exception: write_wav_file(looped,path)
        dur_s=looped.shape[0]/44100
        if self._playing: self._stop()
        messagebox.showinfo("Opgeslagen",
            f"✓  {os.path.basename(path)}\n{dur_s:.1f}s  ·  4 bars  ·  {bpm} BPM")
