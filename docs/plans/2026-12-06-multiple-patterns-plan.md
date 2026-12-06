# Multiple patterns Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 16 rhythm-only patterns per session on one shared kit, switched sample-accurately by the render callback at the playing pattern's end, with a 16-pad strip, pattern copy / paste / clear, one session undo history, two new preferences, and save / load of the whole bank.

**Architecture:** The kit stays where it is (`TrackState`'s sound / mix fields, one copy). A new rhythm-only `PatternRhythm` (16 of them, `SequencerPattern.patterns`) holds every per-track pattern field. `PatternView.pending.tracks` keeps its rhythm fields as the *working copy of the selected pattern* (so the 300+ existing `tracks[i].steps` call sites keep working); `preparePublished` copies that working copy into `patterns[selectedPattern]` at every publish, so every published slot carries the full, consistent bank. The callback reads the kit from `tracks` and the rhythm only from `patterns[position.pattern]`, owns the playing index and the pattern start in `SequencerPosition`, and switches itself at the pattern end when the published `queuedPattern` asks for it. Song mode (next item) will set the next pattern from the callback the same way.

**Tech Stack:** Swift 6 / SwiftUI / Swift Testing, C++20 GroovyDSP (envelope step masks), SwiftPM + xcodegen.

**Spec:** `docs/plans/2026-12-06-multiple-patterns-design.md` (binding; read it all).

## Global Constraints

- 16 pattern slots (`Const.patternCount = 16`); pads labelled 1..16, label PATTERN, strip between the toolbar and the grid.
- Pattern = rhythm only: steps, velocities, manual steps, notes, rhythm mode and its settings, stems, rotation (`patternOffset`), length, reset-at-master, and the trigger envelopes' selected hits. Everything else is the shared kit (one copy).
- A queued pattern starts on the first step after the playing pattern's last step (where its master step would wrap to 0). Queuing again replaces; queuing the playing pattern cancels. The switch never moves the selection.
- Stop drops the queue. Play always starts the selected pattern.
- At a pattern start every track, the groove index and keep-running tracks start from step 1; synced LFOs keep running on `stepsElapsed`; seed banks reset as at a master pass (`GDSP_EVENT_PASS`).
- Pad click while playing: default ("Select and queue") plain click selects and queues, Option-click selects only; preference "Pattern pad click" = "Select and queue" (default) / "Select only" swaps them. While stopped, any click only selects.
- Preference "Track paste" = "Rhythm and sound" (default) / "Rhythm only". Clear stays rhythm only.
- One undo history for the session; entries record their pattern; undoing an edit in another pattern selects it. Whole-pattern copy / paste / clear are one undo step each.
- Old `.groovy` file (no patterns) opens as pattern 1 with 15 empty patterns and renders bit-identically. New Pattern clears all 16 and selects pattern 1. Factory presets keep working.
- Export (audio and MIDI) renders the selected pattern. Randomise / Mutate / Back act on the selected pattern.
- Page Follow follows only while selected == playing.
- Audio thread: no allocation, lock, ObjC, observed state; bank via the existing `PatternHandoff` / `TripleBuffer`; `AudioThreadSafetyTests` zero allocations, across a switch too. Playing pattern reported through a heap atomic read by the 30 Hz poll.
- C++: `GDSP_NONBLOCKING` on audio-thread functions, flags unchanged, ABI comment bumped.
- User-facing name is Polytope; no emojis; commits `feat:` / `test:` / `docs:` etc., first line < 70 chars.
- Manual: new Part 1 "Patterns" page; update `GridPage`, `PresetsSessionsPage`, `PreferencesPage`, `KeyboardShortcutsPage`; README, TODO, `docs/UI_GUIDELINES.md`, `docs/testing.md`, design status line, a line in the current DRAFT entry of `ReleaseNotes.swift`.

## Rulings made in this plan

- R1 Split lands as `TrackRhythm` / `PatternRhythm` (bank) plus the selected pattern's working copy in `TrackState`'s rhythm fields, synced only through `SequencerPattern` accessors (`rhythm(at:)`, `setRhythm(_:at:)`, `selectPattern(_:)`, `syncSelectedRhythm()`). Cost if wrong: a write that bypasses the accessors could lose an edit to a non-selected pattern; guarded by Task 1 tests and the rule that `patterns[selectedPattern]` on `pending` is never read directly.
- R2 Queue representation: published `queuedPattern: Int` (-1 none); the UI may publish the playing index (meaning no switch). Callback switches when `queued >= 0 && queued != playing` at a pattern end. The poll clears the UI queue once the playing pattern equals it. Playing index and pattern start live in `SequencerPosition` (callback state). Cost if wrong: none for song mode, which replaces the queue source.
- R3 One heap atomic carries both the playing pattern and the pattern-local elapsed step, packed `(pattern << 26) | local` (-1 when stopped), replacing `renderedElapsed`'s meaning, so the pads and playheads never tear. 2^26 steps is over a month at 300 BPM.
- R4 Pattern-local clock: `local = stepsElapsed - patternStart`; master step `local % masterLength`, keep-running `local % length`, groove `local % 64`. At transport start `patternStart = 0`, so single-pattern sessions are unchanged (existing bit-identity guards hold).
- R5 Envelope selected hits get a `pattern` field (`EnvelopeHit.pattern`, decode default 0); C++ `GDSPEnvConfig.stepMask` becomes `[GDSP_PATTERNS][GDSP_MAX_TRACKS]` and the ENV event carries the playing pattern in its `stemB` field (ABI 14). Whole-pattern copy / paste / clear carry that pattern's hits.
- R6 Stem B drift calibration: a track wants the drifted setup when any of the 16 patterns has stems for it (harmless when unused: stem A / single hits use the base params).
- R7 Save format: `GroovyPreset.patterns: [PatternPreset]?` (all 16) and `selectedPattern: Int?`; `tracks` keeps writing pattern 1's rhythm with the kit so an older build opens pattern 1. `version` stays 1.
- R8 Rename the per-track Edit menu item "Clear Pattern" to "Clear Track" (Cmd+Delete), because "Clear Pattern" now clears a whole pattern (Option+Cmd+Delete). Copy Pattern Option+Cmd+C, Paste Pattern Option+Cmd+V. Select previous / next pattern Cmd+[ / Cmd+] (select only), Queue Selected Pattern Cmd+Return (while playing). None clash with `KeyboardShortcutsPage`.
- R9 Patterns 2..16 at New Pattern and for old files: empty (all off, Manual, the default track length, notes C2, keep running); pattern 1 gets today's blank / the file's rhythm.
- R10 The grid shows no playhead while the selected pattern is not the playing one; the pads show what plays.
- R11 `RollHistory` pattern entries are keyed per (pattern, track); sound entries stay per track (kit).
- R12 Every undo entry that captures track rhythm records `pattern = selectedPattern` (kit edits such as choke group and MONO capture rhythm too). Undo / redo select the entry's pattern *before* computing the inverse and applying. `selectPattern` breaks undo coalescing (`PatternHistory.breakCoalescing()`), so a drag in one pattern never folds into an edit in another.
- R13 Loading a file or restoring the session while playing queues the loaded selected pattern (`queuedPattern = selectedPattern`) so the switch lands at the end of the current pass; export snapshots and `prepareTransport` force `queuedPattern = -1`. Revised in the final review: queuing left the callback on its old playing index until the wrap, so it played the loaded file's row at that index (usually empty) and preset auditioning went silent for up to a pass. A load while playing now calls `PatternView.playNow(selectedPattern)`: it drops the queue and publishes `SequencerPattern.playNowPattern` with a bumped `playNowGeneration`; at the next step boundary pass 1 adopts it when the generation differs from `SequencerPosition.playNowGeneration` (pattern-local clock kept, `patternStart` unchanged), as a load behaved before this item. `prepareTransport` and `OfflineRender` reset the position with the published generation, so a stale request never fires at a start or in an export.
- R14 The end-of-pass decision lives in one helper, `nextPatternAtWrap(slot:position:) -> Int?` (in `PatternBank.swift`, allocation-free), which song mode will replace (song mode also needs "restart the same pattern").
- R15 No DRAFT entry exists in `ReleaseNotes.swift` (the newest, 0.9.2 (8), shipped); a release entry needs a build number, which only a release sets. The release-note line is drafted in the batch report instead of the code.
- R16 `selectedPattern` is left out of the unsaved-changes comparison (`presetComparisonData`), so selecting a pad does not mark the session edited.

## Review Focus

- Edits to a non-selected pattern while it is queued, then the switch: the edit must play (Task 4 test `editQueuedPatternPlaysAfterSwitch`).
- Shortening the playing pattern's length mid-pass to below the current local step: the switch still lands on the new wrap (Task 2 test `lengthChangeMidPassStillSwitchesOnWrap`).
- Undo after switching selection: the edit's pattern is selected and restored, other patterns untouched (Task 5 `undoInOtherPatternSelectsIt`).
- Track paste "Rhythm only" leaves the engine and params of the target track in every pattern unchanged (Task 5 `trackPasteRhythmOnlyKeepsKit`).
- A file whose `patterns` array is short, long, or has a bad `selectedPattern` loads clamped (16 patterns, selected in 0..15) without crashing, also when pattern 7 was selected before the load (Task 6 `malformedPatternsClamp`).
- Opening a file while playing pattern 5 does not go silent: the loaded pattern is queued (Task 6 `openWhilePlayingQueuesLoadedPattern`).
- An export with a queued switch pending renders only the selected pattern (Task 6 `exportIgnoresQueue`).

---

### Task 1: Pattern bank model

**Files:**
- Create: `Sources/GroovyBox/Sequencer/PatternBank.swift` (`TrackRhythm`, `PatternRhythm`, the `SequencerPattern` bank extension, `nextPatternAtWrap` (R14))
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (stored `patterns`, `selectedPattern`, `queuedPattern`; `preparePublished`; init), `Sources/GroovyBox/Models/Constants.swift` (`patternCount = 16`)
- Test: `Tests/GroovyBoxTests/PatternBankTests.swift`

**Interfaces:**
- Produces:
  - `struct TrackRhythm: Equatable` with `steps, velocities, manualSteps, notes, rhythmMode, stemA, stemB, patternOffset, length, resetAtMaster, publishedNoteIndices` (same types as `TrackState`); `init(empty length: Int)` (R9 empty row); `init(_ track: TrackState)`; `func apply(to track: inout TrackState)` (writes the rhythm fields only); `var hasSteps: Bool` (any `steps[s]` on within `length`).
  - `struct PatternRhythm: Equatable` with `tracks: [TrackRhythm]` (one per `Const.tracks`), `publishedMasterLength: Int`, `var masterLength: Int`, `var hasContent: Bool`, `static func empty(trackLength: Int) -> PatternRhythm`.
  - On `SequencerPattern`: `var patterns: [PatternRhythm]` (count `Const.patternCount`), `var selectedPattern: Int = 0`, `var queuedPattern: Int = -1`, `func rhythm(at i: Int) -> PatternRhythm` (selected -> built from `tracks`, others from `patterns`), `mutating func setRhythm(_ r: PatternRhythm, at i: Int)` (selected -> written into `tracks`), `mutating func selectPattern(_ i: Int)` (store working copy, load `i`), `mutating func syncSelectedRhythm()`, `func anyPatternMultiStem(track t: Int) -> Bool`.
  - `func masterLength(ofPattern i: Int) -> Int` (no `PatternRhythm` built for the selected one beyond reading `tracks`).
  - `preparePublished(stepSamples:)` now also: `syncSelectedRhythm()`, and for every pattern computes `publishedMasterLength` and each track's `publishedNoteIndices`. Non-selected rows keep the indices computed when they were stored (`setRhythm` / `selectPattern` compute them), so a gain drag resolves only the selected pattern's 6 rows, not 96.
  - Staleness guard for the by-value test path: `tracks` gets a `didSet` that sets `bankStale = true` and must not reference `oldValue` (a simple didSet keeps in-place element writes; referencing `oldValue` would copy the whole array on every edit); `preparePublished` clears it. (`bankStale` is a plain Bool; no allocation.) The existing top-level `publishedMasterLength` stays as the selected pattern's (export and tests read it).
  - `Equatable` is not required on `SequencerPattern`.

- [ ] **Step 1: Write failing tests** in `PatternBankTests`:
  - `newPatternHasSixteenEmptyPatterns`: `SequencerPattern()` has 16 patterns, `selectedPattern == 0`, `queuedPattern == -1`, every `rhythm(at:)` has no content.
  - `selectRoundTripsWorkingCopy`: turn kick step 3 on, `selectPattern(4)`, kick step 3 is off in `tracks`, `rhythm(at: 0).tracks[0].steps[3] == true`; `selectPattern(0)` brings it back.
  - `setRhythmOnSelectedWritesTracks` and `setRhythmOnOtherLeavesTracks`.
  - `kitIsShared`: change `tracks[0].gain` and `engine` while pattern 0 is selected, select 5: gain and engine unchanged.
  - `preparePublishedSyncsBank`: set kick step 2 on in `tracks`, `preparePublished(stepSamples: 5512)`, `patterns[0].tracks[0].steps[2] == true`, each pattern's `publishedMasterLength == max(1, masterLength)` and `publishedNoteIndices.count == Const.maxSteps`.
  - `anyPatternMultiStem`: stems on track 1 in pattern 7 only -> true for track 1 whatever is selected.
  - `nextPatternAtWrap`: returns the queued index only when `local > 0`, `local % masterLength == 0` and `0 <= queued < 16`, `queued != playing`; nil otherwise.
- [ ] **Step 2:** `swift test --filter PatternBankTests` -> fails to compile.
- [ ] **Step 3:** Implement as the Interfaces block says. Bank-wide fields stay out of `TrackState`.
- [ ] **Step 4:** `swift test --filter PatternBankTests` passes; `swift build` clean; full `swift test` still green (nothing reads the bank yet).
- [ ] **Step 5:** Commit `feat: pattern bank model (16 rhythm-only patterns)`.

### Task 2: Callback plays the bank and switches at the pattern end

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (`SequencerPosition.pattern`, `.patternStart`), `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (pass 1, `triggerStreamed`, by-value overload), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`prepareTransport`, packed atomic, `pollAudioThread`, `stop`), `Sources/GroovyBox/Sequencer/PatternView.swift` (`PatternHandoff` doc only)
- Test: `Tests/GroovyBoxTests/PatternSwitchTests.swift`, existing `AudioThreadSafetyTests.swift` (new case)

**Interfaces:**
- Consumes: Task 1 bank.
- Produces:
  - `SequencerPosition.pattern: Int = 0`, `.patternStart: Int = 0`; `reset(bpm:pattern:)` (pattern defaults 0) sets both; `var localElapsed: Int { stepsElapsed - patternStart }`.
  - Pass 1 at each boundary, after `swapAtBoundary`:
    ```
    local = stepsElapsed - patternStart
    if let q = nextPatternAtWrap(slot: slot, position: position) {   // R14
        position.pattern = q; position.patternStart = stepsElapsed; local = 0 }
    p = position.pattern (clamped)
    position.step = local % max(1, slot.pointee.patterns[p].publishedMasterLength); groove index = local % Const.maxSteps
    track step = SequencerPattern.trackStep(length:resetAtMaster:masterStep:stepsElapsed: local)
    ```
    No local binding of `slot.pointee.patterns` (that would retain the array on the audio thread); index through the pointer every time.
    (read `slot.pointee.patterns[p].tracks[t]` fields in place: no `PatternRhythm` / `TrackRhythm` copy; kit fields still from `slot.pointee.tracks[t]`). The PASS event stays on `position.step == 0`. `triggerStreamed` reads stems, velocities and note indices from the bank row.
  - The by-value `sequencerRender(pattern:pendingPattern:needsSwap:...)` (tests, export): on entry, if `pattern.bankStale`, call `preparePublished(stepSamples:)` (allocates: test / export path only). A test that edits `tracks` between by-value calls is re-prepared by that entry check automatically (the `didSet` set the flag). Check the malloc-counted by-value tests (`AudioThreadSafetyTests.firstStepNoAlloc` edits `tracks[kick].steps[4]` after preparing): prepare before `gdsp_malloc_counter_begin` so the counted call sees a clean bank and the hit really plays (assert it is audible).
  - `SequencerEngine`: `renderedState` heap atomic (renames `renderedElapsed`), stored per block as `RenderedState.pack(pattern:local:)`; `enum RenderedState { static func pack(pattern: Int, local: Int) -> Int32; static func unpack(_ v: Int32) -> (pattern: Int, local: Int)? }` (nil for -1; `pack` returns -1 when `local < 0` and masks `local` to 26 bits). `var playingPattern: Int = -1` (observed, set by the poll only on change); `currentStepsElapsed` now holds the pattern-local count. `prepareTransport` resets the position with `pattern: patternView.pending.selectedPattern` and clears the queue (`queuedPattern = -1` in `pending`, then the handoff reset) (R13).
- [ ] **Step 1: Failing tests** in `PatternSwitchTests` (use `NullAudioOutput` / `prepareTransport` + `renderBlock`, or the by-value render with a trigger tap; give every rendered pattern hits — gotcha: `SequencerPattern()` is silent):
  - `queuedSwitchLandsOnSampleAfterLastStep`: pattern 0 = 16 steps, kick on step 0 only; pattern 1 = 12 steps, snare on step 0 only; queue 1 during the first pass; the first snare trigger offset is exactly `16 * stepSamples` samples from start (groove "none" or zero groove), and the next is `12 * stepSamples` later; no kick after the switch.
  - `queueReplacedAndCancelled`: queue 1 then 2 before the wrap -> 2 plays; queue the playing pattern -> no switch.
  - `syncedLFOContinuousAcrossSwitch`: a synced LFO's `gridSteps` / phase at the block containing the switch equals what it would be with no switch (compare the LFO monitor bar position or the LFO phase between a switched and an unswitched render of the same frame count).
  - `patternAfterSwitchBitIdenticalToFromStart`: pattern 0 all steps off, pattern 1 with hits, no FX tails, no LFO bindings; render pattern 0 one pass then switch; output from the switch sample on equals rendering pattern 1 selected from transport start, sample for sample, over 2 passes.
  - `lengthChangeMidPassStillSwitchesOnWrap`: at local step 10 of a 16-step pattern publish length 8 for all tracks with a queue set; switch lands at the next multiple of 8 of the local count.
  - `RenderedState` pack / unpack round-trip, -1, and negative local.
  - `callbackReadsRhythmOnlyFromBank` (Review I5): selected pattern 0 with only kick hits, playing pattern 3 (queued and switched) with only snare hits; after the switch the trigger tap shows only snare triggers, with the bank row's velocities and lengths.
  - `followOnlyWhileSelectedIsPlaying` (R10): with selected != playing, `syncPaging` gets -1 / the page does not flip; with selected == playing it flips.
  - In `AudioThreadSafetyTests`: `noAllocationsAcrossPatternSwitch` (queue a switch, render across it with the malloc counter).
- [ ] **Step 2:** run `swift test --filter PatternSwitchTests` -> fails.
- [ ] **Step 3:** Implement. `pollAudioThread` unpacks, sets `playingPattern`, derives `currentStep` from the *playing* pattern's master length (`pending.rhythm(at: playing).masterLength`), and clears `patternView`'s queue when `playingPattern == pending.queuedPattern` (Task 4 adds the setter; here leave a `// Task 4` hook-free implementation by writing `patternView.clearQueueIfPlaying(playing)` only after Task 4 — in this task just update the observed values). Follow (`syncPaging`) gets `masterStep = -1` when `selectedPattern != playingPattern` (R10).
- [ ] **Step 4:** `swift test --filter "PatternSwitchTests|AudioThreadSafetyTests|PipelineTests|TrackLength"` green, then full `swift test` green (all existing bit-identity guards unchanged).
- [ ] **Step 5:** Commit `feat: callback plays the pattern bank and switches at its end`.

### Task 3: Envelope selected hits per pattern (C++ + Swift)

**Files:**
- Modify: `Sources/GroovyDSP/include/GroovyDSP.h` (`GDSP_PATTERNS = 16`, `stepMask[GDSP_PATTERNS][GDSP_MAX_TRACKS]`, ENV event `stemB` = pattern, ABI 14: bump `gdsp_abi_version()` to 14 and the asserts in `GroovyDSPScaffoldTests.swift` and `GroovyDSPFoundationTests.swift`), `Sources/GroovyDSP/Envelope.cpp`, `Sources/GroovyBox/Models/EnvelopeHitSelection.swift`, `Sources/GroovyBox/Models/TriggerEnvelope.swift`, `Sources/GroovyBox/Sequencer/StreamingVoices.swift` (`addEnvTrigger(..., pattern:)`), `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, `Sources/GroovyBox/Models/EnvelopeTriggerTag.swift`, `Sources/GroovyBox/Models/ModulationAssignState.swift`, `Sources/GroovyBox/Models/GroovyPreset.swift` (`EnvelopeHit` decode default)
- Test: `Tests/GroovyBoxTests/EnvelopeTriggerTests.swift` (extend), `Tests/GroovyBoxTests/PatternSwitchTests.swift`

**Interfaces:**
- Produces: `EnvelopeHit(pattern: Int = 0, track:step:)` ordered by pattern, then track, then step; `TriggerEnvelope.isOnGrid` also requires `0 <= pattern < 16`; Codable with `pattern` omitted when 0 and decoded as 0 when missing (old files unchanged byte for byte). `GDSPEnvConfig.stepMask(pattern:track:)` / `setStepMask(_:pattern:track:)`; `hasTrigger` checks all patterns. `StreamingVoices.addEnvTrigger(track:step:offset:velocity:stepSamples:pattern:)`. Hit picking, `EnvelopeTriggerTag`, `MiniLaneEnvelopeDots` and `selectedHitCount` consider only hits of the pattern given (the selected one); they take a `pattern: Int` argument. `TriggerEnvelope.hits(inPattern:) -> Set<EnvelopeHit>` and `replaceHits(inPattern:with:)` for Task 4's copy / paste / clear.
- [ ] **Step 1: Failing tests:** `selectedHitFiresOnlyInItsPattern` (hit on kick step 0 of pattern 1; render pattern 0 one pass then switch to pattern 1: the envelope starts on the first kick of pattern 1 at its exact sample, never in pattern 0 although pattern 0's kick also plays step 0); `oldHitJSONDecodesAsPattern0` and `pattern0HitEncodesWithoutPatternKey`; existing envelope tests still pass.
- [ ] **Step 2:** run, fails.
- [ ] **Step 3:** Implement; C++ reads `ev.stemB` clamped to `0..GDSP_PATTERNS-1`. Assert `Const.patternCount == Int(GDSP_PATTERNS)` in a test.
- [ ] **Step 4:** `swift test --filter "Envelope|PatternSwitch|AudioThreadSafety"` then full suite green.
- [ ] **Step 5:** Commit `feat: envelope selected hits per pattern`.

### Task 4: Selecting, queuing and whole-pattern copy / paste / clear (PatternView + engine)

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, `Sources/GroovyBox/Sequencer/StreamedSetupPublisher.swift` (R6), `Sources/GroovyBox/Models/RollHistory.swift` (R11)
- Create: `Sources/GroovyBox/Models/PatternClipboard.swift`
- Test: `Tests/GroovyBoxTests/PatternSelectionTests.swift`

**Interfaces:**
- Consumes: Tasks 1-3.
- Produces on `PatternView`: `var selectedPattern: Int { pending.selectedPattern }`, `var queuedPattern: Int { pending.queuedPattern }`, `func selectPattern(_ i: Int)` (clears held steps; publishes), `func queuePattern(_ i: Int)` (sets `queuedPattern = i`, publishes; the UI calls it only while playing), `func clearQueue()`, `func clearQueueIfPlaying(_ playing: Int)`, `func hasContent(pattern i: Int) -> Bool`, `func patternRhythm(_ i: Int) -> PatternRhythm`.
- Produces (moved from Task 5): `enum PatternPadClick: String, CaseIterable, Sendable { case selectAndQueue, selectOnly }` and `enum TrackPasteMode: String, CaseIterable, Sendable { case rhythmAndSound, rhythmOnly }` in `Sources/GroovyBox/Models/Preferences.swift` (Task 5 adds the stored preferences and UI).
- Produces on `SequencerEngine`: `func padClick(_ i: Int, option: Bool)` (applies the "Pattern pad click" preference read through an injectable `@ObservationIgnored var padClickMode: () -> PatternPadClick`, default `.selectAndQueue`; stopped -> select only); `func copyPattern(_ i: Int)`, `func pastePattern(into i: Int)`, `func clearWholePattern(_ i: Int)` (each one undo step via Task 5's history API — in this task record nothing; Task 5 wires undo), `var patternClipboard: PatternClipboard?` where `struct PatternClipboard: Equatable { var rhythm: PatternRhythm; var envelopeHits: [Set<EnvelopeHit>] }` (hits stored with pattern 0, re-keyed on paste). `stop()` calls `patternView.clearQueue()`; `start()` plays the selected (Task 2). The poll calls `patternView.clearQueueIfPlaying(playingPattern)`.
- Clear pattern = every track cleared as `clearAll` clears one (empty Manual row, default length, keep running), envelope hits of that pattern removed.
- Setup republish: after paste / clear / load changes `anyPatternMultiStem` for a track, call `onDriftInputsChanged`; `StreamedSetupPublisher.wantsDrift` gets the aggregate through a new non-defaulted `multiStem: Bool` parameter on `invalidate(track:userParams:multiStem:)` / `publishAll` (engine passes `pending.anyPatternMultiStem(track:)`; non-defaulted so the compiler finds every caller). `playingNotes` (A9 phase 1) takes the union of the notes the track plays over all 16 patterns.
- `RollHistory` pattern entries keyed `"\(pattern):\(track)"` internally; public API gains `pattern:` parameters; callers pass `selectedPattern`.
- New Pattern / Init (`clearAll`, `applyDefaults`, `newPattern`) resets the bank per R9 and selects 0.
- [ ] **Step 1: Failing tests:** `padClickDefaultSelectsAndQueuesWhilePlaying`, `optionClickSelectsOnly`, `selectOnlyModeSwapsClicks`, `stoppedClickOnlySelects`, `switchDoesNotMoveSelection` (queue 2 by plain click, Option-select 5, let the switch fire: playing 2, selected 5), `stopDropsQueue`, `playStartsSelected`, `editQueuedPatternPlaysAfterSwitch` (Review Focus), `copyPasteClearWholePattern` (rhythm and envelope hits), `newPatternClearsAllSixteen`, `rollHistoryPerPattern` (Randomise / Mutate / Back change only the selected pattern; Back after switching patterns restores that pattern's own roll), `pasteMultiStemPatternRepublishesDriftSetup` (assert on `streaming.lastSetups` / the publisher, not a hand-built setup — gotcha).
- [ ] **Step 2-4:** run fails, implement, `swift test --filter PatternSelectionTests` and full suite green.
- [ ] **Step 5:** Commit `feat: select, queue, copy, paste and clear patterns`.

### Task 5: Undo across patterns and the two preferences

**Files:**
- Modify: `Sources/GroovyBox/Models/PatternHistory.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`recordEdit`, undo / redo, track paste), `Sources/GroovyBox/Models/Preferences.swift`, `Sources/GroovyBox/Views/PreferencesView.swift`
- Test: `Tests/GroovyBoxTests/PatternUndoTests.swift`, `Tests/GroovyBoxTests/PreferencesTests.swift` (extend, or the existing preferences test file)

**Interfaces:**
- Produces (R12): `PatternHistoryEntry.pattern: Int?` (the pattern its `tracks` belong to; set to `selectedPattern` whenever `tracks` is non-empty, kit edits included; nil only when the entry has no rhythm) and `wholePattern: (index: Int, rhythm: PatternRhythm, envelopeHits: [Set<EnvelopeHit>])?` stored as a struct `WholePatternState`; undo / redo of an entry whose pattern is not selected selects it first (`patternView.selectPattern`), *then* computes the inverse and restores; redo's inverse records the same pattern. Undo / redo of a whole-pattern entry republishes the envelope configs and calls `onDriftInputsChanged` for tracks whose multi-stem aggregate changed. `PatternHistory.breakCoalescing()` (public, calls `resetCoalescing`), called by `PatternView.selectPattern` through the engine. Using Task 4's enums: `Preferences.patternPadClick` / `.trackPaste` persisted like the other `Preferences` keys (defaults `.selectAndQueue`, `.rhythmAndSound`), shown in the Preferences window Sequencer area with labels "Pattern pad click" ("Select and queue" / "Select only") and "Track paste" ("Rhythm and sound" / "Rhythm only"). The engine reads them through injectable closures (`padClickMode`, `trackPasteMode`) wired in the app to `Preferences.shared`.
- [ ] **Step 1: Failing tests:** `undoInOtherPatternSelectsIt` (edit pattern 3, select 7, Cmd+Z -> selected 3, edit gone, pattern 7 untouched), `redoReselects`, `wholePatternPasteIsOneUndoStep`, `clearWholePatternUndoRestoresHits`, `kitEditsStayInHistory` (choke group change in pattern 3, select 7, undo: choke group restored, selection moves to 3, pattern 7's kick rhythm byte-identical), `coalescingBreaksOnPatternSwitch` (length drag in pattern 3, select 4, drag again within 1 s: two undo steps, pattern 4's rhythm mode not taken from pattern 3), `trackPasteRhythmAndSoundChangesKit`, `trackPasteRhythmOnlyKeepsKit` (Review Focus), preferences round-trip through `UserDefaults` (this is what the Done when's "round-trip through ... the session" means for preferences; they are not stored in `.groovy` files) (suite with a private defaults domain as the existing preference tests do).
- [ ] **Step 2-4:** fail, implement, filter + full suite green.
- [ ] **Step 5:** Commit `feat: one undo history across patterns, pad-click and paste prefs`.

### Task 6: Presets, session and export

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift`, `Sources/GroovyBox/Sequencer/PatternView.swift` (`loadPreset`), `Sources/GroovyBox/Models/SessionPersistence.swift` (if it needs anything beyond `GroovyPreset`), `Sources/GroovyBox/Export/ExportSnapshot.swift`, `Sources/GroovyBox/Export/OfflineRender.swift`, `Sources/GroovyBox/Export/MIDIExporter.swift`, `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`makeExportSnapshot`)
- Test: `Tests/GroovyBoxTests/PatternPresetTests.swift`, export tests

**Interfaces:**
- Produces: `struct PatternPreset: Codable { var tracks: [TrackRhythmPreset] }`, `struct TrackRhythmPreset: Codable` with the rhythm fields as `TrackPreset` writes them (steps, velocities, notes, patternOffset, rhythmMode, length, resetAtMaster, stemA, stemB, manualSteps if `TrackPreset` stores them — match whatever `loadPreset` restores today); `GroovyPreset.patterns: [PatternPreset]?`, `selectedPattern: Int?`; `tracks` carries pattern 1's rhythm (R7); envelope hits carry `pattern`. Load (review I8): first reset the bank and set `selectedPattern = 0` *without* storing the old working copy, then read `tracks` into pattern 1, then apply `patterns` (nil -> 15 empty, R9; otherwise pad / truncate to 16), then select the clamped `selectedPattern`. `stepCount` is written from pattern 1. While playing, the load queues the loaded selected pattern (R13). Export snapshot keeps `selectedPattern` and sets `queuedPattern = -1` (R13); `OfflineRender` resets its position with `pattern: selectedPattern` and re-prepares every derived pattern (clamped, silent) so its bank row matches; the silent tail pattern silences the bank row it plays. MIDI exports the selected pattern.
- [ ] **Step 1: Failing tests:** `allSixteenPatternsRoundTrip` (distinct content in each, selected 9, envelope hit in pattern 4: encode, decode, load into a new engine, every `patternRhythm(i)` equal, selected 9); `oldFileOpensAsPattern1BitIdentical` (an existing pre-patterns fixture / JSON from the tests renders bit-identically to its render before this item — reuse the existing old-session identity guard and assert 15 empty patterns); `factoryPresetsStillLoadAndRender` (existing test stays green); `sessionRoundTripsPatterns` (SessionPersistence save / restore into a fresh engine); `malformedPatternsClamp` (Review Focus); `exportRendersSelectedPattern` (selected pattern 3 with distinct hits: the export equals rendering with pattern 3 copied into pattern 1 of a fresh session); `midiExportsSelectedPattern`; `exportIgnoresQueue`; `openWhilePlayingQueuesLoadedPattern`; `selectingPadDoesNotMarkUnsaved` (R16).
- [ ] **Step 2-4:** fail, implement, filter + full suite green.
- [ ] **Step 5:** Commit `feat: save, load and export the pattern bank`.

### Task 7: Pattern pad strip, menus and keys

**Files:**
- Create: `Sources/GroovyBox/Views/PatternPadStrip.swift`, `Sources/GroovyBox/Models/PatternPadModel.swift` (pure state per pad, testable)
- Modify: `Sources/GroovyBox/ContentView.swift` (strip between toolbar and grid), `Sources/GroovyBox/Views/PatternCommands.swift` (Edit menu: Copy Pattern / Paste Pattern / Clear Pattern; rename track item to "Clear Track"; pattern previous / next / queue keys per R8), the grid playhead (`SequencerGrid` / row views: hide when selected != playing, R10), `docs/UI_GUIDELINES.md`
- Test: `Tests/GroovyBoxTests/PatternPadModelTests.swift`

**Interfaces:**
- Produces: `struct PatternPadModel: Equatable { let index: Int; let isPlaying, isQueued, isSelected, hasContent: Bool; var accessibilityLabel: String }` with `static func pads(playing: Int, queued: Int, selected: Int, content: [Bool]) -> [PatternPadModel]` (queued shown only when `queued >= 0 && queued != playing`); label e.g. "Pattern 3, queued, selected" (parts in the order playing, queued, selected, empty when no content). Colours from theme tokens per `docs/UI_GUIDELINES.md` (playing green family, queued a contrasting token, blinking via `TimelineView`/animation that respects Reduce Motion; selected an outline ring; content dot; empty dimmed). Context menu per pad: Copy Pattern, Paste Pattern, Clear Pattern. Option detection via `NSEvent.modifierFlags` at click.
- [ ] **Step 1: Failing tests:** pad model states for playing/queued/selected coincidences, queued == playing shows not queued, labels, menu titles in `PatternCommands` (if testable as constants); the grid key handlers leave Cmd+Return, Cmd+[ and Cmd+] alone (`KeyboardNavigation` returns `.ignored` for them, so Return on the grid still toggles only without Command).
- [ ] **Step 2-4:** fail, implement, `swift build`, filter + full suite green. Launch is manual (hand check).
- [ ] **Step 5:** Commit `feat: pattern pad strip, Edit menu pattern items and keys`.

### Task 8: Manual, docs, release note, Xcode project

**Files:**
- Create: `Sources/GroovyBox/Manual/Pages/PatternsPage.swift` (Part 1, plain language: what a pattern holds, the pads, queued switching, editing the next pattern, copy / paste / clear, Stop / Play, undo across patterns), register it in `ManualBook` and wherever pages are listed.
- Modify: `GridPage.swift`, `PresetsSessionsPage.swift`, `PreferencesPage.swift`, `KeyboardShortcutsPage.swift` (R8 keys, "Clear Track"), `README.md`, `TODO.md` (remove / tick the v1.x "Support for multiple patterns and a pattern sequencer" backlog line per the design; queue tick is done at squash), `docs/testing.md` (new suites), `docs/UI_GUIDELINES.md` (pad strip convention if not done in Task 7), `docs/engines/MODULATION.md` (selected hits per pattern), design status line ("Status: built 2026-12-06, plan `...-plan.md`"), `GroovyBox.xcodeproj` via `xcodegen generate` (new files).
- Release note (R15): no code change; the controller puts the line in the batch report.
- [ ] **Step 1:** `swift test --filter Manual` green (completeness, links resolve).
- [ ] **Step 2:** `xcodegen generate`; `git status` shows the project changed with the new files.
- [ ] **Step 3:** Commit `docs: patterns manual page, shortcuts, release note`.
