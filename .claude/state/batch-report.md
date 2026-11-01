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

