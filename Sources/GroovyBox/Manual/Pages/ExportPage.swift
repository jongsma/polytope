extension ManualPage {
    static let export = ManualPage(id: "export", part: .using, title: "Export", markdown: #"""
    # Export

    Export turns the pattern into audio files you can use in other apps, or into a MIDI file. Click **Export** in the toolbar or press **Cmd+E**. The Export window opens over the main window.

    An audio export sounds exactly like the pattern does in Polytope, with its effects, LFOs, choke groups, mute and solo. It renders the selected pattern on its own (see [Patterns](manual:patterns)), whatever is playing or queued, or the whole song when you pick Song under SOURCE (see below). It is made in the background: the pattern keeps playing and you can keep working while it runs.

    ## The options

    | Option | Choices | What it sets |
    | --- | --- | --- |
    | SOURCE | Pattern, Song | What is rendered (shown when the song has rows) |
    | TRACKS | Any of the six tracks | Which tracks go into the export |
    | FORMAT | WAV 16-bit, WAV 24-bit, AIFF 16-bit, AIFF 24-bit, MIDI | The file type |
    | LENGTH | Longest track, Full cycle | How long one pass is |
    | REPEAT | 1x to 16x | How many passes the file holds |
    | MODE | Mix, Stems | One file, or one file per track |
    | BYPASS FX | On or off | Export without any effects |
    | TAIL | LOOP, RING OUT | What happens at the end of the file |

    The window remembers your choices until you quit. It starts from the defaults on the Export tab of [Preferences](manual:preferences); the TAIL you pick last is kept for the next launch too.

    ## SOURCE

    The SOURCE choice appears when the song has rows (see [Song mode](manual:song)).

    - **Pattern**: the selected pattern on its own, as described on this page.
    - **Song**: the whole song, from row 00 whatever row is selected, with every repeat and each row's track mutes. It is chosen for you in SONG mode.

    A song export always uses TAIL **RING OUT**: it starts from silence and rings out after the last row. LOOP is not offered, and your TAIL choice for patterns is kept. LENGTH and REPEAT do not apply to a song. A song export is not available when the song is longer than 30 minutes; the window shows a note and Song cannot be picked. A **MIDI** song export writes every repeat as notes and leaves out the notes of tracks muted in a row. Like a pattern MIDI export, it ignores the mixer's mute and solo.

    ## TRACKS

    Click a track's name to include it or leave it out; included tracks are filled in their colour. **ALL** selects every track, and once all are selected the button reads **NONE**. Export is greyed out while no track is selected.

    A track you leave out is not heard in the file, but it still chokes the tracks you export, as it does when the pattern plays. Muted tracks, and tracks silenced by solo, are silent in an audio export.

    ## FORMAT

    **WAV** and **AIFF** write stereo audio at 44.1 kHz. Pick 16-bit for the smallest files and 24-bit for more headroom when you plan to process the sound further. Choose AIFF if the app you use prefers it; the sound is the same.

    **MIDI** writes the steps as notes instead of sound; see MIDI, below.

    ## LENGTH

    The LENGTH menu shows each choice with its length in steps.

    - **Longest track**: one pass of the longest track. Shorter tracks loop inside it, as they do when the pattern plays.
    - **Full cycle**: as long as it takes for every track to line up again. A 16-step track and a 12-step track line up every 48 steps, so Full cycle is 48 steps. Use it to capture every combination of a pattern with tracks of different lengths. Tracks that reset at the master, empty tracks, and muted or solo-silenced tracks do not make it longer. The swing pattern of the groove also counts.

    A Full cycle can get very long. When it would be over 10 minutes at the current tempo and REPEAT, it is greyed out, the window shows "Full cycle is over 10 minutes at this tempo" with its length in steps, and the export uses Longest track.

    ## REPEAT

    Plays the chosen length 1 to 16 times in a row, as one continuous file. Tracks keep running across the passes, just as they do when the pattern loops.

    ## MODE

    - **Mix**: one stereo file of the selected tracks, through the master bus. You choose its name and place.
    - **Stems**: one file per selected track, each with its own effects but without the master bus, so you can mix them elsewhere. You choose a folder, and each file is named after its track, such as kick or openhat.

    ## BYPASS FX

    With BYPASS FX on, the export leaves out every effect: the track effects, the master filter, crush and stutter, and the whole master bus. Use it to get the dry sounds. The file then starts from silence and is exactly the chosen length, so TAIL is greyed out. BYPASS FX is not shown for MIDI.

    ## TAIL

    Delays and reverbs ring on after the last step. TAIL decides what happens to that sound:

    - **LOOP** makes a file that loops seamlessly. It starts with the echoes and reverb of the previous pass, as you hear them when the pattern loops, and it is exactly the chosen length. Use it for loops in another app or a sampler.
    - **RING OUT** starts from silence and keeps going after the pattern until the delay and reverb have died away, up to 30 seconds longer. Use it for a song ending or a one-off.

    TAIL is not used for MIDI or while BYPASS FX is on.

    ### LFO notes

    In a file that loops, an LFO synced to the tempo should finish a whole number of cycles, or it jumps at the loop point. When one would not, the window shows a note such as "LFO 1 runs 1 bar: export a multiple of 16 steps to loop seamlessly". Change LENGTH or REPEAT until the note goes away, or ignore it if the jump does not matter. See [LFO routing](manual:lfo-routing).

    ## Exporting in the background

    Click **Export**, then choose where to save. The Export window closes and the export runs in the background. Its progress shows as a small icon in the toolbar, right after the Export button: a ring that fills while the export runs. Click the icon to see the message:

    - "Exporting mix..." or "Exporting stems...", with a **Cancel** button: click it to stop the export. Nothing is written.
    - When the sound is ready, the message changes to "Writing..." while the files are saved. This last part cannot be cancelled, and Cancel is greyed out.

    The export takes the pattern as it is when you click Export. Changes you make while it runs are not in the file. Only one audio export runs at a time; the toolbar's Export button is greyed out until it is done.

    When the files are written, the icon turns into a checkmark. Click it to see "Exported to" and the folder's name, with a **Reveal in Finder** button that selects the file, or the stems folder, in the Finder. The checkmark goes away by itself after a few seconds.

    In a very wide window the full message and its buttons show in the toolbar itself instead of the icon.

    ### If an export fails

    If a file cannot be written, for example because the disk is full or the folder is not writable, an "Export failed" alert names each file that failed and the reason. For stems, it also says how many of the stems were written.

    ### Quitting during an export

    If you quit while an export is being made, Polytope asks "An export is still running. Quit and cancel it?". **Cancel** keeps Polytope open and the export running; **Quit** cancels the export and quits. If the export is already writing its files, Polytope waits for them to be saved, then quits.

    ## Recording a jam

    Export writes the pattern as it is. To keep a performance instead, with your knob moves, mutes and preset changes, record it. The **Record** button sits in the middle of the toolbar, just left of Play; **Cmd+R**, or **File > Record**, does the same.

    A take records the master output exactly as you hear it: after the master bus and its limiter, at the master volume. Recording does not change the sound.

    - Press **Record** while the pattern is stopped and it starts playing and recording together.
    - Press **Record** while it plays and recording starts at once.
    - Press **Record** again to end the take; the pattern keeps playing. Press **Stop** (Space) to end the take and playback together.

    While a take records, the button turns red and shows how long it has run. Everything you do meanwhile is in the take: turning knobs, muting tracks, loading presets, Init and New Session. New Session stops the sound for a moment and starts again from the blank session, so the take has a hard cut there.

    The take ends exactly where you press Record or Stop. Echoes and reverb that ring on after that are heard in the room but are not in the file.

    ### Where takes go

    Takes are saved automatically while they record, so there is no dialog. They go to the **Recordings** folder, Music > Polytope > Recordings, which Polytope creates the first time. A take is named after your name prefix, the loaded preset and the date and time it started, such as "Polytope Night Drive 2026-11-04 21.30.15.wav". If that name is taken, " 2", " 3" and so on is added. You can choose another folder, the name parts and WAV or AIFF on the Recording tab of [Preferences](manual:preferences). Takes are always 24-bit, 44.1 kHz stereo.

    When a take ends, a small checkmark shows in the toolbar, right after the Export button (a warning sign when something went wrong). Click it to see "Saved" and the file's name, with a **Show in Finder** button that selects the file in the Finder. The checkmark goes away by itself after a few seconds. If the folder you chose is gone, the take goes to the Recordings folder in Music and the message says so. In a very wide window the full message shows in the toolbar itself instead of the icon.

    ### If a take stops by itself

    A take is written to the disk as it records, so a long jam does not fill the memory and what was written survives even if Polytope quits unexpectedly. If the disk cannot keep up, or fills up, the take stops cleanly instead of glitching the sound: the message says why, and everything recorded until then is kept. A single take can be up to about 4 GB (four and a half hours); at that size it stops and is saved. If you quit Polytope while recording, the take is saved first.

    ## MIDI

    With FORMAT set to **MIDI**, the steps of the selected tracks are written as MIDI notes, with their velocities, at the pattern's tempo. Percussion tracks use the General MIDI drum notes on channel 10, such as 36 for the kick and 38 for the snare. Tonal tracks, such as a bass, use channel 1 and play the notes set in the PITCH editor.

    - **Mix** writes all tracks into one MIDI track.
    - **Stems** writes one MIDI track per selected track, in one file.

    LENGTH and REPEAT work as for audio. The notes sit on a straight grid, without the groove's swing, and mute and solo are not applied. A MIDI file is written at once rather than in the background; if it cannot be written, an alert says why and the Export window stays open.
    """#)
}
