# File > New Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** One command, File > New Pattern (Cmd+N, with a confirmation), that stops playback and resets the whole session to exactly what a first launch with Startup = "Blank pattern" gives, keeping every preference, the master volume and the track clipboard.

**Architecture:** Swift only, UI thread. A blank `GroovyPreset` built by the launch seed itself (`PatternView.applyDefaults` on a throwaway `PatternView`) is loaded through the existing load path (`SessionPersistence.applyLoaded`, from `fix/master-bus-persist`) inside one `patternView.batch`; a shared `SequencerEngine.finishLoad()` clears the histories, bumps the pattern revisions and republishes setups for both Open and New. A `FileCommands` group replaces SwiftUI's New Window with New Pattern and shows an `NSAlert`. No C++ change, no render-callback change, no file-format change.

**Tech Stack:** Swift 6, SwiftUI `Commands`, AppKit `NSAlert`, Swift Testing (`@Suite`, `@Test`, `#expect`), `Preferences.makeForTesting(suiteName:)`, the `AudioThreadSafetyTests` malloc counter (`gdsp_malloc_counter_begin` / `_end`).

**Spec:** `docs/plans/2026-10-28-file-new-design.md` (approved 2026-10-28; "Definition of blank" table, "The command", Undo, Transport, Audio-thread safety, Architecture 1-6, Tests, Decisions on the open questions).

## Global Constraints

- **Naming:** "Polytope" and "Pattern" in user-facing strings (menu item "New Pattern", alert title "Start a new pattern?"); "GroovyBox" in code. Never touch the bundle id, the session folder or the `.groovy` extension.
- **Blank is the launch seed.** `GroovyPreset.blank(preferences:)` must call `PatternView.applyDefaults(_:)`, never re-list its values; the equivalence test in Task 4 is the contract.
- **Publish rule:** every pattern mutation of New runs inside one `patternView.batch { ... }`, so the callback sees the old pattern or the blank one, never a mix (CLAUDE.md "Audio pipeline"). Wrap any new multi-setter path in `batch`.
- **No audio-thread changes:** nothing in `SequencerCallback.swift`, `renderBlock`, `Sources/GroovyDSP/` or `warmAudioThreadGlobals`. Delay / reverb / stutter resets run only while the transport is stopped. `AudioThreadSafetyTests` stay green in every task.
- **Preferences are kept:** New reads `Preferences` and never writes it. `masterVolume`, the clipboard, saved sounds and files on disk are untouched.
- **Decisions (user, 2026-10-28):** always blank (Startup mode and default-preset bookmark ignored); names and colours reset; playback stops and does not restart; the alert has Cancel (default) and New Pattern (destructive) only.
- **Tests** check what the app actually publishes (`streaming.lastSetups`, `engine.lfos`, `persistedMasterBus()`), not hand-built copies (CLAUDE.md Gotchas). Tests use an isolated `Preferences.makeForTesting(suiteName:)`, never `.shared`.
- **Commits:** `feat:` / `fix:` / `refactor:` / `test:` / `docs:`, first line under 70 characters, no emojis, ending with exactly these two lines:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  `Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3`
- **Branch:** `feat/file-new`, rebased onto `main` after `fix/master-bus-persist` merges (Task 0). Do not push unless the user asks.

## Review Focus

1. The blank must equal a blank launch field for field, including the master bus (no `lim_ceiling` cached, so the preference ceiling holds) and the four LFOs (`applyLFOs` ignores a nil `lfos`, so the blank must carry them). Pinned by `newEqualsBlankLaunch` (Task 4).
2. One publish for the whole reset: `loadPreset` and the `setBPM` inside `applyLoaded` both publish; the outer `batch` must fold them. Pinned by `newPublishesOnce` (Task 4).
3. Open's stale algorithm controls: the `EditorPanel` controls are keyed on `rollHistory.patternRevision`, which Open does not bump today. Pinned by `openBumpsPatternRevisions` (Task 2), which fails before the fix.
4. Cmd+N must no longer open a second main window, and New must be disabled while a sheet, panel or modal is key, but not while a text field is being edited. Pinned by `newPatternEnabledGating` (Task 6) and the manual check (Task 7).

---

### Task 0: Rebase onto main after the master-bus merge (no code change)

**Files:** none modified.

- [ ] **Step 1: Confirm** `fix/master-bus-persist` is merged: `git log main --oneline | grep -i "master-bus"` shows "save master-bus dynamics and analog stages in presets" and "keep the safety ceiling out of master-bus saves". If not, stop and report; this plan needs it.
- [ ] **Step 2: Rebase:** `git -C /Users/grandcru/git/groovy-box-wt/file-new rebase main` (only docs commits are on the branch, so no conflicts are expected).
- [ ] **Step 3: Confirm the load path exists** with these exact shapes, and note any drift in the spec before going on:
  - `grep -n "static func applyLoaded" Sources/GroovyBox/Models/SessionPersistence.swift` -> `applyLoaded(_ preset: GroovyPreset, to engine: SequencerEngine, limiterCeiling: Float?)`
  - `grep -n "func applyMasterBus\|func persistedMasterBus\|masterBusLoadGeneration" Sources/GroovyBox/Sequencer/SequencerEngine.swift`
  - `grep -n "var masterBus: MasterBusPreset" Sources/GroovyBox/Models/GroovyPreset.swift`
- [ ] **Step 4: Run** `swift test` (green; about 10 s). Record the test count as the baseline. No commit.

### Task 1: The blank preset (`GroovyPreset.blank(preferences:)`)

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (split `from(patternView:engine:)`; add `blank(preferences:)`; add `LFOPersistedConfig.defaults`)
- Test: `Tests/GroovyBoxTests/NewPatternTests.swift` (new, `@Suite("New Pattern") @MainActor struct NewPatternTests`)

**Interfaces:**
- `static func from(patternView: PatternView, lfos: [LFOPersistedConfig], masterBus: MasterBusPreset?) -> GroovyPreset` (the body of today's `from`); `from(patternView:engine:)` becomes `from(patternView:, lfos: engine.persistedLFOConfigs(), masterBus: engine.persistedMasterBus())`.
- `extension LFOPersistedConfig { static func defaults(count: Int = 4) -> [LFOPersistedConfig] }`, each built from a fresh `LFO()` (all fields, `rateMode` / `division` / `phaseOffset` / `polarity` non-nil).
- `@MainActor static func blank(preferences: Preferences) -> GroovyPreset`: `let pv = PatternView(); pv.applyDefaults(preferences); var p = from(patternView: pv, lfos: .defaults(), masterBus: nil); p.name = nil; return p`. `masterFX` is `pv.trackFX(PatternView.masterFXKey)` (default) by construction.

- [ ] **Step 1: Write the failing tests** in `NewPatternTests`:
  - `blankListsEveryTrack`: `blank(preferences:)` has `tracks.map(\.name) == Const.tracks`, every `steps` all false, every `rhythmMode` Manual, `displayName` / `customColor` nil, `fx == TrackFXUIState()`.
  - `blankFollowsPreferences`: with `makeForTesting(suiteName: "NewPatternTests.prefs")` set to BPM 97, groove "Straight", 32 steps, `defaultEngineByTrack["kick"] = "Waveguide"`, track gain 0.7, spread 0.3, drift 0.05: the preset carries exactly those values, and kick's `synthParams` equal `WaveguideEngine().defaultParams`.
  - `blankLFOsAreDefault`: `lfos?.count == 4`, each disabled, 1 Hz, sine, `.free`, `.quarter`, phase 0, `.bipolar`, no bindings.
  - `blankHasNoNameOrMasterBus`: `name == nil`, `masterBus == nil`, `masterFX == TrackFXUIState()`.
  - `fromSplitIsUnchanged`: for a dirtied engine, `from(patternView:engine:)` encodes to the same JSON as before the split (compare against `from(patternView:lfos:masterBus:)` with the engine's values).
- [ ] **Step 2: Run** `swift test --filter NewPatternTests` and see them fail to compile (`blank` / `defaults` missing).
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** `swift test --filter NewPatternTests`, `swift test --filter PresetTests`, `swift test --filter SessionPersistenceTests`, `swift test --filter MasterBusPersistenceTests` (green).
- [ ] **Step 5: Commit** `feat: blank pattern preset from the launch seed`.

### Task 2: `finishLoad()` and Open's stale pattern revisions

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (add `openLoaded(_:fallbackName:)` and `finishLoad()`)
- Modify: `Sources/GroovyBox/ContentView.swift` (`openPreset` calls `engine.openLoaded`)
- Modify: `Sources/GroovyBox/Models/RollHistory.swift` (only if a `bumpAllPatternRevisions(tracks:)` helper reads better than a loop)
- Test: `Tests/GroovyBoxTests/NewPatternTests.swift`

**Interfaces:**
- `func openLoaded(_ preset: GroovyPreset, fallbackName: String?, limiterCeiling: Float?)`: `SessionPersistence.applyLoaded(...)`, the `presetName` fallback, then `finishLoad()`. `ContentView.openPreset` keeps the panel and the decode, and passes `GroovyPreset.displayName(for: url)` and `Preferences.shared.safetyClipCeiling`.
- `func finishLoad()`: `rollHistory.clearAll()`, `rollHistory.bumpPatternRevision(track:)` for every `Const.tracks` entry, `patternHistory.clear()`, `republishAll()`.

- [ ] **Step 1: Refactor first, no behaviour change.** Move Open's post-decode lines from `ContentView.openPreset` into `openLoaded`, with `finishLoad()` holding exactly today's three calls (`rollHistory.clearAll()`, `patternHistory.clear()`, `republishAll()`). Run `swift test` (green).
- [ ] **Step 2: Write the failing test** `openBumpsPatternRevisions`: engine with `attachSetupPublisher()`; record `rollHistory.patternRevision(track:)` for every track; `openLoaded(<a preset from a dirtied second engine>, fallbackName: "x", limiterCeiling: nil)`; expect every revision greater than before. Also `openClearsHistories`: after a `toggleCell` and a roll, `patternHistory.canUndo` is false and `rollHistory.canPopPattern(track:)` / `canPopSound(track:)` are false after `openLoaded`.
- [ ] **Step 3: Run** `swift test --filter NewPatternTests/openBumpsPatternRevisions` and see it **fail** (revisions unchanged).
- [ ] **Step 4: Add** the revision bump to `finishLoad()`.
- [ ] **Step 5: Run** `swift test --filter NewPatternTests` and `swift test` (green).
- [ ] **Step 6: Commit** `fix: reload algorithm controls after opening a preset` (body: the editor's controls are keyed on the pattern revision, which Open did not bump; Open now goes through `openLoaded` / `finishLoad`, which New reuses).

### Task 3: `clearFXTails()` for the stopped engine

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (split the private `resetFXState()`: its stutter clearing, delay `reset()` and reverb `reset()` become `func clearFXTails()`, documented "transport stopped only"; `resetFXState()` calls `clearFXTails()` and keeps the filter priming)
- Test: `Tests/GroovyBoxTests/NewPatternTests.swift`

- [ ] **Step 1: Write the failing test** `clearFXTailsSilencesDelay`: a track with a long delay (feedback high, `setTrackDelay`), `prepareTransport(limiterCeiling: nil)` and `renderBlock` for a few blocks over a one-hit pattern (the `AudioThreadSafetyTests` harness pattern: `warmAudioThreadGlobals`, `attachSetupPublisher`, `publishAll` synchronously); then publish an empty pattern, call `clearFXTails()`, `prepareTransport` again and render one block: peak below -90 dBFS. Without the call the same render carries the echo (assert that too, so the test proves the tail existed).
- [ ] **Step 2: Run** `swift test --filter NewPatternTests/clearFXTailsSilencesDelay` and see it fail to compile.
- [ ] **Step 3: Implement** the split.
- [ ] **Step 4: Run** `swift test --filter NewPatternTests`, `swift test --filter Export` (the offline export path still uses `resetFXState`), `swift test --filter AudioThreadSafetyTests` (green).
- [ ] **Step 5: Commit** `refactor: clearFXTails for resets while stopped`.

### Task 4: `SequencerEngine.newPattern(preferences:)`

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (add `newPattern(preferences:)`)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`PatternHandoff`: a `#if DEBUG var publishCountForTesting: Int` incremented in `publish`, read only by tests)
- Test: `Tests/GroovyBoxTests/NewPatternTests.swift`

**Interfaces:**
- `func newPattern(preferences: Preferences)`, UI thread:
  1. `if isPlaying { stop() }`; `modAssign.cancel()`;
  2. `patternView.masterFXBypassed = false`;
  3. `patternView.batch { SessionPersistence.applyLoaded(.blank(preferences: preferences), to: self, limiterCeiling: preferences.safetyClipCeiling) }`;
  4. `finishLoad()`; 5. `clearFXTails()`.

- [ ] **Step 1: Write the failing tests** (helper `dirty(_ engine:)` sets every row of the spec's table to a non-default value: steps, Euclid mode on one track, 24 steps, BPM 150, a groove, an engine switch with a moved param, gain / pan / spread / drift, mute and solo, display name, colour, track FX (filter on, delay on), master FX, master BYPASS, `applyMasterBus` with compressor and tape changes and `lim_ceiling` -2, LFO 1 enabled with a synth binding and a FX binding, `presetName`, a roll, an undoable edit, assign-mode on LFO 2):
  - `newEqualsBlankLaunch`: engine A = `SequencerEngine()` + `applyPreferences(prefs)` + `patternView.applyDefaults(prefs)`; engine B = the same + `dirty` + `newPattern(preferences: prefs)`. `GroovyPreset.from(patternView:engine:)` of A and B encode to equal JSON; `A.persistedMasterBus() == B.persistedMasterBus()`; `B.patternView.windowTitle == "Polytope"`.
  - `newKeepsPreferencesAndMonitor`: with a non-factory prefs suite (BPM 97, 32 steps, ceiling -1.0), set `masterVolume = 0.42` and a clipboard (`copyTrack`); after New: BPM 97, 32 steps, `masterVolume == 0.42`, `canPaste`, the limiter's ceiling is -1.0 dB (`masterBusChain` limiter), and every `Preferences` value read back is unchanged.
  - `newResetsSessionFlags`: `masterFXBypassed` false, `modAssign.assigningLFO == nil`, `patternHistory.canUndo / canRedo` false, roll step-back empty, every pattern revision bumped.
  - `newStopsTransport`: set `isPlaying = true` (no device needed: `stop()` is safe without a source node), call New, expect `isPlaying == false` and `currentStep == -1`.
  - `newPublishesOnce`: read `patternView.handoff.publishCountForTesting`, call New, expect exactly +1.
  - `newResetsEnginesAndLFOs`: after `attachSetupPublisher()` and New, `streaming.lastSetups` holds each track's default engine; every `lfos[i].bindings` is empty and disabled.
- [ ] **Step 2: Run** `swift test --filter NewPatternTests` and see them fail (no `newPattern`).
- [ ] **Step 3: Implement** `newPattern` and the debug publish counter.
- [ ] **Step 4: Run** `swift test --filter NewPatternTests` (green). If `newEqualsBlankLaunch` differs, diff the two JSON strings in the failure message; fix the blank or the load path, never the test's reference engine.
- [ ] **Step 5: Run** `swift test` (green).
- [ ] **Step 6: Commit** `feat: newPattern resets the session to a blank launch`.

### Task 5: Audio-thread safety after New

**Files:**
- Test: `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`

- [ ] **Step 1: Write the test** `firstBlockAfterNewNoAlloc`: build the harness engine, `dirty` it (LFO with bindings, delay on), call `newPattern(preferences:)` with a test suite, set a few steps on the blank, `prepareTransport(limiterCeiling: nil)`, then `gdsp_malloc_counter_begin()` / one `renderBlock` / `gdsp_malloc_counter_end()` == 0, and again for a second block. (This should pass on first run; it guards the rule that New adds nothing to the callback. If it fails, the fault is in New's state, not the test.)
- [ ] **Step 2: Run** `swift test --filter AudioThreadSafetyTests` (green).
- [ ] **Step 3: Commit** `test: no allocation on the first block after New`.

### Task 6: File > New Pattern command and confirmation

**Files:**
- Create: `Sources/GroovyBox/Views/FileCommands.swift` (`struct FileCommands: Commands`, `enum NewPatternAlert`)
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift` (`.commands { PatternCommands(engine: engine); FileCommands(engine: engine) }`)
- Test: `Tests/GroovyBoxTests/NewPatternTests.swift`

**Interfaces:**
- `static func newPatternEnabled(isReady: Bool, modalSessionRunning: Bool, keyWindowIsSheetOrPanel: Bool) -> Bool` = `isReady && !modalSessionRunning && !keyWindowIsSheetOrPanel` (a text field being edited does not disable it), plus a no-argument overload reading `NSApp` like `PatternCommands.forwardsToResponderChain()`. Menu enabled state follows `ForwardingWatch`'s window-update refresh (extend it with an observed `newPatternBlocked` flag, written only on change).
- `CommandGroup(replacing: .newItem) { Button("New Pattern") { confirmAndRun() }.keyboardShortcut("n", modifiers: .command).disabled(...) }`. This removes SwiftUI's New Window.
- `enum NewPatternAlert { static let title = "Start a new pattern?"; static func message(presetName: String?) -> String; @MainActor static func make(presetName: String?) -> NSAlert }`: message "This clears the steps, sounds, FX, LFOs, mixer and master bus. Save first to keep this pattern." or, with a non-empty trimmed name, "... Save first to keep \"<name>\"."; buttons added in order "Cancel" (first: default, Return; NSAlert maps Escape to "Cancel") then "New Pattern" with `hasDestructiveAction = true`; style `.warning`.
- `confirmAndRun()`: re-checks `newPatternEnabled()` at click time; if `WeakWindowRef.main.window` is visible, `beginSheetModal(for:)`, else `runModal()`; on `.alertSecondButtonReturn` calls `engine.newPattern(preferences: .shared)`.

- [ ] **Step 1: Write the failing tests:**
  - `newPatternEnabledGating`: not ready -> false; modal -> false; sheet or panel key -> false; ready with nothing else -> true.
  - `newPatternAlertCopy`: `title`; `message(presetName: nil)` and `message(presetName: "  ")` give the generic text; `message(presetName: "Dub 1")` names it; `make(presetName:)` has buttons `["Cancel", "New Pattern"]`, the second destructive. No emojis, "Polytope" voice (plain, no exclamation marks).
- [ ] **Step 2: Run** `swift test --filter NewPatternTests` and see them fail to compile.
- [ ] **Step 3: Implement** `FileCommands.swift` and wire it in `GroovyBoxApp`.
- [ ] **Step 4: Run** `swift test` (green) and `swift build`.
- [ ] **Step 5: Regenerate the Xcode project:** `xcodegen generate` (new source file), and confirm `GroovyBox.xcodeproj` lists `FileCommands.swift`; commit the project with this task.
- [ ] **Step 6: Commit** `feat: File > New Pattern with a confirmation`.

### Task 7: Manual check in the app (no code change)

- [ ] **Step 1: Run** `swift run` and hand this checklist to the user (nobody claims to have run it):
  - File menu shows "New Pattern  Cmd+N"; "New Window" is gone; Cmd+N while the Mixer or LFO Routing window is key shows the alert (as a sheet on the main window, or app-modal if the main window is closed).
  - Return and Escape cancel; New Pattern clears everything in the spec's table while playing (playback stops), with the editor open on Sound, FX (track and MASTER, DYNAMICS and analog panels open) and the algorithm controls, the Mixer and LFO Routing open: every view shows the blank values without reopening.
  - Cmd+N during a track rename shows the alert; with the Export sheet or a Save / Open panel up, New Pattern is greyed.
  - Undo is disabled after New; Copy Track before New, Paste Track after it still works.
  - Quit and relaunch with Startup = "Last pattern": the blank session comes back. Open a preset after New: the algorithm controls show the preset's settings (the Task 2 fix).

### Task 8: Docs

**Files:**
- Modify: `TODO.md` (tick the "Clear everything / New" item: "Done 2026-10-xx: File > New Pattern (Cmd+N) ..." with the spec and plan paths, the decisions, and the Open revision fix)
- Modify: `README.md` ("Controls": a row "New Pattern (Cmd+N) | Stop and reset the session to a blank pattern (preference defaults); preferences, master volume and the track clipboard stay; asks first"; the Undo row: "cleared when a preset opens or on New Pattern")
- Modify: `docs/UI_GUIDELINES.md` ("Keyboard shortcut convention": Cmd+N as a File-menu command, not a toolbar button; a short "Destructive confirmations" convention: `NSAlert`, sheet on the main window when visible, Cancel first and default, the destructive button named after the action with `hasDestructiveAction`)
- Modify: `docs/testing.md` (coverage map: `NewPatternTests` and the new `AudioThreadSafetyTests` case)
- Modify: `docs/plans/2026-10-28-file-new-design.md` (Status `implemented 2026-10-xx on feat/file-new (plan: ...)`; a short Results section: test names, deviations from the spec if any)

- [ ] **Step 1: Update** the docs above from what was built.
- [ ] **Step 2: Run** `swift test` once more (green), and check `git diff --stat` touches only the listed docs.
- [ ] **Step 3: Commit** `docs: File > New Pattern`.

---

## Self-review notes

- Spec coverage: Definition of blank -> Tasks 1 and 4 (`newEqualsBlankLaunch` covers every reset row; `newKeepsPreferencesAndMonitor` the kept rows; `newResetsSessionFlags` the non-file rows); The command -> Task 6 (+ Task 7 by hand); Undo -> Tasks 2 and 4 (histories cleared); Transport -> Task 4 (`newStopsTransport`); Audio-thread safety -> Task 4 (`newPublishesOnce`), Task 3 (tails reset only while stopped), Task 5 (no allocation); Architecture 1 -> Task 1, 2 -> Task 4, 3 -> Task 2, 4 -> Task 6, 5 -> Task 7, 6 -> untouched; Docs -> Task 8.
- Names used across tasks: `GroovyPreset.blank(preferences:)`, `GroovyPreset.from(patternView:lfos:masterBus:)`, `LFOPersistedConfig.defaults(count:)`, `SequencerEngine.openLoaded(_:fallbackName:limiterCeiling:)`, `finishLoad()`, `clearFXTails()`, `newPattern(preferences:)`, `PatternHandoff.publishCountForTesting`, `FileCommands.newPatternEnabled(...)`, `NewPatternAlert.title / message(presetName:) / make(presetName:)`, test helper `dirty(_:)`.
- Risks: (1) the plan depends on `fix/master-bus-persist`; if `applyLoaded` or `applyMasterBus` change shape in that merge, Task 0 Step 3 catches it and the interfaces here follow the merged code; (2) `stop()` touches `AVAudioEngine` in unit tests; if it misbehaves without a device, `newStopsTransport` sets up with `isPlaying = true` only and `newPattern` must guard on `sourceNode` as `stop()` already does; (3) `CommandGroup(replacing: .newItem)` removes New Window for good; the LFO window's "+ Add binding" still reopens the main window through `openWindow(id: "main")` (Task 7 checks it); (4) the alert's enabled state needs a window-update refresh like `ForwardingWatch`, or the menu can lag focus; the click-time re-check is the backstop.
