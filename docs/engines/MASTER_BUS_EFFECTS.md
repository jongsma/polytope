# Master Bus Effects -- Swift Implementation Spec

> **As-built sync: 2026-06-17.** The original document described the implementation
> proposals. This version reflects as-shipped code including the 2026-06-14 FX
> follow-ups campaign: tape LCG noise (Task 3), tape program-level makeup (Task 5),
> valve 4x oversampling + dry-delay compensation (Task 6), and chain-wide reset()
> on un-bypass (Task 7). Changes are noted inline under each effect.

Reference document for implementing analog emulation effects on the master bus in Swift.
Companion to `DELAY_EFFECTS.md` and `REVERB_EFFECTS.md`. All effects follow the same
interface pattern, adapted to the project's `Float`-based DSP pipeline:

```swift
protocol MasterBusEffect {
    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int)
    func updateParams(_ params: [String: Double])
    mutating func reset()   // called on un-bypass to clear all stateful fields
    var name: String { get }
    var bypass: Bool { get set }
    var bypassParamKey: String? { get }
}
```

Input is a mono `[Float]` signal array (normalised to [-1, 1]). Output is the
processed signal at the same length.

Existing DSP primitives (real Swift names from `DSP/`):
- `BiquadFilter.lowpass/highpass/bandpass(cutoff:sampleRate:q:)` — struct, `processSample(_:)`
- `BiquadFilter.processInPlace(_:count:)` — block processing; `updateCoefficients(from:)` swaps coefficients and keeps the state
- `asymmetricSaturation(_:drive:asymmetry:)` — in-place, `inout [Float]`
- `waveFold(_:drive:)` — in-place, `inout [Float]`
- `normalize(_:)` — in-place peak normalise
- `pinkNoise(into:count:)` — pink noise, unseeded; `pinkNoise(into:count:rng:)` / `pinkNoise(sampleCount:rng:)` — seeded with a `VoiceRng`
- `whiteNoise(into:count:rng:)` / `whiteNoise(sampleCount:rng:)` — seeded with a `VoiceRng`
- `expDecayEnvelope(into:count:decay:sampleRate:)` — exponential decay envelope

New primitives required are described in the final section.

All master bus effects are stateful processors. Implement as a **class** (not a struct)
with persistent state variables — the same pattern as delay and reverb effects.

Integer parameters (`chip_preset`, `speed_preset` etc.) are passed as `Double` and
cast with `Int(params["key"] ?? defaultValue)` — same convention throughout the project.

---

## Effects

### 1. Tape Machine -- Hysteresis, Saturation, Transport Artefacts

**Technique:** Models the full signal path of a reel-to-reel tape recorder (IEC/NAB
equalisation, record head, magnetic tape, playback head). The three phenomena that
give tape its character are physically distinct and must all be present:

**a) Magnetic hysteresis saturation**
The core nonlinearity. Tape does not saturate like `tanh` — the output depends on
both the current input *and* the previous magnetisation state. The simplified
Jiles-Atherton model captures this with one state variable `M` (magnetisation):

```
// Per sample:
H     = input * drive                     // applied field
dH    = H - H_prev
M_an  = langevin(H, a)                    // anhysteretic curve
delta = dH >= 0 ? 1.0 : -1.0             // direction of field change
denom = k * delta - alpha_jA * (M_an - M)
dM    = denom != 0 ? (M_an - M) / denom * dH : 0
M    += dM
output = M
H_prev = H

func langevin(_ x: Float, _ a: Float) -> Float {
    guard abs(x) > 1e-6 else { return 0 }
    let xa = x / a
    return 1/tanh(xa) - a/x          // coth(x/a) - a/x
}
```

Parameters: `a` (thermal shape, 0.1–2.0), `k` (coercivity / hysteresis width, 0.1–5.0),
`alpha_jA` (interdomain coupling, 0.0–0.05). At low `drive` and wide `a` the curve
is soft and barely audible; at high `drive` and narrow `a` it clips asymmetrically
with a distinctive warm compression on peaks. Crucially: attack and release saturate
*differently* — that is what makes it sound like tape rather than a waveshaper.

**b) Head bump**
The playback head gap spacing interacts with the NAB/IEC replay EQ curve to produce
a resonant low-midrange boost. Models as a peaking biquad filter (new primitive
`BiquadFilter.peak`). Centre frequency depends on tape speed:
- 7.5 ips → ~60 Hz
- 15 ips → ~120 Hz
- 30 ips → ~240 Hz

Q is typically 0.8–1.5. Gain is +2 to +5 dB at the bump centre. This is why
mixes on tape feel thicker in the low-mids without sounding EQ'd.

**c) Wow and flutter**
Tape transport irregularities cause slow pitch modulation (wow: 0.5–3 Hz, from reel
eccentricity) and faster pitch modulation (flutter: 8–15 Hz, from capstan irregularities).
Both are implemented as a time-varying delay: read position in a short circular
buffer is modulated by LFOs, causing the output to be read fractionally early or late.

**Depth knob calibration.** Both `wow_depth` and `flutter_depth` are peak
speed-deviation ratios (0.001 = 0.1%) -- the unit tape spec sheets quote. A delay
line modulated by A*sin(2*pi*f*t) deviates instantaneous pitch by A*2*pi*f/sr.
Inverting this, the delay amplitude for a given speed-deviation ratio `d` at
modulation rate `f` is:

```
delayAmplitude = d * sr / (2 * pi * f)
```

This calibration means the knob value directly equals the measured pitch deviation
regardless of tape speed or flutter rate.

**Per-IPS stability scaling.** Faster transports are mechanically more stable.
A stability multiplier is applied to both effective depths before the amplitude
conversion:

```
stabilityScales = [1.0, 0.7, 0.5]   // 7.5 / 15 / 30 IPS
effDepth = depth * stabilityScales[speed]
```

At 30 IPS the effective flutter depth is half that of 7.5 IPS for the same knob value.

**Multi-component flutter.** Real flutter is not a single sinusoid. The capstan,
pinch roller, and idler rotate at incommensurate speeds and each contributes a
rotational flutter component. Three components are summed with weights that keep the
total peak deviation at approximately `effFlutterDepth`:

| Component | Rate multiplier | Amplitude weight |
|-----------|----------------|-----------------|
| Capstan (f1) | 1.00 | 0.55 |
| Pinch roller (f2) | 1.83 | 0.28 |
| Idler (f3) | 2.71 | 0.17 |

Weights sum to 1.0; rates are incommensurate so the sum never repeats periodically.

**Scrape flutter (jitter).** The read head scrapes against the tape and generates
broadband "scrape flutter" -- random short-term pitch jitter. Modelled as lowpassed
white noise from an inline LCG (lock-free; system random may lock):

```
rngState = rngState &* 1664525 &+ 1013904223   // Knuth LCG
white = Float(Int32(bitPattern: rngState)) / Float(Int32.max)
jitterLP = jitterCoeff * jitterLP + (1 - jitterCoeff) * white
jitterCoeff = exp(-2 * pi * 45 / sr)            // ~45 Hz cutoff
jitterAmp = 0.2 * effFlutterDepth * sr / (2 * pi * 45)
```

**Transient-coupled flutter boost.** Flutter is more prominent on transients
in real machines (the tape momentarily slows under sudden load). A fast-attack,
slow-release envelope follower on the dry input drives a boost multiplier:

```
// Per sample (pre-write):
level = abs((dryL + dryR) * 0.5)
inputEnv = level > inputEnv
    ? envAttack * inputEnv + (1 - envAttack) * level   // attack: 2 ms
    : envRelease * inputEnv + (1 - envRelease) * level // release: 120 ms
transientBoost = 1 + min(1.0, 2 * inputEnv)
flutterMod = (flutterComponents + jitter) * transientBoost
```

At steady silence `transientBoost = 1.0` (no boost); on a loud drum hit it
ramps to 2.0 within a few milliseconds. This is the previously spec'd but
previously unimplemented flutter_transient coupling -- it is now baked in
unconditionally (no separate knob needed given the fixed-ballistic design).

**Complete wow + flutter modulation:**

```
// Hoisted per block:
wowAmp = effWowDepth * sr / (2 * pi * wowRate)
flAmp1 = 0.55 * effFlutterDepth * sr / (2 * pi * f1)
flAmp2 = 0.28 * effFlutterDepth * sr / (2 * pi * f2)   // f2 = f1 * 1.83
flAmp3 = 0.17 * effFlutterDepth * sr / (2 * pi * f3)   // f3 = f1 * 2.71

// Per sample:
wowMod    = sin(2 * pi * wowPhase) * wowAmp
flutterMod = (sin(2*pi*flutterPhase1)*flAmp1
            + sin(2*pi*flutterPhase2)*flAmp2
            + sin(2*pi*flutterPhase3)*flAmp3
            + jitterLP * jitterAmp) * transientBoost
readOffset = clamp(nominalDelay + wowMod + flutterMod, 1, bufCapacity-2)
output     = linearInterpolate(tapeBuffer, readOffset)
```

**Headroom budget.** `nominalDelay = 256` samples. Worst-case modulation at max
knobs and 30 IPS after stability scaling (effWowDepth = 0.02 * 0.5 = 0.01):
wow amplitude = 0.01 * 44100 / (2*pi*0.4) ≈ 176 samples; flutter + jitter add
~4 samples with transientBoost = 2. Total ~180 samples, within the 256-sample
budget. The min/max clamp in the code is a defensive guard only.

Use a circular buffer of ~500ms. Linear interpolation for fractional read position.

**d) Noise floor**
A low-level mix of pink noise, scaled by `noise_floor`. Real tape noise increases with
delay line length (more tape = more magnetic coating = more hiss). The pink noise
is generated by a 3-stage Voss-McCartney approximation whose white source is a
second inline LCG (`pinkRngState`, Knuth constants 1664525/1013904223, high bits
`>> 8`). This replaces the original `Float.random(in:)` calls, which routed through
`arc4random_buf` -- a potential lock on the render thread. The LCG is lock-free and
deterministic: two instances with the same initial seed produce bit-identical output,
which makes the noise floor unit-testable (`tapeNoiseIsDeterministic`). On un-bypass
(`reset()`), `pinkRngState` is re-seeded to its init value so the noise floor starts
from a known state rather than wherever it was when bypassed.

**Signal chain:**
1. Input highpass at `hp_freq` Hz (tape machines have no DC or subsonic response)
2. Hysteresis saturation (Jiles-Atherton model)
3. Head bump peaking EQ
4. Wow + flutter time modulation
5. Pink noise injection at `noise_floor` level
6. Output highpass (remove DC introduced by asymmetric saturation)
7. No clip stage in the tape itself; the master's final soft clip (`vvtanhf` at `Const.softClipCeiling`, `SequencerCallback.swift`) is the ceiling guard
8. Dry/wet mix

**Speed presets:**
| Preset | Speed | Head bump | Wow range | Flutter range | HF rolloff |
|--------|-------|-----------|-----------|---------------|------------|
| 0 | 7.5 ips | ~60 Hz | 0.5–2 Hz | 8–12 Hz | ~12 kHz |
| 1 | 15 ips | ~120 Hz | 0.3–1 Hz | 10–15 Hz | ~16 kHz |
| 2 | 30 ips | ~240 Hz | 0.2–0.5 Hz | 12–18 Hz | ~22 kHz |

**Parameters (14):**
| Parameter     | Range     | Default | Description                                        |
|---------------|-----------|---------|----------------------------------------------------|
| speed_preset  | 0–2       | 1       | Tape speed (0=7.5, 1=15, 2=30 ips; integer)        |
| drive         | 0.5–4.0   | 1.5     | Input level into hysteresis model                  |
| saturation_a  | 0.1–2.0   | 0.5     | JA thermal shape (wide = soft, narrow = hard)      |
| saturation_k  | 0.1–5.0   | 1.2     | JA coercivity (hysteresis width)                   |
| head_bump_gain| 0–8       | 3.0     | Head bump peak gain (dB)                           |
| head_bump_q   | 0.5–2.0   | 1.0     | Head bump filter Q                                 |
| wow_depth     | 0–0.02    | 0.003   | Wow modulation depth (fraction of sample period)   |
| flutter_depth | 0–0.01    | 0.001   | Flutter modulation depth                           |
| flutter_transient | 0–1   | 0.4     | Transient-coupled flutter enhancement              |
| noise_floor   | 0–0.05    | 0.004   | Pink noise floor level                             |
| hp_freq       | 10–120    | 30.0    | Input/output highpass frequency (Hz)               |
| hf_rolloff    | 0–1       | 0.5     | High-frequency rolloff (0=open, 1=full preset roll)|
| mix           | 0–1       | 0.85    | Dry/wet mix (tape usually run at near-full wet)    |
| bypass_wow    | 0–1       | 0       | Debug: bypass wow/flutter (integer bool)           |

**Swift notes:**
- The Jiles-Atherton state (`M`, `H_prev`) must persist between `process()` calls —
  this is one continuous physical simulation, not a per-buffer reset.
- `langevin`: guard against division by zero when `x` is near zero. Return `x / (3*a)`
  (linear approximation) for `abs(x) < 1e-5`.
- Head bump: use new `BiquadFilter.peak(freq:gain_dB:q:sampleRate:)` primitive.
  Update coefficients only when `speed_preset` or `head_bump_gain` changes.
  Use `.updateCoefficients(from:)` to preserve filter state during live parameter
  changes.
- Circular buffer for wow/flutter: allocate `Int(sampleRate * 0.5)` samples at init.
  `nominalDelay` = 256 samples (enough headroom for the modulation range). Linear
  interpolation for fractional read position — same as `_interp_linear` in Scanned engine.
- `hf_rolloff`: interpolate the cutoff of a one-pole output lowpass between the
  preset's physical rolloff frequency and 22050 Hz. This lets you dial between
  physically accurate (dark at 7.5 ips) and artificially open for modern-feeling tape.
- `flutter_transient`: run a fast-attack (0.5 ms), slow-release (50 ms) envelope
  follower on the input. Multiply `flutter_depth` by `1.0 + flutter_transient * env`.
  At `flutter_transient = 0` flutter is uniform; at 1.0 transients get extra wobble.
- Do not use `normalize()` inside this effect — it must preserve the gain structure.
  The master's final soft clip (`vvtanhf` at `Const.softClipCeiling`, `SequencerCallback.swift`) is the ceiling guard, not a level correction.
- **Makeup gain (as built: 1.85):** Tape is a LEVEL-DEPENDENT saturator. The
  Jiles-Atherton hysteresis loss scales with signal amplitude AND spectrum, so a
  single scalar makeup cannot be neutral at all levels. The makeup is calibrated for
  typical drum-program level rather than the quiet/linear region (1.735 was
  linear-region-neutral; 1.85 is program-leaning). Quiet sine signals read ~+0.56 dB
  hot at 1.85; a solo low-frequency kick can still be -5.8 dB because full compensation
  would require a makeup of ~3.6 (which clips the safety ceiling on dense program).
  This is correct and documented, not a regression. The `tapeLevelNeutralProgram` test
  pins the measured bands.

---

### 2. Transformer Saturation -- Core Flux Model

**Technique:** Models the magnetic core of an audio transformer (Neve 1073 input
transformer, API 2520 output transformer, SSL bus transformer). Physically and sonically
distinct from tape and tube: transformers saturate on **low-frequency content first**
because core flux is proportional to the *integral* of the input voltage -- bass
frequencies accumulate more flux per cycle than treble frequencies at the same peak
amplitude. This means a transformer colours the low end even at moderate signal levels
while leaving the high end largely clean.

**Harmonic physics -- important correction:** The symmetric B-H curve (`fluxSaturate`,
a purely odd polynomial in flux) generates **odd harmonics only** (3rd, 5th, ...) in the
differentiated output. The **2nd harmonic** comes entirely from the separate AC-coupled
asymmetric flux term `asym * sat * (x² - mean(x²))`, where `asym = asymScale *
coreAsym * harmKnob`. Subtracting the slow-running mean of x² (50 ms one-pole)
keeps this even term AC-coupled so it adds 2nd harmonic without ratcheting a DC
operating-point shift into the core. The differentiator inherently blocks the mean's
DC contribution: probed `|mean(output)| < 1e-3` at full HARM knob.

**Flux integration model:**
```
// State per channel: flux, fluxPrev, fluxMsq (persists between calls)
// Per sample:
dt    = 1.0 / Float(sampleRate)
flux += input * drive * dt                  // integrate driven input -> flux

// Pre-scale into polynomial bite zone, then apply piecewise-transparent
// soft ceiling (identity for |x| <= 0.8, tanh blend to ceiling 1.2 above):
xs    = fluxSoftCeil(flux * fluxScale, knee: 0.8, span: 0.4)

// AC-coupled asymmetric even term (2nd harmonic source):
x2    = xs * xs
fluxMsq += (x2 - fluxMsq) * fluxMsqCoeff  // 50 ms one-pole mean tracker
even  = asym * sat * (x2 - fluxMsq)

flux  = (fluxSaturate(xs, sat) + even) / fluxScale
output = (flux - fluxPrev) * sr             // differentiate back -> voltage
fluxPrev = flux
flux *= (1 - fluxLeak)                     // bleed prevents DC buildup
```

Where the symmetric core B-H curve is:
```
func fluxSaturate(_ x: Float, sat: Float) -> Float {
    // Purely odd polynomial -- can only produce odd harmonics.
    // 2nd harmonic comes from the separate AC-coupled even term above.
    let x2 = x * x
    return x * (1 - sat * x2 * (1 - sat * x2 * 0.333))
}
```

**Soft flux ceiling:** A hard clamp at the old level caused output discontinuities at
extreme drive (maxDelta 0.847, -43 dB off-harmonic junk at 5-10 kHz). The replacement
is a C1-continuous piecewise form: identity for `|x| <= 0.8`, then
`sign(x) * (0.8 + 0.4 * tanh((|x| - 0.8) / 0.4))` above, asymptoting to exactly 1.2.
The effective output ceiling is ~5.0 (accounting for the sr differentiation factor),
with `BusLimiter` and the chain's final soft clip as the actual safety downstream.

**HARM knob:** Controls the per-core asymmetry coefficient and is the primary 2nd-harmonic
control. HARM 0 = only odd harmonics; HARM 1 = maximum 2nd harmonic injection for the
selected core. The bandpass "harmonic shelf" from the original spec has been deleted --
HARM is purely the asymmetric flux term.

**RESO:** A 10 ms / 200 ms envelope follower on the input gates the injection mix through
a smooth 0-1 ramp (opens above env > 0.2, fully open at env > 0.4). The bandpass runs
every sample -- no per-sample state chopping. The old per-sample `|out| > 0.3` gate
sprayed AM sidebands at -47.6 dB; the envelope gate measures below -90 dB.

**HP knob:** Absolute Hz on every core (range 10-120 Hz). Cores differentiate via
saturation depth, self-resonance frequency, and 2nd-harmonic asymmetry, not by
multiplying the HP cutoff.

**Core character presets:**
| Preset | Reference | satMul | resFreq | coreAsym | Character |
|--------|-----------|--------|---------|----------|-----------|
| 0 | Neve-style | 1.0 | 9000 Hz | 1.0 | Warm, generous 2nd harmonic, soft |
| 1 | API-style | 0.7 | 12000 Hz | 0.5 | Punchy, cleaner, airier sheen |
| 2 | Vintage | 1.4 | 7000 Hz | 1.4 | Most colour, rounder top, strongest 2nd |
| 3 | Custom | 1.0 | 10000 Hz | 0.8 | Neutral -- knobs act absolutely |

**Drive makeup:** The wet path is divided by `drive * headroomNorm` (headroomNorm = 2.0)
before the `2.5 * tanh(x / 2.5)` guard and multiplied back after, so DRIVE changes
character (saturation depth), not volume. Measured span drive 0.5 -> 4.0: < 1 dB after
makeup (was 17.6 dB before).

**Signal chain:**
1. Input highpass at `hp_freq` Hz (absolute, 10-120 Hz range, all cores)
2. Flux integration with drive
3. Pre-scale + piecewise-transparent soft ceiling (identity below 0.8, tanh blend to 1.2)
4. Symmetric flux saturation (odd harmonics) + AC-coupled asymmetric even term (2nd harmonic)
5. Differentiate back to voltage
6. Flux leak (DC prevention)
7. Self-resonance sheen: bandpass runs every sample, envelope-gated injection mix
8. Drive makeup: `wetNorm = 1 / (drive * 2.0)`, then `2.5 * tanh(x / 2.5)`, then restore
9. Dry/wet mix

**Parameters (8):**
| Parameter       | Range      | Default | Description                                        |
|-----------------|------------|---------|----------------------------------------------------|
| xform_core      | 0–3        | 0       | Core character preset (integer; 0=Neve, 1=API, 2=Vintage, 3=Custom) |
| xform_drive     | 0.5–4.0    | 1.8     | Input drive (character, not volume -- makeup applied) |
| xform_sat       | 0–1        | 0.4     | Core B-H curve nonlinearity depth                  |
| xform_hp        | 10–120     | 30.0    | Highpass cutoff in Hz (absolute on all cores)      |
| xform_resonance | 0–0.3      | 0.05    | Self-resonance sheen injection level               |
| xform_harmonic  | 0–1        | 0.3     | 2nd-harmonic amount (core asymmetry)               |
| xform_flux_leak | 0–0.05     | 0.001   | Flux bleed (slight LF memory loss, prevents DC buildup) |
| xform_mix       | 0–1        | 0.7     | Dry/wet mix                                        |

**Swift notes:**
- Six state variables per channel: `fluxL/R`, `fluxPrevL/R`, `fluxMsqL/R`. The running
  mean tracker `fluxMsq` uses a 50 ms one-pole (coefficient from `envCoeff(timeMs: 50)`).
- HP filter state is preserved across knob changes via `BiquadFilter.updateCoefficients(from:)`.
  Resonance bandpass state is similarly preserved on core-preset changes.
- The `fluxScale = 150` pre-multiplier maps typical audio flux values (~0.001) into the
  polynomial's bite zone (>0.3). Dividing back out after saturation keeps level stable.
- At `xform_mix = 1.0` on a full-frequency mix, expect slightly tighter sub-bass (HPF)
  and 2nd harmonic colouration in the low-mids, subtle at `xform_drive = 1.8`.
  At `xform_drive = 3.0+` bass compression is audible.

**Why TransformerSaturation is NOT oversampled:** the flux integration model is an
iterated feedback loop: `flux += input * drive * dt; xs = fluxSoftCeil(flux * fluxScale);
flux = (fluxSaturate(xs) + even) / fluxScale`. The oversampler (`WaveshaperOversampler4x`)
adds a fixed 31-sample group delay. Inserting that delay INSIDE the flux feedback path
would shift the in-band harmonic profile (the per-sample phase relationship between
`flux` and the differentiated output would change). The valve triode curve is stateless
(memoryless) so its oversampler sits cleanly outside the per-sample state; the
transformer cannot use the same approach. Any future aliasing improvement for the
transformer must use ADAA (antiderivative anti-aliasing) directly within the
flux-saturate polynomial, keeping the delay inside the loop at exactly zero samples.

---

### 3. Valve Amplifier -- Triode Transfer Characteristic + Plate Sag

**Technique:** Models a push-pull class A triode pair (12AX7, 12AU7, EF86, 6SL7) used
as a gain stage. Two physically distinct phenomena combine to create the tube character.

**a) Push-pull class A triode curve**
Each half of the push-pull pair follows the Child-Langmuir 3/2 power law from a
positive quiescent operating point `q > 0`, so both halves conduct at all times
(class A). The differential output of the pair:

```swift
func triodeShape(_ v: Float, qp: Float, qn: Float, g0: Float, norm: Float) -> Float {
    let pos = max(v + qp, 0)     // positive half, quiescent offset qp
    let neg = max(qn - v, 0)     // negative half, quiescent offset qn (same sign)
    return (pos * sqrt(pos) - neg * sqrt(neg) - g0) * norm
}
```

Both offsets are same-signed and positive. Around zero both halves conduct and their
curvatures partially cancel -- low distortion for small signals, rising compression
as either half approaches cutoff (`|v| > q`), then hard cutoff clipping beyond.

**Quiescent point from BIAS:** `q = 2^((bias - 0.5) * 5)`, mapping bias 0.3...0.8
to q = 0.5...2.83 with q = 1.0 at the default 0.5. Smaller q means earlier cutoff
onset, more THD. Probed monotonic: 4.7% at bias 0.3, 3.0% at 0.5, 0.8% at 0.8.
Tooltip "0.5 = class A, lower = more saturation" is true everywhere.

**Push-pull mismatch (2nd harmonic source):** Real push-pull pairs are never perfectly
matched. The per-tube asymmetry coefficient `asym` gives one half a hotter quiescent
point (`qp = q * (1 + asym)`) and the other cooler (`qn = q * (1 - asym)`). This
re-introduces 2nd harmonic that the differential cancels when matched: probed
H2/H1 = 0.027, H3/H1 = 0.013 at 12AX7 defaults (2nd harmonic dominant as a triode
should be; old code measured H2 = 4e-5).

**Small-signal normalization:** The curve is divided by `driveEff * 1.5 * (sqrt(qp) +
sqrt(qn))` (the derivative at v = 0) so low-level wet gain is exactly unity regardless
of BIAS or tube preset. DRIVE and BIAS change character, not volume (engine invariant:
normalize before saturation).

**Tube preset table (mu, asym):**
| Preset | Tube | mu | asym | Character |
|--------|------|----|------|-----------|
| 0 | 12AX7 | 100 | 0.45 | Studio standard, clear 2nd harmonic |
| 1 | 12AU7 | 20 | 0.30 | Low gain, more headroom, cleanest |
| 2 | EF86 | 200 | 0.35 | High gain, sensitive, saturates first |
| 3 | 6SL7 | 70 | 0.55 | Vintage, loosest matching, strongest 2nd |
| 4 | Custom | 100 | 0.20 | 12AX7 gain with tight push-pull matching |

`mu` scales effective drive via `muScale = (mu/100)^0.25` (0.67 for 12AU7 to 1.19 for
EF86), so a hotter tube reaches its saturation knee at lower input. Custom uses mu 100
and asym 0.20 -- it is NOT a free-form mu knob; it is a fixed tight-matched 12AX7.

**Headroom stage:** After the curve and normalization, `2 * tanh(x / 2)` (headroomK = 2)
compresses smoothly above `|x| ~ 0.37` (< 0.1 dB deviation up to that point) so the
stage as a whole compresses with level rather than expanding.

**b) Plate sag (power supply compression)**
At high signal levels, current drawn by the tube sags the plate voltage -- a slow,
level-dependent gain reduction with bloom on attack.

```
// State per channel: env, sag (persists between calls)
// Per sample (after curve):
envL += (abs(outL) - envL) * envAtk              // 0.5 ms fast follower
sagL += (envL - sagL) * (envL > sagL ? sagAtk : sagRel)
outL *= 1 / (1 + sagDepth * sagL)
// sagDepth = 3 * sagAmt^2   (quadratic taper, hoisted outside the sample loop)
```

The detector reads the DC-free curve output (`curve(0) == 0` by construction from g0
subtraction), so it sits at exactly zero during silence -- the first cycles of a burst
pass at full gain ("bloom"). The old standing DC pre-charge that crushed the first
cycles has been eliminated.

**EVEN knob:** Adds `even * out^2` to the post-curve signal, run *before* the output HP.
The x^2 term adds a 2nd harmonic at approximately `even * |out| / 2` relative to the
fundamental, plus DC that the output HP removes. Running EVEN before the HP keeps
measured `|mean(output)| < 1e-3` even at max (old post-HP placement measured +0.149
standing DC).

**Signal chain:**
1. Input HP at 20 Hz (coupling capacitor, removes DC)
2. Push-pull class A triode curve (normalized to unity small-signal gain)
3. Wet makeup (1/0.7, compensates `valve_out_gain = 0.7` default)
4. Headroom compression: `2 * tanhf(out / 2)`
5. Plate sag gain reduction (detector reads DC-free curve output)
6. EVEN harmonic trim: `out += even * out^2` (before output HP)
7. Output HP at 30 Hz (output coupling cap, removes EVEN DC)
8. Output gain trim (`valve_out_gain`, default 0.7)
9. Safety clamp at +-0.98 (last resort; headroom tanh makes this rare)
10. Dry/wet mix

**Parameters (9):**
| Parameter        | Range     | Default | Description                                      |
|------------------|-----------|---------|--------------------------------------------------|
| valve_tube       | 0--4       | 0       | Tube preset (0=12AX7, 1=12AU7, 2=EF86, 3=6SL7, 4=Custom) |
| valve_drive      | 0.5--6.0   | 2.0     | Input drive level                                |
| valve_bias       | 0.3--0.8   | 0.5     | Operating point (0.5 = class A; lower = more sat) |
| valve_sag_amt    | 0--1       | 0.3     | Plate sag depth (quadratic taper: depth = 3*amt^2) |
| valve_sag_atk    | 1--50      | 10.0    | Plate sag charge time (ms)                       |
| valve_sag_rel    | 50--1000   | 250.0   | Plate sag recovery time (ms)                     |
| valve_even       | 0--1       | 0.0     | Even-harmonic (2nd) trim, run before output HP   |
| valve_out_gain   | 0.1--2.0   | 0.7     | Output level trim (triode adds gain)             |
| valve_mix        | 0--1       | 0.6     | Dry/wet mix                                      |

**4x oversampling (shipped 2026-06-17):** the MEMORYLESS span of the signal chain
(triode curve + headroom tanh) is wrapped in a `WaveshaperOversampler4x` per
channel. The oversampler upsamples 4x via a 43-tap halfband FIR, runs the
nonlinearity at 4x the sample rate, then decimates back. Only the memoryless
span is oversampled -- the stateful linear stages (input/output HP, EVEN trim,
sag detector) stay at base rate so their IIR state and in-band profile are
unchanged. Result: worst non-harmonic fold at 12 kHz high-drive improved from
~-38 dB (pre-oversampling) to < -50 dB.

**Measured alias rejection (12 kHz, high drive):**
- No oversampling (pre-rebuild): ~-19 dB (HF fold dominant)
- Post-2026-06-11 rebuild (triode curve fix): ~-38 dB
- 4x oversampling (shipped): ~-55 dB (well below audibility at normal playback)

**Why 4x rather than 2x:** a near-Nyquist input tone (12 kHz) drives harmonics
that land ABOVE the 2x clean band (~22 kHz at 2x), so 2x barely reduces them
(measured: -10.8 dB no-OS -> -23.4 dB at 2x -> -42.3 dB at 4x). The cascade
of two 2x halfband stages moves the alias stopband to 4x Nyquist.

**Dry-path delay compensation:** `WaveshaperOversampler4x` adds a fixed group
delay of `WaveshaperOversampler4x.groupDelaySamples` (= 31) samples. Without
compensation, the dry path and wet path arrive at the dry/wet mixer with a
31-sample offset -- a comb filter at ~1.4 kHz. The fix: the dry signal is
written into a `dryLineL/R` ring buffer of length 31 and read back with that
delay so dry and wet are time-aligned at the mix point. The dry-delay state is
zeroed in `reset()`.

**BIAS 0.3 limitation (not oversampled away):** at the extreme low-bias setting
(BIAS = 0.3, q = 0.5, earliest cutoff onset), the triode curve's hard x^1.5
corner generates strong high-order aliases. The 4x oversampler pushes these above
its stopband but at very low bias the curve may not be well-represented by the
ADAA / FIR model. In practice BIAS 0.3 is an aggressive saturation mode that
should be used with lower drive; the default (0.5) and normal range (0.4..0.7)
are well-behaved.

**Swift notes:**
- `pow(x, 1.5)` computed as `x * sqrt(x)` for x >= 0 (faster, same result).
- Four sag floats per channel (`envL/R`, `sagL/R`) persist between `process()` calls.
- `sagDepth` is hoisted outside the per-sample loop: `let sagDepth = 3.0 * sagAmt * sagAmt`.
- `tubeIdx` is clamped to `tubeMus.count - 1` in `updateParams`, not a literal 4.
- At `valve_mix = 1.0` the output is within +-1.5 dB of the input at default settings
  (probed: -0.3 dB at amp 0.1, -1.0 dB at amp 0.4 -- the residual at 0.4 is genuine
  curve + sag compression).
- The 31-sample dry delay is hard-coded as `WaveshaperOversampler4x.groupDelaySamples`.
  If the FIR tap count is changed, this constant updates automatically. The test
  `valveGroupDelayMatchesHardcode` (in `ValveHarmonicsTests`) asserts that the
  dry delay ring buffer is exactly `groupDelaySamples` long, self-protecting the
  hard-coded constant against filter changes.

---

### 4. Console Bus Accumulation -- Analog Signal Path Glue

**Technique:** Models the cumulative effect of a full mix passing through 24-48 channels
of analog hardware before reaching the master bus. Each channel contributes a small
amount of three things that are individually inaudible but collectively produce the
"glued" quality attributed to analog consoles.

**a) Slew-rate limiting (capacitive coupling)**
Every capacitor-coupled stage softens ultra-fast transients. The stage uses a
piecewise-transparent soft knee: deltas below `slewKnee = 0.6 * maxDelta` pass
bit-exactly; above that, a C1-continuous tanh ramp asymptotes to `maxDelta` without
a hard corner (which caused TIM aliasing in the old implementation).

```
// Knob -> internal max delta at 32 channels:
// maxDelta = slewMap / (1 - knob)  where slewMap = 0.009
// knob 1.0 -> stage skipped (bit-transparent by contract)
// knob 0.97 -> maxDelta = 0.009 / 0.03 = 0.30 FS/sample
// knob 0.85 -> maxDelta = 0.009 / 0.15 = 0.06 FS/sample (audibly rounds HF)
// More channels = smaller maxDelta (more accumulation per stage)
```

The old hard clamp mapped to 0.70-1.0 FS/sample -- zero engagements on bright
program material at any setting (the knob was a placebo). The new mapping grazes
only genuinely hot HF transients (measured diff vs slew 1.0: -20 dB at 0.97 default).

**b) Summing-bus saturation (operating point)**
The summing amplifier is modelled as a normalized tanh operating point:

```
// y = (tanh(k * g * x + b) - tanh(b)) * satNormInv
// k = 0.28  (satScale -- probe-calibrated for THD target < 1.5% at drive min)
// g = 1 + 5 * (drive - 1)   (internal span 1.0-2.5 from knob 1.0-1.3)
// b = 1.1 * asym             (asymBias -- bias-style 2nd harmonic)
// satNormInv = 1 / (k * g * sech^2(b))   (unity small-signal gain)
```

The division normalizes small-signal gain to exactly unity for any DRIVE, so DRIVE
changes character (saturation depth), not volume. Measured THD span: 1.03% at
drive 1.0 (knob min), 3.94% at drive 1.3 (3.8x; target >= 3x).

**c) ASYM bias (level-dependent 2nd harmonic)**
The `b = asymBias * asym` bias term makes H2 level-dependent: H2/H1 scales as
`b * |signal| / 2` (from the tanh series expansion), so the colour vanishes on quiet
material. The old sign-switched asymmetry was crossover-style and level-independent
(3.4% H2 even at amp 0.01). A 5 Hz one-pole DC blocker after the guard drains
the residual rectification DC (probed `|mean| < 1e-3` at max asym).

**d) Low-end density (120 Hz lowpass feedback)**
Feedback through a 120 Hz one-pole lowpass of the stage's own previous output:

```
// y = x + c * lp120(y_prev)
// c = density * densScale * ch / 32
// densScale = 10;  stability: |c| < 1 required
// Worst case: c = 0.02 * 10 * (64/32) = 0.40 (loop gain 0.40 at DC -- stable)
// Probed: +1.42 dB at 60 Hz vs -0.01 dB at 1 kHz at max density / 32 ch
```

The old implementation omitted the 120 Hz lowpass, making it broadband feedback
(+0.043 dB at EVERY frequency -- placebo).

**e) AIR high shelf**
`BiquadFilter.highShelf` coefficient swap via `updateCoefficients(from:)` preserves
filter state across knob changes. The old full biquad rebuild zeroed `x1/x2/y1/y2`
and measured a 19x-natural boundary delta per tick (audible click). Clamped to
8000-20000 Hz / -3...+6 dB internally.

**Signal chain:**
1. Slew limiter with piecewise-transparent soft knee (skipped at knob 1.0)
2. Low-end density: `y = x + c * lp120(y_prev)`
3. Summing-bus saturation: `(tanh(k*g*x + b) - tanh(b)) * satNormInv`
4. AIR high shelf (state-preserving coefficient swap)
5. Soft output guard: `4.5 * tanh(x / 4.5)` (replaces hard +-0.99 clamp;
   bound of 4.5 not 0.99 because BusLimiter is directly downstream)
6. 5 Hz DC blocker (drains bias-asymmetry rectification DC)
7. Dry/wet mix

**Parameters (8):**
| Parameter       | Range        | Default  | Description                                       |
|-----------------|--------------|----------|---------------------------------------------------|
| bus_slew        | 0.85--1.0    | 0.97     | Slew knob (1.0 = bit-transparent)                |
| bus_channels    | 8--64        | 32       | Simulated channel count (scales slew + density)  |
| bus_drive       | 1.0--1.3     | 1.06     | Summing bus saturation drive                     |
| bus_asym        | 0--0.3       | 0.08     | Asymmetry (level-dependent 2nd harmonic)         |
| bus_density     | 0--0.02      | 0.005    | Low-end density -- 120 Hz lowpass feedback       |
| bus_air_freq    | 8000--20000  | 14000.0  | AIR shelf frequency (Hz)                         |
| bus_air_gain    | -3--6        | 1.5      | AIR shelf gain (dB)                              |
| bus_mix         | 0--1         | 1.0      | Dry/wet mix (console is usually full wet)        |

**Swift notes:**
- Slew state: `slewPrevL/R` persisting between calls; stage skipped entirely at knob 1.0
  so it is bit-transparent (verified by the `slewTransparentAtMax` test).
- Density state: `densLpL/R` (120 Hz one-pole lowpass) persisting between calls.
  Coefficient: `densLpCoeff = 1 - exp(-2 * pi * 120 / sr)`.
- DC blocker state: `dcX1L/R`, `dcY1L/R`, `dcBlockR = 1 - 2*pi*5/sr` (~5 Hz cutoff).
  Placed after the guard (not before) so the bias-rectification DC that re-emerges
  in the guard tanh is also blocked.
- AIR clamps: `bus_air_freq` to 8000-20000, `bus_air_gain` to -3...+6 (UI ranges)
  enforced in `updateParams` for internal consistency.
- Output guard `4.5 * tanh(x / 4.5)` is transparent at master levels and rounds
  the everything-maxed stability hammer peak (probed 1.48) smoothly.

---

### 5. Dynamics -- Compressor and Limiter

**BusCompressor (SSL-style with NY parallel mix):**
Stereo peak-sensing compressor. Attack and release are per-sample one-pole envelope
followers. Parallel-mix (NY style) is supported via a pre-allocated scratch buffer
(no runtime allocation).

Key design points:
- `comp_release = 0` engages program-dependent auto mode: a dual-envelope detector
  (`envelope` fast, `slowEnvelope` slow) where `max(fast, slow)` is used as the
  level estimate. The slow envelope uses `slowAttack = 30 * attackMs` so it charges
  much later than the fast one -- after a burst ends, the fast envelope releases at
  `fastReleaseMs` (50 ms) while the slow one holds, extending compression on
  dense program naturally. The effective slow release scales with ratio:
  `slowReleaseMs = 200 * ratio / 4`.
- `comp_mix` is clamped to 0...1; `comp_makeup` to 0...24 dB.
- The scratch buffers (`dryL`, `dryR`) are pre-allocated at `init` (capacity 8192)
  and reused every block -- no heap allocation in the audio callback.

**BusLimiter (true brickwall):**
Smoothed-envelope peak limiter with a hard output clamp at the (5 ms one-pole
smoothed) ceiling -- true brickwall guarantee.

```
// Per sample:
currentCeilingDb += (targetCeilingDb - currentCeilingDb) * smoothCoeff  // 5 ms ramp
sidechain = raw.isFinite ? min(raw, 8.0) : 8.0   // Inf guard: clamps to +18 dBFS
envelope  += (sidechain - envelope) * coeff       // attack 0.1 ms / release 50 ms
// soft-knee gain reduction (3 dB knee)
// then:
outL = max(-ceilingLinear, min(ceilingLinear, drivenL * gain))  // hard brickwall clamp
```

The smoothed envelope does the musical work (gain reduction, knee shaping). The
hard clamp at the end catches the 1-6 sample attack-lag overshoot (< 0.14 ms at
44100 Hz -- inaudible). Without the clamp, a single +12 dB drive spike measured
output 1.99 (audit finding).

The Inf guard clamps any infinite or NaN sidechain value to 8.0 (+18 dBFS), so the
envelope follower recovers within ~150 ms (3 release time constants) rather than
being poisoned to NaN permanently.

**Always active:** The limiter does NOT respond to `comp_bypass`. It is the safety
ceiling on the master bus and is always active regardless of the compressor's bypass
state. The `bypassParamKey` is `nil` for this reason.

**Inter-sample peak caveat:** The limiter constrains the digital output to the
ceiling. At ceiling = 0 dBFS, reconstruction filtering can produce inter-sample
peaks (ISPs) above 0 dBFS by a few tenths of a dB on bright transient-dense material.
This is not a bug -- it is a property of oversampled D/A conversion. If ISPs are a
concern, set the ceiling to -0.3 to -1.0 dBFS.

**Parameters (compressor):**
| Parameter        | Range     | Default | Description                                      |
|------------------|-----------|---------|--------------------------------------------------|
| comp_threshold   | -40...0   | -12     | Compressor threshold (dB)                        |
| comp_ratio       | 1...20    | 4       | Compression ratio (1:N)                          |
| comp_attack      | 0.1...30  | 3       | Attack time (ms)                                 |
| comp_release     | 0...1200  | 0       | Release time (ms); 0 = program-dependent auto    |
| comp_makeup      | 0...24    | 0       | Makeup gain (dB)                                 |
| comp_mix         | 0...1     | 1.0     | Parallel wet/dry mix (NY compression)            |
| comp_bypass      | 0/1       | 0       | Bypass compressor (does not affect limiter)      |

**Parameters (limiter):**
| Parameter        | Range     | Default | Description                                      |
|------------------|-----------|---------|--------------------------------------------------|
| lim_ceiling      | -3...0    | -0.3    | Output ceiling (dB); smoothed over 5 ms          |
| lim_drive        | 0...12    | 0       | Input drive into limiter (dB)                    |

---

## Chain-wide reset() on un-bypass (shipped 2026-06-17)

All six master-bus effects implement `mutating func reset()` on `MasterBusEffect`.
`SequencerEngine` calls `reset()` on any stage that transitions from bypassed to
active (false-edge detection on the bypass flag at block boundaries). This makes
re-enable exact: no frozen envelope state, filter delay line, or DC blocker content
from a previous loud passage bleeds through when an effect is switched back on.

**What each effect resets (exhaustive list):**
- **TapeMachine:** Jiles-Atherton state (`magL/R`, `hPrevL/R`), wow/flutter circular
  buffers (cleared), LFO phase accumulators, scrape-jitter LP state, input envelope
  follower, head-bump biquad states, input/output HP states, pink-noise filter state
  (`pinkState`), both LCG seeds (re-seeded to init values for mid-session determinism).
- **TransformerSaturation:** flux per channel (`fluxL/R`, `fluxPrevL/R`,
  `fluxMsqL/R`), HP biquad states, resonance bandpass states.
- **ValveAmplifier:** input/output HP biquad states, both `WaveshaperOversampler4x`
  instances (each has its own FIR delay lines), sag envelope and sag state per channel,
  dry-delay ring buffers + position counter.
- **ConsoleBusAccumulation:** slew state, density LP state, DC blocker state per channel.
- **BusCompressor:** envelope followers (fast + slow), gain reduction state, dry scratch
  buffers zeroed.
- **BusLimiter:** envelope follower, `currentCeilingDb` snapped to `targetCeilingDb`
  (avoids a 5 ms ramp from a stale ceiling value on re-enable).

The `BusLimiter` is always active (its `bypassParamKey` is `nil`), so its `reset()` is
called only during engine rebuild (when `SequencerEngine.start()` re-initializes the
chain), not on un-bypass -- there is no bypass edge to detect.

---

## Implementation Priority

| Priority | Effect | Reason |
|----------|--------|--------|
| 1 | Console Bus | Almost no new DSP; only `BiquadFilter.highShelf` is new; immediately useful |
| 2 | Tape Machine | Head bump + wow + hysteresis delivers the most recognisable character |
| 3 | Transformer | Distinct bass saturation; flux model is ~20 lines of new code |
| 4 | Valve | Triode curve + plate sag; most complex state management |

Note: effects 1–3 share no state and can run in series on the master bus. A typical
chain would be: **Tape → Transformer → Console Bus** (in that order), which mirrors
the physical signal path of a session recorded to tape, mixed through an analog console
with transformer-coupled channel amps.

---

## Suggested Chain: All Four in Series

```swift
class MasterBusChain {
    let tape        = TapeMachine()
    let transformer = TransformerSaturation()
    let valve       = ValveAmplifier()
    let console     = ConsoleBusAccumulation()

    func process(input: [Float], sampleRate: Int, params: [String: Double]) -> [Float] {
        var sig = tape.process(input: input, sampleRate: sampleRate, params: params)
        sig     = transformer.process(input: sig, sampleRate: sampleRate, params: params)
        sig     = valve.process(input: sig, sampleRate: sampleRate, params: params)
        sig     = console.process(input: sig, sampleRate: sampleRate, params: params)
        return sig
    }
}
```

At conservative default settings (each effect at ~50% mix), the combined
chain adds approximately +2–4 dB of perceived loudness, +1.5 dB of 2nd harmonic
content, and a 1–2 dB high-shelf lift — consistent with what engineers describe
as "the analog sound".

---

## New DSP Primitives Required

Primitives not present in `DSP/` that these effects require:

| Function | Used by | Description | Complexity |
|---|---|---|---|
| `BiquadFilter.peak(freq:gain_dB:q:sampleRate:)` | Tape | Peaking / bell EQ biquad | Easy |
| `BiquadFilter.highShelf(freq:gain_dB:q:sampleRate:)` | Console | High-shelf EQ biquad | Easy |
| `circularLinearRead(buffer:writePos:offset:)` | Tape | Fractional circular buffer read | Easy |
| `envelopeFollower(attack_ms:release_ms:sampleRate:)` | Valve, Tape | Per-sample AM envelope tracker | Easy |

### Implementation Notes

**`BiquadFilter.peak`:** Standard Audio EQ Cookbook peaking EQ formula:
```swift
static func peak(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
    var f = BiquadFilter()
    let A  = pow(10, gain_dB / 40)        // sqrt of linear gain
    let w0 = 2 * Float.pi * freq / sampleRate
    let alpha = sin(w0) / (2 * q)
    let cosw0 = cos(w0)
    let a0 = 1 + alpha / A
    f.b0 =  (1 + alpha * A) / a0
    f.b1 =  (-2 * cosw0)    / a0
    f.b2 =  (1 - alpha * A) / a0
    f.a1 =  (-2 * cosw0)    / a0
    f.a2 =  (1 - alpha / A) / a0
    return f
}
```
Reuses the existing `BiquadFilter` struct and `processSample(_:)` method without changes.

**`BiquadFilter.highShelf`:** Audio EQ Cookbook high shelf:
```swift
static func highShelf(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
    var f = BiquadFilter()
    let A     = pow(10, gain_dB / 40)
    let w0    = 2 * Float.pi * freq / sampleRate
    let alpha = sin(w0) / (2 * q)
    let cosw0 = cos(w0)
    let sqA   = sqrt(A)
    let a0    = (A+1) - (A-1)*cosw0 + 2*sqA*alpha
    f.b0 =  A*((A+1) + (A-1)*cosw0 + 2*sqA*alpha) / a0
    f.b1 = -2*A*((A-1) + (A+1)*cosw0)              / a0
    f.b2 =  A*((A+1) + (A-1)*cosw0 - 2*sqA*alpha)  / a0
    f.a1 =  2*((A-1) - (A+1)*cosw0)                / a0
    f.a2 =  ((A+1) - (A-1)*cosw0 - 2*sqA*alpha)    / a0
    return f
}
```

**`circularLinearRead`:** Read a float value at a fractional position from a circular
buffer. Used for wow/flutter in the tape model:
```swift
func circularLinearRead(_ buffer: [Float], writePos: Int, offset: Float) -> Float {
    let n = buffer.count
    let pos = (Float(writePos) - offset + Float(n)) // keep positive
    let i0  = Int(pos) % n
    let i1  = (i0 + 1) % n
    let frac = pos - floor(pos)
    return buffer[i0] * (1 - frac) + buffer[i1] * frac
}
```
Identical in spirit to `_interp_linear` from `ScannedEngine.swift` but operating
on a circular buffer with a float offset. Factor these together if desired.

**`envelopeFollower`:** A struct or simple inline helper with persistent state.
Fast-attack, slow-release AM envelope detector:
```swift
struct EnvelopeFollower {
    var state: Float = 0
    mutating func process(_ x: Float, attackCoeff: Float, releaseCoeff: Float) -> Float {
        let abs_x = abs(x)
        let coeff = abs_x > state ? attackCoeff : releaseCoeff
        state += (abs_x - state) * coeff
        return state
    }
}
// Coefficients: coeff = 1 - exp(-1 / (sr * time_ms / 1000))
```
Used by both the Valve plate sag and the Tape flutter-transient coupling. Factor into
`DSPEnvelope.swift` alongside `expDecayEnvelope`.

---

## Relationship to Existing Engines

All four master bus effects are post-synthesis processors, but they share DSP concepts
with existing synthesis and effect engines:

| Master Bus Effect | Shares with | What is reused |
|---|---|---|
| Tape Machine | Scanned Engine (synth) | Circular buffer + linear interpolation pattern |
| Tape Machine | DSPNoise | `pinkNoise(into:count:)` directly |
| Transformer | DSPSaturation | Concept only; flux model is new |
| Valve | DSPSaturation | `waveFold` for even-harmonic trim |
| Console Bus | DSPSaturation | `asymmetricSaturation` directly, at low drive |
| All | DSPFilters | `BiquadFilter` struct + `processSample(_:)` |

The most direct code reuse is **Console Bus → `asymmetricSaturation`**: the existing
function is called as-is, just with very conservative parameters. No new code needed
for the summing bus stage.
