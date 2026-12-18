extension ManualPage {
    static let song = ManualPage(id: "song", part: .using, title: "Song mode", markdown: #"""
    # Song mode

    Song mode chains your 16 patterns into one piece of music. You write the song as a list of **rows**, like a tracker: each row plays one pattern a number of times, and the next row follows on the very next step. One session holds one song, of up to 128 rows.

    ## PATTERN and SONG

    The **PATTERN / SONG** switch, on the top row of the display in the middle of the toolbar, chooses what Play plays. You can also switch with **Cmd+Shift+K** (Edit > Song Mode, checkmarked in SONG).

    - **PATTERN** is Polytope as it always was. The song panel is hidden and nothing about patterns changes.
    - **SONG** slides the song panel in from the right of the step grid, and Play plays the song. The display shows the song clock, such as 00:41 / 01:20, next to BPM; the groove becomes a small note symbol beside it, and still works.

    Switching while the music plays takes effect at the end of the current pattern pass. From PATTERN to SONG the song starts at the selected row. From SONG to PATTERN the pattern that is playing keeps looping.

    ## The song panel

    Each row shows five things:

    | Column | What it is |
    | --- | --- |
    | ROW | The row number in hex, 00 to 7F |
    | PAT | The pattern that row plays, 01 to 16 |
    | REP | How many times it plays, x1 to x64 |
    | MUTE | One letter per track, from its name |
    | TIME | When the row starts and ends in the song, as mm:ss |

    Below the list are the **LOOP** switch and the total length of the song.

    - Click a row to select it. Click the pattern or the repeats to open a menu and pick a value.
    - Click a letter in MUTE to mute that track in that row. A muted track's letter turns red; the others stay dim.
    - The buttons under the list insert a row, duplicate it, delete it, or move it up or down. With no rows yet, **Add Row** adds the first. A song holds up to 128 rows.

    A row plays its pattern for the repeats you set, each pass as long as the pattern's master length (see [Patterns](manual:patterns)). The times follow your edits at once: change a pattern's length, a row's repeats or the tempo and the TIME column and the total follow. They are exactly what you hear.

    ### Mutes

    A track muted in a row plays no new hits in that row. This works like the mixer's mute: a sound still ringing from the row before dies away naturally, and delay and reverb tails ring on. A row mute adds to the mixer's mute and solo, it does not replace them. To cut a sound short, use MONO or a choke group (see [The track editor](manual:track)).

    ## Playing a song

    Press Play in SONG mode and the song starts at the **selected row**, or at row 00 when none is selected. Every row change lands on the exact step after the last pass of the row before: each track starts from its step 1, as when a queued pattern takes over.

    - **Play from a row.** Select a row and press Play to start there. Synced LFOs sound just as they would if you had played from row 00 up to that row. Free-running LFOs do not: they start from where they are.
    - **The end.** The song stops after its last row, and the transport stops with it. If you are recording, the take ends too. Reverb and delay tails ring until the stop.
    - **LOOP.** With LOOP on, the song carries on from row 00 instead of stopping.
    - **Record.** Press Record while the song is stopped and it starts the song at the selected row and the take together. Press it while the song plays and recording starts at once. With no rows, Record is greyed out like Play. See [Export](manual:export) for where takes are saved.
    - **An empty song.** With no rows, Play is greyed out in SONG mode.
    - **The pads.** While SONG is on, the pattern pads light the pattern the song is playing. A click on a pad only selects that pattern for editing; it never queues one, and Cmd+Return does nothing. See [Patterns](manual:patterns).

    The row that is playing is tinted green and scrolls into view as the song moves on. The grid shows the selected pattern, not necessarily the one that plays.

    ## Editing while it plays

    Edits to a pattern are heard the next time the song plays it, or at once if it is playing now. Inserting, deleting or moving rows does not change what plays: the playing row keeps going as the same row. Delete the playing row and it finishes its current pass, then the song carries on with the row that took its place.

    Changes to the playing row itself wait their turn. A new number of repeats, or a new pattern for the row, takes effect at the end of the current pass. A new mute takes effect the next time that row starts: until then, every pass of the row keeps the mutes it started with.

    Every song edit is one step in the undo history (Cmd+Z). See [Keyboard shortcuts](manual:keyboard-shortcuts).

    ## Keys

    Click a row to give the song panel the keys. While it has them, the grid's own keys stand aside.

    | Keys | Action |
    | --- | --- |
    | Up / Down | Select the row above or below |
    | Option+Up / Option+Down | Move the selected row |
    | Left / Right | The row's pattern, one down or up |
    | - and = (or +) | The row's repeats, one down or up |
    | 1 to 6 | Mute or unmute that track in the row |
    | Return | Insert a row after the selected one |
    | D | Duplicate the row |
    | Delete or Forward Delete | Delete the row |
    | L | Switch LOOP |

    ## Export

    When the song has rows, the Export window has a **SOURCE** choice: **Pattern** or **Song**. Song is chosen for you in SONG mode. A song export always renders from row 00, whatever row is selected, with every repeat and the row mutes, and it always ends with RING OUT. Song export is not available once the song is longer than 30 minutes; the window says so. A MIDI export of the song writes every repeat and leaves out the notes of tracks muted in a row. See [Export](manual:export).

    ## Saving and starting again

    The song is saved with the pattern preset and with the session, with its LOOP setting and the PATTERN / SONG choice. A file saved without a song opens with an empty song, in PATTERN mode. **File > New Session** clears the song. See [Presets and sessions](manual:presets-sessions).
    """#)
}
