# Background Export with Progress -- Design

Status: **built** (2026-11-02, loop batch `loop/batch-2026-11-02b`; plan `docs/plans/2026-11-02-background-export-plan.md`). Was: approved by the user (2026-11-02; builder check done, its questions settled as Claude's calls).

## Why

An audio export renders on the main thread (`ExportView.exportAudio` calls `OfflineRender.render` directly after the save panel), so the whole app freezes until it is done, with no sign of progress. Since the track-length work a Full cycle export can be up to 10 minutes of audio, and RING OUT or a LOOP warm-up adds up to 30 s more. The user wants to keep playing and editing while an export runs, and to see how far it is.

Replaces the `TODO.md` backlog line "Export renders on the main thread with no progress indicator".

## Goals

1. **Export in the background.** After the user picks the file or folder, the export window closes and the render and write run off the main thread. Playback, editing, menus and other windows keep working throughout.
2. **Progress in the transport bar.** While an export runs, the transport bar shows a compact progress bar (fraction of the audio rendered, then the write), a short label ("Exporting stems..." / "Exporting mix..."), and a Cancel button.
3. **What gets exported is the pattern at the moment Export is pressed.** Edits made while it renders do not change the running export (they apply to the next one).
4. **Live audio has priority.** The render never makes playback stutter; on a heavy kit the export simply takes longer.
5. **Cancel** works while the export renders: it stops the render, writes nothing, and the transport returns to normal. Once writing starts (a short step after the render) Cancel is disabled and the label reads "Writing..."; the write finishes or fails as today (a failed file is still deleted by `ExportWriter`).
6. **Finish.** On success the transport shows "Exported to <folder name>" for a few seconds with a Reveal in Finder button. On failure the existing "Export failed" alert (file names and plain reasons, "N of M stems were written") appears over the main window.

## Non-goals

- Several exports at once or an export queue.
- Background MIDI export: MIDI writes are instant; MIDI keeps its current path (it may share the finish message).
- Changing what an export sounds like or how long it is (the export tests from the earlier items must stay green, bit-identical).

## Anti-goals

- No allocation, locks or observation added to the audio callback; the live engine is never paused or reset by an export (it already renders on a private snapshot, `OfflineRender` + `ExportSnapshot`).
- An export must produce the same files as today, sample for sample.
- No stuck state: after success, failure or cancel the Export command is available again.

## Decisions by the user

- Keep playing and editing while an export runs.
- The export window closes after Export; the progress bar with Cancel lives in the transport bar.

## Claude's calls (for the user to check)

- **One export at a time:** while one runs, the toolbar Export button and Cmd+E are disabled (there is no Export menu item today, and none is added).
- **Cancel during the write:** not offered. Rendering is where the minutes go; writing is seconds. Making Cancel work mid-write would need every file written to a temporary file and moved into place, which this item does not do. (Cost if wrong: a user who cancels late gets the files anyway.)
- **Progress with a LOOP warm-up:** the bar measures rendered frames against the worst-case budget (warm-up passes up to the 30 s cap plus the final pass, or pattern plus the 30 s RING OUT cap); when the warm-up converges or the tail ends early the bar jumps forward. It never moves backward.
- **Export state lives at app level**, not in the window: closing the main window does not cancel, and reopening it shows the running export's progress again. If an export fails while no main window is open, the "Export failed" alert is shown app-modal (like the New Pattern alert).
- **Snapshot timing:** the snapshot (pattern, sounds, FX, master, LFOs) is taken when the user confirms the save panel, after the existing `publisher.waitUntilIdle()`, on the main thread; only rendering and writing move off it.
- **Failure:** because the sheet has closed, the "Export failed" alert shows over the main window (or app-modal when none is open); retrying means opening Export again. The export window keeps the last choices (format, mode, length, tail, selected tracks, bypass) for the rest of the session, starting from the Preferences defaults at launch, so a retry is one click.
- **Quit during an export:** quitting asks for confirmation ("An export is still running. Quit and cancel it?"), through a new application delegate (`applicationShouldTerminate`); confirming cancels the render. During the short write step quitting waits for the write to finish.
- **Closing the window or switching documents** does not cancel the export; only Cancel or Quit does.
- **Priority:** the render runs on a utility-priority background task; the export is not throttled on purpose.
- **Progress granularity:** updated at least a few times per second, measured in rendered frames against the export's total frames (including the tail estimate; a RING OUT tail that ends early jumps to the write step).
- **Finish message:** shown for about 4 seconds, or until the next click in the transport.

## Left to the builder

- How `OfflineRender.render` reports progress and checks for cancellation (for example a progress callback or a shared atomic counter plus a cancel flag polled between render chunks) without changing its output.
- Whether rendering uses Swift concurrency (`Task.detached`) or a dispatch queue, and how the result returns to the main actor for `ExportWriter` / the alert.
- Thread safety of what the render touches: it must use only the snapshot and its own buffers, never `PatternView` / `SequencerEngine` live state. (The builder check found the snapshot and render pass fully private; `ExportSnapshot` and its processors are not `Sendable`, so handing them over needs `sending` or an unchecked box.)
- The exact look of the transport progress element, following `docs/UI_GUIDELINES.md`.

## Done when

1. Tests show a background export of a mix and of stems produces files bit-identical to the same export run synchronously, while the main actor stays responsive (a main-actor task scheduled during the render runs before the render finishes), and edits made to the pattern after the export starts do not change the exported audio.
2. Tests show progress is reported monotonically from 0 to 1 (including a LOOP export whose warm-up converges early and a RING OUT whose tail ends early), and that cancelling mid-render returns a cancelled outcome, creates no output file, and allows a new export to start.

The transport progress bar, the finish message and playback staying smooth are judged by hand in the batch test.
