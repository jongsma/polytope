# Master Bus Dynamics -- Design Spec

Phase 1 of v0.6 (Effects). Adds an SSL-style bus compressor with parallel
compression (NY mix) and a soft-knee brickwall limiter to the master bus.

---

## MasterBusEffect Protocol

```swift
protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// Process stereo buffers in-place. Zero allocations on the audio thread.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
}
```

- Class-only (`AnyObject`) -- effects hold persistent state (envelope followers,
  sidechain history) that must survive between audio callback invocations.
- Stereo in-place -- matches the pipeline's pre-allocated `masterL`/`masterR`
  buffers. No per-call allocations.
- `[String: Double]` params -- same convention as synth engines. The UI drives
  any effect uniformly through this dictionary.
- `Float` signal path, matching the existing vDSP pipeline.

---

## MasterBusChain

Owns the ordered effect chain and is called from the audio callback:

```swift
class MasterBusChain {
    var effects: [MasterBusEffect] = []
    var params: [String: Double] = [:]

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        for effect in effects {
            if !effect.bypass {
                effect.process(left: &left, right: &right,
                              frameCount: frameCount, sampleRate: sampleRate,
                              params: params)
            }
        }
    }
}
```

`SequencerEngine` creates the chain at init with `[BusCompressor(), BusLimiter()]`.
Later phases (delay, reverb, analog emulation) add effects to the chain.

Chain order for full v0.6: Compressor -> Limiter -> (later: Tape -> Transformer
-> Valve -> Console Bus).

Parameter flow: the UI writes to `MasterBusChain.params` on the main thread.
The audio callback reads it. `Double` reads/writes are atomic on arm64 -- no
locks needed, same pattern as the existing `FXState`.

---

## BusCompressor -- SSL-Style Feedforward

### Detection Circuit

Linked stereo sidechain: `sidechain = max(abs(L), abs(R))` per sample. No image
shift -- both channels receive identical gain reduction.

Envelope follower with separate attack and release coefficients:
```
coeff = sidechain > envelope ? attackCoeff : releaseCoeff
envelope += (sidechain - envelope) * coeff
```

Coefficients derived from time constants:
```
attackCoeff  = 1 - exp(-1 / (sampleRate * attack_ms / 1000))
releaseCoeff = 1 - exp(-1 / (sampleRate * release_ms / 1000))
```

### Auto-Release (SSL Character)

When release is set to 0 (AUTO), dual time constants run in parallel:
- Fast envelope: 50ms release -- recovers quickly after transients
- Slow envelope: program-dependent, scales with ratio (base 200ms * ratio/4) --
  holds gain reduction during sustained compression

The effective envelope is `max(fastEnv, slowEnv)`. This produces the SSL 4000
behavior: fast enough to breathe on drums, slow enough to avoid pumping on
sustained material.

### Gain Computation

Hard knee (SSL character):
```
dB_input = 20 * log10(max(envelope, 1e-6))
dB_over  = max(0, dB_input - threshold)
dB_gain  = dB_over * (1 - 1/ratio)
gain     = pow(10, -dB_gain/20) * makeup_linear
```

Use `vDSP` where possible for the per-frame gain application:
- `vDSP_vsmul` for applying uniform gain across the buffer when gain is stable
- Per-sample gain smoothing (1-pole) to avoid zipper noise on fast gain changes

### Parallel Compression (NY Mix)

Applied after gain reduction:
```
output = dry * (1 - mix) + compressed * mix
```

Implementation: before applying gain, copy the input to a temp buffer (use
the pipeline's pre-allocated scratch buffers). After compression, blend with
`vDSP_vsmul` + `vDSP_vadd`.

At `mix = 1.0`: normal compressor. At `mix = 0.3-0.5`: classic NY parallel
compression -- dry transients punch through, compressed signal fills the body.

### Parameters

| Parameter      | Range         | Default | UI Label  |
|----------------|---------------|---------|-----------|
| comp_threshold | -40 to 0 dB   | -12     | THRESHOLD |
| comp_ratio     | 1 to 20       | 4       | RATIO     |
| comp_attack    | 0.1 to 30 ms  | 3       | ATTACK    |
| comp_release   | 0 to 1200 ms  | 0 (auto)| RELEASE   |
| comp_makeup    | 0 to 20 dB    | 0       | MAKEUP    |
| comp_mix       | 0 to 1        | 1.0     | MIX       |

### State

Persistent between `process()` calls:
- `envelope: Float` -- main detection envelope
- `slowEnvelope: Float` -- slow release envelope (for auto-release)

---

## BusLimiter -- Soft-Knee Brickwall

A safety ceiling after the compressor. Catches peaks the compressor misses or
that makeup gain introduces. Replaces the current `softClip` call. This is a
safety guard, not a creative tool -- the compressor handles dynamics shaping.

### Detection

Same linked stereo detection: `max(abs(L), abs(R))`.
- Attack: ~0.1ms (essentially instant)
- Release: 50ms fixed exponential -- fast enough to recover between drum hits,
  slow enough to avoid distortion on sustained material

### Gain Curve

Soft knee around the ceiling (3 dB knee width, fixed):
```
if dB_input < ceiling - 1.5:
    gain = 1.0                              // no reduction
elif dB_input > ceiling + 1.5:
    gain = dB_to_linear(ceiling) / linear   // full limiting
else:
    quadratic interpolation across knee     // smooth transition
```

Ratio ramps from 1:1 to inf:1 across the knee. Zero latency -- no lookahead
buffer, no pipeline delay.

### Parameters

| Parameter    | Range        | Default | UI Label |
|--------------|--------------|---------|----------|
| lim_ceiling  | -3 to 0 dB   | -0.3    | CEILING  |

### State

- `envelope: Float` -- detection envelope

---

## UI: DynamicsPanel

A new section in the master area, alongside the existing master FX controls.
8 controls using the existing `KnobView`:

THRESHOLD | RATIO | ATTACK | RELEASE | MAKEUP | MIX | CEILING | BYPASS

Same layout pattern as the per-track FX knobs. BYPASS is a toggle button,
the rest are knobs. RELEASE displays "AUTO" when set to 0.

---

## Integration

### SequencerCallback Changes

The master bus pass (pass 4) currently ends with:
```swift
softClip(&masterL, ceiling: 0.98)
softClip(&masterR, ceiling: 0.98)
```

This is replaced with:
```swift
masterBusChain.process(left: &masterL, right: &masterR,
                       frameCount: frameCount, sampleRate: sampleRate)
```

The limiter with default ceiling -0.3 dB (~0.966 linear) provides equivalent
protection to the old `softClip(ceiling: 0.98)`.

### SequencerEngine Changes

- Owns a `MasterBusChain` instance, initialized with `[BusCompressor(), BusLimiter()]`
- Passes `masterBusChain` to the audio callback closure
- Exposes params for UI binding

### vDSP Usage

- Gain application: `vDSP_vsmul` for per-buffer scaling
- Parallel mix: `vDSP_vsmsma` or `vDSP_vsmul` + `vDSP_vadd` for dry/wet blend
- Envelope detection: `vDSP_maxmgv` for peak detection across a block
  (optional optimization -- per-sample detection is the baseline for accuracy)
- Abs values: `vDSP_vabs` for sidechain signal preparation

---

## Files

| File | Purpose |
|------|---------|
| `Sources/GroovyBox/DSP/MasterBusEffect.swift` | Protocol definition |
| `Sources/GroovyBox/DSP/BusCompressor.swift` | SSL-style feedforward compressor |
| `Sources/GroovyBox/DSP/BusLimiter.swift` | Soft-knee brickwall limiter |
| `Sources/GroovyBox/DSP/MasterBusChain.swift` | Chain orchestrator |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Replace softClip with chain |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Owns MasterBusChain instance |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | UI for 8 controls |
| `Tests/GroovyBoxTests/MasterBusTests.swift` | Compressor + limiter tests |

---

## Test Plan

- Compressor with ratio 1:1 is unity gain (passthrough)
- Compressor reduces gain when signal exceeds threshold
- Higher ratio produces more gain reduction at same threshold
- Makeup gain compensates for gain reduction
- Mix=0 produces dry signal (no compression)
- Mix=0.5 blends dry and compressed (parallel compression)
- Auto-release adapts to signal dynamics (fast vs slow material)
- Limiter clamps peaks at ceiling
- Limiter is transparent below ceiling (no gain change)
- Full chain: compressor -> limiter produces bounded output
- Bypass skips processing, output equals input
- No NaN/Inf at extreme parameter combinations
