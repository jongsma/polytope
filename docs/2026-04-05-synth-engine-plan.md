# Native Swift Synth Engines -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Port the 5 Python synthesis engines to native Swift with a pluggable `SynthEngine` protocol, implement shared DSP primitives, and remove PythonKit entirely.

**Architecture:** Each engine is a stateless struct conforming to `SynthEngine`. Shared DSP primitives (filters, envelopes, noise, saturation) live in a `DSP/` module. `SampleCache` calls Swift engines directly instead of going through PythonKit. `AudioBridge` and Python resources are deleted.

**Tech Stack:** Swift 6, AVFoundation, no external dependencies

**Spec:** `docs/2026-04-05-synth-engine-design.md`
**Python reference:** `Sources/GroovyBox/Resources/python/synths.py`

---

## File Structure

```
Sources/GroovyBox/
  DSP/
    DSPFilters.swift          # Biquad lowpass, highpass, bandpass
    DSPEnvelope.swift         # Exponential decay envelope
    DSPNoise.swift            # White noise, pink noise
    DSPSaturation.swift       # Asymmetric saturation, wave-folding, soft clip
    DSPKarplus.swift          # Karplus-Strong synthesis
    DSPUtils.swift            # Normalize, mix, ramp
  SynthEngines/
    SynthEngine.swift         # Protocol + SynthEngines registry
    PitchSweepDrum.swift      # Kick engine
    DualOscNoise.swift        # Snare engine
    MetallicPartials.swift    # HiHat/OpenHat engine
    LayeredTransient.swift    # Clap engine
    KarplusStrongEngine.swift # Bass engine
  Sequencer/
    SampleCache.swift         # Modify: use Swift engines
    SequencerPattern.swift    # Modify: add engine to TrackState
    SequencerEngine.swift     # Modify: remove AudioBridge
    PatternView.swift         # Modify: load defaults from engines
Tests/GroovyBoxTests/
  DSPTests.swift              # DSP primitive tests
  SynthEngineTests.swift      # Engine protocol + render tests
```

---

## Task 1: DSP Primitives -- Filters

**Files:**
- Create: `Sources/GroovyBox/DSP/DSPFilters.swift`
- Create: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Write filter tests**

```swift
// Tests/GroovyBoxTests/DSPTests.swift
import Testing
@testable import GroovyBox

@Suite("DSP Tests")
struct DSPTests {

    @Test("Lowpass filter attenuates high frequencies")
    func lowpassFilter() {
        let sr: Float = 44100
        // Generate 100Hz sine (should pass) and 8000Hz sine (should be attenuated)
        let n = 4410 // 0.1 seconds
        let t = (0..<n).map { Float($0) / sr }
        let low = t.map { sin(2 * .pi * 100 * $0) }
        let high = t.map { sin(2 * .pi * 8000 * $0) }

        var lpLow = BiquadFilter.lowpass(cutoff: 1000, sampleRate: sr)
        var lpHigh = BiquadFilter.lowpass(cutoff: 1000, sampleRate: sr)

        let filteredLow = lpLow.process(low)
        let filteredHigh = lpHigh.process(high)

        let rmsLow = sqrt(filteredLow.map { $0 * $0 }.reduce(0, +) / Float(n))
        let rmsHigh = sqrt(filteredHigh.map { $0 * $0 }.reduce(0, +) / Float(n))

        // Low freq should pass through mostly unchanged, high should be attenuated
        #expect(rmsLow > 0.3)
        #expect(rmsHigh < 0.1)
    }

    @Test("Highpass filter attenuates low frequencies")
    func highpassFilter() {
        let sr: Float = 44100
        let n = 4410
        let t = (0..<n).map { Float($0) / sr }
        let low = t.map { sin(2 * .pi * 50 * $0) }

        var hp = BiquadFilter.highpass(cutoff: 500, sampleRate: sr)
        let filtered = hp.process(low)

        let rms = sqrt(filtered.map { $0 * $0 }.reduce(0, +) / Float(n))
        #expect(rms < 0.15)
    }
}
```

- [ ] **Step 2: Create DSPFilters.swift**

```swift
// Sources/GroovyBox/DSP/DSPFilters.swift
import Foundation

struct BiquadFilter {
    enum FilterType {
        case lowpass
        case highpass
        case bandpass
    }

    private var b0: Float = 0, b1: Float = 0, b2: Float = 0
    private var a1: Float = 0, a2: Float = 0
    private var x1: Float = 0, x2: Float = 0
    private var y1: Float = 0, y2: Float = 0

    // Robert Bristow-Johnson Audio EQ Cookbook formulas
    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        f.b0 = ((1 - cosw0) / 2) / a0
        f.b1 = (1 - cosw0) / a0
        f.b2 = ((1 - cosw0) / 2) / a0
        f.a1 = (-2 * cosw0) / a0
        f.a2 = (1 - alpha) / a0
        return f
    }

    static func highpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        f.b0 = ((1 + cosw0) / 2) / a0
        f.b1 = (-(1 + cosw0)) / a0
        f.b2 = ((1 + cosw0) / 2) / a0
        f.a1 = (-2 * cosw0) / a0
        f.a2 = (1 - alpha) / a0
        return f
    }

    static func bandpass(center: Float, bandwidth: Float, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let w0 = 2 * Float.pi * min(center, sampleRate * 0.49) / sampleRate
        let bw = max(bandwidth, 10)
        let q = center / bw
        let alpha = sin(w0) / (2 * max(q, 0.1))
        let a0 = 1 + alpha
        f.b0 = alpha / a0
        f.b1 = 0
        f.b2 = -alpha / a0
        f.a1 = (-2 * cos(w0)) / a0
        f.a2 = (1 - alpha) / a0
        return f
    }

    mutating func process(_ input: [Float]) -> [Float] {
        var output = [Float](repeating: 0, count: input.count)
        for i in 0..<input.count {
            let x0 = input[i]
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            output[i] = y0
        }
        return output
    }

    mutating func processSample(_ x0: Float) -> Float {
        let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x0
        y2 = y1; y1 = y0
        return y0
    }

    mutating func reset() {
        x1 = 0; x2 = 0; y1 = 0; y2 = 0
    }
}
```

- [ ] **Step 3: Run tests**

Run: `swift test --filter DSPTests`
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/DSPFilters.swift Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: add BiquadFilter DSP primitive with lowpass, highpass, bandpass"
```

---

## Task 2: DSP Primitives -- Envelope, Noise, Saturation, Utils

**Files:**
- Create: `Sources/GroovyBox/DSP/DSPEnvelope.swift`
- Create: `Sources/GroovyBox/DSP/DSPNoise.swift`
- Create: `Sources/GroovyBox/DSP/DSPSaturation.swift`
- Create: `Sources/GroovyBox/DSP/DSPUtils.swift`
- Modify: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Add tests to DSPTests.swift**

```swift
// Add to DSPTests.swift:

@Test("Exponential envelope decays to near zero")
func expEnvelope() {
    let env = expDecayEnvelope(sampleCount: 44100, decay: 0.1, sampleRate: 44100)
    #expect(env[0] > 0.99)
    #expect(env[44099] < 0.01)
    #expect(env.count == 44100)
}

@Test("Pink noise has correct length")
func pinkNoiseLength() {
    let noise = pinkNoise(sampleCount: 1000)
    #expect(noise.count == 1000)
}

@Test("White noise has correct length")
func whiteNoiseLength() {
    let noise = whiteNoise(sampleCount: 1000)
    #expect(noise.count == 1000)
}

@Test("Asymmetric saturation stays bounded")
func asymmSaturation() {
    var signal: [Float] = [-5, -2, -1, 0, 1, 2, 5]
    asymmetricSaturation(&signal, drive: 3.0, asymmetry: 0.4)
    #expect(signal.allSatisfy { $0 >= -1.5 && $0 <= 1.5 })
}

@Test("Normalize scales to unit range")
func normalizeTest() {
    var signal: [Float] = [0, 0.5, -2.0, 1.0]
    normalize(&signal)
    let peak = signal.map { abs($0) }.max() ?? 0
    #expect(abs(peak - 1.0) < 0.001)
}
```

- [ ] **Step 2: Create DSPEnvelope.swift**

```swift
// Sources/GroovyBox/DSP/DSPEnvelope.swift
import Foundation

func expDecayEnvelope(sampleCount: Int, decay: Float, sampleRate: Int) -> [Float] {
    let sr = Float(sampleRate)
    let d = max(decay, 0.0001)
    return (0..<sampleCount).map { i in
        exp(-Float(i) / sr / d)
    }
}
```

- [ ] **Step 3: Create DSPNoise.swift**

```swift
// Sources/GroovyBox/DSP/DSPNoise.swift
import Foundation

func whiteNoise(sampleCount: Int) -> [Float] {
    (0..<sampleCount).map { _ in Float.random(in: -1...1) }
}

func pinkNoise(sampleCount: Int) -> [Float] {
    // Paul Kellet's IIR pink noise filter
    var b0: Float = 0, b1: Float = 0, b2: Float = 0
    var b3: Float = 0, b4: Float = 0, b5: Float = 0, b6: Float = 0
    var output = [Float](repeating: 0, count: sampleCount)

    for i in 0..<sampleCount {
        let white = Float.random(in: -1...1)
        b0 = 0.99886 * b0 + white * 0.0555179
        b1 = 0.99332 * b1 + white * 0.0750759
        b2 = 0.96900 * b2 + white * 0.1538520
        b3 = 0.86650 * b3 + white * 0.3104856
        b4 = 0.55000 * b4 + white * 0.5329522
        b5 = -0.7616 * b5 - white * 0.0168980
        output[i] = b0 + b1 + b2 + b3 + b4 + b5 + b6 + white * 0.5362
        b6 = white * 0.115926
    }

    // Normalize
    let peak = output.map { abs($0) }.max() ?? 1
    if peak > 0.0001 {
        for i in 0..<sampleCount { output[i] /= peak }
    }
    return output
}
```

- [ ] **Step 4: Create DSPSaturation.swift**

```swift
// Sources/GroovyBox/DSP/DSPSaturation.swift
import Foundation

func asymmetricSaturation(_ signal: inout [Float], drive: Float, asymmetry: Float) {
    let d = max(drive, 0.01)
    let denom = tanh(d) + 0.0001
    for i in 0..<signal.count {
        if signal[i] >= 0 {
            signal[i] = tanh(signal[i] * d * (1 + asymmetry)) / denom
        } else {
            signal[i] = tanh(signal[i] * d * (1 - asymmetry)) / denom
        }
    }
}

func waveFold(_ signal: inout [Float], drive: Float) {
    for i in 0..<signal.count {
        var s = min(max(signal[i] * drive, -2), 2)
        if abs(s) > 1 {
            s = s > 0 ? 2 - s : -2 - s
        }
        signal[i] = s
    }
}

func softClip(_ signal: inout [Float], ceiling: Float = 0.98) {
    for i in 0..<signal.count {
        signal[i] = tanh(signal[i]) * ceiling
    }
}
```

- [ ] **Step 5: Create DSPUtils.swift**

```swift
// Sources/GroovyBox/DSP/DSPUtils.swift
import Foundation

func normalize(_ signal: inout [Float]) {
    let peak = signal.map { abs($0) }.max() ?? 0
    guard peak > 0.0001 else { return }
    for i in 0..<signal.count { signal[i] /= peak }
}

func mixArrays(_ a: [Float], _ b: [Float], level: Float) -> [Float] {
    let count = min(a.count, b.count)
    var result = [Float](repeating: 0, count: max(a.count, b.count))
    for i in 0..<a.count { result[i] += a[i] }
    for i in 0..<count { result[i] += b[i] * level }
    if b.count > a.count {
        for i in a.count..<b.count { result[i] = b[i] * level }
    }
    return result
}

func addInPlace(_ target: inout [Float], _ source: [Float], level: Float = 1.0, offset: Int = 0) {
    let end = min(target.count, offset + source.count)
    for i in offset..<end {
        target[i] += source[i - offset] * level
    }
}

func ramp(from: Float, to: Float, count: Int) -> [Float] {
    guard count > 1 else { return [from] }
    let step = (to - from) / Float(count - 1)
    return (0..<count).map { from + step * Float($0) }
}
```

- [ ] **Step 6: Run tests**

Run: `swift test --filter DSPTests`
Expected: All tests pass (filter tests from Task 1 + new tests).

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/DSP/ Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: add DSP primitives -- envelope, noise, saturation, utils"
```

---

## Task 3: DSP Primitives -- Karplus-Strong

**Files:**
- Create: `Sources/GroovyBox/DSP/DSPKarplus.swift`
- Modify: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Add KS test**

```swift
// Add to DSPTests.swift:

@Test("Karplus-Strong produces non-silent output")
func karplusStrongOutput() {
    let output = karplusStrong(frequency: 220, sampleCount: 22050, sampleRate: 44100,
                               feedback: 0.98, brightness: 0.7)
    #expect(output.count == 22050)
    let peak = output.map { abs($0) }.max() ?? 0
    #expect(peak > 0.01)
}

@Test("Karplus-Strong sub-bass uses additive fallback")
func karplusStrongSubBass() {
    let output = karplusStrong(frequency: 40, sampleCount: 22050, sampleRate: 44100,
                               feedback: 0.98, brightness: 0.7)
    #expect(output.count == 22050)
    let peak = output.map { abs($0) }.max() ?? 0
    #expect(peak > 0.01)
}
```

- [ ] **Step 2: Create DSPKarplus.swift**

```swift
// Sources/GroovyBox/DSP/DSPKarplus.swift
import Foundation

func karplusStrong(
    frequency: Float,
    sampleCount: Int,
    sampleRate: Int,
    feedback: Float = 0.99,
    brightness: Float = 0.75
) -> [Float] {
    let freq = max(frequency, 10)
    let sr = Float(sampleRate)

    if freq < 80 {
        // Additive synthesis for sub-bass (KS delay line too long)
        return additiveBass(frequency: freq, sampleCount: sampleCount, sampleRate: sampleRate,
                           feedback: feedback)
    }

    let delay = max(2, Int(sr / freq))
    let maxRender = min(sampleCount, Int(sr * 0.25))

    // Delay line
    var delayLine = [Float](repeating: 0, count: delay)
    // Noise burst excitation
    let burstLen = min(delay, maxRender, 384)
    for i in 0..<burstLen {
        delayLine[i % delay] = Float.random(in: -1...1) * exp(-Float(i) / Float(burstLen) * 3)
    }

    var output = [Float](repeating: 0, count: sampleCount)
    var readPos = 0
    var prev: Float = 0

    for i in 0..<maxRender {
        let current = delayLine[readPos]
        // One-pole lowpass in feedback: y = brightness * x + (1-brightness) * prev
        let filtered = brightness * current + (1 - brightness) * prev
        prev = filtered
        output[i] = current
        delayLine[readPos] = filtered * feedback
        readPos = (readPos + 1) % delay
    }

    // Exponential decay tail if needed
    if maxRender < sampleCount {
        let lastSample = output[maxRender - 1]
        let tailLen = sampleCount - maxRender
        for i in 0..<tailLen {
            output[maxRender + i] = lastSample * exp(-Float(i) / Float(tailLen) * 5)
        }
    }

    return output
}

private func additiveBass(
    frequency: Float,
    sampleCount: Int,
    sampleRate: Int,
    feedback: Float
) -> [Float] {
    let sr = Float(sampleRate)
    var output = [Float](repeating: 0, count: sampleCount)

    for i in 0..<sampleCount {
        let t = Float(i) / sr
        let phase = 2 * Float.pi * frequency * t
        output[i] = sin(phase)
            + sin(2 * phase) * 0.35
            + sin(3 * phase) * 0.18
            + sin(4 * phase) * 0.08
    }

    // Scale by feedback (acts as amplitude)
    for i in 0..<sampleCount { output[i] *= feedback }

    // Add subtle noise texture
    let noise = pinkNoise(sampleCount: sampleCount)
    for i in 0..<sampleCount { output[i] += noise[i] * 0.04 }

    return output
}
```

- [ ] **Step 3: Run tests**

Run: `swift test --filter DSPTests`
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/DSPKarplus.swift Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: add Karplus-Strong DSP primitive with sub-bass fallback"
```

---

## Task 4: SynthEngine Protocol

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/SynthEngine.swift`
- Create: `Tests/GroovyBoxTests/SynthEngineTests.swift`

- [ ] **Step 1: Write protocol test**

```swift
// Tests/GroovyBoxTests/SynthEngineTests.swift
import Testing
@testable import GroovyBox

@Suite("Synth Engine Tests")
struct SynthEngineTests {

    @Test("All engines are registered")
    func allEnginesRegistered() {
        #expect(SynthEngines.all.count == 5)
    }

    @Test("All default track assignments exist")
    func defaultAssignments() {
        for track in Const.tracks {
            #expect(SynthEngines.defaultEngines[track] != nil,
                    "Missing default engine for \(track)")
        }
    }

    @Test("Engine defaultParams keys match paramRanges keys")
    func paramsMatchRanges() {
        for engine in SynthEngines.all {
            let paramKeys = Set(engine.defaultParams.keys)
            let rangeKeys = Set(engine.paramRanges.keys)
            #expect(paramKeys == rangeKeys,
                    "\(engine.name): params \(paramKeys) != ranges \(rangeKeys)")
        }
    }
}
```

- [ ] **Step 2: Create SynthEngine.swift**

```swift
// Sources/GroovyBox/SynthEngines/SynthEngine.swift
import Foundation

protocol SynthEngine {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
}

enum SynthEngines {
    static let all: [any SynthEngine] = [
        PitchSweepDrum(),
        DualOscNoise(),
        MetallicPartials(),
        LayeredTransient(),
        KarplusStrongEngine()
    ]

    static let defaultEngines: [String: any SynthEngine] = [
        "kick": PitchSweepDrum(),
        "snare": DualOscNoise(),
        "hihat": MetallicPartials(),
        "openhat": MetallicPartials(),
        "clap": LayeredTransient(),
        "bass": KarplusStrongEngine()
    ]
}
```

Note: This won't compile until the 5 engine structs exist. They're created in Tasks 5-9.

- [ ] **Step 3: Commit (protocol only, build will fail until engines exist)**

```bash
git add Sources/GroovyBox/SynthEngines/SynthEngine.swift Tests/GroovyBoxTests/SynthEngineTests.swift
git commit -m "feat: add SynthEngine protocol and registry (engines pending)"
```

---

## Task 5: PitchSweepDrum Engine (Kick)

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift`

- [ ] **Step 1: Create PitchSweepDrum.swift**

Port `synth_kick` from Python. Uses: expDecayEnvelope, karplusStrong, pinkNoise, BiquadFilter (bandpass, highpass), asymmetricSaturation, waveFold, normalize.

```swift
// Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift
import Foundation

struct PitchSweepDrum: SynthEngine {
    let name = "PitchSweepDrum"
    let subtitle = "Analog kick"

    let defaultParams: [String: Double] = [
        "body_freq": 52, "pitch_drop": 3.8, "pitch_time": 0.038,
        "body_decay": 0.32, "click_tone": 2800, "click_decay": 0.006,
        "click_level": 0.55, "sub_level": 0.35, "drive": 2.2,
        "asym": 0.4, "tone_fold": 0.0, "hp_freq": 28
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "body_freq": 30...120, "pitch_drop": 1...5, "pitch_time": 0.01...0.15,
        "body_decay": 0.1...1.2, "click_tone": 800...6000, "click_decay": 0.002...0.02,
        "click_level": 0...1, "sub_level": 0...0.8, "drive": 0.5...6,
        "asym": 0...0.8, "tone_fold": 0...1, "hp_freq": 10...80
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let bodyFreq = Float(params["body_freq"] ?? 52)
        let pitchDrop = Float(params["pitch_drop"] ?? 3.8)
        let pitchTime = Float(max(params["pitch_time"] ?? 0.038, 0.0001))
        let bodyDecay = Float(params["body_decay"] ?? 0.32)
        let clickTone = Float(params["click_tone"] ?? 2800)
        let clickDecay = Float(max(params["click_decay"] ?? 0.006, 0.0001))
        let clickLevel = Float(params["click_level"] ?? 0.55)
        let subLevel = Float(params["sub_level"] ?? 0.35)
        let drive = Float(params["drive"] ?? 2.2)
        let asym = Float(params["asym"] ?? 0.4)
        let toneFold = Float(params["tone_fold"] ?? 0.0)
        let hpFreq = Float(params["hp_freq"] ?? 28)

        // Pitch sweep
        var freq = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            freq[i] = min(max(bodyFreq * pow(2, pitchDrop) * exp(-t / pitchTime) + bodyFreq, 10), 1200)
        }

        // Body oscillator with phase accumulation
        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)
        var phase: Float = 0
        var body = [Float](repeating: 0, count: n)
        for i in 0..<n {
            phase += 2 * Float.pi * freq[i] / sr
            body[i] = (sin(phase) + 0.12 * sin(2 * phase + 0.3)) * bodyEnv[i]
        }

        // Sub oscillator
        var subPhase: Float = 0
        let subEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay * 1.4, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * 0.5 / sr
            sub[i] = sin(subPhase) * subLevel * subEnv[i]
        }

        // Membrane texture: short KS burst
        let wgN = min(n, Int(sr * 0.06))
        var wg = karplusStrong(frequency: bodyFreq * 1.7, sampleCount: wgN,
                                sampleRate: sampleRate, feedback: 0.88, brightness: 0.7)
        let wgEnv = expDecayEnvelope(sampleCount: n, decay: 0.035, sampleRate: sampleRate)
        wg = wg + [Float](repeating: 0, count: n - wgN)
        for i in 0..<n { wg[i] *= wgEnv[i] * 0.16 }

        // Click transient
        let clN = min(n, Int(sr * 0.022))
        var click = [Float](repeating: 0, count: clN)
        for i in 0..<clN {
            let t = Float(i) / sr
            click[i] = sin(2 * Float.pi * clickTone * t) * exp(-t / clickDecay)
        }
        let pink = pinkNoise(sampleCount: clN)
        for i in 0..<clN { click[i] += pink[i] * 0.35 }
        var bpFilter = BiquadFilter.bandpass(center: 3800, bandwidth: 6400, sampleRate: sr)
        click = bpFilter.process(click)
        var clickPadded = [Float](repeating: 0, count: n)
        for i in 0..<clN { clickPadded[i] = click[i] * clickLevel }

        // Mix
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n {
            sig[i] = body[i] + sub[i] + wg[i] + clickPadded[i]
        }

        // Wave fold
        if toneFold > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 1 + toneFold * 2.5)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - toneFold) + folded[i] * toneFold
            }
        }

        // Saturation + filter
        asymmetricSaturation(&sig, drive: drive, asymmetry: asym)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/PitchSweepDrum.swift
git commit -m "feat: add PitchSweepDrum engine (kick)"
```

---

## Task 6: DualOscNoise Engine (Snare)

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/DualOscNoise.swift`

- [ ] **Step 1: Create DualOscNoise.swift**

Port `synth_snare` from Python.

```swift
// Sources/GroovyBox/SynthEngines/DualOscNoise.swift
import Foundation

struct DualOscNoise: SynthEngine {
    let name = "DualOscNoise"
    let subtitle = "Snare wire"

    let defaultParams: [String: Double] = [
        "head_freq": 195, "head_freq2": 312, "coupling": 0.28,
        "head_decay": 0.048, "wire_decay": 0.14, "wire_mix": 0.58,
        "wire_tone": 5800, "body_mode": 0.15, "drive": 1.6, "fold_amt": 0.2
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "head_freq": 80...400, "head_freq2": 150...600, "coupling": 0...0.8,
        "head_decay": 0.01...0.2, "wire_decay": 0.04...0.5, "wire_mix": 0.1...0.9,
        "wire_tone": 2000...12000, "body_mode": 0...0.5, "drive": 0.5...5, "fold_amt": 0...0.8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let headFreq = Float(params["head_freq"] ?? 195)
        let headFreq2 = Float(params["head_freq2"] ?? 312)
        let coupling = Float(params["coupling"] ?? 0.28)
        let headDecay = Float(params["head_decay"] ?? 0.048)
        let wireDecay = Float(params["wire_decay"] ?? 0.14)
        let wireMix = Float(params["wire_mix"] ?? 0.58)
        let wireTone = Float(params["wire_tone"] ?? 5800)
        let bodyMode = Float(params["body_mode"] ?? 0.15)
        let drive = Float(params["drive"] ?? 1.6)
        let foldAmt = Float(params["fold_amt"] ?? 0.2)

        let headEnv = expDecayEnvelope(sampleCount: n, decay: headDecay, sampleRate: sampleRate)

        // Coupled head modes
        var head = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let phi1 = 2 * Float.pi * headFreq * t
            let phi2 = 2 * Float.pi * headFreq2 * t
            let mode1 = sin(phi1 + coupling * sin(phi2))
            let mode2 = sin(phi2 + coupling * sin(phi1)) * 0.65
            head[i] = (mode1 + mode2) * headEnv[i] * (1 - wireMix)
        }

        // Shell body
        let bN = min(n, Int(sr * 0.05))
        var body = [Float](repeating: 0, count: n)
        for i in 0..<bN {
            let t = Float(i) / sr
            body[i] = sin(2 * Float.pi * 78 * t) * exp(-t / 0.016) * bodyMode
        }

        // Wire noise
        var wireNoise = pinkNoise(sampleCount: n)
        let bpLo = max(300, wireTone * 0.25)
        let bpHi = min(sr * 0.45, wireTone * 2.8)
        var bp = BiquadFilter.bandpass(center: (bpLo + bpHi) / 2, bandwidth: bpHi - bpLo, sampleRate: sr)
        wireNoise = bp.process(wireNoise)

        // Wire ring
        let wireEnv = expDecayEnvelope(sampleCount: n, decay: wireDecay, sampleRate: sampleRate)
        let ringEnv = expDecayEnvelope(sampleCount: n, decay: 0.007, sampleRate: sampleRate)
        var wire = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let ring = sin(2 * Float.pi * wireTone * t) * ringEnv[i] * 0.28
            wire[i] = (wireNoise[i] + ring) * wireEnv[i] * wireMix
        }

        // Fold wire
        if foldAmt > 0.01 {
            var folded = wire
            waveFold(&folded, drive: 1.5)
            for i in 0..<n {
                wire[i] = wire[i] * (1 - foldAmt) + folded[i] * foldAmt
            }
        }

        // Mix + process
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n { sig[i] = head[i] + body[i] + wire[i] }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.2)
        var hp = BiquadFilter.highpass(cutoff: 55, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/DualOscNoise.swift
git commit -m "feat: add DualOscNoise engine (snare)"
```

---

## Task 7: MetallicPartials Engine (HiHat/OpenHat)

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/MetallicPartials.swift`

- [ ] **Step 1: Create MetallicPartials.swift**

Port `synth_hihat` from Python.

```swift
// Sources/GroovyBox/SynthEngines/MetallicPartials.swift
import Foundation

struct MetallicPartials: SynthEngine {
    let name = "MetallicPartials"
    let subtitle = "Cymbal"

    let defaultParams: [String: Double] = [
        "decay": 0.038, "base_freq": 7000, "n_partials": 5,
        "inharmonicity": 0.55, "plate_mode": 0.08, "noise_color": 0.72, "drive": 1.6
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "decay": 0.008...1.2, "base_freq": 1500...8000, "n_partials": 3...10,
        "inharmonicity": 0...0.8, "plate_mode": 0...1, "noise_color": 0...1, "drive": 0.5...4
    ]

    // Bessel function zero-crossing ratios for circular plate modes
    private let ratios: [Float] = [1.000, 1.413, 1.732, 2.078, 2.449,
                                    2.887, 3.317, 3.742, 4.123, 4.583]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let decay = Float(max(params["decay"] ?? 0.038, 0.001))
        let baseFreq = Float(params["base_freq"] ?? 7000)
        let nPartials = max(1, min(Int(params["n_partials"] ?? 5), ratios.count))
        let inharmonicity = Float(params["inharmonicity"] ?? 0.55)
        let plateMode = Float(params["plate_mode"] ?? 0.08)
        let noiseColor = Float(params["noise_color"] ?? 0.72)
        let drive = Float(params["drive"] ?? 1.6)

        let duration = max(decay * 8, 0.035)
        let n = min(sampleCount, Int(sr * duration))

        // Inharmonic partials
        var tonal = [Float](repeating: 0, count: sampleCount)
        for p in 0..<nPartials {
            let ratio = ratios[p]
            let f = min(max(baseFreq * ratio * (1 + inharmonicity * (ratio - 1) * 0.18), 20), sr * 0.48)
            let amp: Float = 0.45 / pow(Float(p + 1), 1.3)
            let pd = decay * 0.35 / (1 + Float(p) * 0.55)
            let env = expDecayEnvelope(sampleCount: n, decay: pd, sampleRate: sampleRate)
            for i in 0..<n {
                let t = Float(i) / sr
                tonal[i] += amp * sin(2 * Float.pi * f * t) * env[i]
            }
        }

        // Plate FM shimmer
        if plateMode > 0.01 {
            let plateEnv = expDecayEnvelope(sampleCount: n, decay: decay * 0.25, sampleRate: sampleRate)
            for i in 0..<n {
                let t = Float(i) / sr
                let fm = sin(2 * Float.pi * baseFreq * 3.7 * t) * plateMode * 0.4
                tonal[i] += sin(2 * Float.pi * baseFreq * t + fm) * plateEnv[i] * 0.12
            }
        }

        // Tonal envelope
        let tonalEnv = expDecayEnvelope(sampleCount: n, decay: decay * 0.28, sampleRate: sampleRate)
        for i in 0..<n { tonal[i] *= tonalEnv[i] }

        // Noise
        let white = whiteNoise(sampleCount: n)
        let pink = pinkNoise(sampleCount: n)
        var noise = [Float](repeating: 0, count: n)
        for i in 0..<n {
            noise[i] = white[i] * (1 - noiseColor) + pink[i] * noiseColor
        }
        var hpNoise = BiquadFilter.highpass(cutoff: baseFreq * 0.3, sampleRate: sr)
        noise = hpNoise.process(noise)
        var lpNoise = BiquadFilter.lowpass(cutoff: min(sr * 0.46, baseFreq * 3.5), sampleRate: sr)
        noise = lpNoise.process(noise)
        let noiseEnv = expDecayEnvelope(sampleCount: n, decay: decay * 1.15, sampleRate: sampleRate)
        for i in 0..<n { noise[i] *= noiseEnv[i] * 0.9 }

        // Mix
        var sig = [Float](repeating: 0, count: sampleCount)
        for i in 0..<n { sig[i] = tonal[i] + noise[i] }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.12)
        var hp = BiquadFilter.highpass(cutoff: max(800, baseFreq * 0.22), sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/MetallicPartials.swift
git commit -m "feat: add MetallicPartials engine (hihat/openhat)"
```

---

## Task 8: LayeredTransient Engine (Clap)

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/LayeredTransient.swift`

- [ ] **Step 1: Create LayeredTransient.swift**

Port `synth_clap` from Python.

```swift
// Sources/GroovyBox/SynthEngines/LayeredTransient.swift
import Foundation

struct LayeredTransient: SynthEngine {
    let name = "LayeredTransient"
    let subtitle = "Hand clap"

    let defaultParams: [String: Double] = [
        "n_layers": 5, "spread_ms": 12, "layer_decay": 0.009,
        "body_decay": 0.09, "body_freq": 1100, "drive": 1.8, "fold_amt": 0.15
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "n_layers": 3...8, "spread_ms": 5...25, "layer_decay": 0.003...0.02,
        "body_decay": 0.03...0.2, "body_freq": 500...2000, "drive": 0.5...4, "fold_amt": 0...0.8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let nLayers = max(1, min(Int(params["n_layers"] ?? 5), 8))
        let spreadMs = Float(params["spread_ms"] ?? 12)
        let layerDecay = Float(max(params["layer_decay"] ?? 0.009, 0.0001))
        let bodyDecay = Float(max(params["body_decay"] ?? 0.09, 0.0001))
        let bodyFreq = Float(params["body_freq"] ?? 1100)
        let drive = Float(params["drive"] ?? 1.8)
        let foldAmt = Float(params["fold_amt"] ?? 0.15)

        var sig = [Float](repeating: 0, count: n)

        for layer in 0..<nLayers {
            let offset = Int(sr * spreadMs * Float(layer) / 1000)
            let layerN = min(Int(sr * 0.032), n - offset)
            if layerN <= 0 { break }

            // Noise + body tone per layer
            let pink = pinkNoise(sampleCount: layerN)
            let white = whiteNoise(sampleCount: layerN)
            var layerSig = [Float](repeating: 0, count: layerN)
            for i in 0..<layerN {
                let t = Float(i) / sr
                let noise = pink[i] * 0.65 + white[i] * 0.35
                let tone = sin(2 * Float.pi * bodyFreq * (1 + Float(layer) * 0.06) * t) * 0.22
                layerSig[i] = (noise + tone) * exp(-t / layerDecay) / (1 + Float(layer) * 0.38)
            }

            var bp = BiquadFilter.bandpass(center: 6750, bandwidth: 12500, sampleRate: sr)
            layerSig = bp.process(layerSig)

            addInPlace(&sig, layerSig, offset: offset)
        }

        // Body decay envelope
        let env = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)
        for i in 0..<n { sig[i] *= env[i] }

        // Fold
        if foldAmt > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 2.0)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - foldAmt) + folded[i] * foldAmt
            }
        }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.25)
        var hp = BiquadFilter.highpass(cutoff: 180, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
```

- [ ] **Step 2: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/LayeredTransient.swift
git commit -m "feat: add LayeredTransient engine (clap)"
```

---

## Task 9: KarplusStrongEngine (Bass)

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift`

- [ ] **Step 1: Create KarplusStrongEngine.swift**

Port `synth_bass` from Python. Note: the file is named `KarplusStrongEngine.swift` to avoid conflict with the DSP primitive function `karplusStrong()`.

```swift
// Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift
import Foundation

struct KarplusStrongEngine: SynthEngine {
    let name = "KarplusStrong"
    let subtitle = "Plucked string"

    let defaultParams: [String: Double] = [
        "note_hz": 65.41, "pitch_bend": 1.8, "bend_time": 0.038,
        "ks_feedback": 0.985, "ks_brightness": 0.72, "sub_level": 0.42,
        "sub_decay": 0.45, "body_decay": 0.30, "harmonics": 0.18,
        "drive": 1.9, "asym": 0.35, "lp_cutoff": 1400
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "note_hz": 20...500, "pitch_bend": 1...4, "bend_time": 0.01...0.1,
        "ks_feedback": 0.95...0.999, "ks_brightness": 0.3...1, "sub_level": 0...0.8,
        "sub_decay": 0.1...1, "body_decay": 0.1...0.8, "harmonics": 0...0.5,
        "drive": 0.5...6, "asym": 0...0.8, "lp_cutoff": 200...8000
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(max(params["note_hz"] ?? 65.41, 20))
        let pitchBend = Float(params["pitch_bend"] ?? 1.8)
        let bendTime = Float(max(params["bend_time"] ?? 0.038, 0.0001))
        let ksFeedback = Float(params["ks_feedback"] ?? 0.985)
        let ksBrightness = Float(params["ks_brightness"] ?? 0.72)
        let subLevel = Float(params["sub_level"] ?? 0.42)
        let subDecay = Float(params["sub_decay"] ?? 0.45)
        let bodyDecay = Float(params["body_decay"] ?? 0.30)
        let harmonicsLevel = Float(params["harmonics"] ?? 0.18)
        let drive = Float(params["drive"] ?? 1.9)
        let asym = Float(params["asym"] ?? 0.35)
        let lpCutoff = Float(params["lp_cutoff"] ?? 1400)

        // Pitch bend frequency curve
        var freq = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let bend = noteHz * pow(2, pitchBend / 12) * exp(-t / bendTime)
            freq[i] = min(max(noteHz + bend, 20), 800)
        }

        // Karplus-Strong body
        var ks = karplusStrong(frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
                               feedback: ksFeedback, brightness: ksBrightness)
        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)
        for i in 0..<n { ks[i] *= bodyEnv[i] }

        // Harmonics
        let harmEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay * 0.65, sampleRate: sampleRate)
        var phase: Float = 0
        var harm = [Float](repeating: 0, count: n)
        for i in 0..<n {
            phase += 2 * Float.pi * freq[i] / sr
            harm[i] = (sin(2 * phase) * 0.5 + sin(3 * phase) * 0.25) * harmonicsLevel * harmEnv[i]
        }

        // Sub oscillator
        var subPhase: Float = 0
        let subEnv = expDecayEnvelope(sampleCount: n, decay: subDecay, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * 0.5 / sr
            sub[i] = sin(subPhase) * subLevel * subEnv[i]
        }

        // Mix
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n { sig[i] = ks[i] + harm[i] + sub[i] }

        // Process
        asymmetricSaturation(&sig, drive: drive, asymmetry: asym)
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        sig = lp.process(sig)
        var hp = BiquadFilter.highpass(cutoff: 22, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
```

- [ ] **Step 2: Build and run all tests**

Now all 5 engines exist. The protocol, registry, and tests should compile and pass.

Run: `swift test`
Expected: All tests pass including SynthEngineTests (all engines registered, default assignments, params match ranges).

- [ ] **Step 3: Add engine render tests**

Add to `Tests/GroovyBoxTests/SynthEngineTests.swift`:

```swift
@Test("Each engine renders non-silent output with defaults")
func enginesRenderAudio() {
    for engine in SynthEngines.all {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100,
                                    params: engine.defaultParams)
        #expect(output.count == 22050, "\(engine.name) wrong output length")
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "\(engine.name) produced silent output")
    }
}

@Test("Each engine returns correct sample count")
func enginesSampleCount() {
    for engine in SynthEngines.all {
        let output = engine.render(sampleCount: 1000, sampleRate: 44100,
                                    params: engine.defaultParams)
        #expect(output.count == 1000, "\(engine.name) wrong count")
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift \
      Tests/GroovyBoxTests/SynthEngineTests.swift
git commit -m "feat: add KarplusStrongEngine (bass) -- all 5 engines complete"
```

---

## Task 10: Integrate with SampleCache and Remove Python

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift`
- Modify: `Sources/GroovyBox/Sequencer/SampleCache.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`
- Modify: `Package.swift`
- Delete: `Sources/GroovyBox/AudioBridge.swift`
- Delete: `Sources/GroovyBox/Resources/python/synths.py`
- Delete: `Sources/GroovyBox/Resources/python/fx.py`

- [ ] **Step 1: Add engine to TrackState**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, add `engine` to TrackState:

```swift
struct TrackState {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var rhythmMode: RhythmMode
    var engine: any SynthEngine

    init(name: String, stepCount: Int) {
        self.name = name
        self.steps = [Bool](repeating: false, count: stepCount)
        self.velocities = [Float](repeating: 1.0, count: stepCount)
        self.gain = 1.0
        self.muted = false
        self.rhythmMode = .manual
        self.engine = SynthEngines.defaultEngines[name] ?? PitchSweepDrum()
    }
}
```

- [ ] **Step 2: Rewrite SampleCache to use Swift engines**

Replace `Sources/GroovyBox/Sequencer/SampleCache.swift`:

```swift
import Foundation

final class SampleCache: @unchecked Sendable {
    private var hits: [String: [Float]] = [:]
    private var bassHits: [String: [Float]] = [:]
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")

    private(set) var isReady = false

    func hitSample(for track: String) -> [Float]? {
        hits[track]
    }

    func bassHitSample(for note: String) -> [Float]? {
        bassHits[note]
    }

    /// Render all tracks with their engine's default params.
    func renderAll(tracks: [TrackState]) {
        for track in tracks {
            if track.name == "bass" {
                renderAllBassNotes(engine: track.engine, params: track.engine.defaultParams)
            } else {
                let samples = renderHit(engine: track.engine, params: track.engine.defaultParams)
                hits[track.name] = samples
            }
        }
        isReady = true
    }

    /// Re-render a single track when its params or engine change.
    func invalidate(track: TrackState, params: [String: Double]) {
        queue.async { [self] in
            if track.name == "bass" {
                renderAllBassNotes(engine: track.engine, params: params)
            } else {
                let samples = renderHit(engine: track.engine, params: params)
                hits[track.name] = samples
            }
        }
    }

    private func renderHit(engine: any SynthEngine, params: [String: Double]) -> [Float] {
        var merged = engine.defaultParams
        for (k, v) in params { merged[k] = v }
        var samples = engine.render(sampleCount: Const.sampleRate,
                                     sampleRate: Const.sampleRate, params: merged)
        trimSilence(&samples)
        return samples
    }

    private func renderAllBassNotes(engine: any SynthEngine, params: [String: Double]) {
        for note in Const.bassNoteNames {
            var merged = engine.defaultParams
            for (k, v) in params { merged[k] = v }
            merged["note_hz"] = Const.bassNotes[note] ?? 65.41
            var samples = engine.render(sampleCount: Const.sampleRate,
                                         sampleRate: Const.sampleRate, params: merged)
            trimSilence(&samples)
            bassHits[note] = samples
        }
    }

    private func trimSilence(_ samples: inout [Float]) {
        var lastNonZero = samples.count - 1
        while lastNonZero > 0 && abs(samples[lastNonZero]) < 0.0001 {
            lastNonZero -= 1
        }
        samples = Array(samples.prefix(lastNonZero + 1))
    }
}
```

- [ ] **Step 3: Update PatternView**

In `Sources/GroovyBox/Sequencer/PatternView.swift`, replace the Python-loaded params/ranges with engine-derived defaults. Remove the `params` and `paramRanges` stored properties and compute them from the track's engine instead:

Replace the properties:
```swift
// Replace:
var params: [String: [String: Double]] = [:]
var paramRanges: [String: [String: ClosedRange<Double>]] = [:]

// With:
var params: [String: [String: Double]] {
    get {
        Dictionary(uniqueKeysWithValues: pending.tracks.map {
            ($0.name, $0.engine.defaultParams)
        })
    }
    set {
        // User overrides stored separately
        _userParams = newValue
    }
}
var paramRanges: [String: [String: ClosedRange<Double>]] {
    Dictionary(uniqueKeysWithValues: pending.tracks.map {
        ($0.name, $0.engine.paramRanges)
    })
}
var _userParams: [String: [String: Double]] = [:]
```

Actually, this is getting complex. Keep it simpler -- store user param overrides and merge with engine defaults in SampleCache. The PatternView keeps `params` and `paramRanges` as stored properties, but they're initialized from the engines instead of from Python:

Add a method to load from engines:
```swift
func loadDefaultsFromEngines() {
    for track in pending.tracks {
        params[track.name] = track.engine.defaultParams
        paramRanges[track.name] = track.engine.paramRanges
    }
}
```

- [ ] **Step 4: Update SequencerEngine**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`:
- Remove `import PythonKit`
- Remove `private var bridge: AudioBridge?`
- Replace `initBridge()`:

```swift
func initBridge() {
    // Load defaults from engines
    patternView.loadDefaultsFromEngines()
    // Pre-render all samples
    let cache = SampleCache()
    cache.renderAll(tracks: patternView.pending.tracks)
    sampleCache = cache
}
```

- Remove the `AudioBridge.loadDefaultsForPatternView` extension at the bottom of the file.

- [ ] **Step 5: Clean up GroovyBoxApp.swift**

Remove the Python env var setup:

```swift
import SwiftUI

@main
struct GroovyBoxApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
        }
        .defaultSize(width: 1300, height: 880)
    }
}
```

- [ ] **Step 6: Remove PythonKit from Package.swift**

```swift
// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "GroovyBox",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "GroovyBox",
            path: "Sources/GroovyBox",
            exclude: ["Resources"]
        ),
        .testTarget(
            name: "GroovyBoxTests",
            dependencies: ["GroovyBox"],
            path: "Tests/GroovyBoxTests"
        ),
    ]
)
```

- [ ] **Step 7: Delete Python files and AudioBridge**

```bash
git rm Sources/GroovyBox/AudioBridge.swift
git rm -r Sources/GroovyBox/Resources/python/
```

- [ ] **Step 8: Build and test**

Run: `swift build && swift test`
Expected: Build succeeds with no PythonKit dependency. All tests pass.

- [ ] **Step 9: Commit**

```bash
git add -A
git commit -m "feat: integrate Swift synth engines, remove PythonKit entirely"
```

---

## Task 11: End-to-End Verification

- [ ] **Step 1: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 2: Run the app**

Run: `swift run`
Expected: App launches without Python. No env var setup, no PythonKit loading.

- [ ] **Step 3: Functional verification**

1. Toggle kick steps -- hear pitch-sweep drum sound
2. Toggle snare steps -- hear dual-osc noise sound
3. Toggle hihat steps -- hear metallic partials
4. Toggle clap steps -- hear layered transient
5. Toggle bass steps -- hear Karplus-Strong string
6. Change bass pitch via slider -- different notes play
7. Open SOUND editor, tweak knobs -- sound changes after brief re-render
8. Playhead animation matches audio
9. No Python errors in console

- [ ] **Step 4: Commit and push**

```bash
git push origin feature/native-synth-engines
```
