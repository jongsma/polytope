extension ManualPage {
    static let patterns = ManualPage(id: "patterns", part: .using, title: "Patterns", markdown: #"""
    # Patterns

    A session holds **16 patterns**. Each pattern is a rhythm you can switch to while the music plays, so one session can carry an intro, a verse, a fill and a break. The pattern pads in the middle of the toolbar pick between them.

    ## What a pattern holds

    A pattern holds the **rhythm** only:

    - the steps, their velocities and their notes, on every track;
    - each track's rhythm mode and its generator settings, the stems of Polyrhythm and Phase tracks, and the rotation;
    - each track's length and whether it keeps running or resets at the master;
    - the hits you picked for a trigger envelope's **Custom hits** (see [LFO routing](manual:lfo-routing)).

    Everything else is the **kit**, and there is only one copy of it, shared by all 16 patterns: the sounds and their knobs, the effects, the mixer, the master bus, the tempo, the groove, the four LFOs and the four envelopes with their shapes and bindings, mute and solo, choke groups and MONO. Turn a knob and you hear it in every pattern.

    A saved .groovy file (a pattern preset, see [Presets and sessions](manual:presets-sessions)) holds all 16 patterns and the kit.

    ## The pads

    The 16 pads sit in the middle of the toolbar, right of the tempo display, in two rows: 1 to 8 on top and 9 to 16 below.

    - **Green** is the pattern that is playing.
    - **Orange and blinking** is the pattern queued to play next. With Reduce Motion on, it stays a steady orange.
    - **A ring** around a pad marks the **selected** pattern: the one the grid, the editor and the Edit menu show and change.
    - **A small dot** means the pattern has something in it.
    - **A dimmed pad** is an empty pattern.

    The selected pattern and the playing pattern can be different. While they are, the grid shows the selected pattern and draws no playhead, because nothing there is playing. The playhead comes back when the pattern you are looking at plays.

    ## Switching patterns

    While Polytope is **stopped**, a click on a pad selects that pattern, and nothing else happens. Press Play and the selected pattern starts.

    While it is **playing**, a click on a pad selects the pattern and queues it. A queued pattern does not cut in at once. It starts on the first step after the last step of the pattern that is playing, in time, and every track starts from its step 1. The sounds, the tempo and the LFO rhythm carry on without a break.

    - **Option-click** a pad to select it without queueing it, for example to edit the next pattern while another one plays.
    - Click another pad to change your mind: the newest queued pattern wins.
    - Click the **playing** pad to cancel the queue.
    - The queue never moves the selection: after the switch, the pad you were editing is still the selected one.
    - **Stop** drops the queue. **Play** always starts the selected pattern, from its first step.

    The **Pattern pad click** preference swaps the two clicks: with **Select only**, a plain click only selects and Option-click selects and queues. See [Preferences](manual:preferences).

    ### Patterns of different lengths

    A pattern ends when its longest track ends: that track's length is the pattern's master length (see [Track settings](manual:track)). When a 16-step pattern is playing and a 12-step one is queued, all 16 steps play first, then the 12-step pattern starts at once. Shorten the playing pattern while it plays and the switch happens at the new end.

    ### Editing the next pattern

    Select the pattern you want to prepare with Option-click and edit it while the other one plays. Edits to a queued pattern are in place when it starts. Edit the playing pattern instead and you hear the change on the next step, as always.

    ## Pads in SONG mode

    With the toolbar switch on **SONG** (see [Song mode](manual:song)), the song picks what plays. The pads light the pattern the song is playing, a click only selects a pattern for editing, also while playing, and nothing is queued. Cmd+Return does nothing.

    ## Copy, paste and clear a pattern

    Right-click a pad for **Copy Pattern**, **Paste Pattern** and **Clear Pattern**. The Edit menu has the same three for the selected pattern:

    - **Copy Pattern** (Option+Cmd+C) copies the whole pattern: every track's rhythm and its envelope hits. The kit is not part of it.
    - **Paste Pattern** (Option+Cmd+V) replaces the selected pattern with the copy. The menu item is off until you have copied one.
    - **Clear Pattern** (Option+Cmd+Delete) empties the selected pattern: every track back to the blank rhythm. The kit stays.

    Each is one step in the undo history. Do not confuse them with the per-track commands on [The step grid](manual:grid): **Copy Track** (Cmd+C), **Paste Track** (Cmd+V) and **Clear Track** (Cmd+Delete) act on one track of the selected pattern. While you pick hits for an envelope's Custom hits, Paste and Clear for a pattern or a track are off; finish picking first.

    Other pattern keys in the Edit menu: **Previous Pattern** (Cmd+[) and **Next Pattern** (Cmd+]) select the pattern before or after, wrapping around, and only select. **Queue Selected Pattern** (Cmd+Return) queues the selected pattern while playing. See [Keyboard shortcuts](manual:keyboard-shortcuts).

    ## Undo across patterns

    There is one undo history for the whole session. Each edit remembers the pattern it was made in. When you undo or redo an edit made in another pattern, Polytope selects that pattern first and then undoes the edit there, so you see what changed. The other patterns are not touched.

    Selecting a pattern also ends a run of similar edits, so dragging a knob in one pattern never merges into an edit in another.

    ## Randomise, Mutate and Back

    **Randomise**, **Mutate** and **Back** next to RHYTHM act on the selected pattern, and so do the row tools: fills, shifting, invert and reverse (see [Rhythm generators](manual:rhythm)).

    ## Export

    **Export** and the MIDI export render the **selected** pattern, one pattern as it plays on its own, whatever is playing or queued at that moment. To keep a performance that switches patterns, record it (see [Export](manual:export)).

    ## Opening and starting again

    **File > New Session** clears all 16 patterns, selects pattern 1 and stops playback. An old file saved before patterns existed opens as pattern 1, with the other 15 empty, and sounds the same as before. Opening a file while Polytope plays loads everything at once and plays the pattern that was selected in the file from the next step, so the music carries on without a gap. Selecting a pad is not an edit: it does not mark the session as changed.
    """#)
}
