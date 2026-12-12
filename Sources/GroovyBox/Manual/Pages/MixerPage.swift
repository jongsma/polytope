extension ManualPage {
    static let mixer = ManualPage(id: "mixer", part: .using, title: "Mixer", markdown: #"""
    # Mixer

    The Mixer sets the level and stereo position of each track, and lets you mute, solo and switch effects for every track side by side. It opens in its own window, so you can keep it beside the main window while the pattern plays.

    To open it, click **Mixer** in the toolbar or press **Cmd+Shift+M**.

    The window has one strip per track, from left to right in the order of the grid, and a **MASTER** strip on the right. Each track strip shows, from top to bottom: the track's original name (KICK, OPEN and so on, even if you renamed it) in the track's colour, the effect buttons, the fader with its meter, the level in dB, the pan control, and the **M** and **S** buttons.

    ## Level

    Drag a track's fader up or down to set its level; click anywhere on the fader to jump there. The readout under it shows the level in dB. The marks on the fader are at 0, -6 and -12 dB, and the fader goes up to about +3.5 dB above 0. Double-click the fader to set it back to 0 dB.

    Levels are saved with the pattern. A new session starts every track at the gain set in [Preferences](manual:preferences).

    ## Pan

    The round dial under the level sets where the track sits between the left and right speakers. Drag up to move it right and down to move it left. Double-click it to centre it.

    ## Pan spread

    A track in Phase or Polyrhythm mode plays two layers, called stems, one to the left and one to the right. Its strip shows a pan spread bar instead of the pan dial: two dots that move apart as you drag away from the middle and together as you drag towards it. At the middle both stems are centred; at the edges they are fully apart. It is the same setting as PAN SPREAD on the RHYTHM tab; see [Rhythm generators](manual:rhythm).

    ## Mute and solo

    - **M** mutes the track.
    - **S** solos it: only soloed tracks are heard. You can solo several tracks at once.

    A track that is muted, or silent because another track is soloed, has its fader and meter dimmed, so you can see at a glance what is not reaching the master. The same buttons are on each row of the grid (see [The step grid](manual:grid)). Mute and solo are saved with the pattern and also apply to audio exports.

    ## Effect buttons

    The five small buttons under the track name switch the track's effects on and off: **FLT** (filter), **CRSH** (crush), **STUT** (stutter), **DLY** (delay) and **RVB** (reverb). A lit button is on. Switching DLY or RVB off and straight back on, without closing the Mixer, brings back the delay or reverb type you had; otherwise it comes back as EUCLID or FDN. Each type keeps its knob settings.

    These buttons are the same switches as the effect buttons on the FX tab; to change the settings, use the FX tab (see [Track FX](manual:fx)). When a track's effects are bypassed with BYPASS, its whole strip shows faint red stripes and a "no entry" balloon.

    ## Meters

    Each track has a meter next to its fader, showing the track's level after its effects. A thin line marks the most recent peak and stays there for a moment before it falls; how long it stays is set in [Preferences](manual:preferences), on the Accessibility tab.

    ## MASTER strip

    The master strip has a fader and a stereo meter for the whole mix, after the master bus.

    The master fader sets how loud Polytope plays on your computer. It is the same control as the volume slider in the toolbar. It does not change exported files, and it is not saved with the pattern: Polytope starts at the master volume set in Preferences. Double-click the fader to set it back to its mark, about -2 dB.

    When the master effects are bypassed with BYPASS (see [Track FX](manual:fx)), the master strip shows faint red stripes and an **M** balloon.

    ## Moving mix controls with an LFO

    A track's fader, pan dial and pan spread bar can each be moved by an LFO. While you assign an LFO, they get a green outline in the Mixer; click one to bind it. See [LFO routing](manual:lfo-routing).
    """#)
}
