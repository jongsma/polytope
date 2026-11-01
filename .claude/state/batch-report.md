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

