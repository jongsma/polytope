# Master Bus Effects -- Swift Implementation Spec

Reference document for implementing analog emulation effects on the master bus in Swift.
Companion to `DELAY_EFFECTS.md` and `REVERB_EFFECTS.md`. All effects follow the same
interface pattern, adapted to the project's `Float`-based DSP pipeline:

```swift
protocol MasterBusEffect {
    func process(input: [Float], sampleRate: Int, params: [String: Double]) -> [Float]
    var defaultParams: [String: Double] { get }
    var name: String { get }
}
```

Input is a mono `[Float]` signal array (normalised to [-1, 1]). Output is the
processed signal at the same length.

Existing DSP primitives (real Swift names from `DSP/`):
- `BiquadFilter.lowpass/highpass/bandpass(cutoff:sampleRate:q:)` — struct, `processSample(_:)`
- `VDSPBiquad` — block-based biquad, `processInPlace(_:count:)`
- `asymmetricSaturation(_:drive:asymmetry:)` — in-place, `inout [Float]`
- `waveFold(_:drive:)` — in-place, `inout [Float]`
- `softClip(_:ceiling:)` — in-place, `inout [Float]`
- `normalize(_:)` — in-place peak normalise
- `pinkNoise(sampleCount:)` / `pinkNoise(into:count:)` — pink noise array
- `whiteNoise(sampleCount:)` / `whiteNoise(into:count:)`
- `expDecayEnvelope(sampleCount:decay:sampleRate:)` — exponential decay envelope
- `addInPlace(_:_:level:offset:)` — scaled mix
- `mixArrays(_:_:level:)` — returns mixed array
- `ramp(from:to:count:)` — linear ramp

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
delay line length (more tape = more magnetic coating = more hiss). Model with
`pinkNoise(into:count:)` scaled and added after the hysteresis stage.

**Signal chain:**
1. Input highpass at `hp_freq` Hz (tape machines have no DC or subsonic response)
2. Hysteresis saturation (Jiles-Atherton model)
3. Head bump peaking EQ
4. Wow + flutter time modulation
5. Pink noise injection at `noise_floor` level
6. Output highpass (remove DC introduced by asymmetric saturation)
7. `softClip` at ceiling 0.98 to catch any overflow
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
  changes — matches the pattern already used in `VDSPBiquad`.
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
  Use `softClip` only as a ceiling guard, not as a level correction.

---

### 2. Transformer Saturation -- Core Flux Model

**Technique:** Models the magnetic core of an audio transformer (Neve 1073 input
transformer, API 2520 output transformer, SSL bus transformer). Physically and sonically
distinct from tape and tube: transformers saturate on **low-frequency content first**
because core flux is proportional to the *integral* of the input voltage — bass
frequencies accumulate more flux per cycle than treble frequencies at the same peak
amplitude. This means a transformer colours the low end even at moderate signal levels
while leaving the high end largely clean.

The harmonic signature is predominantly **even harmonics** (2nd, 4th) due to the
symmetric B-H curve of a high-quality core. This produces a different character from
`asymmetricSaturation` (which is inherently asymmetric and therefore generates odd
harmonics too).

**Flux integration model:**
```
// State: flux (persists between calls)
// Per sample:
dt    = 1.0 / Float(sampleRate)
flux += input * dt                        // integrate input → flux
flux  = fluxSaturate(flux, saturation)    // nonlinear core curve
output = (flux - flux_prev) / dt          // differentiate back → voltage
flux_prev = flux
```

Where `fluxSaturate` applies the core B-H curve:
```
func fluxSaturate(_ x: Float, _ sat: Float) -> Float {
    // Polynomial even-order saturator: x - sat*x³ + sat²*x⁵ (odd powers drop out
    // when looking at the *derivative*, leaving even harmonics in the output)
    let x2 = x * x
    return x * (1 - sat * x2 * (1 - sat * x2 * 0.333))
}
```

The integration/differentiation around the nonlinearity is what makes bass saturate
before treble — it is not achievable by a static waveshaper.

**Transformer frequency response:**
Real transformers have:
- A steep highpass below ~30 Hz (leakage inductance + DC blocking capacitor)
- A gentle lowpass above ~40–80 kHz (winding capacitance)
- A self-resonant peak near 40–80 kHz when driven hard

The audible effect of the HPF is a bass tightening — the transformer removes
sub-bass energy that accumulates in the flux, making the low end feel punchier.
Implemented as a `BiquadFilter.highpass` at `hp_freq` Hz.

The resonant ringing above the audible range occasionally aliases down; model it
as a `BiquadFilter.bandpass` centred at `resonant_freq` Hz (typically 8–15 kHz),
activated at high drive levels only (`resonance_drive_threshold`).

**Core character presets:**
| Preset | Reference | Character |
|--------|-----------|-----------|
| 0 | Neve-style (laminated silicon steel) | Warm, generous 2nd harmonic, soft |
| 1 | API-style (toroidal) | Punchy, fast, less 2nd, tighter LF rolloff |
| 2 | Vintage (permalloy) | More colouration, slower, rounder top end |
| 3 | Custom | Use `saturation`, `hp_freq`, `resonant_freq` directly |

Each preset sets default values for `saturation`, `hp_freq`, `resonant_freq`, and
the `fluxSaturate` polynomial coefficients.

**Signal chain:**
1. Input highpass (transformer leakage inductance / DC blocking): `hp_freq`
2. Flux integration → core saturation → differentiation
3. Even-harmonic trim: gentle bandpass shelf to emphasise 2nd harmonic region (200–800 Hz)
4. High self-resonance excitation: `BiquadFilter.bandpass` at `resonant_freq`, mixed
   at `resonance_amt * envelope_above_threshold`
5. `softClip` ceiling guard
6. Dry/wet mix

**Parameters (11):**
| Parameter              | Range      | Default | Description                                     |
|------------------------|------------|---------|-------------------------------------------------|
| core_preset            | 0–3        | 0       | Core character preset (integer)                 |
| drive                  | 0.5–4.0    | 1.8     | Input level before flux stage                   |
| saturation             | 0–1        | 0.4     | Core B-H curve nonlinearity depth               |
| hp_freq                | 10–120     | 30.0    | LF highpass (transformer coupling rolloff, Hz)  |
| resonant_freq          | 4000–16000 | 9000.0  | Self-resonance frequency (Hz)                   |
| resonance_amt          | 0–0.3      | 0.05    | Self-resonance injection level                  |
| resonance_threshold    | 0.3–1.0    | 0.7     | Signal level above which resonance activates    |
| harmonic_trim          | 0–1        | 0.3     | 2nd harmonic shelf boost amount                 |
| flux_leak              | 0–0.05     | 0.001   | Flux bleed between samples (slight memory loss) |
| mix                    | 0–1        | 0.7     | Dry/wet mix                                     |
| bypass_flux            | 0–1        | 0       | Debug: bypass flux model (integer bool)         |

**Swift notes:**
- `flux` and `flux_prev` are the only persistent state variables needed for the core
  model. Both are single `Float` values — trivially stored as class properties.
- `flux_leak`: model imperfect flux retention with `flux *= (1 - flux_leak)` each
  sample. At `flux_leak = 0` the integrator is perfect (lossless); a small leak
  prevents DC build-up during long silences and models real core losses.
- The differentiation `(flux - flux_prev) / dt` amplifies high frequencies. Apply
  the output highpass *after* differentiation to compensate, or normalise the output
  gain by `dt` to keep levels sensible: `output = (flux - flux_prev) * Float(sampleRate)`.
- `resonance_amt`: use a peak envelope follower (10ms attack, 200ms release) on the
  *input*. Mix the bandpass output only when `env > resonance_threshold`. This prevents
  the resonance from ringing on tail-off, which sounds unnatural.
- `core_preset` presets: store as a static lookup of `(saturation, hp_freq, resonant_freq,
  harmonic_trim)` tuples. Apply with `updateCoefficients(from:)` on the highpass filter.
- At `mix = 1.0` (full wet) on a full-frequency mix, expect the output to sound
  slightly darker below 100 Hz (the HPF tightening) and slightly richer in the
  200–600 Hz region (the 2nd harmonic contribution). These are subtle at `drive = 1.8`.
  At `drive = 3.0+` the bass compression becomes audible.

---

### 3. Valve Amplifier -- Triode Transfer Characteristic + Plate Sag

**Technique:** Models a triode vacuum tube (12AX7, EF86, 6SL7) used as a gain stage.
Two physically distinct phenomena combine to create the tube character:

**a) Triode transfer curve (Child-Langmuir law)**
The plate current follows a 3/2 power law of the grid voltage:
```
Ia = k * max(Vgk + Vak/mu, 0) ^ 1.5
```
where `Vgk` is the input (grid-cathode voltage), `mu` is the amplification factor,
and `k` is a scaling constant. This produces:
- Predominantly **2nd harmonic** at low drive (3/2 power = asymmetric softening)
- **3rd harmonic** grows at moderate drive
- Characteristic "bloom" onset where the harmonic content suddenly enriches

The output compresses the positive half of the waveform more than the negative half —
the *opposite* asymmetry to `asymmetricSaturation`, which compresses the negative.
This is why tube-driven material has a forward, present quality rather than a warm, 
recessed one.

Implementation:
```swift
func triodeCurve(_ x: Float, mu: Float, drive: Float) -> Float {
    let vgk = x * drive
    let pos = max(vgk + 1.0/mu, 0)     // 1/mu is the quiescent operating point
    let neg = max(-vgk + 1.0/mu, 0)    // complementary half
    // Differential push-pull approximation for audio stages:
    return pow(pos, 1.5) - pow(neg, 1.5)
}
```

**b) Plate sag (power supply compression)**
At high signal levels, current drawn by the tube causes the plate voltage to sag —
the power supply impedance drops the voltage under load. This is a slow, gain-
reduction effect with a distinctive attack and release that sounds nothing like a VCA
compressor. It enhances sustain and gives drums a "bloom" on room mics.

```
// State: sagState (persists between calls)
// Per sample:
env   = abs(input) * envAttack + env * (1 - envAttack)   // fast-attack follower
sagState += (env - sagState) * sagAttack    // sag charges slowly
sagGain = 1.0 / (1.0 + sag_amount * sagState)            // gain reduction
output *= sagGain
```

`sagAttack` is typically 5–20 ms; `sagRelease` (the rate at which `sagState` decays
toward zero) is 100–500 ms. These are the characteristic time constants that
distinguish plate sag from peak limiting.

**Mu presets (amplification factor):**
| Preset | Tube | mu | Character |
|--------|------|----|-----------|
| 0 | 12AX7 | 100 | High gain, smooth, studio standard |
| 1 | 12AU7 | 20 | Lower gain, more headroom, open |
| 2 | EF86 | 200 | Very high gain, detailed, sensitive |
| 3 | 6SL7 | 70 | Vintage, slightly looser, fuller |
| 4 | Custom | — | Use `mu` parameter directly |

**Signal chain:**
1. Input highpass (coupling capacitor, removes DC): 20 Hz
2. Triode transfer curve: `triodeCurve(input, mu, drive)`
3. Plate sag gain reduction
4. Output transformer model (optional, lightweight): single-pole HP at 30 Hz to model
   the output coupling cap, adds a small amount of phase character
5. `softClip` ceiling guard
6. Dry/wet mix

**Parameters (12):**
| Parameter      | Range     | Default | Description                                       |
|----------------|-----------|---------|---------------------------------------------------|
| tube_preset    | 0–4       | 0       | Tube character preset (integer)                   |
| drive          | 0.5–6.0   | 2.0     | Grid drive level (input gain into triode curve)   |
| mu             | 10–200    | 100.0   | Amplification factor (preset=4 only)              |
| bias           | 0.3–0.8   | 0.5     | Operating point (0.5 = class A, lower = more sat) |
| sag_amount     | 0–1       | 0.3     | Plate sag depth                                   |
| sag_attack_ms  | 1–50      | 10.0    | Plate sag charge time (ms)                        |
| sag_release_ms | 50–1000   | 250.0   | Plate sag recovery time (ms)                      |
| output_transformer | 0–1   | 1       | Output coupling HP model (integer bool)           |
| even_trim      | 0–1       | 0.0     | Boost even harmonics (2nd/4th) post-curve         |
| output_gain    | 0.1–2.0   | 0.7     | Output level trim (triode adds gain)              |
| mix            | 0–1       | 0.6     | Dry/wet mix                                       |
| bypass_sag     | 0–1       | 0       | Debug: bypass plate sag (integer bool)            |

**Swift notes:**
- `triodeCurve`: the `pow(x, 1.5)` call is expensive per-sample. Approximate with:
  `x * sqrt(abs(x))` (equivalent for x ≥ 0) — cheaper and vectorisable with `vvsqrtf`.
  For the full buffer: compute `abs`, `sqrt`, multiply — three `vDSP` calls.
- `bias` shifts the quiescent operating point: replace `1.0/mu` in the triode formula
  with `bias / mu`. At `bias = 0.5` the tube is centred (symmetrical 2nd harmonic).
  At `bias = 0.3` it runs cold (more asymmetric, stronger 3rd harmonic).
- Sag state: two floats (`env`, `sagState`), persistent between `process()` calls.
  Convert `sag_attack_ms` and `sag_release_ms` to per-sample coefficients:
  `attackCoeff = 1 - exp(-1 / (sampleRate * sag_attack_ms / 1000))`.
- `even_trim`: after the triode curve, apply a gentle second-pass `waveFold` at very
  low drive (0.1–0.3) to enhance the even-harmonic content. This is a shortcut that
  avoids implementing a full harmonic analyser; sonically it approximates the
  extra 2nd harmonic of real tubes in push-pull circuits.
- At `mix = 1.0` (full wet) the output will be slightly louder than the input due
  to the gain of the triode curve. Use `output_gain = 0.7` as a default to compensate.
  Expose `output_gain` so the user can match levels manually.

---

### 4. Console Bus Accumulation -- Analog Signal Path Glue

**Technique:** Models the cumulative effect of a full mix passing through 24–48 channels
of analog hardware before reaching the master bus. Each channel contributes a small
amount of three things that are individually inaudible but collectively produce the
"glued" quality attributed to analog consoles:

**a) Slew-rate limiting (capacitive coupling)**
Every capacitor-coupled stage softens ultra-fast transients. A slew limiter constrains
the maximum rate of change of the signal:
```swift
// State: prev (persists between calls)
// Per sample:
let delta = input - prev
let limited = prev + clamp(delta, -slewRate, slewRate)
prev = limited
output = limited
```
At `slewRate = 1.0` (2× peak amplitude per sample) this is completely transparent.
At `slewRate = 0.92` it rounds transients audibly; `0.97–0.99` is the useful range.
Unlike a lowpass filter, slew limiting only affects the sharpest transients and
is otherwise perfectly transparent — this is what distinguishes it from EQ.

**b) Harmonic injection (summing bus distortion)**
The summing amplifier in an analog console adds a small amount of correlated even
harmonic content across the mix. Not the same as the tube or transformer models —
this is a much lower-level, more diffuse coloration. Model as a very gentle
`asymmetricSaturation` call with `drive = 1.05` and `asymmetry = 0.1` applied at
the end of the chain.

**c) HF air (open-reel / console transformer character)**
A gentle high-shelf boost at 12–18 kHz, ±2–4 dB. Many engineers describe "analog air"
as this very-high-frequency presence that gets slightly boosted by the combination
of transformer resonances and class-A output stages. Implemented as `BiquadFilter.highShelf`
(new primitive). At the master bus, `+2 dB` at 15 kHz is often all that is needed.

**d) Low-end density (console crosstalk / coupling)**
Adjacent channels in an analog console share a common ground plane; the result is
a tiny amount of low-frequency coupling that subtly reinforces bass energy. Model
as a one-pole lowpass of the *previous* output sample fed back in at a very low
level (`0.002–0.01`). This is a comb filter at subsonic frequencies — inaudible as
pitch, audible only as a slight thickness.

**Signal chain:**
1. Slew-rate limiter
2. Low-end density coupling feedback
3. Summing bus `asymmetricSaturation` at very low drive
4. HF air shelf boost
5. `softClip` ceiling guard (unity gain clamp only, `ceiling = 0.99`)
6. Dry/wet mix

**Parameters (10):**
| Parameter      | Range      | Default | Description                                      |
|----------------|------------|---------|--------------------------------------------------|
| slew_rate      | 0.85–1.0   | 0.97    | Max sample-to-sample change (1.0 = transparent)  |
| n_channels     | 8–64       | 32      | Simulated channel count (scales slew + coupling) |
| bus_drive      | 1.0–1.3    | 1.06    | Summing bus saturation drive                     |
| bus_asymmetry  | 0–0.3      | 0.08    | Summing bus saturation asymmetry                 |
| density_fb     | 0–0.02     | 0.005   | Low-end density feedback coefficient             |
| air_freq       | 8000–20000 | 14000.0 | Air shelf frequency (Hz)                         |
| air_gain_db    | -3–6       | 1.5     | Air shelf gain (dB)                              |
| air_q          | 0.5–2.0    | 0.7     | Air shelf Q                                      |
| mix            | 0–1        | 1.0     | Dry/wet mix (console is usually full wet)        |
| bypass_slew    | 0–1        | 0       | Debug: bypass slew limiter (integer bool)        |

**Swift notes:**
- `n_channels` scales the effective slew rate: `effectiveSlew = 1.0 - (1.0 - slew_rate) * n_channels / 32.0`.
  At `n_channels = 32` you get `slew_rate` exactly; at 64 channels the slew is twice
  as aggressive. This keeps the parameter meaningful regardless of session size.
- Slew state: one `Float` (`prev`) persisting between calls. Simplest state variable
  in the entire codebase.
- `density_fb`: maintain a one-sample delay buffer (one `Float`). Per sample:
  `output = input + density_fb * prev_output; prev_output = output`.
  This is a first-order IIR with coefficient `density_fb`. At 0.005 it is barely
  a filter; it contributes roughly +0.04 dB at DC. The accumulation across a full
  mix is what matters, not the per-sample value.
- Air shelf: use new `BiquadFilter.highShelf(freq:gain_dB:q:sampleRate:)` primitive.
  At `air_gain_db = 0` the shelf does nothing — the parameter can be used as a tone
  control beyond its "console character" purpose.
- The bus saturation uses existing `asymmetricSaturation(_:drive:asymmetry:)` directly.
  At `drive = 1.06`, `asymmetry = 0.08` the effect is subtle — run it in a loop 4
  times at 1/4 drive each to simulate accumulation across multiple stages if desired.
- This is the cheapest effect in this document. The full signal chain for `n_channels = 32`
  at 44100 Hz is: 1 clamp + 1 multiply-add + 1 tanh-based sat + 1 biquad = ~8 FLOPs/sample.
  Suitable for always-on use even on low-power devices.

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
