extension ManualPage {
    static let preferences = ManualPage(id: "preferences", part: .using, title: "Preferences", markdown: #"""
    # Preferences

    Preferences hold your own defaults and the way Polytope looks and responds. Open them with **Polytope > Settings** or **Cmd+,**. Changes are saved at once and kept for the next launch. They are not part of a pattern, so opening a pattern preset never changes them.

    The window has seven tabs: General, Session, Tracks, Audio, Export, Recording and Accessibility.

    ## General

    - **Theme**: **System** follows the light or dark appearance of macOS. The four Catppuccin themes (Latte, Frappé, Macchiato and Mocha) also change the accent colour and the track colours.
    - **On launch**: what Polytope shows when it starts. **Last session** carries on where you left off; it is the default. **Blank session** starts from your Session and Tracks defaults. **Default preset** opens a pattern preset you pick with **Choose...**; the name of the chosen file shows next to the button. See [Presets and sessions](manual:presets-sessions).
    - **Override theme accent**: replaces the theme's accent colour with one you pick from the row of colours that appears. Window backgrounds stay as they are.

    ## Session

    The starting values of a blank session: at launch with On launch set to Blank session, and for File > New Session.

    - **Default BPM**: the tempo, from 40 to 240. The default is 120.
    - **Groove**: the groove style: Straight, Swing 55%, Swing 65% or Shuffle. The default is Swing 65%.
    - **Default track length**: 16, 32 or 64 steps. It is also the length a track goes back to when you clear it, or double-click its LENGTH knob (see [Track settings](manual:track)).
    - **Master volume**: the master volume Polytope starts at, from 0 to 100%. The default is 80%.

    ## Tracks

    - **Hide mini step lane**: hides the mini step lane on the RHYTHM tab for Manual tracks, where the grid is already the place to edit. Phase and Polyrhythm tracks always show it, because their rows appear nowhere else. See [Rhythm generators](manual:rhythm).
    - **Choke groups, sounds on the same step**: when two tracks of one choke group hit on the same step, either **Both play** (the default) or **Lower track wins**: only the track lower in the grid plays. See [Track settings](manual:track).
    - **Pattern pad click** (Patterns section): what a plain click on a pattern pad does while playing. **Select and queue** (the default) selects the pattern and queues it, and Option-click only selects. **Select only** swaps them. While stopped, a click only selects either way. See [Patterns](manual:patterns).
    - **Track paste** (Patterns section): what Paste Track (Cmd+V) puts on the selected track. **Rhythm and sound** (the default) pastes both; **Rhythm only** pastes the rhythm and keeps the track's own sound. Clear Track empties the rhythm only, either way.
    - **Default engine per track**: the engine each of the six tracks gets on a blank session. **Default** keeps the built-in choice. See [Sound](manual:sound).
    - **Gain**, **Pan spread** and **Timbre drift**: the starting values for every track on a blank session. Gain is the Mixer fader, from 0 to 1.5 (1 is 0 dB). Pan spread and timbre drift are used by Phase and Polyrhythm tracks; they start at 0.6 and 0.15.

    ## Audio

    - **Sample rate**: Polytope plays and exports at 44,100 Hz. There is no output device choice yet; Polytope plays through the macOS sound output.
    - **Safety-clip ceiling**: the limiter ceiling a new session starts with, from -3 to 0 dBFS, in steps of 0.1. The default is -0.3. A session whose ceiling you have set with the CEILING knob keeps its own value. See [Master bus](manual:master-bus).

    ## Export

    The choices the Export window starts with when Polytope launches. The window then keeps your own choices until you quit, so a change here shows from the next launch. See [Export](manual:export).

    - **Format**: WAV 16-bit (the default), WAV 24-bit, AIFF 16-bit, AIFF 24-bit or MIDI.
    - **Mode**: Mix (the default) or Stems.
    - **Bypass FX during export**: starts the Export window with BYPASS FX on. Off by default.
    - **Default folder**: where the save and folder dialogs of an export open; pick it with **Choose...**. You can still choose another place each time.

    The export TAIL is not set here: the Export window remembers the TAIL you used last.

    ## Recording

    How live takes are saved. See Recording a jam in [Export](manual:export).

    - **Folder**: where takes go. It starts as Music > Polytope > Recordings. **Choose...** picks another folder; **Reset to Default** goes back. If the chosen folder has been deleted or moved to the Trash, takes go to the default folder instead and the saved message says so.
    - **Prefix**: the first part of every take's name, "Polytope" to begin with. Leave it empty to start names with the preset.
    - **Date format**: how the start time is written: 2026-11-04 21.30.15 (the default), 20261104-213015, or 04-11-2026 21.30.
    - **Include the preset name**: puts the loaded preset's name between the prefix and the date. On by default.
    - **Next take** shows the name the next take will get.
    - **Format**: WAV (the default) or AIFF. Takes are 24-bit, 44.1 kHz stereo.

    ## Accessibility

    - **Peak-hold duration**: how long the peak line on each Mixer meter stays at the last peak before it falls, from 0.5 to 5 seconds. The default is 2 seconds.
    - **Honour macOS Reduce Motion**: on by default. While Reduce Motion is on in the macOS accessibility settings, Polytope leaves out its animations. Switch this off to keep the animations anyway.
    - **Show tooltips**: shows the short help that appears when the pointer rests on a control. On by default.
    - **Knob drag**: how far you drag to turn a knob: **Slow** for precise moves, **Medium** (the default), or **Fast** for less wrist movement. It also sets how fast a drag changes an LFO amount in assign mode.
    - **Reset on double-click**: when on (the default), double-clicking a knob resets it; most knobs go to the middle of their range. Double-clicking an LFO amount resets it to +0.15.
    """#)
}
