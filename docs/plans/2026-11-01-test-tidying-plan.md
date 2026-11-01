# Test Tidying -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** `makeStreamedSetups` lives once, in `Tests/GroovyBoxTests/Support/`, and the two old-file migrations (`filterCurve`, `masterFX`) are each pinned by a test that decodes a literal JSON preset shaped like a file from before the marker existed.

**Architecture:** tests only. Task 1 moves the helper into a new support file as a top-level function; its two callers in `AudioExporterTests` resolve to it unchanged. Task 2 adds `migrationRunsOnceFromJSON` (FilterParamsTests, written into the session folder and loaded through `SessionPersistence`) and `oldFileMasterOffFromJSON` (MasterFXStateTests, decoded with `GroovyPreset.decode`), and proves by hand once that each goes red when its migration is disabled.

**Tech Stack:** Swift 6, Swift Testing (`import Testing`, `@Suite`, `@Test`, `#expect`, `#require`).

**Spec:** `docs/plans/2026-11-01-small-cleanups-design.md`, section "D. Test tidying" and "Constraints (all three)". Sections A and C are not part of this plan.

## Global Constraints

- Tests only: nothing under `Sources/` changes in a commit (the Task 2 migration removal is temporary and reverted before committing). Audio thread untouched; `AudioThreadSafetyTests` stay green.
- No user-visible change. No emojis anywhere. Commit prefix `test:` for every commit (first line under 70 chars).
- `docs/testing.md` is updated for the new support file and the two new tests.
- `project.yml` lists no test targets (it only builds the app from `Sources/GroovyBox` / `Sources/GroovyDSP`), so no `xcodegen generate` is needed.
- The bench target `Tests/GroovyBoxBench` is out of scope (it cannot see `Support/`); its `publishAll` copy at `StreamingBenchmarkTests.swift:136` stays.

## Rulings

- Ruling: the helper becomes a top-level `func makeStreamedSetups(pattern: SequencerPattern) -> [GDSPTrackSetup]` in a new file `Tests/GroovyBoxTests/Support/StreamedSetups.swift` -- a top-level function is nonisolated (as the old `nonisolated` method was), so the two call sites in `AudioExporterTests` (lines ~217, ~273) compile unchanged, and the file name says what it holds; `ExportTestSupport` is `@MainActor`, so putting it there as a static would change isolation -- cost if wrong: a rename and two call-site edits.
- Ruling: no `userParams` parameter -- the grep found no exact copy that needs it (see the table below), so it would have no caller (YAGNI) -- cost if wrong: one defaulted parameter added later by whoever needs it (item C may).
- Ruling: no other file is changed in Task 1. Every other `publishAll(tracks:userParams:)` + `waitUntilIdle` in `Tests/GroovyBoxTests` either keeps the live `streaming` / `publisher` / engine to render or invalidate through it, or tests the publisher itself (table below) -- the spec replaces only exact copies -- cost if wrong: one leftover duplicate, no behaviour change.
- Ruling: the JSON literals omit every key the current decoder reads with `decodeIfPresent` or a default (`soloed`, `notes`, `pan`, `engineName`, binding `id` / `enabled`, LFO `rateMode` / `division` / `phaseOffset` / `polarity`) and keep only what the older build always wrote and the decoder requires, plus the fields the assertion depends on -- the spec asks for a valid minimum -- cost if wrong: none; the marker keys are absent either way.
- Ruling (plan review): the filter literal saves kick `fx.filterFreq` 400 (not the 1000 default), with FREQ and RES bindings at amount 0.2 on track 0; `want = convertFilterFreqAmount(0.2, base: 400)` (about 0.2533), and the test also checks `abs(want - convertFilterFreqAmount(0.2, base: 1000)) > 0.05` -- a load that ignores or drops the saved cutoff (falls back to 1000) then fails -- cost if wrong: none; the outcome is the same kind as `migrationRunsOnce` (FREQ converted once with the saved cutoff, RES untouched).
- Ruling (plan review): the new tests load through `SessionPersistence.applyLoaded(_:to:limiterCeiling: nil)` (the app's load path, as `FXBypassTests` ~284 calls it) instead of `patternView.loadPreset` + `applyLFOs` -- they then also cover the order in which the app applies the preset -- cost if wrong: none; `applyLoaded` runs `loadPreset` then `applyLFOs`, plus the FX and master-bus pushes.
- Ruling (plan review): `try #require(<engine>.lfos[0].bindings.count == 2)` before indexing the bindings -- `LFOPersistedConfig` decodes bindings lossily, so a binding that fails to decode is dropped and indexing would crash instead of failing -- cost if wrong: none.
- Ruling (plan review): `git diff --stat Sources/` (expected empty) runs again right before the Step 7 commit, so the temporary migration edits cannot be committed -- cost if wrong: none.
- Ruling: the master literal has `"tracks": []` -- the only thing the test reads is the absent `masterFX` key; `MasterBusPersistenceTests` already decodes this shape -- cost if wrong: none.
- Ruling: the new tests are added next to the existing ones (`migrationRunsOnceFromJSON`, `oldFileMasterOffFromJSON`); the struct-based `migrationRunsOnce` / `oldFileMasterOff` stay -- the spec says "add" -- cost if wrong: two near-duplicate tests, deletable later.
- Ruling: TODO.md has no backlog line for this work any more (only the Loop queue line 8, which the loop ticks via `next-item`), so this plan ticks nothing in TODO.md -- cost if wrong: a stale line someone ticks by hand.

### Exact copies vs. left alone (Task 1)

| Location | Decision | Why |
|---|---|---|
| `AudioExporterTests.swift:307-314` `makeStreamedSetups` | Moved to `Support/StreamedSetups.swift` | the helper itself |
| `AudioExporterTests.swift:122-125` (`consecutiveExportsAreIdentical`) | Stays | uses an engine's `attachSetupPublisher` and keeps the engine for FX / LFOs |
| `Support/ExportTestSupport.swift:24-26` | Stays | engine's own publisher, feeds the engine it exports |
| `AudioThreadSafetyTests.swift:82-84`, `:396-398`, `:689` | Stay | keep the live `streaming` / engine for counted render blocks |
| `MetallicStreamTests.swift:200-206` | Stays | renders through the live `streaming` (`streaming.output`) |
| `PipelineTests.swift:240-247` (`kickStream`), `:491-498` (`streamedKick`), `:529-534`, `:624-630` | Stay | return or use the live `streaming` / `publisher` to render and invalidate |
| `StreamingIntegrationTests.swift:99-199` | Stay | unit tests of `StreamedSetupPublisher` itself (invalidate ordering, engine switch, triggers on the live pool) |
| `TrackCopyPasteTests.swift:14-23`, `QuindarStreamTests.swift:79-92`, `NewPatternTests.swift:379-384` | Stay | read `engine.streaming.lastSetups` of the app's engine |
| `GroovyBoxBench/StreamingBenchmarkTests.swift:136` | Stays | bench target, out of scope |

## Review Focus

- Isolation of the moved helper: called from the `@MainActor` `AudioExporterTests`; it must stay callable there and from nonisolated code (item C will call it). A top-level function with no actor annotation satisfies both; `swift build --build-tests` with Swift 6 strict concurrency is the check.
- A literal that silently stops being "old": if someone later adds `filterCurve` or `masterFX` to the literal, the test turns into a new-file test that still passes. Each new test therefore asserts its marker decoded as nil (`#require(old.filterCurve == nil)`, `#require(preset.masterFX == nil)`) before anything else.
- A converted amount that happens to equal 0.2 would make the FREQ assertion vacuous: the filter test asserts `abs(want - 0.2) > 1e-3` as a precondition.
- Double conversion on re-save: after loading the old file, saving and loading again must not convert a second time; covered by the second half of `migrationRunsOnceFromJSON`.
- Leftover temp folders: the filter test uses the suite's `tempDir()` with `defer { removeItem }`, as the existing test does.

---

### Task 1: Move `makeStreamedSetups` to `Support/`

**Files:**
- Create: `Tests/GroovyBoxTests/Support/StreamedSetups.swift`
- Modify: `Tests/GroovyBoxTests/AudioExporterTests.swift:305-314` (delete the method and its doc comment)
- Modify: `docs/testing.md` (Support rows, after `Support/ExportTestSupport` at line ~185)

**Interfaces:**
- Produces: `func makeStreamedSetups(pattern: SequencerPattern) -> [GDSPTrackSetup]` (top level, internal, no actor annotation; file imports `GroovyDSP` and `@testable import GroovyBox`). Body identical to the current method: a fresh `StreamingVoices(sampleRate: Const.sampleRate)`, a `StreamedSetupPublisher` with `streaming` set, `publishAll(tracks: pattern.tracks, userParams: [:])`, `waitUntilIdle()`, return `streaming.lastSetups`. Keep the doc comment ("The streamed setups a publisher publishes for `pattern`: what the exporter renders every track from.").

- [ ] **Step 1: Create the support file and delete the method from `AudioExporterTests`.** Call sites (`driftCoincidentHits`, `singleStemPan`) are not edited.

- [ ] **Step 2: Check there is exactly one definition**

Run: `grep -rn "func makeStreamedSetups" Tests/`
Expected: one line, `Tests/GroovyBoxTests/Support/StreamedSetups.swift`.

- [ ] **Step 3: Build and run the callers**

Run: `swift build --build-tests && swift test --filter AudioExporterTests`
Expected: build with no new warnings; all `Audio Exporter Tests` pass.

- [ ] **Step 4: docs/testing.md** -- add a row after `Support/ExportTestSupport`:
`| \`Support/StreamedSetups\` | Shared test utility | \`makeStreamedSetups(pattern:)\`: the setups a fresh \`StreamedSetupPublisher\` publishes for a pattern, without an engine (what export renders every track from) |`

- [ ] **Step 5: Commit**

```bash
git add Tests/GroovyBoxTests/Support/StreamedSetups.swift Tests/GroovyBoxTests/AudioExporterTests.swift docs/testing.md
git commit -m "test: move makeStreamedSetups to Support"
```

---

### Task 2: JSON-level old-file tests for `filterCurve` and `masterFX`

**Files:**
- Modify: `Tests/GroovyBoxTests/FilterParamsTests.swift` (new test after `migrationRunsOnce`, ~line 285)
- Modify: `Tests/GroovyBoxTests/MasterFXStateTests.swift` (new test after `oldFileMasterOff`, ~line 105)
- Modify: `docs/testing.md` (rows `FilterParamsTests` line ~133 and `MasterFXStateTests` line ~138)
- Temporarily modify, then restore: `Sources/GroovyBox/Models/SessionPersistence.swift:88`, `Sources/GroovyBox/Sequencer/PatternView.swift:912`

**Interfaces:**
- Consumes: `SessionPersistence.loadPreset(from:)`, `.save(patternView:engine:to:)`, `.applyLoaded(_:to:limiterCeiling:)`; `PatternView.setTrackFX(_:_:)`, `.trackFX(_:)`, `PatternView.masterFXKey`; `GroovyPreset.decode(from:)`; `ParamMigration.convertFilterFreqAmount(_:base:)`. The session file name is `"last-session.groovy"` (private `SessionPersistence.fileName`; the test writes the literal string).

**Where the shape comes from.** Both markers (`GroovyPreset.filterCurve`, `GroovyPreset.masterFX`) were added in `a08d3f2` (2026-10-18, "feat: C++ track and master filter..."). The older build is `a08d3f2^` (`4b01c64`). Its encoders, verified with `git show a08d3f2^:Sources/GroovyBox/Models/GroovyPreset.swift` and `git show a08d3f2^:Sources/GroovyBox/DSP/LFO.swift`: `GroovyPreset` top-level keys `version, bpm, groove, stepCount, bassNotes?, tracks, lfos?, name?` (no `filterCurve`, no `masterFX`); `TrackPreset` with `fx` (`TrackFXUIState`, synthesized keys, `filterFreq` a Double); `LFOPersistedConfig` synthesized (`enabled, rateHz, shape, bindings, ...`); `LFOBinding` encodes `id, target, amount, enabled`; `LFOTarget` encodes `trackIndex, kind` (and `param` only when set); `ModTarget` / `LFOShape` are String raw values (`"filterFreq"`, `"filterRes"`, `"sine"`).

**Why the literals decode today** (checked against the current Codable code): `GroovyPreset` is synthesized, so `version`, `bpm`, `groove`, `stepCount`, `tracks` are required (a non-optional property with an initial value is still decoded) and `bassNotes`, `lfos`, `name`, `filterCurve`, `masterFX`, `masterBus` decode as nil when absent. `TrackPreset.init(from:)` requires `name, steps, velocities, gain, muted, patternOffset, panSpread, timbreDrift, rhythmMode, synthParams`; the rest are `decodeIfPresent` (`chokeGroup` falls back to the track's default group). `RhythmModeCodable` needs only `type`. `TrackFXUIState.init(from:)` reads each key if present over the defaults. `LFOPersistedConfig.init(from:)` requires `enabled, rateHz, shape`; `LFOBinding.init(from:)` requires only `target` (missing `id` gets a fresh UUID, missing `enabled` is true). `LFOTarget.init(from:)` requires `trackIndex, kind`. With `synthParams` empty and no `engineName`, `PatternView.loadPreset` (called by `applyLoaded`) keeps the kick's current engine and its default params.

Filter literal (exact; Swift multi-line string `oldSession` in the test):

```json
{
  "version": 1,
  "bpm": 120,
  "groove": "Straight",
  "stepCount": 16,
  "tracks": [{
    "name": "kick",
    "steps": [true,false,false,false,false,false,false,false,false,false,false,false,false,false,false,false],
    "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
    "gain": 1.0,
    "muted": false,
    "patternOffset": 0,
    "panSpread": 0.6,
    "timbreDrift": 0.15,
    "rhythmMode": {"type": "manual"},
    "synthParams": {},
    "fx": {"filterFreq": 400}
  }],
  "lfos": [{
    "enabled": true,
    "rateHz": 1.0,
    "shape": "sine",
    "bindings": [
      {"target": {"trackIndex": 0, "kind": "filterFreq"}, "amount": 0.2},
      {"target": {"trackIndex": 0, "kind": "filterRes"}, "amount": 0.2}
    ]
  }]
}
```

Master literal (exact; `oldFile` in the test):

```json
{"version": 1, "bpm": 120, "groove": "Straight", "stepCount": 16, "tracks": []}
```

- [ ] **Step 1: Write `migrationRunsOnceFromJSON`** in `FilterParamsTests`, `@Test("an old file's JSON converts FREQ bindings once; re-saving does not convert again")`, `throws`:

```swift
let dir = tempDir()
defer { try? FileManager.default.removeItem(at: dir) }
try Data(oldSession.utf8).write(to: dir.appendingPathComponent("last-session.groovy"))

let old = try SessionPersistence.loadPreset(from: dir)
try #require(old.filterCurve == nil)
let b = SequencerEngine()
SessionPersistence.applyLoaded(old, to: b, limiterCeiling: nil)
let want = ParamMigration.convertFilterFreqAmount(0.2, base: 400)   // about 0.2533
#expect(abs(want - 0.2) > 1e-3)                       // the conversion is not a no-op
#expect(abs(want - ParamMigration.convertFilterFreqAmount(0.2, base: 1000)) > 0.05)  // the saved cutoff matters
try #require(b.lfos[0].bindings.count == 2)
#expect(abs(b.lfos[0].bindings[0].amount - want) < 1e-12)
#expect(b.lfos[0].bindings[1].amount == 0.2)          // RES is not converted

// Re-saved by this build: carries the marker and does not convert again.
try SessionPersistence.save(patternView: b.patternView, engine: b, to: dir)
let resaved = try SessionPersistence.loadPreset(from: dir)
#expect(resaved.filterCurve == 2)
let c = SequencerEngine()
SessionPersistence.applyLoaded(resaved, to: c, limiterCeiling: nil)
try #require(c.lfos[0].bindings.count == 2)
#expect(abs(c.lfos[0].bindings[0].amount - want) < 1e-12)
#expect(c.lfos[0].bindings[1].amount == 0.2)
```

- [ ] **Step 2: Write `oldFileMasterOffFromJSON`** in `MasterFXStateTests`, `@Test("an old file's JSON without master FX loads the master as all off")`, `throws`: decode `oldFile` with `GroovyPreset.decode(from: Data(oldFile.utf8))`; `try #require(preset.masterFX == nil)`; a fresh `SequencerEngine` whose master FX is set to `filterOn = true` via `setTrackFX(PatternView.masterFXKey, ...)`; `SessionPersistence.applyLoaded(preset, to: target, limiterCeiling: nil)`; `#expect(target.patternView.trackFX(PatternView.masterFXKey) == TrackFXUIState())` (same outcome as `oldFileMasterOff`).

- [ ] **Step 3: Run both suites green**

Run: `swift test --filter FilterParamsTests && swift test --filter MasterFXStateTests`
Expected: all pass, including the two new tests.

- [ ] **Step 4: Prove each new test fails without its migration (by hand, once; not committed)**

a. In `Sources/GroovyBox/Models/SessionPersistence.swift:88` change `if preset.filterCurve == nil {` to `if false, preset.filterCurve == nil {`. Run `swift test --filter FilterParamsTests`. Expected: FAIL in `migrationRunsOnceFromJSON` (and the existing `migrationRunsOnce`), on the FREQ amount expectation. Restore the line.

b. In `Sources/GroovyBox/Sequencer/PatternView.swift:912` change `trackFXUIState[Self.masterFXKey] = preset.masterFX ?? TrackFXUIState()` to `if let m = preset.masterFX { trackFXUIState[Self.masterFXKey] = m }`. Run `swift test --filter MasterFXStateTests`. Expected: FAIL in `oldFileMasterOffFromJSON` (and the existing `oldFileMasterOff`). Restore the line.

c. Run `git diff --stat Sources/`. Expected: empty. Record the two observed failures (test name and failing expectation) for the commit message.

- [ ] **Step 5: docs/testing.md** -- `FilterParamsTests` row: after "FREQ binding conversion and `filterCurve` marker" add "(also from a literal pre-marker JSON session file, `migrationRunsOnceFromJSON`)". `MasterFXStateTests` row: after "old file loads the master off" add "(also from a literal pre-`masterFX` JSON preset, `oldFileMasterOffFromJSON`)".

- [ ] **Step 6: Full suite**

Run: `swift test`
Expected: all tests pass (about 10 s).

- [ ] **Step 7: Commit** (message body names the hand check from Step 4)

First run `git diff --stat Sources/`. Expected: empty (the Step 4 edits are restored). Then:

```bash
git add Tests/GroovyBoxTests/FilterParamsTests.swift Tests/GroovyBoxTests/MasterFXStateTests.swift docs/testing.md
git commit -m "test: old-file JSON cases for filterCurve and masterFX" -m "Checked by hand: with the filterCurve == nil conversion disabled, migrationRunsOnceFromJSON fails (<expectation>); with the masterFX ?? default removed, oldFileMasterOffFromJSON fails (<expectation>). Both restored."
```
