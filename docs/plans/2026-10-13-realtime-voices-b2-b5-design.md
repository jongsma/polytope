# Real-time voices B2-B5: the remaining 13 engines -- design

Date: 2026-10-13
Status: approved for planning
Source: B1 shipped Waveguide on the C++ render core (`docs/plans/2026-10-12-realtime-voices-b1-design.md`). User decision 2026-10-13: port every remaining engine before other work, in four batches.
Builds on:
- `docs/plans/2026-10-12-realtime-voices-b1-design.md`: the C API, voice pool, calibration, synth LFO targets, streamed export and their rulings. Everything there still holds unless this spec says otherwise.
- `docs/plans/2026-10-09-realtime-voice-spike.md`: measurements and the calibration approach.

## Goal

Every registered synth engine renders live in GroovyDSP, so an LFO can modulate every continuous Sound parameter of every engine **inside** a hit, the way Waveguide works since B1.

Success:
- **Fidelity:** with no LFO bound, each streamed engine matches its Swift render sample for sample (RMS error <= -60 dB, peak within 0.1 dB) under a shared seed.
- **Smooth sweeps:** sweeping any continuous knob of any engine sounds smooth.
- **Non-blocking:** all new audio-thread code passes `-Werror=function-effects` and the zero-allocation tests.
- **CPU:** the whole callback stays under 25% of the block budget (512 frames, release) with 6 tracks of the batch's heaviest engine and 24 voices.
- **By ear:** the user signs off each batch before the next one starts.

## Decisions (made in brainstorming)

| Question | Decision |
|---|---|
| Scope | The 13 engines in `SynthEngines.all` other than Waveguide. `QuindarTone` is not registered and stays out. |
| Cadence | Four batches B2-B5. One spec (this one); each batch gets its own plan, branch, task reviews, whole-branch review, user ear check and squash merge. The next batch starts only after the user's ear check. |
| Foundation | Lands in B2, before its engines: multi-engine voice storage, an engine table, tonal vs percussion calibration, a data-driven Swift registry, seeded Swift engines. |
| Fidelity method | **Seed the Swift engines** so every engine, noisy or not, gets an exact-match test. Replaces B1's ensemble-envelope method for new engines. |
| Noise per hit | Fixed calibration seed `0x5EED` for every streamed trigger, as in B1. Identical to today's cached playback. Per-hit variation stays a TODO. |
| Discrete params | Menu params (algorithm, waveform, mode) are not LFO targets and change only between hits, as in B1. |
| Layering | See "Architecture: layers" below. |

## Architecture: layers

Target architecture, recorded here so later work keeps the line:

| Layer | Language | Owns |
|---|---|---|
| Backend | C++ (GroovyDSP) | All real-time DSP. Today: voices, voice pool, calibration. |
| Frontend for backend | Swift | The C API wrapper (`StreamingVoices`), param-to-slot mapping and calibration scheduling (`StreamedEngines`), setup publishing (`SampleCache`), app state and presets. Setup, mapping and publishing only, never per-sample work. |
| Frontend | Swift (SwiftUI) | Views. |

Today the sequencer callback, LFOs, per-track FX, the master bus and export also run real-time DSP in Swift. That stays for B2-B5: it is mature, lock-free and block-rate, and moving it buys nothing for the LFO goal. It moves into the backend only together with a plugin-format port (AU, v1.x; other formats, vx.x), when one portable core pays off.

Rule from B2 on: **new real-time DSP goes into C++.** The frontend for backend gains no per-sample code.

## 1. Foundation (B2, before any engine)

### Multi-engine voice storage

- `GDSPHandle::voices` becomes `gdsp::AnyVoice voices[GDSP_VOICE_SLOTS]`: a tagged union of every ported engine's voice struct plus its engine id.
- Dispatch is a `switch` on the engine id inside `GDSP_NONBLOCKING` functions. No virtual calls and no function pointers on the audio thread: clang's function-effects analysis cannot verify indirect calls.
- Storage stays fixed at create time. A slot is sized to the largest engine voice. The plan records each voice's `sizeof` and the total handle size; the handle must stay under 4 MB.
- `VoiceSlot::params` stays `float[GDSP_SYNTH_SLOTS]` (32). The largest engine, FM4Op, has 28 continuous params.

### Engine table

- Each engine has one table entry: `GDSP_ENGINE_*` id, slot list (`SlotInfo`: key, lo, hi, curve), tonal flag, discrete-param count, max length, and its trigger / renderBlock / renderPreSaturation functions.
- `Engines.cpp` reads the table for `gdsp_slot_count`, `gdsp_slot_key`, `gdsp_slot_lower/upper/curve`, `gdsp_engine_is_tonal`, `gdsp_calibrate_seeded` and `gdsp_render_hit`. No `if (e == GDSP_ENGINE_WAVEGUIDE)` special cases remain.
- The C API stays the same apart from the new ids. Ids are append-only and never reused.

### Calibration by kind

- **Tonal engines** (`isTonal == true`) calibrate all 21 notes (`GDSP_NOTE_COUNT`), as Waveguide does.
- **Percussion engines** (`isTonal == false`: PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient, Stochastic) calibrate once; every note slot gets that gain. Knob changes on these tracks cost one calibration render instead of 21.
- Calibration render length: 1 s tonal, 0.5 s percussion (unchanged from B1).

### Data-driven Swift registry

- `StreamedEngines` holds one entry per ported engine: engine name, `GDSP_ENGINE_*` id, and the key-to-slot map built from the C++ table at startup.
- `SynthEngine.streamKind` is derived from the registry, not hand-set per engine.
- The Sound menu's "coming soon" label disappears for an engine as soon as its registry entry lands.

### Seeded Swift engines

- New Swift type `VoiceRng` mirrors `gdsp::Rng` exactly: SplitMix64 seeded through the finaliser (`mix(seed + golden)`), and `bipolar()` with the same bit mapping (`(next() >> 40) / 2^24 * 2 - 1`). `SplitMix64` and its existing users (`TimbreDrift`, `LayeredTransient.renderForTesting`) stay unchanged.
- Each engine with randomness gets `render(..., using rng: inout VoiceRng)`. Production `render(sampleCount:sampleRate:params:)` keeps the system RNG until that engine streams. Tests and the fidelity reference pass a seeded `VoiceRng`.
- **Draw-order rule.** Each independent random source in an engine (for example click noise vs body noise) draws from its own stream, seeded `seed ^ (k * 0x9E3779B97F4A7C15)` for source index k, in both languages. Within a stream, draws follow sample order. This keeps the Swift whole-buffer code and the C++ per-block code drawing identical numbers without matching their loop structure.
- Swift noise helpers (`whiteNoise`, `pinkNoise`) get `VoiceRng` overloads that draw through `bipolar()`.
- This changes no audible behaviour: production output is still noise from the system RNG until the engine streams, then noise from `0x5EED`.

## 2. Porting rules (every engine)

- **Same chain, same order.** The C++ voice reproduces the Swift signal chain stage by stage. Normalise before saturation: the calibrated per-note gain is applied exactly where Swift calls `normalize`, and `renderPreSaturation` stops there.
- **Arrays become state.** Whole-buffer Swift arrays become per-voice state carried across blocks: phases, envelope values, filter memories (`Biquad` from `DSPCore.h`), pulse and grain counters, partial and mode banks, mass-spring arrays. Fixed-size arrays are sized from each param's range maximum and recorded in the plan.
- **Live params.** Every continuous param reads its live value (base + LFO offset) each block and is smoothed exactly as in B1, so a full-depth 4 Hz sweep has no clicks. Pitch-like params follow B1's pitch rules (slewed; delay-line engines latch fractional length once modulated).
- **Discrete params** are read at trigger and held for the voice's life.
- **No hidden look-ahead.** Any Swift step that reads the whole buffer (peak search, trim, fade computed from total length) is either the normalise step (replaced by calibration) or gets an explicit ruling in the plan.
- **Hostile values.** Discrete params are clamped to their valid range at trigger; continuous params to their slot range. NaN or Inf in a param must not reach the output (same guard as B1).
- **Voice end.** Same as B1: -90 dBFS for 50 ms, or max length (0.5 s percussion, 1 s tonal) with the 64-sample end fade.

## 3. Batches

| Batch | Engines | Kind | Notes |
|---|---|---|---|
| **B2** | Foundation; PitchSweepDrum, DualOscNoise, MetallicPartials, LayeredTransient | Percussion | Single calibration. MetallicPartials: the partial bank is the CPU risk; benchmark it. LayeredTransient: each body layer keeps its own envelope and filter state; its existing `renderForTesting(seed:)` moves to `VoiceRng`. DualOscNoise and LayeredTransient use pink noise: each pink filter is per-voice state. |
| **B3** | KarplusStrong, Modal | Tonal | KarplusStrong reuses B1's delay-line handling (pitch sweep, fractional length latched once pitch is modulated). Modal: fixed per-mode oscillator and envelope state sized to the max mode count; its strike burst is an exciter like Waveguide's. |
| **B4** | FM2Op, FM4Op, PhaseDist | Tonal | Phase-accumulator engines, no noise. The FM algorithm and waveform menus are discrete. FM4Op uses 28 of 32 slots. |
| **B5** | Vosim, Pulsar, Stochastic, Scanned | Tonal; Stochastic is percussion | Pulse and grain engines: Swift's per-pulse buffers become event counters with a per-voice pulse buffer sized to the longest pulse. Stochastic's breakpoint random walk and Scanned's mass-spring arrays are fixed-size state. |

B2 is first because it carries the foundation and four of the six default-kit engines (kick, snare, hats, clap). The default bass, KarplusStrong, is in B3.

## 4. Testing and gates (each batch)

All tests are in `GroovyBoxTests` (Swift Testing) and drive C++ through the Swift wrapper, as in B1.

- **Exact fidelity (per engine).** Streamed render with no LFO vs the seeded Swift render, same seed and params: RMS error <= -60 dB, peak within 0.1 dB. Cases:
  - defaults
  - every continuous param at its minimum, then at its maximum (others at default)
  - two fixed random points in the param space
  - every value of each discrete param
  - tonal engines: notes 0, 10 and 20 of the 21
- **Foundation tests (B2).** Engine table round-trips every slot key, range and curve against the Swift `paramRanges`. Percussion calibration renders once (call counter). Each engine id dispatches to its own voice (two engines on two tracks in one block). `VoiceRng` matches `gdsp::Rng` for the first 10,000 `bipolar()` draws of three seeds.
- **No clicks.** Every continuous param of every engine is swept at 4 Hz full depth and checked with `maxCurvatureSpikeRatio`, with a per-case k proven by a mutant (the unsmoothed step must fail), as in B1.
- **No allocation.** The C++ counter reads 0 over 2,000 blocks of triggers, steals, chokes and full-depth sweeps across all engines of the batch, mixed on six tracks.
- **Hostile params.** Out-of-range and NaN params for each engine give finite output.
- **Callback and export.** One `PipelineTests` case and one `StreamedExportTests` case per engine: audible through `sequencerRender`, and a synth binding changes the exported audio.
- **CPU.** Release benchmark (`GROOVY_BENCH=1`, `GroovyBoxBench`) with 6 tracks of the batch's heaviest engine at 24 voices, FX on and 2 synth LFOs. Gate: max < 25% of the block budget. Numbers are recorded in this spec per batch.
- **Regression.** B1's Waveguide tests keep passing unchanged; existing engine tests keep passing.
- **By ear (user).** A/B every engine of the batch against the previous build, sweep its knobs with an LFO, check exports. The next batch starts only after this sign-off.

## 5. Docs per batch

At each merge: `SYNTH_ENGINES.md` (per engine: streamed, targets), `TODO.md` (batch ticked), `docs/testing.md` (new suites), CLAUDE.md's GroovyDSP section (engine list, layer rule after B2), and the results section of this spec.

## After B5

- Every registered engine streams; the cached-sample playback path only serves engines that are not registered (none).
- `SampleCache` pre-rendering is no longer used for playback. Its audio-thread `OSAllocatedUnfairLock` (pre-existing; see TODO) can be removed.
- Whether the Swift engines are deleted or kept as test oracles is decided then. Recommendation: keep them as oracles; they are the fidelity reference.

## Out of scope

- Per-hit noise variation (TODO).
- Moving the sequencer, LFOs, FX or master bus into C++ (only with a plugin-format port).
- New engine parameters or sound changes. A port reproduces today's sound.
- Recalibrating only the playing note first (knob-latency TODO); revisit if B3-B5 tonal engines make it worse.
- Choke cancelling a deferred streamed trigger (TODO from B1).

## Risks

- **Swift and C++ float differences.** vDSP vs scalar loops and `vvexpf` vs `expf` differ in the last bits; feedback engines (KarplusStrong, Scanned, FM feedback) can amplify that. The -60 dB bound allows it; if an engine cannot reach it, the plan rules on a per-engine bound with the measured value and the reason, never silently.
- **Draw order.** If a Swift engine interleaves draws for two sources in one loop, splitting them into streams changes its Swift reference output once. That is acceptable (seeded test renders only); production sound is unchanged.
- **Voice size.** A large per-voice array (Scanned masses, Modal modes, pulse buffers) times 32 slots grows the handle. Kept under 4 MB; recorded in the plan.
- **CPU of the partial and mode banks.** MetallicPartials, Modal and FM4Op are the likely heaviest. The per-batch benchmark gates them.
