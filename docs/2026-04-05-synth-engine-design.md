# Native Swift Synth Engines -- Design Spec

**Goal:** Port the 5 Python synthesis engines to native Swift, define a `SynthEngine` protocol for pluggable engines per track, implement shared DSP primitives, and remove PythonKit entirely.

**Scope:** Synth engines and DSP primitives only. No UI changes (views talk to PatternView, not engines). No effects (reverb/delay deferred). The sequencer callback is untouched -- it reads pre-rendered samples regardless of how they were made.

---

## SynthEngine Protocol

```swift
protocol SynthEngine {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
}
```

- Value type (struct). Rendering is a pure function -- same params in, same audio out.
- `name`: technique-based ("PitchSweepDrum", "KarplusStrong")
- `subtitle`: character-based ("Analog kick", "Plucked string")
- `defaultParams` and `paramRanges`: drive the UI knobs automatically
- All parameters clamped to their declared ranges inside each engine

### Available Engines

```swift
enum SynthEngines {
    static let all: [any SynthEngine] = [
        PitchSweepDrum(),
        DualOscNoise(),
        MetallicPartials(),
        LayeredTransient(),
        KarplusStrong()
    ]

    static let defaultEngines: [String: any SynthEngine] = [
        "kick": PitchSweepDrum(),
        "snare": DualOscNoise(),
        "hihat": MetallicPartials(),
        "openhat": MetallicPartials(),
        "clap": LayeredTransient(),
        "bass": KarplusStrong()
    ]
}
```

### Track Integration

`TrackState` gains an `engine` property:

```swift
struct TrackState {
    var engine: any SynthEngine   // default assigned from SynthEngines.defaultEngines
    // ... existing fields
}
```

Switching engines: set `track.engine = KarplusStrong()`, SampleCache re-renders.

---

## Engine Naming

| Engine Struct | Subtitle | Default Track | Technique |
|---|---|---|---|
| `PitchSweepDrum` | Analog kick | kick | Pitch-dropping sine + KS burst + click + sub |
| `DualOscNoise` | Snare wire | snare | Two coupled sines + bandpass pink noise |
| `MetallicPartials` | Cymbal | hihat, openhat | Inharmonic sine partials at Bessel ratios + noise |
| `LayeredTransient` | Hand clap | clap | Staggered noise bursts + body resonance |
| `KarplusStrong` | Plucked string | bass | KS delay line + sub osc + pitch bend |

---

## DSP Primitives

Shared building blocks. All operate on `[Float]` arrays. No external dependencies.

### Filters (DSPFilters.swift)

Biquad filter using Robert Bristow-Johnson's Audio EQ Cookbook formulas. One struct, three modes:

```swift
struct BiquadFilter {
    enum FilterType { case lowpass, highpass, bandpass }
    
    mutating func process(_ input: [Float]) -> [Float]
    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> BiquadFilter
    static func highpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> BiquadFilter
    static func bandpass(center: Float, bandwidth: Float, sampleRate: Float) -> BiquadFilter
}
```

State variables `s1`, `s2` persist across calls for cascaded filtering. Replaces scipy `butter` + `sosfilt`.

### Envelopes (DSPEnvelope.swift)

```swift
func expDecayEnvelope(sampleCount: Int, decay: Float, sampleRate: Int) -> [Float]
```

Returns exponential decay curve. Used by all engines.

### Noise (DSPNoise.swift)

```swift
func whiteNoise(sampleCount: Int) -> [Float]
func pinkNoise(sampleCount: Int) -> [Float]
```

Pink noise uses Paul Kellet IIR coefficients (same algorithm as Python `_pink`).

### Saturation (DSPSaturation.swift)

```swift
func asymmetricSaturation(_ signal: inout [Float], drive: Float, asymmetry: Float)
func waveFold(_ signal: inout [Float], drive: Float)
func softClip(_ signal: inout [Float], ceiling: Float = 0.98)
```

In-place operations for efficiency.

### Karplus-Strong (DSPKarplus.swift)

```swift
func karplusStrong(frequency: Float, sampleCount: Int, sampleRate: Int,
                   feedback: Float, brightness: Float) -> [Float]
```

Delay line with one-pole lowpass in feedback loop. Below 80 Hz, falls back to additive synthesis (sine + odd harmonics).

### Utilities (DSPUtils.swift)

```swift
func normalize(_ signal: inout [Float])
func mix(_ a: [Float], _ b: [Float], level: Float) -> [Float]
func ramp(from: Float, to: Float, count: Int) -> [Float]
```

---

## Engine Signal Chains

Ported directly from Python. Same parameters, same ranges, same defaults.

### PitchSweepDrum (12 params)

1. Sine oscillator with exponential pitch sweep (body_freq down to body_freq/pitch_drop)
2. Short Karplus-Strong burst for membrane texture
3. Bandpass filtered noise click transient at click_tone
4. Sub-bass sine oscillator
5. Asymmetric saturation + drive
6. Highpass filter to remove DC

### DualOscNoise (10 params)

1. Two sine oscillators at head_freq and head_freq2, phase-coupled
2. Shell body mode (low sine burst)
3. Pink noise -> bandpass at wire_tone -> exponential envelope
4. Mix heads + wire + body
5. Drive + wave-folding

### MetallicPartials (7 params)

1. N sine partials at inharmonic frequency ratios from base_freq
2. Each partial has independent exponential decay
3. Pink noise -> bandpass (noise_color controls bandwidth)
4. Plate mode resonance
5. Drive
6. Exponential amplitude envelope

### LayeredTransient (7 params)

1. N white noise bursts, each offset by spread_ms milliseconds
2. Each layer has exponential decay (layer_decay)
3. Body resonance: bandpass filtered sine burst at body_freq
4. Mix layers + body
5. Drive + wave-folding

### KarplusStrong (11 params)

1. KS delay line with brightness filter (frequency from note_hz param or bass note)
2. Below 80 Hz: additive synthesis fallback
3. Pitch bend on attack (exponential sweep)
4. Sub-bass sine oscillator
5. Odd harmonic partials
6. Lowpass filter at lp_cutoff
7. Asymmetric saturation + drive
8. Body decay envelope

---

## SampleCache Changes

Currently calls `AudioBridge.renderHit()` via PythonKit. After this work:

```swift
// Before (Python):
func renderHit(track: String, params: [String: Double]) -> [Float]? {
    bridge.renderHit(track: track, params: params)  // PythonKit call
}

// After (Swift):
func renderHit(track: TrackState, note: String = "C2") -> [Float]? {
    var params = track.engine.defaultParams
    // merge user params on top
    for (k, v) in userParams[track.name] ?? [:] { params[k] = v }
    // bass gets note frequency
    if track.name == "bass" {
        params["note_hz"] = Const.bassNotes[note] ?? 65.41
    }
    let samples = track.engine.render(
        sampleCount: Const.sampleRate,  // 1 second max hit length
        sampleRate: Const.sampleRate,
        params: params
    )
    return trimSilence(samples)
}
```

No Python, no thread synchronization, no PythonKit.

---

## What Gets Deleted

- `Sources/GroovyBox/AudioBridge.swift` -- entire file
- `Sources/GroovyBox/Resources/python/synths.py`
- `Sources/GroovyBox/Resources/python/fx.py`
- `Sources/GroovyBox/Resources/` directory (empty after deletion)
- PythonKit dependency from `Package.swift`
- Python env var setup from `GroovyBoxApp.swift`

## What Gets Modified

- `Sources/GroovyBox/Sequencer/SampleCache.swift` -- render via Swift engines
- `Sources/GroovyBox/Sequencer/SequencerPattern.swift` -- add engine to TrackState
- `Sources/GroovyBox/Sequencer/PatternView.swift` -- expose engine/defaults from engine
- `Sources/GroovyBox/Sequencer/SequencerEngine.swift` -- remove bridge, init defaults from engines
- `Package.swift` -- remove PythonKit
- `GroovyBoxApp.swift` -- remove Python setup

## What Gets Created

```
Sources/GroovyBox/DSP/
  DSPFilters.swift
  DSPEnvelope.swift
  DSPNoise.swift
  DSPSaturation.swift
  DSPKarplus.swift
  DSPUtils.swift
Sources/GroovyBox/SynthEngines/
  SynthEngine.swift
  PitchSweepDrum.swift
  DualOscNoise.swift
  MetallicPartials.swift
  LayeredTransient.swift
  KarplusStrong.swift
Tests/GroovyBoxTests/
  DSPTests.swift
  SynthEngineTests.swift
```

## What Stays Untouched

- All SwiftUI views (talk to PatternView, not engines)
- `SequencerCallback.swift` (reads pre-rendered samples)
- `RhythmGenerator.swift`
- `GroovyTheme.swift`

---

## Testing Strategy

**DSP primitive tests:**
- BiquadFilter: lowpass at 1kHz should attenuate 4kHz signal
- Pink noise: verify spectral slope (power decreases with frequency)
- Exponential envelope: verify decay rate matches parameter
- KarplusStrong: output length matches sampleCount, non-silent

**Engine tests:**
- Each engine renders non-silent output with default params
- Each engine respects sampleCount (returns correct length)
- Each engine clamps out-of-range params
- Parameter names in defaultParams match paramRanges keys
- Compare output character against Python originals (manual listening)

**Integration tests:**
- SampleCache renders hits without Python
- Switching engine on a track triggers re-render
- App launches without PythonKit
