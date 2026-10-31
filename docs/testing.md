# Testing -- groovy.swift

The test suite lives in `Tests/GroovyBoxTests/` and uses Swift Testing
(`import Testing`, `@Suite`, `@Test`, `#expect`). One legacy XCTest placeholder
(`GroovyBoxTests.swift`) remains; new tests should use Swift Testing.

## Running tests

```bash
swift test                                      # full suite
swift test --filter SequencerPatternTests       # one suite
swift test --filter FM2OpTests.testRender       # one test
swift test --parallel                           # parallel (default for Swift Testing)
```

Tests run against the `GroovyBox` target via `@testable import GroovyBox`, so
internal types are reachable from test code.

### Optimised debug builds

`Package.swift` builds the debug configuration optimised: the `GroovyBox`
module with `-O -assert-config Debug`, the test target with `-O`, and the C++
`GroovyDSP` target with `-O2` (its `-ffp-contract=off` and other flags
unchanged). The full suite runs in about 10 s instead of about 200 s. At
`-Onone` the per-sample loops in the engines and the test metrics (click
sweeps, pitch measurement) are slow on their own, and run in parallel they
serialise on a global lock in the Swift runtime's type-metadata cache.

The configuration is still debug, so `#if DEBUG` helpers, `@testable import`
and the C++ allocation counter keep working. The allocation tests therefore
check the optimised C++ that ships; the positive-control probe
(`gdsp_debug_allocate_for_test`) stores its pointer in a volatile sink, or
clang would elide its new/delete pair.

To debug unoptimised in lldb, set `GROOVY_ONONE=1` on the command (it changes
the build graph, so the next build without it rebuilds):

```bash
GROOVY_ONONE=1 swift test --filter SomeTests
```

The Xcode project (`project.yml`) is unaffected and still builds Debug
unoptimised.

Long checks are split into parameterised cases so they run in parallel, for
example `FMBitIdentityTests.lowerHalfCycleExact` (8 disjoint slices of one
sweep) and the per-engine `TuneTests` cases.

### Release benchmark (`GroovyBoxBench`)

`Tests/GroovyBoxBench/` holds the streaming CPU benchmark
(`StreamingBenchmark`). It is a separate test target because
`GroovyBoxTests` does not build in `-c release` (it uses DEBUG-only helpers).
Run it with `GROOVY_BENCH=1` set on the command itself:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

It runs one case per streamed engine, plus "MetallicPartials heavy" (10
partials, long decay, 200 BPM, so the pool stays at 24 live voices). It runs
them one after another at user-interactive QoS and prints wall-clock and
thread-CPU mean / p99 / max. The gate is thread-CPU max < 25% of the
512-frame budget: thread CPU time leaves out preemption by other threads,
which otherwise spikes the wall-clock max of every engine.

The filter cases ("Waveguide all filters", ladders, screams, each also as
"switching") run at RES 2; "Waveguide all screams top" and "Waveguide
screams switching top" run every track and the master at RES 20, so the
DIODE top-of-RES stage and the screaming loop are inside the gate. "Waveguide all
ladders top" and "Waveguide ladders switching top" do the same on the ladder at RES 20,
so the breathing resonance is inside the gate; both miss the max bar by 0-1.4 points and
are accepted by ruling (mean and p99 are under it; see `docs/engines/FILTERS.md` "Ladder CPU").

Set `GROOVY_BENCH=1` per command; do not `export` it. `Package.swift` reads
it and, when set, declares only the bench target, so an exported variable
makes every later `swift build` / `swift test` in that shell skip
`GroovyBoxTests`.

The C++ allocation counter (`gdsp_alloc_counter_begin` / `_end`, used by the
"render allocates nothing" tests) is compiled in only in debug builds, via
the `GDSP_ALLOC_COUNTER` define (`Package.swift` debug configuration and the
Xcode Debug config). In release builds it counts nothing and returns 0.
The malloc counter (`gdsp_malloc_counter_begin` / `_end`, malloc and free
from Swift and C++ on the calling thread) sits next to it with the same gate;
see `AudioThreadSafetyTests`.

## Coverage map

Pure-logic modules are unit-tested. Audio rendering is verified by asserting
non-silent output and correct sample counts rather than bit-exact waveforms.

| Suite | Area | What's tested |
|-------|------|---------------|
| `AudioThreadSafetyTests` | Render callback (`SequencerEngine.renderBlock`, `sequencerRender`) | Counts malloc and free on the calling thread with the debug-only malloc counter (`gdsp_malloc_counter_begin` / `_end`, in `Sources/GroovyDSP/AllocCounter.cpp`; libmalloc's `malloc_logger` hook, 16 per-thread slots so parallel tests can count; compiled out of release; blind under Address Sanitizer; `end` returns -1 if all slots are busy). Checks: the counter sees Swift and C++ allocations; the first block allocates nothing (after `warmAudioThreadGlobals`); pattern swaps, preset loads, restart after stop and resume after an export pause allocate nothing; 20 step changes allocate nothing (step indicator is an atomic, no dispatch); an edit burst never loses the last edit; no torn pattern; the 30 Hz poll updates `currentStep` and flushes dirty edits; fixed choke table; 4096 and 5000-frame callbacks stay inside the buffers and equal chunked rendering; a shorter pattern swapped in mid-play does not trap; the atomics round-trip. `Rig` drives `sequencerRender` directly, `EngineRig` drives a real engine's `renderBlock` |
| `WhatsNewTests` | `Models/WhatsNew`, `WhatsNewPresenter`, `BuildID` | Suites "What's New" and "What's New presenter": build id parsing and ordering, launch decision (first launch, same build, skipped builds, unknown build, downgrade), Help selection, headline strings, presenter with an injected store (never `.shared` or `UserDefaults.standard`), launch check runs once, no build does nothing, unreadable stored value counts as first launch |
| `ReleaseNotesTests` | `Models/ReleaseNotes` | Notes sanity: entries newest first and unique, every entry has content and an ISO date, the `project.yml` build has an entry, the generated `GroovyBox.xcodeproj` matches `project.yml`, notes are user-facing (no internal names) |
| `DSPTests` | `DSP/` primitives | Biquad low/high/band-pass response, envelopes, noise, saturation, wave-fold, ramp |
| `SynthEngineTests` | `SynthEngines/` registry | All engines registered, `defaultParams` keys match `paramRanges`, non-silent output, correct sample count |
| `ClapEngineTests`, `FM2OpTests`, `WaveguideTests`, `VosimTests`, `PulsarTests`, `StochasticTests`, `PhaseDistTests`, `ScannedTests` | Per-engine detail | Signal-chain specifics: discrete param labels, parameter sensitivity, algorithm/waveform variations |
| `RhythmGeneratorTests` | `RhythmGenerators/` | Known patterns (Euclidean clave/cinco/bossa, Aksak presets, Golomb rulers, cellular Wolfram rules, Fibonacci ranges and modulo wrap) |
| `RotationTests` | Pattern rotation | Offset 0 is identity; positive/negative offsets rotate correctly on single-stem and multi-stem generators |
| `StepFillTests` | `Sequencer/StepFill` | Each fill at 16/12/32/1 steps; Clear is empty; labels and help text |
| `BrushStrokeTests` | `Sequencer/BrushStroke` | Paint vs erase from the first cell; each cell once; gap filling horizontally, diagonally, in reverse, and after leaving the grid |
| `PatternHistoryTests` | `Models/PatternHistory` | Push, undo, redo, redo cleared by a new edit, capacity 64, same-key coalescing within 1 s (not across keys; keys are per track), renameLast, clear, discardLastPush restores redo, trimmed entries and coalescing (and does nothing after an undo) |
| `PatternUndoTests` | Undo in `PatternView` / `SequencerEngine` | Per-mutator undo / redo round trip (click, stroke, fill, shift, roll, Back, mode, generator, note, length); history clear() empties both stacks; no-op edits (rotate to the same value, unchanged generator, clearing an empty track) record nothing and keep redo, and a real edit after still records; Back after an undone roll skips the current pattern |
| `TrackCopyPasteTests` | `TrackClipboard`, paste, clear | Pattern, generator and sound arrive; FX, mix, name, colour, mute / solo do not; LFO bindings re-resolve on paste (a key the pasted engine has resolves to its GDSP id and slot, one it lacks goes inactive) and back on undo; setup republished; clear of Manual, Euclidean and Polyrhythm tracks (generator set last, stems checked, multi-stem clear republishes) and paste undo |
| `LFOBindingMuteTests` | `LFOBinding.enabled` | Flag codable and legacy decode (missing key is on), session round-trip through `SessionPersistence`, live and export skip via `accumulateLFOs` / `StreamedExport.tickLFOs`, halo reach, assign drag / click / cap, re-resolve and migration keep the flag |
| `LFOBindingRowTextTests` | `Views/Routing/LFOBindingRowText` | Heading count over cap, switch tooltips for on and off, remove and accessibility labels. The row layout itself (switch placement, dimming, truncation) is checked by hand |
| `PatternToolbarTests` | `PatternToolbar`, `PatternCommands` | Tooltip text and key commands; Edit menu forwards to the responder chain while a text field, modal, sheet or panel is key |
| `GridHitTesterTests` | `Sequencer/GridHitTester` | Point to cell; horizontal gap maps left; vertical gap / outside map to nil; wider leading pill still maps |
| `PatternViewBrushTests` | `PatternView` brush / fill / shift | Manual brush syncs `manualSteps`; generated rows convert to Manual with displayed steps; no-op brush keeps generated mode; Polyrhythm drops stems + fires drift hook; Phase edits source (short source is a no-op); fills keep velocities/notes and cover 32 steps; shift moves steps/velocities/notes and wraps; Manual offset is always 0, including legacy presets |
| `ParamCurveTests` | `Models/ParamCurve` (suite lives in `SoundRandomiserTests.swift`) | Normalise / denormalise round-trip per range; knob-travel mapping stays inside the param range |
| `SoundRandomiserTests` | `SoundRandomiser` | Randomise and mutate stay in range, `note_hz` untouched, mutate step span of 0.10 of travel, discrete mutate probability, discrete label count matches range for every engine |
| `PatternRandomiserTests` | `PatternRandomiser` | Every rhythm mode keeps its case and valid bounds, randomise sets length to S, mutate keeps the generator's own length (Euclidean N), tiny patterns never trap |
| `RollHistoryTests` | `RollHistory` | LIFO per track, sections independent, capacity 16, clear semantics, pattern revision bumps on push and pop |
| `RandomiseIntegrationTests` | `SequencerEngine` rolls + Back | Roll then Back restores exact params / pattern (Manual, Drunk, Polyrhythm, Phase stems), scope of rolls, history cleared on engine change / loads, foreign-engine params discarded on Back |
| `SequencerPatternTests` | `Sequencer/` data model | Default 16 steps x 6 tracks, track manipulation, groove sample conversion |
| `SequencerEngineTests` | Engine lifecycle | Starts not-playing, `initBridge` readiness, start/stop, pattern swap flag |
| `EngineSelectorTests` | Track engine swapping | `TrackState` display name, changing engine clears stale params, defaults repopulate |
| `NewPatternTests` | File > New Pattern (`SequencerEngine.newPattern`, `GroovyPreset.blank`, `FileCommands`) | Blank preset follows preferences and lists every track; New equals a fresh launch (tracks, FX, LFOs including running state, mixer, master bus caches); preferences, master volume and clipboard survive; session flags and histories reset; transport stops; one publish; Open bumps pattern revisions and clears histories; `clearFXTails` silences delay; enabled-state gating, panel and modal blocking, attached-sheet blocking (needs a window server) and alert copy. `AudioThreadSafetyTests.firstBlockAfterNewNoAlloc` checks the first two blocks after New allocate nothing |
| `PresetTests` | `.groovy` save/load | `RhythmMode` Codable round-trip for every mode, full session round-trip |
| `FilterBankTests` | `GroovyDSP` filter bank (C API) | Small-signal response against the RBJ biquad at 2x rate, notch depth, self-oscillation pitch and level, resonance bound, drive level, small-signal rise, DC, driven self-oscillation and resonance bound, alias floor (-45 dB, ADAA), DRIVE sweep smoothness, ADAA switch-on smoothness (`adaaSwitchSmooth`, -40 dB re a 12 kHz tone), DRIVE step silence, ADAA large input and precision, DRIVE-0 pinned renders, ramp smoothness, type and on / off fades, zero allocation, hostile params, NaN input falls back to dry, bit identity, chunk invariance (long call equals 512-frame blocks, so live / export parity), primed channel starts without fade-in |
| `LadderFilterTests` | Ladder filter, SVF 24, MODEL / SLOPE / TYPE fades (C API) | Small-signal response against the analytic linear TPT ladder (`ladderSmallSignal`), native RES law prominence (`ladderResLaw`, `kIsPerEngine`), NOTCH depth, passband compression / THD / cutoff move / ring (`ladderPassbandCompression`, `ladderCutoffMovesWithLevel`, `ladderRingDampedByBody`, `ladderRes15Peak`, `ladderLoudKickRing`, `ladderFreqSweepSmooth`, `ladderDriveSweepSmooth`), BASS shelf (`bassFloor`, `bassHoldShelf`, `ladderBass0Levels`), self-oscillation pitch / level / start, BASS hold and ramp, kick bound, NOTCH upper skirt (-6 dB floor), low-cutoff sweep, SVF 24 small signal and self-oscillation, `modelSlopeSwitchSmooth`, `typeRetargetSmooth`, `midFadeRetarget`, `modelSwitchWhileOscillating`, `modelSwitchLevel`, `ladderSlopeTypeStep` (plain `<= 3x` since the one-k rule; see `FILTERS.md` Switching), seeded handovers into LADDER (`ladderHpSeededOnHandover`, `ladderNotchSeedCapBelowTop`, `ladderHpSeededHandoverKick`: post-switch peak within +1 dB of the larger steady peak via `handoverPeakDb`, which is `ScreamFilterTests.handoverBars` without the -20 dBFS floor), prime and chunk invariance, zero allocation and hostile params, NaN input, ladder fingerprint pin (`ladderBitIdentity`, re-recorded by the warmth pass), ladder warmth and resonance (2026-10-24: `ladderRes17Sings`, `ladderRing185VsSvf`, `ladderRingH2`, `ladderOutputDc`, `ladderHpLowEnd`, `ladderBreathing`, `ladderBreathOffBelow15`, `ladderBreathFadeSmooth`, `ladderBreathHandover`, `ladderRingSideband`, `ladderBreathClean`, `ladderPitchSag`, plus the test-only probe `gdsp_debug_filter_bypass_ladder_breath`; `ladderPassbandCompression` also checks passband H2), ladder fatness (`ladderWeightVsSVF`: 30-200 Hz of kick and bass within -1.5...+2 dB of SVF 24; `ladderKickAttack`: kick first 50 ms against the shipped values; `ladderBassHarmonics`: bass harmonic density no-regression bars; `ladderDriveRange`: THD at DRIVE 1 at least 2.5x DRIVE 0; `ladderAliasDrive1`: 12 kHz fold at DRIVE 1 capped at the measured -29.2 dB + 1) |
| `ScreamFilterTests` | SCREAM filter, CLIP and DIODE voicings at both slopes (C API) | Small signal against each voicing's linear model (`screamSmallSignal`), native RES law (`screamResLaw`), NOTCH depth, character (`clipPassbandGrit`, `clipPeakHarmonics`, `diodePassbandGrit`, `diodeWeakUntilTop`, `diodeRingOverridden`, `diodePitchPulledByInput`, `clipOscillationPushedByInput`, `modelsAreDistinct` (LADDER 12 vs CLIP 12 at 1.5 dB since the ladder warmth pass), `clipVsLadder12Asymmetry` (even/odd balance H2 - H3, ladder H2 windows)), CLIP scream level over FREQ (`clipScreamLevelFlatOverFreq`), alias floors (`clipAliasFloor`, `diodeAliasFloor`), BASS (`clipToDiodeAtBass0`, `diodeBassSweep`, `screamBass0Levels`), self-oscillation pitch / level / start / stability per type (`screamSelfOscillation`, `screamOscillationLevelPerType`, `screamOscillationStart`), DIODE high-RES passband trims (`diodeHighResTrim`, Hann-windowed probe), roughness against LADDER (H2, H3, odd-order THD since the ladder warmth pass), kick bounds, BASS hold and BASS 0 drop, recovery after a hit, low-cutoff sweep, switch curvature for MODEL / VOICE / SLOPE / TYPE / combined (`screamSwitchSmooth`), mid-fade retarget, oscillating handovers (`screamModelSwitchWhileOscillating`, `voiceSwitchWhileOscillating`, `clip24TypeWhileOscillating`, `clipHighFreqHandover`; the bars come from `handoverBars`: peak over the larger steady post-switch peak, floored at `peakFloor`, which every caller states (-20 dBFS for new NOTCH / BP bars, 0 on the pre-existing ones; no default), dip over windows of at least one period of FREQ under the quieter of the source's level in the 0.5 s before the switch and the destination's steady level, an `Issue` if the source is not stationary; `handoverBarsHelper` checks the helper), filter handover seeds (2026-10-31: `tapPhaseTable`, `clipHpTapPhase`, `hp24PhaseMatchedHandover`, `lp12PhaseMatchedHandover`, `handoverSeedPathPins` (fingerprints of the seed path: zero-angle pairs at RES 20, which include the CLIP / DIODE caps, and every pair at RES 5 / 10), `midFadeRetargetRotated`, `screamFreeRingTable`, `diodeSeedCapped`, `clip24SeedCap`, `diodeSeedBlowUp`: loop peak under 1.5 x the larger steady peak at RES 12 / 15 / 16.5 / 16.8 / 17; `diodeSeedBandDips`: loop dips into DIODE HP 12 / 24 at 110 Hz, RES 16.6-17.3, within 3 dB of shipped main's per-case figure (the sweep's `dipQuietDb`, the DIODE ceiling's taper, 2026-10-31); the FREQ-aware limit (2026-10-31): `diodeSeedFreqBand` (loop dips and floored peaks into DIODE HP 12 / 24 at 440 / 880 Hz, RES 16.5-17.3, against shipped main's per-case figure), `diodeSeedFreeRingBand` (free-ring LADDER -> DIODE HP 12 / 24 at 440-1760 Hz, RES 16.6-17.3, floored peak within +1 dB), `diodeSeedUnrotatedBelowOsc` (SVF / CLIP into DIODE HP / BP at 110 Hz RES 12 / 15, seed unrotated below RES 16.5), `diodeSeedLowFreqPin` (seeds at 110 Hz RES 16.8 and 60 Hz RES 17 bit-identical to the RES-only taper) and `diodeSeedTopFreqFinite` (19 kHz, RES 16.5 / 16.8, finite and under 1.5 x); each case in the three band tests asserts a -40 dBFS floor on `min(srcPreDb, dstEndDb)` (`flooredPeakDb` is the floored peak the bars read) and the cells the law leaves outside a bar are excluded by name, not by a looser bar; probes `gdsp_debug_filter_tap_phase`, `gdsp_debug_scream_free_ring`), prime and chunk invariance, zero allocation, hostile params (bad voice), NaN input, per-voicing fingerprint pins (`screamBitIdentity`), DIODE top-of-RES stage on a 130 BPM kick-and-hat loop (`diodeTopPumping`: gain reduction about 1.7 / 5 / 10 dB at RES 17.5 / 18.5 / 20 within 2 dB, recovery before the next kick; `diodeTopHarmonics`: scream H2 / H3 above -30 dB; `diodeTopOffBelow17`: bit-equal to the bypassed stage below RES 17; `diodeTopFadeSmooth`: RES triangle 16-20 curvature within 3x; `diodeTopLoudSnare`: peak bound and recovery; `diodeTopHandover`: SVF / LADDER / CLIP into DIODE, GR and level; `diodeTopAlias`: under-band alias with the clipper engaged; `diodeTopScreamAlias`: scream-alone folds at RES 20 no worse than 1 dB over the bypassed stage), using the test-only probes `gdsp_debug_filter_diode_gr` and `gdsp_debug_filter_bypass_diode_top` |
| `FilterHandoverSweepTests` | Diagnostic sweep of every filter MODEL handover (disabled: runs only with `GROOVY_HANDOVER_SWEEP=1` or `GROOVY_HANDOVER_DUMP=...`, writes CSV / float32 under `GROOVY_HANDOVER_OUT`) | Every ordered pair of SVF / LADDER / CLIP / DIODE at every TYPE and SLOPE, FREQ 60 / 110 / 220 / 440 / 880 / 1760 / 5000 Hz, RES 12 / 15 / 16.6 / 16.8 / 17 / 17.6 / 18.5 / 20 in the default grid, and a summary line that counts the audible handovers (source and destination above -40 dBFS) missing a bar, free ring and the kick-and-hat loop; per handover the oscillating-handover bars plus time-aligned dips (re the louder steady render, `dipAlignedDb`, and re the quieter, `dipQuietDb`, which `diodeSeedBandDips` reads through the shared `measure`), source stationarity and pitch estimates, and raw dumps of named cases. Also `diodeRingUp` (runs only with `GROOVY_DIODE_RINGUP=1`): the DIODE's free ring-up from dither on silence by FREQ and RES (60-1760 Hz, RES 16.6-17.6), which prints `ringup:` lines and is the measurement behind the FREQ law. Not a bar; the record is `docs/plans/2026-10-30-filter-handover-research.md` and `docs/plans/2026-10-31-diode-seed-limit-research.md` |
| `FilterParamsTests` | Filter params and migration | Exponential FREQ curve, DRIVE target, NOTCH clamp, FREQ binding conversion and `filterCurve` marker, ladder state defaults and round trip (`oldPresetDefaults`, `ladderStateRoundTrip`), SCREAM state (`screamPresetDefaults`, `screamStateRoundTrip`: voice defaults to CLIP, bad voice clamps, the master keeps its own voice), `filterBass` target, and the SLOPE jump (`slopeJumpOnlyFromMenu`: `selectingModel` / `selectingVoice` set the native slope, SVF leaves it, a saved LADDER at 12 dB survives save / load and `applyAllTrackFX`) |
| `FilterIntegrationTests` | `FXProcessor` and export | FREQ modulation release returns the cutoff, DRIVE modulation reaches the filter, export applies the track filter, export starts filtered |
| `MasterFXStateTests` | Master FX state | Editing the master filter leaves the selected track alone, master filter / crush / stutter round trip through `SessionPersistence`, old file loads the master off, BYPASS lit holds the master clean after preset load (`MasterBypassLoadTests`), master ladder state and bypass (`masterLadderBypass`), master SCREAM model and voice kept through bypass (`masterScreamBypass`) |
| `FXTests` | Per-track FX | Filter / bit crusher / stutter produce different output from bypass, block-vs-sample equivalence |
| `DelayTests` | `DSP/` delays | `DSPCircularBuffer` read/write, Euclidean/BBD/PerBand/PitchShift/Waveguide delay processors produce tails |
| `DelayStabilityTests` | `DSP/` all delay + reverb engines | NaN recovery (one poisoned sample -> 2 s clean -> last 0.5 s finite), 10 s stability hammer at max knobs (peak < 4.0, no NaN) for every engine; perBandStereoSeparation (L impulse -> R wet < -40 dB rel L) |
| `DelayWiringTests` | `DelayEffect`, `SequencerEngine` | Euclidean reset lifecycle (reset -> process returns wet signal); BPM resync for all tracks with sync-enabled delays |
| `EuclideanDelayTests` | `DSP/EuclideanDelay` | `tapCountMatchesKnob` (TAPS=N -> N echoes), `wetLevelNormalized` (wet/dry within +-3 dB), `timeDragNoClick` (TIME step boundary delta < 5x steady-state), `syncTimesClampToBuffer` (no wrap-aliasing on long sync divisions) |
| `BBDDelayTests` | `DSP/BBDDelay` | `echoTimeMatchesKnob` (100 ms knob -> 100 +-3 ms echo, two chips), `shortTimesReachable` (10 ms target reachable on all chips), `lfoRateIsReal` (< 15 direction reversals/s at 2 Hz rate), `driveLevelDiscipline` (wet RMS within +-2 dB across drive 0.5--3), `pt2399NoDC` (|mean| < 1e-3 at drive 3), `bbdAliasRejection` (3-pole cascade alias image < -14 dB rel wet tone on MN3205 at short delay) |
| `WaveguideDelayTests` | `DSP/WaveguideDelay` | DECAY at non-unity IMPED, tuning accuracy on Fifth preset, Unison beats above 1 kHz, tail survives DECAY drag, drive level flat, Custom differs from Fifth, wet is stereo, ringout terminates within 1.5x T60 |
| `ReverbTests` | `DSP/` reverbs | `ReverbPrimes` tables, FDN/Spring/Diffusion/Granular/Plate/Modal reverb tails and decay |
| `ReverbCalibrationTests` | `DSP/PlateReverb`, `DSP/DiffusionReverb`, `DSP/SpringReverb` | `plateDampDirection` (HF index decreases as damp rises), `plateT60Honest` (within +-30%), `plateSizeTwoWorks` (no wrap at SIZE 2/MOD 1), `diffusionIsStereo` (tail corr < 0.9), `wetLevelsMatched` (all three within +-3 dB of FDN), `toneIsAudible` / `springDampDirection` / `springT60Honest` / `bouncePreservesEnergy`, `diffusionPerCombModDecorrelated` (per-comb offsets differ at a sampled instant; staggered phases confirmed) |
| `ModalGranularTests` | `DSP/ModalReverb`, `DSP/GranularReverb` | `modalT60Honest`, `dampTiltsSpectrum`, `audibleOnImpulse` (wet > -30 dBFS on unit impulse), `driveIsCharacterNotVolume`, `modalParamDragKeepsTail`; Granular: `pitchZeroIsUnison`, `pitchDownWorks`, `decayExtendsTail`, `spreadIsContinuous`, `densityLevelNormalized` |
| `MasterBusTests` | `DSP/MasterBusChain` | Empty chain is passthrough; compressor/limiter gain reduction; Tape/Transformer/Valve/Console saturation character; `tapeLevelNeutralProgram` (program-signal enable vs bypass within +-1.5 dB bands per fixture); `effectResetClearsState` (per-effect: loud signal then reset then quiet -- no residual tail) |
| `BusLimiterSafetyTests` | `DSP/BusLimiter` | Brickwall ceiling on spike and under drive; Inf/NaN recovery; ceiling-change click budget |
| `MasterBusParamTests` | `SequencerEngine` + all 6 master effects | Partial dict does not reset unrelated params; chain survives start() rebuild with cached params; limiter ceiling seeded from preference; engine cache read API returns last-pushed values (hydration contract) |
| `ValveHarmonicsTests` | `DSP/ValveAmplifier` | Push-pull H2 dominant at default bias; curve compresses (not expands) with level; bias monotonic; sag bloom on attack; EVEN adds no DC; tube presets differ; level-neutral at defaults; `valveAliasingAtHighDrive` (12 kHz high drive: worst non-harmonic fold < -50 dB after 4x OS); `valveGroupDelayMatchesHardcode` (dry-delay ring buffer length == `groupDelaySamples` -- self-protects the constant against FIR changes); `valveDelayCompensatedAtDefaultMix` (1 kHz and 5 kHz flat within 1 dB at default mix -- no comb filter) |
| `TransformerHarmonicsTests` | `DSP/TransformerSaturation` | HARM generates real 2nd harmonic; no THD floor at zero knobs; drive is character not volume; level-neutral at defaults; LF saturates first; Custom core differs from Neve; HP knob is absolute Hz; RESO runs without gating sidebands; sustained bass stable at extremes |
| `ConsoleBusBehaviorTests` | `DSP/ConsoleBusAccumulation` | Clean at minimum drive; drive span >= 3x; asym adds no DC; asym vanishes at low level; slew engages on bright material; slew transparent at knob max; density lifts low end; AIR knob change no click; level-neutral at defaults |
| `DSPProbeHelpers` | Shared test utility | `harmonicAmplitude(signal:bin:fundamental:sr:)` (Goertzel-style projection), `rmsDb(_:)`, `renderSine(freq:amp:seconds:sr:)` -- reused across the five new master-bus suites |
| `TapeWowFlutterTests` | `DSP/TapeMachine` wow/flutter | Calibration: flutter depth 0.001 -> <0.4% pitch deviation; wow depth 0.003 -> <0.9%; cross-speed consistency; stability ordering (speed 0 > speed 2); transient-coupled flutter boost (loud > quiet); `tapeNoiseIsDeterministic` (two instances same seed produce bit-identical output; noise present and pink-ish) |
| `WaveshaperOversamplerTests` | `DSP/WaveshaperOversampler` | `identityIsUnityGain` (flat across audio band, both 2x and 4x, within 0.2 dB); `identityAddsNoDistortion` (H2/H3 < -80 dB for identity nonlinearity); `fourXBeatsTwoXOnSteepCurve` (4x vs 2x at 12 kHz steep curve: 4x must beat 2x by >= 10 dB and reach < -38 dB worst fold) |
| `PipelineTests` | `Sequencer/SequencerCallback` | 4-pass pipeline end-to-end on a synthetic `AudioBufferList`; stem B of a drifted multi-stem track triggers the drifted sample; for every streamed engine in `StreamedEngines.registry`: the track is audible through the stream and a synth LFO binding changes its output; a unipolar gain binding at LFO -1 leaves the level at the knob; the default bass (KarplusStrong) streams per-step notes on both the additive (C1) and KS loop (A3) paths |
| `LFOAmountPolarityTests` | `LFO` / `LFOBinding` amount and polarity | Bipolar and unipolar contribution math (unipolar stays on one side of the knob for every shape), default +0.15, `amount` / `polarity` round-trip with the old `depth` key still decoding, polarity surviving a preset round trip |
| `LFOPreviewTests` | `DSP/LFOPreview`, `LFOShape.output` | Cycles per bar (synced and free, invalid tempo gives 0), cycle counts on the curve, polarity range, phase shift, playhead alignment, parity with the audio-thread shape maths, S&H staircase anchored to the bar start, stopped curve, bounded and finite output at extreme rates |
| `LFOMonitorStateTests` | `Models/LFOMonitorState` | Publish round trip of live phase, defaults, extra LFOs, bar position stepping through 16 steps, degenerate inputs (step -1, stepSamples 0) give 0, bar position stays in 0..<1 for non-16-step patterns |
| `SyncedLFOGridTests` | `LFO.tick` sync path, `SequencerPosition.stepsElapsed` / `gridSteps` / `armForStart`, `StreamedExport.tickLFOs` | Synced LFOs locked to the rounded step grid: a 1/32 LFO at phase 0 on every bar start through the real callback (100 bars at 120 / 133.7 / 97 BPM) and at tick level (1000 bars), across a mid-block tempo swap (120 -> 137), and in the export LFO pass (1000 bars); grid 0 at the first step's first sample; LFO monitor phase and bar position follow the grid, including on a 12-step pattern; S&H draws once per cycle (with and without phase offset); free-rate output bit-identical to the accumulator |
| `LFORateMappingTests` | `LFORateMapping` | Free knob ends (0.05 and 20 Hz) and round trip, clamping of out-of-range Hz, sync index and division mapping, mode switch keeping both Hz and division, Hz label |
| `KnobKeyboardTests` | `KnobView` keyboard / accessibility | Arrow step sizes by modifier, `detentNudge` (one detent per arrow press on detented knobs), accessibility adjust moving one detent |
| `ModulationReachTests` | `ModulationLookup.reachDown` / `reachUp` | Bipolar reach both sides, unipolar one side by amount sign, mixed LFOs summing per side with disabled LFOs adding none, band clamping to the knob range |
| `AssignAmountDragTests` | Assign-mode drag mapping | Up is positive at knob sensitivity, clamped to -1...1; jittery unbound drag counts as a click (default amount); bound drag keeps the mapped value |
| `AssignModeTabTests` | Assign mode editor tab | The Sound and FX tabs stay open when assign mode starts; the pitch editor and algorithm view give way to Sound |
| `ModulationAssignStateTests` | `ModulationAssignState` | Begin / cancel / commit, 4-binding cap, section auto-enable; a drag binds an unbound target with the dragged amount, edits an existing binding without stacking, dragging to 0 keeps an inactive binding, a drag at the cap binds nothing |
| `GroovyDSPFoundationTests` | `GroovyDSP` engine table (B2) | ABI 4 and the setup's aux arrays; unknown engines have no slots / prepare / hit; Waveguide slots are all targets; hostile params render finite; RNG streams; smoothing switch is per handle |
| `VoiceRngTests` | `DSP/VoiceRng` | Bit-identical draws vs the C++ `Rng` for several seeds and streams; seeded pink normalises by the C++ peak; `Float.pi` matches the C++ `kSwiftPi` |
| `PitchSweepStreamTests`, `DualOscStreamTests`, `MetallicStreamTests`, `LayeredStreamTests` | Streamed percussion ports (B2) | Slot table matches the Swift engine (ranges, curves, target flags); fidelity vs the seeded Swift render on the spec cases (RMS error <= -60 dB, peak within 0.1 dB); hostile params; per-slot click sweeps (plan ruling 6); structural params read at trigger; latched cut fades into structural cuts (DualOsc body, Metallic hit end, Layered tone and air); closed hat chokes a streamed open hat (Metallic); engine switch while a voice rings (PitchSweep) |
| `KarplusStreamTests`, `ModalStreamTests` | Streamed tonal ports (B3) | Slot table (Modal `body_modes` structural); fidelity vs the seeded Swift render on the spec cases, bass notes 0 / 10 / 20 and (Modal) every mode count; hostile params; one calibration per note; per-slot click sweeps; KarplusStrong: unmodulated integer KS length, a `note_hz` LFO slews to a latched fractional length, a hit triggered below 80 Hz stays additive, extreme loop stays finite; Modal: a strike LFO can raise a strike from base level 0 (ruling 7) |
| `FM2StreamTests`, `FM4StreamTests`, `PhaseDistStreamTests` | Streamed FM and phase-distortion ports (B4) | Slot table (pitch slot, tonal flag, no structural params); fidelity vs the seeded Swift render on the spec cases, bass notes 0 / 10 / 20, full operator feedback in every algorithm, every wave (RMS error <= -60 dB, peak within 0.1 dB; the operator loop is bit-exact unmodulated); hostile params and hostile menu values (`checkHostileDiscrete`: out-of-range algo / wave render as the nearest valid value); FM2Op: an attack LFO after the ramp leaves the hit bit-identical, a decay LFO starting mid-hit changes nothing before the first modulated block and does not jump the level; FM4Op `op4_wave` (the fifth menu param) reaches the voice; per-slot click sweeps with per-slot param sets (`sweepCases` doc comments hold the measured tables) |
| `VosimStreamTests`, `PulsarStreamTests`, `StochasticStreamTests`, `ScannedStreamTests` | Streamed pulse, stochastic and mass-spring ports (B5) | Slot table (Scanned `sc_masses` structural, Stochastic percussion); fidelity vs the seeded Swift render on the spec cases, bass notes 0 / 10 / 20 (tonal three) and busy cases (VOSIM both formants with full noise, gap fill and 16 pulses; Pulsar masking and noise on every shape; Stochastic every distribution x interpolation and crush + resonance + fold; Scanned every mass count step and the stiffest, fastest, most nonlinear chain) (RMS error <= -60 dB, peak within 0.1 dB); hostile params and hostile menu values; one calibration per note (tonal) or per track (Stochastic); VOSIM / Pulsar: a full-depth Tune LFO keeps every period sounding at C1 and B3, a noise LFO from mid-hit leaves the samples before it exact (ruling 3); Stochastic: a density LFO past the trigger point count keeps the hit moving to its end (cap lift, ruling 6; proven with a no-lift mutant); Scanned: `sc_strike` / `sc_strike_pos` take the LFO at trigger, not inside the hit; smoothing wired for every (in-hit) target slot; per-slot click sweeps (`sweepCases` doc comments hold the measured tables) |
| `StreamedKitTests` | Streamed default kit (B2-B5) | `everyEngineStreams`: every engine in `SynthEngines.all` streams and has its registry entry; `noAllocationMixedB5`: VOSIM (noise, gap fill, both formants), Pulsar (full masking, noise), Stochastic (Drunk, resonance, fold, crush), Scanned (128 masses, nonlinear, Noise shape), FM4Op and PitchSweepDrum on six tracks with every slot of every track moving allocate nothing over 2,000 blocks; mixed engines on six tracks allocate nothing over 2,000 blocks of triggers, steals, chokes and sweeps; tonal and percussion engines mixed (KarplusStrong on both paths, Modal, Waveguide) with engine-tagged LFO offsets allocate nothing; `noAllocationMixedB4`: FM2Op, FM4Op (full feedback), PhaseDist, KarplusStrong, Modal and PitchSweepDrum on six tracks with every slot of every track moving allocate nothing over 2,000 blocks; the smoothing check takes per-engine `smoothingParams` for slots inert at defaults (FM2Op `op2_feedback` with `fm_algo` 2, PhaseDist `pd_res_freq` with `pd_wave1` 5, Pulsar `pu_mask_rate` with `pu_masking` 0.5, Stochastic `st_res_freq` with `st_resonance` 0.5); every default kit engine streams; five busy kit tracks never exceed 24 live voices (`gdsp_debug_live_voices`) and steals fade; every LFO target of every streamed engine reaches the per-sample smoothing (smoothing on vs off renders differ); Waveguide trigger-time targets (`wg_excite_time`, `wg_position`) change a new hit but not a ringing one; trigger-time targets (Waveguide `wg_excite_time`, `wg_position`, Scanned `sc_strike`, `sc_strike_pos`) are listed in `unsmoothedByDesign` |
| `WaveguideStreamFidelityTests`, `StreamingVoicePoolTests`, `StreamingIntegrationTests`, `StreamedExportTests` | Streaming core (B1) and export | Waveguide fidelity; voice pool triggers, steals, chokes, sweeps and allocation; Swift bridge (registry, slot keys, setups, publishing); streamed export for every registry engine, including synth LFO bindings and unipolar vs bipolar polarity |
| `ParamMigrationTests` | `Models/ParamMigration` | Old pitch, bend and feedback params convert on load (old pitch knobs dropped, Tune 0; `pitch_bend` to `ks_bend` semitones via `bendSemitones`; `ks_feedback` to `ks_ring` seconds at A2 via `ringSeconds`); new keys fill at defaults; LFO bindings on an old pitch key move to Tune |
| `TuneTests`, `SwiftTuneTests` | Tune knob (C++ core and Swift engines) | Slot tables and params; measured pitch at Tune -12 / 0 / +12 on every streamed tonal engine and on Vosim, Pulsar, Scanned; fidelity vs the Swift reference at three tunes; a Tune LFO on C1 stays at C1 plus the LFO; no-note trigger equals C2 (pitch and gain); randomiser range -7...7; signed "st" label |
| `KarplusRedesignTests` | `KarplusStrongEngine` | Bend lands on the note on the string and the additive voice; Ring tail on both voices and at any Loop Drive; Sub Octave NOTE doubles the sub frequency; Brightness and Loop Drive change low notes; extremes (Ring 8, Loop Drive 1, Bend 24) finite, bounded and decaying (late tail RMS under half the early RMS); streamed fidelity per case |
| `Support/PitchMeasure` | Shared test utility | Autocorrelation fundamental of a render window with parabolic peak interpolation (`fundamental(_:sampleRate:from:count:minHz:maxHz:)`), good to well under 1% on tonal hits |
| `Support/StreamedFidelity` | Shared test utility | Seeded streamed vs Swift render, spec cases, `checkSlotTable`, `checkHostile`, `checkHostileDiscrete` (out-of-range menu values stay finite and equal the nearest valid value), `modulatedHit` (one hit with a constant offset on a slot) |
| `Support/StreamedSweep` | Shared test utility | `StreamedSweep.ratio` (curvature-spike click metric, smoothing on and off) and `StreamedSmoothing.difference` (smoothing-wired check) |
| `Support/UnstreamedTestEngine` | Shared test utility | A test-only engine with `streamKind == 0`, for the publisher and menu behaviour of engines that do not stream (silent track, no Sound section) |
| `Support/TestEngines` | Shared test utility | `TestEngines.all` / `named(_:)`: `SynthEngines.all` plus the unregistered QuindarTone, for tests that map registry names to engines |
| `AudioExporterTests` | `Export/AudioExporter` | Correct sample count per tempo/steps, stem-vs-master consistency, bypass-FX option; multi-stem stems mirror at drift 0 and diverge with drift, coincident stem hits sum two voices like live playback |
| `TimbreDriftTests` | `DSP/TimbreDrift` | Deterministic per seed, stable FNV-1a track seeds, per-key draws unaffected by added params, offsets within +/-(drift x 25%) of range and clamped, discrete / `note_hz` / unranged params untouched, drift 0 is identity, offsets scale linearly with drift |
| `QuindarStreamTests` | Streamed QuindarTone (engine 15, post-B5 cleanup) | Slot table (`tone_duration` structural); fidelity vs the seeded Swift render on the spec cases and busy cases (worst -71.09 dB RMS, peak 0.0 dB); hostile params; per-slot click sweeps with noise zeroed (only `tone_level` provable), smoothing wired for every target slot |
| `PatternViewDriftHookTests` | `PatternView.onDriftInputsChanged` | Fires on entering / leaving multi-stem modes and on drift change of a multi-stem track; silent for single-stem drift changes and re-generation within a mode family |
| `MIDIExporterTests` | `Export/MIDIExporter` | Percussion track note mapping, variable-length quantity encoding, tempo meta event |

SwiftUI views (`Views/`) are not unit-tested -- verify them by running
`swift run` and driving the UI manually.

## Writing new tests

1. Create `<Area>Tests.swift` (or extend an existing suite) under
   `Tests/GroovyBoxTests/`.
2. Use the Swift Testing form: `@Suite("Name") struct Foo { @Test(...) func bar() { #expect(...) } }`.
3. For DSP work, assert against properties rather than bit-exact output: correct
   length, finite samples (no NaN/Inf), non-silent peak (`peak > 0.01`),
   parameter sensitivity (changing a knob changes the output), and RMS bounds
   after filters.
4. For rhythm generators, compare against a known boolean pattern -- these are
   deterministic and easy to hand-verify.
5. For anything that touches the audio thread, test via the public API
   (`SequencerEngine`, `PatternView`) rather than invoking the render callback
   directly; use `PipelineTests` as the template if you need to drive an
   `AudioBufferList`.

Audio quality is verified by ear. If the output sounds like Vogon poetry,
something has gone terribly wrong.
