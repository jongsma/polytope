# Track Length, Pages and Follow Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (chosen) to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Every track gets its own length (1-64) and a keep-running / reset-at-master choice; the grid pages through up to 64 steps with FOLLOW; export picks Longest track or Full cycle.

**Architecture:** Per-step arrays become fixed `Const.maxSteps` (64) storage per track, with a `length` field marking how much of it plays, so shortening hides steps and lengthening brings them back. The callback derives every step from one master clock (`position.stepsElapsed`): the master step is `stepsElapsed % masterLength` (groove follows it, as today), a keep-running track plays `stepsElapsed % length`, a resetting track plays `masterStep % length`. Old files decode with every track at the file's `stepCount`; export length is a pure helper (`ExportLength`) shared by audio and MIDI.

**Tech Stack:** Swift 6, SwiftUI `@Observable`, Swift Testing, the existing `PatternHandoff` publish, the GroovyDSP voice pool (no C++ change).

**Spec:** `docs/plans/2026-11-01-track-length-pages-design.md` (binding; read "Claude's calls", "Left to the builder", "Done when", anti-goals).

## Questions for the user

None. Every open point is settled by a ruling below.

## Global Constraints

- Track length is any whole number 1...64 (`Const.maxSteps`); master length = the longest track's length.
- Page size 16; page buttons 1-16, 17-32, 33-48, 49-64; only as many as the master length needs; hidden (with FOLLOW) when every track is 16 or shorter.
- An existing session or preset opens and plays exactly as before (16-step stays 16 on every track; 32-step opens with every track at 32). Exception: Ruling R6.
- With every track at 16 the app looks and behaves as today: no page buttons, no stripes.
- No allocation, locks or observation on the audio thread; a length change reaches the callback through the existing `PatternView.publish()`; new multi-setter paths are wrapped in `batch` / `edit`.
- Groove and synced LFOs follow the master clock, never a track's length (Gotcha: tempo-synced things derive from the step grid).
- Full cycle = lcm(master length, lengths of the keep-running tracks); unavailable when `stepSamples(bpm) * cycle * repetitions > 600 s * Const.sampleRate`.
- Preferences "Default track length" offers 16, 32, 64; default 16; applies only to new and cleared tracks. Stored under the existing `defaultStepCount` key.
- User-facing copy says "Polytope"; no emojis; `GroovyTheme.mono()` / `.mono(...)` fonts; new views use `@Environment(\.theme)`; text on bright track-colour fills is `.black`.
- New source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj` with the task.
- Commit prefixes: `feat:` for feature tasks, `test:` for test-only tasks; first line under 70 chars; end with the session's attribution lines.

## Rulings

- **R1 Storage.** Ruling: `steps`, `velocities`, `notes`, `manualSteps` (and `stemA` / `stemB` when present) are always `Const.maxSteps` long; `TrackState.length` says how many play — keeps "shortening keeps the steps" free and the callback's index always in bounds — cost if wrong: 64-entry arrays in saved files (a few hundred bytes each).
- **R2 Master clock.** Ruling: at every step boundary `position.step = position.stepsElapsed % masterLength` (replacing the wrapping increment and the `%=` after a swap); keep-running track step = `stepsElapsed % length`, reset track step = `masterStep % length` — one counter, no per-track state, and the master track's playhead always equals the master step even after a mid-play length change — cost if wrong: a length change while playing jumps a track to `elapsed % newLength` instead of continuing from where it was.
- **R3 `stepCount` goes away.** Ruling: `SequencerPattern.stepCount` and `setStepCount` are removed; `masterLength` is a computed property (index loop over tracks, allocation-free) — forces every old call site to choose master or track length — cost if wrong: a wider diff in Task 2.
- **R4 Rotation within the length.** Ruling: generated rows, stems and SHIFT rotate the first `length` entries only and leave entries past the length untouched (generated rows: `false`) — cost if wrong: hidden Manual steps would move with a shift.
- **R5 Old-file generator rule.** Ruling: on a file without per-track lengths, a track whose mode has its own step count (`RhythmMode.ownLength`: Euclidean `n`, Polyrhythm `max(n1, n2)`) different from the file's `stepCount` opens as Manual with its saved `steps` (offset 0, `manualSteps = steps`); every other generator keeps its mode and its saved steps (load never regenerates) and is fitted to the track length on its next regenerate — the spec names exactly these two; others have no STEPS knob, so nothing on screen contradicts LENGTH — cost if wrong: an old Aksak / Drunk / ... track with a stale count regenerates over the full length on its next edit.
- **R6 Groove over 64 steps.** Ruling: `grooveOffsets` always holds `Const.maxSteps` entries filled from the style (`offsets[i % offsets.count]`). Today `loadPreset` sets the groove before resizing to the file's length, and at launch `applyDefaults` seeds 16 steps before the session loads, so every swung 32-step session played steps 17-32 unswung (padding 0.0) on every open. Preferences never offered 32, so only hand-made files are affected; the bug is fixed, not preserved, and the user is told in the batch report (Task 8). The 32-step identity guard therefore uses "Straight" groove; the 16-step guard uses "Swing 65%" — cost if wrong: a hand-made 32-step swung file sounds swung on steps 17-32 where it used not to.
- **R7 Undo / paste unit.** Ruling: `TrackPatternState` gains `length` and `resetAtMaster`, so undo, redo and Copy / Paste Track carry both; `PatternHistoryEntry.stepCount` is removed (lengths now live per track) — the reset choice behaves like length under Clear (spec), so it travels with it, unlike the choke group — cost if wrong: paste also copies the reset choice.
- **R8 Generator sync.** Ruling: `RhythmMode.fitted(to:)` is the one place a generator meets a length: Euclidean `n = L`, `k <= L`; Polyrhythm: the larger of `n1` / `n2` (N1 on a tie, both if equal) becomes `L`, the other is `min(itself, L)`, `k1 <= n1`, `k2 <= n2`; Aksak / Golomb / Drunk / Fibonacci / Cellular `totalSteps = L`; Phase `source` resized to `L` (pad `false`), `offset` wrapped into `0..<L`. Setting Euclid STEPS or Polyrhythm N1 / N2 sets the track length to `ownLength` — cost if wrong: Polyrhythm LENGTH edits reshape N1 / N2 differently than a user expects.
- **R9 Export REPEAT.** Ruling: REPEAT renders one continuous run of `steps * repetitions` (as today), so with Longest track a 7-step keep-running track continues across repeats as it does in playback; Full cycle repeats are identical copies — cost if wrong: Longest-track repeats are not sample copies of each other.
- **R10 Export cut.** Ruling: `OfflineRender.render(steps:)` keeps its signature; when `steps < masterLength` every longer track is clamped to `steps` for that render (the old "cut to steps" rule) — existing callers and tests keep working — cost if wrong: none for the app (it always passes >= master).
- **R11 Full-cycle cap applies to MIDI too.** Ruling: one availability rule for audio and MIDI — cost if wrong: MIDI users cannot export a > 10-minute cycle they could have.
- **R12 Unavailable Full cycle.** Ruling: the LENGTH picker shows "Full cycle (N steps)" disabled with a note "Full cycle is over 10 minutes at this tempo"; if the selection becomes unavailable (REPEAT or tempo raised) it falls back to Longest track — cost if wrong: one silent selection change.
- **R13 Per-row playhead source.** (Superseded in part by plan review 7: only `renderedElapsed` remains.) Ruling: a second heap `GDSPAtomic`, `renderedElapsed`, carries `stepsElapsed` (truncated to Int32) next to `renderedStep`; the 30 Hz poll copies both into `SequencerEngine.currentStep` / `currentStepsElapsed`; rows compute their step with `SequencerPattern.trackStep` from the pending pattern — cost if wrong: a row's playhead may lag one poll after a length edit.
- **R14 Paging state.** Ruling: `GridPaging` (struct: `page`, `follow`) is an observed property on `SequencerEngine`, session-only, not saved; FOLLOW defaults to on — the grid and the PITCH editor share it, and the poll drives Follow — cost if wrong: one default flip.
- **R15 Keyboard cursor.** Ruling: `cursorStep` becomes a column (0...15) on the visible page; absolute step = `page * 16 + column`. Left / Right cross page borders and flip the page (wrapping 0...masterLength-1) unless Follow is on and the transport plays; then the cursor wraps inside the visible page. The column is clamped to the visible column count on the last page. Follow page flips carry the column along — never fights Follow — cost if wrong: during playback with Follow on the cursor cannot leave the playing page.
- **R16 Past-end look.** Ruling: past-end cells are an empty cell with `BypassStripes` (standard weight: 1.5 pt every 6 pt) in `Color.primary` at 0.22 opacity, no balloon, no hover, not hit-testable for the brush — the same pattern; destructive red would read as "bypassed / error" — cost if wrong: a colour constant.
- **R17 TRACK tab.** Ruling: `EditorTab` gains `.track = "TRACK"` (first case); it renders as its own button before PITCH and RHYTHM, the `ForEach` over SOUND / FX skips it; `onAssignStart` maps `.track` to `.sound` (no LFO targets) — cost if wrong: none.
- **R18 LENGTH control.** Ruling: a `KnobView(label: "LENGTH", range: 1...64)` with whole-number writes (`Int(value.rounded())`), its value readout and the knob's existing keyboard entry — matches the algorithm-control knobs (the Stepper attempt was reverted, TODO v0.7) — cost if wrong: swap the control.
- **R19 Clear All.** Ruling: `PatternView.clearAll()` also resets every track's length to `defaultTrackLength` and reset choice to keep running (spec); `clearTrack(_:)` (steps only, unused by the app) clears all 64 steps and keeps length — cost if wrong: none visible.
- **R20 Default length plumbing.** Ruling: `PatternView.defaultTrackLength` (default 16) is seeded by `applyDefaults` and kept current by `ContentView.onChange(of: preferences.defaultStepCount, initial: true)` (as `chokeSameStep` is) — cost if wrong: none.

### Rulings from the plan review

- **Ruling (plan review 1) Mismatched Polyrhythm keeps its stems.** Ruling: the R5 conversion to Manual keeps the loaded `stemA` / `stemB` (built from the saved mode as today: rotated within the old length, padded to 64), because the callback plays stems in any mode (stem A panned `-panSpread`, stem B `+panSpread`, two voices on double hits) and `StreamedSetupPublisher` keys drift on stems; the first edit that writes the row (brush, toggle, fill, shift, `setLength`, clear, mode change) drops them and calls `onDriftInputsChanged`. To survive save and reopen, `TrackPreset` gains `stemA: [Bool]?` / `stemB: [Bool]?`, written only for a Manual track still carrying stems and restored on load — anything else would change an old session's sound (anti-goal) — cost if wrong: a Manual row that plays two panned stems until edited, and two optional fields in the file.
- **Ruling (plan review 2) Groove indexed by time.** Ruling: the callback reads `grooveOffsetSamples[position.stepsElapsed % Const.maxSteps]` (the 64-entry table repeats the 16-step style), not the master step, so swing stays tied to position in time when the master length is not a multiple of 16; 16-, 32- and 64-step sessions are bit-identical (`elapsed % 64` and the old step agree mod 16). This replaces the spec's "indexed by the master step" with the behaviour the spec asks for ("swings by its position in time"). Full cycle adds the groove period 16 to the lcm when any groove offset is non-zero (Straight adds nothing); the design's numbers (2240, 64) are unchanged — cost if wrong: an odd master length's swing pattern does not restart with the master.
- **Ruling (plan review 3) R6 reworded.** See R6; the load-path test is in Task 3 and the user note in Task 8.
- **Ruling (plan review 4) `hiddenStepsSilent` must be able to fail.** Ruling: the kick's only hit is at step 20 and its length is 16, so the assertion is "zero kick triggers over 64 master steps" — cost if wrong: none.
- **Ruling (plan review 5) No warm-up copy in long LOOP exports.** Ruling: `renderLoop` checks `warmed >= cap` right after `restart()`, before building `current`; if so it clears the recordings (keeping capacity) and breaks, so `current` never references `recordedL` while it is cleared and no copy-on-write duplicate is made. The outcome is unchanged (the old code broke on the same condition after the compare), so existing LOOP renders stay bit-identical. Memory: any pass longer than `loopWarmUpCapSeconds` (30 s) warms up once; peak is then one recording of the export, at the 10-minute cap 600 s x 44100 x 4 B x 2 ch = about 212 MB for the mix and about 1.27 GB for six stems, up to double while `buffers()` hands them to the writer. The 10-minute cap stays — cost if wrong: a stems export at the cap still needs over 1 GB.
- **Ruling (plan review 6) Master length stored at publish.** Ruling: `SequencerPattern.publishedMasterLength: Int` (stored, default `Const.steps`) is set to `max(1, masterLength)` in `recomputeGrooveSamples(stepSamples:)`, which both `PatternHandoff.withGroove` and `OfflineRender.render` call; the callback reads only that field and uses `max(1, ...)` before every `%`. The computed `masterLength` stays for the UI — cost if wrong: none.
- **Ruling (plan review 7) One playhead source in the UI.** Ruling: the poll reads only `renderedElapsed`; `currentStepsElapsed` is that value and `currentStep = elapsed >= 0 ? elapsed % max(1, pending.masterLength) : -1`, so the pair cannot tear. `renderedStep` and its atomic are removed. Accepted: for up to one step after a length edit the UI's master length may lead the callback's — cost if wrong: a one-step playhead glitch after a length edit.
- **Ruling (plan review 8) Trigger tap storage.** Ruling: `#if DEBUG` wraps the tap's storage (`UnsafeMutablePointer<GDSPEvent>?`, `tapCount`, `tapCapacity`), `enableTriggerTap`, `drainTriggerTap` and the append in `addTrigger`; the append is guarded by `tapCount < tapCapacity`; no Swift array on the audio side — cost if wrong: none.
- **Ruling (plan review 9) MIDI clamps like audio.** Ruling: `SequencerPattern.clampingLengths(to steps: Int) -> SequencerPattern` (every track length `min(length, steps)`) is used by both `OfflineRender.render` (R10) and `MIDIExporter.generateEvents` when `steps < masterLength` — cost if wrong: none.

## Review Focus

1. **Master length shrinks while playing** (the 64-step track is cut to 16 mid-bar): the callback must neither index past a track's length nor stall; expected: the next boundary plays `stepsElapsed % newLength`. Test in Task 2 (`masterShrinkMidPlay`).
2. **Reset vs keep-running look identical when master is a multiple of the length** (7 in 35): the Done-when case alone cannot tell them apart. Test in Task 2 (`resetDiffersFromKeepRunning`: 7-step track, master 32; at master step 32 the reset track plays its step 0, a keep-running twin plays step 4).
3. **Hidden Manual steps leak into playback or export** (step 20 on, then length cut to 16, master 32 via another track). Expected: never triggered, never in MIDI. Tests in Task 2 (`hiddenStepsSilent`) and Task 5 (`midiSkipsHiddenSteps`).
4. **Edits past a track's end** (brush, click, Return key, PITCH editor on a striped cell). Expected: no change, no undo step. Test in Task 4 (`pastEndCellsInert`).
5. **Length crossing a roll / undo / paste** (Euclid rolled at 16, LENGTH set to 7, then Back; paste a 7-step track onto a 32-step track; undo a length change). Expected: STEPS always equals LENGTH, undo restores length and the hidden steps. Tests in Task 4 (`backResyncsLength`, `pasteCarriesLength`, `undoLengthRestoresHiddenSteps`).

---

### Task 1: Bit-identity guard for old sessions (base commit)

Recorded before any `Sources/` change, like `CleanupRenderIdentityTests`.

**Files:**
- Create: `Tests/GroovyBoxTests/TrackLengthIdentityTests.swift`

**Interfaces:**
- Produces: `TrackLengthIdentityTests.oldSessionJSON(stepCount: Int, groove: String, tracks: [[String: Any]]) -> Data`, `TrackLengthIdentityTests.old16() -> Data`, `TrackLengthIdentityTests.old32() -> Data`, `TrackLengthIdentityTests.loadedPattern(_ json: Data) throws -> SequencerPattern` (decodes with `GroovyPreset.decode(from:)`, loads into a fresh `SequencerEngine().patternView` with `loadPreset`, returns `pending`). Tasks 3 and 4 add assertions against these fixtures.

- [ ] **Step 1: Write the fixtures.** Build the JSON with `JSONSerialization` from dictionary literals holding only the legacy keys (`version`, `bpm`, `groove`, `stepCount`, `tracks`; per track `name`, `steps`, `velocities`, `gain`, `muted`, `soloed`, `notes`, `patternOffset`, `panSpread`, `pan`, `timbreDrift`, `rhythmMode`, `synthParams: [:]`, `engineName: ""`), so later format changes can never leak in. Arrays are exactly `stepCount` long. BPM 120.
  - `old16`: groove "Swing 65%". kick Manual (0, 4, 8, 12; velocities 1.0 / 0.8 / 0.9 / 0.7); snare Phase, `source` 16 entries with 4 and 12 on, `offset 3`, `steps` = `PhaseGenerator(source:offset:).generate()`; hihat Euclidean `k 5 n 16`, `patternOffset 2`, `steps` = `EuclideanGenerator(k: 5, n: 16).generate()` rotated right by 2; openhat Euclidean `k 3 n 7` (mismatched), `steps` = `EuclideanGenerator(k: 3, n: 7).generate()` padded with `false` to 16; clap Polyrhythm `k1 3 n1 8 k2 2 n2 6` (mismatched: max 8 vs 16), `panSpread 0.5`, offset 0, `steps` = its `generateMultiStem().combined` padded to 16 (plan review 1); bass Manual (0, 3, 8, 11), notes C2 / C2 / G2 / G2.
  - `old32`: groove "Straight" (R6). kick Euclidean `k 7 n 32` offset 0, steps = its generate(); snare Manual (4, 12, 20, 28); hihat Manual every even step 0...30, velocities alternating 0.6 / 0.8; openhat Manual (14, 30); clap Manual (28); bass Manual (0, 16, 19, 24), notes C2 / G2 / G2 / C2.
- [ ] **Step 2: Write the tests.** For each fixture and each of `.mix` and `.stems`: `let p = try loadedPattern(json)`; `ExportTestSupport.render(pattern: p, trackIndices: Array(p.tracks.indices), steps: S, dry: false, tail: .ringOut, output:)`; `CleanupRenderIdentityTests.expectAudible`; `CleanupRenderIdentityTests.check(name, buffers, <constant>)`. Four tests: `old16Mix`, `old16Stems`, `old32Mix`, `old32Stems`. Header comment states the base commit hash (`git rev-parse --short HEAD`) and the re-record rule copied from `CleanupRenderIdentityTests`.
- [ ] **Step 3: Record.** Run `swift test --filter TrackLengthIdentityTests` with placeholder constants `0`; copy the printed hashes in; run again. Expected: 4 passed, all audible.
- [ ] **Step 4: Commit** `test: bit-identity guard for old 16- and 32-step sessions`.

### Task 2: Per-track length in the model and the master clock

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (TrackState, SequencerPattern, R1-R3, R6)
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift:350-386` (pass 1)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`renderedElapsed`, `currentStepsElapsed`, poll, `prepareTransport`, stop, `currentEntry` / `apply`, `rollPattern`)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (length API; every `pending.stepCount` site to the track length; `loadPreset` sets every track to the file's `stepCount`)
- Modify: `Sources/GroovyBox/Sequencer/StreamingVoices.swift` (debug trigger tap)
- Modify: `Sources/GroovyBox/Models/TrackPatternState.swift`, `Models/PatternHistory.swift`, `Models/PreferenceSeeding.swift`
- Modify: `Sources/GroovyBox/Export/OfflineRender.swift:123` (R10 via `clampingLengths`), `Export/MIDIExporter.swift:44-60` (per-track step)
- Modify (compile only): `Views/AlgorithmControls/*.swift`, `Views/EditorPanel.swift:561` — `patternView.stepCount` becomes `patternView.length(for: track)`
- Test: Create `Tests/GroovyBoxTests/TrackLengthScheduleTests.swift`; modify `SequencerPatternTests.swift`, `AudioThreadSafetyTests.swift`, and every test that used `stepCount` / `setStepCount` / `PatternHistoryEntry(stepCount:)` (`NewPatternTests`, `PatternUndoTests`, `PatternHistoryTests`, `TrackCopyPasteTests`, `PreferenceSeedingTests`, ...: replace with `masterLength` / `length(for:)` / per-track lengths)

**Interfaces:**
- Produces:
  - `TrackState.length: Int`, `TrackState.resetAtMaster: Bool`; `TrackState.init(name: String, length: Int)` (arrays `Const.maxSteps` long)
  - `SequencerPattern.init(trackLength: Int = Const.steps)`; `var masterLength: Int { get }`; `var publishedMasterLength: Int` (set in `recomputeGrooveSamples`); `func clampingLengths(to steps: Int) -> SequencerPattern`
  - `static func SequencerPattern.trackStep(length: Int, resetAtMaster: Bool, masterStep: Int, stepsElapsed: Int) -> Int` (returns -1 when `masterStep < 0` or `length < 1`; else `(resetAtMaster ? masterStep : stepsElapsed) % length`); instance `func trackStep(_ t: Int, masterStep: Int, stepsElapsed: Int) -> Int`
  - `PatternView`: `var masterLength: Int`, `var defaultTrackLength: Int` (16), `func length(for track: String) -> Int`, `func resetsAtMaster(_ track: String) -> Bool`, `func setLength(_ n: Int, for track: String)` (clamps 1...64; undo "Track Length", `coalesceKey "length-\(track)"`; regenerates a generated track over the new length; Manual keeps its arrays), `func setResetsAtMaster(_ on: Bool, for track: String)` (undo "Track Reset", no coalesce; no-op when unchanged), `func trackStep(_ track: String, masterStep: Int, stepsElapsed: Int) -> Int`
  - `TrackPatternState.length: Int`, `.resetAtMaster: Bool`; `PatternHistoryEntry` without `stepCount`
  - `SequencerEngine.currentStepsElapsed: Int` (-1 when stopped); `currentStep` derived from it (plan review 7)
  - `#if DEBUG` `StreamingVoices.enableTriggerTap(capacity: Int)` (test thread, allocates an `UnsafeMutablePointer<GDSPEvent>` buffer) and `drainTriggerTap() -> [GDSPEvent]` (test thread); `addTrigger` appends when `tapCount < tapCapacity`
- Removed: `SequencerPattern.stepCount`, `setStepCount`, `PatternView.stepCount`, `setStepCount`.

- [ ] **Step 1: Pure tests** in `SequencerPatternTests`: `trackStepKeepRunning` (`length 7, elapsed 23 -> 2`), `trackStepReset` (`length 7, master 32 -> 4`; `master 0 -> 0`), `trackStepStopped` (`masterStep -1 -> -1`), `masterLengthIsLongest` (lengths 7 / 16 / 35 -> 35), `arraysAreMaxSteps` (fresh pattern: every array 64, every length 16), `grooveFillsMaxSteps` (`setGroove("Swing 65%")`: 64 entries, entry 17 == 0.12).
- [ ] **Step 2: Schedule test** `TrackLengthScheduleTests.perTrackSchedule` (Done when 1): `EngineRig` (from `AudioThreadSafetyTests`) at 180 BPM, groove "Straight", every choke group 0; kick length 7, snare 16, hihat 32, bass 35 (keep running), clap 7 with `setResetsAtMaster(true)`; every step `0..<length` on with velocity `Float(s + 1) / 64`. `enableTriggerTap(capacity: 4096)`; render `245 * stepSamples` samples in 512-frame callbacks, draining the tap after each and adding the callback's start sample to each event's offset. Assert: each audible track triggers once per master step `m` in `0..<245` at sample `m * stepSamples`, with own step `Int((velocity * 64).rounded()) - 1 == m % length` for keep-running tracks and `== (m % 35) % 7` for clap, and the clap's own step is 0 at every `m % 35 == 0`.
- [ ] **Step 3: Review Focus tests** in the same file: `resetDiffersFromKeepRunning` (clap 7 reset, kick 7 keep running, hihat 32 as master: at `m = 32` clap plays step 0, kick step 4); `masterShrinkMidPlay` (hihat 64 with every step on; at sample `40 * stepSamples` `setLength(16, for: "hihat")`; following triggers' own steps equal `m % 16`, all < 16); `hiddenStepsSilent` (kick Manual at length 32 whose only hit is step 20, then `setLength(16)`; snare length 32 with hits: zero kick triggers over 64 master steps; plan review 4); `grooveFollowsTime` (master 35, "Swing 65%", kick length 35 with a hit at step 0, hihat length 36 with a hit at step 35: the hit at elapsed 35 lands `Int(0.12 * Double(stepSamples))` samples after `35 * stepSamples`; plan review 2).
- [ ] **Step 4: Run, expect FAIL** (`swift test --filter "TrackLengthScheduleTests|SequencerPatternTests"`): missing members.
- [ ] **Step 5: Implement.** Callback pass 1 per R2: `position.stepsElapsed += 1; position.step = position.stepsElapsed % max(1, slot.pointee.publishedMasterLength)` after the swap check (the swap sets `stepSamples` only; plan review 6); per track `let s = SequencerPattern.trackStep(length:resetAtMaster:masterStep:stepsElapsed:)`, test `track.steps[s]`, pass `s` to `triggerStreamed`; the groove offset is `grooveOffsetSamples[position.stepsElapsed % Const.maxSteps]` (plan review 2). `renderBlock` stores `Int32(truncatingIfNeeded: position.stepsElapsed)` into `renderedElapsed` (heap `GDSPAtomic`, freed in deinit), replacing `renderedStep`; `pollAudioThread` derives `currentStep` from it (plan review 7); `prepareTransport` and stop reset both to -1. Trigger tap per plan review 8. PatternView: replace each `pending.stepCount` with the track's length `L`; generated rows and stems: rotate the first `L` entries by `offset` (helper `rotatedWithin(_:length:by:)`), then pad to `Const.maxSteps` with `false` (R4); fills / shift / clear write `Const.maxSteps` arrays (behaviour over the length is Task 4); `loadPreset` sets `length = clamp(preset.stepCount, 1...64)` on every track and resizes arrays to 64; `applyDefaults` sets `defaultTrackLength = preferences.defaultStepCount` and `setLength(default, for:)` on every track. `trackPattern` / `applyTrackPattern` read / write `length`, `resetAtMaster`. `SequencerEngine.rollPattern` passes `patternView.length(for: track)`. MIDI: clamp with `clampingLengths(to: steps)` when `steps < masterLength` (plan review 9); absolute step `e` in `0..<steps * repetitions`, `master = e % masterLength`, own step via `trackStep(t, masterStep: master, stepsElapsed: e)`, tick `e * ticksPerStep`.
- [ ] **Step 6: Audio safety.** Add `AudioThreadSafetyTests` case `mixedLengthsAllocationFree`: lengths 7 / 16 / 35, one reset track, a `setLength` publish mid-run; zero mallocs in the counted region.
- [ ] **Step 7: Run** `swift test --filter "TrackLengthScheduleTests|SequencerPatternTests|AudioThreadSafetyTests|TrackLengthIdentityTests"` -> PASS (identity hashes unchanged), then `swift test` -> PASS.
- [ ] **Step 8: Commit** `feat: per-track length on a master step clock`.

### Task 3: Persistence and old-file migration

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (`TrackPreset.length: Int?`, `.resetAtMaster: Bool?`, `.stemA: [Bool]?`, `.stemB: [Bool]?` (plan review 1), init params default nil, `decodeIfPresent`; `from(...)` writes them and `stepCount: pattern.masterLength`)
- Modify: `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift` (`RhythmMode.ownLength`)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`loadPreset`)
- Test: `Tests/GroovyBoxTests/PresetTests.swift`, `TrackLengthIdentityTests.swift`

**Interfaces:**
- Consumes: Task 2 model and `PatternView` API; Task 1 fixtures.
- Produces: `var RhythmMode.ownLength: Int? { get }` (Euclidean `n`, Polyrhythm `max(n1, n2)`, else nil).

- [ ] **Step 1: Tests.** `PresetTests`: `oldFileEveryTrackAtStepCount` (fixtures `old16` / `old32`: every track `length == 16` / `32`, `resetAtMaster == false`, arrays 64); `oldMismatchedEuclidOpensManual` (`old16` openhat: mode `.manual`, `steps.prefix(16)` == the fixture steps, length 16); `oldMismatchedPolyKeepsStems` (`old16` clap: mode `.manual`, `stemA` / `stemB` equal to the base-commit stems for `k1 3 n1 8 k2 2 n2 6` padded to 64, `panSpread 0.5`; after save and reopen the stems are still there; one `toggleCell` drops them); `oldPhaseKeepsMode` (`old16` snare `.phase`, offset 3); `swungOld32SwingsLateSteps` (a 32-step "Swing 65%" legacy file loaded through `loadPreset` on a fresh engine after `applyDefaults`: `pending.grooveOffsets[17] == 0.12`; plan review 3); `oldMatchingEuclidKeepsGenerator` (`old16` hihat `.euclidean(k 5, n 16)`, offset 2; `old32` kick `.euclidean(k 7, n 32)`); `roundTripKeepsLengthsAndHiddenSteps` (kick Manual at length 32 with step 20 on, then length 16, clap length 7 reset on -> encode / decode / load: same length, reset, `steps[20] == true`; file `stepCount == masterLength`); `craftedLengthClamped` (track `length` 0 -> 1, 99 -> 64; arrays of 3 entries padded to 64). Identity tests still pass unchanged.
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** `loadPreset` per R5: `legacy = clamp(preset.stepCount)`, `length = clamp(tp.length ?? legacy)`, `resetAtMaster = tp.resetAtMaster ?? false`; when `tp.length == nil` and `mode.ownLength != nil && != legacy`: mode `.manual`, offset 0, `manualSteps = steps`, stems kept as built from the saved mode (plan review 1). `from(...)` writes `stemA` / `stemB` only for a Manual track with stems; load restores them on a Manual track. Stems for multi-stem modes rotate within the length (R4).
- [ ] **Step 4: Run** `swift test --filter "PresetTests|SessionPersistenceTests|TrackLengthIdentityTests"` then `swift test` -> PASS.
- [ ] **Step 5: Commit** `feat: save per-track length and migrate old files`.

### Task 4: Generators, fills, clear, randomise, undo and paste over the track length

**Files:**
- Modify: `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift` (`RhythmMode.fitted(to:)`)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`setLength`, `applyRhythmMode`, `regenerateSteps`, `applySnapshot`, `applyTrackPattern`, `applyFill`, `shiftManual`, `clearPattern`, `clearAll`, `isBrushCell`, `setPatternOffset`, `setNote`, `setStep`)
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`, `PolyrhythmControls.swift` and every control's K / ROTATE / `totalSteps` range to the track length
- Test: `RhythmGeneratorTests`, `PatternViewBrushTests`, `StepFillTests`, `PatternUndoTests`, `TrackCopyPasteTests`, `PatternRandomiserTests`, `RandomiseIntegrationTests`

**Interfaces:**
- Consumes: `RhythmMode.ownLength` (Task 3), Task 2 API.
- Produces: `func RhythmMode.fitted(to length: Int) -> RhythmMode` (R8).

- [ ] **Step 1: Tests.**
  - `fittedEuclid` (`euclidean(k 9, n 16).fitted(to: 7)` == `k 7, n 7`); `fittedPoly` (`(3,8,4,5)` to 12 -> `n1 12, n2 5`; `(3,5,4,8)` to 4 -> `n1 4, k1 3, n2 4, k2 4`); `fittedPhase` (source of 16 to 7: 7 entries, offset wrapped).
  - `setLengthSyncsEuclid` (Euclid track, `setLength(7)` -> mode `n 7`; Euclid STEPS via `setRhythmMode(.euclidean(k 3, n 11))` -> `length == 11`); `setLengthPolyFollowsLarger` (N1 / N2 change sets length to max).
  - `generatedShortenClearsTail` (Euclid at 32 then length 16: `steps[16...]` all false; back to 32: regenerated over 32); `manualShortenKeepsHidden` (Manual at 32 with step 20 on, length 16 then 32: `steps[20]` true).
  - `fillOverLength` (Manual length 7, FILL 16ths: steps 0...6 on, tail unchanged); `shiftWithinLength` (length 7, hit at 6, shift +1 -> hit at 0, hidden step 20 unchanged).
  - `clearResetsLength` (`clearPattern` on a 7-step reset track with `defaultTrackLength 32`: length 32, reset off, choke group kept); `clearAllResetsLengths`.
  - `randomiseUsesTrackLength` (Euclid length 7 randomise -> `n == 7`; Manual length 5 -> no step on at index >= 5).
  - `pastEndCellsInert` (length 7: `toggleCell`, `applyBrush`, `setStep`, `setNote` at step 10 change nothing and push no undo step).
  - `undoLengthRestoresHiddenSteps` (Manual at 32 with a hit at 20, `setLength(16)`, undo -> length back, `steps[20]` true); `pasteCarriesLength` (copy a 7-step reset track, paste onto a 32-step track -> 7, reset on); `backResyncsLength` (Euclid at 16 randomised, `setLength(7)`, `stepBackPattern` -> mode `n 16` and `length 16`).
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement.** `regenerateSteps` generates from `mode.fitted(to: L)` and stores the fitted mode; `applyRhythmMode` / `applySnapshot` set `length = mode.ownLength` when non-nil before regenerating; `setLength` on a generated track stores `mode.fitted(to: n)` and regenerates; fills and shift act on `0..<L` only (R4); `isBrushCell` requires `step < length` (and the Phase source bound); `setStep` / `setNote` ignore `step >= length`; clears use `defaultTrackLength`; on a Manual track that still carries migrated stems, every row-writing edit sets them nil and calls `onDriftInputsChanged` (plan review 1). Controls: K range `0...L`, ROTATE `0...L-1`, Euclid STEPS stays `1...64` and writes through `setRhythmMode`; generators built in views use `totalSteps: patternView.length(for: track)`.
- [ ] **Step 4: Run** the listed suites, then `swift test` -> PASS (identity tests unchanged).
- [ ] **Step 5: Commit** `feat: generators and edits work over each track's length`.

### Task 5: Export length (Longest track / Full cycle), audio and MIDI

**Files:**
- Create: `Sources/GroovyBox/Export/ExportLength.swift` (then `xcodegen generate`)
- Modify: `Sources/GroovyBox/Export/OfflineRender.swift` (overload; `renderLoop` cap check before `current`, plan review 5), `Export/ExportView.swift:12, 53, 118-131, 254, 302-316`
- Test: Create `Tests/GroovyBoxTests/ExportLengthTests.swift`; modify `MIDIExporterTests.swift`

**Interfaces:**
- Produces:
  - `enum ExportLengthChoice: String, CaseIterable { case longestTrack, fullCycle }` with `displayName` "Longest track" / "Full cycle"
  - `enum ExportLength`: `static let fullCycleCapSeconds = 600`; `static func fullCycleSteps(_ p: SequencerPattern) -> Int` (lcm of `masterLength`, every keep-running track's length, and 16 when any groove offset is non-zero (plan review 2); 6 tracks of <= 64 cannot overflow `Int`); `static func steps(_ choice: ExportLengthChoice, _ p: SequencerPattern) -> Int`; `static func isAvailable(_ choice: ExportLengthChoice, _ p: SequencerPattern, repetitions: Int) -> Bool` (`.longestTrack` always; `.fullCycle`: `stepSamples(bpm) * cycle * repetitions <= fullCycleCapSeconds * Const.sampleRate`)
  - `OfflineRender.render(_ snapshot:, trackIndices:, length: ExportLengthChoice, repetitions:, tail:, output:) -> [StereoBuffer]` resolving through `ExportLength.steps` on `snapshot.pattern`

- [ ] **Step 1: Tests** (Done when 2). Pattern: kick 7, snare 35, hihat 64 (each with hits, all keep running), BPM 120.
  - `longestTrackIs64` / `longestRepeat2Is128`: `ExportLength.steps(.longestTrack) == 64`; `OfflineRender.render(..., length: .longestTrack, repetitions: 1 / 2, dry: true snapshot)` mix length `== stepSamples(120) * 64` / `* 128`.
  - `fullCycleIs2240`: `fullCycleSteps == 2240` (Straight and Swing 65%); `fullCycleWhenShortTracksReset`: kick and snare reset -> `64`; `fullCycleAddsGroovePeriod`: lengths 7 and 7 (master 7): Straight -> 7, Swing 65% -> 112.
  - `loopRenderStillIdentical`: the `CleanupRenderIdentityTests` and `TrackLengthIdentityTests` hashes pass unchanged after the `renderLoop` change (run them; plan review 5).
  - `fullCycleRenderUsesCycle`: lengths 3 and 4 (master 4) -> render length `stepSamples * 12` (keeps the test fast; the 2240 render would be ~280 s of audio).
  - `fullCycleCap`: 7 / 35 / 64 at 120 BPM: available with REPEAT 2 (`5513 * 4480 = 24_698_240 <= 26_460_000`), unavailable with REPEAT 3; `.longestTrack` available with REPEAT 16.
  - MIDI: `midiFullCycleLength` (always-on 7-step track in the 7 / 35 / 64 pattern, `steps: 2240`: a note-on at tick `2239 * ticksPerStep`, none at or past `2240 * ticksPerStep`); `midiSkipsHiddenSteps` (Review Focus 3).
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** `ExportLength`, the overload, and ExportView: `@State lengthChoice: ExportLengthChoice = .longestTrack` replaces `steps`; a "LENGTH" picker where STEPS was, items "Longest track (N)" / "Full cycle (M)" with Full cycle `.disabled` when unavailable plus the note (R12) under the settings row; `onChange` of repetitions / availability falls back to `.longestTrack`; audio uses the overload, MIDI and `ExportLFOFit.notes(exportSteps:)` use `ExportLength.steps(...) * repetitions` semantics as before.
- [ ] **Step 4: Run** `swift test --filter "ExportLengthTests|MIDIExporterTests|OfflineRenderTests|AudioExporterTests"`, then `swift test` -> PASS.
- [ ] **Step 5: Commit** `feat: export Longest track or Full cycle`.

### Task 6: TRACK tab, Preferences default length

**Files:**
- Create: `Sources/GroovyBox/Views/TrackPanel.swift` (then `xcodegen generate`)
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (`EditorTab.track`, TRACK button first, `chokeMenu` moves to `TrackPanel`, removed from the pulldown row), `Views/PreferencesView.swift:231-240`, `ContentView.swift` (R20 `onChange`)
- Test: `AssignModeTabTests.swift` (or the suite holding `onAssignStart`), `PreferencesTests.swift`

**Interfaces:**
- Consumes: `PatternView.length(for:)`, `setLength`, `resetsAtMaster`, `setResetsAtMaster`, `chokeGroup(for:)`, `setChokeGroup`.
- Produces: `struct TrackPanel: View { init(patternView: PatternView, track: String) }`.

- [ ] **Step 1: Tests.** `trackTabFirst` (`EditorTab.allCases.first == .track`); `assignLeavesTrackTab` (`onAssignStart(current: .track, ...) == .sound`); `defaultLengthKeyUnchanged` (the key is still `Preferences.defaultStepCountKey`, default 16).
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement.** `TrackPanel`: one section row (per `UI_GUIDELINES.md` "Section row"): LENGTH knob (R18) labelled with the step count; reset choice as two pill buttons KEEP RUNNING / RESET AT MASTER (track-colour fill with `.black` text when selected, `Color.primary.opacity(0.08)` otherwise, tooltips "Loop at this track's own length" / "Restart at step 1 each time the longest track wraps"); CHOKE pulldown (moved, same tooltip). Panel `.notMappable()`. Tab order on screen: TRACK, PITCH (tonal only), RHYTHM, SOUND, FX. Preferences: `Picker("Default track length")` with 16 / 32 / 64, section header "Track length", footer "Sets the length of new and cleared tracks." (old footer removed).
- [ ] **Step 4: Run** the suites, then `swift test` -> PASS. Launch with `swift run`, open TRACK, set LENGTH 7: the row plays 7 steps.
- [ ] **Step 5: Commit** `feat: TRACK tab with LENGTH, reset choice and CHOKE`.

### Task 7: Pages, FOLLOW, stripes past the end, per-row playhead

**Files:**
- Create: `Sources/GroovyBox/Sequencer/GridPaging.swift` (then `xcodegen generate`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`var paging = GridPaging()`, Follow in `pollAudioThread`), `Views/SequencerGrid.swift` (page bar, beat markers, hit tester column -> absolute step), `Views/TrackRow.swift` (absolute steps, past-end cell, row playhead), `Views/PitchEditor.swift:94,132,138` (visible page; fill-all over the track length), `Views/EditorPanel.swift:343` (mini lane shows the visible page), `ContentView.swift:52-80` (R15), `KeyboardNavigation.swift` if the cursor helper lives there
- Test: Create `Tests/GroovyBoxTests/GridPagingTests.swift`; modify `KeyboardNavigationTests.swift`

**Interfaces:**
- Consumes: `masterLength`, `trackStep`, `currentStep`, `currentStepsElapsed`, `isPlaying`.
- Produces: `struct GridPaging: Equatable { static let pageSize = 16; var page = 0; var follow = true; static func pageCount(masterLength: Int) -> Int; static func showsPages(masterLength: Int) -> Bool; func visibleColumns(masterLength: Int) -> Int; func absoluteStep(column: Int) -> Int; mutating func select(_ page: Int, masterLength: Int); mutating func clamp(masterLength: Int); mutating func followPlayhead(masterStep: Int, masterLength: Int); mutating func moveCursor(column: Int, delta: Int, masterLength: Int, playing: Bool) -> Int }`

- [ ] **Step 1: Tests** (`GridPagingTests`): `pageCount` (16 -> 1, 17 -> 2, 35 -> 3, 64 -> 4); `showsPages` (16 false, 17 true); `visibleColumns` (master 35, page 2 -> 3); `followFlips` (follow on, master 64, step 17 -> page 1, step 0 -> page 0; follow off -> page unchanged; step -1 -> unchanged); `clampOnShrink` (page 3 then master 20 -> page 1); `cursorCrossesPage` (follow off, column 15 page 0, +1 -> page 1 column 0; master 35 on page 2 column 2, +1 -> page 0 column 0; -1 from page 0 column 0 -> page 2 column 2); `cursorStaysWhenFollowPlaying` (follow on, playing: column 15 +1 -> 0, page unchanged).
- [ ] **Step 2: Run, expect FAIL.**
- [ ] **Step 3: Implement** `GridPaging`; the poll calls `paging.followPlayhead` and `paging.clamp` (only writing `paging` when it changes). Grid: page bar above the beat markers — buttons "1-16", "17-32", "33-48", "49-64" (first `pageCount` only) as pills (selected: `theme.accent` fill, `.black` text) plus a FOLLOW toggle pill, all hidden when `!showsPages`; beat markers light the master step when it is on the visible page. Rows: cell `column` shows absolute `s = page * 16 + column`; `s >= length` draws the R16 past-end cell with `allowsHitTesting(false)` and no accessibility action (label "\(label) step \(s + 1), past the end"); `isCurrent` is `s == patternView.trackStep(track, masterStep: engine.currentStep, stepsElapsed: engine.currentStepsElapsed)`; the brush maps the hit column to `s` before `applyBrush` (the model guard from Task 4 rejects past-end cells). PitchEditor and the mini lane read the same page. ContentView arrows use `moveCursor`; Return toggles `absoluteStep(column:)`.
- [ ] **Step 4: Run** `swift test --filter "GridPagingTests|KeyboardNavigationTests|GridHitTesterTests"`, then `swift test` -> PASS. `swift run`: with all tracks at 16 nothing changed on screen; set one track to 35 and play: three page buttons, Follow flips pages, the 16-step rows show stripes on page 2 and 3, each row's playhead wraps at its own length.
- [ ] **Step 5: Commit** `feat: grid pages, FOLLOW and per-track playheads`.

### Task 8: Docs, release note, TODO

**Files:**
- Modify: `README.md` (feature list: per-track length, pages, Follow, export length), `docs/UI_GUIDELINES.md` (new "Step grid: pages and FOLLOW" and "Step grid: past-end cells" under Control patterns; TRACK tab in the editor layout; "Per-track vs master state": length and reset are per track and saved, paging / FOLLOW are session UI state), `docs/engines/RHYTHM_ALGORITHMS.md` (generators run over the track's length; Euclid STEPS = LENGTH; Polyrhythm N1 / N2 -> LENGTH rule; fills cover the track length), `docs/testing.md` (coverage map rows for `TrackLengthIdentityTests`, `TrackLengthScheduleTests`, `ExportLengthTests`, `GridPagingTests`; the debug trigger tap), `Sources/GroovyBox/Models/ReleaseNotes.swift` (DRAFT entry)
- Modify: `TODO.md` line 262 sub-item -> done with the plan path (the loop ticks the queue item itself)

- [ ] **Step 1: Release note** in the DRAFT entry `new`: "Track length: give every track its own length from 1 to 64 steps on the new TRACK tab, and let it loop on its own or restart with the longest track. Page buttons show steps 17-64, and FOLLOW turns the page with the playhead." `changed`: "CHOKE moved to the TRACK tab." and "Export: STEPS is now LENGTH, Longest track or Full cycle (until every track lines up again)."
- [ ] **Step 2: Docs** as listed; no emojis. Add to `.claude/state/batch-report.md` for the user: "a swung 32-step file now swings on steps 17-32 too" (plan review 3), and that groove follows time, not the master step (plan review 2).
- [ ] **Step 3: Run** `swift test --filter ReleaseNotesTests` then the `groovy-verify` gate -> PASS.
- [ ] **Step 4: Commit** `docs: track length, pages and Follow`.
