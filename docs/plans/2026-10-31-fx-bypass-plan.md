# FX Bypass Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The FX panel's BYPASS button acts on the lane the panel shows (the selected track in TRACK view, the master in MASTER view). Each track and the master have their own session-only bypass. A bypassed lane is marked with the same stripes-and-balloon look in the FX panel, the step grid and the Mixer. Track delay and reverb tails ring out.

**Architecture:** The bypass flags live on `PatternView` (observable, UI only). `SequencerEngine` is the single gate. Its four FX setters (`setTrackFX`, `setTrackDelay`, `setTrackReverb`, `setMasterFX`) read the flags and never let a bypassed lane through, so every push path is covered: knobs, pills, assign auto-enable, BPM resync, loads and sound presets. Filter, crush and stutter are bypassed with `FXState.bypassed()` (the three on-flags off, everything else kept, as the master does today). Delay and reverb get a ramped input send in a new `FXSendGate` owned by `DelayProcessor` / `ReverbProcessor`: out = E(g·x) + (1 − g)·x. The effect keeps running, so the tail rings out, and the dry signal passes at unity. One shared `bypassedLook` view modifier draws the look.

**Tech Stack:** Swift 6, SwiftUI `@Observable`, Accelerate / vDSP, Swift Testing (`@Suite`, `@Test`, `#expect`).

**Spec:** `docs/plans/2026-10-31-fx-bypass-design.md` (approved 2026-10-31). The spec is binding. This plan settles its "Left to the builder" items (below).

## Global Constraints

- macOS 14+, Swift 6, no dependencies. Naming: "Polytope" in user-facing text, GroovyBox in code. No emojis anywhere.
- **Audio thread** (CLAUDE.md): nothing may allocate, lock or bridge to ObjC. All scratch is allocated at init, and `FXSendGate` buffers are `GDSP_MAX_FRAMES` long. The callback reads no `@Observable` state that is new. The flags live on `PatternView` and only UI-thread engine setters read them. The gate's target is a plain `Float` on the processor, written on the UI thread and read on the audio thread. This is the same accepted posture as `updateParams`, and the type comment in `DelayEffect.swift` explains it.
- **Layer rule exception (spec, flagged):** the send ramp is new per-sample work in the Swift FX pass. It is limited to one vDSP ramp, multiply and add per processor per block. It runs only while a send is closed or ramping; an open, settled send takes a branch and does no work. The `FXSendGate` header comment says it moves to C++ with delay and reverb (TODO.md). Verify with `AudioThreadSafetyTests` and the release bench (Task 4).
- **No click, no reset:** bypass never calls `updateType(0)` or `reset()`. Filter model, slope, bass and voice are kept (`bypassedFXState()`'s rule). The send ramps over 5 ms.
- **Settings never lost:** bypass writes no `TrackFXUIState`. Un-bypass re-pushes the UI state with `applyTrackFX(index:)` / `setMasterFX`.
- **Not saved:** `GroovyPreset` and `SessionPersistence` are unchanged. Pattern load (every `SessionPersistence.applyLoaded`: Open, last session, default preset, New Pattern) clears every bypass. A sound preset load keeps it. Undo and redo do not touch it.
- **UI:** `docs/UI_GUIDELINES.md` tokens. `Font.mono(...)` only. The balloon is `theme.destructive` with `.black` text (the "Foreground contrast on themed fills" rule). Every tooltip uses `.tooltip(_:)`. No new key handlers in the grid.
- **Xcode project:** every new file under `Sources/GroovyBox/` needs `xcodegen generate`, with the regenerated `GroovyBox.xcodeproj` in the same commit. Tests are not in the Xcode project.
- **Commits:** `feat:` / `test:` / `refactor:` / `docs:`, first line under 70 characters, ending with exactly:
  `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`
  `Claude-Session: https://claude.ai/code/session_01HiGG4KQyfgyzwJPQfmYSW3`
- **Branch:** `feat/fx-bypass` in `/Users/grandcru/git/groovy-box-wt/fx-bypass`. Do not push.

## Decisions on "Left to the builder" (and others this plan makes)

1. **Where the flags live:** on `PatternView`. The existing `var masterFXBypassed: Bool` stays. Add `var fxBypassedTracks: Set<String>` (track ids such as `"kick"`, never labels), plus `enum FXBypassScope: Hashable { case master; case track(String) }` and `func isFXBypassed(_ scope: FXBypassScope) -> Bool`. Every UI caller changes the flags through `SequencerEngine.setFXBypassed(_:scope:)` / `toggleFXBypass(_:)`, which also re-push. Tests may set `masterFXBypassed` directly, as the existing ones do.
2. **How delay and reverb are silenced:** with an input send gate, not type 0 and not a wet-level path. Type 0 rebuilds the effect and cuts the tail. A wet-level path would mute the tail too. The gate computes out = E(g·x) + (1 − g)·x. All 11 effects mix as `dry·(1 − mix) + wet·mix`, which is linear in the dry input. So the dry signal crossfades from its unbypassed level to unity, and the tail E(0) keeps ringing. With silent input, gated and ungated outputs are bit-identical, and Task 1's tests rely on this.
3. **Ramp:** 5 ms, linear. `FXSendGate.rampSamples(sampleRate:)` gives `Int((Double(sampleRate) * 0.005).rounded())`, which is 221 at 44.1 kHz. The gain is clamped to [0, 1].
4. **The send is settled while the callback is not running.** `prepareTransport` and `clearFXTails` (through processor `reset()`) snap gain to target. A bypass set while stopped is therefore silent from the first block, with no 5 ms leak.
5. **The look:** stripes at 45 degrees, 1.5 pt lines every 6 pt, `theme.destructive.opacity(0.22)`, clipped to the host's corner radius, with `allowsHitTesting(false)`. The balloon is a 16 pt circle in `theme.destructive`, offset (+6, −6) from the top-right corner. It holds "M" (`.mono(.caption2, weight: .bold)`, `.black`) or the SF Symbol `nosign` at the same font. The FX panel group dims to opacity 0.45. The grid cell and the Mixer strips do not dim, so they never read as muted. The overlays are always present, with their opacity switched, so toggling bypass never rebuilds the knobs (view identity stays stable).
6. **Copy** (pinned in Task 5 tests; one-line changes if the user prefers other wording):
   - Button tooltip, master: `"Bypass the master FILTER, CRUSH and STUTTER"` / `"Enable the master FILTER, CRUSH and STUTTER"`. Naming the sections fixes the original TODO complaint.
   - Button tooltip, track: `"Bypass all \(name) FX"` / `"Enable all \(name) FX"`, where `name` is `patternView.displayName(for:)` (the label the grid shows, e.g. "KICK" or a user's "Boom"). A possessive ("the kick's") breaks on user names, so it is not used.
   - Balloon accessibility: `"Master FX bypassed"` / `"\(name) FX bypassed"`.
7. **Mixer:** the look covers the whole channel strip (track: `nosign`) and the whole master strip ("M").
8. **The MASTER button's "M" balloon** shows whenever the master is bypassed, in both views. The spec requires it in TRACK view, and in MASTER view it repeats the sections' balloon.
9. **Pattern-load reset point:** the first line of `SessionPersistence.applyLoaded`, via `engine.clearAllFXBypass()`. Today File > Open keeps the master bypass, so this is a deliberate behaviour change per Behaviour 7. `newPattern` drops its own `masterFXBypassed = false`, because `applyLoaded` now does the reset. `MasterBypassLoadTests` stays. It calls `loadPreset` + `applyAllTrackFX` directly, so it now pins the gate on the load push path, and its suite comment says so.

## Review Focus

1. **Bypass set while stopped, then Play.** Expected: no echo of the first hit leaks into the delay. Pinned by `transportStartSettlesSends` (Task 3).
2. **Delay or reverb type changed while bypassed** (Mixer DLY / RVB pill, the section type chip, a sound preset). Expected: the new effect exists and stays silent, and the send stays closed. Pinned by `typeChangeKeepsSendClosed` (Task 1) and `mixerPillsWhileBypassedStaySilent` (Task 2).
3. **Switching the selected track, or TRACK / MASTER, while one lane is bypassed.** Expected: BYPASS lights only for the lane shown, and toggling it touches only that lane. Pinned by `bypassIsPerLane` (Task 2). The visual part is in the manual check (Task 8).
4. **Export while a track is bypassed.** Expected: the file matches what you hear (dry kick, no filter, no echo). Pinned by `exportHonoursTrackBypass` (Task 2).
5. **A renamed track.** Expected: the bypass follows the track id, and the tooltip and the balloon label use the new name. Pinned by `textUsesDisplayName` (Task 5) and `renameKeepsBypass` (Task 2).

---

### Task 0: Baseline (no code change)

- [ ] **Step 1: Run** `swift test`. Expected: green. Record the test count.
- [ ] **Step 2: Run** `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark` and record the "Waveguide" case's mean and max (its 2 FDN reverbs take the open-send path in Task 4). Run it twice to see the noise. Confirm `which xcodegen`. No commit.

### Task 1: `FXSendGate` and the processor send

**Files:**
- Create: `Sources/GroovyBox/DSP/FXSendGate.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift` (`DelayProcessor`), `Sources/GroovyBox/DSP/ReverbEffect.swift` (`ReverbProcessor`)
- Test: `Tests/GroovyBoxTests/FXSendGateTests.swift` (new, `@Suite("FX send gate") struct FXSendGateTests`)
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces (produces):**
- `final class FXSendGate` (imports Accelerate and GroovyDSP)
  - `init(capacity: Int = Int(GDSP_MAX_FRAMES), sampleRate: Int = Const.sampleRate)`: allocates `dryL`, `dryR`, `gain`, `oneMinusGain` (`capacity` floats each) and stores `rampSamples`.
  - `static func rampSamples(sampleRate: Int) -> Int`: the 5 ms ramp length (decision 3).
  - `var target: Float`: 1 open, 0 closed. Written on the UI thread.
  - `private(set) var current: Float`: the audio thread's gain at the end of the last block.
  - `func beginBlock(left: inout [Float], right: inout [Float], frameCount: Int) -> Bool`: audio thread. It snapshots `target`. It returns false and touches nothing when `current == 1 && target == 1`, or when `frameCount > capacity` (never true: the callback chunks at `GDSP_MAX_FRAMES` and export uses 512; document this). Otherwise it copies the dry signal. Settled closed (`current == 0 && target == 0`): it clears the buffers with `vDSP_vclr`. Otherwise it fills `gain` with `vDSP_vramp` (start `current + step`, step `±1/rampSamples`, then `vDSP_vclip` to [0, 1]), multiplies both channels, and sets `current = gain[frameCount - 1]`. Returns true.
  - `func endBlock(left: inout [Float], right: inout [Float], frameCount: Int)`: called only after `beginBlock` returned true. Settled closed: `vDSP_vadd` of the dry signal. Ramping: `oneMinusGain = 1 − gain` (`vDSP_vsmsa`), then `left += dryL · oneMinusGain` (`vDSP_vma`), and the same for right.
  - `func settle()`: `current = target`. Call it only when the callback is not using this gate, or from the audio thread itself.
- `DelayProcessor` / `ReverbProcessor`:
  - `let sendGate = FXSendGate()`. It belongs to the processor, not the effect, so `updateType` keeps it.
  - `func setSendOpen(_ open: Bool)`: UI thread, sets `sendGate.target`.
  - `var sendTarget: Float { sendGate.target }`, `var sendGain: Float { sendGate.current }`.
  - `process`: with no effect (type 0), `sendGate.settle()` and return. Otherwise `let gated = sendGate.beginBlock(...)`, `effect.process(...)`, `if gated { sendGate.endBlock(...) }`.
  - `reset()` also calls `sendGate.settle()`.

Helpers in the test file: `delayProcessor(type:)` and `reverbProcessor(type:)` build a processor from `TrackFXUIState` defaults with the type set (`delayParams(bpm: 120)` / `reverbParams`). `render(_ p, input: [Float], block: 512) -> [Float]` processes mono-duplicated stereo and returns the left channel. The signals are an impulse, then a 220 Hz sine at amplitude 0.5.

- [ ] **Step 1: Write the failing tests:**
  - `openSendIsUnchanged`: `DelayProcessor` type 1 against a bare `EuclideanDelay(sampleRate:)`, and `ReverbProcessor` type 1 against `FDNReverb(sampleRate:)`, with the same params and 1 s of the sine in 512-frame blocks. Expect a bit-identical output.
  - `bypassedOutputIsDryPlusSilentReference` (arguments: delay 1...5, reverb 1...6): P has `setSendOpen(false)` then `reset()`, and is fed the sine for 0.5 s. R is a fresh open processor of the same type, fed zeros. Expect `P.out[i] == x[i] + R.out[i]` within 1e-6.
  - `tailRingsOutAndResumesWithoutReset` (same arguments): P and R are fed the impulse and 0.3 s of the sine, open. Then both are fed zeros: P with `setSendOpen(false)` for 0.5 s, then `setSendOpen(true)` for 0.5 s. R stays open. Expect P equal to R within 1e-6 throughout, and P's RMS over the 0.5 s after bypass above 1e-4 (the tail is audible). For the delay types, also expect `P.type` unchanged.
  - `rampTakesFiveMilliseconds`: at 44.1 kHz, `FXSendGate.rampSamples(sampleRate: 44100) == 221`. After `setSendOpen(false)` and 64 frames, `0 < sendGain < 1`. After 221 frames in total, `sendGain == 0`. Reopening returns it to 1 after 221 more frames.
  - `noClickAtBypassEdges` (delay 1 and reverb 1, mix 0.5, the continuous sine): toggle closed, then open again 0.2 s later. Over each 221-sample ramp, the largest sample-to-sample step is at most 1.5 x the larger of the steady maximum steps in the 20 ms before the ramp and in the 20 ms after it.
  - `resetSnapsSend`: after `setSendOpen(false)` and `reset()`, `sendGain == 0` with no processing.
  - `typeChangeKeepsSendClosed`: `setSendOpen(false)`, then `updateType(2, ...)` (delay) or `updateType(3, ...)` (reverb). Expect `sendTarget == 0`, and the next 0.2 s of the sine to equal the dry input plus a silent reference, as above.
  - `typeZeroPassesAndSettles`: a type 0 processor with `setSendOpen(false)` passes the input bit-identically, and `sendGain == 0` after one block.
- [ ] **Step 2: Run** `swift test --filter FXSendGateTests`. Expected: it fails to compile (`FXSendGate` missing).
- [ ] **Step 3: Implement** `FXSendGate.swift`. Its header comment covers the formula, the linearity assumption (all effects mix `dry·(1 − mix) + wet·mix`; a new effect must keep that), the threading posture and the layer-rule exception. Then wire it into both processors.
- [ ] **Step 4: Run** `swift test --filter FXSendGateTests` (green), then `swift test --filter "DelayTests|ReverbTests|DelayWiringTests|AudioThreadSafetyTests"` (green), `xcodegen generate` and `swift build`.
- [ ] **Step 5: Commit** `feat: ramped input send on track delay and reverb`.

### Task 2: Bypass state and the engine gate

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (near `masterFXBypassed`, line ~150), `Sources/GroovyBox/Sequencer/FXState.swift`, `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (`bypassedFXState()`), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`setTrackFX` ~504, `setTrackDelay` ~555, `setTrackReverb` ~573, `setMasterFX` ~579, `applyAllTrackFX` ~544, test accessors ~560)
- Test: `Tests/GroovyBoxTests/FXBypassTests.swift` (new, `@Suite("FX bypass") @MainActor struct FXBypassTests`)

**Interfaces:**
- Consumes: `DelayProcessor` / `ReverbProcessor` `setSendOpen(_:)`, `sendTarget` and `sendGain` (Task 1).
- Produces:
  - `enum FXBypassScope: Hashable { case master; case track(String) }` (in `PatternView.swift`).
  - `PatternView`: `var fxBypassedTracks: Set<String> = []` and `func isFXBypassed(_ scope: FXBypassScope) -> Bool`. Update the `masterFXBypassed` doc comment.
  - `FXState.bypassed() -> FXState`: `filterOn`, `crushOn` and `stutterOn` false, everything else kept. `TrackFXUIState.bypassedFXState()` becomes `toFXState().bypassed()`.
  - `SequencerEngine`:
    - `func setFXBypassed(_ bypassed: Bool, scope: FXBypassScope)`: sets the flag. For `.track(id)`: re-pushes with `applyTrackFX(index:)`, which runs every setter, so the gates apply. For `.master`: pushes the master's UI state through `setMasterFX`. A no-op if unchanged; an unknown track id is ignored.
    - `func toggleFXBypass(_ scope: FXBypassScope)`.
    - The gate, in one private helper `isLaneBypassed(index: Int) -> Bool` (`patternView.isFXBypassed(.track(Const.tracks[index]))`, the same index mapping as `applyTrackFX`):
      - `setTrackFX(index:state:)` stores `state.bypassed()` when bypassed.
      - `setTrackDelay` / `setTrackReverb` end with `trackDelays[index].setSendOpen(!isLaneBypassed(index:))` (and the same for reverb), so the type and params still update.
      - `setMasterFX(state:)` stores `state.bypassed()` when `patternView.masterFXBypassed`.
      - `applyAllTrackFX` pushes `toFXState()` for the master and lets `setMasterFX` gate it.
    - `var testReverbProcessors: [ReverbProcessor] { trackReverbs }` next to `testDelayProcessors`.

Test helper `audible(_ s: FXState) -> [String]`: the on-flags and every param field, so states can be compared (`FXState` is not `Equatable`). Engines are `SequencerEngine()`. The kick is index 0 and `"kick"`.

- [ ] **Step 1: Write the failing tests:**
  - `bypassIsPerLane`: bypassing `.track("kick")` leaves `.track("snare")` and `.master` false. Bypassing `.master` leaves the kick's flag as it was. `toggleFXBypass` twice gives false.
  - `trackBypassSilencesFilterCrushStutter`: the kick's UI has filter (model 1, slope 1, bass 0.4), crush and stutter on, then `applyAllTrackFX()`. After bypass, `testTrackFXStates[0]` has all three flags off, the model, slope, bass, freq, bits and length kept, and the snare's state unchanged.
  - `trackBypassClosesDelayAndReverbSends`: kick `delayType = 2`, `reverbType = 1`, then `applyAllTrackFX()`, then bypass. Expect `testDelayProcessors[0].sendTarget == 0`, `testReverbProcessors[0].sendTarget == 0`, `testDelayProcessors[0].type == 2` and the reverb type 1. The snare's sends stay at 1.
  - `unbypassRestoresExactly`: after bypass and un-bypass, `audible(testTrackFXStates[0]) == audible(ui.toFXState())`, both sends are 1, and the types are unchanged.
  - `knobEditWhileBypassedStaysSilent` (the FXPanel `pushState` path): while bypassed, change the UI to `filterFreq = 300` and `filterOn = true`, then `engine.setTrackFX(index: 0, state: ui.toFXState())`. Expect `filterOn` false and `filterFreq == 300`. After un-bypass, the filter is on at 300.
  - `mixerPillsWhileBypassedStaySilent` (the `ChannelStrip` paths): while bypassed, `setTrackFX` with `crushOn`, `setTrackDelay(index: 0, type: 3, ...)` and `setTrackReverb(index: 0, type: 2, ...)`. Expect crush off, types 3 and 2, and both sends 0.
  - `assignAutoEnableWhileBypassedStaysSilent`: kick bypassed, filter off. `modAssign.begin(forLFOIndex: 0)`, then `commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq), on: engine)`. Expect the UI `filterOn == true`, the engine `filterOn == false`, and the engine filter on after un-bypass.
  - `bpmResyncWhileBypassedStaysSilent`: kick `delayType = 1`, `dlSyncEuclid = true`, bypassed, then `setBPM(140)`. Expect the delay send at 0.
  - `loadPushWhileBypassedStaysSilent`: kick bypassed with the UI filter on. After `applyTrackFX(index: 0)` and `applyAllTrackFX()`, the filter is off and the sends are 0.
  - `masterBypassGatesEveryPush`: `setFXBypassed(true, scope: .master)`. Then `setMasterFX(state:)` with a filter-on state leaves `testMasterFXState.filterOn` false, with model and freq kept. Un-bypass applies the master UI state.
  - `lfoOnBypassedFilterStaysOff`: build an `AudioThreadSafetyTests.EngineRig` with kick steps 0/4/8/12, the kick filter on, and LFO 0 enabled and bound to `.filterFreq` on track 0 (amount 1). Bypass the kick and render 4 steps. Expect `testTrackFXStates[0].filterOn == false`.
  - `bypassIsNotSaved`: the `GroovyPreset.from(...)` JSON is equal before and after bypassing the kick and the master.
  - `renameKeepsBypass`: bypass the kick, then `setDisplayName(track: "kick", name: "Boom")`. Expect `isFXBypassed(.track("kick"))` and the engine filter still off.
  - `exportHonoursTrackBypass`: rig A has kick steps, the kick filter on (LP, 200 Hz), `delayType = 1` and `applyAllTrackFX()`, then the kick bypassed. Rig B has the same steps with all kick FX off. Run `offlineRenderWithFX(pattern:trackIndices: [0], steps: 16, repetitions: 1)` on each. Expect left and right equal within 1e-5 (A's delay is reset and closed, so it adds E(0) = 0).
- [ ] **Step 2: Run** `swift test --filter FXBypassTests`. Expected: it fails to compile.
- [ ] **Step 3: Implement** the interfaces above.
- [ ] **Step 4: Run** `swift test --filter "FXBypassTests|MasterFXStateTests|MasterBypassLoadTests|ModulationAssignStateTests|FXTests|SoundPresetTests"` (green), then `swift test` (green).
- [ ] **Step 5: Commit** `feat: per-lane FX bypass gated in the engine setters`.

### Task 3: Reset on load, kept on sound presets, settled at transport start

**Files:**
- Modify: `Sources/GroovyBox/Models/SessionPersistence.swift` (`applyLoaded`), `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (`newPattern` ~485, `prepareTransport` ~250)
- Modify: `Tests/GroovyBoxTests/NewPatternTests.swift` (`dirty`, `newResetsSessionFlags`, and the blank-launch test that compares `masterFXBypassed`), `Tests/GroovyBoxTests/MasterFXStateTests.swift` (the `MasterBypassLoadTests` comment only)
- Test: `Tests/GroovyBoxTests/FXBypassTests.swift`

**Interfaces:**
- Consumes: Task 2.
- Produces:
  - `SequencerEngine.clearAllFXBypass()`: clears `fxBypassedTracks` and `masterFXBypassed`, and calls `setSendOpen(true)` on every delay and reverb processor. It does not push FX; the load's `applyAllTrackFX` does that.
  - `SessionPersistence.applyLoaded` calls it first. `newPattern` drops `patternView.masterFXBypassed = false` and its comment.
  - `prepareTransport` ends with `settleFXSends()`, a private helper that calls `sendGate.settle()` on every processor. The callback is not running there.

- [ ] **Step 1: Write the failing tests:**
  - `openClearsEveryBypass`: bypass the kick and the master. Then `SessionPersistence.applyLoaded` a preset whose kick filter and master filter are on. Expect no lane bypassed, both engine filters on, and every send target at 1.
  - `soundPresetKeepsBypass`: bypass the kick. `applySound` a `SoundPreset` whose `fx` has the filter on and `delayType = 2`. Expect the kick still bypassed, the UI state equal to the sound's fx, the engine filter off, the delay type 2 and the send at 0.
  - `undoKeepsBypass`: bypass the kick, `engine.toggleStep(track: "kick", step: 3)`, `engine.undo()`. The kick stays bypassed.
  - `transportStartSettlesSends`: kick `delayType = 1`, bypassed with no rendering, then `prepareTransport(limiterCeiling: nil)`. Expect `testDelayProcessors[0].sendGain == 0`.
  - In `NewPatternTests`: `dirty` adds `engine.setFXBypassed(true, scope: .track("kick"))`. `newResetsSessionFlags` checks that it is set before New and that `fxBypassedTracks` is empty after. The blank-launch comparison also expects `b.patternView.fxBypassedTracks == a.patternView.fxBypassedTracks`.
- [ ] **Step 2: Run** `swift test --filter "FXBypassTests|NewPatternTests"`. Expected: `openClearsEveryBypass`, `transportStartSettlesSends` and the New checks fail. `soundPresetKeepsBypass` and `undoKeepsBypass` may already pass (they pin Task 2).
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** `swift test --filter "FXBypassTests|NewPatternTests|SessionPersistenceTests|MasterFXStateTests"` (green), then `swift test` (green).
- [ ] **Step 5: Commit** `feat: pattern load clears FX bypass; sound presets keep it`.

### Task 4: Audio-thread safety and the release bench

**Files:**
- Modify: `Tests/GroovyBoxTests/AudioThreadSafetyTests.swift`
- Modify: `Tests/GroovyBoxBench/StreamingBenchmarkTests.swift` (arguments list, suffix flags near line 63, and the per-block switch near line 230)

- [ ] **Step 1: Write the test** `bypassToggleNoAlloc` ("bypassing and un-bypassing a track with delay and reverb does not allocate", `@MainActor`). Use an `EngineRig` with kick steps 0/4/8/12. Turn on the kick filter, `delayType = 1` and `reverbType = 1`, then `applyAllTrackFX()` and render 2 steps. Then, for each of bypass, un-bypass and bypass: call `setFXBypassed(_:scope: .track("kick"))` (UI thread, between renders) and count around `rig.render(samples: rig.stepSamples)`. Expect 0 every time, and `rig.left` finite. It should pass at once (Tasks 1-3 are in). If it fails, fix the gate, not the test.
- [ ] **Step 2: Add bench cases** "Waveguide sends" (every track `delayType = 1` and `reverbType = 1`, sends open) and "Waveguide sends switching" (the same, with every processor's `setSendOpen` toggled every 4 blocks, so a ramp or a closed send runs on most blocks).
- [ ] **Step 3: Run** `swift test --filter AudioThreadSafetyTests` (green), then `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`. Expected: "Waveguide" within Task 0's noise. Record the means of "Waveguide sends" and "Waveguide sends switching": the difference is the gate's cost, and they are reported in Task 9. If "sends switching" costs more than 5% over "sends", stop and report before going on.
- [ ] **Step 4: Commit** `test: FX bypass allocates nothing; send gate bench cases`.

### Task 5: Bypass copy and the shared bypassed look

**Files:**
- Create: `Sources/GroovyBox/Views/BypassedLook.swift`
- Test: `Tests/GroovyBoxTests/FXBypassTextTests.swift` (new, `@Suite("FX bypass text") struct FXBypassTextTests`)
- Regenerate: `GroovyBox.xcodeproj`

**Interfaces:**
- Consumes: `FXBypassScope` (Task 2).
- Produces:
  - `enum FXBypassText`: `static func buttonTooltip(_ scope: FXBypassScope, displayName: String, bypassed: Bool) -> String` and `static func balloonLabel(_ scope: FXBypassScope, displayName: String) -> String` (copy in decision 6; `displayName` is ignored for `.master`).
  - `enum BypassedMark { case master, track }`, with `static let masterText = "M"` and `static let trackSymbol = "nosign"`.
  - `struct BypassStripes: Shape` (`spacing: CGFloat = 6`): parallel 45-degree lines across the rect.
  - `struct BypassedBalloon: View { let mark: BypassedMark }`: decision 5, reading `@Environment(\.theme)`.
  - `extension View { func bypassedLook(_ isBypassed: Bool, mark: BypassedMark, accessibilityLabel: String, dims: Bool = false, cornerRadius: CGFloat = 8) -> some View }`: content dimmed to 0.45 when `dims && isBypassed`. A stripes overlay and a top-trailing balloon overlay are always present, at opacity 0 and `accessibilityHidden(true)` when not bypassed. The balloon is one accessibility element with the label. Neither overlay takes hits.
  - `#Preview` with both marks, on and off.

- [ ] **Step 1: Write the failing tests:**
  - `masterCopy`: the master tooltips (bypass and enable) and `balloonLabel(.master, displayName: "KICK") == "Master FX bypassed"`.
  - `trackCopy`: `buttonTooltip(.track("kick"), displayName: "KICK", bypassed: false) == "Bypass all KICK FX"`, `bypassed: true` gives `"Enable all KICK FX"`, and the balloon label is `"KICK FX bypassed"`.
  - `textUsesDisplayName`: with `displayName: "Boom"`, the strings say "Boom".
  - `marks`: `BypassedMark.masterText == "M"` and `NSImage(systemSymbolName: BypassedMark.trackSymbol, accessibilityDescription: nil) != nil`.
- [ ] **Step 2: Run** `swift test --filter FXBypassTextTests`. Expected: it fails to compile.
- [ ] **Step 3: Implement** `BypassedLook.swift`.
- [ ] **Step 4: Run** `swift test --filter FXBypassTextTests` (green), `xcodegen generate`, `swift build`.
- [ ] **Step 5: Commit** `feat: shared bypassed look and bypass copy`.

### Task 6: FX panel: BYPASS follows the view

**Files:**
- Modify: `Sources/GroovyBox/Views/FX/FXPanel.swift` (`modeAndBypassStack`, `fxScrollContent`, `pushMasterState`)

**Interfaces:**
- Consumes: `engine.toggleFXBypass(_:)`, `patternView.isFXBypassed(_:)` (Task 2), `bypassedLook`, `BypassedBalloon`, `FXBypassText` (Task 5).
- Produces: `private var bypassScope: FXBypassScope { showMaster ? .master : .track(track) }`.

- [ ] **Step 1: Wire the BYPASS button.** The action is `engine.toggleFXBypass(bypassScope)`. Its lit state is `patternView.isFXBypassed(bypassScope)`, with `.black` text on `theme.destructive` as today. Add `.tooltip(FXBypassText.buttonTooltip(bypassScope, displayName: patternView.displayName(for: track), bypassed:))`, `.accessibilityLabel` set to the same text, and `.accessibilityAddTraits(.isSelected)` while lit. Mark it `.notMappable()` like MASTER.
- [ ] **Step 2: Add the MASTER button balloon:** an `.overlay(alignment: .topTrailing)` with `BypassedBalloon(mark: .master)` at opacity `patternView.masterFXBypassed ? 1 : 0`, labelled `FXBypassText.balloonLabel(.master, ...)`, and hidden from accessibility when off.
- [ ] **Step 3: Wrap the bypassable sections.** In `fxScrollContent`, put FILTER, CRUSH, STUTTER and, in TRACK view, DELAY and REVERB (with their dividers) into one inner `HStack(alignment: .top, spacing: 24)`. Apply `.bypassedLook(patternView.isFXBypassed(bypassScope), mark: showMaster ? .master : .track, accessibilityLabel: FXBypassText.balloonLabel(bypassScope, displayName: patternView.displayName(for: track)), dims: true)`. Dynamics and the analog sections stay outside the group, unchanged. Keep the existing `if !showMaster` / `if showMaster` structure inside, so section identity (and `lastDelayType` / `lastReverbType`) behaves as before.
- [ ] **Step 4: Remove the view-level gate.** `pushMasterState()` drops its `guard !patternView.masterFXBypassed`, because `setMasterFX` gates now. Update the `FXPanel` comments that described the old master-only BYPASS.
- [ ] **Step 5: Run** `swift build` and `swift test` (green).
- [ ] **Step 6: Commit** `feat: BYPASS follows the FX panel view`.

### Task 7: Grid name cell and Mixer strips

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift` (the name `Button` label), `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` (`body`), `Sources/GroovyBox/Views/Mixer/MasterStrip.swift` (new `let fxBypassed: Bool`), `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` (pass `engine.patternView.masterFXBypassed`)

- [ ] **Step 1: TrackRow.** On the name pill (the label's `VStack` after its `.background`, inside the `Button`), apply `.bypassedLook(patternView.isFXBypassed(.track(track)), mark: .track, accessibilityLabel: FXBypassText.balloonLabel(.track(track), displayName: label))` without dimming. It shows on every bypassed row, selected or not. Add no key handler.
- [ ] **Step 2: ChannelStrip.** Apply the same to the strip's outer `VStack` (before `.frame` / `.padding`), with `trackId` and `patternView.displayName(for: trackId)`.
- [ ] **Step 3: MasterStrip / MixerWindow.** Add `fxBypassed`, apply `.bypassedLook(fxBypassed, mark: .master, accessibilityLabel: "Master FX bypassed")` through `FXBypassText.balloonLabel(.master, ...)`, and pass the flag from `MixerWindow`.
- [ ] **Step 4: Run** `swift build` and `swift test` (green).
- [ ] **Step 5: Commit** `feat: bypassed look on the grid and the Mixer`.

### Task 8: Manual check in the app (for the user)

Hand this to the user; nobody claims to have run it. `swift run`, with tooltips on in Preferences.

- [ ] TRACK view, kick selected: BYPASS lights, and the kick's five sections dim under stripes with the `nosign` balloon. The grid's KICK cell and the Mixer's kick strip are striped. Select the snare: BYPASS is unlit and the snare's sections are clean, while the KICK cell stays striped.
- [ ] MASTER view: BYPASS shows the master's state. Only FILTER / CRUSH / STUTTER are striped, with "M". Dynamics and the analog sections are unchanged. Back in TRACK view the MASTER button carries the "M" balloon, and so does the Mixer's master strip.
- [ ] Ring-out: a kick with a long delay and reverb. Bypass mid-pattern: no new echoes, the existing echoes fade, no click. Un-bypass: echoes resume with no click and no restart. Same with the filter at high RES (no pop).
- [ ] While bypassed, turn knobs, toggle the section pills and the Mixer's FLT / DLY / RVB, assign an LFO to the cutoff, change BPM with a synced delay, and load a sound preset onto the track: nothing becomes audible, and the track stays striped. Un-bypass: everything you set plays.
- [ ] Bypass a track while stopped, then Play: the first hit has no echo.
- [ ] File > Open, File > New and a relaunch: nothing is bypassed. Undo / redo: bypass unchanged.
- [ ] Export with a track bypassed: the file sounds like playback.
- [ ] Tooltips read "Bypass all KICK FX" / "Enable the master FILTER, CRUSH and STUTTER". Rename the kick and the tooltip follows. VoiceOver reads "KICK FX bypassed" on the balloon.
- [ ] Looks: light and dark, each theme. The knob labels stay readable under the stripes, and the balloon is not clipped in the FX row, the grid or the Mixer.

### Task 9: Docs

**Files:**
- Modify: `TODO.md`: tick the v0.10 "Master BYPASS is unclear to new users" item, "Done 2026-xx-xx", with the design and plan paths and one line on what shipped (per-lane bypass, ring-out, the bypassed look). Under the "Move crush, stutter, delay and reverb to C++" item (line ~221), add "carry over `FXSendGate` (the bypass send)".
- Modify: `docs/UI_GUIDELINES.md`: a "Bypassed look" subsection under "Control patterns" (`bypassedLook`, stripes, balloon marks, dimming only in the FX panel, stable identity, `.black` on destructive). In "Per-track vs master state", add that BYPASS follows the FX panel's view. Fix the "FX panel layout convention" rows for `FXPanel.swift` (BYPASS scope, the master gate now in the engine) and add `Views/BypassedLook.swift`.
- Modify: `docs/testing.md`: coverage map rows for `FXSendGateTests`, `FXBypassTests` and `FXBypassTextTests`, the new `AudioThreadSafetyTests` check, the two bench cases, and the reworded `MasterFXStateTests` / `MasterBypassLoadTests` meaning.
- Modify: `docs/engines/DELAY_EFFECTS.md` and `docs/engines/REVERB_EFFECTS.md`: one paragraph each on the processor send gate (formula, 5 ms, linearity requirement for new effects).
- Modify: `README.md`: no line mentions BYPASS today (checked with `grep -n -i bypass README.md`). Add a Features bullet only if the FX panel is described there; otherwise leave it.
- Modify: `docs/plans/2026-10-31-fx-bypass-design.md`: Status `implemented 2026-xx-xx on feat/fx-bypass (plan: docs/plans/2026-10-31-fx-bypass-plan.md)`, the decisions above one line each, and Task 4's bench numbers.

- [ ] **Step 1: Update** the docs above from what was built.
- [ ] **Step 2: Run** `swift test` (green), and check that `git diff --stat` touches only docs.
- [ ] **Step 3: Commit** `docs: FX bypass`.

---

## Self-review notes

- **Spec coverage:** Behaviour 1 -> Tasks 2 and 6. Behaviour 2 -> Tasks 5 and 6. Behaviour 3 -> Task 7. Behaviour 4 -> Task 6. Behaviour 5 -> Task 7. Behaviour 6 -> Tasks 1 and 2. Behaviour 7 -> Task 3. What a track bypass covers -> Task 2. MASTER button balloon -> Task 6. Tooltip -> Tasks 5 and 6. Colours -> decision 5. Knobs stay usable -> Task 2 (`knobEditWhileBypassedStaysSilent`) and Task 5 (no `disabled`). Export -> Task 2 (`exportHonoursTrackBypass`). Master group only -> Task 6. Pills and knobs -> Task 2. Bypass wins over every push -> Task 2 (one test per path). Sound presets -> Task 3. Ring-out with an alloc test and the bench -> Tasks 1 and 4. One style -> Task 5. Accessibility -> Tasks 5-7. Docs -> Task 9.
- **Names across tasks:** `FXSendGate`, `rampSamples(sampleRate:)`, `beginBlock` / `endBlock` / `settle`, `setSendOpen(_:)`, `sendTarget`, `sendGain`, `FXBypassScope`, `fxBypassedTracks`, `isFXBypassed(_:)`, `FXState.bypassed()`, `setFXBypassed(_:scope:)`, `toggleFXBypass(_:)`, `clearAllFXBypass()`, `settleFXSends()`, `testReverbProcessors`, `FXBypassText.buttonTooltip / balloonLabel`, `BypassedMark`, `BypassStripes`, `BypassedBalloon`, `bypassedLook(...)`.
- **Risks:**
  1. The gate's identity tests assume each effect is deterministic and mixes `dry·(1 − mix)`. Granular uses a seeded LCG, so it is deterministic. If an effect proves nonlinear in its dry path, its `bypassedOutputIsDryPlusSilentReference` case fails, and the fix goes into that effect's mix line, not into a looser bar.
  2. Behaviour change: File > Open now clears a lit master BYPASS (Behaviour 7). This is intended. Mention it in the TODO entry.
  3. A Mixer or sound-preset type change while bypassed rebuilds the effect, which drops that lane's tail. That is the user's own action, not caused by bypass.
