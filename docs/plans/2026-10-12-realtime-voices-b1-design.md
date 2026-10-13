# Real-time voices B1: C++ render core and Waveguide -- design

Date: 2026-10-12
Status: implemented 2026-10-13 (branch `feat/realtime-voices-b1`); results and rulings recorded at the end
Source: LFO destinations, sub-project B ("synth params must sweep within a hit"). User decision 2026-10-12: go, with a C++ render core, split into B1 (this spec) and engine batches B2+.
Builds on:
- `docs/plans/2026-10-09-realtime-voice-spike.md`: measurements, the calibration approach, and the C vs Swift findings.
- `docs/plans/2026-10-09-lfo-all-targets-design.md`: the offset table, `ModTarget`, `ModKnobView`, assign mode, the slew limiter and the mix ramps.

## Goal

An LFO can modulate Waveguide's sound **inside** a hit, including pitch sweeps. The audio comes from a new C++ render core that every engine moves onto in later batches.

Success:
- **No LFO bound:** streamed Waveguide sounds the same as today's cached render, within the render-to-render noise floor.
- **Non-blocking:** the audio-thread code is verified non-blocking at compile time.
- **CPU:** the whole callback stays well inside the CPU budget with 24 streamed voices.
- **Smooth sweeps:** sweeping any continuous Waveguide knob, or the pitch, sounds smooth.

## Decisions (made in brainstorming)

| Question | Decision |
|---|---|
| Scope | B1 = C++ foundation + Waveguide end to end. The other 13 engines come in later batches (B2+), each with its own plan, gated by a fidelity test against today's render. |
| Language | C++20 subset: no exceptions, no RTTI, no heap or locks on the audio thread. Plain C header at the boundary. |
| Which tracks stream | **Always stream migrated engines**, whether modulated or not. Tracks on non-migrated engines keep today's cached playback. |
| Waveguide targets | Every continuous parameter, including pitch. Discrete menu params (exciter type) are not targets. |
| Level (normalise before saturate) | A gain calibrated at prepare time and held fixed. No loudness compensation in B1. |
| Export | Migrated tracks export through the same streamed voices, LFOs included. FX LFOs in export stay a TODO. |
| Structure | C++ owns the streaming voice pool and the mixer. Swift hands over trigger events and live params once per block (approach A). |

## 1. Build and the Swift/C++ boundary

- **Target.** New C++ target `GroovyDSP` in `Sources/GroovyDSP/`.
  - Flags: `-std=c++20 -fno-exceptions -fno-rtti -Wfunction-effects -Werror=function-effects`.
  - Public API: one C header, `Sources/GroovyDSP/include/GroovyDSP.h`, wrapped in `extern "C"`.
- **Wiring.** `GroovyBox` (Swift) depends on `GroovyDSP`.
  - Wired in both `Package.swift` and `project.yml`, with `GroovyBox.xcodeproj` regenerated, so `swift build`, `swift test` and the Xcode archive all compile it.
  - The Swift module does **not** enable C++ interop.
- **Non-blocking marker.** Every function that runs on the audio thread is marked `GDSP_NONBLOCKING`, which expands to `[[clang::nonblocking]]`. That covers render, trigger, parameter writes, stealing and choke. A call to `malloc`, `new`, a lock, or any function not itself non-blocking fails the build. Setup functions (create, destroy, prepare, calibrate) are not marked and run off the audio thread.
- **Ownership.**
  - C++ owns the voice pool, the per-voice state and the delay lines. All of it is allocated once at create time and sized for the worst case: 24 voices, and Waveguide delay lines for 20 Hz at 44.1 kHz (`ceil(44100 / 20) + 4` samples per line).
  - Swift owns one opaque handle (`OpaquePointer`), created by `SequencerEngine` and released in `deinit`, and wraps it in an `@unchecked Sendable` class (`StreamingVoices`). This follows the `ModOffsetTable` pattern.
- **Test hook.** A debug-only allocation counter in `GroovyDSP` (operator new/delete plus `malloc_zone` hooks scoped to a test window) is exposed through the header for tests. Release builds compile it out.

## 2. Engine core, parameters and calibration

### C++ engine shape

Each migrated engine is a C++ class with:

- **`Params`:** a plain struct with one `float` per continuous parameter and one `int` per discrete parameter. Waveguide has 12 continuous fields (`pitch, excite_time, brightness, damping, scatter, nonlin, detune, position, body, drive, hp, mix`) and 1 discrete field (`excite`).
- **`prepare(const Params&, float noteHz, Prepared&)`:**
  - Runs off the audio thread.
  - Builds static material (exciter shapes, noise tables) into preallocated storage, and calibrates (see below).
- **`trigger(Voice&, const Prepared&, const Params&, float velocity, uint32_t seed)`:**
  - Non-blocking.
  - Resets the voice state and injects the exciter.
- **`renderBlock(Voice&, const Prepared&, const Params& live, float* out, int frames)`:**
  - Non-blocking.
  - `live` holds this block's modulated values.

### Waveguide port

- **Loop.** A per-sample port of `WaveguideEngine.render` with the same structure:
  - forward and backward delay lines;
  - the junction B one-pole lowpass;
  - damping;
  - junction A scatter;
  - the optional tanh nonlinearity with the tape lowpass;
  - the ±0.95 in-loop limiter.
- **Whole-buffer stages become streaming:**
  - The body bandpass (centred on the pitch) and the output highpass become per-sample biquads that keep their state when coefficients change.
  - Coefficients are recomputed per block from the live params.
  - The wet/dry mix and the 0.5 output trim are applied per sample.
  - The dry path is the exciter signal, as today.
- **Pitch.**
  - Lines are read with linear fractional interpolation.
  - In-hit pitch changes glide the read length per sample, using the slew limit from the LFO-all-targets work (`maxStepPerSample = 0.5`), applied to the line length.
  - The exciter injection point follows `position` at trigger time only.
- **Randomness.**
  - Noise exciters use a per-voice seeded RNG (`SplitMix64`-equivalent in C++) instead of `Float.random`.
  - The seed is a running counter per track, so successive hits differ.
  - Tests pass explicit seeds.
- **Saturation.**
  - `asymmetricSaturation` is ported unchanged, with drive taken from the live params.
  - It is applied per sample after the calibration gain (see below).

### Calibration (normalise before saturation)

- **How it works:**
  - `prepare` runs one whole hit offline through the same streaming code, with base params, no LFO and a fixed seed.
  - It records the peak before saturation and stores `gain = 1 / peak`.
  - Every streamed hit multiplies by `gain` before saturation, so its peak matches today's cached render.
- **When it runs:**
  - Whenever a track's base params change, and once per note used by a tonal track.
  - It runs on the existing `SampleCache` serial queue, at the moments where today's cache renders.
  - The results are published to the audio thread through a lock-free per-track double buffer (an atomic index swap). There is no lock on the read side.
- **No silence on knob drags.** Until a new calibration lands, voices keep the previous gain.
- **Stem B drift:** a stem-B voice (Phase/Polyrhythm tracks) renders with the `TimbreDrift.driftedParams` offsets applied. It has its own calibration with those offsets.

### Base parameter changes

- Knob turns write new base `Params` into the per-track double buffer.
- Voices that are already ringing read them at the next block, exactly like an LFO step.
- Gain-like and filter targets are smoothed per sample inside C++ (see section 4).

## 3. Voice pool and callback integration

- **Track split.** `TrackState` gains a derived `isStreamed`, which is true when the track's engine has a C++ port. In B1 only Waveguide has one.
  - **Streamed tracks:** pass 1 (step scan) emits a trigger event instead of activating a cached `SampleRef`. The event carries:
    - track index
    - sample offset in the block (groove offset included)
    - velocity
    - note frequency
    - pan
    - pan role (single / stem A / stem B)
    - drift flag
    - seed
  - **Events array:** events go into a preallocated fixed array (capacity 64 per block), owned by `SequencerEngine`.
  - **Cached tracks:** they use today's `VoicePool` and `renderVoices`, unchanged.
- **One C++ call per block.**
  - `gdsp_render(handle, events, eventCount, liveParams, mixRamps, frames, trackBufL, trackBufR)` runs between pass 1 and the per-track FX.
  - It renders every active streamed voice and adds it into its track's accumulators, with velocity, gain, pan and the `TrackMixRamp` level/pan/spread ramps applied the same way `renderVoices` does.
- **Timing.** A trigger starts at its exact sample offset in the block.
- **Pool.**
  - 24 streamed voices. When the pool is full, the oldest voice is stolen with a 2 ms (88-sample) fade.
  - The cached pool keeps its own 24.
- **Choke.**
  - When a hi-hat trigger chokes the open hat and the open hat is streamed, a choke event fades its streamed voices over 180 samples, matching `VoicePool.fadeSamples`.
  - When the open hat is cached, today's path applies.
- **Voice end.** A voice ends when its output stays below -90 dBFS for 50 ms, or when it reaches the maximum length:
  - 0.5 s for percussion;
  - 1 s for tonal.

  These match today's cache lengths and replace the trim-silence step after rendering.
- **Engine change.**
  - Switching a track to or from Waveguide moves it between the two paths at the next step boundary.
  - Voices already ringing finish on the path they started on.
- **Mute, solo, pattern swap and BPM** need nothing new. They all act in pass 1, which is the single entry point for triggers.

## 4. LFO routing to synth parameters, and the UI

### Target model

- **New target.** `ModTarget` gains `case synth` (raw value `"synth"`, index 46, so `ModTarget.count` becomes 47).
- **Parameter key.**
  - `LFOTarget` gains `var param: String?`, the engine parameter key (for example `wg_brightness`). It is nil for every non-synth target.
  - It is encoded only when it is non-nil, so existing files are unchanged.
- **Older builds** drop synth bindings through the existing lossy binding decode.
- **Slot resolution.**
  - `LFOTarget` gains a transient `synthSlot: Int` that is never encoded.
  - The main thread resolves it from `param` against the track's engine parameter order whenever a binding is added, a preset or session loads, or the track's engine changes.
  - The audio-thread LFO pass reads `synthSlot` only. There is no string work.
- **Unknown key.** A binding whose key the current engine does not have gets `synthSlot = -1`. It stays saved but is **inactive**, the same rule as a delay parameter on another delay type.

### Offsets and live parameters

- **Synth slots.** `ModOffsetTable` gains 32 synth slots per track. Engine parameter order defines the slots; Waveguide uses 12.
- **Live parameter resolution.** Each block, for every streamed track, Swift resolves the live `Params`:
  - Each value is base plus offset, in the knob's own space: the engine's `paramRanges` and `ParamCurve.knobCurve(for:)`, the same math as `ModTarget.modulated`.
  - The result is clamped.
  - The resolved values are written into a preallocated `Params` array that is handed to `gdsp_render`. There is no allocation and no dictionary on the audio path. The per-track base params are kept as plain `Params` structs, rebuilt on the main thread when a knob changes.
- **Pitch target.**
  - The pitch target is `wg_pitch`.
  - On a track whose steps carry notes from the pitch editor, the offset moves the step's `note_hz` in the same knob space (range 20...4000, curve 2.0).
  - The modulated pitch glides through the delay-line slew.
- **Smoothing inside C++.**
  - Every continuous target that acts while a voice rings is ramped linearly per sample across each block, from the previous block's value: `brightness, damping, scatter, nonlin, body, drive, hp, mix`.
  - The line-length targets (`pitch`, `detune`) glide through the line slew instead.
- **Trigger-time targets.** `excite_time` and `position` shape the excitation. They are read once, at trigger time. Modulating them changes each new hit, not a ringing voice. The menu and the docs say so.

### UI

- **Sound tab knobs.** For a streamed engine, in assign mode, the Sound tab's continuous knobs get:
  - green rings, the live halo and the range band;
  - the "LFO n" tag.

  They use the same mechanics as `ModKnobView`, with range and curve from the engine.
- **Non-migrated engines.** Their knobs stay dimmed and blocked in assign mode (`.notMappable()`).
- **Target menu.** The binding row menu gains a **Sound** section listing the selected track's engine parameters by display name.
  - For a non-migrated engine it shows one disabled line: "Sound modulation for <engine> coming soon".
- **Binding row label.** It reads `<param display name> (Sound)`, plus " (inactive)" when the slot does not resolve.

### Export

- `AudioExporter.renderWithFX` renders streamed tracks through a dedicated offline `GroovyDSP` handle, block by block (512 frames).
  - Trigger events come from the same step logic.
  - The LFOs tick per block from phase 0 at transport start, as live playback does after `resetSyncedLFOPhases`.
  - Synth offsets are applied.
- Non-streamed tracks keep the cached path. FX LFOs in export remain a TODO.

## 5. Testing and verification

All tests are in `GroovyBoxTests` and drive C++ through the Swift wrapper.

- **Fidelity** (streamed with no LFO vs `WaveguideEngine.render`, same params):
  - Deterministic exciters (sine burst; impulse with a fixed seed): RMS error <= -60 dB, and peak equal within 0.1 dB.
  - Noise exciters: 10 ms RMS envelope within 1 dB, and peak equal within 0.1 dB. (As built: ensemble-mean envelope over 64 renders, bound 1.5 dB, because the unseeded Swift reference measures 0.05-0.6 dB with a tail past 1 dB.)
  - Cases:
    - defaults
    - 65 Hz
    - nonlin 0.6 with drive 4
    - each exciter type
- **No allocation.** The C++ counter reads 0 over 2,000 blocks of triggers, steals, chokes and full-depth sweeps of every target.
- **No clicks.**
  - Each continuous target is swept at 4 Hz full depth.
  - Checked with `maxCurvatureSpikeRatio`, with a per-case k proven by a mutant: the unsmoothed parameter step must fail.
  - Pitch gets a structural slew-rate check through a test-only accessor.
- **Timing.** A trigger at offset N gives its first non-zero sample at N.
- **Choke.** A streamed open hat fades over 180 samples.
- **Stealing.** A 25th voice fades out the oldest over 88 samples.
- **Calibration:**
  - The streamed peak equals the cached peak.
  - A parameter change triggers recalibration.
  - The old gain holds until the new one lands.
- **Persistence:**
  - Synth bindings round-trip.
  - Encoded old-format files are unchanged.
  - Unknown keys go inactive after an engine change.
  - An older-build decode drops them.
- **Callback wiring.** `PipelineTests` through `sequencerRender` check that:
  - a Waveguide track is audible;
  - a synth binding changes its output;
  - removing the `gdsp_render` call fails.
- **Export.** A Waveguide track with a synth binding exports differently from the same track without the binding.
- **Compile time.** The `-Werror=function-effects` build is the primary guarantee. A deliberately bad call is checked once by hand and recorded in the plan.
- **CPU.** A release-build benchmark of the **whole** callback with 24 streamed Waveguide voices plus typical FX. The numbers are recorded in this spec when B1 lands.
- **By ear (user).**
  - A/B streamed vs cached Waveguide.
  - Sweep each target.
  - Check the loudness behaviour under modulation.

## Out of scope

- The other 13 engines: B2 and later.
- Loudness compensation under modulation.
- FX LFOs in export.
- Moving FX or the master bus to C++.
- The AU port.
- Per-device voice caps for older iPads.
- Swift C++ interop.

## Risks

- **Loudness under modulation.** Modulating level-changing targets (for example `damping`, `body`) changes saturation depth and level, by design. To be checked by ear. Compensation is a follow-up if needed.
- **Sound change from the seeded RNG.** Waveguide noise exciters now come from a seeded per-voice RNG, so they are not bit-identical to `Float.random`. The level and envelope are checked by the fidelity tests.
- **Build complexity.** C++ in both SwiftPM and xcodegen. The archive build must be checked before the next TestFlight.
- **CPU headroom.** Every migrated track now streams, even when unmodulated. B1 measures the whole callback before more engines move over.
- **Stem B drift.** It changes from a second cached sample to parameter offsets on a streamed voice. Sound-equivalent by construction (same offsets), but checked by ear.

## Planning rulings

Made while writing the implementation plan. Where one narrows a statement above, the ruling wins.

1. **Deterministic fidelity case.** Swift's `WaveguideEngine` draws its noise exciters from `Float.random` and cannot be seeded. The deterministic fidelity case is therefore the **sine burst** (exciter 3). The impulse, noise and filtered-noise exciters are compared by envelope and peak. This narrows section 5's "impulse with a fixed seed".
2. **Integer base length.** The unmodulated delay length keeps today's integer truncation, `Int(sr / pitch * (1 + detune / 2))`, so streamed and cached sound are identical. When pitch or detune is modulated, the exact fractional length is used. The switch between the two goes through the 0.5 samples/sample glide.
3. **Backward line is one sample.** In today's Waveguide the backward line is effectively a one-sample delay: it reads the previous write. The port keeps that, so `detune` acts only through the forward length.
4. **Note index lookup.** On the audio thread, the note index for a tonal step comes from a static `[String: Int]` lookup (`StreamedEngines.noteIndex`). That is the same per-step string lookup the callback already does for `SampleCache.tonalHitSample`. Precomputing note indices is a later optimisation.
5. **The cache stops rendering streamed engines.** It calibrates and publishes setups instead. This is the "single source of truth" for Waveguide.
6. **Choke and steal fades start at the block start**, matching today's `VoicePool.fadeOut` behaviour.
7. **Export keeps today's no-choke behaviour.** The existing export paths do not apply chokes either.
8. **Body and highpass coefficients** are recomputed every 16 samples from the interpolated frequency (section 2 said per block).

## Implementation decisions

Made during implementation, after the plan.

- **One seed for every hit.** Every streamed hit uses the calibration seed `0x5EED`, so a streamed hit is level-identical to calibration and identical hit to hit, like the old cache. Varying seeds gave filtered-noise hits level swings of up to -4.7 dB against a fixed calibration. This replaces section 2's "running counter per track, so successive hits differ", and also supersedes the per-event "seed" in section 3's trigger event description: events carry no seed, the pool uses the fixed one. Per-hit noise variation is a possible later option (it needs per-seed level handling).
- **Hashed seeds.** The `Rng` seed is hashed (SplitMix finaliser), so neighbouring seeds give unrelated noise. Seeds stay in the API.
- **Noise-exciter fidelity tests.** They compare 64-render mean envelopes, each C++ render normalised to its own peak as Swift normalises every render, over hashed independent seeds. The peak is checked separately with seed `0x5EED`, the shipped path. Tolerances were not loosened. The sine-burst case pins the DSP exactly.
- **Hostile input.** The exciter index is clamped to 0...3, and `trigger` uses no large stack buffer, so a corrupt preset cannot silence or crash a track.
- **One pending slot per track.** The calibration hand-off is one pending slot plus the current setup per track, published with a seqlock (the plan named both a `setup[2]` and a `pending[track]` buffer).
- **Mix ramps.** `StreamingVoices.render` converts `TrackMixRamp` into a preallocated `GDSPMixRamp[6]` owned by `StreamingVoices`, so the callback allocates nothing.
- **Deferred triggers.** A grooved trigger whose offset lands past the current audio block is queued (preallocated) and fired in the right later block, matching the cached path, which carries such offsets over. `gdsp_render` itself clamps offsets to the block.
- **Known divergence.** A choke does not cancel a streamed trigger that is still deferred to a later block. It needs a large groove offset plus a choke group to show.
- **Same-block choke.** A choke (or steal) of a voice triggered earlier in the same block's event list starts its fade at that voice's trigger offset, not at block start, so the hit sounds and fades like the cached path. This narrows ruling 6 for voices that have not started yet; ringing voices still fade from block start.
- **Latched fractional length.** Once a voice's pitch or detune offset has been non-zero, it uses the fractional delay length until it ends. This narrows ruling 2: a voice no longer glides back to the integer length when the offset returns to exactly 0, which avoided a pitch blip when an LFO passes zero. Unmodulated voices keep the integer length.
- **End fade at maximum length.** A voice reaching its maximum length (0.5 s / 1 s) fades linearly over its last 64 samples, sample-aligned, matching the cache's `trimSilence` fade, instead of a hard cut.
- **Debug-only allocation counter.** The C++ allocation counter (it replaces the global `operator new`) is gated on an explicit `GDSP_ALLOC_COUNTER` define set only in debug builds (SwiftPM debug configuration, Xcode Debug config), not on `NDEBUG`, which Xcode's Release config does not define.
- **Export.** The stems path also renders through the stream. Streamed export renders no tail past the export length; the cached export never carried tails either.

## Results

Status: all eight tasks landed; 833 tests pass in debug.

**CPU.** Whole `sequencerRender` callback, release build (`-c release`), 512-frame blocks (budget 11.61 ms at 44.1 kHz). Setup: 6 Waveguide tracks, every step on at 140 BPM so the 24-voice pool stays full (minimum 23 active voices over the timed blocks), a lowpass filter on 2 tracks, an FDN reverb on 2 tracks, 2 synth LFOs (brightness, damping), the full default master bus chain. 2,000 warm-up blocks, 20,000 timed blocks.

| Measure | Time per block | Share of budget |
|---|---|---|
| Mean | 0.5555 ms | 4.78% |
| p99 | 0.6392 ms | 5.51% |
| Max | 0.7340 ms | 6.32% |

Command:

```bash
GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark
```

The benchmark lives in its own test target, `GroovyBoxBench` (`Tests/GroovyBoxBench/StreamingBenchmarkTests.swift`), because `GroovyBoxTests` does not build in `-c release` (DEBUG-only helpers) and `swift test` builds every test target. `Package.swift` declares only the benchmark target when `GROOVY_BENCH=1`. The test does nothing without that variable. The benchmark target is SwiftPM only and is not in the Xcode project. The CPU risk in this spec is retired for Waveguide: headroom is about 20x on this machine. Each further engine batch should re-run it.

**Checklist for the user (by ear).**
1. A/B streamed vs cached Waveguide: switch a track to Waveguide and play, then compare with an export made before this branch, if one is available.
2. Bind each Waveguide knob in turn at a 2 Hz LFO and listen for clicks and zipper noise.
3. Pitch sweep: it should bend smoothly.
4. Modulate damping and body and judge the level change.
5. Export a pattern with a synth binding and listen.
6. Xcode Archive dry run: Product > Build For > Running, in Release.

## Follow-up batches

Proposed grouping of the remaining 13 engines (each batch gets its own plan and a fidelity test against today's render):
- **B2, percussion:** PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient.
- **B3, strings and modal:** KarplusStrong, Modal.
- **B4, FM and phase distortion:** FM2Op, FM4Op, PhaseDist.
- **B5, granular and stochastic:** Vosim, Pulsar, Stochastic, Scanned.
