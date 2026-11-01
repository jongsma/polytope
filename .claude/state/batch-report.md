# Batch report: loop/batch-2026-11-01

Branch: `loop/batch-2026-11-01` (worktree `../groovy-box-wt/loop`)
Base: `a50ff60` (main, docs: spec small cleanups for the loop)

## Items

### A. Show a failed export (fix)

When a mix, stem or MIDI file cannot be written, the export window now stays open and shows "Export failed": each failed file with a plain reason (disk full, no permission, locked or in use, folder does not exist), and for audio stems how many were written. A file that fails halfway is deleted.

Rulings:
- Missing folder is detected by checking the folder itself, not by the error code: macOS returns the same generic code for other failures. Cost if wrong: a missing folder reads as the generic text with its code.
- A short audio write counts as a failure and reads "disk full". Cost if wrong: a rare short write gets a misleading reason.
- MIDI is still written directly, not via a temporary file (the sandbox may refuse the temp file). Cost if wrong: a failed MIDI overwrite leaves the old file cut off.
- No automated test for deleting a file that fails halfway (cannot be forced reliably). Cost if wrong: a regression there goes unnoticed.
- Silent early returns (no audio, cancelled folder picker) unchanged.

Hand check (batch): export stems into a folder you have made read-only (Finder Get Info, "Read only") and check the alert lists each stem with "no permission" and "0 of N stems were written"; the window stays open; a normal export still closes it.

### D. Test tidying (test)

The `makeStreamedSetups` test helper now lives once in `Tests/GroovyBoxTests/Support/`, and two new tests load a real old-format saved file (as JSON) to prove the filter-FREQ and master-FX migrations still run, and run only once. Tests only; nothing in the app changes.

Rulings:
- No other copy of the helper was an exact copy (every other site keeps the live streaming instance), so only the move was done and the helper got no `userParams` parameter. Cost if wrong: one near-copy stays.
- The old-file JSON is the pre-marker shape trimmed to the keys the decoder requires; the filter case saves cutoff 400 (not the default 1000) so a load that drops the saved cutoff fails. Cost if wrong: none to the app; a weaker test.
- Hand check done by the builder: each new test went red with its migration disabled.

Hand check (batch): none.

### C. Code-audit clean-up, no change in sound (refactor)

Removed the unused DSP helpers (`VDSPBiquad` and the others no app code called) and the docs that recommended them; one shared body for the track and master FX setters; the last step-length copies in tests use `SequencerPosition.stepSamples`; the smoothing tests calibrate once (FM4Op 3.77 s -> 0.28 s); the C++ filter computes its coefficient once per block when FREQ is steady. A new guard test proves four renders (mix, stems, steady filter, filter with a FREQ LFO) are bit-identical to before.

Rulings:
- The app has no built-in default pattern (`SequencerPattern()` is all steps off), so the guard renders a fixed hit list on all six tracks. Cost if wrong: the guard covers a different pattern than a first launch.
- The guard stays in the suite permanently. Cost if wrong: re-recording needed after any intended sound change.
- `setVelocity` kept (only tests call it, but five tests use it as an undo fixture); test hooks, the gdsp debug C API and protocol requirements kept. Cost if wrong: a little dead code stays.
- Dead-helper scan covered funcs, types, static let/var and extension members; init overloads not scanned by name. Cost if wrong: an unused init stays.
- Only `tan(exp)` is hoisted in the filter. Cost if wrong: a small speed-up left on the table.
- Release bench before/after within noise (worst +1.6%); the bench's cpuMax check already fails on three cases on the base code (max-column spikes), unchanged by this work.

Gotcha added: `SequencerPattern()` is silent (the guard's first plan rendered silence; caught in plan review).

Hand check (batch): none beyond normal use; play a pattern with the track filter on, steady and with an LFO on FREQ, and listen that nothing changed.

