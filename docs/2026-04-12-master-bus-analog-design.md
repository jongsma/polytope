# Master Bus Analog Emulation -- Design Spec

Phase 4 of v0.6 (Effects). Adds 4 analog emulation effects to the master bus
chain: Tape Machine, Transformer Saturation, Valve Amplifier, and Console Bus
Accumulation. These slot into the existing `MasterBusChain` between the
compressor and limiter built in phase 1.

All 4 effects implement the existing `MasterBusEffect` protocol from
`Sources/GroovyBox/DSP/MasterBusEffect.swift`. Reference for the DSP techniques
is `MASTER_BUS_EFFECTS.md` in the repo root.

---

## Chain Order

```
Compressor -> Tape -> Transformer -> Valve -> Console Bus -> Limiter
```

This mirrors the physical signal flow of a classic recording studio:
- **Dynamics first** (compressor) -- tame transients before the coloration chain
- **Tape** -- record to tape machine, introducing hysteresis + wow/flutter
- **Transformer** -- play through channel strip input transformers
- **Valve** -- tube mix amp coloration
- **Console Bus** -- final summing bus glue (slew, HF air, density)
- **Limiter** -- safety ceiling

The 4 new effects sit inside the existing `MasterBusChain.effects` array.

---

## New Shared DSP Primitives

### BiquadFilter.peak

Audio EQ Cookbook peaking EQ biquad. Used by Tape for the head bump.

```swift
static func peak(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
    var f = BiquadFilter()
    let A  = pow(10, gain_dB / 40)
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

### BiquadFilter.highShelf

Audio EQ Cookbook high shelf biquad. Used by Console Bus for HF air.

```swift
static func highShelf(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
    var f = BiquadFilter()
    let A     = pow(10, gain_dB / 40)
    let w0    = 2 * Float.pi * freq / sampleRate
    let alpha = sin(w0) / (2 * q)
    let cosw0 = cos(w0)
    let sqA   = sqrt(A)
    let a0    = (A + 1) - (A - 1) * cosw0 + 2 * sqA * alpha
    f.b0 =  A * ((A + 1) + (A - 1) * cosw0 + 2 * sqA * alpha) / a0
    f.b1 = -2 * A * ((A - 1) + (A + 1) * cosw0)                / a0
    f.b2 =  A * ((A + 1) + (A - 1) * cosw0 - 2 * sqA * alpha)  / a0
    f.a1 =  2 * ((A - 1) - (A + 1) * cosw0)                    / a0
    f.a2 =  ((A + 1) - (A - 1) * cosw0 - 2 * sqA * alpha)      / a0
    return f
}
```

### EnvelopeFollower

Simple fast-attack / slow-release AM envelope detector. Used by Valve
(plate sag) and Tape (flutter transient coupling).

```swift
struct EnvelopeFollower {
    var state: Float = 0
    mutating func process(_ x: Float, attackCoeff: Float, releaseCoeff: Float) -> Float {
        let a = abs(x)
        let coeff = a > state ? attackCoeff : releaseCoeff
        state += (a - state) * coeff
        return state
    }
    mutating func reset() { state = 0 }
}

// Helper: convert time in ms to one-pole coefficient
func envCoeff(timeMs: Float, sampleRate: Float) -> Float {
    return 1 - exp(-1 / (sampleRate * timeMs / 1000))
}
```

Lives in `Sources/GroovyBox/DSP/DSPEnvelope.swift`.

---

## Effect 1: Tape Machine

Models a reel-to-reel tape recorder: Jiles-Atherton hysteresis saturation,
head bump peaking EQ, wow/flutter time modulation, and pink noise floor.

### Signal Chain

1. Input highpass at 20 Hz (subsonic removal)
2. Hysteresis saturation (Jiles-Atherton model) -- the core nonlinearity
3. Head bump peaking EQ at speed-dependent frequency
4. Wow + flutter time modulation via circular buffer with fractional read
5. Pink noise injection scaled by `noise_floor`
6. Output soft clip at 0.98 (safety)
7. Dry/wet mix

### Hysteresis Model

```swift
// State: M (magnetisation), H_prev (previous applied field)
// Per sample:
let H     = input * drive
let dH    = H - H_prev
let M_an  = langevin(H, a: saturation_a)
let delta: Float = dH >= 0 ? 1.0 : -1.0
let denom = saturation_k * delta - alpha_jA * (M_an - M)
let dM    = denom != 0 ? (M_an - M) / denom * dH : 0
M        += dM
let output = M
H_prev    = H

// langevin helper
func langevin(_ x: Float, a: Float) -> Float {
    guard abs(x) > 1e-5 else { return x / (3 * a) }  // linear approximation near zero
    let xa = x / a
    return 1 / tanh(xa) - a / x
}
```

Fixed constant `alpha_jA = 0.02` (interdomain coupling). Not exposed.

### Head Bump

Single `BiquadFilter.peak` at speed-dependent center frequency:
- 7.5 ips -> 60 Hz
- 15 ips -> 120 Hz
- 30 ips -> 240 Hz

Q fixed at 1.0. Gain controlled by `head_bump` param (0-8 dB).

### Wow and Flutter

Circular buffer of 500 ms at init. Two LFOs (wow at 0.5-2 Hz, flutter at
8-15 Hz) modulate a fractional read offset. Linear interpolation across the
two nearest samples.

### Parameters (8)

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| tape_drive | 0.5-4.0 | 1.5 | DRIVE |
| tape_sat_a | 0.1-2.0 | 0.5 | SAT A |
| tape_sat_k | 0.1-5.0 | 1.2 | SAT K |
| tape_head_bump | 0-8 (dB) | 3.0 | HEAD |
| tape_wow | 0-0.02 | 0.003 | WOW |
| tape_flutter | 0-0.01 | 0.001 | FLUTTER |
| tape_noise | 0-0.05 | 0.004 | NOISE |
| tape_mix | 0-1 | 0.85 | MIX |

Discrete: `tape_speed` (0=7.5ips, 1=15ips, 2=30ips, default 1).

Also a `tape_bypass` flag (0 or 1).

### State

- `M: Float` -- magnetisation
- `H_prev: Float` -- previous applied field
- `wowPhase: Float`, `flutterPhase: Float` -- LFO phases
- `circBuffer: CircularBuffer` -- ~500 ms for wow/flutter
- `headBump: BiquadFilter` L + R
- `inputHP: BiquadFilter` L + R (20 Hz)
- `outputHP: BiquadFilter` L + R (30 Hz, post-sat DC removal)
- `flutterEnv: EnvelopeFollower` -- for transient-coupled flutter (fixed on)

---

## Effect 2: Transformer Saturation

Models the magnetic core of an audio transformer (Neve 1073, API 2520, SSL
bus transformer). Physically distinct from tape: transformers saturate
low-frequency content first because core flux is the integral of input
voltage.

### Signal Chain

1. Input highpass at `xform_hp` (transformer coupling rolloff)
2. Flux integration -> nonlinear core saturation -> differentiation
3. Even-harmonic bandpass shelf (200-800 Hz)
4. Self-resonance bandpass injection (only above threshold)
5. Soft clip ceiling guard
6. Dry/wet mix

### Flux Model

```swift
// State: flux (persists between calls)
// Per sample:
let dt = 1.0 / Float(sampleRate)
flux += input * dt
flux = fluxSaturate(flux, sat: saturation)
let output = (flux - flux_prev) * Float(sampleRate)  // differentiate (= / dt)
flux_prev = flux
flux *= (1 - flux_leak)  // slight bleed

func fluxSaturate(_ x: Float, sat: Float) -> Float {
    let x2 = x * x
    return x * (1 - sat * x2 * (1 - sat * x2 * 0.333))
}
```

The output gain is already reasonable because we multiply by `sampleRate` to
compensate for the `dt` in the integrator.

### Parameters (7)

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| xform_drive | 0.5-4.0 | 1.8 | DRIVE |
| xform_sat | 0-1 | 0.4 | SAT |
| xform_hp | 10-120 (Hz) | 30.0 | HP |
| xform_resonance | 0-0.3 | 0.05 | RESO |
| xform_harmonic | 0-1 | 0.3 | HARM |
| xform_flux_leak | 0-0.05 | 0.001 | LEAK |
| xform_mix | 0-1 | 0.7 | MIX |

Discrete: `xform_core` (0=Neve, 1=API, 2=Vintage, 3=Custom, default 0).

Also a `xform_bypass` flag.

### State

- `flux: Float`, `flux_prev: Float` L + R
- `hp: BiquadFilter` L + R
- `harmonicShelf: BiquadFilter` L + R
- `resonantBP: BiquadFilter` L + R
- `resonanceEnv: EnvelopeFollower`

---

## Effect 3: Valve Amplifier

Models a triode vacuum tube gain stage (12AX7, EF86, etc) with the
Child-Langmuir 3/2 power law transfer curve plus plate sag (power supply
compression).

### Signal Chain

1. Input highpass at 20 Hz (coupling cap)
2. Triode transfer curve (3/2 power, push-pull approximation)
3. Plate sag gain reduction
4. Output transformer model (single-pole HP at 30 Hz)
5. Even-harmonic trim (optional waveFold at low drive)
6. Output gain
7. Dry/wet mix

### Triode Curve

```swift
func triodeCurve(_ x: Float, mu: Float, drive: Float, bias: Float) -> Float {
    let vgk = x * drive
    let pos = max(vgk + bias / mu, 0)
    let neg = max(-vgk + bias / mu, 0)
    // Differential push-pull approximation
    return pow(pos, 1.5) - pow(neg, 1.5)
}
```

Optimization: for per-buffer use, we can approximate `pow(x, 1.5)` as
`x * sqrt(abs(x))` (equivalent for `x >= 0`) using `vvsqrtf` + multiply.
Sample-accurate enough for this use case.

### Plate Sag

```swift
// State: env, sagState
env += (abs(input) - env) * envAttackCoeff
sagState += (env - sagState) * sagAttackCoeff
let sagGain = 1.0 / (1.0 + sag_amount * sagState)
output *= sagGain
```

Envelope follower: fast attack (0.5 ms), slow release (50 ms). Sag
attack/release from params.

### Parameters (8)

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| valve_drive | 0.5-6.0 | 2.0 | DRIVE |
| valve_bias | 0.3-0.8 | 0.5 | BIAS |
| valve_sag_amt | 0-1 | 0.3 | SAG AMT |
| valve_sag_atk | 1-50 (ms) | 10.0 | SAG ATK |
| valve_sag_rel | 50-1000 (ms) | 250.0 | SAG REL |
| valve_even | 0-1 | 0.0 | EVEN |
| valve_out_gain | 0.1-2.0 | 0.7 | OUT |
| valve_mix | 0-1 | 0.6 | MIX |

Discrete: `valve_tube` (0=12AX7(mu=100), 1=12AU7(mu=20), 2=EF86(mu=200), 3=6SL7(mu=70), 4=Custom(mu=100), default 0).

Also a `valve_bypass` flag.

### State

- `env: Float`, `sagState: Float` (one pair per channel for stereo independence)
- `inputHP: BiquadFilter` L + R (20 Hz)
- `outputHP: BiquadFilter` L + R (30 Hz)

---

## Effect 4: Console Bus Accumulation

Models 24-48 channels worth of analog console glue: slew limiting, summing
bus distortion, HF air, and low-end density coupling. The cheapest effect
in this set but most immediately musical.

### Signal Chain

1. Slew-rate limiter -- caps max sample-to-sample change
2. Low-end density feedback (1-sample IIR with tiny coefficient)
3. Summing bus `asymmetricSaturation` at low drive
4. HF air high-shelf boost
5. Soft clip ceiling guard
6. Dry/wet mix

### Slew Limiter

```swift
let delta = input - prev
let limited = prev + max(-slewRate, min(slewRate, delta))
prev = limited
output = limited
```

Effective slew rate scales with channel count:
```
effectiveSlew = 1.0 - (1.0 - slew_rate) * n_channels / 32.0
```

### Parameters (7 + channel count)

| Key | Range | Default | UI Label |
|-----|-------|---------|----------|
| bus_slew | 0.85-1.0 | 0.97 | SLEW |
| bus_channels | 8-64 | 32 | CH |
| bus_drive | 1.0-1.3 | 1.06 | DRIVE |
| bus_asym | 0-0.3 | 0.08 | ASYM |
| bus_density | 0-0.02 | 0.005 | DENS |
| bus_air_freq | 8000-20000 (Hz) | 14000 | AIR FQ |
| bus_air_gain | -3 to 6 (dB) | 1.5 | AIR DB |
| bus_mix | 0-1 | 1.0 | MIX |

Also a `bus_bypass` flag.

### State

- `slewPrev: Float` L + R
- `densityPrev: Float` L + R
- `airShelf: BiquadFilter` L + R

---

## Chain Integration

**SequencerEngine** already owns `masterBusChain`. Update its initialization:

```swift
masterBusChain.effects = [
    BusCompressor(),
    TapeMachine(sampleRate: Const.sampleRate),
    TransformerSaturation(sampleRate: Const.sampleRate),
    ValveAmplifier(sampleRate: Const.sampleRate),
    ConsoleBusAccumulation(sampleRate: Const.sampleRate),
    BusLimiter()
]
```

New method:

```swift
func setAnalogParams(_ params: [String: Double]) {
    // Merge into existing chain.params (do not replace -- dynamics params coexist)
    for (key, value) in params {
        masterBusChain.params[key] = value
    }
    // Update bypass flags on each effect instance
    for effect in masterBusChain.effects {
        switch effect {
        case is TapeMachine:
            effect.bypass = (params["tape_bypass"] ?? 0) > 0.5
        case is TransformerSaturation:
            effect.bypass = (params["xform_bypass"] ?? 0) > 0.5
        case is ValveAmplifier:
            effect.bypass = (params["valve_bypass"] ?? 0) > 0.5
        case is ConsoleBusAccumulation:
            effect.bypass = (params["bus_bypass"] ?? 0) > 0.5
        default:
            break
        }
    }
}
```

**Note on params dict merging:** the existing `setDynamicsParams` replaces
`masterBusChain.params` wholesale. To avoid clobbering the analog params,
both `setDynamicsParams` and `setAnalogParams` must be updated to merge
their respective keys rather than replace. This is a small refactor to
`SequencerEngine.swift`.

---

## UI Integration

4 new sections in the master-mode horizontal ScrollView in `FXPanel.swift`,
after the existing DYNAMICS section: TAPE, XFORM, VALVE, BUS.

Each section has:
- Toggle button (bypass) with section name label
- Discrete menu where applicable (SPEED / CORE / TUBE)
- Row of ~6-8 knobs from the curated set above

Callback: `onAnalogChanged: ([String: Double]) -> Void` threaded through
FXPanel -> EditorPanel -> ContentView -> `engine.setAnalogParams()`.

Same pattern as the existing `onDynamicsChanged` callback.

Because all 4 effects share one callback (`setAnalogParams`), a single
`pushAnalogState()` method in FXPanel assembles the full param dict for all
4 sections and pushes it. Per-section bypass toggles set `tape_bypass`,
`xform_bypass`, etc. to 1 or 0 in the dict.

---

## Files

| File | Purpose |
|------|---------|
| `Sources/GroovyBox/DSP/DSPFilters.swift` | Add `peak`, `highShelf` statics |
| `Sources/GroovyBox/DSP/DSPEnvelope.swift` | Add `EnvelopeFollower` struct + `envCoeff` helper |
| `Sources/GroovyBox/DSP/TapeMachine.swift` | Tape hysteresis + head bump + wow/flutter |
| `Sources/GroovyBox/DSP/TransformerSaturation.swift` | Flux integration model |
| `Sources/GroovyBox/DSP/ValveAmplifier.swift` | Triode curve + plate sag |
| `Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift` | Slew + density + air shelf |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Chain init, setAnalogParams, merge fix for setDynamicsParams |
| `Sources/GroovyBox/Views/FXPanel.swift` | 4 new master-bus FX sections |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Thread callback |
| `Sources/GroovyBox/ContentView.swift` | Wire to engine |
| `Tests/GroovyBoxTests/MasterBusTests.swift` | Extend with tests for 4 new effects |

---

## Test Plan

**Per effect (all 4):**
- Output differs from input when active and drive > 1
- Bypass = true -> output equals input
- mix = 0 -> output equals input
- No NaN/Inf at extreme parameter combinations
- Effect-specific behavior:
  - **Tape**: hysteresis state persists between buffers (output depends on history)
  - **Transformer**: low frequencies saturate before high frequencies at same input level
  - **Valve**: plate sag reduces gain on sustained loud content
  - **Console Bus**: slew limiter bounds sample-to-sample delta

**Integration:**
- Full chain (Compressor -> 4 analog -> Limiter) produces bounded output
- All bypasses on -> output equals compressor+limiter only
- Chain order effects: tape+transformer differs from transformer+tape (non-commutative)

**Primitives:**
- `BiquadFilter.peak` produces expected gain at center frequency
- `BiquadFilter.highShelf` produces expected gain above corner frequency
- `EnvelopeFollower` attack is faster than release on transient input
