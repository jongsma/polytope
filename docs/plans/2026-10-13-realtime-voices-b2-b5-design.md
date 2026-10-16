# Real-time voices B2-B5: the remaining 13 engines -- design

Date: 2026-10-13
Status: B2-B5 implemented (B2 branch `feat/realtime-voices-b2`, B3 `feat/realtime-voices-b3`, B4 `feat/realtime-voices-b4`, B5 `feat/realtime-voices-b5`)
Note 2026-10-14: `EngineInfo.pitchSlot` was replaced by `tuneSlot` (semitones, converted to Hz by the pool); the pitch knobs, the C1/D1 gaps (B3 ruling 11, B4 ruling 10) and the latent gain mismatch are gone. See `docs/plans/2026-10-14-tune-and-karplus-design.md`.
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

## B2 results

Implemented on branch `feat/realtime-voices-b2`. Plan: `docs/plans/2026-10-13-realtime-voices-b2-plan.md`.

### Rulings made while planning

1. **`VoiceSet` instead of a tagged union.** Each of the 32 voice slots holds one voice struct per engine, and the slot's `engine` field picks one. This avoids union active-member rules and placement new on the audio thread. Memory is 32 x the sum of the voice sizes (Waveguide dominates, about 34 KB), kept under 4 MB by a `static_assert`.
2. **Structural params.** A param whose only effect is the layout of the hit (LayeredTransient `body_layers`, `body_spread`, `air_start`) is read from the base params at trigger and is **not an LFO target** (`SlotInfo.target = false`). A param with a structural part and a live part (MetallicPartials `decay` sets the hit length n and the envelopes; DualOscNoise `body_decay` sets the body cut and its envelope; LayeredTransient `air_decay` sets the air length and its envelopes; PitchSweepDrum `body_freq` sets the membrane pitch and the body sweep) takes the structural part from the base params at trigger and modulates only the live part. This narrows the spec's "every continuous param reads its live value each block".
3. **Whole-buffer steps found in the B2 engines** (the spec's "no hidden look-ahead" rule):
   - The Swift `pinkNoise` normalises each pink buffer by its own peak.
   - LayeredTransient runs its tone band-pass twice over one buffer with the filter state carried from pass 1 into pass 2.
   - PitchSweepDrum fades the last 50 ms of the buffer.

   **Resolution.** A per-engine `prepare(cont, disc, seed, sr, aux)` runs off the audio thread for each published setup, with seed `0x5EED` and the base params. It writes up to 16 floats (pink peaks, the band-pass end state) into `GDSPTrackSetup.aux` / `auxDrifted`. Percussion hit length is fixed at `int(sr) / 2` (22050), which is the cache's render length. These changes bump the ABI to 2.
4. **Numeric mirroring.**
   - Where Swift accumulates in `Float`, C++ accumulates in `float` with the same expression order.
   - Where Swift uses an absolute-time formula with a modulatable frequency, C++ uses a `double` phase accumulator.
   - Where the frequency is a constant, C++ uses Swift's float formula verbatim.
   - Modulatable envelopes use a `double` recurrence (`DecayEnv`). Constant envelopes use Swift's float formula.
   - C++ uses Swift's `Float.pi` (`0x40490FDA`, rounded toward zero), not `float(M_PI)`.
   - C++ compiles with `-ffp-contract=off`, so `a * b + c` is not fused (Swift never fuses).
5. **`streamKind` stays a per-engine constant** (audio-thread safe, like B1's `fallbackNoteIndex`). A test pins every engine's constant to the registry. The spec's "derived from the registry" is satisfied by that test, not by a runtime lookup.
6. **Click-test mutant switch.** It is a per-handle debug switch, `gdsp_debug_set_smoothing(h, 0)`, which turns off the per-sample param ramp. Each sweep test measures shipped and mutant output in the same run, so it proves its own bound. Rule for k per slot:
   - If mutant / shipped >= 2: k = sqrt(shipped x mutant), and the test also asserts mutant >= k.
   - Otherwise: k = 2.5 x shipped, a sanity bound, and the slot is listed as not provable.
7. **Cache-mechanics tests move to a test-only cached engine** (Task 3) before the default kit streams, so cache-path coverage stays alive while kick, snare, hats and clap move to the stream.
8. **`LayeredTransient.renderForTesting(seed:)` keeps its signature** and routes to the `VoiceRng`-seeded render (spec B2 row). `SplitMix64` and `TimbreDrift` are unchanged (spec section 1).
9. **The unseeded production `render` of the four engines** draws a random `UInt32` seed through `VoiceRng`: statistically the same noise. After this batch they no longer feed playback.
10. **Parameter sanitising also happens in C++.** At trigger, on the per-block base refresh, and in `calibrate` / `render_hit`, each continuous param is clamped to its slot range, and NaN becomes the slot's lower bound. Before, only the Swift `gdspParams` did this; the spec's hostile-param rule now holds at the C boundary too.

### Rulings made during implementation

- **A. Shared test helpers.** The slot-table and hostile-param checks live once in `StreamedFidelity` (`checkSlotTable`, `checkHostile`), not copied per engine test file.
- **B. Scalar time ramps.** Swift engine renders use scalar per-sample time ramps and scalar libm transcendentals wherever the result feeds a float accumulator or a fidelity-critical path, and C++ mirrors the scalar form. This replaced a fragile copy of `vDSP_vramp`'s lane layout in PitchSweepDrum.
- **C. Double-state high-pass.** A double-state, Swift-exact output high-pass (`HighpassD`) is allowed for low cutoffs, because float recursion noise near z = 1 depends on the exact input bits.
- **D. Mirrorable oracle.** The Swift PitchSweepDrum high-pass moved to the same double-state form, so the oracle can be mirrored. Worst PitchSweepDrum fidelity is now -106 dB.
- **E. Latched body fade.** DualOscNoise fades its body over the last 64 samples before the structural body cut. The fade latches only once `body_decay` has been modulated in the hit, so unmodulated hits stay bit-identical.
- **F. Generalised cut fade.** The same latched fade applies to every structural hard cut: the MetallicPartials hit end (n) and the LayeredTransient air end. It is one shared primitive, `CutFade` in `DSPCore.h`.
- **G. Tone cut fade.** The same fade also applies to LayeredTransient's fixed 60 ms tone cut. Under a `tone_decay` LFO the tone measured 61% of its level at the cut (sweep ratio 540 without the fade, 9.9 with it).

- **H. Trigger-time targets take the offset at trigger.** `SlotInfo` has an `atTrigger` flag, set only for Waveguide `wg_excite_time` and `wg_position`. `gdsp_render` passes each trigger event's track offset row to `handleTrigger`. A flagged target slot's trigger value becomes `modulated(base, offset)`, while the voice keeps the base value. These knobs now modulate per hit, sampled at trigger, not within a hit. The structural parts of plan ruling 2 stay base-only: PitchSweep `body_freq`, Metallic `decay`, DualOsc `body_decay` and Layered `air_decay`. The calibration gain still comes from the base params, so a modulated excite time or position can move a hit's level slightly, as a knob change does before it is republished.

- **J. Offset rows are tagged with their engine.** Found in the final whole-branch review. `setEngine` re-resolves `.synth` bindings to the new engine's slot order at once, but the new setup is published only after calibration, and the pool applied `row[s]` to whatever engine a voice ran. So until the publish, new triggers of the old engine took offsets indexed for the new one, and old-engine voices still ringing after the publish took the new engine's slot indices (a `drive` binding is DualOsc slot 12 but PitchSweep slot 8, so switching DualOsc to PitchSweep modulated the ringing snare's `wire_ring`). The fix: `LFOTarget` stores the resolved engine id (`synthEngine`) next to `synthSlot` (`StreamedEngines.resolve` sets both); `accumulateLFOs` tags each track's synth row in `ModOffsetTable` with it (a row fed by two engines in one block, possible only while an engine switch's re-resolved bindings are half picked up, gets a tag that matches no engine); `gdsp_render` takes a new `offsetEngines` argument (GDSP_MAX_TRACKS entries; NULL means no modulation). `handleTrigger` uses the row only when its tag equals `cur.engine`, `renderVoice` only when it equals `v.engine`. Export resolves and tags the same way. ABI 3. Tests: `StreamedKitTests` (ringing voice after the publish, trigger before it) and `PipelineTests` (an engine switch through `sequencerRender`); each failed against the untagged path.

The cut fades (E, F, G) change modulated hits only, and only slightly: at most the last 1.5 ms before a cut.

### Fidelity (worst RMS error against the seeded Swift render, all spec cases)

| Engine | Worst case | RMS error | Peak error |
|---|---|---|---|
| PitchSweepDrum | random 1 | -106.2 dB | < 1e-6 dB |
| DualOscNoise | head_ring min | -73.4 dB | <= 1.2e-4 dB |
| MetallicPartials | base_freq min | -109.5 dB | <= 1e-6 dB |
| LayeredTransient | drive max | -86.1 dB | <= 4e-5 dB |

Every engine meets the spec bound (-60 dB, peak within 0.1 dB); no per-engine looser bound was needed.

### Click sweeps (plan ruling 6)

Each slot gets a 4 Hz full-depth sine for 3 s. The spike ratio is measured after `cut` samples of each hit, with smoothing on (shipped) and off (mutant). A slot is provable if mutant / shipped >= 2; then k = sqrt(shipped x mutant), and the test also asserts mutant >= k. Otherwise k = 2.5 x shipped, a sanity bound only.

Provable: PitchSweepDrum 7/12, DualOscNoise 3/14, MetallicPartials 0/6, LayeredTransient 5/10.

Most unprovable slots fall into two groups:
- Frequency and decay-rate steps are slope changes, which the curvature metric does not see.
- MetallicPartials and the DualOscNoise wire mix in noise that is always on, and that noise hides the steps.

Each slot's routing is proved separately: `StreamedKitTests` renders the same stepped offset with smoothing on and off, and requires the two renders to differ for every target slot.

PitchSweepDrum (defaults):

| slot | cut | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|
| body_freq | 4096 | 11.933 | 43.412 | 3.64 | yes | 22.76 |
| pitch_drop | 4096 | 11.922 | 23.329 | 1.96 | no | 29.80 |
| pitch_time | 4096 | 11.738 | 40.466 | 3.45 | yes | 21.79 |
| body_decay | 4096 | 22.529 | 23.042 | 1.02 | no | 56.32 |
| click_tone | 256 | 23.202 | 23.163 | 1.00 | no | 58.01 |
| click_decay | 256 | 23.210 | 23.224 | 1.00 | no | 58.02 |
| click_level | 256 | 23.189 | 23.186 | 1.00 | no | 57.97 |
| sub_level | 4096 | 10.736 | 1649.870 | 153.68 | yes | 133.09 |
| drive | 4096 | 153.917 | 5634.773 | 36.61 | yes | 931.28 |
| asym | 4096 | 83.791 | 2349.193 | 28.04 | yes | 443.67 |
| tone_fold | 4096 | 161.561 | 4884.265 | 30.23 | yes | 888.32 |
| hp_freq | 4096 | 0.705 | 13.292 | 18.84 | yes | 3.06 |

DualOscNoise (head and body slots isolated by params; wire slots, drive and fold_amt at defaults):

| slot | params | cut | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|---|
| head_freq | head iso | 1024 | 47.794 | 41.531 | 0.87 | no | 119.49 |
| head_freq2 | head iso | 1024 | 48.037 | 50.729 | 1.06 | no | 120.09 |
| coupling | head iso | 1024 | 34.714 | 322.207 | 9.28 | yes | 105.76 |
| head_decay | head iso | 1024 | 21.442 | 21.102 | 0.98 | no | 53.61 |
| head_ring | head iso | 1024 | 22.298 | 26.579 | 1.19 | no | 55.75 |
| wire_decay | defaults | 256 | 6.141 | 6.632 | 1.08 | no | 15.35 |
| head_wire | defaults | 256 | 6.622 | 11.874 | 1.79 | no | 16.56 |
| wire_tone | defaults | 256 | 6.953 | 9.911 | 1.43 | no | 17.38 |
| wire_ring | defaults | 256 | 6.184 | 6.497 | 1.05 | no | 15.46 |
| body_level | body iso | 1024 | 9.316 | 413.186 | 44.35 | yes | 62.04 |
| body_freq | body iso | 1024 | 10.159 | 8.350 | 0.82 | no | 25.40 |
| body_decay | body iso | 1024 | 10.430 | 10.115 | 0.97 | no | 26.08 |
| drive | defaults | 256 | 6.025 | 26.357 | 4.37 | yes | 12.60 |
| fold_amt | defaults | 256 | 5.901 | 7.242 | 1.23 | no | 14.75 |

MetallicPartials (long decay: decay 0.3; tonal iso: decay 0.3, noise_color 1, base_freq 1500, plate_shimmer 0, tone_partials 3, inharmonicity 0):

| slot | params | cut | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|---|
| decay | long decay | 256 | 6.211 | 6.211 | 1.00 | no | 15.53 |
| base_freq | tonal iso | 256 | 5.991 | 8.788 | 1.47 | no | 14.98 |
| inharmonicity | tonal iso | 256 | 7.429 | 7.116 | 0.96 | no | 18.57 |
| plate_shimmer | tonal iso | 256 | 18.019 | 16.283 | 0.90 | no | 45.05 |
| noise_color | long decay | 256 | 5.617 | 5.758 | 1.03 | no | 14.04 |
| drive | long decay | 256 | 6.745 | 6.745 | 1.00 | no | 16.86 |

LayeredTransient (parameter sets in `LayeredStreamTests.sweepCases`):

| slot | params | cut | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|---|
| smack_level | fold body | 64 | 34.121 | 239.380 | 7.02 | yes | 90.38 |
| body_level | smack only | 256 | 21.655 | 1946.998 | 89.91 | yes | 205.33 |
| tone_freq | tone + air | 256 | 6.906 | 6.361 | 0.92 | no | 17.27 |
| tone_decay | tone short | 256 | 9.865 | 15.211 | 1.54 | no | 24.66 |
| tone_level | air only | 256 | 7.950 | 552.086 | 69.45 | yes | 66.25 |
| air_decay | air only | 256 | 5.786 | 5.785 | 1.00 | no | 14.46 |
| air_color | air only | 256 | 13.832 | 11.225 | 0.81 | no | 34.58 |
| air_level | air only | 256 | 16.252 | 255.194 | 15.70 | yes | 64.40 |
| drive | smack only | 64 | 14.666 | 134.217 | 9.15 | yes | 44.37 |
| fold_amt | tone + air | 256 | 6.455 | 6.363 | 0.99 | no | 16.14 |

### CPU (release, whole callback)

Setup: 6 tracks of one engine with every step on, FX on (filter on 2 tracks, FDN reverb on 2), and 2 synth LFOs on the first two target keys (Waveguide: brightness and damping). Budget: 11.61 ms per 512-frame block, 20,000 timed blocks, Apple Silicon. The cases run one after another at user-interactive QoS.

"MetallicPartials heavy" is a worst-case hat: `decay` 0.3 (every hit rings its full 0.5 s), `tone_partials` 10, and 200 BPM. At 140 BPM the pool bottomed out at 19 live voices, because a track holds only 4-5 hits and the hihat chokes the open hat every step. At 200 BPM the pool steals every step and keeps 23-24 live voices; the minimum is sampled at block ends.

The gate is the maximum of thread CPU time per block. That is wall time minus preemption by other threads, which had added a near-constant 1.5-3 ms spike to the wall-clock max of every engine in noisy runs (up to 40% for one heavy-hat block whose p99 was 12.9%). Wall-clock numbers are recorded too.

| Engine | mean | p99 | max (wall) | max (thread CPU) | min live voices |
|---|---|---|---|---|---|
| Waveguide | 5.06% | 6.06% | 7.64% | 7.64% | 23 |
| PitchSweepDrum | 5.70% | 6.77% | 8.09% | 8.08% | 20 |
| DualOscNoise | 7.26% | 8.94% | 13.19% | 13.14% | 20 |
| MetallicPartials | 5.28% | 6.30% | 8.12% | 8.12% | 13 |
| MetallicPartials heavy | 10.01% | 11.96% | 14.76% | 14.73% | 23 |
| LayeredTransient | 6.08% | 7.74% | 10.89% | 10.78% | 20 |

Gate (max < 25%): every case passes. The default hats are short, so the plain MetallicPartials case does not keep the pool full; the heavy case does.

MetallicPartials optimisation: the 16-sample coefficient update now recomputes only what changed since the last update (partial increments when base_freq or inharmonicity changed, envelopes when decay changed, filters when base_freq changed). The same inputs give the same coefficients, so output is bit-identical and fidelity is unchanged (-109.5 dB). Heavy-case wall mean went from 10.65-10.72% to 9.92-10.14%. The per-sample partial sines dominate what is left.

### Size and build

- `sizeof(GDSPHandle)` is 1,522,792 bytes (1.45 MB), and `sizeof(VoiceSet)` is 40,456 bytes. Both stay under the 4 MB `static_assert`.
- The Release Xcode build succeeds, and the shipped binary has no `alloc_counter` symbols.
- ABI 2, then ABI 3 with ruling J (`gdsp_render` gained `offsetEngines`).

### Known gaps found in B2 (TODO.md)

- Fixed in this batch (ruling H): Waveguide's `wg_excite_time` and `wg_position` LFO bindings had no effect, because the trigger read the base params without the track's offset.
- Fixed in this batch (ruling J): after a streamed-to-streamed engine switch, LFO offsets landed on the other engine's slots.
- Open: every streamed hit, stem B on drifted multi-stem tracks included, uses seed 0x5EED, so the A and B stems share identical noise.
- Click-sweep provability is limited by the curvature metric (see above).

## B3 results

Implemented on branch `feat/realtime-voices-b3`. Plan: `docs/plans/2026-10-14-realtime-voices-b3-plan.md`. KarplusStrong (the default bass) and Modal stream through the C++ core, so the whole default kit now streams. Engine ids: `GDSP_ENGINE_KARPLUS = 6`, `GDSP_ENGINE_MODAL = 7`. The ABI stays 3.

### Rulings made while planning

1. **Pitch slots.** KarplusStrong `note_hz` (slot 0) and Modal `body_freq` (slot 0) are the engines' `EngineInfo.pitchSlot`, as `wg_pitch` is for Waveguide. On every track the step's note replaces the slot (the sequencer sends the note for every tonal engine); the knob value is the pitch only when no note is sent. Neither engine has a detune slot (`detuneSlot = -1`).
2. **`noteHz <= 0` means "the voice's own pitch knob"** in `gdsp_calibrate`, `gdsp_calibrate_seeded` and `gdsp_render_hit`, for engines with a pitch slot. The pool already does this for percussion-track triggers (`noteIndex < 0`). This lets the shared fidelity harness pass no note for the knob-pitch cases. No struct changes; the ABI stays 3.
3. **KarplusStrong picks its algorithm at trigger.** The Swift `karplusStrong` renders a KS delay loop for pitches >= 80 Hz and an additive bass below. The C++ voice decides once, from the trigger pitch, and keeps that algorithm for the hit: the structural part of `note_hz` (B2 ruling 2). A `note_hz` LFO then moves the delay length (KS mode: B1 rules, integer length until modulated, then a latched fractional length slewed by at most 0.5 samples per sample) or the additive sine frequency (a `double` phase accumulator, B2 ruling 4). Notes C1-D2 (32.7-73.4 Hz, on any track) play additive; E2-B3 (82.4-246.9 Hz) play KS.
4. **Shared double-state high-pass.** Both engines end in a low-cutoff high-pass (KarplusStrong a fixed 22 Hz, Modal `hp_freq` down to 20 Hz). B2 rulings C and D showed that a float recursion this close to z = 1 cannot be matched to -60 dB, so both sides use the double-state form: `HighpassD` moves from `PitchSweepDrum.h` to `DSPCore.h`, and Swift's `highpassDouble` moves from `PitchSweepDrum` to `DSPFilters.swift`. PitchSweepDrum output is unchanged bit for bit. The Swift KarplusStrong and Modal references switch to it (seeded test renders only; after this batch neither feeds playback).
5. **KarplusStrong's pitch curve is scalar in Swift** (B2 ruling B): `freq[i] = clip(exp(Float(i) * (1 / sr) * (-1 / bendTime)) * bendBase + noteHz, 20, 800)` replaces the `vDSP_vramp` / `vvexpf` chain, because the Float phase accumulators of the harmonics and sub integrate any ulp difference. C++ computes the same expression per sample from the live (smoothed) values, as PitchSweepDrum does.
6. **Modal `body_modes` is structural.** It is a slot with `target = false`, read at trigger (`Int` truncation, clamped 2...8), like LayeredTransient `body_layers`. `body_decay` has a structural part (the body length `min(Int(sr * body_decay * 5), n)`) and a live part (the mode envelopes); the cut gets a `CutFade` latched once `body_decay` is modulated (B2 ruling F). The fixed 30 ms strike cut gets a `CutFade` latched once `strike_decay` is modulated (B2 ruling G).
7. **Modal strike gate.** Swift skips the strike when `strike_level <= 0.001`. The C++ voice always runs the strike stage (its noise stream and band-pass state advance every strike sample) and adds it only while the live level is above 0.001. Unmodulated output is identical; an LFO can raise a strike from a base of 0.
8. **Modal mode sines are bit-exact.** Swift computes `sin(Float(i) * w)` with a float `w`. The C++ voice accumulates `w` in a `double` (no wrap) and takes `sinf(float(acc))`. While `w` is constant, `acc` is exactly `i * w` (a 24-bit mantissa times `i < 2^16` fits in 53 bits), and `float(acc)` equals Swift's correctly rounded float product. Under modulation the accumulator keeps the phase continuous (B2 ruling 4).
9. **Noise streams and aux.** KarplusStrong: stream 0 is the KS burst (KS mode) or the additive pink (additive mode); `aux[0]` is the pink peak of stream 0 over the whole 1 s hit. Modal: stream 0 is the strike's white noise; no aux.
10. **Biquad pi.** The C++ `Biquad` uses `float(M_PI)` and Swift `BiquadFilter` uses `Float.pi` (B2 note in `DSPCore.h`). This is expected to stay below the bound. If a fidelity case misses because of it (bisect first), add a last parameter `float pi = float(M_PI)` to `Biquad::setLowpass` and `setBandpass`, pass `kSwiftPi` from the B3 voice that needs it, and record the ruling with before and after numbers.
11. **Known gap: Modal bass notes below 40 Hz.** `body_freq`'s range starts at 40 Hz, but the notes C1 (32.7 Hz) and D1 (36.7 Hz) are lower. Unmodulated they play at the note pitch. Once a `body_freq` LFO is non-zero, `modulated()` clamps the base into the range first, so those two notes jump up to at least 40 Hz. Recorded in TODO.md; not fixed in this batch (it would change the knob range).

### Rulings made during implementation

- **K. KarplusStrong `fractionalLength` test offset.** The test uses an offset of -0.1 (a target of about 52 Hz, length 848.08) instead of -1. At -1 the pitch clamps to 20 Hz, whose target length (2205) is an integer, and the 0.5 samples/sample slew moves exactly 256 per 512-frame block, so a block-end probe never sees a fraction. 52 Hz is still below 80 Hz, so the test still proves that a KS-mode hit keeps its loop below the additive threshold.
- **L. Shared smoothing test triggers KarplusStrong on note 10.** `StreamedKitTests.smoothingIsWired` triggers KarplusStrong on note 10 (F2, KS loop) instead of the tonal default note 7 (C2, additive), because `ks_brightness` and `ks_loop_drive` are inert in the additive branch (ruling 3). The additive path is covered by fidelity tests.
- **M. KarplusStrong sweeps worse with smoothing on are a metric artifact.** `ks_brightness` (m/s 0.33) and `note_hz` (0.87) read higher shipped than mutant. The task review found the worst spikes on the same sample with smoothing on and off, at positions set by the string period, not at coefficient-update or block edges. Both slots are listed as not provable; `smoothingWired` proves their wiring. Updating the loop low-pass every sample instead of every 16 lowered `ks_brightness` shipped from 469 to 267, still above the mutant, so it was not kept.
- **N. Modal sweep cases use per-slot params and cuts** (as LayeredTransient's do). Strike slots use cut 64 (the strike ends at 1322 samples, so cut 2048 sees nothing) and are not provable: the strike is band-passed noise. `body_decay`, `body_spread`, `body_inharm` and `drive` prove with the sparse `low pair` set (body_modes 2, body_freq 60, strike_level 0); `hp_freq` proves only with `long modes` (body_modes 8, body_decay 0.6). At defaults, the saturated 220 Hz body's own hard-clip corners dominate the metric.

Ruling 10 (Biquad pi) was not needed: neither engine came near the bound.

### Fidelity (worst RMS error against the seeded Swift render, all spec cases)

| Engine | Worst case | RMS error | Peak error |
|---|---|---|---|
| KarplusStrong | lp_cutoff min | -100.3 dB | within the 0.1 dB bound |
| Modal | strike_decay max | -132.1 dB | within the 0.1 dB bound |

KarplusStrong per group: defaults -117.0 dB, min/max per key -100.3 dB (lp_cutoff min), random points -107.6 dB, bass notes 0 / 10 / 20 -114.3 dB (C1, additive), extreme loop (feedback 1.01, drive 0, 500 Hz) -114.3 dB. The additive path's `double` phase accumulator measured about -114 dB.

Modal per group: spec cases -132.05 dB (strike_decay max), mode counts 2...8 -137.84 dB, bass notes C1 / F2 / B3 -136.28 dB (C1, below the knob range), strike_level 0 -143.08 dB. Ruling 8 was checked directly: 48 mode frequencies x 44100 samples, `sin(Float(i) * w)` against `sinf(float(acc))`, 0 mismatches. The rest of the residual (max sample difference about 5e-7) comes from the `DecayEnv` double recurrence against Swift's per-sample `expf` and vDSP against scalar sums.

Every engine meets the spec bound; no per-engine looser bound was needed.

### Click sweeps (plan ruling 6)

Provable: KarplusStrong 2/13, Modal 6/9.

KarplusStrong (note 10, KS loop, cut 4096, defaults):

| slot | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|
| note_hz | 188.94 | 164.79 | 0.87 | no | 472.4 |
| pitch_bend | 69.38 | 89.23 | 1.29 | no | 173.4 |
| bend_time | 86.88 | 114.20 | 1.31 | no | 217.2 |
| ks_feedback | 66.82 | 65.75 | 0.98 | no | 167.1 |
| ks_brightness | 468.87 | 154.08 | 0.33 | no | 1172.2 |
| ks_loop_drive | 209.64 | 238.22 | 1.14 | no | 524.1 |
| sub_level | 104.84 | 107.23 | 1.02 | no | 262.1 |
| sub_decay | 79.11 | 79.15 | 1.00 | no | 197.8 |
| body_decay | 57.42 | 56.91 | 0.99 | no | 143.6 |
| harmonics | 66.90 | 66.90 | 1.00 | no | 167.2 |
| drive | 518.39 | 5560.96 | 10.73 | yes | 1697.9 |
| asym | 132.74 | 1431.10 | 10.78 | yes | 435.9 |
| lp_cutoff | 1023.83 | 1023.86 | 1.00 | no | 2559.6 |

The noise-excited string hides most steps, and pitch and decay steps are slope changes the metric does not see (as in B2).

Modal (parameter sets in `ModalStreamTests.sweepCases`; ruling N):

| slot | params | cut | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|---|
| body_freq | defaults | 2048 | 8.677 | 114.559 | 13.20 | yes | 31.53 |
| strike_freq | defaults | 64 | 11.152 | 10.814 | 0.97 | no | 27.88 |
| strike_decay | defaults | 64 | 9.326 | 9.326 | 1.00 | no | 23.32 |
| strike_level | defaults | 64 | 9.358 | 11.100 | 1.19 | no | 23.40 |
| body_decay | low pair | 2048 | 1.726 | 4.763 | 2.76 | yes | 2.87 |
| body_spread | low pair | 2048 | 3.049 | 22.089 | 7.24 | yes | 8.21 |
| body_inharm | low pair | 2048 | 1.576 | 4.104 | 2.60 | yes | 2.54 |
| drive | low pair | 2048 | 335.412 | 5408.895 | 16.13 | yes | 1346.93 |
| hp_freq | long modes | 2048 | 7.407 | 17.953 | 2.42 | yes | 11.53 |

`body_decay` and `body_inharm` have thin margins (about 1.6x on each side of k); the renders are seeded, so they are stable.

### CPU (release, whole callback)

Same setup as B2: 6 tracks of one engine with every step on, FX on (filter on 2 tracks, FDN reverb on 2), 2 synth LFOs on the first two target keys (for both engines the pitch slot plus one more, so the modulated pitch path runs), 20,000 timed blocks, Apple Silicon, user-interactive QoS. "Modal heavy" is `body_modes` 8, `body_decay` 1.0 and `strike_decay` 0.2 at 200 BPM, so every hit rings its full 1 s and the pool stays full. All cases were measured in one run (2026-10-14); the B1 and B2 rows are re-measurements for comparison.

| Engine | mean | p99 | max (wall) | max (thread CPU) | min live voices |
|---|---|---|---|---|---|
| Waveguide | 4.95% | 5.72% | 9.93% | 9.64% | 23 |
| PitchSweepDrum | 5.64% | 6.61% | 7.96% | 7.96% | 20 |
| DualOscNoise | 7.12% | 8.30% | 12.72% | 10.46% | 20 |
| MetallicPartials | 5.24% | 6.06% | 7.30% | 7.12% | 13 |
| MetallicPartials heavy | 9.87% | 11.69% | 18.25% | 14.07% | 23 |
| LayeredTransient | 5.93% | 7.07% | 12.69% | 9.27% | 20 |
| KarplusStrong | 7.63% | 8.85% | 10.81% | 10.81% | 23 |
| Modal | 4.76% | 5.48% | 11.91% | 6.27% | 23 |
| Modal heavy | 7.18% | 8.45% | 10.67% | 10.67% | 23 |

Gate (max thread CPU < 25%): every case passes, so no B3 voice was optimised. Modal's per-mode `sinf` (up to 8 per sample) costs less than MetallicPartials heavy's 10 partials.

### Size and build

- `sizeof(GDSPHandle)` is 2,097,000 bytes (2.00 MB), and `sizeof(VoiceSet)` is 58,400 bytes (`KarplusVoice` 17,080 bytes, most of it the 16 KB delay line; `ModalVoice` 848 bytes). Both stay under the 4 MB `static_assert`.
- The Release Xcode build (`-scheme GroovyBox`) succeeds, and the shipped binary has no `alloc_counter` symbols.
- ABI 3, unchanged.

### Known gaps found in B3 (TODO.md)

- Open (ruling 11): Modal notes C1 and D1 (any track) jump to at least 40 Hz once a `body_freq` LFO is non-zero.
- Open: `ks_brightness` and `note_hz` cannot be bounded by the click sweep (ruling M); ear-check a brightness LFO on the bass.
- CPU headroom, not needed for the gate: Modal's strike envelope is reset every 16 samples without a change guard, and KarplusStrong recomputes `pow(2, bend / 12)` and `tanh(bias)` every sample, though their inputs change only when smoothed knobs move.

## B4 results

Implemented on branch `feat/realtime-voices-b4`. Plan: `docs/plans/2026-10-14-realtime-voices-b4-plan.md`. FM2Op, FM4Op and PhaseDist stream through the C++ core. Engine ids: `GDSP_ENGINE_FM2 = 8`, `GDSP_ENGINE_FM4 = 9`, `GDSP_ENGINE_PHASEDIST = 10`. The ABI is 4 (the discrete params grew from 4 to 8).

### Rulings made while planning

1. **Pitch slots.** FM2Op and FM4Op `fm_pitch` (slot 0) and PhaseDist `pd_pitch` (slot 0) are the engines' `EngineInfo.pitchSlot`. As in B3, the step's note replaces the slot on every track; the knob is the pitch only when no note is sent. No detune slot (`detuneSlot = -1`): `pd_detune` is an ordinary target, since no delay line latches a length.
2. **Bit-exact operator loop.** FM self-feedback at full depth adds up to 2 pi radians of the previous sample to the phase, which is chaotic: an ulp of difference between `vvexpf` (Swift `expDecayEnvelope`) and a C++ envelope would grow until the outputs decorrelate. So the Swift references of all three engines build their decay envelopes with `expDecayEnvelopeScalar` (`exp(Float(i) * rate)` per sample, libm `expf`) and their FM attack ramps with `attackRampScalar` (`min(max(Float(i) * step, 0), 1)`), instead of `vDSP_vramp` / `vvexpf` / `vDSP_vclip` (B2 ruling B). C++ `ExactDecay` returns `expf(float(i) * rate0)` verbatim while the live decay equals its trigger value; the first time it differs (checked at each 16-sample coefficient update) it latches a `DecayEnv` started at the current level, so the rate changes and the level does not jump. With identical envelopes, identical float phase arithmetic (ruling 7), the same libm `sinf` / `cosf` / `tanhf` / `powf` and `-ffp-contract=off`, the operator loop is bit-exact unmodulated; what remains is the gain (Swift divides by the peak, C++ multiplies by `1 / peak`) and the saturation. PhaseDist uses the same helpers, because its Staircase and Fractal waves quantise the distortion amount.
3. **Attack ramp under modulation.** C++ `AttackRamp` keeps a `double` accumulator of `1 / (sr * attack)`. While the step is constant the accumulator holds `i * step` exactly, so `float(acc)` equals Swift's correctly rounded `Float(i) * step` (the B3 ruling 8 argument). A live step changes the slope without a jump. Once the ramp reaches 1 it stays there: an attack LFO acts only during the ramp and never re-attacks.
4. **Discrete capacity.** FM4Op has five menu params and `GDSPParams.disc` held four, so `disc` grows to 8 (`GDSP_DISC_SLOTS = 8`), which changes `GDSPParams` and `GDSPTrackSetup`: ABI 4. A test pins every registry entry's `discreteKeys.count` to the capacity. Each voice clamps its discrete params at trigger (FM2Op algo 1-4, waves 0-3; FM4Op algo 1-8, waves 0-7; PhaseDist waves 0-9), so an out-of-range preset value renders as the nearest valid one, as Swift's `max(lo, min(hi, Int(...)))` does.
5. **Discrete order** is the registry's `discreteKeys` order: FM2Op `fm_algo, op1_wave, op2_wave`; FM4Op `fm_algo, op1_wave, op2_wave, op3_wave, op4_wave`; PhaseDist `pd_wave1, pd_wave2`.
6. **Output filters.** `fm_hp` and `pd_hp` go down to 20 Hz, so both sides use the double-state high-pass (B3 ruling 4): the Swift references call `highpassDouble`, the voices use `HighpassD`. PhaseDist's brightness low-pass (cutoff >= 200 Hz) stays a float `Biquad` on both sides. The B3 ruling 10 fallback (a `pi` parameter on `Biquad::setLowpass`) was not needed.
7. **Phase arithmetic mirrors Swift in float** (B2 ruling 4), same expression order, increments computed per sample from the smoothed live values, so a pitch or ratio LFO moves the frequency without a phase jump: FM2Op `phase += (twoPi * (pitch * ratio)) / sr`; FM4Op `phase += ((twoPi * pitch) * ratio) / sr`; PhaseDist `phase1 += pitch / sr; phase1 -= Float(Int(phase1))`, and `phase2` with `pitch * (1 + detune)`.
8. **No structural params, no look-ahead.** Every continuous param of the three engines is an LFO target. The only whole-buffer step is `normalize`, replaced by calibration. PhaseDist's 3 ms attack ramp has a constant length (132 samples).
9. **No noise, no aux.** The engines keep only `render(sampleCount:sampleRate:params:)`; the protocol's seeded `render(..., seed:)` forwards to it and is the fidelity reference. `voicePrepare` returns true without writing aux.
10. **Known gap: FM notes below 40 Hz.** `fm_pitch` starts at 40 Hz; notes C1 (32.7 Hz) and D1 (36.7 Hz) play at the note pitch unmodulated, but jump to at least 40 Hz once an `fm_pitch` LFO is non-zero (`modulated()` clamps the base first), as Modal's `body_freq` does (B3 ruling 11). `pd_pitch` starts at 20 Hz and covers every note. Recorded in TODO.md (`renderVoice` pitch slot, `Sources/GroovyDSP/VoicePool.cpp`).
11. **Inherent steps.** PhaseDist Staircase (wave 9) and Fractal (wave 8) step through shapes as the distortion amount moves; a `pd_dist1` / `pd_dist2` / `pd_dist_decay` LFO on those waves steps audibly, as the Swift envelope already does within a hit. That is the engine's sound, not a smoothing fault. The click sweeps run at the default waves. FM operators above Nyquist (pitch x ratio up to 32 kHz) alias as in Swift.

### Rulings made during implementation

- **O. `relRMSdB` returns -infinity for exactly-zero error.** FM2Op `op1_level` min (serial algorithm, op1 silent) renders exact zeros on both sides; the harness clamped both error and reference to 1e-30 and reported 0 dB. Identical silent signals are a perfect match; the bound is unchanged (`StreamedFidelity`).
- **P. Tests that used FM2Op as a non-streamed engine moved.** `SynthTargetTests` and `StreamingIntegrationTests` use `CachedTestEngine`; `SynthTargetTests.soundPresetNonStreamedDeactivatesBinding` and `ModTargetMenuModelTests` use `VosimEngine` (it must be a registered engine). **B5 must revisit these when VOSIM streams.**
- **Q. `StreamedKitTests.smoothingParams` hook.** Slots inert at the defaults get per-engine params for the smoothing-wired check: FM2Op `op2_feedback` with `fm_algo` 2 (feedback applies only in algorithms 2 and 4), PhaseDist `pd_res_freq` with `pd_wave1` 5.
- **R. Per-slot sweep param sets.** As Modal's `low pair` and Metallic's `long decay`: where the defaults sit on a high curvature floor, a slot names the param set that proves it (FM4Op `additive`, `spread`, `longAttack`, `fb3`, `op4Only`, `op1Fb`; PhaseDist `pureLow`, `lines55`, `wave1 = 5`).
- **S. Slots left on the 2.5 x shipped fallback (sanity bound only; wiring proven by `smoothingIsWired`).** FM2Op: `fm_attack`, `fm_drive` (k 16158), `fm_hp`, `op1_decay`, `op2_decay`, `op2_feedback` (m/s 1.98; k 553). FM4Op: `op1_decay` (1.34), `op4_decay` (1.66), `op4_attack` (1.57). PhaseDist: `pd_dist_decay` (1.00), `pd_detune` (0.81), `pd_hp` (1.28). FM2Op `fm_drive` and `op2_feedback` bounds cannot fail in practice.
- **T. Thin margins.** FM4Op `op2_decay` proves at m/s 2.39 (k 1.83 against shipped 1.185 and mutant 2.83) and PhaseDist `pd_body_decay` at 2.25 (k 0.72 against 0.478 and 1.074). The renders are seeded, so they are stable; noted in the `sweepCases` doc comments.
- **U. PhaseDist float `Biquad` passed** without the ruling 10 fallback: worst brightness case -130.2 dB.
- **V. Decays are continuous in the unsmoothed mutant** because the latched `DecayEnv` changes rate, not level, so decay-slot click sweeps are weak by construction (as in B2 and B3).

### Fidelity (worst RMS error against the seeded Swift render, all spec cases)

| Engine | Worst case | RMS error | Peak error |
|---|---|---|---|
| FM2Op | `op1_wave` = 2 | -147.6 dB | 5.2e-7 dB |
| FM4Op | `op1_wave` = 2 | -150.6 dB | 0.0 dB |
| PhaseDist | `pd_hp` max | -129.9 dB | 0.0 dB |

FM2Op: spec cases -147.6 to -152.2 dB, bass notes C1 / F2 / B3 -147.8 dB (worst C1 -147.75), full feedback (`op2_feedback` 1, `op2_level` 1) algorithms 1-4 -147.8 dB (algo 2 worst). FM4Op: bass notes 0 / 10 / 20 -151.0 dB, full feedback in algorithms 1-8 -150.6 dB (algo 8), all ops wave 0-7 -150.7 dB (wave 2); `op4_wave` reaches the voice. PhaseDist: defaults -139.0 dB, bass notes -136.0 dB (C1, worst) to -138.7 dB (F2), every wave at full distortion -131.8 dB (Fractal) to -139.1 dB, group worst: envelopes -136.5, line 1 -135.5, line 2 -133.5, ring -137.6, low-pass -130.2, high-pass -129.9. The residual is the gain and saturation stage (ruling 2). Every engine meets the spec bound with about 70 dB or more of margin; no per-engine looser bound was needed.

### Click sweeps (plan ruling 6)

Provable (at the recorded parameter sets): FM2Op 5/11, FM4Op 20/23, PhaseDist 9/12. Full tables with shipped / mutant / k are in the `sweepCases` doc comments (`FM2StreamTests`, `FM4StreamTests`, `PhaseDistStreamTests`); the FM2Op and PhaseDist tables follow.

FM2Op (cut 2048, defaults):

| slot | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|
| fm_pitch | 5.160 | 175.412 | 33.99 | yes | 30.09 |
| fm_attack | 4.911 | 4.911 | 1.00 | no | 12.28 |
| fm_drive | 6463.320 | 7138.224 | 1.10 | no | 16158.30 |
| fm_hp | 5.677 | 8.408 | 1.48 | no | 14.19 |
| op1_freq | 4.851 | 16.812 | 3.47 | yes | 9.03 |
| op1_level | 4.913 | 440.191 | 89.60 | yes | 46.50 |
| op1_decay | 4.779 | 4.797 | 1.00 | no | 11.95 |
| op2_freq | 4.227 | 128.321 | 30.36 | yes | 23.29 |
| op2_level | 8.183 | 543.508 | 66.42 | yes | 66.69 |
| op2_decay | 6.535 | 7.039 | 1.08 | no | 16.34 |
| op2_feedback | 221.235 | 437.549 | 1.98 | no | 553.09 |

PhaseDist (cut 2048):

| slot | params | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|
| pd_pitch | pureLow | 7.457 | 109.610 | 14.70 | yes | 28.59 |
| pd_dist1 | defaults | 30.300 | 538.582 | 17.77 | yes | 127.75 |
| pd_dist_decay | defaults | 21.855 | 21.820 | 1.00 | no | 54.64 |
| pd_dist2 | defaults | 14.683 | 87.951 | 5.99 | yes | 35.94 |
| pd_detune | defaults | 24.820 | 20.206 | 0.81 | no | 62.05 |
| pd_line2_level | defaults | 18.358 | 112.757 | 6.14 | yes | 45.50 |
| pd_ring | defaults | 13.848 | 243.870 | 17.61 | yes | 58.11 |
| pd_body_decay | lines55 | 0.478 | 1.074 | 2.25 | yes | 0.72 |
| pd_brightness | defaults | 19.577 | 411.873 | 21.04 | yes | 89.80 |
| pd_drive | pureLow | 135.682 | 4102.251 | 30.23 | yes | 746.06 |
| pd_hp | defaults | 16.574 | 21.280 | 1.28 | no | 41.44 |
| pd_res_freq | wave1 = 5 | 18.120 | 1016.792 | 56.11 | yes | 135.74 |

FM4Op (23 slots, per-slot sets): not provable are `op1_decay` (m/s 1.34, k 6.11), `op4_decay` (1.66, k 7.03) and `op4_attack` (1.57, k 41.17); `op2_decay` proves thinly (ruling T).

### CPU (release, whole callback)

Same setup as B2 and B3: 6 tracks of one engine with every step on, FX on, 2 synth LFOs on the first two target keys, 20,000 timed blocks, Apple Silicon, user-interactive QoS, percent of the 11.61 ms budget. "FM4Op heavy" sets every op to decay 2.0, wave 5 (alt sine, the costliest: two `sinf` and an `fmodf`) and feedback 0.5, at 200 BPM, so every hit rings its full 1 s. All cases were measured in one run (2026-10-14); the B1-B3 rows are re-measurements.

| Engine | mean | p99 | max (wall) | max (thread CPU) | min live voices |
|---|---|---|---|---|---|
| Waveguide | 4.95% | 5.71% | 7.09% | 7.08% | 23 |
| PitchSweepDrum | 5.63% | 6.58% | 7.54% | 7.54% | 20 |
| DualOscNoise | 7.14% | 8.35% | 13.20% | 11.37% | 20 |
| MetallicPartials | 5.23% | 6.04% | 7.29% | 7.29% | 13 |
| MetallicPartials heavy | 9.86% | 11.68% | 13.31% | 13.26% | 23 |
| LayeredTransient | 5.92% | 7.05% | 8.38% | 8.38% | 20 |
| KarplusStrong | 7.62% | 8.85% | 11.20% | 10.43% | 23 |
| Modal | 4.76% | 5.48% | 6.75% | 6.55% | 23 |
| Modal heavy | 7.17% | 8.46% | 17.39% | 9.54% | 23 |
| FM2Op | 5.48% | 6.33% | 7.19% | 7.19% | 23 |
| FM4Op | 11.86% | 14.15% | 17.85% | 16.44% | 23 |
| FM4Op heavy | 17.44% | 20.41% | 60.84% | 39.41% | 23 |
| PhaseDist | 9.77% | 11.43% | 13.74% | 13.74% | 23 |

Gate (max thread CPU < 25%): every case passed except "FM4Op heavy" in that one full run (39.41% thread CPU, wall max 60.84%; the cause is unexplained. Thread CPU excludes preemption by definition, so it is not preemption; a possible efficiency-core migration, frequency or cache event). Two reruns of the full benchmark passed with 24.65% and 23.88% max thread CPU (28.77% / 24.88% wall), essentially no margin against the 25% gate (mean 17.44% and p99 20.41% are stable). No voice was optimised; candidates are listed in TODO.md (per-operator phase increment only when pitch or ratio changed; skip `ExactDecay`'s `expf` once the envelope is below -120 dB).

### Size and build

- `sizeof(GDSPHandle)` is 2,162,696 bytes (2.06 MB), and `sizeof(VoiceSet)` is 60,440 bytes (`FM2Voice` 592 bytes, `FM4Voice` 832 bytes, `PhaseDistVoice` 616 bytes). Both stay under the 4 MB `static_assert`.
- The Release Xcode build (`-scheme GroovyBox`) succeeds, and the shipped binary has no `alloc_counter` symbols.
- ABI 4.

### Known gaps found in B4 (TODO.md)

- Open (ruling 10): FM notes C1 and D1 (any track) jump to at least 40 Hz once an `fm_pitch` LFO is non-zero.
- Open: slots the click sweep cannot bound (ruling S) and the thin-margin slots (ruling T); ear-check LFOs on them.
- Open: FM4Op heavy has little CPU headroom against the 25% gate (24-25% in reruns, one 39% outlier).
- Open: FM4Voice and FM2Voice (and PhaseDist) repeat the same output stage; a shared helper is a possible refactor.
- B5: the `VosimEngine` test fixtures (ruling P).

## B5 results

Implemented on branch `feat/realtime-voices-b5`. Plan: `docs/plans/2026-10-15-realtime-voices-b5-plan.md`. VOSIM, Pulsar, Stochastic and Scanned stream through the C++ core, so every registered engine now streams (`StreamedKitTests.everyEngineStreams`). Engine ids: `GDSP_ENGINE_VOSIM = 11`, `GDSP_ENGINE_PULSAR = 12`, `GDSP_ENGINE_STOCHASTIC = 13`, `GDSP_ENGINE_SCANNED = 14`. The ABI stays 4. `Rng::unit()` / `VoiceRng.unit()` (a [0, 1) draw, `bipolar()` without the `* 2 - 1`) is new on both sides, with `gdsp_debug_rng_unit` pinning them together.

### Rulings made while planning

1. **Pulse engines latch per period.** VOSIM and Pulsar compute their burst layout once per pitch period in Swift (`pitchPeriod = Int(sr / max(pitch, 20))`, pulse lengths, pulsaret length, oscillator frequency). The voices keep a sample counter `q` within the current period and latch these values when `q` returns to 0, from the smoothed live params:
   - VOSIM latches: the period (from the Tune slot, in Hz), both formants (pulse lengths), the pulse count, and the gap-fill burst length.
   - Pulsar latches: the period, the masked duty, the width, the formant, the formant mix, the masking depth and rate, and the pulsaret length.
   - All other params act per sample: VOSIM `vo_f2_level`, `vo_pulse_decay`, `vo_brightness`, `vo_body_decay`, `vo_noise`, `vo_density`, `vo_drive`, `vo_hp`; Pulsar `pu_body_decay`, `pu_brightness`, `pu_noise`, `pu_drive`, `pu_hp`.
   - Unmodulated, this is the Swift render exactly. Under an LFO, a latched param moves in steps at the period rate. That is the engines' structure (Swift's period is an integer), not a smoothing fault. Pitch therefore moves in whole-sample period steps: about 2.5 cents at C2 and about 10 cents at C4.
2. **Closed-form pulses, no pulse buffer.** The spec expected "a per-voice pulse buffer sized to the longest pulse". Every pulse sample is a pure function of its index within the period and the latched values, so the voices compute it directly:
   - VOSIM pulse index `p = q / ps`, offset `s = q - p * ps`.
   - Pulsar window and oscillator at `q`.
   - No buffer exists, so none needs sizing.
3. **Noise streams.**
   - VOSIM: formant 1 noise draws from stream 0 and formant 2 noise from stream 1. Swift draws formant 1's whole burst before formant 2's, so one shared stream would interleave differently per sample.
   - Pulsar: stream 0.
   - Stochastic: the control-point source (chaos, then the distribution draws, per point) is stream 0; the Drunk wobble is stream 1.
   - Scanned: the Noise shape's initial displacement is stream 0, drawn at trigger.
   - Draws happen only where Swift draws: a noise level at or below 0.001 draws nothing. A live noise LFO crossing that threshold therefore changes the stream position from then on. That is acceptable, because the earlier samples stay exact.
4. **Uniform draws.** Swift `Float.random(in: a...b)` in the references becomes a `VoiceRng` draw:
   - `Float.random(in: -1...1)` becomes `bipolar()`.
   - `Float.random(in: -x...x)` becomes `x * bipolar()`.
   - `Float.random(in: 0...1)` becomes `unit()`.
   - `Float.random(in: 0.05...0.95)` becomes `0.05 + 0.9 * unit()`.
   - `unit()` is new on both sides: `Float(Double(next() >> 40) * (1.0 / 2^24))`, in [0, 1). It is `bipolar()` without the `* 2 - 1`.
   - Production renders forward to the seeded render with a random seed, as DualOscNoise does, so production keeps per-render variation until the engine streams. After that, the streamed voice plays seed `0x5EED`, as every streamed engine does.
5. **Output high-pass.** `vo_hp`, `pu_hp`, `st_hp` and `sc_hp` go down to 20 Hz, so both sides use the double-state high-pass (B3 ruling 4): the Swift references call `highpassDouble`, the voices use `HighpassD`. The brightness low-passes (VOSIM none; Pulsar >= 500 Hz; Scanned >= 200 Hz) and Stochastic's resonant band-pass stay float `Biquad` on both sides. B3 ruling 10 applies if one misses the bound: add `float pi = float(M_PI)` as a last parameter of the `Biquad` setter, pass `kSwiftPi`, and record the before and after numbers.
6. **Stochastic control points.**
   - **Lazy generation.** Swift generates `numPoints = n / spp + 2` points up front, then interpolates; cubic reads points `idx0 - 1 ... idx0 + 2`, clamped to `numPoints - 1`. The voice keeps the last four points in a ring and generates point `k` when playback reaches point `k - 2`, in index order from stream 0. So it draws the same sequence and needs no look-ahead. The clamp cap `numPoints - 1` is computed at trigger from the voice's hit length.
   - **Density LFO.** Swift's position is `Float(i) / Float(spp)`. The voice instead counts samples `j` within the current point segment and re-reads `spp` from the live density at each segment boundary. A density LFO therefore changes the point rate from the next point on, without a jump in position. Unmodulated, `idx0 = i / spp` exactly; `frac = Float(j) / Float(spp)` differs from Swift's `pointPos - Float(idx0)` by at most a few ulps.
   - **Cap under modulation.** Once the live `spp` differs from the trigger value, the cap is lifted, so a faster density never runs out of points before the hit ends.
   - **When the walk params act.** `st_walk`, `st_step`, `st_chaos` act when a point is generated, two points ahead of playback.
   - **Per-sample params.** `st_body_decay`, `st_crush`, `st_resonance`, `st_res_freq`, `st_fold`, `st_hp` and `st_drive` act per sample.
7. **Stochastic resonance filter.** Swift runs the band-pass only when `st_resonance > 0.01`, over the whole buffer. The voice runs it on every sample and mixes it in only when the live resonance is above 0.01, so the filter state is continuous under an LFO. Unmodulated, the output is identical: below 0.01 the filtered signal is discarded, and above it both sides filter from sample 0.
8. **Scanned physics is scalar on both sides.**
   - **Why.** Swift's `vDSP_vsma` may fuse its multiply-add; the C++ build forbids fusing (`-ffp-contract=off`).
   - **What changes.** The Swift reference's physics step becomes three plain scalar loops with the vDSP expressions in the same order: forces from the old positions, then velocities, then positions with the clip.
   - **Result.** The C++ loops are identical, so the chain is bit-exact unmodulated. The remaining differences are only the body envelope (`vvexpf` against `DecayEnv`) and the output filters, which sit after the chain.
   - **Production.** Unaffected: the Swift render only plays until the engine streams.
9. **Scanned trigger-time params.**
   - **Structural.** `sc_masses` sizes the chain, so it is structural (`target = false`, read at trigger), like Modal's `body_modes`.
   - **Per hit.** `sc_strike` and `sc_strike_pos` only shape the initial displacement, so they are trigger-time targets (`atTrigger = true`, B2 ruling H): an LFO on them changes each new hit, as on Waveguide's `wg_position`.
   - **Level.** `sc_strike` scales a linear chain that `normalize` later rescales, so it only changes the sound through `sc_nonlin` and the +-2 clip.
   - **Live.** `sc_sim_speed` is live: the voice counts down to the next physics step and reloads the interval `max(1, Int(8 / simSpeed))` from the live value at each step. Unmodulated, that is Swift's `i % simInterval == 0`.
10. **Integer-valued continuous params.** These are LFO targets that move in steps, as the Swift render quantises them:
    - `vo_pulses` (1-16, `Int(...)`, latched per period);
    - `st_crush` (quantiser levels);
    - Pulsar and VOSIM pulse lengths.

    The click sweeps measure them like any other slot, and the B2 ruling 6 procedure decides whether they are provable.
11. **Non-streamed test fixtures.** After B5 every registered engine streams. Two tests needed a registered engine that does not stream:
    - `ModTargetMenuModelTests.soundSectionComingSoon` switches to `CachedTestEngine()`, an unregistered test engine: the "coming soon" path still serves unregistered names.
    - `SynthTargetTests.soundPresetNonStreamedDeactivatesBinding` becomes `soundPresetWithoutTheKeyDeactivatesBinding`. A `wg_hp` binding goes dead when the track's sound switches to PhaseDist, a streamed engine without that key. Same assertions.
    - Both move in Task 2, when VOSIM starts streaming.
12. **Out of scope.** These follow B5, as the spec's "After B5" section says, and stay in TODO.md:
    - removing `SampleCache` pre-rendering and its audio-thread lock;
    - deciding the Swift engines' future.

### Rulings made during implementation

- **W. Pulse-engine sweeps and smoothing checks run with the breath noise off.** At the defaults no VOSIM slot was provable (the default `vo_noise` 0.05 and the pulse edges set the curvature floor, shipped 60 to 550). `VosimStreamTests.params(for:)` returns the defaults with `vo_noise = 0` for every key except `vo_noise` itself; `smoothingWired` and `sweep` use it. That made `vo_pulse_decay` (m/s 4.64) and `vo_drive` (4.03) provable. Pulsar follows the same pattern (`pu_noise = 0` except for `pu_noise`; `pu_mask_rate` also takes `pu_masking` 0.5), which made `pu_formant_mix` provable. The noisy default is still covered by fidelity and by `smoothingWired`'s `vo_noise` / `pu_noise` cases.
- **X. Float-to-int conversions of params are not guarded against NaN.** `int(sr / formant)` (VOSIM), `int(cont[SC_MASSES])` and `int(8 / simSpeed)` (Scanned) would be undefined behaviour on NaN or out-of-range values. They are unreachable: `sanitizeParams` runs before every trigger, calibration and render (`VoicePool.cpp`, `Engines.cpp`), and live values pass through the `modulated()` clamps and the `Smoother`. The hostile-param tests pass. Earlier engines (Modal `body_modes`) use the same pattern.
- **Y. Stochastic `densityPastCap` strengthened.** The plan's test passed even with a voice stuck on its last control point, because the body envelope alone changes every sample. The test now uses sample-and-hold (`st_interp` 0) with crush, resonance and fold off and `st_walk` 0, a density offset of +1 from block 2, and counts tail steps (last 2205 samples) larger than 0.01; it requires more than 500. Shipped: 718 steps; a temporary no-lift mutant (cap lift commented out): 0. `st_walk` 0 because at the default 0.3 most points sit on the +-1 clamp and shipped gave only 25 steps. The comment at the cap lift reads "once the live samples-per-point differs from the trigger value".
- **Z. `StreamedFidelity.modulatedHit(hz:)` triggers by note index.** The helper triggers through `gdsp_render` with a `noteIndex`, so it cannot pass a frequency. With `hz > 0` it triggers the bass note whose `Float(Const.bassNotes[...])` equals `hz` (32.70 -> index 0, 246.94 -> index 20) and records an Issue for any other value; `hz == 0` keeps `noteIndex -1` (C2) as before.
- **AA. Stochastic crush levels clamp in float.** The brief's `int levels = int(256 * (1 - crush * 0.97f))` is undefined behaviour for a hostile crush (1e30 converts -2.4e32). The voice clamps first: `float lv = 256 * (1 - crush * 0.97f); float lf = lv < 2 ? 2.0f : float(int(lv));`. Identical to Swift's `max(2, Int(...))` for every in-range value.
- **AB. `StreamedKitTests` entries added for the new engines.** Tasks 3-5 changed `StreamedKitTests.swift`, which their briefs did not list. `smoothingParams` gained Pulsar `pu_mask_rate` with `pu_masking` 0.5 and Stochastic `st_res_freq` with `st_resonance` 0.5 (both slots are inert at the defaults, so the cross-engine smoothing check saw identical renders). `unsmoothedByDesign` gained Scanned `sc_strike` and `sc_strike_pos` (trigger-time targets, ruling 9), next to Waveguide's `wg_excite_time` and `wg_position`. No assertion was weakened.
- **AC. Scanned sweeps on the Sine shape.** The sweep base is the defaults with `sc_shape` 3 (`ScannedStreamTests.sweepParams`). At the defaults (Pluck) only `sc_brightness` was provable; on Sine, `sc_nonlin`, `sc_brightness` and `sc_drive` are. Other bases measured (Hammer, Sine with brightness 0.3 or 0.1, Pluck with brightness 0.1) proved fewer.
- **AD. Scanned scalar physics is bit-identical to the old vDSP code.** A throwaway comparison of the old `ScannedEngine` (vDSP physics) and the new one (scalar loops, ruling 8) over 44,100 samples, `sc_nonlin` 0 and 0.5, shapes Pluck, Hammer, Sine and Spiral: with `highpassDouble` swapped into the old render, all 8 cases were bit-identical (`vDSP_vsma` did not fuse here). The only change in the Swift sound is the ruling 5 high-pass swap: -71.0 to -78.9 dB relative RMS difference, max 2.1e-4 absolute.
- **AE. Fixture moves (B4 ruling P resolved).** As planned in ruling 11: `ModTargetMenuModelTests.soundSectionComingSoon` uses `CachedTestEngine()`, and `SynthTargetTests.soundPresetNonStreamedDeactivatesBinding` became `soundPresetWithoutTheKeyDeactivatesBinding` (display name "sound preset change to an engine without the key deactivates the binding"; every expectation unchanged). No other test needed to move.

### Fidelity (worst RMS error against the seeded Swift render, all spec cases)

| Engine | Worst case | RMS error | Peak error |
|---|---|---|---|
| VOSIM | `vo_f2_level` max | -138.8 dB | -5.2e-7 dB |
| Pulsar | `pu_brightness` min | -114.9 dB | < 1e-5 dB |
| Stochastic | `st_hp` max | -99.4 dB | 1.04e-6 dB |
| Scanned | `sc_brightness` min | -102.5 dB | 1.04e-6 dB |

VOSIM: 27 spec cases (best about -145 dB), bass notes C1 / F2 / B3 (worst B3 -139.1 dB), busy (both formants, noise 0.5, density 0.3, 16 pulses) -143.8 dB. Pulsar: spec cases -114.9 to -142.8 dB, brightness max -130.6 dB, shapes worst Triangle -132.6 dB, bass notes worst F2 -135.8 dB, busy (masking 1, rate 7, noise 0.5, width 2) worst shape 2 -134.1 dB; the `kSwiftPi` low-pass fallback was not needed. Stochastic: 35 spec cases (next worst `st_walk` min -99.5, `st_step` max -105.1, `st_density` max -106.7 dB), distribution x interpolation (24 cases, chaos 0.8, walk 0.5) worst -106.0 dB (Gaussian, Drunk; every non-Drunk case at or below -125.7 dB), post chain (crush 0.7, resonance 0.8 at 2500 Hz, fold 0.9) -126.6 dB, `st_crush` max -148.1 dB (no quantiser level flips of consequence). Scanned: bass notes worst B3 -135.0 dB, mass counts 16 / 33 / 64 / 127 / 128 worst 128 at -131.9 dB, extremes on shapes 0-7 worst Spiral -127.0 dB. Every engine meets the spec bound with about 39 dB or more of margin; no per-engine looser bound was needed.

### Click sweeps (plan ruling 6)

Provable (at the recorded parameter sets): VOSIM 2/12, Pulsar 2/12, Stochastic 2/11, Scanned 3/9 (in-hit slots). The latched slots (ruling 1), the per-point Stochastic slots (ruling 6), the stepped `st_crush` (ruling 10) and the interpolated Scanned scan (a kink at every mass crossing, physics stepped every few samples) set a high curvature floor in both renders, so most slots keep the 2.5 x shipped sanity bound; `smoothingWired` proves every slot reaches the smoother. Full tables are in the `sweepCases` doc comments.

VOSIM (cut 2048; "noise 0" is ruling W):

| slot | params | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|
| vo_tune | noise 0 | 119.951 | 137.169 | 1.14 | no | 299.88 |
| vo_formant1 | noise 0 | 84.384 | 132.491 | 1.57 | no | 210.96 |
| vo_formant2 | noise 0 | 82.932 | 78.373 | 0.95 | no | 207.33 |
| vo_f2_level | noise 0 | 89.303 | 83.272 | 0.93 | no | 223.26 |
| vo_pulses | noise 0 | 104.342 | 104.345 | 1.00 | no | 260.85 |
| vo_pulse_decay | noise 0 | 96.903 | 449.770 | 4.64 | yes | 208.77 |
| vo_brightness | noise 0 | 87.267 | 106.172 | 1.22 | no | 218.17 |
| vo_body_decay | noise 0 | 77.446 | 77.438 | 1.00 | no | 193.61 |
| vo_noise | defaults | 228.564 | 172.970 | 0.76 | no | 571.41 |
| vo_drive | noise 0 | 153.345 | 617.821 | 4.03 | yes | 307.80 |
| vo_hp | noise 0 | 98.992 | 98.993 | 1.00 | no | 247.48 |
| vo_density | noise 0 | 114.514 | 206.343 | 1.80 | no | 286.29 |

Pulsar (cut 2048):

| slot | params | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|
| pu_tune | noise 0 | 22.920 | 19.520 | 0.85 | no | 57.30 |
| pu_duty | noise 0 | 27.525 | 28.273 | 1.03 | no | 68.81 |
| pu_formant | noise 0 | 32.282 | 33.936 | 1.05 | no | 80.70 |
| pu_formant_mix | noise 0 | 15.928 | 32.724 | 2.05 | yes | 22.83 |
| pu_masking | noise 0 | 705.859 | 742.762 | 1.05 | no | 1764.65 |
| pu_mask_rate | noise 0, masking 0.5 | 26.672 | 30.238 | 1.13 | no | 66.68 |
| pu_body_decay | noise 0 | 24.387 | 23.030 | 0.94 | no | 60.97 |
| pu_brightness | noise 0 | 19.143 | 108.788 | 5.68 | yes | 45.63 |
| pu_noise | defaults | 24.125 | 31.779 | 1.32 | no | 60.31 |
| pu_drive | noise 0 | 2162.592 | 2472.548 | 1.14 | no | 5406.48 |
| pu_hp | noise 0 | 22.347 | 22.347 | 1.00 | no | 55.87 |
| pu_width | noise 0 | 31.611 | 26.795 | 0.85 | no | 79.03 |

`pu_formant_mix` proves only narrowly (m/s 2.05). The `pu_hp` sweep renders shipped and mutant identically (22.347), so it cannot detect a smoothing regression on that slot.

Stochastic (cut 2048):

| slot | params | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|---|
| st_density | defaults | 2111.452 | 2110.979 | 1.00 | no | 5278.63 |
| st_walk | defaults | 605.544 | 690.851 | 1.14 | no | 1513.86 |
| st_step | defaults | 1938.363 | 1623.101 | 0.84 | no | 4845.91 |
| st_resonance | defaults | 188.696 | 5542.411 | 29.37 | yes | 1022.66 |
| st_res_freq | resonance 0.5 | 448.870 | 448.870 | 1.00 | no | 1122.17 |
| st_body_decay | defaults | 301.752 | 307.658 | 1.02 | no | 754.38 |
| st_chaos | defaults | 1099.432 | 1099.421 | 1.00 | no | 2748.58 |
| st_crush | defaults | 4087.039 | 5172.129 | 1.27 | no | 10217.60 |
| st_drive | defaults | 2671.608 | 2671.343 | 1.00 | no | 6679.02 |
| st_hp | defaults | 374.747 | 374.088 | 1.00 | no | 936.87 |
| st_fold | defaults | 157.333 | 8947.979 | 56.87 | yes | 1186.51 |

A calmer base (`st_interp` 1, `st_chaos` 0) proved no further slot. `st_res_freq` has no click proof (a band-pass centre moving on a noise-like input does not click); `smoothingWired` proves its wiring.

Scanned (cut 2048, base: defaults with `sc_shape` 3, ruling AC; `sc_masses` structural and `sc_strike` / `sc_strike_pos` trigger-time are not swept):

| slot | shipped | mutant | m/s | provable | k |
|---|---|---|---|---|---|
| sc_tune | 38.589 | 47.391 | 1.23 | no | 96.47 |
| sc_stiffness | 28.034 | 24.718 | 0.88 | no | 70.08 |
| sc_damping | 49.886 | 51.784 | 1.04 | no | 124.72 |
| sc_nonlin | 16.909 | 44.776 | 2.65 | yes | 27.52 |
| sc_body_decay | 42.068 | 42.346 | 1.01 | no | 105.17 |
| sc_brightness | 43.618 | 108.512 | 2.49 | yes | 68.80 |
| sc_drive | 187.667 | 533.243 | 2.84 | yes | 316.34 |
| sc_hp | 20.210 | 20.453 | 1.01 | no | 50.53 |
| sc_sim_speed | 33.217 | 23.040 | 0.69 | no | 83.04 |

### CPU (release, whole callback)

Same setup as B2-B4: 6 tracks of one engine with every step on, FX on, 2 synth LFOs on the first two target keys, 20,000 timed blocks, Apple Silicon, user-interactive QoS, percent of the 11.61 ms budget. New cases: "VOSIM heavy" (both formants, 16 pulses, brightness 1, noise 0.5, density 0.3, 1 s body, 200 BPM) and "Scanned heavy" (128 masses, sim speed 4 so the physics steps every 2 samples, nonlinearity 0.5, 2 s body, 200 BPM). The full benchmark ran three times (2026-10-15); each column is the worst of the three runs (min live voices: the lowest), and the per-run thread CPU max is listed. The B1-B4 rows are re-measurements.

| Engine | mean | p99 | max (wall) | max (thread CPU) | thread CPU max per run (1 / 2 / 3) | min live voices |
|---|---|---|---|---|---|---|
| Waveguide | 5.06% | 6.12% | 12.07% | 12.07% | 7.16% / 8.05% / 12.07% | 23 |
| PitchSweepDrum | 5.78% | 7.17% | 20.14% | 20.08% | 20.08% / 9.48% / 7.81% | 20 |
| DualOscNoise | 7.32% | 9.08% | 30.35% | 14.85% | 14.85% / 11.76% / 10.95% | 20 |
| MetallicPartials | 5.37% | 6.72% | 16.35% | 15.19% | 8.17% / 8.28% / 15.19% | 13 |
| MetallicPartials heavy | 10.07% | 12.15% | 26.64% | 14.84% | 14.84% / 14.78% / 14.62% | 23 |
| LayeredTransient | 5.99% | 7.54% | 13.86% | 13.20% | 13.20% / 9.50% / 8.87% | 20 |
| KarplusStrong | 10.32% | 12.18% | 17.06% | 15.43% | 14.93% / 15.43% / 14.01% | 23 |
| Modal | 4.80% | 5.60% | 7.20% | 7.19% | 7.09% / 7.19% / 6.98% | 23 |
| Modal heavy | 7.24% | 8.59% | 11.37% | 11.36% | 11.36% / 10.64% / 10.91% | 23 |
| FM2Op | 5.17% | 6.30% | 9.19% | 9.04% | 7.45% / 9.04% / 7.35% | 23 |
| FM4Op | 10.75% | 13.05% | 26.15% | 26.03% | 16.30% / 26.03% / 14.85% | 23 |
| FM4Op heavy | 16.54% | 19.87% | 27.11% | 27.01% | 22.24% / 27.01% / 21.95% | 23 |
| PhaseDist | 9.83% | 11.73% | 19.04% | 13.87% | 13.78% / 13.87% / 13.60% | 23 |
| VOSIM | 4.83% | 5.82% | 7.38% | 7.38% | 7.38% / 7.25% / 6.91% | 23 |
| VOSIM heavy | 6.90% | 8.46% | 23.30% | 23.18% | 10.07% / 23.18% / 9.70% | 23 |
| Pulsar | 3.66% | 4.43% | 6.30% | 6.26% | 6.26% / 6.09% / 5.77% | 23 |
| Stochastic | 3.21% | 3.95% | 11.16% | 5.18% | 4.82% / 5.18% / 4.98% | 20 |
| Scanned | 4.29% | 5.13% | 7.30% | 6.42% | 6.23% / 6.42% / 6.10% | 23 |
| Scanned heavy | 13.26% | 15.84% | 23.25% | 21.83% | 17.83% / 21.83% / 17.66% | 22 |

Gate (max thread CPU < 25% in all three runs): every B5 case passed in every run, with a worst of 23.18% (VOSIM heavy, run 2; its other runs 10.07% and 9.70%, mean 6.9%) and Scanned heavy at 21.83% (mean 13.3%). No B5 voice was optimised; the brief's candidates (Scanned: hoist `dt` and the nonlinearity branch out of the mass loop; VOSIM: skip `powf` when the brightness exponent is 1) stay in TODO.md. Run 2 failed the gate on two B4 cases: FM4Op 26.03% (runs 1 and 3: 16.30%, 14.85%; mean 10.8%) and FM4Op heavy 27.01% (22.24%, 21.95%; mean 16.5%). B5 does not touch the FM code. Run 2 was noisy across the board (Waveguide, FM2Op and VOSIM heavy also had their worst max there), so this looks like a system event, the same pattern as B4's one-off 39% FM4Op heavy outlier. A fourth full run passed every case, with FM4Op 20.16% and FM4Op heavy 24.93%. FM4Op heavy therefore still has almost no headroom (it was about 21% max after `perf/fm4op-cpu`); the next candidate (skip `ExactDecay`'s `expf` below -120 dB) is in TODO.md.

**FM4Op re-run (final review).** The two FM4Op cases alone (arguments restricted locally, not committed), three runs back to back with nothing else running (load average 2.3-2.7), max thread CPU:

| Case | run 1 | run 2 | run 3 | mean (thread CPU) |
|---|---|---|---|---|
| FM4Op | 17.37% | 17.43% | 16.71% | 10.8-10.9% |
| FM4Op heavy | 24.49% | 25.81% | 25.98% | 16.4-16.7% |

FM4Op passes; FM4Op heavy misses the gate in two of the three runs. To tell a B5 regression from machine state, the same two cases ran interleaved on the pre-B5 base (`609f84c`, the parent of the B5 plan commit, in a temporary worktree) and on B5, three times each:

| Case | base run 1 / 2 / 3 | B5 run 1 / 2 / 3 |
|---|---|---|
| FM4Op | 17.94% / 17.10% / 17.87% | 18.43% / 16.85% / 17.15% |
| FM4Op heavy | 24.08% / 24.67% / 26.78% | 25.03% / 24.01% / 24.84% |

The base misses too (26.78%), and the means agree (16.4-16.6% on both), so B5 did not regress FM4Op: FM4Op heavy sits at the gate on this machine today. No voice was optimised (FM is outside B5); the gate miss is recorded in TODO.md with the `ExactDecay` candidate.

### Size and build

- `sizeof(GDSPHandle)` is 2,287,880 bytes (2.18 MB; B4 2,162,696), and `sizeof(VoiceSet)` is 64,352 bytes (B4 60,440): `VosimVoice` 552 bytes, `PulsarVoice` 576 bytes, `StochasticVoice` 624 bytes, `ScannedVoice` 2,104 bytes (three 128-float arrays). Both stay under the 4 MB `static_assert`.
- The Release Xcode build (`-scheme GroovyBox`) succeeds, and the shipped binary has no `alloc_counter` symbols (`nm`: 0 matches; 25 `gdsp_` symbols).
- ABI 4 (unchanged).

### Known gaps found in B5 (TODO.md)

- Open: most B5 slots stay on the 2.5 x shipped sweep fallback (VOSIM 10/12, Pulsar 10/12, Stochastic 9/11, Scanned 6/9); thin margins on `pu_formant_mix` (2.05) and Scanned `sc_brightness` (2.49). Wiring is proven by `smoothingWired`; ear-check LFOs on these knobs.
- Open (deferred minors): `StreamedFidelity.modulatedHit` returns an empty array for an unknown `hz`, so callers crash slicing instead of failing cleanly; the `VosimStreamTests` 4410-sample window assumes 44.1 kHz; `Vosim.cpp`'s `(p + 1) * ps > period` guard is unreachable (it mirrors Swift) and deserves a comment; the Pulsar sweep doc comment omits `pu_formant_mix` from the period-latched list and should say the `pu_hp` sweep cannot detect a regression; the Scanned sweep doc comment should note `sc_sim_speed` / `sc_stiffness` m/s < 1 on the Sine base.
- After B5 (ruling 12, unchanged): remove `SampleCache` pre-rendering and its audio-thread `OSAllocatedUnfairLock` (`Sources/GroovyBox/Sequencer/SampleCache.swift`), and decide the Swift engines' future (recommendation: keep them as fidelity oracles).

## Post-B5 cleanup results

Branch `chore/post-b5-cleanup`, 2026-10-16. Plan: `docs/plans/2026-10-16-post-b5-cleanup-plan.md`. It streams QuindarTone, moves the sound-source tests onto streamed engines, removes the pre-rendered sample playback path, and renames `SampleCache` to `StreamedSetupPublisher`.

### Rulings made while planning

1. QuindarTone streams as engine 15 and stays unregistered. It is percussion with one calibration and a 0.5 s hit. It has a `StreamedEngines.registry` entry but is not in `SynthEngines.all`, so the picker does not offer it; `PatternView.setDisplayName` ("CAPCOM") is the only way in. Tests that map registry names to engines use `TestEngines.named(_:)`.
2. `tone_duration` is structural (not an LFO target, read at trigger). It sets the tone length and the pink-noise normalisation peak, a whole-buffer constant of the Swift render that `prepare` precomputes into `aux[0]` (as DualOscNoise does).
3. White noise is stream 0 and pink noise is stream 1; they are independent sources. The voice draws both on every tone sample and adds them only while the live `noise_level` is above 0.001. Unmodulated, output equals Swift (which skips the draws below the threshold, and no other source shares those streams). Under an LFO the noise stays continuous and the pink filter state is never stale.
4. The tone and the hum use double phase accumulators (B2 ruling 4), so a `tone_freq` or `hum_freq` LFO bends pitch without phase jumps. Fallback if a fidelity case missed: Swift's absolute-time `sin` expression in the voice. Not needed (see Fidelity).
5. The filters stay float `Biquad`: `bw_lf_cut` is at least 100 Hz and `bw_hf_cut` at least 1500 Hz, so the double-state high-pass is not needed. They re-tune every 16 samples when the live cutoff changes.
6. The Swift engines stay as the seeded oracles. Production never calls a Swift `render` now; calibration and playback are C++. The unseeded `render(sampleCount:sampleRate:params:)` stays because the `SynthEngine` protocol requires it.
7. `SampleCache` becomes `StreamedSetupPublisher`. It keeps the generation counters, the serial queue and `waitUntilIdle`. Its `OSAllocatedUnfairLock` stays because it orders UI-thread publishes against queued jobs; no audio-thread code reaches it. `renderAll` becomes `publishAll`; `invalidate(track:userParams:resetDrift:)` becomes `invalidate(track:userParams:)`; `invalidateDrift` is removed (one setup holds the base and drifted params, so both changes do the same work).
8. An engine with `streamKind == 0` is silent. After this work only a test fixture can be one. The publisher clears its track and the callback skips it. `CachedTestEngine` became `UnstreamedTestEngine`, kept for the tests of that behaviour.
9. The "coming soon" Sound section is removed: with no params (`SoundMenu.params == nil`) the menu has no Sound section.
10. Tests of removed mechanics are deleted, not rewritten (the cache's sample and drift bookkeeping, the Swift voice pool, cached-only export). Each is named below with its covering test.
11. Dead helpers go: `Const.silenceThreshold`, `Const.trimFadeLength` and the callback's `tempBuf` / `panBufL` / `panBufR` / `fadeRamp` parameters, after a grep.

### Rulings made during implementation

- The Task 3 precondition `lastSetups[0].engine == NONE` for an unstreamed track held as written (`StreamingVoices.setups` starts at engine 0 and `clearTrack` records it). Cost if wrong: a weaker precondition; the silence assertion still pinned the behaviour.
- The mid-pattern engine-switch test (PipelineTests) was rewritten to switch PitchSweepDrum to Waveguide, since the cached path no longer exists. A review found it would pass with no post-switch hit, so it also compares against a run with the same switch and no step-2 trigger and pins the new hit by voice count (one more than the no-new-hit run). Mutation checks (drop post-switch triggers; clear instead of publish) both fail it. Cost if wrong: switch-to-unstreamed mid-pattern is covered only by the publisher-level tests.
- The fixtures `DriftTestHit`, `DriftTestTone` and `OnsetHit` were deleted with their tests, since nothing else used them. Cost if wrong: none (dead test code).
- `StreamingVoices.setupLock` (pre-existing) remains. It guards `lastSetups`, `publish` and `clearTrack`, all setup side; the callback and the audio-thread methods take no lock. The plan's grep for locks in `StreamingVoices.swift` is therefore not empty, but its intent (no audio-thread lock) holds. Cost if wrong: none, the lock predates the plan.
- The RhythmGeneratorTests test "Voice struct has pan field defaulting to 0" was deleted as well: it constructed the removed `Voice` type and was not in the Task 2 list. Pan is covered by the AudioExporterTests single-stem pan tests.

### Fidelity (QuindarTone against the seeded Swift render)

Worst case is "random 2" at -71.09 dB RMS error with peak error 0.0 dB, over the generated cases and both busy cases. The bound is -60 dB. The ruling-4 fallback was not needed.

### Click sweeps (QuindarTone)

Sweeps run with `noise_level` zeroed for every key except `noise_level` itself, because at the default 0.15 the noise sets the curvature floor and nothing is provable (the VOSIM lesson). Cut 2048, `k` is the sweep bound.

| slot | shipped | mutant | m/s | provable |
|---|---|---|---|---|
| tone_freq | 1.931 | 1.986 | 1.03 | no |
| tone_level | 4.268 | 66.338 | 15.54 | yes |
| noise_level | 4.070 | 4.070 | 1.00 | no |
| noise_color | 1.754 | 1.754 | 1.00 | no |
| bw_lf_cut | 1.874 | 1.910 | 1.02 | no |
| bw_hf_cut | 1.952 | 3.414 | 1.75 | no |
| distort | 1.842 | 2.374 | 1.29 | no |
| hum_level | 1.774 | 1.831 | 1.03 | no |
| hum_freq | 1.778 | 1.770 | 1.00 | no |

Only `tone_level` is provable (1 of 9); the others keep the 2.5 x shipped fallback bound. Wiring is proven for every in-hit target slot by `smoothingWired`.

### Deleted tests and their covering tests

| Deleted test | Covering streamed test |
|---|---|
| SampleCacheDriftTests (whole file, 11 tests: distinct drifted percussion and tonal variants, plain fallback for single-stem and drift 0, TimbreDrift params, invalidateDrift, drift-only invalidate not cancelling a plain render, drift to zero, resetDrift) | StreamingIntegrationTests "setup calibrates 21 notes, drifted values only with drift", "setup fills aux for base and drifted params", "knob change re-publishes the setup through invalidate"; PipelineTests stem B test; AudioExporterTests "Separate stem hits mirror each other at drift 0 and diverge with drift". The drift-only, drift-to-zero and resetDrift mechanics are removed (one setup, one generation counter), so they have no covering test |
| PipelineTests: groove offset beyond the block boundary is not stuck; voice pool does not exhaust over many blocks with groove; grooved streamed trigger lands where the cached one would | StreamingIntegrationTests "a grooved trigger beyond the block lands on the right absolute sample"; "event queue drops extras instead of overflowing"; StreamingVoicePoolTests voice stealing |
| MixModulationTests: inactive ramps render like the old path; gain ramp linear across the block; pan delta and spread delta (3 `renderVoices` tests) | StreamingVoicePoolTests "pan and mix ramp use the callback's gain and pan law"; PipelineTests gain binding tests (`computeMixRamps` test kept) |
| StreamedExportTests: non-streamed tracks export exactly as before | none; no cached export path is left (an unstreamed track is silent, pinned live by `unstreamedTrackIsSilent`) |
| SequencerPatternTests: voice pool starts inactive; voice pool allocates and recycles | none; type removed |
| RhythmGeneratorTests: VoicePool.activate sets pan on voice; Voice struct has pan field defaulting to 0 | AudioExporterTests single-stem and stem pan tests; the second has none (type removed) |
| Sample-dictionary asserts in 2 PipelineTests and 4 StreamingIntegrationTests (`hitSample`, `tonalHitSample`) | The rest of each test is kept; the setup assertions cover publishing |

22 tests deleted and 1 added (`unstreamedTrackIsSilent`), plus the Quindar suite from Task 1 (10 tests). Suite after Task 3: 1094 tests in 128 suites.

### CPU (release, whole callback)

Same setup as B2-B5, plus a QuindarTone case (6 tracks, 24 voices, FX on, 2 synth LFOs on the first two target keys). Three runs of `GROOVY_BENCH=1 swift test -c release -Xswiftc -enable-testing --filter StreamingBenchmark`, thread CPU, percent of the 11.61 ms budget, gate 25% on the max.

| Engine | thread CPU max per run (1 / 2 / 3) | max | mean (max of runs) | p99 (max of runs) |
|---|---|---|---|---|
| Waveguide | 9.25% / 9.71% / 7.36% | 9.71% | 5.13% | 6.55% |
| PitchSweepDrum | 10.38% / 10.00% / 9.76% | 10.38% | 5.82% | 7.49% |
| DualOscNoise | 12.83% / 9.84% / 12.44% | 12.83% | 7.34% | 9.72% |
| MetallicPartials | 9.98% / 7.34% / 9.71% | 9.98% | 5.37% | 7.06% |
| MetallicPartials heavy | 16.13% / 15.55% / 15.85% | 16.13% | 10.15% | 12.84% |
| LayeredTransient | 11.80% / 11.91% / 11.33% | 11.91% | 6.11% | 8.56% |
| KarplusStrong | 16.62% / 17.20% / 16.45% | 17.20% | 10.47% | 13.27% |
| Modal | 9.07% / 9.23% / 8.50% | 9.23% | 4.89% | 6.23% |
| Modal heavy | 14.10% / 13.89% / 13.10% | 14.10% | 7.46% | 10.10% |
| FM2Op | 9.92% / 9.79% / 9.80% | 9.92% | 5.27% | 7.10% |
| FM4Op | 17.99% / 17.91% / 17.39% | 17.99% | 10.90% | 14.03% |
| FM4Op heavy | 25.06% / 25.44% / 24.84% | 25.44% | 16.71% | 20.82% |
| PhaseDist | 16.35% / 16.84% / 16.34% | 16.84% | 10.11% | 13.11% |
| VOSIM | 9.33% / 9.70% / 10.46% | 10.46% | 4.98% | 6.72% |
| VOSIM heavy | 11.84% / 11.99% / 10.93% | 11.99% | 6.96% | 9.21% |
| Pulsar | 7.57% / 7.58% / 4.78% | 7.58% | 3.65% | 5.05% |
| Stochastic | 7.96% / 7.34% / 9.70% | 9.70% | 3.28% | 4.40% |
| Scanned | 8.64% / 8.70% / 6.05% | 8.70% | 4.37% | 5.84% |
| Scanned heavy | 20.49% / 20.94% / 17.63% | 20.94% | 13.51% | 16.88% |
| QuindarTone | 8.17% / 6.21% / 6.36% | 8.17% | 3.82% | 5.14% |

- QuindarTone is well inside the gate (max 8.17%). Every other case is inside it except FM4Op heavy: 25.06%, 25.44% and 24.84%, so two of three runs sit just over 25% and one just under. That is the known pre-existing issue (TODO "FM4Op heavy CPU" and "FM4Op heavy has almost no CPU headroom"; it was already 24.5-26.8% on quiet runs before this plan). FM4Op was not changed.
- Against the Task 2 run (before the removal) most cases read 1 to 3 points higher, and the Task 3 run read the same. The removal only deletes work from the callback, so this is most likely machine state (the earlier B5 table shows run-to-run spread of the same size). The three runs here do not separate the two; no engine code changed.

### Size and build

- Full `swift test`: `Test run with 1094 tests in 128 suites passed` (plus the 1-test benchmark target, which is disabled without `GROOVY_BENCH=1`); after the final-review fixes below, `Test run with 1095 tests in 128 suites passed`.
- The Release Xcode build (`-scheme GroovyBox`) succeeds; after the final-review fixes the Debug build succeeds.
- The Xcode project changed twice: Task 1 added the QuindarTone GroovyDSP sources, and Task 4 renamed the Swift source `SampleCache.swift` to `StreamedSetupPublisher.swift` in the pbxproj. No file was added or removed after that; `xcodegen generate` on the final branch leaves the project unchanged.

### Final-review fixes

- CAPCOM rename publishes: `PatternView.setDisplayName` swapped the engine to QuindarTone but nothing republished the setup or re-resolved synth LFO slots, so the track kept playing (and exporting) its old engine. PatternView now calls `onEngineReplaced`, which `SequencerEngine` wires to the same post-switch work as `setEngine` (`engineReplaced`: clear sound roll history, `resolveSynthSlots`, `setupPublisher.invalidate`). Pinned by QuindarStreamTests `capcomStreams`, which reads `streaming.lastSetups` and the binding's `synthEngine` after the rename (failed before the fix).
- CAPCOM session reload: `loadPreset` looked engines up only in `SynthEngines.all`, so a saved QuindarTone track came back on the slot's previous engine with its params dropped. It now uses `SynthEngines.named(_:)`, which also searches `SynthEngines.hidden` (`[QuindarTone()]`); the picker still lists only `all`. `TestEngines` delegates to it. Pinned by QuindarStreamTests `capcomSessionReload` (failed before the fix).
- `SequencerEngine.reRenderAllSamples` is now `republishAll`; `attachSetupPublisher()` (used by `initBridge`) lets tests publish synchronously.
