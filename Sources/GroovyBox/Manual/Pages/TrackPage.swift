extension ManualPage {
    static let track = ManualPage(id: "track", part: .using, title: "Track settings", markdown: #"""
    # Track settings

    The TRACK tab holds the selected track's own settings: how long it is, how it loops, which sounds it cuts off, whether a new hit cuts off the track's own previous hit (MONO), and the velocity of held steps. Open it from the editor's tab row; it is the first tab.

    ## LENGTH

    The number of steps the track plays before it loops, from 1 to 64. Drag the knob up or down to change it. Double-click resets it to the default track length; both the default length and double-click reset are settings in [Preferences](manual:preferences).

    Use different lengths to make patterns that shift against each other: a 16-step kick under a 12-step hi-hat lines up again only every 48 steps.

    - Shortening a Manual track hides the steps past its new end; they come back when you lengthen it again.
    - A track whose rhythm comes from a generator is rewritten to fit the new length.
    - When any track is longer than 16 steps, page buttons appear above the grid. See [The step grid](manual:grid).

    ### Master length

    The longest track sets the pattern's master length: one pass of the pattern ends when the longest track ends, and that is where a queued pattern starts. To change the master length, change the LENGTH of the longest track, or make another track longer than it. There is no separate master length setting.

    ## KEEP RUNNING and RESET AT MASTER

    These two buttons choose how a shorter track loops:

    - **KEEP RUNNING** loops the track at its own length, whatever the master length (the length of the longest track) is. This is the default.
    - **RESET AT MASTER** restarts the track at step 1 each time the pattern reaches its master length (the end of the longest track). The track still loops at its own length in between, but it lines up with the rest of the pattern once per cycle of the longest track.

    Use RESET AT MASTER when you want an odd-length figure to start on the downbeat of every bar.

    ## CHOKE

    Tracks in the same choke group cut each other off: when one plays, it silences any other sound of its group that is still ringing. Choose **None**, **1**, **2** or **3**. The two hi-hats start in group 1, so the closed hat stops the open one.

    A track in a group shows its number in a small chip next to its name in the grid.

    When two tracks of one group hit on the same step, the choke setting in [Preferences](manual:preferences) decides: both play, or the lower track in the grid wins.

    ## MONO

    The MONO button sits next to CHOKE. When it is on, each new hit on the track cuts off the track's own previous hit, with the same short fade a choke uses, so only one hit of the track sounds at a time. Use it on a long bass or an open hat that should not pile up.

    MONO is off by default, and then hits overlap: a hit keeps ringing while the next one starts. Overlapping tails are worth keeping; they phase against each other, which gives a pattern movement, for example after **Invert**.

    - On a Phase or Polyrhythm track, both halves count as one track: a hit of either half cuts what the other half is still playing. When both halves hit on the same step, both play.
    - MONO plays the same in exports and is saved with the pattern. Undo turns it back, and File > New Session turns it off.
    - The button lights up in the track's colour while it is on. The grid shows nothing extra.

    ## VELOCITY

    Sets the velocity of the held steps, from 1 to 127. To hold steps, Shift-click steps that are on in the grid; they get a ring in the track's colour. Turn the knob and every held step takes the same value. Double-click the knob to set them back to 100, the velocity new steps start at. To move held steps by the same amount instead, so their differences stay, Shift-drag one of them in the grid (see [The step grid](manual:grid)).

    With no steps held, the knob is greyed out and shows two dashes. Shift-clicking a step opens the editor on this tab for you.

    To set a single step without the knob, press it in the grid, keep the pointer still for a moment, then drag up or down. See [The step grid](manual:grid).

    ### How velocity sounds

    Velocity changes the loudness of a hit, not its tone. The scale is even in decibels: 127 plays at full level, 64 about 12 dB quieter, and 1 about 24 dB quieter. So the low half of the range still gives quiet but audible ghost notes, rather than silence.
    """#)
}
