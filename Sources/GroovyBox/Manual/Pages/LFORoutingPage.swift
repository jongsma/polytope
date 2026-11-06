extension ManualPage {
    static let lfoRouting = ManualPage(id: "lfo-routing", part: .using, title: "LFO routing", markdown: #"""
    # LFO routing

    An LFO (low-frequency oscillator) moves a knob up and down by itself, in a repeating shape. Use one to sweep a filter over four bars, make a hi-hat breathe, or slowly pan a sound from side to side.

    Polytope has four LFOs for the whole pattern. Each one can drive up to four knobs, on any tracks. LFO settings and their bindings are saved with the pattern.

    ## Opening the LFO window

    Click **MOD** in the toolbar or press **Cmd+Shift+L**. The **LFO Routing** window lists the four LFOs on the left. Each entry shows a dot that is lit when the LFO is on, its rate (or "off"), and, once it has some, how many bindings it has. Click one to edit it on the right.

    ## Setting up an LFO

    - **On / off**: the switch at the top. All four LFOs start off; switch one on to hear its bindings.
    - **The display** draws the LFO's movement over one bar at the current tempo. While the pattern plays, an orange line sweeps across it.
    - **Shape**: five buttons: **Sine**, **Triangle**, **Saw**, **Square** and **S&H** (sample and hold: a new random level on each cycle, held until the next).
    - **BI / UNI**: **BI** (bipolar) swings the knob both above and below where you set it. **UNI** (unipolar) moves it only from where you set it, in the direction of each binding's amount.
    - **RATE**: how fast the LFO moves. Free-running, it goes from 0.05 Hz (one cycle every 20 seconds) to 20 Hz, with 1 Hz in the middle of the knob.
    - **SYNC**: locks the rate to the tempo. RATE then picks a note value: 4 bars, 2 bars, 1 bar, 1/2, 1/4, 1/8, 1/16 or 1/32. A synced LFO starts its cycle again each time you press Play, so it lines up with the bar. The free rate and the synced value are kept separately when you switch.
    - **PHASE**: where in its cycle the LFO starts, from 0 to 1. Use it to offset two LFOs with the same rate.

    ## Binding a knob

    1. Click **+ Add binding** under the LFO's settings. The main window comes to the front, the editor opens, and a banner at the top reads "Assigning LFO" with the LFO's number.
    2. Every knob that can take the LFO gets a green ring. Faders and pan controls in the Mixer get a green outline. Controls that cannot take an LFO are dimmed.
    3. Click a knob with a green ring. The binding is made with a small amount, and the window leaves assign mode.

    Instead of clicking, you can drag up or down on a green-ringed knob: this makes the binding and sets its amount as you drag, without moving the knob itself. Up gives a positive amount, down a negative one. Dragging a knob this LFO already drives changes its amount.

    Outside assign mode, hold Option and drag a knob that an LFO drives to change that LFO's amount without moving the knob; a small tag shows the LFO and the amount while you drag. When several LFOs drive the knob, the lowest-numbered one changes. Like other LFO edits, this is not in the undo history.

    To leave assign mode without binding anything, press **Escape**, click the X in the banner, click **Cancel** in the LFO window, or close the editor.

    While assigning:

    - A knob already driven by this LFO carries a small green "LFO" tag with the LFO's number. Clicking it again does not add a second binding.
    - The FX tab switches to TRACK view, because the master bus cannot be moved by an LFO.
    - Binding a filter, crush or stutter knob switches that effect on, so you hear the result. A delay or reverb that is off shows "Turn on to map" instead of its knobs: switch it on first.

    Each LFO has room for four bindings; the heading above the list shows how many are used, such as "Bindings 2/4". With four in use, the + Add binding button is hidden.

    ## Editing a binding

    Each binding is a row in the LFO window:

    - **The switch** at the left turns the binding off without deleting it, and back on. An off binding still counts towards the four.
    - **The track menu** moves the binding to another track.
    - **The target menu** picks what the binding moves, grouped by Filter, Crush, Stutter, Delay, Reverb, Mix and Sound. Delay and reverb targets are listed per type. A target the track cannot play right now, such as a knob of another delay type, is marked "(inactive)"; it starts to work when the track switches to that type. Under Mix, a track that plays one stem offers Pan, and a track that plays two stems (Polyrhythm, Phase) offers Pan spread, the one it can hear; a binding made before the switch stays in the list and works again when the track switches back.
    - **The amount slider** sets how far the LFO moves the knob, from -1 to +1, as a share of the knob's whole travel. With BI, a negative amount turns the swing upside down; with UNI, it moves the knob down instead of up. The number next to the slider shows the amount; double-click it to reset it to +0.15 (when double-click reset is on in Preferences).
    - **The X** at the right deletes the binding.

    A knob driven by an LFO shows a halo around it, with an arc for the range the LFO can reach, and the arc moves as the LFO runs.

    ## What can be an LFO target

    - On the **SOUND** tab: most of the engine's knobs. The menus, and a few knobs that set the layout of a hit, cannot. See [Sound](manual:sound).
    - On the **FX** tab, in TRACK view: the knobs of the filter, crush, stutter, delay and reverb, except the EUCLID delay's STEPS and TAPS. The menus and SYNC buttons cannot be clicked as targets, but the pitch delay's SHIFT can be picked from a binding's target menu.
    - In the **Mixer**: each track's fader, pan dial and pan spread bar.

    The master bus, the TRACK tab and the RHYTHM tab cannot be moved by an LFO.

    A binding to a SOUND knob belongs to the track's current engine. If you switch the track to an engine without that knob, the binding stays in the list, marked "(inactive)", and works again when you switch back.

    A pattern saved here and opened in an older version of Polytope loses its bindings to targets that version does not know yet; the other bindings load as usual.

    ## Envelopes

    An envelope moves a knob once for every hit of a track, or for hits you pick: up fast, then back down. Use one to open the bass filter on every kick, drop a tom's pitch as it rings, or duck the hi-hat level each time the snare plays.

    The LFO Routing window lists four envelopes, **ENV 1** to **ENV 4**, under the LFOs. Each entry shows a dot that is lit when the envelope has a trigger, the trigger track's name, "N hits" (or "off"), and how many bindings it has. Click one to edit it on the right, where a drawing shows the shape of one hit at the current tempo.

    - **TRIGGER** picks the track whose hits start the envelope, None, or **Selected hits...**. Any track can trigger an envelope, and the envelope can move knobs on any track, so the kick can open the bass filter. A muted or solo-silenced track still triggers its envelopes: mute the kick and the bass filter keeps opening in time. A track that triggers envelopes shows a small tag on its name in the grid, such as "E1" or "E13"; point at it to see each envelope and what it moves, and click it to open that envelope here.
    - **Selected hits...** fires the envelope only on hits you pick, on any tracks. Choosing it brings the main window forward with a banner, "ENV n: click hits to trigger it": every step dims except the hits, and clicking a hit adds it or takes it out (it gets a ring). The page buttons, FOLLOW and the transport keep working, so you can play and turn pages while you pick; the editor and the track controls wait. Click **Done** or press Escape to finish. The menu then reads "N hits", counting the picked steps that are hits now. Each picked hit fires with its own velocity, on the same sample as a track trigger, muted tracks included. A picked step that you later turn off, or that falls past a shortened track's end, fires nothing but stays picked, so it fires again when the hit comes back. Choosing a track or None keeps the picks for later; choose Selected hits... again to edit them. In the editor's mini step lane a picked hit shows a small dot; point at it to see which envelopes it fires. The tag on a track's name also shows for tracks that hold picked hits.
    - **ATTACK CURVE** comes first and shapes the attack: **SLOW** starts gently and rises late, **LIN** rises evenly, **FAST** rises quickly and eases in at the top, for a punchy start.
    - **ATTACK** (0 ms to 2 s) is the time from the hit to the peak. At 0 the envelope is at its peak on the hit's first sample.
    - **DECAY** (1 ms to 4 s) is the time from the peak down to the sustain level.
    - **SUSTAIN** (0 to 100 %) is the level the envelope holds after the decay, as a share of the peak.
    - **RELEASE** (1 ms to 4 s) is the time from the end of GATE down to 0.
    - **GATE** (1 to 16 steps) is how long the envelope runs attack, decay and sustain before it releases, counted from the hit.

    How hard the trigger hits scales the whole envelope: a hit at full velocity (127) reaches the full amount, one at 64 about half, so accents sweep further. A new hit while the envelope is still up starts its attack from where the envelope is, so there is no click.

    Binding works exactly as for LFOs: click **+ Add binding** under the envelope, and the banner reads "Assigning ENV" with the envelope's number; click or drag a knob with a green ring. Each envelope has room for four bindings, and each binding has the same switch, track, target, amount and X as an LFO binding. A positive amount moves the knob up on each hit, a negative one down. A knob driven by an envelope shows the same halo as with an LFO. When you Option-drag a knob that both LFOs and envelopes drive, the lowest-numbered LFO changes first; only when no LFO drives it does an envelope change.

    Sound knobs and the track filter follow each hit closely, within less than a millisecond. The other FX knobs (crush, stutter, delay and reverb) and the Mixer's level, pan and pan spread take one value per audio block, about 12 ms. A Sound knob that a voice reads only once, when the hit starts (such as an excite time), takes the envelope's level at that moment: the full peak with ATTACK at 0, and close to 0 with a longer attack.

    Envelopes, their bindings and their picked hits are saved with the pattern. Older patterns open with all four envelopes off, and File > New Pattern switches them off and clears the picks. Exports play the envelopes as you hear them.

    How the timing works: [Modulation](manual:depth-modulation)

    ## LFOs and export

    Exports play the LFOs as you hear them. When an export is set to loop, a synced LFO whose cycle does not fit the export length would jump at the loop point; the Export window then shows a note with the number of steps to use instead. See [Export](manual:export).
    """#)
}
