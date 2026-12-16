# Reverb Effects -- As-Built Reference

> **As-built, audited against the source 2026-11-07; where each type runs
> updated 2026-12-10 (FX to C++ item 3); the Swift reference deleted
> 2026-12-13 (post-migration clean-up A).** Every reverb type runs in C++, in
> the track lane of the C++ track-FX chain, after the delay:
> `Sources/GroovyDSP/Reverb.h/.cpp` (the frame, the type dispatch and the C
> API `gdsp_reverb_*`), `ReverbFDN.cpp`, `ReverbSpring.cpp`,
> `ReverbDiffusion.cpp`, `ReverbGranular.cpp`, `ReverbPlate.cpp`,
> `ReverbModal.cpp`, reusing the delay ports in `DelayCore.h` (`CircBuf`,
> `Slew`, `Ramp`). Each was ported line for line from a Swift class
> (`FDNReverb`, `SpringReverb`, `DiffusionReverb`, `GranularReverb`,
> `PlateReverb`, `ModalReverb`) and was bit identical to it; the Swift
> classes were deleted in post-migration clean-up A, so each reverb lives
> only in C++, pinned by the `reverb` and `reverb-lane` fixture families
> (`release-reverb` in release; `docs/testing.md` "Stored C++ fixtures").
> The algorithm sections below keep the Swift class names they were
> written with; helpers and constants go by their C++ names (`CircBuf`,
> `Slew` and `Ramp` are the ports of the Swift `CircularBuffer`,
> `SlewedLength` and `BlockRamp`). Unimplemented spec features are noted as
> proposals.

Reverb types (`GDSP_REVERB_*`, the `reverbType` value): 1 FDN,
2 Spring, 3 Diffusion, 4 Granular, 5 Plate, 6 Modal (0 is off). The sections
below are in a different order; each heading gives the type number. Knob
ranges come from `ModTarget.knob(reverbType:)`; defaults from
`TrackFXUIState` (the engines' own fallback defaults differ in places and
apply only when a param is missing).

**Live path (C++).** Each track lane's reverb is a `TrackReverb`
(`Sequencer/TrackReverb.swift`, owned by `TrackFXChain.reverbs`). The UI
publishes a `TrackReverb.Config` through a `TripleBuffer`: the C struct
`GDSPReverbParams` (`GroovyDSP.h`; every param as the dictionary's `Double`,
each missing key replaced in Swift by that type's default (the former Swift `updateParams` default),
`GDSPReverbParams(type:params:)` in `DSP/ReverbParams.swift`; `hasParams`
0 when the dictionary is nil) and the `ReverbUnit` that owns the C++ unit
(`GDSPReverb`, one type at one sample rate, created on the UI thread at a
type change and carried forward across param publishes; the rate follows
the FX units' shared rule, `clampRate` in `DSPCore.h`: <= 0 is 44100, above
192 kHz clamps to 192 kHz, and every line is sized at create for that rate,
so a 192 kHz host gets full-length rooms, `HighRateFXTests`; the app
creates its units at `Const.sampleRate`, 44100). C++ applies each
type's clamps and conversions (ported from the Swift `updateParams`), and
saturates where Swift would have trapped (`Int(rv_modes)` on NaN, inf or out of range). `rv_tone` is one
field, read as 0...1 by Spring and as Hz by Modal, as the one Swift key is.
Once per block, right before the pass-3 call, `TrackReverb.acquire` adopts
the newest slot and hands the unit and the params (read in place) to
`gdsp_fx_adopt_reverb`; `gdsp_fx_process_tracks` then runs each lane's
FILTER -> CRUSH -> STUTTER -> gated delay -> gated reverb. The LFO row
reaches the unit through `gdsp_reverb_modulate`, mapped by the typed knob
table (`gdsp_fx_modulated_typed`), whose reverb rows tests pin to
`ModTarget.knob(reverbType:)`. Units are freed only on the writer's (UI)
thread, when the slot that owns them is overwritten (Granular's are
megabytes). No reverb has a `prepare` step or a bank.

**The unit (C++).** Each reverb is an opaque `GDSPReverb` with a C API
(`GroovyDSP.h`), the shape the deleted Swift `ReverbEffect` protocol had:

- `gdsp_reverb_update` applies a `GDSPReverbParams` (clamped to the knob
  ranges). It runs on the audio thread at adoption, so it allocates
  nothing.
- `gdsp_reverb_process` renders in place: stereo buffers, output is the
  dry/wet mix.
- `gdsp_reverb_modulate` copies the track's LFO offsets once per block,
  before `process`.
- `gdsp_reverb_reset` clears all DSP state (quiescent only).
- `gdsp_reverb_predelay_samples` (FDN only; 0 elsewhere) for the RING OUT
  hold.

Units are stateful and allocate all their storage at `gdsp_reverb_create`.

**libm and portable math.** The units call no libm whose result can
differ between IEEE-754 platforms, with two exemptions (below); every other
transcendental is portable (`PortableMath.h` / `PortableMathD.h` /
`PortableTanh.h`: no libm, every constant a bit pattern, within half an
ulp; `PortableMathTests.noDarwinLibmAtPortableSites` pins every non-voice
file). Post-migration clean-up B moved the sites that depended on a Darwin
rewrite: Spring's rotation and Modal's bank (the bandpass and the
mode-gain sin; before, sin and cos of one value fused into
`__sincosf_stret`) take `portableSin` / `portableCos`, and Granular's pitch
ratios `portableExp2` (before, a `pow(2, x)` rewritten to `exp2f`);
coefficient pins guard them (`springRotationPinned`, `modalBandpassPinned`,
`modalModeGainsPinned`). 0.05 % of Modal's bandpass coefficients moved by a
last bit then, and a high-Q mode never reconverges after that, so some
Modal renders differ sample for sample (levels unchanged;
`docs/plans/2026-12-13-post-migration-cleanup-b-plan.md`, As built). The
portable libm follow-up (`docs/plans/2026-12-15-portable-libm-followup-plan.md`)
moved the rest. Per block (Task 4): every coefficient `exp` of Spring,
Plate, Diffusion and FDN is `portableExpWide`, Modal's DAMP tilt `pow` is
`portablePow`, and Spring's drive makeup is `tanh(0.25 * 1.2)` (a
bit-pattern literal of the Darwin value, pinned by `PortableLiteralTests`)
over `portableTanhScalar(0.25 * drive)`. Per sample (Task 7): Spring's
driver tanh is `portableTanhScalar`; Modal's five drive and output tanh
run over a 64-frame chunk in one vectorised loop of the branch-free
`portableTanh`; Diffusion's comb MOD sines likewise with `portableSin`
(`diffusionModSinPinned` pins them; they feed integer read offsets, so the
Diffusion renders did not move). Spring and Modal moved by last bits
(largest stored move -123.67 dB; whole-app renders through the master
analog stages about -67 dB, levels unchanged).

Two sites stay on libm as final exemptions, each listed by exact text with
its cost in `PortableMathTests.exemptions`, so another platform's libm may
differ there: Granular's grain window `std::cos(2 * kSwiftPi * phase)`
(per grain per sample; the portable `portableCos` cost +6.0 % and a
branched scalar form +4.0 % on the `Waveguide Granular sends` bench case,
budget +2 %), and Plate's MOD LFO `std::sin(2 * kSwiftPi * u.modPhase)`
(plan R-10: the scalar portable sine cost +1.7 %, a 64-frame vectorised
batch +2.8 % over the base on `Waveguide Plate sends`). The Plate sine
feeds an integer read offset, so another libm can move a MOD read by one
sample only where its last bit crosses an integer.

FDN is the reference engine; wet level calibration for Diffusion and other
engines is measured against FDN's output RMS.

---

## Effects

### 1. FDN -- Feedback Delay Network (type 1)

> As-built sync: 2026-06-13 (Tasks 1 + 6; FDN was the calibration reference
> and was correct; main fix was RT-safety: per-sample arrays -> scalars).

**Technique:** Eight delay lines connected through a unitary Hadamard mixing
matrix. Maximally mixing (energy distributed evenly) and energy-preserving so
damping is explicit per line. This is the modern algorithmic reverb baseline
(Jot 1992). FDN produces excellent stereo decorrelation (interchannel correlation
~0.032, measured) and is the reference against which other reverb engines are
level-matched.

**Hadamard butterfly (N=8, 3 stages, scaled by 1/sqrt(8)):**
```
Stage 1: y[i] = x[i]+x[i+1], y[i+1] = x[i]-x[i+1]  for i in stride(0, 8, 2)
Stage 2: stride-2 add/subtract
Stage 3: stride-4 add/subtract; multiply by invSqrtN = 1/sqrt(8)
```
All operations are inlined as scalars -- **no per-sample array allocation**.

**Delay line lengths (mutually prime, scaled by `room_size` and `sr/44100`):**
```
base (at 44100 Hz): [1559, 1481, 1367, 1249, 1171, 1049, 983, 877]
```
These primes avoid common factors < 100.

**Signal chain:**
1. Mono input `(L + R) / 2` into the pre-delay buffer (`predelay_ms`, up to
   100 ms).
2. Input diffusion: 2-stage allpass, gain `diffusion * 0.7` (lengths 142 and
   107 at 44100 Hz, scaled by sample rate only, not by SIZE).
3. Per line: read the tail, apply the one-pole damping LP
   `state = c * state + (1 - c) * tail` with `c = 0.2 + damping * 0.7`
   (higher DAMP is darker), multiply by the RT60 gain
   `lineGains[i] = exp(-6.908 * delayS / decayS)`, `delayS = lineLength / sr`.
4. Hadamard mix (inline scalars).
5. Inject `diffused * 0.5` into all 8 lines and write back.
6. Stereo output taps: L from lines [0]+[2], R from lines [4]+[6] at 1/3 of
   each line's length.
7. One-pole highpass (LOW CUT) then one-pole lowpass (HIGH CUT, capped at
   0.45 x the sample rate) per channel.
8. Dry/wet mix.

**RT-safety:** `lineGains` is an instance field, recomputed only when
`size`, `decay`, or `sampleRate` changes (eliminates the per-block `[Float]`
allocation that existed before). Per-sample tap reads use 8 scalar `lossState`
variables (no per-sample array).

**NaN flush:** per-block check on `lossStates[0]`; clears all lines, diffuser,
and HP/LP states if non-finite.

**Parameters (8, as exposed in `FXPanel`; Default is what the app sends, from `TrackFXUIState`, not the engine's fallback):**

| Key            | Range      | Default | Description                                      |
|----------------|------------|---------|--------------------------------------------------|
| `rv_size`      | 0.1--3.0   | 1.0     | Scale factor on all delay line lengths           |
| `rv_predelay`  | 0--100     | 12.0    | Pre-delay before reverb onset (ms)               |
| `rv_decay`     | 0.1--20    | 2.5     | RT60 target (seconds)                            |
| `rv_damping`   | 0--1       | 0.4     | Per-line HF loss (0=bright, 1=dark)              |
| `rv_diffusion` | 0--1       | 0.65    | Input diffusion allpass coefficient              |
| `rv_low_cut`   | 20--500    | 80.0    | Highpass on output (Hz)                          |
| `rv_high_cut`  | 1000--20000 | 8000  | Lowpass on output (Hz)                           |
| `rv_mix`       | 0--1       | 0.3     | Dry/wet mix                                      |

**Unimplemented spec proposals:** `modulation` / `mod_rate` (delay-line LFO
modulation to suppress metallic resonances), `n_lines` (4 vs 8 selection),
`width` (stereo decorrelation blend), `input_mode` (single-line vs all-line
injection). These remain spec-only.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `rvMix`, `rvDecay`, `rvDamping`, `rvDiffusion`, `rvLowCut`, `rvHighCut` |
| Line length (glides) | `rvSize`, `rvPredelay` |
| Stepped | none |

Line-length targets glide with the same slew as the delays (0.5 samples per sample, -1 octave to +7 semitones), so a size sweep is a pitch smear rather than clicks. A hand turn glides the same way; only a fresh start (first block, reset, sample-rate change, Play / a load through the snap epoch) snaps the lengths (DELAY_EFFECTS.md, "Knob turns glide"). Wet/dry MIX ramps per sample through `Ramp`. The per-line feedback gains (`lineGains`) are ramped per sample across the block so decay changes do not step. SIZE sweeps can surge the level by about +10-13 dB while modulated; this is resonance, not clicks.

---

### 2. Diffusion Reverb -- Schroeder Comb/Allpass Network (type 3)

> As-built sync: 2026-06-17 (Tasks 1 + 6 of the 2026-06-12 campaign: stereo, level match, RT-safety; Task 1 of the 2026-06-14 FX follow-ups campaign: per-comb modulation phases).

**Technique:** Schroeder / Moorer topology: parallel comb filters (which create
pitched resonances) summed and fed through a series allpass cascade (which
diffuses the echoes into a smoother tail). Computationally cheap; historically
significant; character-heavy.

**As-built topology (differs from spec):**
- **4 parallel combs** (spec proposed 5), lengths `kCombLengths` (`ReverbDiffusion.cpp`)
  `[1687, 1601, 2053, 2251]` at 44100 Hz, scaled by `size` and sample rate,
  fed the mono input `(L + R) / 2` (no pre-delay). Comb outputs are summed
  and scaled by 0.25.
- **2 series allpasses** (spec proposed 3), lengths
  `kAllpassLengths` (`ReverbDiffusion.cpp`) `[389, 307]`, scaled the same way,
  gain `diffusion * 0.6`.
- 1 decorrelation allpass (length 241 at 44100 Hz, scaled by `size`, same
  gain), applied to a side signal derived from the comb-pair difference.

**Comb loop:** each comb's delayed sample goes through a one-pole damping LP,
`state = c * state + (1 - c) * delayed` with `c = 0.1 + damping * 0.7`, and
is written back as `input + state * combGain`, with
```
combGains[i] = exp(-6.908 * combDelayS / decayS)
```
**RT-safety:** `combGains` is an instance field; no per-block allocation.

**Stereo (mono-compatible mid/side):**
The 4 combs are split into two pairs (0+2 vs 1+3). Their sum is the mono wet
base; their cross-pair difference is a decorrelation source. The decorrelation
allpass (prime 241, distinct from the diffusion allpasses) adds independent
phase to the side signal.
```
wetMonoL = (apSig + side * 0.6) * makeup
wetMonoR = (apSig - side * 0.6) * makeup
```
`(L+R)/2 == apSig * makeup` -- perfectly mono-compatible.

**Wet makeup:** `x1.8`. Audit measured Diffusion wet -10 dB vs FDN -4.8 dB
(the 0.25 normalization + two allpass stages lose ~5 dB). The x1.8 makeup
brings wet-only RMS within +-3 dB of FDN/Plate on a noise probe.

**NaN flush:** per-block check on `combStates[0]`; clears all combs, allpasses,
decorrelation buffer, and HP/LP states if non-finite.

**Parameters (8, as exposed in `FXPanel`; Default is what the app sends, from `TrackFXUIState`, not the engine's fallback):**

| Key            | Range      | Default | Description                                      |
|----------------|------------|---------|--------------------------------------------------|
| `rv_size`      | 0.2--2.0   | 1.0     | Scale all delay lengths                          |
| `rv_decay`     | 0.3--8.0   | 2.5     | RT60 in seconds (honest: combGains from formula) |
| `rv_diffusion` | 0--1       | 0.65    | Allpass gain = value * 0.6 (both diffusion stages and the decorrelation allpass) |
| `rv_damping`   | 0--1       | 0.4     | Loss-filter depth per comb pass (0=bright, 1=dark) |
| `rv_mod`       | 0--1       | 0.2     | Comb read modulation depth, up to +-4 samples at 1 (0.3 Hz, per-comb staggered phases) |
| `rv_low_cut`   | 20--500    | 80.0    | Highpass on output (Hz)                          |
| `rv_high_cut`  | 1000--20000 | 8000  | Lowpass on output (Hz)                           |
| `rv_mix`       | 0--1       | 0.3     | Dry/wet mix                                      |

**Per-comb modulation phases (shipped 2026-06-17):** each of the 4 parallel combs
has its own phase accumulator, staggered by fixed 0.25-cycle (90 degree) offsets:

```
modPhases = [0.0, 0.25, 0.5, 0.75]   // initial values, reset()-restored
// Per sample, per comb c:
modPhases[c] += modRate / sr
if modPhases[c] >= 1 { modPhases[c] -= 1 }
modOffset = Int(sin(2 * pi * modPhases[c]) * modDepth)   // modDepth = mod * 4
```

All four combs use the same `modRate` (0.3 Hz), so this is a fixed 90-degree
stagger -- NOT incommensurate rates. Fixed stagger is the stronger guarantee:
the combs are always exactly 1/4 cycle apart and never realign. With the old
single shared offset all four combs moved identically, concentrating spectral
modulation energy at one phase; the staggered scheme spreads it evenly, improving
tail decorrelation per unit MOD depth and reducing periodic beating at high MOD.
The 4 phase accumulators are stored as `modPhases: [Float]` and restored to
their initial offsets in `reset()`.

**Unimplemented spec proposals:** `predelay_ms`, `n_combs` selection, early
reflections (`n_early`, `early_decay`, `early_spread`).

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `rvMix`, `rvDecay`, `rvDamping`, `rvDiffusion`, `rvMod`, `rvLowCut`, `rvHighCut` |
| Line length (glides) | `rvSize` |
| Stepped | none |

Line-length targets glide with the same slew as the delays (0.5 samples per sample, -1 octave to +7 semitones), so a size sweep is a pitch smear rather than clicks. A hand turn glides the same way; only a fresh start (first block, reset, sample-rate change, Play / a load through the snap epoch) snaps the lengths (DELAY_EFFECTS.md, "Knob turns glide"). Wet/dry MIX ramps per sample through `Ramp`. The comb feedback gains (`combGains`) are ramped per sample across the block. SIZE sweeps can surge the level by about +10-13 dB while modulated; this is resonance, not clicks.

---

### 3. Plate Reverb -- Dattorro Tank (type 5)

> As-built sync: 2026-06-13 (Tasks 1 + 6: DAMP polarity fix, tank capacity,
> T60 from true loop period).

**Technique:** Dattorro-style plate: 4-stage input diffusion allpass cascade
feeding two cross-coupled tank loops. This is a 2-arm tank (L/R), NOT the
spec's proposed 8-line FDN with Householder mixing. The Dattorro topology
produces the characteristic plate brightness and smooth, dense tail.

**Signal chain:**
1. 4-stage input diffusion on the mono input (allpass cascade, gain
   `diffusion * 0.625`; lengths `plateAllpassLengths[0...3]` = 142, 107, 379,
   277 at 44100 Hz, scaled by `size` and sample rate).
2. Two cross-coupled tank loops (L and R):
   - `tankInL = sig + prevTankR * tankFb` (and R from `prevTankL`).
   - Tank delay (4000 samples at 44100 Hz, scaled) read at
     `scaledTankLength + modOffset` for L and `- modOffset` for R (clamped to
     `[1, capacity-1]`). The modulation is a 0.8 Hz sine of up to +-8 samples
     at MOD 1.
   - One-pole damping LP on tank output (smoothing form: `c*state + (1-c)*x`).
   - Tank allpass for extra diffusion (lengths `plateAllpassLengths[6]` = 1800
     for L and `[7]` = 2656 for R, same gain).
   - `prevTankL = afterApL` (cross-coupling state).
3. Multi-tap output: `wetL = afterApL + tankR.read(1/3 offset) * 0.5` (R
   mirrored).
4. One-pole highpass (LOW CUT; there is no HIGH CUT knob).
5. Dry/wet mix.

**DAMP polarity fix:** the old code used `dampL += c*(x - dampL)` (one-pole
pass coefficient where larger c = brighter). The label says 0=bright, 100=dark,
so the coefficient must DECREASE as damping rises. The fixed form:
```
dampCoeff = 0.05 + damping * 0.7   -- higher damping = MORE smoothing = darker
dampL = dampCoeff * dampL + (1 - dampCoeff) * tankDelayedL
```
Audit: old code gave HF index 0.053 at damp=0 (dark) and 0.853 at damp=1
(bright) -- completely backwards. Fixed direction confirmed by test
`plateDampDirection`.

**T60 from true loop period:** the feedback loop traverses tank delay +
tank allpass per arm. The loop period is the mean across L/R:
```
loopPeriod = (scaledTankLength + scaledTankApL + scaledTankLength + scaledTankApR) * 0.5
tankFb = exp(-6.908 * loopPeriodS / decayS)
```
The old code used only `scaledTankLength`, overcounting loop gain and producing
T60 ~1.7x the label (label 2 s -> 3.37 s). Fixed direction confirmed by
`plateT60Honest`.

**Tank capacity fix:** old capacity was 6008 samples (at 44100 Hz), which was
less than the 8000 needed for SIZE 2. SIZE > 1.5 was a placebo and MOD could
wrap to a 7-sample tap (tail RMS halved). New capacity:
`Int(4000 * 2.0 * sr / 44100) + 8 + 8` (the second 8 is the maximum MOD
excursion). Confirmed by `plateSizeTwoWorks`.

**Parameters (7, as exposed in `FXPanel`; Default is what the app sends, from `TrackFXUIState`, not the engine's fallback):**

| Key            | Range     | Default | Description                                      |
|----------------|-----------|---------|--------------------------------------------------|
| `rv_size`      | 0.3--2.0  | 1.0     | Physical plate scale (scales all delay lengths)  |
| `rv_decay`     | 0.3--10.0 | 2.5     | RT60 (seconds); from true loop period            |
| `rv_damping`   | 0--1      | 0.4     | HF damping: 0=bright, 1=dark (FIXED direction)  |
| `rv_diffusion` | 0--1      | 0.65    | Allpass gain = value * 0.625 (input and tank)    |
| `rv_mod`       | 0--1      | 0.2     | Tank modulation depth, up to +-8 samples at 0.8 Hz (suppresses metallic res.) |
| `rv_low_cut`   | 20--500   | 80.0    | Highpass on output (Hz)                          |
| `rv_mix`       | 0--1      | 0.3     | Dry/wet mix                                      |

**Implementation notes:**
- Not an 8-line FDN (the spec proposed Householder mixing); this is a 2-arm
  Dattorro tank. `kInputLengths` (`ReverbPlate.cpp`) gives the lengths of the 4 input
  allpasses, `kTankApLLength` / `kTankApRLength` those of the 2 tank allpasses
  (indices 0--3 and 6--7 of the former Swift `ReverbPrimes.plateAllpassLengths`).
- NaN flush: per-block check on `prevTankL`; clears all tank and input states.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `rvMix`, `rvDecay`, `rvDamping`, `rvDiffusion`, `rvMod`, `rvLowCut` |
| Line length (glides) | `rvSize` |
| Stepped | none |

Line-length targets glide with the same slew as the delays (0.5 samples per sample, -1 octave to +7 semitones), so a size sweep is a pitch smear rather than clicks. A hand turn glides the same way; only a fresh start (first block, reset, sample-rate change, Play / a load through the snap epoch) snaps the lengths (DELAY_EFFECTS.md, "Knob turns glide"). Wet/dry MIX ramps per sample through `Ramp`. Tank feedback (`tankFb`) is ramped per sample across the block. SIZE sweeps can surge the level by about +10-13 dB while modulated; this is resonance, not clicks.

---

### 4. Spring Reverb -- Allpass Dispersion Chain (type 2)

> As-built sync: 2026-06-13 (Task 7: TONE routed, DAMP polarity fixed, DECAY
> calibrated, BOUNCE energy-preserving).

**Technique:** Three parallel allpass-ladder springs (4 allpass stages each)
with cross-feedback. The allpass chain approximates the spring's dispersive
propagation curve (frequency-dependent group delay). TENS(ion) controls the
allpass stage lengths.

**Signal chain:**
1. Soft saturation on input, `tanh(monoIn * drive) * makeup(drive)` with
   `makeup(d) = tanh(0.25 * 1.2) / tanh(0.25 * d)`. The makeup is
   peak-normalised at a -12 dBFS input (0.25) and referenced to the default DRIVE
   1.2 (`makeup(1.2)` is exactly 1, so default renders are bit-identical).
   Measured on a 220 Hz sine at 0.25 amplitude, RMS across DRIVE 0.5 / 1 / 1.2 /
   2 / 3: spread 0.34 dB (was 14.5 dB). Hotter inputs at low DRIVE come out up to
   about 1 dB louder (the calibration point). Under DRIVE modulation the drive and
   the makeup ramp together per sample (`driveRamp`, `makeupRamp`), so they never
   disagree within a block. This overturns the earlier "no /drive post-divide" rule
   (d8615e5): DRIVE now shapes character, not level.
2. One-pole input highpass (first-difference high-pass, pole 0.98, -3 dB about 140 Hz at 44.1 kHz: spring drivers carry little bass).
3. Per spring: allpass ladder (4 stages, g = 0.7). Loop:
   `sig_j+1 = delayed_j - sig_j * 0.7; write(sig_j + sig_j+1 * 0.7)`.
4. Per-spring one-pole damping LP: `lpState += dampCoeff * (sig - lpState)`.
5. Cross-feedback (BOUNCE energy-preserving rotation).
6. TONE tilt on per-channel output.
7. Dry/wet mix.

**BOUNCE (energy-preserving Rodrigues rotation):**
The 3-spring state vector is rotated about the (1,1,1) axis by angle
`theta = bounce * (2*pi/3)`. Rodrigues' rotation about the symmetric axis is
an orthogonal circulant -- ALL eigenvalues have unit modulus, so every mode
decays only via `feedback`, making tail length bounce-invariant.

The old circulant mix `[next*b + self*(1-b)]` had two eigenvalues with modulus
as low as 0.5 at b=0.5 -- those modes decayed 2x faster, cutting the tail
~17 dB at 2 s (audit 2026-06-12). Confirmed by `bouncePreservesEnergy`.

**DAMP polarity fix:** old form `0.05 + damping*0.5` was inverted (audit:
tilt -10.9 dB at damp=0 to +5.9 dB at damp=1). Fixed to:
```
dampCoeff = 0.55 - damping * 0.5
```
`lpState += dampCoeff * (sig - lpState)` -- a one-pole LP where larger
coefficient passes more HF (brighter). So damp=0 -> coefficient=0.55 (passable);
damp=1 -> coefficient=0.05 (very dark). Confirmed by `springDampDirection`.

**DECAY calibration:** the group delay of each allpass stage at DC is
`L*(1+g)/(1-g)` = L*5.67. Full correction over-corrects for HF; a partial
factor `groupDelayFactor = 1 + (5.67 - 1) * 0.075`, about 1.35, is applied to
the chain's mean length (the mean over the three springs of each spring's
summed stage lengths, times the tension scale) when computing the feedback
coefficient `exp(-6.908 * avgChainLength / (decayS * sr))`. Probe basis: label 2.0 s, default damp 0.3
-> measured ~2.0 s at 400 Hz. Confirmed by `springT60Honest`.

**TONE routing (was dead):** previously TONE was computed but the result
discarded. Now it tilts the output between dark (lowpass) and bright (highpass
complement) per channel:
```
toneStateL += toneCoeff * (rawL - toneStateL)
wetL = toneStateL * (1 - tone) + (rawL - toneStateL) * tone * 2
```
`toneCoeff` is a one-pole coefficient at frequency `500 + tone * 6000 Hz`.
Confirmed by `toneIsAudible`.

**NaN flush:** per-block check on `springState[0]`; clears all spring buffers
and LP/HP/tone states if non-finite.

**Parameters (7, as exposed in `FXPanel`; Default is what the app sends, from `TrackFXUIState`, not the engine's fallback):**

| Key          | Range     | Default | Description                                         |
|--------------|-----------|---------|-----------------------------------------------------|
| `rv_tension` | 0--1      | 0.5     | TENS: allpass stage length scale `0.5 + tension * 1.5` (0 = shortest, brightest boing; 1 = 2x longer, lower) |
| `rv_decay`   | 0.5--8.0  | 2.5     | RT60 in seconds (calibrated via group-delay factor) |
| `rv_bounce`  | 0--1      | 0.3     | Cross-spring coupling (Rodrigues rotation angle)    |
| `rv_tone`    | 0--1      | 0.55    | Output tilt: 0=dark, 1=bright (now routed)          |
| `rv_damping` | 0--1      | 0.4     | HF damping: 0=bright, 1=dark (FIXED direction)      |
| `rv_drive`   | 0.5--3    | 1.2     | Input saturation drive                              |
| `rv_mix`     | 0--1      | 0.3     | Dry/wet mix                                         |

**Implementation notes:**
- 3 springs, each with 4 `CircBuf` allpass stages. Allpass lengths from
  `kSpringLengths` (`ReverbSpring.cpp`), scaled by `tensionScale * sr/44100`.
- `springLengths` are preallocated (2D array) and hoisted from per-sample
  `Int()` conversion to a per-block update guarded by a tension or
  sample-rate change.
- Stereo: L = avg(spring0, spring1), R = avg(spring1, spring2). Spring 1 is
  intentionally shared (real three-spring tanks have mechanical cross-coupling).

**Unimplemented spec proposals:** `predelay_ms`, `resonant_freq` / `resonance_amt`
comb-filter spring resonance, `dual_spring` toggle, `wobble_rate` / `wobble_depth`
LFO modulation of spring length.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `rvMix`, `rvDecay`, `rvDamping`, `rvBounce`, `rvDrive`, `rvTone` |
| Line length (glides) | `rvTension` |
| Stepped | none |

Line-length targets glide with the same slew as the delays (0.5 samples per sample, -1 octave to +7 semitones), so a size sweep is a pitch smear rather than clicks. A hand turn glides the same way; only a fresh start (first block, reset, sample-rate change, Play / a load through the snap epoch) snaps the lengths (DELAY_EFFECTS.md, "Knob turns glide"). Wet/dry MIX ramps per sample through `Ramp`. Because the 4 dispersion stages are in series, tension slews per stage at `maxStepPerSample / 4`. Main feedback and tone are ramped per sample across the block. TENSION sweeps can surge the level by about +10-13 dB while modulated; this is resonance, not clicks.

---

### 5. Modal Reverb -- Resonator Bank (type 6)

> As-built sync: 2026-06-13 (Task 7: T60 fix, DAMP tilt, per-mode normalization,
> DRIVE to output, INHRM as deterministic quadratic stretch).

**Technique:** Bank of damped-sinusoidal resonators (second-order bandpass
biquads), each modeling one acoustic mode. Input excites all modes in parallel;
output is their sum. No feedback stability concerns; modes are decoupled.

**Per-mode biquad parameters:**
```
stretch = 1.0 + inharm * 0.02 * (idx^2)  -- quadratic frequency stretch
freq_k  = tone * modeRatio[k] * stretch  (clamped to sr*0.45)
decayPerMode = decayS / (k+1)           -- higher modes decay faster

// T60 from true biquad pole: T60 = ln(1000) * Q / (pi * f) => Q = pi * f * T60 / 6.908
Q_k = max(pi * freq_k * decayPerMode / 6.908, 0.5)
bw_k = freq_k / Q_k
```
The old formula `Q = pi * f * T60` omitted the ln(1000) = 6.908 divisor,
making the decay **6.9x too long** (label 2 s -> measured 13.08 s). Confirmed
by `modalT60Honest`.

**Per-mode gain (modeGain[k]):**
Four factors multiplied:
1. **Impulse normalization:** a unit-gain bandpass has peak impulse response
   ~`alpha = sin(w0) / (2Q)`. Normalizing by `1/alpha` (capped at 80) makes
   the ring-out level decay-invariant and audible on percussion. Before this
   fix: unit impulse -> wet -43 dB (inaudible on drums); sustained sine hit
   +13.9 dB (57 dB program swing). Confirmed by `audibleOnImpulse`.
2. **DAMP tilt:** `pow(1 - damping*0.85, idx)`. Mode 0 unaffected; higher
   modes attenuated progressively as damping rises (frequency-dependent rolloff,
   not a flat trim). Confirmed by `dampTiltsSpectrum`.
3. **Count normalization:** `1/sqrt(modeCount)` so adding modes does not raise
   the level.
4. Scaler 0.9 for headroom balance.

**INHRM (deterministic quadratic stretch):** the `stretch` factor above is NOT
random jitter per grain -- it is a deterministic quadratic function of mode
index. This means INHRM produces a reproducible inharmonicity pattern, not a
stochastic spread. The old "jitter" wording in the UI tooltip was misleading.

**DRIVE at output (per label):** the old code placed drive at the input via
`tanh(x*drive)/drive`, which attenuated -1.77 dB and contradicted the "output"
label. Now:
```
driveNorm = tanh(drive)
wet = tanh(wet * drive) / driveNorm   -- full scale stays full scale; small signals gain drive/tanh(drive)
```
Confirmed by `driveIsCharacterNotVolume`.

**Transparent output limiter:** after drive saturation, a soft knee at ~0.92
(`tanh(wet * 1.087) * 0.92`) prevents a sustained tone parked on a resonance
from pinning the +-1 rail (Q buildup), while transient ring-outs pass
linearly. This allows the impulse normalization to be set aggressively.

**Presets:**

| Preset | Name   | Mode ratios                           | Note                       |
|--------|--------|---------------------------------------|----------------------------|
| 0      | Bell   | [1.0, 2.76, 5.40, 8.93, 13.34, 18.64] | Tubular bell               |
| 1      | Bar    | [0.5, 1.38, 2.70, 4.47, 6.67, 9.32]  | Bar == Bell/2 (transposed octave down) |
| 2      | Plate  | [1.0, 1.41, 1.73, 2.08, 2.45, 2.88]  | Bessel-like                |
| 3      | Cymbal | 12 inharmonic ratios from 1.0 to 4.77 | Max mode count (12)        |
| 4      | Custom | [1.0, 2.0, 3.0, 4.0, 5.0, 6.0]       | Harmonic series            |

Note: **Bar preset == Bell transposed an octave down** (all ratios halved).
They will sound different pitched to different `rv_tone` values but have
identical interval structure.

**State-preserving coefficient update:** `rebuildBank` uses
`filtersL[k].updateCoefficients(from:)` for existing active modes so the
ringing tail survives a live knob drag. Only newly-activated slots are replaced.
Confirmed by `modalParamDragKeepsTail`.

**RT-safety:** Fixed-capacity bank of 12 `BiquadFilter` instances preallocated
in `init`. Mode-count changes zero only newly-deactivated slots. No allocation
in `process`.

**NaN flush:** per-block check on `nanProbe` (last wet output); resets all
active filter states if non-finite.

**Parameters (7, as exposed in `FXPanel`; Default is what the app sends, from `TrackFXUIState`, not the engine's fallback):**

| Key         | Range      | Default | Description                                         |
|-------------|------------|---------|-----------------------------------------------------|
| `rv_decay`  | 0.3--10.0  | 2.5     | RT60 in seconds (honest: ln(1000) divisor fixed)    |
| `rv_damping`| 0--1       | 0.4     | Per-mode amplitude tilt (0=flat, 1=dark high-mode rolloff) |
| `rv_tone`   | 20--4000   | 200.0   | Fundamental Hz (ratio 1; Bar's lowest mode is tone/2) |
| `rv_modes`  | 0--4       | 0       | Preset: Bell/Bar/Plate/Cymbal/Custom (integer)      |
| `rv_inharm` | 0--1       | 0.3     | Inharmonicity: deterministic quadratic frequency stretch |
| `rv_drive`  | 0.5--3     | 1.2     | Output tanh / tanh(drive): full scale kept, quiet rings lifted drive/tanh(drive) |
| `rv_mix`    | 0--1       | 0.3     | Dry/wet mix                                         |

**Unimplemented spec proposals:** `preset 0` Schroeder room-mode distribution,
`preset 1` hall mode distribution, `n_modes` variable count (currently fixed
per preset), `decay_spread`, `freq_jitter`, `diffusion` output allpass,
`low_cut` / `high_cut` output filters.

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `rvMix`, `rvDecay`, `rvDamping`, `rvTone`, `rvInharm`, `rvDrive` |
| Line length (glides) | none |
| Stepped | none |

Wet/dry MIX ramps per sample through `Ramp`. Under TONE, INHRM, DECAY or DAMP modulation (and for one block after it stops) the resonator bank is rebuilt in 32-sample chunks along a linear ramp from the previous block's values, landing exactly on the new ones at block end; a preset change rebuilds at once. DRIVE ramps per sample. Modal TONE has its own UI field, `TrackFXUIState.rvModalTone` (default 200 Hz, 20...4000); Spring keeps the 0...1 `rvTone`. Files saved before the split migrate on load so saved Modal sounds play unchanged.

---

### 6. Granular Reverb -- Grain Cloud with Real Feedback (type 4)

> As-built sync: 2026-06-13 (Task 7: PITCH fix, real DECAY feedback, per-grain
> shimmer, continuous SPRD, DENS normalization, LCG high-bits, deactivate
> clamped grains).

**Technique:** Input signal is continuously recorded into a circular buffer.
A grain scheduler triggers short Hann-windowed grains read back from random
positions in the buffer, creating a washy, pitched or unpitched reverb cloud.
Feedback (DECAY) recirculates the grain cloud into the input buffer, extending
the tail.

**Signal chain:**
1. Write `dry + fbInject` into circular input buffer (L and R separate).
   `fbInject` carries the HP-filtered grain-cloud output from the previous
   sample.
2. Grain scheduler: every `spawnInterval` samples, activate a free grain slot
   (slot 0 is overwritten when all 16 are busy) with a random offset in
   `[0, maxOffset]`, `maxOffset = SIZE seconds` (capped to the buffer), and
   an equal-power pan `0.5 + (rand - 0.5) * spread`.
3. Per active grain: read from buffer at `readPos` (linear interpolation),
   multiply by Hann window (`0.5 - 0.5 * cos(2*pi*phase)`) and the grain's
   pan gain.
4. Sum grain outputs; apply DENS normalization `1/sqrt(grainsActive)`.
5. Feedback path: `fb = wetL * decayFb`, one-pole HP to block DC, stash as
   `fbInject` for next sample.
6. Output: `dry * (1-mix) + wet * mix`.

**PITCH fix (was octave-up bug):** the old code used `offset -= ratio` per
sample. At ratio=1 the offset decreased by 1 per sample, matching the write
head advance -- but that is octave up (read head moves toward the present at
twice normal rate). The fix: `offset -= (ratio - 1)`. At PITCH 0, `ratio=1`,
`offset -= 0` so the grain tracks the write head (unison). At PITCH -12,
`ratio=0.5`, `offset += 0.5` per sample (read head lags write head = pitch
down). Confirmed by `pitchZeroIsUnison` and `pitchDownWorks`.

**Real DECAY feedback:** the old code used DECAY as a static output trim
(tail shape identical at DECAY 0.5 vs 10 s). Now DECAY maps to a feedback
gain and is injected into the input buffer:
```
fb = min(0.85, 0.2 + 0.65 * (decayS - 0.5) / 9.5)
fbInject = hp_filter(wet * fb)
bufferL.write(dry + fbInjectL)
```
The HP filter (one-pole first-difference, ~20 Hz) prevents DC buildup in the
feedback loop. Confirmed by `decayExtendsTail`.

**Per-grain pitch shimmer:** each grain gets its own pitch ratio:
```
jitter = (nextRand() - 0.5) * 2   -- zero-centered in [-1, 1]
grainRatio = basePitchRatio * pow(2, semis * jitter * 0.04 / 12)
```
This spreads the cloud around the base pitch without a fixed interval per grain.

**SPRD (continuous scatter):**
```
offsetL = nextRand() * maxOffset
scatter = spread * (nextRand() - 0.5) * maxOffset
offsetR = clamp(offsetL + scatter, 1, maxOffset)
```
At spread=0, L and R share the same tap (mono). At spread=1, maximum stereo
scatter. The old code used a binary all-or-nothing switch.
Confirmed by `spreadIsContinuous`.

**DENS normalization:** `densityNorm = 1/sqrt(grainsActive)` where
`grainsActive = 1 + density * 7`. This keeps output amplitude roughly constant
across DENS settings (was +8.7 dB unnormalized at max DENS).
Confirmed by `densityLevelNormalized`.

**LCG high bits:** the inline LCG uses `rng >> 8` (bits 8--31). The low bits
of a linear congruential generator have a very short period; high bits give a
far better-distributed sequence.

**Deactivate clamped grains:** grains are retired when `phase >= 1` OR
`readPosL < 1` OR `readPosR < 1`. The old code let offset-clamped grains freeze
at the write head (3.8% of grains at typical settings), causing a dry-signal
leak.

**Hann window:** `0.5 - 0.5 * cos(2*pi*phase)` (standard Hann; normalized to
peak 1.0 at phase=0.5).

**NaN flush:** checked at the end of each block on `fbInjectL` / `fbInjectR`;
clears the buffers and feedback high-pass and deactivates all grains if
non-finite.

**Parameters (7, as exposed in `FXPanel`; Default is what the app sends, from `TrackFXUIState`, not the engine's fallback):**

| Key          | Range      | Default | Description                                         |
|--------------|------------|---------|-----------------------------------------------------|
| `rv_size`    | 0.1--4.0   | 1.0     | Grain read window (seconds; `maxOffset` scale)      |
| `rv_density` | 0--1       | 0.6     | Grain density (0--1 maps to 1--8 concurrent grains) |
| `rv_grain`   | 20--500    | 120.0   | Grain duration (ms)                                 |
| `rv_decay`   | 0.5--10    | 2.5     | Feedback tail length (seconds; maps to fb gain < 0.85) |
| `rv_pitch`   | -12--12    | 0       | Base pitch shift (semitones; 0=unison, FIXED)       |
| `rv_spread`  | 0--1       | 0.7     | L/R stereo scatter (0=mono, 1=max scatter)          |
| `rv_mix`     | 0--1       | 0.3     | Dry/wet mix                                         |

**Implementation notes:**
- 16-voice grain pool, preallocated in `init`. Grain struct: `active`, `readPosL`,
  `readPosR`, `phase`, `length`, `pitchRatio`, `panL`, `panR`.
- Circular input buffers: 2 x 10 s at 44100 Hz.
- `spawnInterval = max(32, grainSamples / grainsActive)` controls grain spawn
  rate (periodic, not Poisson -- simpler and sufficient for the drum-machine
  use case).

**Unimplemented spec proposals:** Poisson grain scheduling (exact stochastic
rate); `freeze` mode (stop writing to input buffer; current loop continues
indefinitely); `size_jitter` (random per-grain duration variation).

#### LFO modulation

Targets (`ModTarget`, bound from the LFO window or by clicking the knob in assign mode):

| Behaviour | Targets |
|---|---|
| Continuous | `rvMix`, `rvDecay`, `rvSize` (grain spawn range), `rvDensity`, `rvGrain`, `rvSpread` |
| Line length (glides) | none |
| Stepped | `rvPitch` |

Grains in flight keep their own state, so no slew is needed. Density and feedback are ramped per sample across the block; wet/dry MIX ramps per sample through `Ramp`.

---

## Shared Architecture Notes

Each track's reverb hands its configuration to the audio thread through a
`TripleBuffer<TrackReverb.Config>` (`Sources/GroovyBox/Sequencer/TripleBuffer.swift`),
like the delay: the UI thread builds the C++ unit (`ReverbUnit`, on a type
change) and the params struct and publishes them as one value; once per
block, right before `gdsp_fx_process_tracks`, the audio thread adopts the
newest config for every lane (`TrackReverb.acquire` ->
`gdsp_fx_adopt_reverb`, which applies the params, `gdsp_reverb_update`),
the lane hands over the LFO row (`gdsp_reverb_modulate`) and renders the
adopted unit in place. Old units are freed on the UI thread, when the
writer overwrites a slot. `reset()` adopts while no thread renders. No
reverb allocates, locks or frees on the audio thread, type-switch flurries
included; `AudioThreadSafetyTests` and each type's `UnitDoesNotAllocate`
case check this.

**Exact ramps (post-migration clean-up B).** Every per-sample ramp of the
reverbs (MIX in all six, the FDN and Diffusion line gains, Plate's tank
feedback, Spring's feedback, tone, tone coefficient, drive and makeup,
Modal's drive,
Granular's density and feedback) is one shared `Ramp` (`DelayCore.h`):
sample `i` (1-based) of an `n`-frame block is `start + i * ((target -
start) / n)` and exactly the target from `n` on (`rampAt`). Nothing
accumulates, so a ramp lands on its target bit for bit and holds it
however often it is called; after a snap or a land `next()` returns the
value left there. Before, each sample added the step to the last one, which
drifted off the line by rounding (the FDN and Diffusion gains kept their
own accumulator, stepped by `* (1 / n)`). The change is at most -62 dB on
any stored render (`ExactRampTests`; measured in
`docs/plans/2026-12-13-post-migration-cleanup-b-plan.md`, As built).

**Sample-rate change (A14, v0.9 clean-ups).** A change of the `sampleRate`
passed to `process` counts as a fresh start in FDN, Diffusion, Plate and
Spring: the line lengths are recomputed for the new rate, and the
line-length slews and gain ramps snap to their new targets instead of
gliding from lengths computed for the old rate. Plate recomputes its tank
lengths and resets its tank-feedback ramp (before A14 it kept the old
lengths). Spring already snapped. Granular has no length slews and derives
its sample counts from the rate every block. Modal does not rebuild its
resonator bank on a rate change alone (its cache keys are preset, TONE,
INHRM, DECAY and DAMP). The app runs at a fixed 44.1 kHz today, so this
guards hosts and future rates. A C++ unit renders at the rate it was created
for (the lane never changes it), so the Swift test of this
(`sampleRateChangeSnaps`) was deleted with the Swift reverbs.

For dry/wet calibration, reverb engines are matched against FDN (the reference):
wet-only RMS within +-3 dB of FDN/Plate on a broadband noise probe, verified
by `wetLevelsMatched` in `ReverbCalibrationTests`.

### Bypass send gate

Each track lane's reverb stage has its own input send gate (the C++ `gdsp::SendGate`, `Sources/GroovyDSP/SendGate.cpp`, set with `gdsp_fx_reverb_set_send`; ported from the former Swift `FXSendGate`) that FX bypass uses to stop new sound reaching the effect while its tail rings out. With gain g ramping between 1 (open) and 0 (closed), the processor outputs `E(g * x) + (1 - g) * x`, where E is the effect. Every reverb here mixes as `dry * (1 - mix) + wet * mix`, which is linear in the dry input. A settled closed send feeds the effect zeros, so the output is `E(0) + x`: the dry signal passes at unity whatever the effect does to it, and the wet tail E(0) keeps ringing. Linearity only keeps the 5 ms crossfade a straight level change between the unbypassed dry level and unity, and keeps the open path identical to an ungated effect; with silent input the gated and ungated outputs are bit-identical. The ramp is linear over 5 ms (221 samples at 44.1 kHz), computed per sample as `start + i * step` with explicit clamps, and the dry add-back as `dry * (g * -1 + 1) + out`: both are plain loops in the C++ gate (`Sources/GroovyDSP/SendGate.cpp`; no `vDSP_vramp`, `vDSP_vclip`, `vDSP_vsmsa` or `vDSP_vma`, whose internal operation order portable C++ cannot match), pinned by golden values (`FXSendGatePortableRampTests`) and the `sendgate` fixtures. That swap, made in FX to C++ item 2 for the delays, changed the reverbs' sound too, through the then-shared Swift gate: Modal by -96.3 dB peak on a bypass close / open (the largest of the swap), every other reverb by at most -141 dB (figures in `docs/plans/2026-12-10-fx-to-cpp-2-plan.md`, "As built: portable send gate"). Since FX to C++ item 3 the C++ gate gates the reverbs too, behind the delay's gate in the same lane (one shared gated-run helper, DELAY_EFFECTS.md), with the chunk rule of the former Swift `ReverbProcessor.process`: an oversize call whose send is not open and settled is gated per chunk, else the unit runs in one call. An open, settled send does no work. Bypass never calls `updateType(0)` or `reset()`, which would cut the tail; `reset()` and the transport start snap the send to its target. A whole-file export call larger than the scratch (`GDSP_MAX_FRAMES`) is gated in chunks. **A new effect should keep the dry path linear** (no nonlinear processing of the dry signal before the mix), so the ramp stays a straight level change; fix the effect's mix line, not the test.
