# Code-Audit Clean-up -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** the five behaviour-neutral clean-ups of section C (dead helpers, one `FXState` copy body, one step-length formula in tests, faster `smoothingWired` tests, the filter's `tan(exp(logHz))` computed once per block without a FREQ ramp), guarded by renders that stay bit-identical to the base commit.

**Architecture:** Task 1 adds a permanent bit-identity guard (`CleanupRenderIdentityTests`) and records its checksums on the base commit before anything else changes. Tasks 2-6 each do one clean-up and re-run the guard. Task 7 updates TODO.md / docs and runs the gate.

**Tech Stack:** Swift 6, Swift Testing, C++20 (`Sources/GroovyDSP`), SwiftPM.

**Spec:** `docs/plans/2026-11-01-small-cleanups-design.md`, section "C. Code clean-up from the audit" and "Constraints (all three)". Sections A and D are done and not part of this plan.

## Global Constraints

- Everything is behaviour-neutral: no change in sound, export output or UI. The guard (Task 1) and the full suite stay green after every task.
- Audio thread: `Filter.cpp` keeps `GDSP_NONBLOCKING` on every function it already has, allocates nothing, and is built with `-ffp-contract=off` (no FMA); `AudioThreadSafetyTests` stay green.
- Commit prefix `refactor:` for every commit (first line under 70 chars). No emojis anywhere. Each commit message ends with the attribution lines the session supplies.
- Docs kept in sync: `docs/testing.md` for new / changed / removed tests, `docs/engines/*` for removed primitives, CLAUDE.md and README.md for the `VDSPBiquad` advice. Ticked historical TODO.md lines stay as written.
- `xcodegen generate` only if a file under `Sources/` is added, removed or renamed (none is planned: every removal is inside a file that keeps other code). If one is, regenerate and commit `GroovyBox.xcodeproj`.
- Work only in the worktree `/Users/grandcru/git/groovy-box-wt/item-audit-cleanup` (branch `item/audit-cleanup`).

## Rulings

- Ruling: the guard is a permanent test, `Tests/GroovyBoxTests/CleanupRenderIdentityTests.swift`, hashing with the existing `FMBitIdentityTests.fnv` (FNV-1a 64 over `Float.bitPattern`) — the repo already guards CPU refactors this way, and reusing the function avoids a second copy — cost if wrong: a later deliberate sound change must re-record four constants (the doc comment says how), same as `FMBitIdentityTests`.
- Ruling: checksums are captured by writing the test with placeholder `0` constants, running it once on the base commit, and pasting the `got 0x...` values from the failure messages — same procedure as `FMBitIdentityTests` — cost if wrong: none; the run is repeated three times to prove determinism before committing.
- Ruling: determinism: a fresh `SequencerEngine` per render (`ExportTestSupport`), setups from the seeded publisher, and the one LFO in `rateMode = .sync` with shape `.sine` (synced LFOs take their phase from the grid and `OfflineRender` resets them to 0; `.sampleHold` would draw `Float.random`, so it is not used) — cost if wrong: a flaky guard, caught by the three-run check in Task 1.
- Ruling: all renders use `tail: .ringOut`, `dry: false`, 16 steps, one repetition — RING OUT is what the spec names, starts cold (no warm-up pass whose length depends on settling), and ends at -60 dB plus hold — cost if wrong: if the guard suite takes over 3 s, drop to `steps: 8` and re-record (record the choice in the commit).
- Ruling: the steady-FREQ and LFO renders filter two tracks: snare on SVF (model 0, LP, 300 Hz, RES 0.707) and kick on LADDER 24 dB (model 1, slope 1, LP, 800 Hz, RES 12, DRIVE 0.3), so the hoisted `x.g` is exercised through the SVF taps and through the ladder's `halfTan` / `shelfG` / `ladderStep` — cost if wrong: none; more coverage of the one changed value.
- Ruling: dead-helper rule: remove a `Sources/` symbol whose only callers are tests. Tests that test only the removed symbol are deleted; tests that used a dead convenience overload of a live algorithm are retargeted to the live overload (coverage kept). Kept on purpose: deliberate test hooks (`Preferences.makeForTesting`, `MeterUiState.tickForTesting`, `DiffusionReverb.testHook_combModOffsets`, `debugSlews`, the `test*` accessors on `SequencerEngine`), the C API's debug / test entry points (`gdsp_debug_*`, `gdsp_*_counter_*`, `gdsp_render_hit`, `gdsp_slot_*`, `gdsp_abi_version`, `gdsp_active_voices`, `gdsp_calibrate_seeded`) and protocol requirements (`makeNSView` / `updateNSView`) — they are test surface or required by a protocol, not leftovers — cost if wrong: a few test-only entry points stay; a later sweep can take them.
- Ruling: `PatternView.setVelocity` stays although only tests call it — it is the only undo-recording way to put non-default velocities into a pattern, and five tests (`PatternUndoTests`, `RandomiseIntegrationTests`, `PatternViewBrushTests` x2) use it as a fixture to prove velocities travel with edits; removing it would make them write `pending` directly and test less — cost if wrong: one unused 8-line method until a velocity editor exists or a later sweep removes it. Named in the commit as kept.
- Ruling: the shared FX copy is `mutating func applyControls(from state: FXState)` on `FXState` in `Sequencer/FXState.swift`, called as `trackFX[index].applyControls(from: state)` and `masterFX.applyControls(from: state)` — the copy is FXState's own business, an in-place mutation through the array subscript writes the same fields as today and never touches the stutter buffers — cost if wrong: a rename.
- Ruling: `smoothingWired` is sped up by computing the track setup once instead of per render: measured on the base commit, `StreamedEngines.setup` (calibration) is ~77 ms per call and FM4Op's test made 46 of them (3.56 s of its 3.76 s); the renders themselves take ~10 ms per slot. `StreamedSmoothing` gains a setup-taking overload, and tests whose params do not depend on the slot compute the setup once per test. Renders and assertions are unchanged (the same setup goes into the same render) — cost if wrong: none for correctness; if a test still exceeds the target, concurrency is the fallback (not planned).
- Ruling: item 5 hoists only `tan(piOverOs * exp(double(c.logHz)))`, not the values derived from `x.g` (`halfTan`, `shelfG`, `clipG`, `diodeG`) — the spec names that one value, and a minimal diff keeps the bit-identity argument a one-liner — cost if wrong: some CPU left on the table for a later item.
- Ruling: the release bench (`GROOVY_BENCH=1 ...`) runs before and after Task 6, comparing the mean of the filter cases — Task 6 changes `Sources/GroovyDSP`, which the gate requires benching — cost if wrong: none.
- Ruling (plan review 1): "the default pattern" is a fixed hit list (`static func guardPattern() -> SequencerPattern`), used in all four renders. `SequencerPattern()` has every step off, so it would render silence. The app ships no default preset either: `SessionPersistence.restoreOrSeed` loads only a user-picked default preset or the last session, and otherwise keeps the seeded defaults, which are the same blank pattern. Hits on `SequencerPattern()` at 120 BPM, 16 steps: kick 0/4/8/12 (vel 1.0, 0.8, 0.9, 0.7), snare 4/12 (0.9, 1.0), hihat every even step (0.6 / 0.8 alternating), openhat 6/14 (0.7), clap 12 (0.8), bass 0/3/8/11 (1.0, 0.7, 0.9, 0.6) with `notes` "C2" on 0/3 and "G2" on 8/11 (the one note change). Only `steps`, `velocities` and `notes` change; every other field keeps its default. The doc comment says the hit list is used because there is no default preset. Cost if wrong: if a shipped default preset is added later, the guard still pins this list, which is fine for a refactor guard.
- Ruling (plan review 2): before each hash comparison, the test asserts the render is not silent: peak |sample| > 1e-3 over the whole mix (`defaultMix`, `steadyFilter`, `lfoFilter`) and over each stem (`defaultStems`, which includes the filtered snare and kick). An all-zero render would otherwise lock in a meaningless hash. Cost if wrong: none.
- Ruling (plan review 3): the dead-helper scan in Task 2 also covers `static let` / `static var` (base result: only the `MeterState.*Index` layout constants, which are kept as named meter-array slots the tests index with, and the `defaultValue` `EnvironmentKey` / `PreferenceKey` requirements). Extension members are already in the scan because it matches indented `func` at any depth. `init` overloads are not scanned (all overloads share one name, so the grep cannot separate them), and the commit message says so: "removed every test-only func / type / static found by name; inits not scanned". Cost if wrong: a test-only `init` overload survives.
- Ruling (plan review 4): `gSteady` is `const double gSteady = freqRamps ? 0.0 : std::tan(piOverOs * std::exp(double(c.logHz)));`. It is `double`, the type of `x.g` and `piOverOs`, and a ramping block does not pay for an unused `tan`. Cost if wrong: none.

## Review Focus

1. A guard that is not deterministic (a free LFO phase, a `Float.random` sample-and-hold, a lazily seeded RNG) passes on record and flakes later: Task 1 runs it three times before committing.
2. A guard that does not exercise the changed path proves nothing: Task 6 mutates the hoisted branch and the ramping branch once each by hand and checks the guard goes red (then reverts).
3. A `dLog` of `-0.0f` or a block where `t.logHz - c.logHz` underflows to 0 while the two differ: the hoist must still match. Covered by the argument in Task 6 (the per-frame value is then computed from the same unchanged `c.logHz`), and by computing `gSteady` from `c.logHz` at the block start, not from `t.logHz`.
4. Stutter reset on a length change (master and track): `applyControls` must reset `stutterCaptured`, `stutterCaptureCount`, `stutterPos` only when `stutterLen` changes, and never touch `stutterBufferL/R`, `crushHoldL/R`, `crushCounter`: Task 3's test pins each.
5. A removed overload still referenced from a doc snippet or `CONTRIBUTING.md`: Task 2 greps every `.md` outside `docs/plans/` for each removed name.

---

### Task 1: Bit-identity guard, recorded on the base commit

**Files:**
- Create: `Tests/GroovyBoxTests/CleanupRenderIdentityTests.swift`
- Modify: `docs/testing.md` (one row in the suite table, near `FMBitIdentityTests` / `FilterIntegrationTests`)

**Interfaces:**
- Consumes: `ExportTestSupport.render(pattern:trackIndices:steps:repetitions:setups:lfos:dry:tail:output:configure:) -> [StereoBuffer]` (`Support/ExportTestSupport.swift`); `FMBitIdentityTests.fnv(_ x: [Float]) -> UInt64`; `engine.patternView.trackFX(_:)` / `setTrackFX(_:_:)` (as `FilterIntegrationTests.exportHF` does); `LFO`, `LFOBinding(target:amount:)`, `LFOTarget(trackIndex:kind:)` with `kind: .filterFreq`.
- Produces: `@Suite("Cleanup render identity") @MainActor struct CleanupRenderIdentityTests` with tests `defaultMix`, `defaultStems`, `steadyFilter`, `lfoFilter`; later tasks only run it.

- [ ] **Step 1: Write the test with placeholder constants**

Doc comment: what it guards (section C of the small-cleanups design), that the constants were recorded on the base commit `e0da6d7`, and that a deliberate sound change re-records them (run the suite, copy the printed hashes; libm / OS updates can also move them), as in `FMBitIdentityTests`.

Helpers:
- `static func hash(_ buffers: [StereoBuffer]) -> UInt64` = `FMBitIdentityTests.fnv(buffers.flatMap { $0.left + $0.right })` (buffer order as returned).
- `static func check(_ name: String, _ buffers: [StereoBuffer], _ expected: UInt64)` = `#expect(hash == expected, "\(name): got 0x\(String(hash, radix: 16)) (\(total) samples)")`.
- `static func filtered(_ engine: SequencerEngine)`: sets, through `patternView.trackFX` / `setTrackFX`, snare `filterOn = true, filterModel = 0, filterType = 0, filterFreq = 300, filterRes = 0.707` and kick `filterOn = true, filterModel = 1, filterSlope = 1, filterType = 0, filterFreq = 800, filterRes = 12, filterDrive = 0.3`.

- `static func guardPattern() -> SequencerPattern`: the fixed hit list of Ruling (plan review 1). The doc comment says why: `SequencerPattern()` is blank and the app ships no default preset.
- `static func expectAudible(_ name: String, _ buffers: [StereoBuffer])`: for each buffer, `#expect(peak > 1e-3, "\(name) \(buffer.name) is silent")`, where peak is the max |sample| over left and right. Called before `check` in every test.

Tests (pattern is `Self.guardPattern()` in all four; `trackIndices: Array(pattern.tracks.indices)`; `dry: false, tail: .ringOut`; steps 16):

```swift
@Test func defaultMix()    // output: .mix,   no configure          -> check("default mix",   ..., 0)
@Test func defaultStems()  // output: .stems, no configure          -> check("default stems", ..., 0)
@Test func steadyFilter()  // output: .mix,   configure: filtered   -> check("steady filter", ..., 0)
@Test func lfoFilter()     // output: .mix,   configure: filtered,
                           // lfos: [lfo] where lfo = LFO(enabled: true, rateHz: 1, shape: .sine),
                           // lfo.rateMode = .sync, lfo.division = .quarter,
                           // lfo.bindings = [snare .filterFreq amount 0.5, kick .filterFreq amount 0.5]
                           //                                   -> check("lfo filter", ..., 0)
```

Track indices from `pattern.trackIndex(for: "snare")` / `"kick"` with `try #require`.

- [ ] **Step 2: Run on the base commit and capture**

Run: `swift test --filter CleanupRenderIdentityTests 2>&1 | grep "got 0x"`
Expected: four failures, each printing `got 0x<hash>`. Paste each hash into its test as `0x....` (underscore-grouped like `FMBitIdentityTests`).

- [ ] **Step 3: Prove determinism**

Run `swift test --filter CleanupRenderIdentityTests` three times.
Expected: PASS all three. A failure on a re-run means a render is not deterministic: find the source (check Review Focus 1) and fix the test setup, never the product. Note the suite time from the output; if over 3 s, apply the `steps: 8` ruling and re-record.

- [ ] **Step 4: Full suite**

Run: `swift test`
Expected: all pass; note the test count.

- [ ] **Step 5: Docs and commit**

Add a `CleanupRenderIdentityTests` row to `docs/testing.md`: "Export bit identity | a fixed hit list on every track (no shipped default preset exists), exported as RING OUT mix and stems, each checked non-silent, the track filter at a steady FREQ (SVF and LADDER), and with a synced FREQ LFO, hashed against constants recorded before the section C clean-up".

```bash
git add Tests/GroovyBoxTests/CleanupRenderIdentityTests.swift docs/testing.md
git commit -m "refactor: bit-identity guard for the audit clean-up"
```

### Task 2: Remove dead helpers (item 1)

**Files:**
- Modify: `Sources/GroovyBox/DSP/DSPFilters.swift` (remove `BiquadFilter.FilterType`, the whole `VDSPBiquad` class and its MARK, ~lines 5-9 and 139-247)
- Modify: `Sources/GroovyBox/DSP/DSPUtils.swift` (remove `mixArrays`, `addInPlace`, `ramp(from:to:count:)`, `ramp(into:from:to:count:)`; `normalize` stays)
- Modify: `Sources/GroovyBox/DSP/DSPSaturation.swift` (remove `softClip(_:ceiling:)`)
- Modify: `Sources/GroovyBox/DSP/DSPEnvelope.swift` (remove `expDecayEnvelope(sampleCount:decay:sampleRate:)`; the `into:` variant stays)
- Modify: `Sources/GroovyBox/DSP/DSPNoise.swift` (remove `whiteNoise(sampleCount:)`, `whiteNoise(into:count:)`, `pinkNoise(sampleCount:)`, and the three generic `using:` variants; keep `pinkNoise(into:count:)` (WaveguideEngine) and all four `VoiceRng` variants)
- Modify: `Sources/GroovyBox/DSP/DSPKarplus.swift` (remove the non-`rng` `karplusStrong` overload, lines 3-10)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (remove `togglePhaseSource`, ~769)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (remove `toggleStep(track:step:)`, ~380)
- Modify: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (remove `bypassedFXState()`, ~100-108)
- Modify tests: `DSPTests.swift`, `SplitMix64Tests.swift`, `PatternUndoTests.swift`, `FXBypassTests.swift`, `MasterFXStateTests.swift`
- Modify docs: `CLAUDE.md`, `README.md`, `docs/engines/MASTER_BUS_EFFECTS.md`, `docs/engines/SYNTH_ENGINES.md`, `docs/testing.md`

**Interfaces:** none produced. Live replacements the tests switch to: `expDecayEnvelope(into:count:decay:sampleRate:)`, `pinkNoise(into:count:)`, `whiteNoise(sampleCount:rng:)`, `karplusStrong(frequency:sampleCount:sampleRate:feedback:brightness:loopDrive:rng:)` with `var rng = VoiceRng(seed: 1)`, `PatternView.toggleCell(track:step:)`, `TrackFXUIState.toFXState().bypassed()`.

Removal list (each confirmed on the base commit by grep: no caller in `Sources/` outside its own file's other dead helpers):

| Symbol | Test callers | Test action |
|---|---|---|
| `VDSPBiquad` | DSPTests `vdspBiquadLowpass`, `vdspBiquadHighpass`, `vdspBiquadStateful` | delete the three tests |
| `BiquadFilter.FilterType` | none | -- |
| `mixArrays` | none | -- |
| `ramp(from:to:count:)`, `ramp(into:...)` | none | -- |
| `addInPlace` | DSPTests `addInPlaceAB` | delete |
| `softClip` | DSPTests `softClipAB` | delete (the live master soft clip is `vvtanhf` in `SequencerCallback.swift` ~508) |
| `expDecayEnvelope(sampleCount:...)` | DSPTests `expEnvelope` | retarget to the `into:` variant, same assertions |
| `pinkNoise(sampleCount:)` | DSPTests `pinkNoiseLength` | retarget to `pinkNoise(into:count:)` |
| `whiteNoise(sampleCount:)`, `whiteNoise(into:count:)` | DSPTests `whiteNoiseLength` | retarget to `whiteNoise(sampleCount:rng:)` |
| generic `whiteNoise`/`pinkNoise(... using:)` | SplitMix64Tests `seededWhiteNoiseDeterministic`, `seededPinkNoiseDeterministic` | delete (they test only the removed functions; SplitMix64's own determinism tests stay) |
| `karplusStrong` without `rng` | DSPTests `karplusStrongOutput`, `karplusStrongSubBass` | retarget to the `rng:` overload |
| `PatternView.togglePhaseSource` | PatternUndoTests `phaseSource` | retarget: `pv.toggleCell(track: "hihat", step: 5)` (the live phase-source path, `applyBrush` ~436); expect `undoName == "Toggle Step"`; rename the test title to "toggling a Phase source step undoes" |
| `SequencerEngine.toggleStep` | FXBypassTests ~314 | `engine.patternView.toggleCell(track:step:)` (the removed body) |
| `TrackFXUIState.bypassedFXState()` | MasterFXStateTests ~64, ~84 | `.toFXState().bypassed()` (the removed body) |

- [ ] **Step 1: Re-run the scan, so the list is complete**

```bash
S=Sources/GroovyBox
grep -rhoE "^\s*((private|fileprivate|internal|public|static|final|mutating|override|nonisolated) )*(func|struct|class|enum) [A-Za-z_][A-Za-z0-9_]*" $S \
  | awk '{print $NF}' | sort | uniq -c | while read d n; do
    T=$(grep -rwo "$n" $S | wc -l); [ "$T" -le "$d" ] && echo "$n src=$T tests=$(grep -rwo "$n" Tests | wc -l)"; done
```
Then the same loop over `grep -rhoE "^\s*((private|fileprivate|internal|public|nonisolated) )*static (let|var) [A-Za-z_][A-Za-z0-9_]*" $S` (base: `MeterState.kickIndex ... bassIndex` and `defaultValue` only, all kept per Ruling (plan review 3)). `init` overloads are not scanned; the commit message says so.
Expected (func / type scan): the base commit printed `addInPlace, bypassedFXState, FilterType, makeForTesting, makeNSView, mixArrays, setVelocity, softClip, testHook_combModOffsets, tickForTesting, togglePhaseSource, toggleStep, updateBandpass/Highpass/Lowpass (VDSPBiquad), updateNSView`. Overloads hide from this scan; the table above already covers the overloads found by label-specific greps. Anything new the scan shows gets the dead-helper ruling and is named in the commit.

- [ ] **Step 2: Remove the symbols and adjust the tests per the table**

- [ ] **Step 3: Build and test**

Run: `swift build 2>&1 | grep -E "error|warning: .*(DSP|PatternView|SequencerEngine|TrackFXUIState)"` then `swift test`
Expected: no errors, no new warnings; all pass, including `CleanupRenderIdentityTests`.

- [ ] **Step 4: Docs**

- `CLAUDE.md` line 87 ("DSP primitives are shared ..."): replace with: "DSP primitives for the Swift reference engines and the Swift FX are shared in `Sources/GroovyBox/DSP/`. Prefer the `inout` variants (e.g. `expDecayEnvelope(into:)`, `pinkNoise(into:)`, `BiquadFilter.processInPlace`) to avoid allocations; `BiquadFilter.updateCoefficients(from:)` changes coefficients without resetting state. The track and master filter runs in C++ (`Sources/GroovyDSP/Filter.cpp`, wrapped by `Sequencer/FilterBank.swift`), which ramps its coefficients per sample, so a live knob drag does not crackle."
- `README.md` ~39: replace the `VDSPBiquad` bullet with "**Filter bank in C++** -- the track and master filter run in the GroovyDSP filter bank (`FilterBank`), with per-sample coefficient ramps for crackle-free sweeps". ~147-148: replace the `VDSPBiquad` sentence with "The track and master filter run in the C++ filter bank (`FilterBank`), which ramps its coefficients for crackle-free sweeps during live knob changes." ~256: `# BiquadFilter (+ highpassDouble)`. ~261: `# Normalize`.
- `docs/engines/MASTER_BUS_EFFECTS.md` 29-39 (primitives list): drop the `VDSPBiquad`, `softClip`, `mixArrays`, `addInPlace`, `ramp` lines; `pinkNoise(into:count:)` and the `VoiceRng` forms instead of `pinkNoise(sampleCount:)`; `whiteNoise(into:count:rng:)` / `whiteNoise(sampleCount:rng:)`; `expDecayEnvelope(into:count:decay:sampleRate:)`; add `BiquadFilter.processInPlace(_:count:)` and `updateCoefficients(from:)`. Line 220 (tape step 7) and 267: the tape has no clip stage (checked: `TapeMachine.swift` calls no clipper); say the master's final soft clip (`vvtanhf` at `Const.softClipCeiling`, `SequencerCallback.swift`) is the ceiling guard. Line 256: "matches the pattern already used in `VDSPBiquad`" becomes "preserves the filter state across the change".
- `docs/engines/SYNTH_ENGINES.md` 610-617 (primitives table): drop the `softClip` and `addInPlace` rows; `expDecayEnvelope` row reads `expDecayEnvelope(into:)`.
- `docs/testing.md` row `DSPTests` (~104): drop "ramp"; note the removed / retargeted tests where the table lists them (`SplitMix64Tests` noise determinism, `PatternUndoTests` phase source).
- Grep: `grep -rn 'VDSPBiquad\|mixArrays\|addInPlace\|softClip(\|ramp(from\|togglePhaseSource\|bypassedFXState' --include='*.md' . | grep -v docs/plans/ | grep -v '^./TODO.md'` prints nothing except ticked historical TODO lines (left alone).

- [ ] **Step 5: Commit**

Message names every removal and the kept `setVelocity` (with the reason).

```bash
git add -A Sources Tests CLAUDE.md README.md docs/engines docs/testing.md
git commit -m "refactor: remove test-only DSP and model helpers"
```

### Task 3: One body for `setTrackFX` / `setMasterFX` (item 2)

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift` (add `applyControls`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (~560-584 `setTrackFX`, ~657-677 `setMasterFX`)
- Test: `Tests/GroovyBoxTests/FXTests.swift`

**Interfaces:**
- Produces: `extension FXState { mutating func applyControls(from state: FXState) }` — copies `filterOn, filterType, filterFreq, filterRes, filterDrive, filterModel, filterSlope, filterBass, filterVoice, crushOn, crushRate, crushBits`; if `state.stutterLen != stutterLen` sets `stutterCaptured = false, stutterCaptureCount = 0, stutterPos = 0`; then copies `stutterOn, stutterLen`. Doc comment carries the existing "clear the capture count only; never reassign the buffer array from the UI thread" note.

- [ ] **Step 1: Write the failing tests** in `FXTests`:

```swift
@Test("applyControls copies the controls and keeps the audio-thread state")
func applyControlsCopies() {
    var dst = FXState()
    dst.crushHoldL = 0.25; dst.crushHoldR = -0.5; dst.crushCounter = 3
    dst.stutterCaptured = true; dst.stutterCaptureCount = 77; dst.stutterPos = 5
    dst.stutterBufferL[0] = 0.5
    var src = FXState()
    src.filterOn = true; src.filterType = 2; src.filterFreq = 440; src.filterRes = 9
    src.filterDrive = 0.4; src.filterModel = 2; src.filterSlope = 1; src.filterBass = 0.3
    src.filterVoice = 1; src.crushOn = true; src.crushRate = 4; src.crushBits = 6
    src.stutterOn = true   // same stutterLen (4)
    src.crushHoldL = 9; src.stutterCaptureCount = 1; src.stutterBufferL[0] = 9
    dst.applyControls(from: src)
    // every control equals src's; crushHoldL/R, crushCounter, stutterCaptured,
    // stutterCaptureCount, stutterPos and stutterBufferL[0] keep dst's values.
}

@Test("applyControls resets the stutter capture only on a length change")
func applyControlsStutterReset() {
    // dst captured (true / 77 / 5); src.stutterLen = 8 -> captured false, count 0, pos 0,
    // stutterLen 8, stutterBufferL[0] unchanged.
}
```

- [ ] **Step 2: Run** `swift test --filter FXTests` — expected: build error, `applyControls` not defined.
- [ ] **Step 3: Implement** `applyControls(from:)` in `FXState.swift`; replace the two bodies with `trackFX[index].applyControls(from: state)` and `masterFX.applyControls(from: state)` (guards, gating and doc comments stay).
- [ ] **Step 4: Run** `swift test --filter "FXTests|FXBypassTests|MasterFXStateTests|CleanupRenderIdentityTests|AudioThreadSafetyTests"` — expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "refactor: share the FXState copy of setTrackFX and setMasterFX"`

### Task 4: One step-length formula in tests (item 3)

**Files:**
- Modify: `Tests/GroovyBoxTests/AudioExporterTests.swift` (~17, ~199, ~244), `Tests/GroovyBoxTests/StreamedEngineExportTests.swift` (~90), `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift` (~432-436)

**Interfaces:** consumes `SequencerPosition.stepSamples(bpm: Double) -> Int` (`Sequencer/SequencerPattern.swift:164`).

- [ ] **Step 1:** Replace each `Int(round(Double(Const.sampleRate) * 60.0 / <bpm> / 4.0))` with `SequencerPosition.stepSamples(bpm: <bpm>)` (the two at ~199 / ~244 with `bpm: 120`). In `AudioThreadSafetyTests`, delete the rig's private `static func stepSamples(bpm:)` and make `var stepSamples` read `SequencerPosition.stepSamples(bpm: engine.renderedPatternForTesting.bpm)`; the call sites `rig.stepSamples` stay.
- [ ] **Step 2: Verify** `grep -rn "60.0 / .* / 4.0" Tests/GroovyBoxTests` prints nothing; `swift test --filter "AudioExporterTests|StreamedEngineExportTests|AudioThreadSafetyTests"` passes.
- [ ] **Step 3: Commit** `git commit -m "refactor: tests use SequencerPosition.stepSamples"`

### Task 5: Faster `smoothingWired` tests (item 4)

**Files:**
- Modify: `Tests/GroovyBoxTests/Support/StreamedSweep.swift` (`StreamedSmoothing`)
- Modify: `FM4StreamTests.swift`, `KarplusStreamTests.swift`, `ModalStreamTests.swift`, `QuindarStreamTests.swift`, `ScannedStreamTests.swift`, `StreamedKitTests.swift` (~284)

**Interfaces (all in `enum StreamedSmoothing`):**
- `static func setup(_ e: any SynthEngine, params: [String: Double]? = nil) -> GDSPTrackSetup` — exactly the `StreamedEngines.setup(engine: e, params: params ?? e.defaultParams, drift: 0, trackName: "kick")` call `render` makes today.
- `static func difference(_ e: any SynthEngine, slot: Int, note: Int32 = -1, setup: GDSPTrackSetup) -> (before: Float, after: Float)` — today's body, both renders from `setup`.
- `static func difference(_ e: any SynthEngine, slot: Int, note: Int32 = -1, params: [String: Double]? = nil)` — unchanged signature; calls `setup` once and forwards (halves the cost for every caller).
- `static func render(_ e: any SynthEngine, slot: Int, note: Int32, smooth: Bool, setup: GDSPTrackSetup) -> [Float]` — today's body with `var s = setup`.
- `static func render(_ e: any SynthEngine, slot: Int, note: Int32, smooth: Bool, params: [String: Double]? = nil) -> [Float]` — unchanged signature (used by `FMBitIdentityTests` ~73), forwards.

- [ ] **Step 1: Measure before** — `swift test --filter "FM4StreamTests/smoothingWired"`; base commit measured 3.757 s alone (3.88 s in the FM4 suite; the spec's 6.5 s was under full-suite load). Also note the times of `swift test --filter smoothingWired` and of `StreamedKitTests` for the commit message.
- [ ] **Step 2: Implement the overloads.**
- [ ] **Step 3: Hoist** in the tests whose params do not depend on the slot: `let s = StreamedSmoothing.setup(Self.engine)` (Quindar / Scanned: `params: Self.engine.defaultParams`) above the loop, then `StreamedSmoothing.difference(Self.engine, slot: slot, note: <as today>, setup: s)`. In `StreamedKitTests` (~284): one `let base = StreamedSmoothing.setup(e)` per engine, used when `Self.smoothingParams[name]?[key]` is nil, the `params:` overload otherwise. FM2, PhaseDist, Pulsar, Stochastic, VOSIM vary params per slot and keep their call (they get the halving). Every `#expect` stays as it is.
- [ ] **Step 4: Run** `swift test --filter "smoothingWired|StreamedKitTests|FMBitIdentityTests"` — expected PASS (`FMBitIdentityTests` proves `render` output is unchanged). Then `swift test --filter "FM4StreamTests/smoothingWired"` — expected well under 2 s (estimate ~0.3 s).
- [ ] **Step 5: Commit** with before / after times in the body: `git commit -m "refactor: smoothing tests calibrate each setup once"`

### Task 6: Filter coefficient without a FREQ ramp (item 5)

**Files:**
- Modify: `Sources/GroovyDSP/Filter.cpp` (`gdsp_filter_process`, ~509 `dLog`, ~561 `piOverOs`, ~597-601 the per-frame `x.g`)

- [ ] **Step 1: Bench before** — `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`; save the table (mean, p99) to the scratchpad. The filter cases are "Waveguide all filters", "Waveguide all ladders", "Waveguide all screams" (and their switching / top variants).
- [ ] **Step 2: Change.** After `piOverOs` is defined, before the chunk loop:

```cpp
// FREQ steady over the block (zero ramp step): c.logHz does not change
// below, so the prewarped coefficient is the same every frame.
const bool freqRamps = dLog != 0.0f;
const double gSteady = freqRamps ? 0.0 : std::tan(piOverOs * std::exp(double(c.logHz)));
```
and per frame: `x.g = freqRamps ? std::tan(piOverOs * std::exp(double(c.logHz))) : gSteady;` (the `c.logHz += dLog;` line and `c.gLast = x.g;` stay). No new function, so no new `GDSP_NONBLOCKING` marker; no allocation.

Why bit-identical: when `dLog` is `+0.0f` or `-0.0f`, `c.logHz += dLog` leaves `c.logHz` at the value it had at block start (x + 0 = x for every x except -0, which becomes +0, and `exp(±0)` is the same 1.0), so every frame would compute `tan(piOverOs * exp(double(c.logHz)))` from the same double with the same operations; `-ffp-contract=off` keeps the hoisted and inline expressions identically rounded. `gSteady` uses `c.logHz` at the block start, not `t.logHz`, so a block whose difference underflows to a zero step still matches. A NaN `dLog` compares unequal to 0 and takes the per-frame path, as today.

- [ ] **Step 3: Guard** — `swift test --filter "CleanupRenderIdentityTests|LadderFilterTests|ScreamFilterTests|FilterIntegrationTests|FilterHandoverSweepTests"`; expected PASS.
- [ ] **Step 4: Prove the guard sees both paths (by hand, then revert).** (a) Temporarily `: gSteady * 1.0000001` → `steadyFilter` must fail. (b) Temporarily multiply the ramping branch by `1.0000001` → `lfoFilter` must fail. Revert both; `git diff Sources/GroovyDSP/Filter.cpp` shows only Step 2's change. Note the outcome in the commit.
- [ ] **Step 5: Audio safety** — `swift test --filter AudioThreadSafetyTests` passes on its own.
- [ ] **Step 6: Bench after** — same command; compare the filter cases' mean with Step 1. Expected equal or lower; a mean more than 5 % worse on any filter case that repeats on a second run is investigated before committing. Both tables' filter-case means go in the commit body.
- [ ] **Step 7: Commit** `git commit -m "refactor: filter computes a steady FREQ coefficient once per block"`

### Task 7: Docs, TODO and the gate

**Files:**
- Modify: `TODO.md` (Loop queue line 9 only: on the base commit no "Cleanup pass from the code audit" backlog line remains, `grep -in "cleanup pass\|code audit" TODO.md` finds none; if one has appeared, tick it too)
- Modify: `docs/engines/FILTERS.md` ~946 (where `hz = exp(logHz)` is "the ramped FREQ the tick's g uses"): add one sentence that `g` is computed once per block when the block's FREQ step is 0 (bit-identical).
- Modify: `docs/testing.md` (`Support/StreamedSweep` row ~182: mention `StreamedSmoothing.setup` and the setup-taking overloads)

- [ ] **Step 1:** Update the files above. Tick the Loop queue line with `(2026-11-01; plan docs/plans/2026-11-01-audit-cleanup-plan.md)` as the A / D lines do.
- [ ] **Step 2: Gate** — run the `groovy-verify` skill against `BASE = e0da6d7`: `swift build`, `swift test` (count), `AudioThreadSafetyTests` alone, Xcode sync (`git diff --name-status e0da6d7...HEAD -- Sources` shows only `M` lines, so no regeneration; otherwise `xcodegen generate` and commit), emoji scan, bench (done in Task 6). Expected: `VERIFY: GREEN`.
- [ ] **Step 3: Commit** `git commit -m "refactor: docs and TODO for the audit clean-up"`
