extension ManualPage {
    static let gettingStarted = ManualPage(id: "getting-started", part: .using, title: "Getting started", markdown: #"""
    # Getting started

    Polytope is a drum machine with six tracks. Each track plays a row of steps in the grid and makes its sound with a synthesis engine of its own; nothing is sampled. This page walks through the main window and gets a first pattern playing.

    ## The main window

    The window has three parts:

    - **The toolbar** at the top: files, export, modulation, the Mixer, groove, tempo, volume, record and play.
    - **The step grid**: one row per track, sixteen steps wide. See [The step grid](manual:grid).
    - **The editor**: opens under the grid when you click a track name. It holds every setting of the selected track.

    What the window shows when Polytope starts depends on the startup choice in [Preferences](manual:preferences): a blank pattern, the pattern you had open when you last quit, or a pattern you picked.

    ## The toolbar

    From left to right:

    - **Open** (Cmd+O) loads a saved pattern. **Save** (Cmd+S) saves the current one; the file's name becomes the pattern's name in the window title. See [Presets and sessions](manual:presets-sessions).
    - **PRESETS** opens the preset menu: Init, the factory starters and your own presets, Save as Preset, Rename, Delete and Show in Finder. Once you load a preset it shows that preset's name. See [Presets and sessions](manual:presets-sessions).
    - **Export** (Cmd+E) writes the pattern to audio or MIDI files. An audio export runs in the background, with its progress in the toolbar, so you can keep playing. See [Export](manual:export).
    - **MOD** opens the LFO Routing window, where LFOs move knobs over time (Cmd+Shift+L). See [LFO routing](manual:lfo-routing).
    - **Mixer** opens the Mixer window, with a level, pan, mute and solo per track (Cmd+Shift+M). See [The Mixer](manual:mixer).
    - **Groove style** (the menu with a note symbol, showing the current groove) sets the feel for all tracks: Straight, Swing 55%, Swing 65% or Shuffle. The swing styles delay every second sixteenth note a little, Shuffle the most.
    - **TAP** sets the tempo from your tapping: click it (or press T) on each beat. Two taps are enough; it averages your last few taps, and a pause of two seconds starts a new count.
    - **BPM** shows the tempo, from 40 to 300. Drag it up or down to change it, or click the number, type a value and press Return or Tab, or click elsewhere (Escape cancels). A value outside 40-300 is set to the nearest limit.
    - **Master volume and output meter**: the slider sets the overall volume; the two bars beside it show the left and right output level, with a short peak hold.
    - **Record** (Cmd+R) records what you hear to a file, knob moves and all; press it again to stop. Takes save themselves to Music > Polytope > Recordings. See [Export](manual:export).
    - **Play / Stop** (Space) starts and stops the pattern.

    ## The six tracks

    The rows are named KICK, SNARE, HIHAT, OPEN (the open hi-hat), CLAP and BASS. The names are a starting point, not a limit: every track can run any engine, so the BASS row can play a drum and the KICK row a tone. You can rename a track and change its colour; see [The step grid](manual:grid).

    Each track has its own length, rhythm, sound and effects. The two hi-hats start in the same choke group, so the closed hat cuts the open one off, as on a classic drum machine.

    ## The editor

    Click a track's name in the grid to select it and open the editor. The row of buttons at the top selects the track; the tabs on the right choose what you edit:

    - **TRACK**: length, how the track loops, choke group and step velocity. See [Track settings](manual:track).
    - **PITCH**: the note of each step. Shows only when the track runs a tonal engine. See [Pitch](manual:pitch).
    - **RHYTHM**: the rhythm generator's controls. See [Rhythm generators](manual:rhythm).
    - **SOUND**: the engine and its knobs. See [Sound](manual:sound).
    - **FX**: the track's effects, and the master effects and master bus. See [FX](manual:fx) and [The master bus](manual:master-bus).

    The small **?** at the end of the tab row opens this manual at the page for what the editor shows. Close the editor with the X at its top right, or press Escape.

    ## A first pattern

    1. Press Space to start playback.
    2. Click a few steps in the KICK row, for example steps 1, 5, 9 and 13. A step turns on when you click it and plays on the next pass.
    3. Click steps 5 and 13 in the SNARE row, then drag across the HIHAT row to paint a run of steps.
    4. Click the KICK name to open the editor, choose SOUND and turn a knob to change the kick while it plays.
    5. Set the tempo with TAP or the BPM control, and try a swing style in the Groove menu.
    6. Press Cmd+S to save the pattern.

    Made a mistake? Cmd+Z undoes pattern edits, and Cmd+Shift+Z redoes them.

    ## Where to go next

    - [The step grid](manual:grid): the brush, velocity, pages and track editing.
    - [Rhythm generators](manual:rhythm): let an algorithm write a track's pattern.
    - [Sound](manual:sound): the synthesis engines.
    - [Keyboard shortcuts](manual:keyboard-shortcuts): every shortcut in one place.
    """#)
}
