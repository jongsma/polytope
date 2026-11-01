# Delay Effects -- As-Built Reference

> **As-built sync: 2026-06-13.** This document was rewritten to match the
> audited and fixed implementations in `Sources/GroovyBox/DSP/`. Prior to this
> date the file described the original proposals, not the shipped code. All
> engine sections below reflect the current source; unimplemented spec features
> are noted as proposals.

All delay effects implement the `DelayEffect` protocol:

```swift
protocol DelayEffect {
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)
    func updateParams(_ params: [String: Double])
    func reset()
    var name: String { get }
}
```

Input is stereo (`left` / `right` inout buffers). Output is the wet+dry mix
in-place. Effects are stateful classes -- circular buffers and filter states
persist across render calls.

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
1. On `updateParams` / `reset` (UI thread): call `rebuildTaps`. This runs the
   Bjorklund generator, computes tap offsets + gains, sets up a one-block
   crossfade if the layout changed. No allocation in `process`.
2. Per-block NaN flush: check LP states + buffer heads; zero all DSP state if
   non-finite.
3. Per sample:
   a. Effective feedback: `fbEff = feedback / max(1, tapGainSum)`. This bounds
      loop gain to < 1 regardless of tap count (at max knobs, tapGainSum ~14
      without the fix would give loop gain ~14 * 0.99 ~ 13.9 -> Inf).
   b. Sum taps: `wetL += bufferL.read(offset: tapOffsets[ti]) * tapGains[ti]`.
   c. One-pole lowpass on wet sum.
   d. DC-blocking highpass on the feedback path (pole at 0.9995, ~3.5 Hz, to
      remove steady DC offset from asymmetric inputs).
   e. Write `dryL + dcOut * fbEff` into buffer.
   f. Output: `dryL * (1 - mix) + wetL * (kWetTrim / tapGainSum) * mix`.
      `kWetTrim = 1.78` is a calibrated makeup gain (+5 dB) measured 2026-06-13
      to bring wet/dry ratio to ~0 dB at default settings.
4. Crossfade (click-free retime): when `n_steps`, `n_taps`, or `step_ms`
   changes, the old tap set is blended out over 512 samples using a linear
   ramp. The ramp position is global (not restarted per OS block), so it works
   correctly with any block size including sub-512-sample buffers.

**Sync-time clamping:** `samplesPerStep` is clamped so `steps * spp < capacity`
(8 s buffer at 44100 Hz). Long sync divisions (e.g. 1/1 at 60 BPM = 1000 ms/step,
16 steps = 16 000 ms >> 8 s) compress the grid to fit the buffer rather than
wrapping taps. The relative Euclidean pattern is preserved.

**Parameters (7, as exposed in `FXPanel`):**

| Key           | Range    | Default | Description                                  |
|---------------|----------|---------|----------------------------------------------|
| `dl_steps`    | 4--32    | 16      | Grid length (Euclidean n)                    |
| `dl_taps`     | 1--16    | 5       | Active taps (Euclidean k)                    |
| `dl_time`     | 10--250  | 60.0    | Duration of one grid step (ms)               |
| `dl_feedback` | 0--0.9   | 0.4     | Global feedback coefficient                  |
| `dl_decay`    | 0.3--1.0 | 0.75    | Per-tap amplitude rolloff (tapDecay ^ index) |
| `dl_filter`   | 500--18000 | 6000  | One-pole lowpass on wet sum (Hz)             |
| `dl_mix`      | 0--1     | 0.5     | Dry/wet mix                                  |

**Unimplemented spec proposals:** `rotation` (pattern rotation in steps),
second Euclidean layer (`n_taps2` / `layer2_mix`). These remain proposal-only;
document any implementation in `NEW_SYNTH_ENGINES.md`.

**Implementation notes:**
- `EuclideanGenerator` (reuses the sequencer's Bjorklund function directly).
- Buffers: `CircularBuffer` (two instances: L / R), preallocated to 8 s.
- `tapOffsets`, `tapGains`, `prevTapOffsets`, `prevTapGains` are all
  preallocated to capacity 16 -- no allocation after `init`.
- `rebuildTaps` runs on the UI thread (`updateParams` / `reset`). `process`
  contains a defensive re-check but normally never reaches it.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlDecay`, `dlFilter` |
| Line length (glides) | `dlTime` |
| Stepped | `dlDivEuclid` (synced TIME; the time change glides like `dlTime`) |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `BlockRamp` helper (`DSP/BlockRamp.swift`) while modulated.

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

| Preset | Chip    | Stages | Max delay (approx)     | Character                     |
|--------|---------|--------|------------------------|-------------------------------|
| 0      | MN3005  | 4096   | ~93 s at min f_clock   | Long, warm; Memory Man        |
| 1      | MN3205  | 2048   | half of MN3005         | Slightly brighter; Boss DM-3  |
| 2      | SAD1024 | 1024   | quarter of MN3005      | Brighter, shorter delays      |
| 3      | PT2399  | 1024   | same stages as SAD1024 | Hard clip, karaoke character  |

Note: SAD1024 and PT2399 have identical stage counts; their sonic difference
comes entirely from the saturation path (tanh vs asymmetric hard clip). On
clean signals at low drive they are similar.

**Anti-alias / reconstruction filters (3-pole cascade):**
Both the input AA lowpass and the output reconstruction lowpass are a cascade of
3 one-pole sections sharing the same cutoff, computed from the `tone` knob:

```
lpCutoffClock = f_clock / 3              // physically correct: dark at long delays
lpCutoffTone  = 500 + tone * 7500        // tone 0 -> 500 Hz, tone 1 -> 8 kHz ceiling
lpCutoff      = lpCutoffClock + (lpCutoffTone - lpCutoffClock) * tone
```

`tone` blends between the clock-tracking dark floor and the brighter ceiling. A
single one-pole left clock-image content only ~-10 dB down (measured: -9.71 dB at
the image of a 5 kHz input on chip MN3205 at 100 ms delay). Three cascaded poles
triple the rolloff slope (18 dB/oct) and push the same image to approximately
-16 dB, meeting the -14 dB bar set by the audit. All three poles share `lpCoeff`
(cutoff tracks `f_clock/3`) so the bandwidth-tracks-clock dark character is
preserved. `aaState` and `reconState` are each `[Float]` arrays of `aaPoles = 3`
preallocated per channel -- allocation-free on the audio thread.

**NOTE on an earlier doc error:** a prior version of this doc showed the AA cutoff
as `f_clock/3 + (8000 - f_clock/3)*tone` (fixed 8000 Hz ceiling). The actual code
uses `lpCutoffTone = 500 + tone*7500` (range 500..8000 Hz) and interpolates
`lpCutoffClock + (lpCutoffTone - lpCutoffClock)*tone`. The functional difference is
small (they agree at tone=0 and tone=1) but the formula above is the authoritative
as-built version.

**Signal chain:**
1. Anti-aliasing 3-pole cascaded lowpass before the shift register (cutoff
   `lpCutoff` as above, clock-tracking character preserved).
2. Per-sample clock advance: `clockAccum += 1 / samplesPerTick`.
   **Multi-advance while-loop:** while `clockAccum >= 1`, advance the register
   one slot and decrement. This makes any delay time down to 10 ms reachable
   on all chips (the old single-advance code had a dead zone >= ~93 ms on
   MN3005 at low knob settings).
3. Saturation inside the register-advance loop:
   - **MN3005/MN3205/SAD1024 (chips 0-2):** `tanhApprox(x * drive) / denom`
     where `denom = 0.5 * (drive + tanhApprox(drive))`. Arithmetic-mean
     denominator keeps RMS within +-0.5 dB across the drive range (the
     normalize-before-saturate invariant: drive shapes character, not volume).
   - **PT2399 (chip 3):** hard clip `max(-1.2, min(1.0, x * drive)) / denom`.
     Asymmetric rails model op-amp headroom; same denominator for level consistency.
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
| `dl_time`      | 1--1365   | 200.0   | Target delay time (ms)                         |
| `dl_feedback`  | 0--0.98   | 0.5     | Feedback coefficient                           |
| `dl_drive`     | 0.1--3    | 1.0     | Saturation drive                               |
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
  in `init`. Chip switches zero the active portion via `vDSP_vclr`; no
  reallocation.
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

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `BlockRamp` helper (`DSP/BlockRamp.swift`) while modulated.

---

### 3. Per-Band Delay -- Frequency-Dispersive Echo

> As-built sync: 2026-06-13 (Tasks 1 + 3, primarily the stereo bleed fix).

**Technique:** The input is split into `n_bands` frequency bands via
Linkwitz-Riley crossovers (4th-order, complementary: LP + HP summing flat).
Each band is independently delayed and fed back before recombination. Low
frequencies arrive at a different time than highs, creating a dispersive,
"unfolding" echo character.

**Signal chain:**
1. Band split (per channel, independent L/R crossover instances -- see below).
   3-band (default): `[0..400 Hz]`, `[400..3000 Hz]`, `[3000..sr/2 Hz]`.
   Crossovers: two cascaded Butterworth biquad lowpasses; HP = input - LP.
2. Per band: write dry-band + feedback into a `CircularBuffer`; read back at
   the band's delay offset.
3. Per-band feedback gain: `min(feedback * pow(tilt, Float(i)), 0.78)`.
   The 0.78 clamp prevents divergence at max-knob settings (without clamp,
   max knobs give loop gain ~0.99^4 * 0.99 > 0.78 -> instability at
   sustained input).
4. One-pole lowpass on per-band feedback (before write-back).
5. Sum all band outputs; dry/wet mix.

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
| `dl_feedback`  | 0--0.85   | 0.4     | Base feedback coefficient                      |
| `dl_tilt`      | 0.5--1.5  | 0.85    | Per-band feedback multiplier (pow(tilt, band)) |
| `dl_filter`    | 500--18000 | 5000   | One-pole lowpass on per-band feedback (Hz)     |
| `dl_mix`       | 0--1      | 0.5     | Dry/wet mix                                    |

**Unimplemented spec proposals:** `delay_mode` (linear / inverse / random
mapping), `randomize` toggle, `xover_1/2/3` user-defined crossover frequencies.
Crossover frequencies are fixed per band-count in `crossoverFreqs(for:)`.

**Implementation notes:**
- Delay buffers: 4 `BandState` structs with `CircularBuffer` pairs (L/R),
  preallocated to 1.5 s max.
- Band-count changes trigger a `rebuild(bandCount:maxSamples:)` on the audio
  thread (inside `process`); this allocates new crossover and buffer arrays.
  Could be moved to `updateParams` in a future cleanup pass.
- NaN flush covers all bands and both crossover filter sets.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlTilt`, `dlFilter` |
| Line length (glides) | `dlBase`, `dlSpread` |
| Stepped | none |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `BlockRamp` helper (`DSP/BlockRamp.swift`) while modulated. Changing BANDS rebuilds band state and is not a target.

---

### 4. PitchShift Delay -- Interval-Stacking Granular Shimmer

> As-built sync: 2026-06-13 (Task 1 NaN recovery only; the pitch quantization
> defect is deferred -- see note below).

**Technique:** Each feedback echo is pitch-shifted by `shift_semitones` via
a two-head granular read scheme. At +7 semitones successive echoes stack perfect
fifths; at +12 each echo is an octave higher (shimmer reverb); at 0 it
degrades to a plain transparent delay.

**Algorithm (granular pitch shifter):**
- Two read heads (A and B) stride through a circular delay buffer at `ratio =
  2^(shift/12)` samples per output sample. They are 180 degrees out of phase
  (heads start `delaySamples` and `delaySamples` apart, each half a grain
  behind the other in grain-phase).
- Crossfade: `output = sampleA * hann(grainPhaseA) + sampleB * hann(grainPhaseB)`
  where `hann(p) = 0.5 * (1 - cos(2*pi*p))`.
- When a head completes a grain (`phase >= 1`), it snaps back to `delaySamples`
  behind the write cursor and starts a fresh grain.
- Read-offset update: `offset += (1 - ratio)`. At ratio=1, offset is unchanged
  (plain delay). At ratio>1, offset shrinks each sample (read head moves toward
  present = pitch up). At ratio<1, offset grows (pitch down).

**KNOWN LIMITATION (deferred to redesign):** The single-anchor grain scheme
quantizes the output pitch to a comb. The 2026-06-12 audit measured up to
**~109 cents pitch error** and **~68% AM ripple** at default shift and grain
settings. This is a fundamental limitation of single-anchor granular pitch
shifting; a redesign using phase-aligned splicing or pitch-synchronous
re-anchoring is needed. Only NaN recovery was added in this campaign.
See `TODO.md` (v0.8 section) for the deferred redesign entry.

**Signal chain:**
1. Write `dry + feedback * lpState` into circular delay buffer.
2. Read two grain heads at their respective offsets (linear interpolation).
3. One-pole LP on wet sum (feedback filter); NaN guard on `lpState`.
4. Advance grain phases and offsets; snap completed grains.
5. Output: `dry * (1 - mix) + wetSample * mix`.

**NaN recovery:** per-block check on `lpState` and buffer head; resets buffer
and reanchor offsets when non-finite.

**Parameters (6, as exposed in `FXPanel`):**

| Key            | Range      | Default | Description                                 |
|----------------|------------|---------|---------------------------------------------|
| `dl_time`      | 1--2000    | 200.0   | Base delay time (ms)                        |
| `dl_shift`     | -24--24    | 0.0     | Pitch shift per feedback echo (semitones)   |
| `dl_feedback`  | 0--0.95    | 0.5     | Feedback coefficient                        |
| `dl_grain`     | 10--120    | 60.0    | Granular window size (ms)                   |
| `dl_filter`    | 20--20000  | 12000   | One-pole lowpass on feedback path (Hz)      |
| `dl_mix`       | 0--1       | 0.5     | Dry/wet mix                                 |

**Unimplemented spec proposals:** `shift2_semitones` / `shift2_level` (second
pitch-shift layer), `stereo_spread` (ping-pong), `n_repeats` (explicit decay
count). These remain spec-only.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlFeedback`, `dlFilter`, `dlGrain` (Hann-windowed grains are click-free) |
| Line length (glides) | `dlTime` |
| Stepped | `dlDivPitch` (synced TIME; glides like `dlTime`), `dlShift` (a menu, so picker-only, no halo) |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `BlockRamp` helper (`DSP/BlockRamp.swift`) while modulated.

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
The UI surfaces this in seconds via `DelaySection.displayLabel`. `dl_feedback`
is a dead parameter (no audio wiring; no UI knob) -- noted in the param
description and source.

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

**Stereo output:** L and R taps draw from different line pairs (0+1 vs 2+3),
so L and R tail are not bit-identical (L/R injection is also separate). The
tail is genuinely stereo.

**Parameters (6, as exposed in `FXPanel`):**

| Key             | Range       | Default | Description                                         |
|-----------------|-------------|---------|-----------------------------------------------------|
| `dl_freq`       | 20--sr/4    | 440.0   | Resonant base frequency (Hz)                        |
| `dl_preset`     | 0--3        | 1       | Line ratio preset (0=Unison, 1=Fifth+Oct, 2=Metal, 3=Custom) |
| `dl_loss`       | 0.8--0.9999 | 0.93    | Maps to decay time in seconds (UI shows seconds)    |
| `dl_impedance`  | 1--10       | 2.0     | Junction impedance ratio (coupling/tone control)    |
| `dl_drive`      | 0.1--3      | 1.0     | Output saturation drive (normalized tanh)           |
| `dl_mix`        | 0--1        | 0.5     | Dry/wet mix                                         |

`dl_feedback` is parsed but unused (dead param, no audio wiring).

**Unimplemented spec proposals:** `len_1`..`len_4` custom line lengths (ms),
`termination` (free vs rigid end), `input_gain` as a separate knob. Custom
preset (3) uses a hardcoded ratio set rather than user-editable lengths.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `dlMix`, `dlDrive`, `dlLoss` (DECAY), `dlImpedance` |
| Line length (glides) | `dlFreq` |
| Stepped | none |

Line-length targets glide tape-style: the read position moves at most 0.5 samples per sample (`SlewedLength.maxStepPerSample`), so echoes bend between -1 octave and +7 semitones instead of clicking. Wet/dry MIX ramps per sample through the shared `BlockRamp` helper (`DSP/BlockRamp.swift`) while modulated. `dlFeedback` is not a Waveguide target (no FDBK knob).

---

## New DSP Primitives Used

The delay engines share these DSP utilities from `Sources/GroovyBox/DSP/`:

| Primitive | Used by | Notes |
|---|---|---|
| `CircularBuffer` | All | `read(offset:)` integer tap, `readLinear(offset:)` fractional, `write(_:)`, `clear()` |
| `BiquadFilter` | PerBand crossovers | `.lowpass(cutoff:sampleRate:)`, `.processSample(_:)` |
| `EuclideanGenerator` | Euclidean | Reuses sequencer Bjorklund; `generate() -> [Bool]` |
| `tanhApprox` | BBD, Waveguide | Pade approximant, clamped +-3 -> +-1 |

---

## Shared Architecture Notes

All delay effects are `class` types with persistent state (circular buffers,
filter states). The audio thread calls `process`; the UI thread calls
`updateParams` and `reset`. The type-swap mechanism in `DelayProcessor` swaps
the effect reference on the UI thread; the audio thread reads the old reference
until the next call. This is an accepted torn-read posture (noted as a future
synchronization improvement in TODO.md).

`PerBandDelay` currently rebuilds band arrays in `process` when band count
changes; the other engines do all heavy work in `updateParams` / `reset` so
`process` is strictly allocation-free.

### Bypass send gate

Each `DelayProcessor` has an input send gate (`FXSendGate`, `Sources/GroovyBox/DSP/FXSendGate.swift`) that FX bypass uses to stop new sound reaching the effect while its tail rings out. With gain g ramping between 1 (open) and 0 (closed), the processor outputs `E(g * x) + (1 - g) * x`, where E is the effect. Every effect here mixes as `dry * (1 - mix) + wet * mix`, which is linear in the dry input. A settled closed send feeds the effect zeros, so the output is `E(0) + x`: the dry signal passes at unity whatever the effect does to it, and the wet tail E(0) keeps ringing. Linearity only keeps the 5 ms crossfade a straight level change between the unbypassed dry level and unity, and keeps the open path identical to an ungated effect; with silent input the gated and ungated outputs are bit-identical. The ramp is linear over 5 ms (221 samples at 44.1 kHz). An open, settled send does no work. Bypass never calls `updateType(0)` or `reset()`, which would cut the tail; `reset()` and the transport start snap the send to its target. A whole-file export call larger than the scratch (`GDSP_MAX_FRAMES`) is gated in chunks. **A new effect should keep the dry path linear** (no nonlinear processing of the dry signal before the mix), so the ramp stays a straight level change; fix the effect's mix line, not the test.
