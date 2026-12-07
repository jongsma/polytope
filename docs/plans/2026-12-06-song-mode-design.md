# Song mode (tracker-style song list)

Date: 2026-12-06. Status: built 2026-12-07, plan `docs/plans/2026-12-07-song-mode-plan.md`.

## Intent

Project 2 of 3 (see `docs/plans/2026-12-06-multiple-patterns-design.md`): chain the 16 patterns into a song that plays in the app and exports as one file. The user wants an old-school tracker feel: a list of rows, read top to bottom, with a time column so you always know how far along the song is. In the plugin (project 3), the DAW's piano roll becomes the timeline; song mode is for arranging inside Polytope itself.

Depends on Multiple patterns (16 patterns, shared kit, queued switching, the whole bank on the audio thread). Builds right after it in the Loop queue.

## Goals

- One song per session: a list of up to 128 rows.
- A row holds a pattern (1..16), a repeat count (1..64) and track mutes (one toggle per track).
- Each row shows its start and end time in the song (`mm:ss`); the total length shows under the list; while playing, the elapsed time and the playing row are shown.
- A PATTERN / SONG switch picks what Play plays.
- Play starts the song from the selected row; the song stops at its end, or loops with LOOP on.
- Export renders the whole song (mix or stems, RING OUT or LOOP tail).
- The song saves with presets and the session; every song edit is undoable.

## Non-goals

- FX / effect-command columns, per-row automation (after v1.0, user).
- Per-row BPM or tempo changes.
- More than one song per session, or a DAW-style timeline.
- A separate Song window (option C, considered; the user chose the side panel).

## Anti-goals

- A row change that lands late or early, or a mute that switches anywhere but on the row boundary.
- A time column that disagrees with what actually plays.
- Pattern mode changing at all for users who never touch SONG.

## Behaviour

- **Rows.** Row `r` plays pattern `p` for `repeats` passes of its master length (longest track, as in Multiple patterns), then row `r + 1` starts on the next sample, with the pattern-start rules of Multiple patterns (every track, the groove and keep-running tracks restart; synced LFOs keep running; the seed banks reset). A row with the same pattern as the row before also restarts it at the boundary.
- **Mutes (user decision: stop new hits only).** A row's mutes add to the mixer's: a track triggers in a row only if it is unmuted in the mixer *and* not muted in the row. Solo behaves as today over the result. Like the mixer mute today (`isAudible`, pass 1), a row mute only stops new hits from the row boundary on: a sound still ringing from the previous row fades out naturally, and its delay and reverb tails ring on. A row-muted track's trigger envelopes behave as a mixer-muted track's do today. No hard cut (MONO and choke groups give cuts where wanted).
- **Time.** A row's duration is `repeats x masterLength x stepSamples` at the session BPM (swing shifts notes within steps and does not change it). Start time = sum of the earlier rows' durations. Shown as `mm:ss` (rounded down), start and end per row, the total under the list. The times follow edits immediately (pattern length, repeats, BPM).
- **PATTERN / SONG switch** (next to Play). PATTERN: everything as in Multiple patterns. SONG: Play plays the song; the pads light the pattern the song is playing; a plain pad click only selects a pattern for editing (no queue, whatever the "Pattern pad click" preference says). Edits to a pattern are heard the next time the song plays it, or at once if it is playing. Switching the mode while playing takes effect at the end of the current pattern pass (pattern to song: the song starts at the selected row; song to pattern: the playing pattern keeps looping).
- **Start, stop, loop.** Play in SONG starts at the selected row (start of that row, its time as the elapsed time). The master clock (`stepsElapsed`) starts at that row's position in the song, not at 0, and LFO phase is set to match, so starting at row 05 sounds the same (LFOs included) as reaching row 05 from row 00, and as the export (my call, builder check). The song stops after its last row (transport stops, as Stop); with LOOP on it continues at row 00. An empty song (no rows): Play in SONG does nothing visible but is not an error (builder's call how to show it, e.g. a disabled Play).
- **Follow.** While a song plays, the playing row is highlighted and scrolled into view; the grid shows the selected pattern (Multiple patterns' rule).
- **Editing.** Rows can be inserted, deleted, duplicated and reordered; pattern, repeats and mutes are editable by mouse and keyboard. Editing the playing row takes effect at its next boundary for the pattern; repeats changes apply to the playing row's remaining passes when still possible (builder: define precisely and test). Every song edit is one undo step in the session's single history.
- **Editing rows while playing (my call, builder check).** The playing row keeps playing as the same row: inserting, deleting or moving rows above it does not change what plays (rows need a stable identity the callback can find again after a publish). Deleting the playing row lets it finish its current pass; the song continues at the row that took its place. Times and the highlight follow.

## UI

A side panel to the right of the grid (mockup option A, chosen by the user over a drawer tab and a separate window). It slides in when SONG is on and out in PATTERN, so pattern mode looks exactly as today. Contents, tracker style in the mono font:

```
ROW  PAT  REP  MUTE      TIME
00   01   x4   KSHOCB    00:00-00:32
01   02   x2   K S HOCB  00:32-00:48     (playing: highlighted)
...
LOOP off                 total 01:20
```

- Row numbers in hex, `00`-`7F` (tracker style).
- MUTE column: one letter per track from its name (kick, snare, hat, open hat, clap, bass); a muted track's letter in the muted colour, unmuted ones dimmed. Clicking a letter toggles it.
- The toolbar gets the PATTERN / SONG switch and, in SONG, the elapsed / total time (`00:41 / 01:20`).
- Width: fixed or user-resizable within limits (builder's call); the grid keeps its paging so 64-step patterns still work with the panel open.
- Accessibility: rows are a list with labels ("Row 01, pattern 2, 2 times, snare muted, 0:32 to 0:48, playing"); every control reachable by keyboard; shortcuts must not clash with `KeyboardShortcutsPage`.

## Approach

One sensible way: the song is published to the audio thread with the pattern bank (Multiple patterns, approach A) and the callback advances rows itself, sample-accurately, applying row mutes at the boundary. Rejected: the UI queuing the next row through the pattern queue, because the 30 Hz poll can miss a short pattern (one step at 300 BPM is 50 ms) and the mutes would not switch exactly at the boundary.

## Constraints

- Audio-thread rules (`CLAUDE.md`): the song (rows, the mode, LOOP, the start row) goes through the existing `TripleBuffer` / `PatternHandoff` as full state, never a delta; the callback reads in place; zero allocations including across row changes and the song end. The playing row and the song position reach the UI through heap atomics read by the 30 Hz poll (like `renderedElapsed`).
- Song end stopping the transport: the callback cannot stop the engine itself; it signals the end (atomic) and goes silent after the last row; the UI stops the transport on its next poll. RING OUT style tails at song end in playback are the builder's call (simplest: tails ring until Stop runs).
- Export: a Song option in the export sheet renders the song from row 00 (all rows, ignoring the selected row), through the live pipeline (`OfflineRender`), mix or stems. A song export always ends with RING OUT; LOOP is not offered for songs (its warm-up would render the song twice; my call, builder check). Song export is limited to **30 minutes** of song (user decision): past that the Song export is unavailable, with a note saying why; the song itself may be longer. MIDI export of the song writes every repeat out and leaves out the notes of tracks muted in a row, so the MIDI matches the audio (my call). The export equals playback of the song from row 00 (the export-matches-playback rule).
- Saving: `GroovyPreset` gains the song (rows, LOOP) and the mode; files without a song open with an empty song in PATTERN mode. Session persistence the same. File > New Pattern clears the song.
- Manual: a Song page in Part 1 (rows, repeats, mutes, time, PATTERN / SONG, export); update `PresetsSessionsPage`, `ExportPage`, `KeyboardShortcutsPage`. Update `README.md`, `TODO.md`, `docs/UI_GUIDELINES.md` (the side panel convention).

## Left to the builder

- Type names; how rows and the song position are represented on the audio thread.
- Keyboard shortcuts for row editing and the mode switch.
- Panel width and resizing; colour tokens within `docs/UI_GUIDELINES.md`.
- How an empty song shows in SONG mode.
