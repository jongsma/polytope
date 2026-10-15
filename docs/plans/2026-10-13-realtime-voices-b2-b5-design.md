# Real-time voices B2-B5: the remaining 13 engines -- design

Date: 2026-10-13
Status: B2 implemented; B3 implemented (branch `feat/realtime-voices-b3`); B4 implemented (branch `feat/realtime-voices-b4`)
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
