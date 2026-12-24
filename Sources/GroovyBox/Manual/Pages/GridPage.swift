extension ManualPage {
    static let grid = ManualPage(id: "grid", part: .using, title: "The step grid", markdown: #"""
    # The step grid

    The grid is where you write patterns. Each of the six rows is a track, and each square is a step: a sixteenth note. A step that is on plays its track's sound; a brighter step plays louder. The thin bar above the grid marks the beats and shows where the playhead is, while the pattern you are looking at is the one playing. The grid shows the selected pattern of the 16; see [Patterns](manual:patterns).

    ## Turning steps on and off

    - **Click** a step that is off to turn it on. It plays at velocity 100 (of 127), leaving room for accents.
    - **Click** a step that is on to turn it off. It turns off when you let go of the click, so a longer press can set its velocity instead (see below).
    - **Drag** to paint: start on a step that is off and every step you drag over turns on. Start on a step that is on and the drag erases instead. A drag can cross rows, so one stroke can paint several tracks. Over the grid the pointer shows a pencil where a press would paint and an eraser where it would erase.

    Each stroke is one step in the undo history, however many steps it touched.

    ### Generated tracks

    A track that a rhythm generator writes (its row shows the generator's name under the track name) can still be clicked and painted. The first edit switches it to Manual and keeps the pattern it showed, so you can touch up a generated rhythm by hand.

    Phase tracks are the exception: the grid edits their source pattern, and the track stays a Phase track. See [Rhythm generators](manual:rhythm).

    On Polyrhythm and Phase tracks, which play two layers, the shading of a step shows which layers play on it.

    ## Velocity

    Velocity is how hard a step hits, from 1 to 127. Softer steps sound quieter, down to 24 dB below full at velocity 1, and look dimmer in the grid.

    To set one step:

    1. Press a step that is on and keep the pointer still for a moment.
    2. Drag up for louder or down for softer. The value shows on the step while you drag.
    3. Let go.

    To set several steps at once, hold them: **Shift-click** steps that are on. Each held step gets a ring in the track's colour and shows its value, and the editor opens on the TRACK tab, where the VELOCITY knob sets them all together. Shift-click a held step again to let it go.

    To move held steps up or down together, **Shift-drag** one of them: drag up for louder or down for softer, and every held step changes by the same amount, so their differences stay. 80 and 110 become 90 and 120; each stops at 1 and 127, and dragging back brings them back. One drag is one undo step. A Shift-drag that starts on a step that is not held holds it and moves it in the same gesture, so Shift-drag on one step sets its velocity straight away.

    With VoiceOver, use the step's "Hold for velocity" action instead of Shift-click. Held steps belong to one track; see [Track settings](manual:track) for the knob.

    Escape, a plain click anywhere in the grid, a page button or selecting another track lets the held steps go.

    ## Track length and pages

    Every track has its own length, from 1 to 64 steps, set on the TRACK tab (see [Track settings](manual:track)). Steps past a track's end show as striped squares; they do not play and cannot be edited. Each row loops at its own length, so tracks of different lengths drift against each other.

    When some track is longer than 16 steps, a row of page buttons appears above the grid: **1-16**, **17-32** and so on, up to the longest track. Every row shows the same page. Click a button to look at those steps.

    **FOLLOW** turns the page with the playhead: when the playhead crosses into another page, the grid shows that page. A page you pick by hand stays until the next crossing. Click FOLLOW to turn it off and keep the page where you put it. FOLLOW is on each time Polytope starts.

    ## Picking hits for an envelope

    When an envelope's FIRES ON is set to **Custom hits...** (see [LFO routing](manual:lfo-routing)), the grid shows a banner, "Click a step that is on to make it trigger ENV n", and every step dims except the hits. Click a hit to add it to the envelope or take it out; picked hits carry a ring. A click on a step that is off shakes the banner's text. Dragging paints nothing, and the step keys are off. The page buttons, FOLLOW and the transport keep working, while the editor and the controls to the left of each row wait. Click **Done** or press Escape to finish. Outside this mode the steps carry no envelope marks: a track that fires envelopes shows a small grey tag next to its name, such as "E1" or "E1 E3", with a dot for custom hits ("E1•"), and the editor's mini step lane shows a bar along the bottom of each picked hit.

    ## Mute, solo and the track name

    To the left of each row:

    - **The choke chip**: a small numbered circle when the track is in a choke group (1, 2 or 3). Tracks in the same group cut each other off. The group is set on the TRACK tab; the chip only shows it.
    - **The track name**: click it to select the track and open the editor. Under the name, a generated track shows its rhythm generator. Stripes on the name mean the track's effects are bypassed (see [FX](manual:fx)).
    - **M** mutes the track and **S** solos it. A track that is muted, or silent because another track is soloed, shows its steps dimmed.
    - **The mixer column** at the right end of the row holds the track's meter, fader and pan. Show or hide it with Cmd+Shift+M. See [Mixer](manual:mixer).

    ### Renaming a track and changing its colour

    Double-click a track name, or right-click it and choose **Edit Track...**. In the box that opens:

    - Type a new **Name** and press Return. Escape closes the box without saving. Clear the name to go back to the original one.
    - Pick a **Colour** from the swatches, or **Default** for the theme's colour.

    ## Copy, paste and clear a track

    The Edit menu acts on the selected track of the selected pattern. (With Option, Copy, Paste and Clear Pattern act on a whole pattern instead; see [Patterns](manual:patterns).)

    - **Copy Track** (Cmd+C) copies the track's rhythm (steps, velocities, notes, rhythm mode, length and how it loops) and its sound: the engine and its knob settings.
    - **Paste Track** (Cmd+V) puts both onto the selected track. Its mix, effects, choke group, name and colour stay as they were. The sound lands on the track in every pattern, because the kit is shared. To paste only the rhythm and keep the track's sound, set **Track paste** to Rhythm only in [Preferences](manual:preferences).
    - **Clear Track** (Cmd+Delete) empties the selected track: every step off, Manual rhythm, the default track length, KEEP RUNNING, velocity 100 on every step and the default note. The sound and the choke group stay.

    **Cut** and **Select All** work only while you type in a text field, such as the track name; they do not act on tracks.

    The same commands are icon buttons in the row under the editor's tabs.

    ## Undo and redo

    **Undo** (Cmd+Z) and **Redo** (Cmd+Shift+Z) in the Edit menu step through your pattern edits: steps, strokes, velocity, notes, track length and reset, choke groups, rhythm changes, the row tools and pasted tracks. The menu names the edit it will undo, and the history holds the last 64 edits. Changes on the SOUND and FX tabs, such as the engine and its knobs, are not in the history. Undo and Redo are also icon buttons in the row under the editor's tabs.

    The Manual rhythm panel has more tools for a row: fills, shifting, invert and reverse. See [Manual](manual:rhythm-manual).

    ## Using the keyboard

    When the grid has focus, a cursor marks a step on the selected track:

    - **Up** and **Down** select the track above or below.
    - **Left** and **Right** move the cursor. It crosses to the next page at the edge; during playback with FOLLOW on, it wraps within the page instead.
    - **Return** turns the step under the cursor on or off.

    See [Keyboard shortcuts](manual:keyboard-shortcuts) for the full list.
    """#)
}
