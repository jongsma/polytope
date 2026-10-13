# Real-time voices B2-B5: the remaining 13 engines -- design

Date: 2026-10-13
Status: B2 implemented (branch `feat/realtime-voices-b2`)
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
