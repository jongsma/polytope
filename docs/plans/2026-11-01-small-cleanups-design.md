# Small Cleanups (first loop batch) -- Design

Status: **built** (2026-11-01, loop batch `loop/batch-2026-11-01`: A, D and C done; plans `2026-11-01-export-failures-plan.md`, `2026-11-01-test-tidying-plan.md`, `2026-11-01-audit-cleanup-plan.md`). Three Loop queue items, chosen by the user as the first run of the loop (`docs/loops.md`): A, C and D from the TODO.md cleanup candidates. B (export off the main thread with a progress bar) is left for its own spec.

## Why

Small, well-bounded fixes that testers or developers trip over, and a safe first test of the loop: none changes how Polytope sounds, and tests can prove each one.

## A. Show a failed export

**Today:** `ExportView` writes files with `try?` (`AudioExporter.write` for the mix and each stem, `data.write` for MIDI, `ExportView.swift` ~261, ~272, ~304; the `try?` at ~318, the folder bookmark lookup, is correct and stays). A write that fails (disk full, a folder without write permission, a file in use) is silently dropped: the sheet closes and the user believes the export worked.

**Goal:** a failed write is always reported.

- After an export, if any file failed to write, show an alert titled "Export failed". Its message names each file that failed (file name only, not the full path) with the system's reason in plain words (`localizedDescription`), one per line. Files that did write are kept (no rollback); for stems the message says how many of the stems were written, e.g. "4 of 6 stems were written."
- On a failure the export sheet stays open, so the user can choose another folder or format and try again. On success it closes as today.
- Applies to Mix, Stems and MIDI. MIDI "Stems" writes a single file, so the "N of M stems" line is for audio stems only.
- **Readable reasons** (Claude's call): `AudioExporter.write` throws its own errors today ("Failed to create audio file" / "Failed to write audio data", the OSStatus only in the code), so a full disk and a missing permission read the same. The write function maps the common cases to plain words: disk full, no permission to write there, the file is locked or in use, the folder does not exist; anything else keeps the generic text plus the error code. MIDI already gets a real reason from `Data.write`.
- **A file that fails halfway is deleted** (Claude's call): a truncated audio file would look like a finished export.
- Claude's calls: an alert (standard macOS, `.alert` on the sheet), not an inline banner; the writes move into a small testable function that returns the failures, so the view only shows them.

**Done when:** a test writes a mix, the stems and a MIDI file to an unwritable location (a path inside a folder that does not exist, or a read-only temporary folder) and gets one failure per file, each with its file name and a non-empty reason; the same export to a writable temporary folder returns no failures and the files exist. The alert itself is not UI-tested; the user sees it in the batch test.

## C. Code clean-up from the audit (no change in sound or behaviour)

From the TODO.md v0.10 item "Cleanup pass from the code audit". Everything here is behaviour-neutral.

1. **Dead helpers:** remove `VDSPBiquad` (`DSP/DSPFilters.swift:142`, used only by three tests in `DSPTests.swift`) and those tests, and every other helper in `Sources/` that has no caller outside tests (the builder finds them; each removal named in the commit). Update the docs that still recommend `VDSPBiquad`: CLAUDE.md ("Prefer the `inout` variants ... `VDSPBiquad` ... use it for any filter whose coefficients change during a live knob drag"), README.md (line ~39 also wrongly says the delays and reverbs use it) and `docs/engines/MASTER_BUS_EFFECTS.md`, pointing to what the code uses now (the C++ filter / `FilterBank`). Ticked historical TODO.md lines stay as they are.
2. **One body for `setTrackFX` / `setMasterFX`** (`SequencerEngine.swift` ~560 and ~657): the field-by-field copy into the stored `FXState` (and the stutter reset on a length change) exists twice; share it.
3. **One step-length formula:** `Sources/` already uses `SequencerPosition.stepSamples(bpm:)` everywhere; three copies remain in tests (`AudioExporterTests.swift` ~17, `StreamedEngineExportTests.swift` ~90, a private static in `AudioThreadSafetyTests.swift` ~435): use the shared function there. LFO rate conversions (`LFO.swift` `bpm / 60`, `LFOPreview.swift`) are not step lengths and are out of scope.
4. **Faster smoothing tests:** the serial `smoothingWired` tests are the slowest in the suite (FM4Op about 6.5 s). Make them faster without weakening them (same engines, same slots, same assertions), for example by running the per-slot renders concurrently or by shorter renders that still prove the wiring. The change may go into the shared `StreamedSmoothing` (`Support/StreamedSweep.swift`) if every engine's `smoothingWired` test keeps its assertions (Claude's call). The time is a measurement reported in the commit, not a test assertion.
5. **Filter coefficients without a FREQ ramp:** the C++ filter (`Sources/GroovyDSP/Filter.cpp` ~600) computes `tan(exp(logHz))` every sample even when the block's FREQ ramp step is 0. Compute it once per block in that case. This is bit-identical by construction (adding a zero step changes nothing); keep `GDSP_NONBLOCKING` and no allocation.

**Done when:** a fixed set of renders is bit-identical before and after the change: the default pattern exported as a RING OUT mix and as stems, plus one pattern with the filter on at a steady FREQ (the case item 5 changes) and one with a FREQ LFO (the ramping path, unchanged), compared sample for sample against renders taken on the base commit (the builder records the base renders' checksums in the test or the plan). The full suite passes, and the FM4Op `smoothingWired` test takes under 2 s on the development machine (`swift test --filter FM4Stream` timing, reported in the commit).

## D. Test tidying

From the TODO.md v0.10 item "Tests: move `makeStreamedSetups` ...".

1. Move `makeStreamedSetups` (now in `Tests/GroovyBoxTests/AudioExporterTests.swift`) to `Tests/GroovyBoxTests/Support/`. Replace only exact copies elsewhere (`publishAll(tracks:userParams: [:])`, `waitUntilIdle`, `lastSetups`); the helper may take an optional `userParams` to cover those variants too. Tests that keep the live `streaming` instance or time the publish stay as they are. The bench target (`Tests/GroovyBoxBench`) cannot see `Support/` and is out of scope (Claude's calls).
2. Add JSON-level old-file cases for `migrationRunsOnce` (`FilterParamsTests`) and `oldFileMasterOff` (`MasterFXStateTests`): each decodes a literal JSON preset shaped like a file written by the older build (taken from git history before the migration's marker key existed, trimmed to a valid minimum), instead of an encoded Swift struct; for `migrationRunsOnce`, the literal is written into the session folder the test already uses, and asserts the same outcome as the existing test.

**Done when:** `makeStreamedSetups` exists once, in `Support/`, with no other definitions in `Tests/`; the two new JSON-level tests pass and fail when the migration they cover is removed (checked once by hand by the builder and noted in the commit); the full suite passes.

## Constraints (all three)

- CLAUDE.md rules: audio thread untouched in A and D; C's filter change keeps `GDSP_NONBLOCKING` / allocation-free code as it is; `AudioThreadSafetyTests` stay green.
- No user-visible change except A's alert. No emojis. Commit prefixes `fix:` (A), `refactor:` (C), `test:` (D).
- Docs: `docs/testing.md` for new or moved tests; TODO.md: tick the backlog lines these replace (the `try?` line, the code-audit cleanup line, the test-tidying line), moving any part not done into a new backlog line.

## Order in the queue

A, then D, then C (C's renders-before-and-after test is easiest once D's shared helper exists).
