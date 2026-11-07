extension ManualPage {
    static let pitch = ManualPage(id: "pitch", part: .using, title: "Pitch", markdown: #"""
    # Pitch

    The PITCH tab gives each step of a track its own note, so a track can play a bass line or a melody instead of one repeated pitch.

    ## When the PITCH tab shows

    The tab appears in the editor only while the selected track runs a tonal engine: Waveguide, Karplus Strong, Modal, FM2 Op, FM4 Op, Phase Dist, VOSIM, Pulsar or Scanned. The other engines, the drums and Stochastic, ignore notes. Pick a tonal engine from the ENGINE menu under the editor's tabs and the PITCH tab appears; see [Sound](manual:sound).

    The notes stay stored with the track when you switch to a drum engine, and play again when you switch back.

    ## Setting notes

    The tab shows one column per step, for the same page of steps as the grid. Each column runs from C at the bottom to B at the top, over the natural notes C, D, E, F, G, A and B.

    - **Click or drag** in a column to choose its note. This also turns the step on, so you can write a line on the PITCH tab alone.
    - **Double-click** a column to turn its step off.
    - **RANGE** picks the octave your clicks write: C1-B1, C2-B2 or C3-B3. Notes you already set keep their octave and show their name, such as A1 or E3. A note in another octave sits at its letter's height but is drawn faded, with a small up mark when it is higher than the shown octave and a down mark when it is lower; notes in the shown octave look solid.
    - **FILL ALL** gives every step that is on the note of the first step that is on, across the whole track, not just the visible page.

    A step you never gave a note plays C2. Striped columns are past the track's end and cannot be edited; the track's length is on the TRACK tab (see [Track settings](manual:track)).

    Note edits are in the undo history, so Cmd+Z takes a note back.

    ## Pitch and TUNE

    Every tonal engine has a **TUNE** knob on the SOUND tab, from -12 to +12 semitones. TUNE moves all of the track's notes together; the PITCH tab sets the note of each step.

    Use the PITCH tab to write the line, and TUNE to move the whole line into another key, or to detune it by a fraction of a semitone. At 0.0 the track plays exactly the notes on the PITCH tab.
    """#)
}
