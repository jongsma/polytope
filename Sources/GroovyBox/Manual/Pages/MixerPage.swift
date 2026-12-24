extension ManualPage {
    static let mixer = ManualPage(id: "mixer", part: .using, title: "Mixer", markdown: #"""
    # Mixer

    The mixer sets the level and stereo position of each track. It is a column at the right end of each track row in the grid, so every track's level sits next to its steps. From left to right it has a level meter, a fader and a pan control.

    Show or hide it with **Mixer** in the toolbar or **Cmd+Shift+M** (View > Show Mixer or Hide Mixer). It is shown to begin with, and Polytope remembers your choice.

    ## Level

    Drag a track's fader left or right to set its level; click anywhere on the fader to jump there. The mark on the fader is 0 dB, and the fader goes up to about +3.5 dB above it. A drag that ends very close to the mark snaps to 0 dB. The level in dB shows above the fader while you hover over it or drag it, and in its tooltip. Double-click the fader to set it back to 0 dB (when Reset on double-click is on in [Preferences](manual:preferences)).

    Levels are saved with the pattern. A new session starts every track at the gain set in [Preferences](manual:preferences).

    The volume of the whole mix on your computer is not in this column: it is the volume slider in the toolbar (see [Getting started](manual:getting-started)).

    ## Pan

    The round dial right of the fader sets where the track sits between the left and right speakers. Drag up to move it right and down to move it left. Double-click it to centre it. Its tooltip shows the position.

    ## Pan spread

    A track in Phase or Polyrhythm mode plays two layers, called stems, one to the left and one to the right. Its row shows a pan spread bar instead of the pan dial: two dots that move apart as you drag away from the middle and together as you drag towards it. At the middle both stems are centred; at the edges they are fully apart. It is the same setting as PAN SPREAD on the RHYTHM tab; see [Rhythm generators](manual:rhythm).

    ## Mute and solo

    The **M** and **S** buttons at the left of each row mute and solo the track.

    - **M** mutes the track.
    - **S** solos it: only soloed tracks are heard. You can solo several tracks at once.

    A track that is muted, or silent because another track is soloed, has its meter and fader dimmed, so you can see at a glance what is not reaching the master. Mute and solo are saved with the pattern and also apply to audio exports.

    ## Meters

    Each meter shows the track's level after its effects and its fader. A thin line marks the most recent peak and stays there for a moment before it falls; how long it stays is set in [Preferences](manual:preferences), on the Accessibility tab.

    ## Selecting a track

    - Drag or click a fader or a pan control, and that track is selected. An open editor switches to it; a closed editor stays closed, so you can mix with the whole grid in view.
    - Click a track's meter, or an empty part of its column, to select the track and open the editor.

    ## The window's width

    The mixer and the [song panel](manual:song) can be open together. The window then needs to be wider than usual, and widens itself when the screen has room.

    ## Bypassed effects

    When a track's effects are bypassed with BYPASS (see [Track FX](manual:fx)), its mixer column shows faint red stripes and a "no entry" balloon.

    ## Moving mix controls with an LFO

    A track's fader, pan dial and pan spread bar can each be moved by an LFO. While you assign an LFO, the row's fader, pan dial and pan spread bar get a green outline; click one to bind it. That click does not change which track is selected. See [LFO routing](manual:lfo-routing).
    """#)
}
