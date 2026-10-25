# Code audit: redundancy and efficiency

Date: 2026-10-20. Branch: `feat/scream-filter` at `4ab4000` (includes the
unmerged ladder and SCREAM filter work). Read-only audit; nothing was changed.

Method: read every file in `Sources/GroovyDSP`, the sequencer, export, model
and DSP layers of `Sources/GroovyBox`, the test support code and the docs;
grepped every declaration for callers across `Sources` and `Tests`; ran the
full suite once (`swift test`: 1303 tests in 141 suites, 11.2 s wall, zero
compiler warnings) and read the per-test timings. Every "no callers" claim
below was confirmed with a grep whose result is quoted. Pinned fingerprints
(`ladderBitIdentity`, `screamBitIdentity`, the FilterBank `bitIdentity`, the
seeded fidelity renders) are called out wherever a suggestion would move
them; nothing in the top findings does.

Effort: S = under an hour, M = a few hours, L = a day or more.

## Summary

Ranked by value divided by effort.

1. **`VDSPBiquad` is dead code that CLAUDE.md and README still recommend.**
   `Sources/GroovyBox/DSP/DSPFilters.swift:142-245` has no production caller
   (only three `DSPTests`); the track filter moved to C++ and no delay or
   reverb ever adopted it. Delete the class, its three tests and the
   `updateLowpass/updateHighpass/updateBandpass` methods (never called at
   all), and fix CLAUDE.md:85, README.md:38/147/256 and
   `docs/engines/MASTER_BUS_EFFECTS.md:29/256`, which tell contributors to use
   it. About 105 lines of source, 60 of tests, four stale doc passages. S.
2. **The audio callback still takes three locks and copies the whole pattern
   every block.** `SequencerEngine.swift:246-247,278` call
   `patternView.needsSwap`, `patternView.snapshot` and `clearSwap()`, each an
   `OSAllocatedUnfairLock.withLock` (`PatternView.swift:87-107`), and
   `snapshot` returns a `SequencerPattern` by value (about 40 ARC retains and
   releases per block; on a swap, `pattern = pendingPattern` can free the old
   arrays on the audio thread). The post-B5 plan's "no lock on the audio
   thread" check grepped only `SequencerCallback.swift` and
   `StreamingVoices.swift`, so this was never covered. Replace with a
   pre-allocated double buffer plus one atomic generation (the pattern the
   UI publishes is read by pointer, swapped at the step boundary, and the
   old slot is recycled by the UI thread). M, sound unchanged.
3. **Nine `smoothingWired` tests run their slot loops serially and are the
   suite's critical path.** FM4Op's takes 6.5 s wall and keeps the `FM4Op
   stream` suite at 11.2 s, which is the whole run's wall time. Make them
   `@Test(arguments: slots)` like the neighbouring `sweep` tests; the loop
   body is already independent per slot. Expected: the run drops to the next
   bottleneck, the `@MainActor` chain at about 7.8 s. S.
4. **`SequencerEngine.setTrackFX` and `setMasterFX` are the same 20 lines
   twice** (`SequencerEngine.swift:400-424` and `475-495`), and both must be
   edited whenever `FXState` grows a filter field (as happened for MODEL,
   SLOPE, BASS and VOICE in the last three rounds). One
   `FXState.applyControls(from:)` used by both, plus `TrackFXUIState.toFXState`,
   removes the hand-kept parallel. S.
5. **`chokeGroups` is a lazy global dictionary first touched on the audio
   thread.** `SequencerCallback.swift:7-11,209`: a `let` with a closure
   initialiser runs `swift_once` and allocates a `Dictionary` on first access,
   which is inside the render callback on the first step of playback;
   `initBridge` warms seven other globals for exactly this reason but not this
   one. Replace with a fixed `[Int]` of choke targets (-1 for none) built from
   `Const.tracks` at `SequencerEngine` init. S.
6. **Export renders every stem with its own full voice pool.**
   `AudioExporter.renderStems` (`AudioExporter.swift:187-208`) calls
   `render` once per track, and `render` calls `StreamedExport.renderTracks`,
   which creates a `StreamingVoices` (a 4 MB `gdsp_create`), rebuilds the
   LFOs and runs the whole export for one track. `renderTracks` already
   returns every track separately; stems should be one call and a split.
   Six stems today cost six exports. S.
7. **The filter bank recomputes `tan(exp(logHz))` per sample even when the
   cutoff is not ramping.** `Filter.cpp:491`: `x.g` is derived every sample
   from `c.logHz`, which only changes when `dLog != 0`. Hoist the exp and tan
   to the block when `dLog == 0` (the common case: no FREQ LFO). Bit-identical
   because the input is identical; saves 512 exp+tan pairs per block per
   active channel (seven channels when every filter is on). S.
8. **`ModTarget.implemented` is `Set(allCases)` and `isImplemented` has no
   caller.** `ModTarget.swift:79-82`, `ModTargetMenuModel.swift:37,42`,
   `SequencerEngine.swift:156`: the filter is a no-op and the warm-up line
   exists only to keep the no-op off the audio thread. Delete the set, the
   property and the `implemented:` parameter. S.
9. **Five copies of the step-length formula**
   `Int(round(Double(sr) * 60.0 / bpm / 4.0))` (`SequencerPattern.swift:145`,
   `SequencerCallback.swift:192-194`, `AudioExporter.swift:53,113`,
   `StreamedExport.swift:60`). The "anything tempo-synced derives from the
   step grid" gotcha depends on these agreeing; one
   `SequencerPosition.stepSamples(bpm:sampleRate:)` makes that structural. S.
10. **Docs describe code that no longer exists.** README's project tree lists
    `AlgorithmPicker.swift`, `BassPitchEditor.swift`, `GroovyTheme.swift` and
    `TransportBar.swift` (none exist); CLAUDE.md:89 says `ContentView`
    composes `TransportBar` and tells contributors to "always use
    `GroovyTheme.mono()`" (the type was deleted on 2026-04-25; the helper is
    `Font.mono`); `docs/testing.md`'s coverage map omits 40 of the 142 test
    files. S each.

## Delete (dead code)

Each item: what, evidence, benefit, risk, effort.

- **`VDSPBiquad`** (`DSPFilters.swift:142-245`). Evidence: `grep -rn
  "VDSPBiquad" Sources` hits only its own file; `Tests` hits are the three
  A/B tests in `DSPTests.swift:184-325`. The three `update*` methods have zero
  references anywhere. Benefit: 105 lines plus 3 tests, and the end of
  misleading guidance in CLAUDE.md:85 and README.md:38 ("crackle-free sweeps
  in the delays and reverbs": the delays and reverbs use `BiquadFilter` +
  `updateCoefficients(from:)`, `BlockRamp` and `SlewedLength`). Risk: none;
  no fingerprint. S.
- **`BiquadFilter.FilterType`** (`DSPFilters.swift:5-9`). Zero references.
  S.
- **`mixArrays`, `ramp(from:to:count:)`, `ramp(into:from:to:count:)`**
  (`DSPUtils.swift:12-26, 43-58`). Zero references in `Sources` and
  `Tests`. `MASTER_BUS_EFFECTS.md:38-39` still lists them as reusable
  primitives. Also `addInPlace` (`:28-41`) and `expDecayEnvelope(sampleCount:)`
  (`DSPEnvelope.swift:4-8`) have only a `DSPTests` self-test each. About 60
  lines. S.
- **`softClip(_:ceiling:)`** (`DSPSaturation.swift:53-58`) has no production
  caller, while the same vvtanhf-then-scale sequence is hand-written three
  times (`SequencerCallback.swift:334-345` twice, and scalar variants in
  `AudioExporter.swift:72-76,178-182`). Either delete it or, better, make it
  the one implementation (see Deduplicate). S.
- **`FilterBank.reset(channel:)` and `resetAll()`**
  (`FilterBank.swift:38-42`). `grep -rn "filterBank\.\(reset\|resetAll\)"
  Sources Tests` is empty; `prime` is the only entry point used. The C API
  `gdsp_filter_reset` stays (prime calls it; tests call it directly). S.
- **`SequencerEngine.setStep / toggleStep / setGroove / setGain / clearAll`**
  (`SequencerEngine.swift:322-328, 368-378`). Thin pass-throughs to
  `PatternView`; `grep -rn "engine\.\(setGroove\|setStep\|toggleStep\|setGain\|clearAll\)" Sources`
  is empty (every view calls `patternView.` directly; `PitchEditor.swift:107,126`
  use `patternView.setStep`). Only `SequencerEngineTests` and a few model
  tests use them; point those at `patternView`. S.
- **`PatternView.gains`** (`PatternView.swift:842-851`). Zero callers (the
  `gains` hits in `StreamingIntegrationTests` are a local helper). S.
- **`LFOParamKind` typealias** (`LFO.swift:3-5`, "kept for one release", that
  release has shipped). Its only reference is `LFOTests.swift:92-96`, a test
  that asserts the alias exists. Delete both. S.
- **`ModTarget.implemented` / `isImplemented`** (`ModTarget.swift:79-82`):
  see Summary 8. Also `ModTarget.Behaviour.lineLength` vs `.continuous`
  (`ModTarget.swift:70-72,156-168`): only `behaviour == .stepped` is ever
  read (`modulated`, `:339`); the delays implement their own slew. Collapse
  to `var isStepped: Bool`. S.
- **Dead buffer-growth loop in `SequencerEngine.start()`**
  (`SequencerEngine.swift:225-231`). `trackBufL/R` are created at 1024 at
  declaration (`:37-38`) and assigned nowhere else, so
  `trackBufL[t].count < maxFrames` is never true. Delete. (See Concerns for
  the frame-count clamp the loop implies but does not provide.) S.
- **`SynthEngines.hidden`** is fine (used by `named` and `TestEngines`), listed
  here only because its grep looks suspicious. Keep.
- **`GroovyBoxTests.swift`** (`Tests/GroovyBoxTests/GroovyBoxTests.swift`):
  an XCTest `testPlaceholder` that asserts `true`. It is the only XCTest in
  the package and drags XCTest into the test bundle. `docs/testing.md:4-5`
  already calls it legacy. S.

Not dead, despite looking so: `DSPKarplus.karplusStrong` (used by the
`PitchSweepDrum` Swift reference, `PitchSweepDrum.swift:99`); every Swift
engine in `SynthEngines/` (each is the oracle of at least one
`StreamedFidelity` suite: 15 of 15 confirmed by grepping the fidelity test
files for the engine constructor); `highpassDouble`, `expDecayEnvelopeScalar`,
`attackRampScalar`, `asymmetricSaturation`, `waveFold`, `pinkNoise`,
`whiteNoise`, `normalize` (used only by those references, which is their
job); `SplitMix64` / `VoiceRng` (fidelity seeds); the `testDelayProcessors` /
`testTrackFXStates` / `testMasterFXState` accessors (22 test uses).

## Deduplicate

- **`setTrackFX` / `setMasterFX`** (Summary 4). 40 lines become about 15.
  Risk none. S.
- **Soft clip, four copies.** `SequencerCallback.swift:334-345` (L and R),
  `AudioExporter.swift:72-76` and `:178-182`, and the unused
  `DSPSaturation.softClip` which is exactly the callback's vvtanhf form. Use
  `softClip` in all three places. Note: the exporter currently uses scalar
  `tanh`, the callback `vvtanhf`; the "export/live parity" comment at
  `SequencerCallback.swift:331-333` is therefore not bit-true today. Moving
  export to `vvtanhf` changes export output by at most an ulp;
  `AudioExporterTests` compare against scalar `tanh` with a 1e-6 tolerance
  (`AudioExporterTests.swift:275-278`), which still passes. No pinned
  fingerprint covers export. S.
- **Step-length formula, five copies** (Summary 9). S.
- **Step-trigger rules, two copies.** `SequencerCallback.triggerStreamed`
  (`:110-130`) and `StreamedExport.buildTriggers` (`:147-170`) both encode
  "tonal note index, velocity, stem A at -spread / stem B at +spread with
  roles -1 / 1, else pan with role 0". A shared `TrackState.triggers(step:)`
  returning up to two `(pan, role, stemB)` tuples would keep live and export
  in step by construction. Allocation-free if it returns a fixed pair. S/M.
- **ROTATE knob in eight `AlgorithmControls` views.** Every generator view
  (`EuclideanControls.swift:9,23,33,54`, and the same four sites in Aksak,
  Cellular, Drunk, Fibonacci, Golomb, Phase, Polyrhythm) declares
  `@State rotate`, seeds it in `init`, draws the knob, wires
  `onChange(of: rotate)` to `setPatternOffset`, and reloads it in
  `loadFromMode`: 32 grep hits for the same four lines. A `RotateKnob(track:,
  patternView:, color:)` view removes about 60 lines and one more place to
  forget. S.
- **FM2 / FM4 / PhaseDist output stage.** `FM.cpp:54-58`, `:140-144` and
  `PhaseDist.cpp:98-100` repeat "hp, saturate(sig * gain, drive) * k, peak".
  Already in `TODO.md:97`. A `finishSample(...)` inline in `DSPCore.h` keeps
  the fingerprints only if it preserves the exact expression order and the
  per-engine constant (0.45 vs 0.5); the fidelity suites would catch a slip.
  S, low value.
- **RES-law tail shape.** `Ladder.cpp:53-63` and `Scream.cpp:367-379` are the
  same three-segment function (table law to RES 15, linear to the oscillation
  point at 16.5, quadratic to RES 20) with different constants. One
  `resLawTail(q, lawEnd, kOsc, kTop)` would remove the duplicate control flow.
  Both maps feed `ladderBitIdentity` / `screamBitIdentity`, so the refactor
  must keep the float/double promotions exactly as written (the ladder version
  computes in float, the scream in double). S, moves no fingerprint if done
  carefully, but verify both pins.
- **Test helpers.** `rms` is defined six times (`MasterBusTests.swift:508,567`,
  `LayeredStreamTests.swift:160`, `MetallicStreamTests.swift:113`,
  `BBDDelayTests.swift:89`, `KarplusRedesignTests.swift:108`), `thd` five
  times (`ConsoleBusBehaviorTests.swift:71`, `TransformerHarmonicsTests.swift:68`,
  `ValveHarmonicsTests.swift:59`, `LadderFilterTests.swift:320`,
  `ScreamFilterTests.swift:208`), `tempDir()` five times
  (`MasterFXStateTests:9`, `LFOBindingMuteTests:14`, `SessionPersistenceTests:8`,
  `SoundLibraryTests:7`, `FilterParamsTests:9`), `makeEngine()` three times
  (`TrackCopyPasteTests:10`, `RandomiseIntegrationTests:9`,
  `PatternUndoTests:14`). `DSPProbeHelpers.swift` already holds `rmsDb` and
  `harmonicAmplitude`; move the rest there. S.
- **`StreamedSetupPublisher.publishAll` and `publishStreamed`**
  (`StreamedSetupPublisher.swift:44-56` and `:104-118`) both bump the
  generation under the lock, calibrate, and publish under the lock with a
  re-check; `publishAll` is the synchronous form. One private
  `publish(track:params:gen:)` for the locked tail. S, low value.

## Simplify

- **`SynthEngine.render` seed boilerplate.** Eleven engines implement the
  unseeded `render(sampleCount:sampleRate:params:)` as four lines forwarding
  to the seeded render with `UInt32.random` (`VosimEngine.swift:40-42` is
  typical). Production never calls the unseeded form (`grep -rn
  "\.render(sampleCount" Sources` outside `SynthEngines/` is empty; post-B5
  ruling 6). Make the seeded render the protocol requirement and provide the
  random-seed forwarding as the protocol-extension default; the four
  noise-free engines then just drop the `seed:` parameter name. About 40
  lines. S.
- **`MeterUiState`** hard-codes 6 tracks (`:14,55,61`) where everything else
  uses `Const.tracks.count`, and re-reads `UserDefaults` for
  `peakHoldDuration` on every meter update (`:89,102-108`: 8 meters x 30 Hz =
  240 defaults reads per second). Cache the preference and observe the key.
  S.
- **Three UI refresh mechanisms for live audio data.** `MeterUiState` polls on
  a 30 Hz `Timer` (`:44`), `DynamicsPanel` has its own 30 Hz
  `Timer.publish` (`DynamicsPanel.swift:94,168`), and `KnobView` /
  `LFOWaveDisplay` redraw with `TimelineView(.animation)` (`KnobView.swift:276`,
  `LFOWaveDisplay.swift:23`). One display-link-driven source (the
  `TimelineView` pattern, already paused when stopped) would retire both
  timers. M, cosmetic risk only.
- **`rebuildMasterChain` on every transport start** (`SequencerEngine.swift:562-595`)
  allocates six fresh effect objects per start and exists only so cached
  params can be re-applied; the caches (`lastDynamicsParams`,
  `lastAnalogParams`) then double as UI hydration state. Building the chain
  once and calling `reset()` on start would drop the rebuild and the
  "re-apply cached params" dance. `MasterBusParamTests` pin the current
  behaviour ("chain survives start() rebuild"), so they change with it. M,
  moderate value; the limiter-ceiling-from-preference seeding must survive.
- **`TrackFXUIState` decoding** (`TrackFXUIState.swift:291-388`) is 60
  `try read(.key, \.key)` lines plus a 70-line `clampedToUIRanges`. The
  keypath group tables (`:241-267`) already enumerate every field; a
  `[CodingKeys: WritableKeyPath]` table would let one loop drive decoding and
  clamping, with `groupsCoverAllFields` still enforcing completeness. M, low
  urgency.
- **`SequencerPattern.anyTrackSoloed`** is recomputed per track per step
  (`isAudible` at `SequencerCallback.swift:203`; six `contains` scans per
  step). Compute once per step boundary. Trivial CPU, S.

## Optimise (runtime)

All items here are bit-identical unless stated.

- **Audio-thread locks and pattern copy per block** (Summary 2).
  `OSAllocatedUnfairLock` is a real lock: if the UI thread is inside
  `needsSwap`'s setter (which copies `pending` into `_snapshot` under the lock
  on every mutation, `PatternView.swift:91-95`) the render thread waits. The
  `snapshot` getter also copies a struct holding 6 tracks x 6 arrays plus 6
  `any SynthEngine` existentials every block. Fix: UI publishes into one of
  two pre-allocated `SequencerPattern` slots and bumps an atomic generation;
  the callback reads the slot by index and never copies; the old slot is
  released by the UI thread after the callback has acknowledged the swap.
  M. Sound unchanged; the `thread-safety-design` plan from 2026-04-01 predates
  the C++ pool and should be revised with it.
- **`Filter.cpp:491` per-sample exp/tan** (Summary 7). While at it,
  `shelfG(x.g)` (`:562`, two sqrt) is also constant when `dLog == 0`, and
  `sanitize` (`:35-48`) evaluates `ladderFeedback` and both `screamFeedback`
  maps (three `pow`) per block for every channel including the five SVF
  channels that never use them (`TODO.md:171` already notes this). Compute the
  k maps only for the model in use. S.
- **`SequencerCallback.swift:235-264`: clear-then-add.** Each track buffer is
  `vDSP_vclr`ed and then `vDSP_vadd`ed from the pool output, which is a copy
  in two passes; a single `memcpy` (or `cblas_scopy`) per channel does it in
  one. Twelve 512-float passes per block saved. S.
- **`Smoother::tick` runs for every slot every sample** (`DSPCore.h:119`) even
  when no slot is modulated (all `step[s] == 0`): up to 28 adds per sample per
  voice, about 340k adds per 512-frame block with 24 voices. A `bool moving`
  computed in `begin` would skip the loop. Not strictly bit-identical:
  `cur += 0.0f` turns a `-0.0` param into `+0.0`, so a slot whose base is
  exactly -0.0 would differ in sign of zero; no shipped default is -0.0, and
  the fidelity suites use defaults, but say so in the commit. S.
- **`ModulationMonitorState.publish`** (`:80-91`) copies 6 x 81 doubles per
  block through bounds-checked accessors; a `memcpy` of the row would do, but
  the cost is already small. S, low value.
- **UI: `StreamedEngines.isTarget`** rebuilds the slot-key array through the C
  API for every knob on every `SoundEditor` body evaluation
  (`StreamedEngines.swift:131-140`, `SoundEditor.swift:107`; `TODO.md:89`).
  Cache `targetKeys` per engine kind. S.

Not worth doing: the per-engine `(f & 15) == 0` coefficient update idiom
appears in 15 voices but is part of the mirrored Swift behaviour; the
`VoiceSet` switch dispatch is the design (no virtuals); `gdsp_render`'s
output clear is 6 x 2 x 512 stores.

## Tests and build

- **Serial `smoothingWired` loops** (Summary 3) in `FM4StreamTests.swift:74`,
  `FM2StreamTests.swift:94`, `PhaseDistStreamTests.swift:89`,
  `ModalStreamTests.swift:66`, `KarplusStreamTests.swift:116`,
  `VosimStreamTests.swift:108`, `PulsarStreamTests.swift:99`,
  `StochasticStreamTests.swift:93`, `QuindarStreamTests.swift:126`. Each
  renders two full hits per slot (FM4Op: 23 slots x 2 x 1 s of audio). The
  FM4Op one is 6.5 s wall and the suite containing it is the run's critical
  path (11.2 s of an 11.2 s run). Parameterise over slots. S.
- **The `@MainActor` chain.** 74 `@MainActor` annotations across 28 test
  files; every `@MainActor` suite's tests report about 7.8 s wall because
  they queue behind one another on the main actor. Once item 1 lands this
  chain becomes the bottleneck. Most of those suites only need the main actor
  for `Preferences.shared`; the ones that build a `SequencerEngine()` and
  `publishAll` synchronously (`TrackCopyPasteTests.makeEngine`, `:10-17`) do
  21 KarplusStrong calibrations each. Share one published engine per suite
  or drop `@MainActor` where only `Preferences(defaults:)` with a private
  suite is needed. M.
- **Duplicated helpers** (see Deduplicate). S.
- **XCTest placeholder** (see Delete). S.
- **Coverage map drift.** `docs/testing.md` does not mention 40 test files,
  among them `ModulationGoldenTests`, `TypedParamsStressTests`,
  `KnobHaloTests`, `ThemeTests`, `SoundLibraryTests`, `MixModulationTests`
  and `FilterTestSupport`. Either add rows or state that the map lists DSP
  and model suites only. S.
- **Build.** `Package.swift` and `project.yml` are consistent; every `.cpp`,
  `.h` and `.swift` under `Sources` is in the committed `project.pbxproj`.
  The bench target compiles on every `swift test` but is one file and its
  test returns immediately without `GROOVY_BENCH`; not worth changing. No
  compiler warnings in the full build.

## Docs

- **CLAUDE.md:85**: recommends `VDSPBiquad` "for any filter whose
  coefficients change during a live knob drag"; nothing uses it and the
  track filter is C++. **CLAUDE.md:89**: `ContentView` composes
  `TransportToolbar`, not `TransportBar`; `GroovyTheme` no longer exists
  (`grep -rn GroovyTheme Sources` is empty) and the font helper is
  `Font.mono(_:weight:)` (`Theme/Typography.swift`). S.
- **README.md:38,147,256** describe `VDSPBiquad` as used by the delays and
  reverbs (false); **README.md Project Structure** lists
  `AlgorithmPicker.swift`, `BassPitchEditor.swift`, `GroovyTheme.swift`,
  `TransportBar.swift`, none of which exist. S.
- **`docs/engines/MASTER_BUS_EFFECTS.md:29,38,39,256`** list `VDSPBiquad`,
  `mixArrays` and `ramp(from:to:count:)` as primitives to reuse. S.
- **`docs/TUNING_SYSTEMS.md`** (684 lines) is a spec at the `docs/` root,
  against CLAUDE.md's rule that specs live in `docs/plans/` with a date
  prefix. Move it (and update the `TODO.md:243` link). S.
- **`TODO.md`** has 106 open items. Several overlap with findings here and
  could be closed together: `:89` (`isTarget` rebuild), `:97` (FM output
  stage), `:171` (filter per-sample math and `sanitize` k maps), `:173` (move
  `makeStreamedSetups` to Support). Items `:87`, `:99`, `:105` list C++ CPU
  candidates that are still open (confirmed: `Modal.cpp:55` sets
  `strikeEnv` every 16 samples without a change guard;
  `MetallicPartials.cpp:101` advances `fmPhase` with shimmer off).
- **`docs/engines/FILTERS.md`** opens with the implementation history of
  three stages (`:1-13`) and keeps separate "Ladder tests", "Tests", "Ladder
  CPU", "Scream CPU" and "Final record after the character pass" sections;
  the living reference would read better with the history moved into the
  three design docs' Results sections and one Tests and one CPU section.
  M, documentation only.
- `docs/testing.md:5` and `README.md:108` / `CONTRIBUTING.md:16` "no Python"
  lines are fine (naming context); `docs/engines/NEW_SYNTH_ENGINES.md` has
  every proposal marked DONE or REMOVED and could be retired to a one-line
  pointer. S.

## Concerns found on the way (not redundancy, worth a look)

- **No frame-count clamp in the callback.** `trackBufL/R`, `masterL/R` are
  1024 floats (`SequencerEngine.swift:37-42`) and `sequencerRender` writes
  `frameCount` samples into them without clamping (`SequencerCallback.swift:236-241,268-273`).
  `AVAudioSourceNode` normally delivers at most the engine's maximum frames
  per slice, but a device asking for more than 1024 would overrun. Either
  size the buffers to `GDSP_MAX_FRAMES` (4096, what the C++ pool already
  assumes) or `min(frameCount, 1024)`.
- **"Export/live parity" of the soft clip** is not bit-true today (scalar
  `tanh` vs `vvtanhf`), see Deduplicate.
- The `thread-safety-design` plan (2026-04-01) and the post-B5 plan's "no
  lock" claim should be corrected once Summary 2 is done.
