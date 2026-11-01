# Export Matches Playback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Audio export renders through the live playback pipeline, so every LFO (Sound, track FX, level / pan / spread), choke, solo and FX tail in the file is what playback plays, with stems carrying track FX and a LOOP / RING OUT tail choice.

**Architecture:** Export stops re-implementing the pipeline (`StreamedExport` triggers + `AudioExporter.renderWithFX` whole-file FX). Instead it snapshots the live settings on the UI thread into fresh, private DSP state (`ExportSnapshot`) and drives the existing by-value `sequencerRender` in 512-frame blocks (`OfflineRender`). The live callback gains one optional parameter (a per-track "sum into master" mask, nil live) so a subset mix and stems come out of the same render. The live engine is never paused or touched by an export.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, Accelerate; no new dependencies.

**Spec:** `docs/plans/2026-11-01-export-matches-playback-design.md` (approved 2026-11-01).

## Global Constraints

- CLAUDE.md: no allocation, lock or ObjC bridging on the audio thread; `AudioThreadSafetyTests` stay green. The live callback change (Task 1) adds no per-sample work; live passes `nil`.
- Export runs on the UI thread (as today) and must not read audio-thread-owned mutable state wholesale: copying `SequencerEngine.trackFX` / `masterFX` (arrays inside a struct the callback mutates) can force a copy-on-write allocation on the audio thread. Build FX settings from the UI state (`PatternView.trackFX(_:)`, `TrackFXUIState.toFXState()` / `delayParams(bpm:)` / `reverbParams`), as `applyTrackFX` does. LFO `phase` / `sampleHoldValue` / `lastGridCycles` are read once each (the codebase's accepted torn-read posture).
- Export sample rate is `Const.sampleRate` (the live pipeline's rate); block size 512 (`OfflineRender.blockSize`).
- Choke uses `SequencerEngine.chokeTargets` through the live pass 1 (block-start choke, as live).
- Solo and mute: `SequencerPattern.isAudible`, as live.
- LOOP is the default TAIL; TAIL is remembered in `Preferences` (key `prefix + "defaultExportTail"`); TAIL is disabled while BYPASS FX is on.
- RING OUT: stop once the output (all output buffers) has stayed below -60 dBFS (amplitude 0.001) for 150 ms (6615 samples at 44.1 kHz); hard cap 30 s past the pattern end; trim to the end point.
- Stems never include master FX or the master bus; each stem gets the soft clip (`tanh(x) * Const.softClipCeiling`).
- Dry export (BYPASS FX on): all track FX off, delay / reverb off, master FX off, empty master bus chain, no warm-up, length exactly steps x repeat. Mix ramps (level / pan / spread), choke and solo still apply.
- Copy (exact):
  - TAIL options: "LOOP", "RING OUT".
  - TAIL tooltips: "LOOP: the file loops seamlessly; it starts with the echoes of the previous pass" / "RING OUT: the file keeps going until the delay and reverb have died away".
  - LFO fit note, one line per LFO that does not fit: "LFO \(n) runs \(division.displayName): export a multiple of \(k) steps to loop seamlessly" (n is 1-based; k is the cycle length in steps, `4 / cyclesPerBeat` rounded: 64, 32, 16, 8, 4, 2, 1; 1/32 never shows a note because every whole-step export fits).
- No emojis; commit prefixes `feat:` / `fix:` / `refactor:` / `test:` / `docs:`; every commit ends with the session's attribution lines.
- New source files: run `xcodegen generate` and commit `GroovyBox.xcodeproj`.

## Review Focus

1. Export while playing: the live sound must not glitch, stop or change (no pause, no reset of live processors, no shared mutable state). Test in Task 3 (`exportLeavesLiveStateAlone`).
2. A track bypassed with FX BYPASS (the 2026-11-01 lane bypass) exports without its FX, including as a stem; a bypassed master exports without master FILTER / CRUSH / STUTTER. Test in Task 2 (`snapshotHonoursLaneBypass`).
3. Export STEPS different from the pattern length (16-step export of a 32-step pattern, 64-step export of a 16-step pattern): plays exactly what playback plays over that many steps from the top; LOOP's warm-up renders the same segment, then restarts at step 0. Test in Task 3 (`loopRestartsTheSegment`).
4. RING OUT with stutter on (a stutter that keeps repeating) or a very long reverb: the file stops at the 30 s cap, never hangs. Test in Task 3 (`ringOutCapped`).
5. Nothing selected, or only tracks whose engine does not stream: the export produces silence of the right length (mix) or silent stems, never crashes. Test in Task 3 (`emptySelection`).

---

### Task 1: Sum mask in the live pipeline

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift` (the by-value `sequencerRender`, `sequencerRenderChunks`, `sequencerRenderChunk`; the `PatternHandoff` `sequencerRender` passes `nil`)
- Test: `Tests/GroovyBoxTests/SumMaskTests.swift` (new)

**Interfaces:**
- Produces: by-value `sequencerRender(..., chokeTargets: [Int] = defaultChokeTargets, sumMask: [Bool]? = nil)`. In pass 3, a track with `sumMask[t] == false` still runs its FX, delay and reverb and keeps its post-FX audio in `trackBufL[t]` / `trackBufR[t]`, but is not added to `masterL` / `masterR` (and its meter peak is still written). `nil` or an index past the mask's end means "sum".

- [ ] **Step 1: Write the failing tests** in `SumMaskTests` (use `AudioThreadSafetyTests.EngineRig`-style setup or a direct by-value call as the existing by-value tests do):
  - `maskedTrackLeavesMaster`: kick on steps 0, 4, 8, 12; render 16 steps in 512-frame blocks with `sumMask` all true except the kick false: master output peak `< 1e-6`, and the kick's `trackBufL` peak after the first block `> 0.01`.
  - `nilMaskMatchesAllTrue`: same pattern, `nil` vs an all-true mask: master outputs identical (max diff 0).
- [ ] **Step 2: Run** `swift test --filter SumMaskTests` and expect a compile failure (no `sumMask` parameter).
- [ ] **Step 3: Implement** the parameter through the by-value path and the two private functions; the handoff path passes `nil`.
- [ ] **Step 4: Run** `swift test --filter SumMaskTests` and `swift test --filter AudioThreadSafetyTests`: all pass.
- [ ] **Step 5: Commit** `feat: optional per-track sum mask in the render pipeline`.

### Task 2: Export snapshot from the live settings

**Files:**
- Create: `Sources/GroovyBox/Export/ExportSnapshot.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (factor the master chain build out of `rebuildMasterChain`; add `makeExportSnapshot`)
- Modify: `Sources/GroovyBox/Models/Preferences.swift` (TAIL default)
- Test: `Tests/GroovyBoxTests/ExportSnapshotTests.swift` (new)

**Interfaces:**
- Produces:
  ```swift
  enum ExportTail: String, CaseIterable, Sendable { case loop, ringOut }   // display "LOOP" / "RING OUT"

  /// Private, fresh DSP state for one export, built on the UI thread.
  final class ExportSnapshot {
      var pattern: SequencerPattern            // pending, groove samples computed at the live step length
      let setups: [GDSPTrackSetup]             // streaming.lastSetups
      let chokeTargets: [Int]
      var trackFX: [FXState]                   // from UI state, lane bypass applied (FXState.bypassed())
      var trackDelays: [DelayProcessor]        // fresh, type + params from UI state, send open unless bypassed, gate settled
      var trackReverbs: [ReverbProcessor]      // as delays
      var masterFX: FXState                    // UI state, master bypass applied
      let masterBusChain: MasterBusChain       // fresh, same effects / params / bypass as the live one
      let filterBank: FilterBank               // fresh, primed to trackFX / masterFX
      let lfos: [LFO]                          // copies: config + live phase / sampleHoldValue / lastGridCycles; synced ones reset as at Play
      let dry: Bool
  }

  extension SequencerEngine {
      func makeExportSnapshot(dry: Bool) -> ExportSnapshot     // UI thread only
      func makeMasterBusChain(preferenceLimiterCeiling: Float?) -> MasterBusChain  // used by rebuildMasterChain too
  }
  Preferences.shared.defaultExportTail: ExportTail   // LOOP on first run
  ```
  `dry == true`: every `trackFX` is `FXState()` with all sections off, delays / reverbs fresh with type 0, `masterFX` off, `masterBusChain.effects == []`.
  Synced LFO reset: `phase = 0`, `lastGridCycles = 0` (as `resetSyncedLFOPhases`); free LFOs keep the live `phase` and `sampleHoldValue`.
  `makeMasterBusChain` is the body of today's `rebuildMasterChain` (effects list, cached dynamics with the ceiling seed, cold-start bypass keys, cached analog) applied to a new chain; `rebuildMasterChain` assigns its effects to the live chain so live behaviour is unchanged. `applyBypassKeys` gains a chain parameter (or becomes a function of the chain) so both use it.

- [ ] **Step 1: Write the failing tests** in `ExportSnapshotTests`:
  - `snapshotCopiesTrackFX`: set the kick's UI filter on at 300 Hz, delay type 1: snapshot `trackFX[0].filterOn == true`, `filterFreq == 300`, `trackDelays[0]` reports type 1 (use the processor's existing type accessor or `testDelayProcessors`-style inspection), and the live engine's processors are different instances (`!==`).
  - `snapshotHonoursLaneBypass`: kick lane bypassed: snapshot `trackFX[0].filterOn == false` with `filterModel` kept, `trackDelays[0].sendGate` closed; master bypassed: `masterFX.filterOn == false`.
  - `drySnapshotIsDry`: `dry: true`: every `trackFX` section off, `masterBusChain.effects.isEmpty`, delay / reverb type 0.
  - `masterChainMatchesLive`: after `setDynamicsParams(["comp_threshold": -20])` (use a real key from `BusCompressor`), the snapshot chain's effect types and each effect's `bypass` equal the live chain's after `rebuildMasterChain`.
  - `lfoPhasesSnapshot`: LFO 1 free at phase 0.37, LFO 2 synced at phase 0.6: snapshot LFO 1 phase 0.37, LFO 2 phase 0; snapshot LFOs are different instances; bindings equal.
  - `tailPreferenceDefaultsToLoop`: a fresh `Preferences` (isolated defaults, as other preference tests do) has `defaultExportTail == .loop`, and it round-trips `.ringOut`.
- [ ] **Step 2: Run** `swift test --filter ExportSnapshotTests`: compile failure.
- [ ] **Step 3: Implement** `ExportSnapshot`, `ExportTail`, `makeExportSnapshot`, `makeMasterBusChain`, the preference.
- [ ] **Step 4: Run** `swift test --filter ExportSnapshotTests` and the master-bus suites (`swift test --filter MasterBus`): pass.
- [ ] **Step 5:** `xcodegen generate`; **Commit** `feat: export snapshot of the live settings`.

### Task 3: Offline render through the live pipeline

**Files:**
- Create: `Sources/GroovyBox/Export/OfflineRender.swift`
- Test: `Tests/GroovyBoxTests/OfflineRenderTests.swift` (new)

**Interfaces:**
- Consumes: Task 1 `sumMask`; Task 2 `ExportSnapshot`, `ExportTail`.
- Produces:
  ```swift
  enum OfflineRender {
      static let blockSize = 512
      enum Output { case mix, stems }
      /// Mix: one buffer named "mix". Stems: one buffer per selected track, in
      /// `trackIndices` order, named `pattern.tracks[i].name`.
      static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], steps: Int,
                         repetitions: Int, tail: ExportTail, output: Output) -> [StereoBuffer]
  }
  ```
  Behaviour:
  - Every audible track plays (choke from unselected tracks works); `sumMask` is true only for selected tracks. Mix output = the pipeline's master output. Stems = each selected track's `trackBufL/R` per block, soft clipped.
  - Position: `reset(bpm:)` then `armForStart()`, as `prepareTransport`. Length `N = SequencerPosition.stepSamples(bpm:) * steps * repetitions`.
  - LOOP (and not dry): render `N` samples unrecorded, then reset the position to the start (`reset` + `armForStart`, and synced LFOs `phase = 0`, `lastGridCycles = 0`) keeping every DSP state, then record `N`.
  - RING OUT (and not dry): record `N` from cold, then replace the pattern with a copy whose steps are all off and keep rendering until the hold rule or the cap (Global Constraints); trim at the end of the first sample of the qualifying hold window plus the hold (i.e. the file ends 150 ms after the output first fell below -60 dBFS for good).
  - Dry: record `N` from cold (tail ignored).
  - A final partial block renders a full block and keeps only what is needed.
  - Throwaway `MeterState()`, `ModulationMonitorState()`, `lfoMonitor: nil`, fresh `ModOffsetTable(trackCount: Const.tracks.count)`, fresh mix ramps, fresh `StreamingVoices(sampleRate: Const.sampleRate)` with `setups` published, scratch buffers `blockSize` long.

- [ ] **Step 1: Write the failing tests** in `OfflineRenderTests` (EngineRig engines; compare against the rig's live `renderBlock` in 512-frame blocks where noted; prime the rig's `filterBank` as the snapshot does before comparing):
  - `ringOutMatchesLiveStart`: kick with filter on and an LFO on filter cutoff (sync 1 bar, amount 0.5) and an LFO on kick pan: RING OUT mix's first `N` samples equal the live render of the same `N` samples from `prepareTransport` (max abs diff `<= 1e-4`); the filter LFO makes the kick's peak per beat vary by more than 10 % across the bar (the sweep is in the file).
  - `panLFOInStems`: kick pan LFO (sync 1/4, amount 1): the kick stem's L/R peak ratio differs by more than 3 dB between beats 1 and 2.
  - `chokeApplies`: OPEN on step 0 and HIHAT on step 2: the OPEN stem's energy in steps 2-3 is at least 20 dB below the same export with the choke table emptied (pass a snapshot whose `chokeTargets` are all -1).
  - `unselectedTrackStillChokes`: export only OPEN as a stem with HIHAT unselected but audible: same 20 dB drop.
  - `soloApplies`: kick soloed, snare playing: mix equals the mix of kick alone (max diff `<= 1e-6`).
  - `stemsCarryTrackFXNotMaster`: kick with filter LP 200 Hz: the kick stem with `dry: false` differs from `dry: true` (max diff `> 0.01`); the kick stem with the master crush on equals the kick stem with it off (max diff 0).
  - `loopIsSecondPass`: 16-step pattern, kick on steps 0 and 12, delay with feedback 0.6, a synced 1/4 LFO on cutoff: the LOOP file of 16 steps equals samples `N..<2N` of the rig's live render from `prepareTransport` (max abs diff `<= 1e-4`), so it is the second time round and loops like playback; its first samples before the step-0 hit's onset carry the delay tail (RMS of samples 0..<64 `> 1e-4`).
  - `loopRestartsTheSegment`: a 32-step pattern exported at 16 steps LOOP: the recorded steps are 0-15 (compare with RING OUT's first `N`, which also plays 0-15, outside the delay tail: no extra hits from steps 16-31).
  - `ringOutEndsQuiet`: delay feedback 0.6: RING OUT is longer than `N`, its last 6615 samples are below 0.001, and it is shorter than `N + 30 s`.
  - `ringOutCapped`: stutter on with a held repeat (or a reverb that never decays below the floor): length is exactly `N + 30 * Const.sampleRate`.
  - `dryIgnoresTail`: `dry: true` with `.ringOut` and `.loop` both give length `N`, identical output.
  - `syncedExportsAreDeterministic`: two snapshots, synced sine LFO on cutoff: identical files. `freeLFOStartsAtLivePhase`: a free LFO at live phase 0.25 vs 0.75: the two exports differ.
  - `exportLeavesLiveStateAlone`: render a few live blocks, snapshot + export, render live again: the live output after export equals a control rig that did not export (max diff 0).
  - `emptySelection`: `trackIndices: []` mix: length `N`, all zero; stems: empty array.
- [ ] **Step 2: Run** `swift test --filter OfflineRenderTests`: compile failure.
- [ ] **Step 3: Implement** `OfflineRender.render` with the by-value `sequencerRender`.
- [ ] **Step 4: Run** `swift test --filter OfflineRenderTests` and `swift test --filter AudioThreadSafetyTests`: pass.
- [ ] **Step 5:** `xcodegen generate`; **Commit** `feat: offline export through the live render pipeline`.

### Task 4: LFO fit note

**Files:**
- Create: `Sources/GroovyBox/Export/ExportLFOFit.swift`
- Test: `Tests/GroovyBoxTests/ExportLFOFitTests.swift` (new)

**Interfaces:**
- Produces: `enum ExportLFOFit { static func notes(lfos: [LFO], exportSteps: Int) -> [String] }` with the exact copy from Global Constraints. An LFO counts when `enabled`, `rateMode == .sync`, and at least one binding has `enabled && amount != 0`. It fits when `Double(exportSteps) * division.cyclesPerBeat / 4` is a whole number (tolerance 1e-9).

- [ ] **Step 1: Write the failing tests:** `twoBarsOnSixteenSteps` (LFO 2 sync `.bars2`, one active binding, 16 steps) returns `["LFO 2 runs 2 bars: export a multiple of 32 steps to loop seamlessly"]`; `quarterFits` (`.quarter`, 16 steps) returns `[]`; `fourBarsFitsSixtyFour` (`.bars4`, 64) returns `[]`; `disabledOrUnboundIgnored` (disabled LFO, or no active binding, or a binding with amount 0) returns `[]`; `freeIgnored` (`.free`) returns `[]`; two failing LFOs return two lines in LFO order.
- [ ] **Step 2: Run** `swift test --filter ExportLFOFitTests`: compile failure.
- [ ] **Step 3: Implement.**
- [ ] **Step 4: Run** the suite: pass.
- [ ] **Step 5:** `xcodegen generate`; **Commit** `feat: export note for LFOs that do not fit the loop`.

### Task 5: Export window and retiring the old paths

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportView.swift`, `Sources/GroovyBox/ContentView.swift` (pass `defaultTail`)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (remove `offlineRenderWithFX`, `resetFXState` if unused)
- Modify / delete: `Sources/GroovyBox/Export/AudioExporter.swift` (keep `StereoBuffer`, `AudioExportFormat`, `write`; remove `render`, `renderWithFX`, `renderStems`), `Sources/GroovyBox/Export/StreamedExport.swift` (delete if nothing else uses it; `buildTriggers`' tests move to `OfflineRender`)
- Modify tests that used the removed API: `AudioExporterTests`, `StreamedExportTests`, `FXBypassTests.exportHonoursTrackBypass`, `FXSendGateTests`, `FilterIntegrationTests`, `LFOBindingMuteTests`, `SyncedLFOGridTests`, `AudioThreadSafetyTests` (migrate each to `makeExportSnapshot` + `OfflineRender.render` keeping what it asserts; a test whose subject no longer exists, e.g. `StreamedExport.tickLFOs`, moves to the equivalent `OfflineRender` behaviour or is deleted with a note in the commit message)
- Docs: `TODO.md` (tick the v0.9 item, the v0.10 "Chokes in export (ruling 7)" and "Export with FX leaves the audio engine paused" items; note the remaining "two consecutive exports differ" item may now be resolved, verify and say so), `Sources/GroovyBox/Models/ReleaseNotes.swift` (remove the choke known issue from the 0.8.0 (3) DRAFT; add Changed: "Exports now sound like playback: LFOs on FX, level and pan, choke and solo are in the file", "Stems carry their track FX unless BYPASS FX is on", "New TAIL choice when exporting: LOOP for a seamless loop, RING OUT to let the echoes die away"), `docs/testing.md` (new suites; removed ones), `docs/UI_GUIDELINES.md` only if the note introduces a new pattern, the design doc's status line ("implemented").

**Interfaces:**
- Consumes: Tasks 2-4.
- The export action: `publisher.waitUntilIdle()` (as today), `let snap = engine.makeExportSnapshot(dry: bypassFX)`, `OfflineRender.render(snap, trackIndices: indices, steps:, repetitions:, tail:, output: exportMode == "Stems" ? .stems : .mix)`, write each buffer (stems to the chosen folder as today, mix to the chosen file). No pause, no restart.
- UI: TAIL picker (segmented or menu, same style as MODE) after BYPASS FX, labels "LOOP" / "RING OUT", `.help` tooltips with the exact copy, `.disabled(bypassFX)`, hidden for MIDI like BYPASS FX; the LFO fit note lines under the settings row in secondary text, shown only when TAIL is LOOP, BYPASS FX is off and the list is non-empty; the selection persists to `Preferences.shared.defaultExportTail` on change.

- [ ] **Step 1: Migrate the tests** listed above to the new API (they fail to compile until Step 2 removes nothing yet; add the new calls first so both exist).
- [ ] **Step 2: Wire `ExportView`** to the new path and add the TAIL picker and the note.
- [ ] **Step 3: Remove** the old export functions and `StreamedExport` once nothing references them; `swift build` clean.
- [ ] **Step 4: Run** `swift test`: all pass (record the count).
- [ ] **Step 5: Update the docs** listed above.
- [ ] **Step 6:** `xcodegen generate`; **Commit** `feat: export window TAIL choice; export always through the live pipeline`.

### Task 6: Hand check (the user, in the app)

Not dispatched. The user checks, from `swift run` in the worktree:
- A filter sweep LFO and an auto-pan LFO export moving; the file sounds like playback.
- Closed HIHAT cuts OPEN in the file; solo applies.
- Stems with BYPASS FX off carry FX, on are dry; no master colour on stems.
- LOOP file loops seamlessly in Ableton (echoes across the seam); RING OUT lets the tail die away.
- The LFO fit note shows for a 2-bar LFO on a 16-step export.
- Export while playing: playback carries on without a glitch; after export from Stop, still stopped.
