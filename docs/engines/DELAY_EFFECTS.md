# Delay Effects -- As-Built Reference

> **As-built, audited against the source 2026-11-07; where each type runs
> updated 2026-12-10 (FX to C++ item 2); the Swift reference deleted
> 2026-12-13 (post-migration clean-up A).** Every delay type runs in C++, in
> the track lane of the C++ track-FX chain: `Sources/GroovyDSP/Delay.h/.cpp`
> (the frame, the type dispatch and the Pitch-Shift wrapper around
> `PitchShift.cpp`), `DelayEuclidean.cpp`, `DelayBBD.cpp`,
> `DelayPerBand.cpp`, `DelayWaveguide.cpp`, with the shared ports in
> `DelayCore.h`. Each was ported line for line from a Swift class (`EuclideanDelay`,
> `BBDDelay`, `PerBandDelay`, `PitchShiftDelay`, `WaveguideDelay`) and was
> bit identical to it; the Swift classes were deleted in post-migration
> clean-up A, so each delay lives only in C++, pinned by the `delay` and
> `delay-lane` fixture families (`release-perband` in release;
> `docs/testing.md` "Stored C++ fixtures"). The algorithm sections below
> keep the Swift class and helper names they were written with; the C++
> counterparts are named where they differ.
> Unimplemented spec features are noted as proposals.

Delay types (`GDSP_DELAY_*`, the `delayType` value): 1 Euclidean,
2 BBD, 3 Per-Band, 4 Pitch-Shift, 5 Waveguide (0 is off). Knob ranges come
from `ModTarget.knob(delayType:)`; defaults from `TrackFXUIState`.

**Live path (C++).** Each track lane's delay is a `TrackDelay`
(`Sequencer/TrackDelay.swift`, owned by `TrackFXChain.delays`). The UI
publishes a `TrackDelay.Config` through a `TripleBuffer`: the C struct
`GDSPDelayParams` (`GroovyDSP.h`; every param as the dictionary's `Double`,
each missing key replaced in Swift by that type's default,
`GDSPDelayParams(type:params:bank:)` in `DSP/DelayParams.swift`; for
Euclidean also the Bjorklund layout as a fixed `pattern[32]`), the
`DelayUnit` that owns the C++ unit (`GDSPDelay`, one type at one sample
rate, created on the UI thread at a type change; the rate follows the FX
units' shared rule, `clampRate` in `DSPCore.h`: <= 0 is 44100, above
192 kHz clamps to 192 kHz, and every line is sized at create for that
rate, so a 192 kHz host gets every time at full length,
`HighRateFXTests`; `gdsp_delay_longest_samples` answers in samples at the
unit's own rate) and, for Per-Band, the
`DelayBank` (`GDSPDelayBank`) the unit borrows. C++ applies each type's
clamps and conversions (ported from the Swift `updateParams`). Once per block, right before the
lane call, `TrackDelay.acquire` adopts the newest slot and hands the unit
and the params (read in place) to `gdsp_fx_adopt_delay`;
`gdsp_fx_process_lane` then runs FILTER -> CRUSH -> STUTTER -> the gated
delay. The LFO row reaches the unit through `gdsp_delay_modulate`, mapped by
the typed knob table (`gdsp_fx_modulated_typed`, `gdsp_delay_modulated_ms`),
which tests pin to `ModTarget` and `DelayDivision`. Units and banks are
freed only on the writer's (UI) thread, when the slot that owns them is
overwritten.

**The unit (C++).** Each delay is an opaque `GDSPDelay` with a C API
(`GroovyDSP.h`), the shape the deleted Swift `DelayEffect` protocol had:

- `gdsp_delay_update` applies a `GDSPDelayParams` (the type's clamps and
  conversions). On the live path it runs on the audio thread at adoption
  (`gdsp_fx_adopt_delay`), so it allocates nothing.
- `gdsp_delay_process` renders in place: stereo buffers, output is the
  dry/wet mix.
- `gdsp_delay_modulate` copies the track's LFO offsets once per block,
  before `process`.
- `gdsp_delay_reset` clears all DSP state (quiescent only).
- `gdsp_delay_longest_samples` tells RING OUT how long to hold.
- Anything a param change would have to allocate is built on the UI thread
  before the publish: Euclidean's tap pattern goes into
  `GDSPDelayParams.pattern`, Per-Band's band bank is a `GDSPDelayBank`
  (`DelayBank.prepare`) the unit borrows (`gdsp_delay_set_bank`).

Units are stateful: circular buffers and filter states persist across
render calls. All storage is allocated at `gdsp_delay_create`.

---

## Effects

### 1. Euclidean Delay -- Rhythmically Distributed Multi-Tap

> As-built sync: 2026-06-13 (Tasks 1 + 3 of the 2026-06-12 delay/reverb campaign).

**Technique:** Echo positions are determined by a Euclidean rhythm: the
Bjorklund algorithm distributes `n_taps` echoes as evenly as possible across a
grid of `n_steps` slots, each slot being `step_ms` milliseconds wide. This
produces delay patterns with the mathematical structure of Euclidean rhythms --
maximally even but never isochronous unless taps divide steps exactly.

**Tap structure (as built):**
- Grid of `n_steps` slots, each `step_ms` wide. Total loop = `n_steps * step_ms` ms.
- `n_taps` taps via Bjorklund. Slot 0 is ALWAYS a hit; it maps to a
  full-grid tap at offset `steps * samplesPerStep` (the latest possible echo,
  at the grid boundary). Slots 1..N-1 map to their standard offsets. This
  ensures TAPS=N delivers exactly N echoes.
- Per-tap gains are precomputed: `tapGains[i] = tapDecay ^ tapIndex` (no
  per-sample `pow()`).
- `tapGainSum = sum(tapGains)` -- used for both feedback normalisation and wet
  normalisation.

**Signal chain:**
1. The Bjorklund pattern for a STEPS / TAPS pair is built on the UI thread
   (`GDSPDelayParams(type:params:bank:)` writes it into `pattern[32]`) and
   copied into a preallocated buffer at adoption. `updateParams` (audio thread, at
   adoption) and `reset` then call `rebuildTaps`, which computes tap offsets
   and gains into preallocated arrays and sets up a crossfade if the layout
   changed. Nothing allocates on the audio thread.
2. Per-block NaN flush: check LP states + buffer heads; zero all DSP state if
   non-finite.
3. Per sample:
   a. Effective feedback: `fbEff = feedback / max(1, tapGainSum)`. This bounds
      loop gain to < 1 regardless of tap count (at TAPS 16 and DECAY 1,
      tapGainSum is 16; without the division the loop gain would be about
      16 x FDBK and the tail would blow up).
   b. Sum taps: `wetL += bufferL.read(offset: tapOffsets[ti]) * tapGains[ti]`.
   c. One-pole lowpass on the wet sum, feeding the feedback path only (the output uses the unfiltered sum).
   d. DC-blocking highpass on the feedback path (pole at 0.9995, ~3.5 Hz, to
      remove steady DC offset from asymmetric inputs).
   e. Write `dryL + dcOut * fbEff` into buffer.
   f. Output: `dryL * (1 - mix) + wetL * (kWetTrim / tapGainSum) * mix`.
      `kWetTrim = 1.78` is a calibrated makeup gain (+5 dB) measured 2026-06-13
      to bring wet/dry ratio to ~0 dB at default settings.
4. Crossfade (click-free retime): when `n_steps`, `n_taps`, or `step_ms`
   changes, the old tap set's summed wet is blended out and the new set's
   blended in over 512 samples with a linear ramp (a convex mix of the two
   sums, so the level stays continuous). The ramp position is global (not
   restarted per OS block), so it works with any block size, including
   blocks under 512 samples. The feedback write uses the new set's `fbEff`
   throughout.

**Sync-time clamping:** `samplesPerStep` is clamped so `steps * spp < capacity`
(8 s buffer at the unit's rate). Long sync divisions (e.g. 1/4 at 60 BPM = 1000 ms/step,
16 steps = 16 000 ms >> 8 s) compress the grid to fit the buffer rather than
wrapping taps. The relative Euclidean pattern is preserved.

**Parameters (7, as exposed in `FXPanel`):**

| Key           | Range    | Default | Description                                  |
|---------------|----------|---------|----------------------------------------------|
| `dl_steps`    | 4--32    | 16      | Grid length (Euclidean n)                    |
| `dl_taps`     | 1--16    | 5       | Active taps (Euclidean k)                    |
| `dl_time`     | 10--250  | 60.0    | Duration of one grid step (ms)               |
| `dl_feedback` | 0--0.9   | 0.4     | Global feedback coefficient (adapter clamps at 0.9: `dl_feedback` is shared, and PITCH stores up to 1.2) |
| `dl_decay`    | 0.3--1.0 | 0.75    | Per-tap amplitude rolloff (tapDecay ^ index) |
| `dl_filter`   | 500--18000 | 6000  | One-pole lowpass on the feedback path (Hz)   |
| `dl_mix`      | 0--1     | 0.5     | Dry/wet mix                                  |

**Unimplemented spec proposals:** `rotation` (pattern rotation in steps),
second Euclidean layer (`n_taps2` / `layer2_mix`). These remain proposal-only;
spec any implementation in `docs/plans/` first.

**Sample rate (VST3 note):** `rebuildTaps` builds the tap grid at the
unit's own sample rate (its creation rate, clamped by `clampRate`), in
create, update, reset and process alike, so a tap sits at the same
milliseconds at 44.1, 48 and 96 kHz (`EuclideanRateTests`). The Swift
original and the first C++ port used a literal 44100, which played every
tap 8.1 % early at 48 kHz; post-migration clean-up B fixed it
(`docs/plans/2026-12-13-post-migration-cleanup-b-plan.md`, Task 2). At
44.1 kHz nothing changed, and the app creates its units at
`Const.sampleRate` (44100), so the change matters only for a host at
another rate (the plugin).

**Implementation notes:**
- `EuclideanGenerator` (the sequencer's Bjorklund generator), called only
  off the audio thread, in `GDSPDelayParams(type:params:bank:)`.
- Buffers: `CircularBuffer` (two instances: L / R), preallocated to 8 s.
- `tapOffsets`, `tapGains`, `tapSlots` and their `prevTap*` copies are
  preallocated to capacity 16, the pattern buffer to 32 -- no allocation
  after `init`.
- `rebuildTaps` runs at adoption (audio thread) and in `reset`. `process`
  contains a defensive re-check but normally never reaches it.
- A modulated DECAY rewrites the tap gains in place (`retuneGains`).

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlDecay`, `dlFilter` |
| Line length (glides) | `dlTime` |
| Stepped | `dlDivEuclid` (synced TIME; the time change glides like `dlTime`) |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`Slew::kMaxStep`, `DelayCore.h`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `Ramp` helper (`DelayCore.h`) while modulated.

A STEPS or TAPS change while TIME is modulated (or still gliding) crossfades the tap sets too (A11, v0.9 clean-ups): the glide path reads the old set at `prevTapSlots * spp` and the new set at `tapSlots * spp` with the same 512-sample linear ramp, both at the gliding step length. A second change during a crossfade starts a new one from the set that was playing. A TIME-only change under modulation is carried by the glide and needs no crossfade. When the TIME offset stops, the step length glides back to base and the glide ends (`euclidTimeReturnsToBase`).

---

### 2. BBD -- Bucket Brigade Device Emulation

> As-built sync: 2026-06-17 (Tasks 1 + 4 of the 2026-06-12 campaign; Task 2 of the 2026-06-14 FX follow-ups campaign added 3-pole AA/reconstruction).

**Technique:** Models the analog shift-register delay of BBD chips (Reticon
SAD1024, Panasonic MN3005/MN3205, Princeton Technology PT2399). Audio passes
through a circular shift register clocked at `f_clock`; delay time is
`stages / f_clock`. The clock-frequency / bandwidth coupling is physically
correct: shorter delays use a faster clock, which raises the anti-alias filter
cutoff, giving a brighter character.

**Clock frequency / delay relationship (as built):**
```
f_clock = stages / delay_seconds
```
This is the single-advance-per-tick form. The original two-phase-clock
formula `stages / (2 * delay_seconds)` was removed in Task 4; it produced
echo times 2x the knob label. **Saved presets will play at half their prior
delay time** -- this is correct per the labels.

**Chip presets:**

| Preset | Chip    | Stages | Character                     |
|--------|---------|--------|-------------------------------|
| 0      | MN3005  | 4096   | Brightest at a given TIME (fastest clock) |
| 1      | MN3205  | 2048   | Darker than MN3005 at a given TIME |
| 2      | SAD1024 | 1024   | Darkest at a given TIME (slowest clock) |
| 3      | PT2399  | 1024   | Hard clip, karaoke character  |

The maximum delay is the TIME knob's 1365 ms on every chip; stage count only
sets the clock, and so the bandwidth, at a given TIME. SAD1024 and PT2399
have identical stage counts; their difference comes from the saturation path
(tanh vs asymmetric hard clip) and PT2399's DC blocker. On clean signals at
low drive they are similar.

**Anti-alias / reconstruction filters (3-pole cascade):**
Both the input AA lowpass and the output reconstruction lowpass are a cascade of
3 one-pole sections sharing the same cutoff, computed from the `tone` knob:

```
lpCutoffClock = f_clock / 3              // physically correct: dark at long delays
lpCutoffTone  = 500 + tone * 7500        // tone 0 -> 500 Hz, tone 1 -> 8 kHz ceiling
lpCutoff      = lpCutoffClock + (lpCutoffTone - lpCutoffClock) * tone
```

The cutoff is capped at 0.49 x the sample rate. `tone` blends between the
clock-tracking dark floor and the brighter ceiling. A single one-pole left
clock-image content only about 10 dB down (measured: -9.71 dB rel the wet tone,
MN3205, 200 ms, a 3.5 kHz input whose image folds to 6740 Hz). Three cascaded
poles triple the rolloff slope (18 dB/oct) and push the same image to -16.19 dB,
clearing the audit's -14 dB bar. All three poles share `lpCoeff` (cutoff tracks
`f_clock/3`) so the bandwidth-tracks-clock dark character is preserved.
`aaState` and `reconState` are each `[Float]` arrays of `aaPoles = 3`
preallocated per channel -- allocation-free on the audio thread. While TIME
glides, the cutoff is computed once per block from where the glide will be at
block end.

**Signal chain:**
1. Anti-aliasing 3-pole cascaded lowpass before the shift register (cutoff
   `lpCutoff` as above, clock-tracking character preserved).
2. Per-sample clock advance: `clockAccum += 1 / samplesPerTick`.
   **Multi-advance while-loop:** while `clockAccum >= 1`, advance the register
   one slot and decrement. This makes any delay time down to 10 ms reachable
   on all chips (the old single-advance code had a dead zone >= ~93 ms on
   MN3005 at low knob settings).
3. Saturation inside the register-advance loop:
   The loop input is `aaOut + lastOutput * FDBK`, with FDBK at most 0.9.
   - **MN3005/MN3205/SAD1024 (chips 0-2):** `tanhApprox(x * drive) / drive`.
     The in-loop slope is 1 at every DRIVE, so the loop gain never exceeds
     FDBK and the repeats always die away (a saturator inside a feedback loop
     must have slope <= 1; the old `/ denom` form had gain up to 2 at DRIVE 3
     and self-sustained at FDBK 0.9).
   - **PT2399 (chip 3):** hard clip `max(-1.2, min(1.0, x * drive)) / drive`
     (slope 1 inside the rails). Asymmetric rails model op-amp headroom.
   - **Makeup outside the loop:** the wet output is multiplied once per block by
     `D / (0.5 * (D + tanhApprox(D)))` (the old `denom` reciprocal), after the
     chip-3 DC blocker. The first echo keeps the level it always had, DRIVE
     still shapes character rather than volume, and the loop is untouched.
   - Both paths guard `x.isFinite` first and return 0 for non-finite input.
4. Reconstruction 3-pole cascaded lowpass after the register (same cutoff as AA).
5. **PT2399 5 Hz DC blocker:** the asymmetric clip rails inject a net-negative
   DC; a one-pole highpass (pole at `1 - 2*pi*5/sr`) on the wet signal removes
   it. Only applied for chip 3.
6. LFO clock modulation: `fClockL = fClockBase * (1 + sin(2*pi*lfoPhaseL) * lfoDepth)`.
   L and R channels use separate, persistently-accumulated `lfoPhaseL` /
   `lfoPhaseR` (R evaluated at +0.25 offset for stereo width). Phases are
   stored as instance fields and accumulate across blocks -- **the prior code
   reseeded phase from `clockAccum` each block, producing ~86 Hz phase jitter
   and making RATE a near-placebo**.
7. Dry/wet mix.

**Parameters (8, as exposed in `FXPanel`):**

| Key            | Range     | Default | Description                                    |
|----------------|-----------|---------|------------------------------------------------|
| `dl_chip`      | 0--3      | 0       | Chip preset (integer: MN3005/MN3205/SAD1024/PT2399) |
| `dl_time`      | 10--1365  | 60.0    | Target delay time (ms); TIME shared across types |
| `dl_feedback`  | 0--0.9    | 0.4     | Feedback coefficient (adapter clamps at 0.9, its knob maximum: `dl_feedback` is shared, and PITCH stores up to 1.2) |
| `dl_drive`     | 0.5--3    | 1.2     | Saturation drive                               |
| `dl_tone`      | 0--1      | 0.5     | Bandwidth: 0 = clock-tracking (dark at long delays), 1 = bright |
| `dl_lfo_rate`  | 0--10     | 0       | Clock modulation LFO rate (Hz; 0 = static)     |
| `dl_lfo_depth` | 0--0.5    | 0       | LFO depth (0.1 = +-10% delay swing)            |
| `dl_mix`       | 0--1      | 0.5     | Dry/wet mix                                    |

**Unimplemented spec proposals:** companding (input compression + output
expansion, period-authentic for some chips), clock noise injection, thermal
noise floor per stage, MN3007 and Custom stage-count presets. The spec's
`n_stages`, `noise_floor`, `clock_noise`, `lfo_shape`, `pre_emphasis`,
`bypass_filters` parameters are not exposed.

**Implementation notes:**
- Shift register: one `[Float]` of `maxStages = 4096` preallocated per channel
  in `init`. Chip switches zero the active portion via `vDSP_vclr` (the C++ port
  clears the whole register with `memset`); no reallocation.
- AA / reconstruction state: `aaState: [Float]` and `reconState: [Float]` of
  `aaPoles = 3` per channel, preallocated in `ChannelState.init`. NaN sentinel
  check uses the last cascade pole (which accumulates all upstream poles).
- `tanhApprox`: Pade approximant, clamped at +-3 -> +-1.
- `clockAccum` is bounded by the multi-advance loop; no unbounded growth.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlDrive`, `dlTone`, `dlLfoRate`, `dlLfoDepth` |
| Line length (glides) | `dlTime` |
| Stepped | `dlDivBBD` (synced TIME; glides like `dlTime`) |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`Slew::kMaxStep`, `DelayCore.h`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `Ramp` helper (`DelayCore.h`) while modulated.

---

### 3. Per-Band Delay -- Frequency-Dispersive Echo

> As-built sync: 2026-06-13 (Tasks 1 + 3, primarily the stereo bleed fix).

**Technique:** The input is split into `n_bands` frequency bands via
4th-order Linkwitz-Riley lowpasses; each high part is the input minus its
low part, so the bands sum back to the input exactly.
Each band is independently delayed and fed back before recombination. Low
frequencies arrive at a different time than highs, creating a dispersive,
"unfolding" echo character.

**Signal chain:**
1. Band split (per channel, independent L/R crossover instances -- see below).
   Crossover frequencies: 2 bands `[1200]`, 3 bands (default) `[400, 3000]`,
   4 bands `[300, 1200, 5000]` Hz. Each crossover is two cascaded
   Butterworth biquad lowpasses; the split is successive (each band takes
   the low part of what remains, the top band takes the remainder). The
   crossover coefficients take the portable sin / cos (`PortableMath.h`,
   post-migration clean-up B: no libm, the same bits on every platform;
   before, Darwin fused the pair into one call). No stored Per-Band render
   moved by a bit.
2. Band `i`'s delay is `base + spread * i / (bands - 1)` ms (clamped to the
   1.5 s line). Per band: read the delayed sample, write dry-band + feedback
   into its `CircularBuffer`.
3. Per-band feedback gain: `min(feedback * pow(tilt, Float(i)), 0.78)`.
   TILT above 1 raises the upper bands' gain (0.85 x 1.5^3 is about 2.9 at
   max knobs); the 0.78 clamp keeps every band's loop below 1.
4. One-pole lowpass (FILTER) on the delayed band, feeding the feedback only.
5. Sum the unfiltered delayed bands; dry/wet mix.

**Stereo isolation:** L and R channels use dedicated `LRCrossover` instances.
**Before the fix** (audit 2026-06-12), a single shared crossover set caused
-9.4 dB L->R bleed on an impulse in only the left channel.

**NaN flush:** per-block check on all band LP states; clears all buffers and
crossover filter states when non-finite.

**Parameters (7, as exposed in `FXPanel`):**

| Key            | Range     | Default | Description                                    |
|----------------|-----------|---------|------------------------------------------------|
| `dl_bands`     | 2--4      | 3       | Number of frequency bands (integer)            |
| `dl_base`      | 10--1000  | 80.0    | Shortest band delay time (ms)                  |
| `dl_spread`    | 0--500    | 120.0   | Additional delay range spread across bands (ms)|
| `dl_feedback`  | 0--0.85   | 0.4     | Base feedback coefficient (adapter clamps at 0.85) |
| `dl_tilt`      | 0.5--1.5  | 0.85    | Per-band feedback multiplier (pow(tilt, band)) |
| `dl_filter`    | 500--18000 | 6000   | One-pole lowpass on per-band feedback (Hz)     |
| `dl_mix`       | 0--1      | 0.5     | Dry/wet mix                                    |

**Unimplemented spec proposals:** `delay_mode` (linear / inverse / random
mapping), `randomize` toggle, `xover_1/2/3` user-defined crossover frequencies.
Crossover frequencies are fixed per band-count in `crossoverFreqs(for:)`.

**Implementation notes:**
- A `PerBandBank` holds one band count's crossovers (L and R) and
  `BandState`s (`CircularBuffer` pairs preallocated to 1.5 s).
- The default 3-band bank is built in `init`. A BANDS change builds a new
  bank on the UI thread (`DelayBank.prepare`); the `TrackDelay` slot keeps
  it alive in the published config and the effect borrows it at adoption,
  so nothing allocates or frees on the audio thread. A newly borrowed bank
  starts silent and snaps the band slews; so does a reset or a new snap
  epoch (Play, a load), through the same fresh-start flag (`bankAdopted`).
- NaN flush covers all bands and both crossover filter sets.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlTilt`, `dlFilter` |
| Line length (glides) | `dlBase`, `dlSpread` |
| Stepped | none |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`Slew::kMaxStep`, `DelayCore.h`), so echoes bend between -1 octave and +7 semitones instead of clicking. A hand turn of BASE or SPREAD glides the same way (knob length glide, 2026-12-11): only a fresh start snaps the lengths (the first block, a reset, a sample-rate change, a new bank, and Play / a load through the snap epoch, see "Knob turns glide" below). Wet/dry MIX ramps per sample through the shared `Ramp` helper (`DelayCore.h`) while modulated. Changing BANDS swaps in a fresh bank (see above) and is not a target.

---

### 4. PitchShift Delay -- Interval-Stacking Pitch Echo

> As-built sync: 2026-11-04, runaway 2026-11-05 (redesign in C++, introduced
> at GroovyDSP ABI 9; spec `docs/plans/2026-11-04-pitchshift-delay-design.md`).
> The 2026-06 pitch quantisation defect is fixed: echoes are in tune.

**Technique:** Each feedback echo is shifted by exactly SHIFT semitones, so
echoes stack: +7 gives fifths, +12 octaves. SHIFT 0 is a plain feedback
delay with the FILTER in the loop.

**Files:** `Sources/GroovyDSP/PitchShift.h/.cpp` (the per-sample unit, C API
`gdsp_pitchshift_*` in `GroovyDSP.h`), wrapped live by the C++ delay frame
(`Delay.cpp`: typed params, LFO offsets and the MIX ramp per block, then one
pitch-shift process call). The Swift `PitchShiftDelay` adapter that did
the same around its own `gdsp_pitchshift_*` unit, and against which the
wrapper was proven, was deleted in post-migration clean-up A; the PITCH
delay is pinned by the `delay` fixtures. The old
Swift engine was deleted on 2026-11-05 (v0.9 clean-ups), after the user
signed off the A/B renders; its measured numbers below are history.

**Algorithm (two-head splicing pitch shifter):**
- Per channel, a mirrored ring buffer (a power of two of at least 2.5 s, plus
  a guard copy of its first `L + 2S + 16` samples, so every correlation
  window is contiguous) and two read heads held as `double` delays behind the
  write count. Both heads move by `1 - r` per sample (`r = 2^(SHIFT/12)`), so
  each reads at exactly `r` times the input speed, and nothing re-anchors
  them to a fixed tap. The old engine's snap-back to TIME was the cause of
  the comb-quantised pitch.
- One shared clock crossfades the heads with complementary weights,
  `wIn = 0.5 - 0.5 cos(pi phi)` and `wOut = 1 - wIn`. `phi` advances by
  `2 / Ge` per sample, so each grain lives `Ge` samples: it fades in over
  `Ge / 2` and fades out over the next `Ge / 2`. The weights sum to 1
  whatever GRAIN does, so GRAIN modulation cannot break the sum.
- When the fade completes, the faded-out head (weight 0, so silent) is placed
  for the next grain near its nominal start `dNom = D - (1 - r) Ge / 2`
  (pitch up starts behind the centre, pitch down ahead), so each echo's
  average delay is TIME. The exact place comes from a cross-correlation
  search against the head now playing:
  - Window `L = 512`, radius `S = 10 ms`.
  - A coarse pass scores every 4th candidate over the window's centre
    quarter. A fine pass (+-3) scores over the full window.
  - The score is the signed correlation over `sqrt(candidate energy)`.
  - Coarse peaks are walked outward from the nominal start. Peaks at or
    above 0.9 of the coarse best are refined, at most 4 of them; the first
    refined candidate scoring at least 0.98 of the fine best that lies
    nearer `dNom` than the best wins, so tones do not jitter by whole
    periods.
  - A parabola through the fine scores gives sub-sample placement.
  - The window is centred on the outgoing head when there is room, else it
    trails.
  - A silent window, or no valid candidate, places at `dNom`.
  - CPU: the dot products run on 4-wide vectors with four accumulators each,
    and the coarse candidate energies slide by 4 samples (double), so the
    search costs no more than the old engine (release bench below).
- **Short TIME:** with `avail = D - 2` and `S_eff = min(S, avail / 4)`,
  `Ge = min(max(GRAIN, 64), max(2 (avail - S_eff - 1) / |1 - r| - 4, 16))`.
  The grain shortens so the heads stay inside `[2, 2 D - 2]` and the echo
  stays on TIME. GRAIN is capped at 0.5 s in the unit.
- **SHIFT 0** (`r == 1` exactly): no search. A new head starts on the
  centre, so the effect is a plain delay, also once an LFO that crossed 0
  stops there (within two grains).
- **TIME:** one centre per unit. Under a TIME / DIV LFO it slews at most 0.5
  samples per sample, and the running heads move with it (tape bend). An
  unmodulated change snaps the centre once settled. The heads move only
  before the first sample; otherwise the next grains land on the new time,
  crossfaded.
- **Loop gain:** linear interpolation, the crossfade and the one-pole
  low-pass are each convex combinations of buffer samples. Up to FDBK 1 the
  feedback path's peak gain is therefore at most FDBK at every SHIFT, GRAIN
  and FILTER. A cubic interpolator could overshoot to 1.25.
- **Runaway above FDBK 1 (2026-11-05, batch feedback 2):** FDBK is clamped
  to 1.2 (C++ literal `1.2f`; Swift reads it as `ModTarget.pitchMaxFeedback`). The loop
  gain is FDBK up to 1 and `1 + 4 (FDBK - 1)` above (1.8 at 1.2): makeup for
  the splices, which lose about 4 dB per pass. Planning probe (FILTER 20
  kHz, TIME 250 ms, a 250 ms noise burst at 0.25): a plain 1.2 decays at
  SHIFT +7 (-52 dB at 5 s) and +12, while a loop gain of 1.6 to 2.0
  sustained +7 and +12 within 1 dB from 5 s to 30 s at GRAIN 30 / 60 / 120
  ms. As built (`PitchShiftRunawayTests`): at 1.2, SHIFT 0 holds -5.22 dB
  from 5 s to 30 s and SHIFT +7 moves -12.67 to -13.22 dB; the wet peak at
  every SHIFT / GRAIN / TIME corner is at most 0.84 (burst 0.25, MIX 1).
  Wash RMS at 9-10 s: SHIFT 0 -13.9 / -6.7 / -5.2 dB at FDBK 1.02 / 1.1 /
  1.2; at SHIFT +7 only 1.2 sustains (-13.4 dB; 1.1 still fades, -33.8 dB
  at 9-10 s; 1.02 dies away).
  The loop self-sustains on purpose (the CLAUDE.md "gain above 1 in a
  feedback loop" gotcha is bent for PITCH only) and is bounded by:
  - a **knee saturator** on the fed-back value only, never the dry input:
    `|v| <= 0.5` passes unchanged, above it
    `sign(v) (0.5 + 0.1 tanh((|v| - 0.5) / 0.1))`, so slope 1 at the knee
    and a ceiling of 0.6. Above FDBK 1 it blends (with the high-pass blend, over 10
    ms) into a soft law `0.6 tanh(v / 0.6)` with no linear region, so the
    loop settles where the loop gain times `tanh(x / 0.6) / (x / 0.6)` is 1
    and the wash level rises with FDBK instead of pinning at the knee
    (`washLevelFollowsFeedback`; levels in the batch feedback 2 reports). It blends in over 10 ms (`satMix`) only while the
    loop gain is above 0.95 (or the high-pass is still in), so a loud input
    at a lower FDBK is never saturated: at loop gain <= 0.95 the path is
    bit-exact with the plain `dry + FDBK * lp` loop at any level
    (`PitchShiftLoudInputTests`, hashes from the pre-change engine);
  - a **~20 Hz one-pole high-pass** (`y = x - x1 + R y1`, `R = exp(-2 pi 20 / sr)`)
    on the low-passed feedback, blended in over 10 ms (`hpMix`) while
    FDBK > 1, so the loop cannot latch at DC (the probe latched at +-0.597
    without it). Its state runs in every block that is not plain (a plain
    block: loop gain <= 0.95, FDBK <= 1, no gain ramp and both blends 0 on
    both channels; it runs the `dry + FDBK * lp` loop and skips the
    high-pass for CPU); a block leaving the plain path re-seeds it
    (x1 = lp, y1 = 0) while the blend is still 0;
  - a **gain ramp:** a block-to-block loop-gain change with either side
    above 1 ramps across the block, so FDBK crossing 1 does not step the
    loop by the makeup (changes at or below 1 still step per block).
  Order in the loop: `lp -> (high-pass blend) -> x gain -> saturator blend -> + dry -> write`.
  Old LFO bindings on PITCH FDBK: the knob range grew from 0--0.85 to
  0--1.2, so a binding's normalised amount now reaches 1.41x further in
  FDBK and can push the loop into runaway.
  The other types share the `dl_feedback` value but clamp it to their own
  knob maximum on read (Euclidean and BBD 0.9, Per-Band 0.85; Waveguide
  ignores it), so a PITCH runaway setting never reaches their loops.
- **Stereo:** L and R have their own buffers, heads, search and filter, and
  share the grain clock.

**Signal chain (per sample):**
1. The centre steps toward the target TIME (at most 0.5 samples).
2. `wet = wIn * read(dIn) + wOut * read(dOut)`, by linear interpolation; a
   non-finite value counts as 0.
3. `lp += c (wet - lp)`, the one-pole FILTER on the feedback path only, so
   the first echo is unfiltered. Denormals are flushed.
4. Write `dry + v`, `v` the fed-back value of the runaway bullet above
   (`FDBK * lp` at FDBK <= 0.95); a non-finite value is stored as 0.
5. Output `dry * (1 - mix) + wet * mix`.
6. Both heads move by `1 - r` plus the centre's step. At the fade's end the
   next head is placed.

**NaN recovery:** NaN never enters the buffer (steps 2 and 4). As a
backstop, the old per-block check still clears a channel whose filter
state, high-pass state or newest sample is non-finite.

**Measured (contract grid: 220 / 440 / 880 Hz x SHIFT +7 / +12 / -12 x
GRAIN 30 / 60 / 120 ms; first echo, FDBK 0, MIX 1; `PitchShiftContractTests`):**

| Engine | Worst pitch error | Worst ripple (per-cycle peaks) |
|---|---|---|
| Old Swift (pre-2026-11, deleted; measured 2026-11-04) | 412.69 cents | 13.19 dB |
| C++ (2026-11-04) | 0.001 cents | 0.036 dB |

At SHIFT +-24 the C++ engine is in tune within 0.001 cents with 0.020 dB
ripple, the same at 48 kHz, and at TIME 10 ms, with no head clamping.
Feedback 0.95 falls 60 dB within 135 x TIME + GRAIN at every SHIFT.

**CPU (release bench, 2026-11-04; six stereo instances, thread CPU per
512-frame block):** at GRAIN 60 the C++ unit takes 0.050 ms against 0.080
ms for the old Swift engine (ratio 0.63); at GRAIN 20 (most splices) it
takes 0.076 ms against 0.079 ms (0.96). Since the old engine's deletion the
bench case `pitchShiftCpp` times the six C++ instances alone (mean / p99 /
max, no pass bound; the gate compares the mean with its baseline). In the whole callback, "Waveguide
PITCH sends" runs at a mean of 7.47 % of the budget, and "Waveguide sends"
at 7.78 %.

**Search speed-up (fix batch 0.9.2 (7), bit-exact, bar not met).** The
search's p99 at GRAIN 20 was over the old Swift engine's (0.128 against
0.111 ms). The coarse pass now scores four candidates per pass over the
shared reference window (`dot1x4`) and each refine two (`dot2x2`); every
candidate keeps its own accumulators in the one-candidate order, so every
score is bit-identical (`blockedScoresMatchExactly` recomputes each with
the score check, `scoreError` 0; a swapped accumulator turns it red, which
the output pins alone missed for the coarse pass). Output pinned by
`searchIsBitExact` and the PITCH goldens. A per-`place()` memo of refine
scores was tried first and dropped: refine centres are distinct coarse peaks
at least 8 samples apart, so the +-3 windows never overlap (0 hits). A
precomputed energy-slide term and a four-lane score were slower. Release
bench, median of three runs (mean / p99 / max ms):

| GRAIN | before | after |
|---|---|---|
| 20 | 0.0820 / 0.1321 / 0.1637 | 0.0820 / 0.1266 / 0.2149 |
| 60 | 0.0557 / 0.1008 / 0.1787 | 0.0549 / 0.0932 / 0.1319 |

The bar (GRAIN 20 p99 at or under 0.111 x 1.1 = 0.1221 ms) is not met: the
search is near the FP throughput limit of its exact arithmetic (no fused
multiply-add, fixed summation order), and the running energy sum is a
serial chain. Spreading searches over blocks would meet it but changes the
sound, so it stays out; the item stays open.

**Limits:**
- At SHIFT -24, two heads read only half the input (each grain covers
  `r Ge` of input, and grains start every `Ge / 2`), so a transient of a few
  ms can be missed in an echo.
- At TIME 1 ms and SHIFT -24 there is less room than one input period, so
  splices cannot match phase. The output stays finite and bounded.

**Parameters (as exposed in `FXPanel`; defaults from `TrackFXUIState`):**

| Key            | Range       | Default | Description                                         |
|----------------|-------------|---------|-----------------------------------------------------|
| `dl_time`      | 10--2000    | 60.0    | Delay time (ms); or `dl_sync` + `dl_div` (division) |
| `dl_shift`     | -24--24     | 7       | Pitch shift per echo (whole semitones, menu)        |
| `dl_feedback`  | 0--1.2      | 0.4     | Feedback; above 1 a bounded runaway (clamp 1.2)     |
| `dl_grain`     | 20--120     | 60.0    | Grain length (ms): longer smoother on held notes    |
| `dl_filter`    | 1000--20000 | 6000    | One-pole low-pass on the feedback path (Hz)         |
| `dl_mix`       | 0--1        | 0.5     | Dry/wet mix                                         |

**Unimplemented spec proposals:** `shift2_semitones` / `shift2_level` (second
pitch-shift layer), `stereo_spread` (ping-pong), `n_repeats` (explicit decay
count). These remain spec-only.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlFilter`, `dlGrain` (the crossfade weights are complementary, so they always sum to 1 and a GRAIN change is click-free) |
| Line length (glides) | `dlTime` |
| Stepped | `dlDivPitch` (synced TIME; glides like `dlTime`), `dlShift` (a menu, so picker-only, no halo) |

Line-length targets glide tape-style: in C++ the unit's TIME centre slews at most 0.5 samples per sample while TIME or DIV is modulated (or still gliding), and both running heads move with it, so echoes bend instead of clicking; an unmodulated change snaps the centre once settled. Wet/dry MIX ramps per sample: the C++ wrapper's `Ramp` (`Delay.cpp`) hands the block's start and end mix to the pitch-shift unit, which interpolates it per frame.

---

### 5. Waveguide Delay -- Coupled Resonator Network

> As-built sync: 2026-06-13 (Tasks 1 + 5 of the 2026-06-12 campaign).

**Technique:** Four digital waveguide delay lines connected via lossless
2-port scattering junctions (Kelly-Lochbaum orthogonal form). Resonant pitches
are set by delay-line lengths; the ONLY energy sink is the per-line RT60 gain.
The DECAY knob controls tail length identically at any IMPED setting.

**Network topology:**
```
L input --> lines[0], lines[1]  (L injection)
R input --> lines[2], lines[3]  (R injection)
Scattering: J1 couples lines[0] <-> lines[3]
            J2 couples lines[1] <-> lines[2]
L wet = (out[0] + out[1]) * 0.5   (L taps lines 0+1)
R wet = (out[2] + out[3]) * 0.5   (R taps lines 2+3)
```

**Lossless 2-port scattering (Kelly-Lochbaum orthogonal form):**
```
r = (impedance - 1) / (impedance + 1)   -- reflection coefficient
c = r,  s = sqrt(1 - r^2)
out_a = c*a + s*b
out_b = s*a - c*b
```
This matrix is orthogonal (M^T M = I): `out_a^2 + out_b^2 == in_a^2 + in_b^2`
for any impedance -- no energy created or destroyed at the junction. At
impedance=1, r=0, the junction is a pure lossless swap. At large impedance,
each line reflects into itself (decoupled resonators). IMPED is therefore a
pure coupling/tone control; it does NOT affect the RT60.

**The old M = I - r*J junction was NOT energy-preserving** (audit: T60
collapsed to ~0.12 s at default IMPED regardless of the DECAY knob; the new
orthogonal form restores DECAY to its labeled function).

**Fractional tuning + damper compensation:** line lengths are fractional
(`readLinear` interpolation). A 12 kHz one-pole HF damper adds ~0.22 samples
of phase delay; read offsets are shortened by `damperDelay = (1-hfCoeff)/hfCoeff`
so the total loop period hits `sr / (freq * ratio)` exactly. This fixed the
audit's -53 cent detune on Fifth at 1.5 kHz and the Unison collapse >= 1 kHz.

**Coupled-pair modes and the retune (2026-11-03):** a coupled pair does not ring
at either line's own frequency. For lines A and B (self-coefficients `+c` and
`-c`) the lossless pair's modes satisfy
`Z * tan(pi f / fA) + tan(pi f / fB) = 0`, with `Z = impedance`. At `Z = 1` the
lowest mode is `1 / (1/fA + 1/fB)`, which put the Fifth preset a fourth below
FREQ. Each pair's line lengths are now scaled by `pairRoot` (a 50-step bisection
for the lowest root) so its lowest mode lands on FREQ times the preset ratio of
its first line: pair (0, 3) on FREQ, pair (1, 2) on FREQ x line 1's ratio. The
scale is recomputed per block only when the preset or IMPED changes, off the
per-sample path. Measured: the raw spectral peak is within 0.9 % of FREQ at
FREQ 220 and 440 for Unison and Fifth at IMPED 1, 2 and 4.

Two consequences. (1) An IMPED change now moves the line lengths, so it glides
like FREQ (`Slew::kMaxStep`, `DelayCore.h`), by hand or by LFO; only a fresh
start (first block, reset, Play / a load) snaps it; a hand check covers an
IMPED drag. (2) Unison at
high IMPED rings an octave up as well: at IMPED 4 the 2 x FREQ mode of the
line-0 pair is +5.5 dB above the FREQ peak. This is accepted; switching modes
by IMPED would jump an octave.

**Presets (ratio sets applied to `base_freq`):**
- **0 Unison:** `[1.0, 1.003, 0.997, 1.006]` -- near-unison beating cluster
- **1 Fifth+Oct:** `[1.0, 1.5, 2.0, 3.0]` -- harmonic series
- **2 Metal:** `[1.0, sqrt(2), sqrt(3), sqrt(5)]` -- algebraically independent (inharmonic)
- **3 Custom:** `[1.0, 1.003, 1.5, 2.001]` -- detuned hybrid: near-unison pair under a fifth+octave

Custom (preset 3) is audibly distinct from Fifth (preset 1) -- it combines
near-unison beating with harmonic partials.

**DECAY knob maps `dl_loss` (0.8--0.9999) to decay time:**
```
position = (dl_loss - 0.8) / 0.1999
decay_seconds = 0.1 * 100^position   -- 0.1 s to 10 s
lineGains[i] = exp(-6.908 * tripTime / decaySeconds)
```
The UI surfaces this in seconds via `DelaySection.waveguideDecayLabel`, passed as the knob's `displayLabel`. The gains are
recomputed every block from the line lengths actually being read (see LFO
modulation below), so a DECAY drag retunes the tail without clearing buffers.

**Drive (normalized tanh):**
```
driven = tanhApprox(wet * drive) / drive
```
At drive=1 this is linear; at higher values it clips. Dividing by `drive`
keeps small-signal gain ~1 (character control, not volume). Measured wet-RMS
span across drive 0.5--3.0: ~1.7 dB.

**In-loop soft clamp:** `lp = max(-4.0, min(4.0, lp))`. This is a dormant
safety net only; the orthogonal junction + lineGains < 1 already guarantee
strict contraction. It does not fire in steady state and is not the termination
mechanism.

**Input and output:** the input is injected at gain 2.0 (wet about equal to
dry at MIX 1 and DRIVE 1). After the drive, each channel runs a DC-blocking
high-pass (pole 0.9995) and a +-2 safety clamp before the mix.

**Stereo output:** L and R taps draw from different line pairs (0+1 vs 2+3),
so L and R tail are not bit-identical (L/R injection is also separate). The
tail is genuinely stereo.

**Parameters (6, as exposed in `FXPanel`):**

| Key             | Range       | Default | Description                                         |
|-----------------|-------------|---------|-----------------------------------------------------|
| `dl_freq`       | 40--2000    | 440.0   | Resonant base frequency (Hz)                        |
| `dl_preset`     | 0--3        | 1       | Line ratio preset (0=Unison, 1=Fifth+Oct, 2=Metal, 3=Custom) |
| `dl_loss`       | 0.8--0.9999 | 0.93    | Maps to decay time in seconds (UI shows seconds)    |
| `dl_impedance`  | 1--4        | 2.0     | Junction impedance ratio (coupling/tone control)    |
| `dl_drive`      | 0.5--3      | 1.2     | Output saturation drive (normalized tanh)           |
| `dl_mix`        | 0--1        | 0.5     | Dry/wet mix                                         |

`dl_feedback` is still sent in the params but the C++ Waveguide unit
(`DelayWaveguide.cpp`) never reads it (no FDBK knob; DECAY is the only loss
control).

**Unimplemented spec proposals:** `len_1`..`len_4` custom line lengths (ms),
`termination` (free vs rigid end), `input_gain` as a separate knob. Custom
preset (3) uses a hardcoded ratio set rather than user-editable lengths.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlDrive`, `dlLoss` (DECAY), `dlImpedance` (classed continuous, but it retunes the line lengths, so the reads glide like FREQ) |
| Line length (glides) | `dlFreq` |
| Stepped | none |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`Slew::kMaxStep`, `DelayCore.h`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `Ramp` helper (`DelayCore.h`) while modulated. `dlFeedback` is not a Waveguide target (no FDBK knob). While the reads glide, the per-line feedback gains (`lineGains`, `exp(-6.908 * tripTime / decaySeconds)`) follow each line's slewed length at block start (`slewN.current`), not its target, so the decay time stays true to the length actually read (A13); settled, current equals target, so unmodulated output is unchanged. A hand turn of FREQ, IMPED or the preset glides the four reads the same way; only a fresh start snaps them.

---

## Knob turns glide

Since the knob length glide (2026-12-11, `docs/plans/2026-12-11-knob-length-glide-plan.md`) a hand turn of a length knob glides exactly like an LFO on it: Per-Band BASE / SPREAD and Waveguide FREQ / IMPED / preset here, FDN SIZE / PREDLY, Diffusion and Plate SIZE and Spring TENSION in REVERB_EFFECTS.md. The read positions move at most 0.5 samples per sample (Spring per stage a quarter), so a turn bends the pitch briefly, like tape, instead of clicking. Only a fresh start snaps the lengths onto their set values: the first block, a reset, a sample-rate change, Per-Band's newly borrowed bank, and a new **snap epoch**. `GDSPDelayParams.snapEpoch` / `GDSPReverbParams.snapEpoch` (ABI 19) is bumped by `SequencerEngine.bumpFXSnapEpoch` at Play (`prepareTransport`) and at a load (`applyAllTrackFX`); a unit that adopts a changed epoch sets only its fresh-start sentinels (`markFresh`), so a knob turned while stopped or a loaded value starts on the set length. Exports build fresh units and need no epoch. BBD, Euclidean and Pitch TIME are unchanged (BBD snaps its clock rate, Euclidean crossfades its taps, Pitch crossfades new grains). A length glide inside a feedback loop (a Waveguide FREQ drag across a resonance with the input, a reverb SIZE turn down) raises the loop level the same way the LFO glide does.

---

## Shared DSP Helpers

| Helper | File | Used by |
|---|---|---|
| `CircBuf` | `GroovyDSP/DelayCore.h` (ported from the Swift `CircularBuffer`) | Euclidean, Per-Band, Waveguide (`read(offset:)`, `readLinear(offset:)`, `write(_:)`, `clear()`) |
| `SwiftBiquad` | `GroovyDSP/SwiftBiquad.h` (the Swift `BiquadFilter`'s arithmetic) | Per-Band crossovers |
| `EuclideanGenerator` | `RhythmGenerators/EuclideanGenerator.swift` | Euclidean (off the audio thread only, into `GDSPDelayParams.pattern`) |
| `Slew` | `GroovyDSP/DelayCore.h` (ported from the Swift `SlewedLength`) | Line-length glides in Euclidean, BBD, Per-Band, Waveguide (PITCH slews in its unit) |
| `Ramp` | `GroovyDSP/DelayCore.h` (ported from the Swift `BlockRamp`; exact since clean-up B: sample `i` of `n` is `start + i * ((target - start) / n)` and the target itself from `n` on, `rampAt`, so it lands on its target bit for bit and nothing accumulates; `ExactRampTests`) | MIX ramps in every type (PITCH passes the block's start and end to its unit and ramps them itself as `a + d * (i + 1) / n`, which already lands) |
| `SendGate` | `GroovyDSP/SendGate.h/.cpp` (ported from the Swift `FXSendGate`), in each track lane | Bypass send |

BBD and Waveguide each carry a private `tanhApprox` (Pade approximant,
clamped to +-1 beyond +-3; one shared port in `DelayCore.h`). BBD keeps its own shift registers; PITCH keeps its
own mirrored ring buffers in C++.

---

## Shared Architecture Notes

Every delay keeps persistent state (circular buffers, filter states). Live,
each track's `TrackDelay` hands its configuration to the audio thread
through a `TripleBuffer<TrackDelay.Config>`
(`Sources/GroovyBox/Sequencer/TripleBuffer.swift`): the UI thread builds the
C++ unit (on a type change), the `GDSPDelayParams` and the Per-Band bank
(when `DelayBank.prepare` builds one; otherwise the slot carries the
previous bank forward), and publishes them as one value. Once per block,
right before the lane call, the audio thread adopts the newest slot
(`gdsp_fx_adopt_delay`: `gdsp_delay_update` runs at adoption),
then the lane hands over the LFO row and renders in place. Adoption is full
state: a slot without params still makes the unit borrow that slot's bank.
The writer is the only thread that overwrites a slot, so units and banks
are freed on the UI thread, and a lane always holds a newer slot's unit
before an old one is freed. `adoptPending()` and `reset()` adopt while no
thread renders (export snapshot, transport start, New Session, tests). An
export builds its own chain with fresh units and gates
(`makeExportSnapshot`), so it never touches the live delay lines. No delay
allocates, locks or frees on the audio thread (every C++ audio-thread
function is `GDSP_NONBLOCKING`); `AudioThreadSafetyTests` checks this,
across type-switch and band-count flurries, a reset and a stem export.

### Portable math

No delay calls a libm function whose result can differ between IEEE-754
platforms: every transcendental is portable (`PortableMath.h`, its double
forms in `PortableMathD.h`, and `PortableTanh.h`: no libm, every constant a
bit pattern, about half an ulp for float results, within 2 double ulps for
the double forms), so a build off macOS renders the same bits.
`PortableMathTests.noDarwinLibmAtPortableSites` pins every non-voice file,
and no delay site is exempt. The portable libm follow-up
(`docs/plans/2026-12-15-portable-libm-followup-plan.md`) moved:

- **BBD:** the per-block lowpass `exp` (`portableExpWide`) and the clock
  LFO's two sines (`portableSin`, the chunk's phases stepped first, then one
  vectorised loop). The LFO enters as `fClock * (1 + lfo)` and a last-bit
  change of the sine moved no clock tick in any stored render, so the BBD
  renders do not pin it; `DelayFixtureTests.bbdLfoSinPinned` (a table of the
  sine at the BBD's own arguments, through `gdsp_delay_bbd_lfo_sin`) does.
- **Euclidean:** the tap gains' `pow` (`portablePow`) and the lowpass `exp`
  (`portableExpWide`).
- **Per-Band:** the band gains' `pow` (`portablePow`) and the lowpass `exp`
  (`portableExpWide`); the crossover sin / cos were portable since
  post-migration clean-up B.
- **Waveguide:** `pairRoot`'s bisection `tan` (`portableTanD`, double), the
  LOSS law `pow(100, position)` (`portablePowD`, double) and the HF damper
  and line-gain `exp`s (`portableExpWide`).
- **PITCH:** the feedback saturators `kneeSat` / `softSat`
  (`portableTanhScalar`), the high-pass and FILTER coefficient `exp`s
  (`portableExpWide`), the ratio `2^(shift / 12)` (`portableExp2D`, double),
  and the crossfade rotation's `cos` / `sin` per block and at each grain wrap
  (`portableCosD` / `portableSinD`, double, kept adjacent). `Delay.cpp`'s
  `pitchLongest` takes `portableExp2D` too.

Moves were last bits (the largest stored delay move -63 dB full render, in a
10 s self-sustaining PITCH tail at FDBK 1.0). Cost: every delay bench case
stayed within +2 % of the base. The saturated PITCH loop (loop gain above
0.95, where the tanh runs: FDBK 0.95 to 1.2, the runaway wash) costs about
+10-12 % per PITCH unit with the portable tanh (about 3.3 ns per
channel-sample); accepted (plan R-9), as no bench case runs it and it is
paid only in that wash.

### Bypass send gate

Each track lane has an input send gate in front of its delay (the C++ `SendGate`, `Sources/GroovyDSP/SendGate.h/.cpp`, set through `TrackDelay.setSendOpen` / `gdsp_fx_delay_set_send`; ported from the former Swift `FXSendGate`) that FX bypass uses to stop new sound reaching the effect while its tail rings out. With gain g ramping between 1 (open) and 0 (closed), the processor outputs `E(g * x) + (1 - g) * x`, where E is the effect. Every effect here mixes as `dry * (1 - mix) + wet * mix`, which is linear in the dry input. A settled closed send feeds the effect zeros, so the output is `E(0) + x`: the dry signal passes at unity whatever the effect does to it, and the wet tail E(0) keeps ringing. Linearity only keeps the 5 ms crossfade a straight level change between the unbypassed dry level and unity, and keeps the open path identical to an ungated effect; with silent input the gated and ungated outputs are bit-identical. The ramp is linear over 5 ms (221 samples at 44.1 kHz), computed per sample as `start + i * step` with explicit clamps, and the dry add-back as `dry * (g * -1 + 1) + out`: both are plain loops in `SendGate.cpp` (no `vDSP_vramp`, `vDSP_vclip`, `vDSP_vsmsa` or `vDSP_vma`, whose internal operation order portable C++ cannot match), pinned by golden values (`FXSendGatePortableRampTests`) and the `sendgate` fixtures. The swap from the vDSP routines moved a gated delay render by -101.8 dB peak at worst (Pitch-Shift), against the gate before FX to C++ item 2 (the portable ramp); every type's figure is in `docs/plans/2026-12-10-fx-to-cpp-2-plan.md`, "As built: portable send gate". An open, settled send does no work. Bypass never calls `updateType(0)` or `reset()`, which would cut the tail; `reset()` and the transport start snap the send to its target. A whole-file export call larger than the scratch (`GDSP_MAX_FRAMES`) with the send not open and settled is gated chunk by chunk; any other call runs the unit once over all frames (FX to C++ item 2, plan ruling 8). **A new effect should keep the dry path linear** (no nonlinear processing of the dry signal before the mix), so the ramp stays a straight level change; fix the effect's mix line, not the test.
