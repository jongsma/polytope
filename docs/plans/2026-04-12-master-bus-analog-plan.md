# Master Bus Analog Emulation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add 4 analog emulation effects (Tape, Transformer, Valve, Console Bus) to the master bus chain between the existing compressor and limiter.

**Architecture:** Each effect implements the existing `MasterBusEffect` protocol. All 4 are added to `masterBusChain.effects` with stable positions. A new `setAnalogParams` method merges analog params into the chain's shared param dict (without clobbering existing dynamics params). The existing `setDynamicsParams` is fixed to only bypass the compressor/limiter pair.

**Tech Stack:** Swift, Accelerate/vDSP, SwiftUI

---

### Task 1: Shared DSP Primitives

**Files:**
- Modify: `Sources/GroovyBox/DSP/DSPFilters.swift`
- Modify: `Sources/GroovyBox/DSP/DSPEnvelope.swift`
- Modify: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Write failing tests for BiquadFilter.peak**

Add to `Tests/GroovyBoxTests/DSPTests.swift` inside the existing struct:

```swift
    @Test("BiquadFilter peak boosts signal at center frequency")
    func biquadPeakBoost() {
        // 1kHz sine wave through a +6dB peak at 1kHz should come out louder
        let sr: Float = 44100
        let freq: Float = 1000
        var filter = BiquadFilter.peak(freq: freq, gain_dB: 6.0, q: 1.0, sampleRate: sr)
        let n = 4096
        var input = [Float](repeating: 0, count: n)
        for i in 0..<n {
            input[i] = sin(2 * Float.pi * freq * Float(i) / sr)
        }
        var output = [Float](repeating: 0, count: n)
        for i in 0..<n {
            output[i] = filter.processSample(input[i])
        }
        // After filter warms up, measure RMS of tail
        let tail = output[2048..<n]
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        // +6dB = 2x amplitude, unfiltered sine has RMS ~0.707
        #expect(rms > 1.0, "Peak should boost 1kHz sine above unity")
    }

    @Test("BiquadFilter peak is near-unity away from center")
    func biquadPeakNeutral() {
        let sr: Float = 44100
        var filter = BiquadFilter.peak(freq: 1000, gain_dB: 6.0, q: 1.0, sampleRate: sr)
        let n = 4096
        var input = [Float](repeating: 0, count: n)
        // 100 Hz sine, far below the 1kHz peak
        for i in 0..<n {
            input[i] = sin(2 * Float.pi * 100 * Float(i) / sr)
        }
        var output = [Float](repeating: 0, count: n)
        for i in 0..<n {
            output[i] = filter.processSample(input[i])
        }
        let tail = output[2048..<n]
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        // Should be close to input RMS (~0.707)
        #expect(abs(rms - 0.707) < 0.1, "Peak should leave 100Hz mostly untouched")
    }

    @Test("BiquadFilter highShelf boosts signal above corner")
    func biquadHighShelfBoost() {
        let sr: Float = 44100
        var filter = BiquadFilter.highShelf(freq: 5000, gain_dB: 6.0, q: 0.707, sampleRate: sr)
        let n = 4096
        var input = [Float](repeating: 0, count: n)
        // 10 kHz sine, well above the 5 kHz shelf
        for i in 0..<n {
            input[i] = sin(2 * Float.pi * 10000 * Float(i) / sr)
        }
        var output = [Float](repeating: 0, count: n)
        for i in 0..<n {
            output[i] = filter.processSample(input[i])
        }
        let tail = output[2048..<n]
        let rms = sqrt(tail.map { $0 * $0 }.reduce(0, +) / Float(tail.count))
        #expect(rms > 1.0, "High shelf should boost 10kHz above unity")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "DSP Tests/biquadPeakBoost"`
Expected: 3 tests FAIL -- `BiquadFilter.peak` and `.highShelf` don't exist

- [ ] **Step 3: Add peak and highShelf to DSPFilters.swift**

In `Sources/GroovyBox/DSP/DSPFilters.swift`, find the existing `static func bandpass(...)` inside the `BiquadFilter` struct. Add these two new static methods right after it (inside the struct):

```swift
    static func peak(freq: Float, gain_dB: Float, q: Float, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let A  = pow(10, gain_dB / 40)
        let w0 = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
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

    static func highShelf(freq: Float, gain_dB: Float, q: Float = 0.707, sampleRate: Float) -> BiquadFilter {
        var f = BiquadFilter()
        let A     = pow(10, gain_dB / 40)
        let w0    = 2 * Float.pi * min(freq, sampleRate * Const.nyquistSafety) / sampleRate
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

- [ ] **Step 4: Run biquad tests**

Run: `swift test --filter "DSP Tests/biquadPeakBoost"`
Expected: 3 tests pass

- [ ] **Step 5: Add EnvelopeFollower to DSPEnvelope.swift**

Read the existing `Sources/GroovyBox/DSP/DSPEnvelope.swift` file. At the bottom of the file, after the existing `expDecayEnvelope` function, add:

```swift
/// Simple fast-attack / slow-release AM envelope detector.
/// Used by analog emulation effects for transient tracking.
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

/// Convert a time in milliseconds to a one-pole exponential smoothing coefficient.
func envCoeff(timeMs: Float, sampleRate: Float) -> Float {
    guard timeMs > 0 else { return 1 }
    return 1 - exp(-1 / (sampleRate * timeMs / 1000))
}
```

- [ ] **Step 6: Write EnvelopeFollower tests**

Add to `Tests/GroovyBoxTests/DSPTests.swift`:

```swift
    @Test("EnvelopeFollower tracks amplitude")
    func envelopeFollowerTracks() {
        var env = EnvelopeFollower()
        let attack = envCoeff(timeMs: 1, sampleRate: 44100)
        let release = envCoeff(timeMs: 100, sampleRate: 44100)
        // Hit with a loud sample
        for _ in 0..<1000 {
            _ = env.process(1.0, attackCoeff: attack, releaseCoeff: release)
        }
        #expect(env.state > 0.9, "Envelope should rise toward 1.0")
    }

    @Test("EnvelopeFollower release is slower than attack")
    func envelopeFollowerReleaseSlow() {
        var env = EnvelopeFollower()
        let attack = envCoeff(timeMs: 1, sampleRate: 44100)
        let release = envCoeff(timeMs: 100, sampleRate: 44100)
        // Attack
        for _ in 0..<500 {
            _ = env.process(1.0, attackCoeff: attack, releaseCoeff: release)
        }
        let peak = env.state
        // Release
        for _ in 0..<500 {
            _ = env.process(0.0, attackCoeff: attack, releaseCoeff: release)
        }
        // After equal number of samples, release should not have fully decayed
        #expect(env.state > 0.1 * peak, "Release should be slower than attack")
    }
```

- [ ] **Step 7: Run all DSP tests**

Run: `swift test --filter "DSP Tests"`
Expected: All DSP tests pass (existing + 5 new)

- [ ] **Step 8: Commit**

```
git add Sources/GroovyBox/DSP/DSPFilters.swift Sources/GroovyBox/DSP/DSPEnvelope.swift Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: add BiquadFilter peak/highShelf + EnvelopeFollower primitives"
```

---

### Task 2: Fix setDynamicsParams Merge Semantics

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

**Why:** The existing `setDynamicsParams` replaces `masterBusChain.params` wholesale and bypasses ALL effects in the chain on comp_bypass. Once we add analog effects, we need to (a) merge params rather than replace, and (b) only bypass the compressor/limiter on comp_bypass, not all effects.

- [ ] **Step 1: Update setDynamicsParams to merge params and bypass only compressor/limiter**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, find `setDynamicsParams(...)`:

```swift
    func setDynamicsParams(_ params: [String: Double]) {
        masterBusChain.params = params
        let bypassed = (params["comp_bypass"] ?? 0) > 0.5
        for effect in masterBusChain.effects {
            effect.bypass = bypassed
        }
    }
```

Replace it with:

```swift
    func setDynamicsParams(_ params: [String: Double]) {
        // Merge dynamics params into the shared chain dict (don't clobber analog params)
        for (key, value) in params {
            masterBusChain.params[key] = value
        }
        let bypassed = (params["comp_bypass"] ?? 0) > 0.5
        for effect in masterBusChain.effects {
            if effect is BusCompressor || effect is BusLimiter {
                effect.bypass = bypassed
            }
        }
    }
```

- [ ] **Step 2: Run full test suite**

Run: `swift test`
Expected: All existing tests pass (this is a refactor, no new behavior yet)

- [ ] **Step 3: Commit**

```
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "refactor: merge dynamics params into chain dict, scope bypass to comp/limiter"
```

---

### Task 3: TapeMachine Effect

**Files:**
- Create: `Sources/GroovyBox/DSP/TapeMachine.swift`
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/MasterBusTests.swift` inside the `MasterBusTests` struct:

```swift
    @Test("TapeMachine produces output at defaults")
    func tapeMachineDefaults() {
        let tape = TapeMachine(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
            "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
            "tape_noise": 0.004, "tape_mix": 0.85, "tape_speed": 1
        ]
        tape.process(left: &left, right: &right, frameCount: 4096,
                     sampleRate: 44100, params: params)
        // Output should be non-silent and bounded
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Output should be non-silent")
        #expect(peak < 10, "Output should be bounded")
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    @Test("TapeMachine bypass is passthrough")
    func tapeMachineBypass() {
        let tape = TapeMachine(sampleRate: 44100)
        tape.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        let origR = right
        tape.process(left: &left, right: &right, frameCount: 4,
                     sampleRate: 44100, params: [:])
        for i in 0..<4 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    @Test("TapeMachine mix=0 is dry signal")
    func tapeMachineDryMix() {
        let tape = TapeMachine(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
            "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
            "tape_noise": 0.0, "tape_mix": 0.0, "tape_speed": 1
        ]
        tape.process(left: &left, right: &right, frameCount: 1024,
                     sampleRate: 44100, params: params)
        for i in 0..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be dry signal")
        }
    }

    @Test("TapeMachine no NaN at extreme settings")
    func tapeMachineNoNaN() {
        let tape = TapeMachine(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "tape_drive": 4.0, "tape_sat_a": 0.1, "tape_sat_k": 5.0,
            "tape_head_bump": 8.0, "tape_wow": 0.02, "tape_flutter": 0.01,
            "tape_noise": 0.05, "tape_mix": 1.0, "tape_speed": 2
        ]
        tape.process(left: &left, right: &right, frameCount: left.count,
                     sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Master Bus"`
Expected: 4 new tests FAIL (TapeMachine not defined)

- [ ] **Step 3: Create TapeMachine.swift**

```swift
// Sources/GroovyBox/DSP/TapeMachine.swift
import Foundation
import Accelerate

class TapeMachine: MasterBusEffect {
    let name = "Tape"
    var bypass = false

    let defaultParams: [String: Double] = [
        "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
        "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
        "tape_noise": 0.004, "tape_mix": 0.85, "tape_speed": 1
    ]

    // Hysteresis state (per channel)
    private var magL: Float = 0
    private var magR: Float = 0
    private var hPrevL: Float = 0
    private var hPrevR: Float = 0

    // LFO phases
    private var wowPhase: Float = 0
    private var flutterPhase: Float = 0

    // Wow/flutter circular buffers (500ms each)
    private var bufL: CircularBuffer
    private var bufR: CircularBuffer

    // Head bump biquads
    private var headBumpL: BiquadFilter = BiquadFilter.peak(freq: 120, gain_dB: 3, q: 1, sampleRate: 44100)
    private var headBumpR: BiquadFilter = BiquadFilter.peak(freq: 120, gain_dB: 3, q: 1, sampleRate: 44100)
    private var cachedBumpGain: Double = -1
    private var cachedSpeed: Int = -1

    // Input/output highpass
    private var inHPL: BiquadFilter
    private var inHPR: BiquadFilter
    private var outHPL: BiquadFilter
    private var outHPR: BiquadFilter

    // Pink noise state (7-stage Voss-McCartney)
    private var pinkState: [Float] = [Float](repeating: 0, count: 7)

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        let maxSamples = Int(sr * 0.5) + 4  // 500ms
        bufL = CircularBuffer(capacity: maxSamples)
        bufR = CircularBuffer(capacity: maxSamples)
        inHPL = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        inHPR = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        outHPL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        outHPR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let drive = Float(max(0.5, min(4.0, params["tape_drive"] ?? 1.5)))
        let satA = Float(max(0.1, min(2.0, params["tape_sat_a"] ?? 0.5)))
        let satK = Float(max(0.1, min(5.0, params["tape_sat_k"] ?? 1.2)))
        let headBumpDb = Float(max(0.0, min(8.0, params["tape_head_bump"] ?? 3.0)))
        let wowDepth = Float(max(0.0, min(0.02, params["tape_wow"] ?? 0.003)))
        let flutterDepth = Float(max(0.0, min(0.01, params["tape_flutter"] ?? 0.001)))
        let noiseLevel = Float(max(0.0, min(0.05, params["tape_noise"] ?? 0.004)))
        let mix = Float(max(0.0, min(1.0, params["tape_mix"] ?? 0.85)))
        let speed = max(0, min(2, Int(params["tape_speed"] ?? 1)))

        let sr = Float(sampleRate)

        // Speed-dependent head bump frequency
        let bumpFreqs: [Float] = [60, 120, 240]
        let wowRates: [Float] = [1.0, 0.6, 0.4]
        let flutterRates: [Float] = [10, 12, 15]
        let bumpFreq = bumpFreqs[speed]
        let wowRate = wowRates[speed]
        let flutterRate = flutterRates[speed]

        if Double(headBumpDb) != cachedBumpGain || speed != cachedSpeed {
            cachedBumpGain = Double(headBumpDb)
            cachedSpeed = speed
            headBumpL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            headBumpR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
        }

        let wowInc = wowRate / sr
        let flutterInc = flutterRate / sr
        let nominalDelay: Float = 256  // samples of headroom for modulation

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input highpass
            let hp1L = inHPL.processSample(dryL)
            let hp1R = inHPR.processSample(dryR)

            // Hysteresis (Jiles-Atherton)
            let hL = hp1L * drive
            let hR = hp1R * drive
            let dHL = hL - hPrevL
            let dHR = hR - hPrevR
            let manL = langevin(hL, a: satA)
            let manR = langevin(hR, a: satR)  // inline helper defined below
            let deltaL: Float = dHL >= 0 ? 1.0 : -1.0
            let deltaR: Float = dHR >= 0 ? 1.0 : -1.0
            let denomL = satK * deltaL - 0.02 * (manL - magL)
            let denomR = satK * deltaR - 0.02 * (manR - magR)
            let dML = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
            let dMR = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
            magL += dML
            magR += dMR
            hPrevL = hL
            hPrevR = hR

            var satOutL = magL
            var satOutR = magR

            // Head bump
            satOutL = headBumpL.processSample(satOutL)
            satOutR = headBumpR.processSample(satOutR)

            // Write into circular buffer
            bufL.write(satOutL)
            bufR.write(satOutR)

            // Wow/flutter modulation
            wowPhase += wowInc
            if wowPhase >= 1 { wowPhase -= 1 }
            flutterPhase += flutterInc
            if flutterPhase >= 1 { flutterPhase -= 1 }
            let wowMod = sin(2 * Float.pi * wowPhase) * wowDepth * sr
            let flutterMod = sin(2 * Float.pi * flutterPhase) * flutterDepth * sr
            let readOffset = max(1, nominalDelay + wowMod + flutterMod)
            let modL = bufL.readLinear(offset: readOffset)
            let modR = bufR.readLinear(offset: readOffset)

            // Pink noise (simple 3-stage approximation)
            pinkState[0] = 0.99 * pinkState[0] + 0.0555 * Float.random(in: -1...1)
            pinkState[1] = 0.96 * pinkState[1] + 0.0750 * Float.random(in: -1...1)
            pinkState[2] = 0.85 * pinkState[2] + 0.1538 * Float.random(in: -1...1)
            let noise = (pinkState[0] + pinkState[1] + pinkState[2]) * noiseLevel

            // Output highpass (DC removal after asymmetric sat)
            let wetL = outHPL.processSample(modL + noise)
            let wetR = outHPR.processSample(modR + noise)

            // Soft clip safety
            let cL = tanh(wetL)
            let cR = tanh(wetR)

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }

    /// Langevin function coth(x/a) - a/x. Linear near zero.
    private func langevin(_ x: Float, a: Float) -> Float {
        if abs(x) < 1e-5 { return x / (3 * a) }
        let xa = x / a
        return 1 / tanh(xa) - a / x
    }
}
```

Note: the reference `satR` in `manR = langevin(hR, a: satR)` is a typo in the draft above -- change it to `satA` (same saturation param for both channels). Also note that `pinkState` is declared size 7 but only uses 3 indices -- that's deliberate, leaving room for a full Voss-McCartney later, but three stages approximate pink enough for a noise floor.

- [ ] **Step 4: Run tape tests**

Run: `swift test --filter "Master Bus"`
Expected: 4 TapeMachine tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/TapeMachine.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add TapeMachine with hysteresis + head bump + wow/flutter"
```

---

### Task 4: TransformerSaturation Effect

**Files:**
- Create: `Sources/GroovyBox/DSP/TransformerSaturation.swift`
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/MasterBusTests.swift`:

```swift
    @Test("TransformerSaturation produces output")
    func transformerDefaults() {
        let xform = TransformerSaturation(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "xform_drive": 1.8, "xform_sat": 0.4, "xform_hp": 30,
            "xform_resonance": 0.05, "xform_harmonic": 0.3,
            "xform_flux_leak": 0.001, "xform_mix": 0.7, "xform_core": 0
        ]
        xform.process(left: &left, right: &right, frameCount: 4096,
                      sampleRate: 44100, params: params)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("TransformerSaturation bypass is passthrough")
    func transformerBypass() {
        let xform = TransformerSaturation(sampleRate: 44100)
        xform.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        xform.process(left: &left, right: &right, frameCount: 4,
                      sampleRate: 44100, params: [:])
        for i in 0..<4 { #expect(left[i] == origL[i]) }
    }

    @Test("TransformerSaturation no NaN at extreme settings")
    func transformerNoNaN() {
        let xform = TransformerSaturation(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "xform_drive": 4.0, "xform_sat": 1.0, "xform_hp": 120,
            "xform_resonance": 0.3, "xform_harmonic": 1.0,
            "xform_flux_leak": 0.05, "xform_mix": 1.0, "xform_core": 3
        ]
        xform.process(left: &left, right: &right, frameCount: left.count,
                      sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create TransformerSaturation.swift**

```swift
// Sources/GroovyBox/DSP/TransformerSaturation.swift
import Foundation
import Accelerate

class TransformerSaturation: MasterBusEffect {
    let name = "Transformer"
    var bypass = false

    let defaultParams: [String: Double] = [
        "xform_drive": 1.8, "xform_sat": 0.4, "xform_hp": 30,
        "xform_resonance": 0.05, "xform_harmonic": 0.3,
        "xform_flux_leak": 0.001, "xform_mix": 0.7, "xform_core": 0
    ]

    // Flux state (integrator) per channel
    private var fluxL: Float = 0
    private var fluxR: Float = 0
    private var fluxPrevL: Float = 0
    private var fluxPrevR: Float = 0

    // Filters
    private var hpL: BiquadFilter
    private var hpR: BiquadFilter
    private var harmonicL: BiquadFilter
    private var harmonicR: BiquadFilter
    private var resonantL: BiquadFilter
    private var resonantR: BiquadFilter

    private var cachedHP: Double = -1
    private var cachedResonanceFreq: Float = 0
    private let sampleRate: Float

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        self.sampleRate = sr
        hpL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        hpR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        harmonicL = BiquadFilter.bandpass(center: 400, bandwidth: 600, sampleRate: sr)
        harmonicR = BiquadFilter.bandpass(center: 400, bandwidth: 600, sampleRate: sr)
        resonantL = BiquadFilter.bandpass(center: 9000, bandwidth: 3000, sampleRate: sr)
        resonantR = BiquadFilter.bandpass(center: 9000, bandwidth: 3000, sampleRate: sr)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let drive = Float(max(0.5, min(4.0, params["xform_drive"] ?? 1.8)))
        let saturation = Float(max(0.0, min(1.0, params["xform_sat"] ?? 0.4)))
        let hpFreq = params["xform_hp"] ?? 30
        let resonance = Float(max(0.0, min(0.3, params["xform_resonance"] ?? 0.05)))
        let harmonic = Float(max(0.0, min(1.0, params["xform_harmonic"] ?? 0.3)))
        let fluxLeak = Float(max(0.0, min(0.05, params["xform_flux_leak"] ?? 0.001)))
        let mix = Float(max(0.0, min(1.0, params["xform_mix"] ?? 0.7)))
        // Core preset modifies base settings slightly (kept simple for now)
        _ = max(0, min(3, Int(params["xform_core"] ?? 0)))

        let sr = self.sampleRate

        if hpFreq != cachedHP {
            cachedHP = hpFreq
            hpL = BiquadFilter.highpass(cutoff: Float(hpFreq), sampleRate: sr)
            hpR = BiquadFilter.highpass(cutoff: Float(hpFreq), sampleRate: sr)
        }

        let dt: Float = 1.0 / sr

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP
            let hp1L = hpL.processSample(dryL * drive)
            let hp1R = hpR.processSample(dryR * drive)

            // Flux integration
            fluxL += hp1L * dt
            fluxR += hp1R * dt

            // Saturate flux (polynomial even-harmonic curve)
            fluxL = fluxSaturate(fluxL, sat: saturation)
            fluxR = fluxSaturate(fluxR, sat: saturation)

            // Differentiate back to voltage
            var outL = (fluxL - fluxPrevL) * sr
            var outR = (fluxR - fluxPrevR) * sr
            fluxPrevL = fluxL
            fluxPrevR = fluxR

            // Flux bleed (prevents DC buildup)
            fluxL *= (1 - fluxLeak)
            fluxR *= (1 - fluxLeak)

            // Even-harmonic shelf boost
            let harmL = harmonicL.processSample(outL)
            let harmR = harmonicR.processSample(outR)
            outL += harmL * harmonic * 0.5
            outR += harmR * harmonic * 0.5

            // Self-resonance injection when level high
            let levelL = abs(outL)
            let levelR = abs(outR)
            if levelL > 0.7 {
                outL += resonantL.processSample(outL) * resonance
            }
            if levelR > 0.7 {
                outR += resonantR.processSample(outR) * resonance
            }

            // Safety clip
            let cL = tanh(outL)
            let cR = tanh(outR)

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }

    /// Polynomial flux saturation: x - sat*x^3 + sat^2*x^5 * 0.333
    private func fluxSaturate(_ x: Float, sat: Float) -> Float {
        let x2 = x * x
        return x * (1 - sat * x2 * (1 - sat * x2 * 0.333))
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter "Master Bus"`
Expected: 3 transformer tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/TransformerSaturation.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add TransformerSaturation with flux integration model"
```

---

### Task 5: ValveAmplifier Effect

**Files:**
- Create: `Sources/GroovyBox/DSP/ValveAmplifier.swift`
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/MasterBusTests.swift`:

```swift
    @Test("ValveAmplifier produces output")
    func valveDefaults() {
        let valve = ValveAmplifier(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 0.3,
            "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0,
            "valve_out_gain": 0.7, "valve_mix": 0.6, "valve_tube": 0
        ]
        valve.process(left: &left, right: &right, frameCount: 4096,
                      sampleRate: 44100, params: params)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("ValveAmplifier bypass is passthrough")
    func valveBypass() {
        let valve = ValveAmplifier(sampleRate: 44100)
        valve.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        valve.process(left: &left, right: &right, frameCount: 4,
                      sampleRate: 44100, params: [:])
        for i in 0..<4 { #expect(left[i] == origL[i]) }
    }

    @Test("ValveAmplifier plate sag reduces sustained gain")
    func valveSagReduces() {
        let valve = ValveAmplifier(sampleRate: 44100)
        var left = [Float](repeating: 0.9, count: 8192)
        var right = left
        let params: [String: Double] = [
            "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 1.0,
            "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0,
            "valve_out_gain": 1.0, "valve_mix": 1.0, "valve_tube": 0
        ]
        valve.process(left: &left, right: &right, frameCount: 8192,
                      sampleRate: 44100, params: params)
        // Tail should be lower than head due to sag
        let head = left[100..<200].map { abs($0) }.max() ?? 0
        let tail = left[7000..<7100].map { abs($0) }.max() ?? 0
        #expect(tail < head * 1.1, "Sag should prevent tail from being louder than head")
    }

    @Test("ValveAmplifier no NaN at extreme settings")
    func valveNoNaN() {
        let valve = ValveAmplifier(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "valve_drive": 6.0, "valve_bias": 0.3, "valve_sag_amt": 1.0,
            "valve_sag_atk": 1, "valve_sag_rel": 50, "valve_even": 1.0,
            "valve_out_gain": 2.0, "valve_mix": 1.0, "valve_tube": 4
        ]
        valve.process(left: &left, right: &right, frameCount: left.count,
                      sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create ValveAmplifier.swift**

```swift
// Sources/GroovyBox/DSP/ValveAmplifier.swift
import Foundation
import Accelerate

class ValveAmplifier: MasterBusEffect {
    let name = "Valve"
    var bypass = false

    let defaultParams: [String: Double] = [
        "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 0.3,
        "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0.0,
        "valve_out_gain": 0.7, "valve_mix": 0.6, "valve_tube": 0
    ]

    // Sag envelope state per channel
    private var envL: Float = 0
    private var envR: Float = 0
    private var sagL: Float = 0
    private var sagR: Float = 0

    // Input/output highpass
    private var inHPL: BiquadFilter
    private var inHPR: BiquadFilter
    private var outHPL: BiquadFilter
    private var outHPR: BiquadFilter

    // Tube mu presets
    private static let tubeMus: [Float] = [100, 20, 200, 70, 100]  // 12AX7, 12AU7, EF86, 6SL7, Custom

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        inHPL = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        inHPR = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        outHPL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        outHPR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let drive = Float(max(0.5, min(6.0, params["valve_drive"] ?? 2.0)))
        let bias = Float(max(0.3, min(0.8, params["valve_bias"] ?? 0.5)))
        let sagAmt = Float(max(0.0, min(1.0, params["valve_sag_amt"] ?? 0.3)))
        let sagAtkMs = Float(max(1.0, min(50.0, params["valve_sag_atk"] ?? 10)))
        let sagRelMs = Float(max(50.0, min(1000.0, params["valve_sag_rel"] ?? 250)))
        let even = Float(max(0.0, min(1.0, params["valve_even"] ?? 0.0)))
        let outGain = Float(max(0.1, min(2.0, params["valve_out_gain"] ?? 0.7)))
        let mix = Float(max(0.0, min(1.0, params["valve_mix"] ?? 0.6)))
        let tubeIdx = max(0, min(4, Int(params["valve_tube"] ?? 0)))
        let mu = Self.tubeMus[tubeIdx]

        let sr = Float(sampleRate)
        let envAtk = envCoeff(timeMs: 0.5, sampleRate: sr)
        let sagAtk = envCoeff(timeMs: sagAtkMs, sampleRate: sr)
        let sagRel = envCoeff(timeMs: sagRelMs, sampleRate: sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP
            let hpL = inHPL.processSample(dryL)
            let hpR = inHPR.processSample(dryR)

            // Triode curve
            let triL = triodeCurve(hpL, mu: mu, drive: drive, bias: bias)
            let triR = triodeCurve(hpR, mu: mu, drive: drive, bias: bias)

            // Plate sag envelope
            envL += (abs(triL) - envL) * envAtk
            envR += (abs(triR) - envR) * envAtk
            // Sag builds slowly, releases slowly
            let sagEnvL: Float = envL > sagL ? sagAtk : sagRel
            let sagEnvR: Float = envR > sagR ? sagAtk : sagRel
            sagL += (envL - sagL) * sagEnvL
            sagR += (envR - sagR) * sagEnvR
            let sagGainL = 1.0 / (1.0 + sagAmt * sagL)
            let sagGainR = 1.0 / (1.0 + sagAmt * sagR)

            var outL = triL * sagGainL * outGain
            var outR = triR * sagGainR * outGain

            // Output HP
            outL = outHPL.processSample(outL)
            outR = outHPR.processSample(outR)

            // Even harmonic trim (mild wavefold)
            if even > 0.01 {
                outL = outL + even * 0.1 * (outL * outL) * (outL >= 0 ? 1 : -1)
                outR = outR + even * 0.1 * (outR * outR) * (outR >= 0 ? 1 : -1)
            }

            // Safety clip
            let cL = tanh(outL)
            let cR = tanh(outR)

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }

    /// Child-Langmuir 3/2 power law triode, push-pull approximation.
    private func triodeCurve(_ x: Float, mu: Float, drive: Float, bias: Float) -> Float {
        let vgk = x * drive
        let pos = max(vgk + bias / mu, 0)
        let neg = max(-vgk + bias / mu, 0)
        // pow(x, 1.5) = x * sqrt(x)
        return pos * sqrt(pos) - neg * sqrt(neg)
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter "Master Bus"`
Expected: 4 valve tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/ValveAmplifier.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add ValveAmplifier with triode curve and plate sag"
```

---

### Task 6: ConsoleBusAccumulation Effect

**Files:**
- Create: `Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift`
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/MasterBusTests.swift`:

```swift
    @Test("ConsoleBus produces output")
    func consoleBusDefaults() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "bus_slew": 0.97, "bus_channels": 32, "bus_drive": 1.06,
            "bus_asym": 0.08, "bus_density": 0.005,
            "bus_air_freq": 14000, "bus_air_gain": 1.5, "bus_mix": 1.0
        ]
        bus.process(left: &left, right: &right, frameCount: 4096,
                    sampleRate: 44100, params: params)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("ConsoleBus bypass is passthrough")
    func consoleBusBypass() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        bus.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        bus.process(left: &left, right: &right, frameCount: 4,
                    sampleRate: 44100, params: [:])
        for i in 0..<4 { #expect(left[i] == origL[i]) }
    }

    @Test("ConsoleBus slew limiter caps sample deltas")
    func consoleBusSlew() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        // Sharp edge that should be softened by slew
        var left: [Float] = [0, 0, 0, 1, 1, 1, -1, -1]
        var right = left
        let params: [String: Double] = [
            "bus_slew": 0.5, "bus_channels": 32, "bus_drive": 1.0,
            "bus_asym": 0.0, "bus_density": 0.0,
            "bus_air_freq": 14000, "bus_air_gain": 0.0, "bus_mix": 1.0
        ]
        bus.process(left: &left, right: &right, frameCount: 8,
                    sampleRate: 44100, params: params)
        // First rising edge (sample 3) should be limited by slew
        // Max delta between consecutive samples should be <= effective slew rate
        var maxDelta: Float = 0
        for i in 1..<8 {
            maxDelta = max(maxDelta, abs(left[i] - left[i-1]))
        }
        #expect(maxDelta < 1.0, "Slew limiter should bound sample deltas")
    }

    @Test("ConsoleBus no NaN at extreme settings")
    func consoleBusNoNaN() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "bus_slew": 0.85, "bus_channels": 64, "bus_drive": 1.3,
            "bus_asym": 0.3, "bus_density": 0.02,
            "bus_air_freq": 20000, "bus_air_gain": 6, "bus_mix": 1.0
        ]
        bus.process(left: &left, right: &right, frameCount: left.count,
                    sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create ConsoleBusAccumulation.swift**

```swift
// Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift
import Foundation
import Accelerate

class ConsoleBusAccumulation: MasterBusEffect {
    let name = "Console Bus"
    var bypass = false

    let defaultParams: [String: Double] = [
        "bus_slew": 0.97, "bus_channels": 32, "bus_drive": 1.06,
        "bus_asym": 0.08, "bus_density": 0.005,
        "bus_air_freq": 14000, "bus_air_gain": 1.5, "bus_mix": 1.0
    ]

    // Slew state per channel
    private var slewPrevL: Float = 0
    private var slewPrevR: Float = 0
    // Density feedback state per channel
    private var densityPrevL: Float = 0
    private var densityPrevR: Float = 0
    // Air shelf filters
    private var airL: BiquadFilter
    private var airR: BiquadFilter
    private var cachedAirFreq: Double = -1
    private var cachedAirGain: Double = -1
    private let sampleRate: Float

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        self.sampleRate = sr
        airL = BiquadFilter.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
        airR = BiquadFilter.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let slew = Float(max(0.85, min(1.0, params["bus_slew"] ?? 0.97)))
        let channels = max(8, min(64, Int(params["bus_channels"] ?? 32)))
        let drive = Float(max(1.0, min(1.3, params["bus_drive"] ?? 1.06)))
        let asym = Float(max(0.0, min(0.3, params["bus_asym"] ?? 0.08)))
        let density = Float(max(0.0, min(0.02, params["bus_density"] ?? 0.005)))
        let airFreq = params["bus_air_freq"] ?? 14000
        let airGain = params["bus_air_gain"] ?? 1.5
        let mix = Float(max(0.0, min(1.0, params["bus_mix"] ?? 1.0)))

        let sr = self.sampleRate

        // Effective slew rate scales with channel count
        let effectiveSlew = 1.0 - (1.0 - slew) * Float(channels) / 32.0

        // Rebuild air shelf when params change
        if airFreq != cachedAirFreq || airGain != cachedAirGain {
            cachedAirFreq = airFreq
            cachedAirGain = airGain
            airL = BiquadFilter.highShelf(freq: Float(airFreq), gain_dB: Float(airGain),
                                           q: 0.707, sampleRate: sr)
            airR = BiquadFilter.highShelf(freq: Float(airFreq), gain_dB: Float(airGain),
                                           q: 0.707, sampleRate: sr)
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Slew limiter
            let deltaL = dryL - slewPrevL
            let deltaR = dryR - slewPrevR
            let limitedL = slewPrevL + max(-effectiveSlew, min(effectiveSlew, deltaL))
            let limitedR = slewPrevR + max(-effectiveSlew, min(effectiveSlew, deltaR))
            slewPrevL = limitedL
            slewPrevR = limitedR

            // Low-end density feedback (1-sample IIR)
            let denseL = limitedL + density * densityPrevL
            let denseR = limitedR + density * densityPrevR
            densityPrevL = denseL
            densityPrevR = denseR

            // Summing bus distortion (asymmetric soft sat)
            var satL = denseL * drive
            var satR = denseR * drive
            if satL >= 0 {
                satL = tanh(satL * (1 + asym))
            } else {
                satL = tanh(satL * (1 - asym))
            }
            if satR >= 0 {
                satR = tanh(satR * (1 + asym))
            } else {
                satR = tanh(satR * (1 - asym))
            }

            // Air shelf
            let airOutL = airL.processSample(satL)
            let airOutR = airR.processSample(satR)

            // Safety
            let cL = max(-0.99, min(0.99, airOutL))
            let cR = max(-0.99, min(0.99, airOutR))

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter "Master Bus"`
Expected: 4 console bus tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add ConsoleBusAccumulation with slew + density + air shelf"
```

---

### Task 7: Chain Integration

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

- [ ] **Step 1: Update masterBusChain initialization**

In `SequencerEngine.swift`, find the line in `start()`:

```swift
        masterBusChain.effects = [BusCompressor(), BusLimiter()]
```

Replace it with:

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

- [ ] **Step 2: Add setAnalogParams method**

In `SequencerEngine.swift`, right after the existing `setDynamicsParams` method, add:

```swift
    func setAnalogParams(_ params: [String: Double]) {
        // Merge analog params into the shared chain dict
        for (key, value) in params {
            masterBusChain.params[key] = value
        }
        // Update bypass flags on the 4 analog effects
        for effect in masterBusChain.effects {
            if effect is TapeMachine {
                effect.bypass = (params["tape_bypass"] ?? 0) > 0.5
            } else if effect is TransformerSaturation {
                effect.bypass = (params["xform_bypass"] ?? 0) > 0.5
            } else if effect is ValveAmplifier {
                effect.bypass = (params["valve_bypass"] ?? 0) > 0.5
            } else if effect is ConsoleBusAccumulation {
                effect.bypass = (params["bus_bypass"] ?? 0) > 0.5
            }
        }
    }
```

- [ ] **Step 3: Build and run full test suite**

Run: `swift test`
Expected: All tests pass (including existing dynamics and new analog effects)

- [ ] **Step 4: Commit**

```
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: add all 4 analog effects to masterBusChain and setAnalogParams"
```

---

### Task 8: FXPanel UI -- Tape and Transformer Sections

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

This task adds 2 of the 4 sections to keep each commit small. Task 9 adds Valve and Console Bus. We split the work to stay within Swift type-checker limits for large view bodies.

- [ ] **Step 1: Add callback and state to FXPanel**

In `Sources/GroovyBox/Views/FXPanel.swift`, add a new property:

```swift
    let onAnalogChanged: ([String: Double]) -> Void
```

Add @State vars for tape and transformer params (near the existing reverb state vars):

```swift
    // Tape state
    @State private var tapeBypass = false
    @State private var tapeDrive: Double = 1.5
    @State private var tapeSatA: Double = 0.5
    @State private var tapeSatK: Double = 1.2
    @State private var tapeHeadBump: Double = 3.0
    @State private var tapeWow: Double = 0.003
    @State private var tapeFlutter: Double = 0.001
    @State private var tapeNoise: Double = 0.004
    @State private var tapeMix: Double = 0.85
    @State private var tapeSpeed: Double = 1

    // Transformer state
    @State private var xformBypass = false
    @State private var xformDrive: Double = 1.8
    @State private var xformSat: Double = 0.4
    @State private var xformHP: Double = 30
    @State private var xformResonance: Double = 0.05
    @State private var xformHarmonic: Double = 0.3
    @State private var xformFluxLeak: Double = 0.001
    @State private var xformMix: Double = 0.7
    @State private var xformCore: Double = 0
```

- [ ] **Step 2: Add pushAnalogState method**

In FXPanel, add a new method near the existing `pushDynamicsState`:

```swift
    private func pushAnalogState() {
        let params: [String: Double] = [
            // Tape
            "tape_drive": tapeDrive, "tape_sat_a": tapeSatA, "tape_sat_k": tapeSatK,
            "tape_head_bump": tapeHeadBump, "tape_wow": tapeWow,
            "tape_flutter": tapeFlutter, "tape_noise": tapeNoise,
            "tape_mix": tapeMix, "tape_speed": tapeSpeed,
            "tape_bypass": tapeBypass ? 1 : 0,
            // Transformer
            "xform_drive": xformDrive, "xform_sat": xformSat, "xform_hp": xformHP,
            "xform_resonance": xformResonance, "xform_harmonic": xformHarmonic,
            "xform_flux_leak": xformFluxLeak, "xform_mix": xformMix,
            "xform_core": xformCore,
            "xform_bypass": xformBypass ? 1 : 0
        ]
        onAnalogChanged(params)
    }
```

Note: Task 9 will extend this method to include valve and bus params.

- [ ] **Step 3: Add Tape section to master scroll**

In the FXPanel body, in the master-mode scroll (`if showMaster`) section, after the existing DYNAMICS section, add:

```swift
                    if showMaster {
                        Divider().frame(height: 60)

                        // Tape section
                        VStack(spacing: 8) {
                            Button {
                                tapeBypass.toggle()
                                pushAnalogState()
                            } label: {
                                Text(tapeBypass ? "TAPE OFF" : "TAPE")
                                    .font(GroovyTheme.mono(11, weight: .bold))
                                    .foregroundStyle(tapeBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 4)
                                        .fill(tapeBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 12) {
                                KnobView(label: "DRIVE", value: $tapeDrive, range: 0.5...4, color: GroovyTheme.accent)
                                KnobView(label: "SAT A", value: $tapeSatA, range: 0.1...2, color: GroovyTheme.accent)
                                KnobView(label: "SAT K", value: $tapeSatK, range: 0.1...5, color: GroovyTheme.accent)
                                KnobView(label: "HEAD", value: $tapeHeadBump, range: 0...8, color: GroovyTheme.accent)
                                KnobView(label: "WOW", value: $tapeWow, range: 0...0.02, color: GroovyTheme.accent)
                                KnobView(label: "FLUT", value: $tapeFlutter, range: 0...0.01, color: GroovyTheme.accent)
                                KnobView(label: "NOISE", value: $tapeNoise, range: 0...0.05, color: GroovyTheme.accent)
                                KnobView(label: "MIX", value: $tapeMix, range: 0...1, color: GroovyTheme.accent)
                            }
                        }
                        .fixedSize()

                        Divider().frame(height: 60)

                        // Transformer section
                        VStack(spacing: 8) {
                            Button {
                                xformBypass.toggle()
                                pushAnalogState()
                            } label: {
                                Text(xformBypass ? "XFORM OFF" : "XFORM")
                                    .font(GroovyTheme.mono(11, weight: .bold))
                                    .foregroundStyle(xformBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 4)
                                        .fill(xformBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 12) {
                                KnobView(label: "DRIVE", value: $xformDrive, range: 0.5...4, color: GroovyTheme.accent)
                                KnobView(label: "SAT", value: $xformSat, range: 0...1, color: GroovyTheme.accent)
                                KnobView(label: "HP", value: $xformHP, range: 10...120, color: GroovyTheme.accent)
                                KnobView(label: "RESO", value: $xformResonance, range: 0...0.3, color: GroovyTheme.accent)
                                KnobView(label: "HARM", value: $xformHarmonic, range: 0...1, color: GroovyTheme.accent)
                                KnobView(label: "LEAK", value: $xformFluxLeak, range: 0...0.05, color: GroovyTheme.accent)
                                KnobView(label: "MIX", value: $xformMix, range: 0...1, color: GroovyTheme.accent)
                            }
                        }
                        .fixedSize()
                    }
```

- [ ] **Step 4: Add analog observers**

At the bottom of `FXPanel.swift` near the other observer ViewModifier structs, add:

```swift
private struct TapeObserver: ViewModifier {
    @Binding var tapeBypass: Bool
    @Binding var tapeDrive: Double
    @Binding var tapeSatA: Double
    @Binding var tapeSatK: Double
    @Binding var tapeHeadBump: Double
    @Binding var tapeWow: Double
    @Binding var tapeFlutter: Double
    @Binding var tapeNoise: Double
    @Binding var tapeMix: Double
    @Binding var tapeSpeed: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: tapeBypass) { pushAnalogState() }
            .onChange(of: tapeDrive) { pushAnalogState() }
            .onChange(of: tapeSatA) { pushAnalogState() }
            .onChange(of: tapeSatK) { pushAnalogState() }
            .onChange(of: tapeHeadBump) { pushAnalogState() }
            .onChange(of: tapeWow) { pushAnalogState() }
            .onChange(of: tapeFlutter) { pushAnalogState() }
            .onChange(of: tapeNoise) { pushAnalogState() }
            .onChange(of: tapeMix) { pushAnalogState() }
            .onChange(of: tapeSpeed) { pushAnalogState() }
    }
}

private struct XformObserver: ViewModifier {
    @Binding var xformBypass: Bool
    @Binding var xformDrive: Double
    @Binding var xformSat: Double
    @Binding var xformHP: Double
    @Binding var xformResonance: Double
    @Binding var xformHarmonic: Double
    @Binding var xformFluxLeak: Double
    @Binding var xformMix: Double
    @Binding var xformCore: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: xformBypass) { pushAnalogState() }
            .onChange(of: xformDrive) { pushAnalogState() }
            .onChange(of: xformSat) { pushAnalogState() }
            .onChange(of: xformHP) { pushAnalogState() }
            .onChange(of: xformResonance) { pushAnalogState() }
            .onChange(of: xformHarmonic) { pushAnalogState() }
            .onChange(of: xformFluxLeak) { pushAnalogState() }
            .onChange(of: xformMix) { pushAnalogState() }
            .onChange(of: xformCore) { pushAnalogState() }
    }
}
```

Apply them in the body near the existing observer modifier calls:

```swift
            .modifier(TapeObserver(
                tapeBypass: $tapeBypass, tapeDrive: $tapeDrive,
                tapeSatA: $tapeSatA, tapeSatK: $tapeSatK,
                tapeHeadBump: $tapeHeadBump, tapeWow: $tapeWow,
                tapeFlutter: $tapeFlutter, tapeNoise: $tapeNoise,
                tapeMix: $tapeMix, tapeSpeed: $tapeSpeed,
                pushAnalogState: pushAnalogState
            ))
            .modifier(XformObserver(
                xformBypass: $xformBypass, xformDrive: $xformDrive,
                xformSat: $xformSat, xformHP: $xformHP,
                xformResonance: $xformResonance, xformHarmonic: $xformHarmonic,
                xformFluxLeak: $xformFluxLeak, xformMix: $xformMix,
                xformCore: $xformCore,
                pushAnalogState: pushAnalogState
            ))
```

- [ ] **Step 5: Thread onAnalogChanged through EditorPanel**

In `Sources/GroovyBox/Views/EditorPanel.swift`, add a new optional property:

```swift
    var onAnalogChanged: (([String: Double]) -> Void)?
```

In the `FXPanel(...)` instantiation, add the parameter after `onReverbChanged`:

```swift
                        onAnalogChanged: onAnalogChanged ?? { _ in },
```

- [ ] **Step 6: Wire in ContentView**

In `Sources/GroovyBox/ContentView.swift`, add after the `onReverbChanged` closure in the `EditorPanel(...)` instantiation:

```swift
                            onAnalogChanged: { params in
                                engine.setAnalogParams(params)
                            },
```

- [ ] **Step 7: Build and test**

Run: `swift build`
Expected: Build succeeds

Run: `swift test`
Expected: All tests pass

- [ ] **Step 8: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/EditorPanel.swift Sources/GroovyBox/ContentView.swift
git commit -m "feat: add TAPE and XFORM sections to master FX panel"
```

---

### Task 9: FXPanel UI -- Valve and Console Bus Sections

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

- [ ] **Step 1: Add Valve and Console Bus state**

In `FXPanel.swift`, after the Transformer state vars added in Task 8, add:

```swift
    // Valve state
    @State private var valveBypass = false
    @State private var valveDrive: Double = 2.0
    @State private var valveBias: Double = 0.5
    @State private var valveSagAmt: Double = 0.3
    @State private var valveSagAtk: Double = 10
    @State private var valveSagRel: Double = 250
    @State private var valveEven: Double = 0
    @State private var valveOutGain: Double = 0.7
    @State private var valveMix: Double = 0.6
    @State private var valveTube: Double = 0

    // Console Bus state
    @State private var busBypass = false
    @State private var busSlew: Double = 0.97
    @State private var busChannels: Double = 32
    @State private var busDrive: Double = 1.06
    @State private var busAsym: Double = 0.08
    @State private var busDensity: Double = 0.005
    @State private var busAirFreq: Double = 14000
    @State private var busAirGain: Double = 1.5
    @State private var busMix: Double = 1.0
```

- [ ] **Step 2: Extend pushAnalogState to include valve + bus**

Replace the existing `pushAnalogState` method from Task 8 with:

```swift
    private func pushAnalogState() {
        let params: [String: Double] = [
            // Tape
            "tape_drive": tapeDrive, "tape_sat_a": tapeSatA, "tape_sat_k": tapeSatK,
            "tape_head_bump": tapeHeadBump, "tape_wow": tapeWow,
            "tape_flutter": tapeFlutter, "tape_noise": tapeNoise,
            "tape_mix": tapeMix, "tape_speed": tapeSpeed,
            "tape_bypass": tapeBypass ? 1 : 0,
            // Transformer
            "xform_drive": xformDrive, "xform_sat": xformSat, "xform_hp": xformHP,
            "xform_resonance": xformResonance, "xform_harmonic": xformHarmonic,
            "xform_flux_leak": xformFluxLeak, "xform_mix": xformMix,
            "xform_core": xformCore,
            "xform_bypass": xformBypass ? 1 : 0,
            // Valve
            "valve_drive": valveDrive, "valve_bias": valveBias,
            "valve_sag_amt": valveSagAmt, "valve_sag_atk": valveSagAtk,
            "valve_sag_rel": valveSagRel, "valve_even": valveEven,
            "valve_out_gain": valveOutGain, "valve_mix": valveMix,
            "valve_tube": valveTube,
            "valve_bypass": valveBypass ? 1 : 0,
            // Console Bus
            "bus_slew": busSlew, "bus_channels": busChannels,
            "bus_drive": busDrive, "bus_asym": busAsym,
            "bus_density": busDensity,
            "bus_air_freq": busAirFreq, "bus_air_gain": busAirGain,
            "bus_mix": busMix,
            "bus_bypass": busBypass ? 1 : 0
        ]
        onAnalogChanged(params)
    }
```

- [ ] **Step 3: Add Valve and Console Bus sections to master scroll**

After the XFORM section in the `if showMaster` block, add:

```swift
                        Divider().frame(height: 60)

                        // Valve section
                        VStack(spacing: 8) {
                            Button {
                                valveBypass.toggle()
                                pushAnalogState()
                            } label: {
                                Text(valveBypass ? "VALVE OFF" : "VALVE")
                                    .font(GroovyTheme.mono(11, weight: .bold))
                                    .foregroundStyle(valveBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 4)
                                        .fill(valveBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 12) {
                                KnobView(label: "DRIVE", value: $valveDrive, range: 0.5...6, color: GroovyTheme.accent)
                                KnobView(label: "BIAS", value: $valveBias, range: 0.3...0.8, color: GroovyTheme.accent)
                                KnobView(label: "SAG", value: $valveSagAmt, range: 0...1, color: GroovyTheme.accent)
                                KnobView(label: "SAG ATK", value: $valveSagAtk, range: 1...50, color: GroovyTheme.accent)
                                KnobView(label: "SAG REL", value: $valveSagRel, range: 50...1000, color: GroovyTheme.accent)
                                KnobView(label: "EVEN", value: $valveEven, range: 0...1, color: GroovyTheme.accent)
                                KnobView(label: "OUT", value: $valveOutGain, range: 0.1...2, color: GroovyTheme.accent)
                                KnobView(label: "MIX", value: $valveMix, range: 0...1, color: GroovyTheme.accent)
                            }
                        }
                        .fixedSize()

                        Divider().frame(height: 60)

                        // Console Bus section
                        VStack(spacing: 8) {
                            Button {
                                busBypass.toggle()
                                pushAnalogState()
                            } label: {
                                Text(busBypass ? "BUS OFF" : "BUS")
                                    .font(GroovyTheme.mono(11, weight: .bold))
                                    .foregroundStyle(busBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 4)
                                        .fill(busBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
                            }
                            .buttonStyle(.plain)

                            HStack(spacing: 12) {
                                KnobView(label: "SLEW", value: $busSlew, range: 0.85...1, color: GroovyTheme.accent)
                                KnobView(label: "CH", value: $busChannels, range: 8...64, color: GroovyTheme.accent)
                                KnobView(label: "DRIVE", value: $busDrive, range: 1...1.3, color: GroovyTheme.accent)
                                KnobView(label: "ASYM", value: $busAsym, range: 0...0.3, color: GroovyTheme.accent)
                                KnobView(label: "DENS", value: $busDensity, range: 0...0.02, color: GroovyTheme.accent)
                                KnobView(label: "AIR FQ", value: $busAirFreq, range: 8000...20000, color: GroovyTheme.accent)
                                KnobView(label: "AIR DB", value: $busAirGain, range: -3...6, color: GroovyTheme.accent)
                                KnobView(label: "MIX", value: $busMix, range: 0...1, color: GroovyTheme.accent)
                            }
                        }
                        .fixedSize()
```

- [ ] **Step 4: Add valve and bus observer modifiers**

At the bottom of `FXPanel.swift` after the existing `TapeObserver` and `XformObserver`, add:

```swift
private struct ValveObserver: ViewModifier {
    @Binding var valveBypass: Bool
    @Binding var valveDrive: Double
    @Binding var valveBias: Double
    @Binding var valveSagAmt: Double
    @Binding var valveSagAtk: Double
    @Binding var valveSagRel: Double
    @Binding var valveEven: Double
    @Binding var valveOutGain: Double
    @Binding var valveMix: Double
    @Binding var valveTube: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: valveBypass) { pushAnalogState() }
            .onChange(of: valveDrive) { pushAnalogState() }
            .onChange(of: valveBias) { pushAnalogState() }
            .onChange(of: valveSagAmt) { pushAnalogState() }
            .onChange(of: valveSagAtk) { pushAnalogState() }
            .onChange(of: valveSagRel) { pushAnalogState() }
            .onChange(of: valveEven) { pushAnalogState() }
            .onChange(of: valveOutGain) { pushAnalogState() }
            .onChange(of: valveMix) { pushAnalogState() }
            .onChange(of: valveTube) { pushAnalogState() }
    }
}

private struct BusObserver: ViewModifier {
    @Binding var busBypass: Bool
    @Binding var busSlew: Double
    @Binding var busChannels: Double
    @Binding var busDrive: Double
    @Binding var busAsym: Double
    @Binding var busDensity: Double
    @Binding var busAirFreq: Double
    @Binding var busAirGain: Double
    @Binding var busMix: Double
    let pushAnalogState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: busBypass) { pushAnalogState() }
            .onChange(of: busSlew) { pushAnalogState() }
            .onChange(of: busChannels) { pushAnalogState() }
            .onChange(of: busDrive) { pushAnalogState() }
            .onChange(of: busAsym) { pushAnalogState() }
            .onChange(of: busDensity) { pushAnalogState() }
            .onChange(of: busAirFreq) { pushAnalogState() }
            .onChange(of: busAirGain) { pushAnalogState() }
            .onChange(of: busMix) { pushAnalogState() }
    }
}
```

Apply them in the body alongside the existing modifier calls:

```swift
            .modifier(ValveObserver(
                valveBypass: $valveBypass, valveDrive: $valveDrive,
                valveBias: $valveBias,
                valveSagAmt: $valveSagAmt, valveSagAtk: $valveSagAtk,
                valveSagRel: $valveSagRel,
                valveEven: $valveEven, valveOutGain: $valveOutGain,
                valveMix: $valveMix, valveTube: $valveTube,
                pushAnalogState: pushAnalogState
            ))
            .modifier(BusObserver(
                busBypass: $busBypass,
                busSlew: $busSlew, busChannels: $busChannels,
                busDrive: $busDrive, busAsym: $busAsym,
                busDensity: $busDensity,
                busAirFreq: $busAirFreq, busAirGain: $busAirGain,
                busMix: $busMix,
                pushAnalogState: pushAnalogState
            ))
```

- [ ] **Step 5: Build and test**

Run: `swift build`
Expected: Build succeeds

Run: `swift test`
Expected: All tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: add VALVE and BUS sections to master FX panel"
```

---

### Task 10: Update Documentation

**Files:**
- Modify: `TODO.md`
- Modify: `README.md`

- [ ] **Step 1: Mark analog emulation done in TODO.md**

In `TODO.md` v0.6 section, change:

```
- [ ] Master bus analog emulation -- Tape Machine, Transformer Saturation, Valve Amplifier, Console Bus (see MASTER_BUS_EFFECTS.md)
```

to:

```
- [x] Master bus analog emulation -- Tape Machine, Transformer Saturation, Valve Amplifier, Console Bus
```

- [ ] **Step 2: Add analog emulation to README.md feature list**

In `README.md`, find the features list. Add a new line after the "6 reverb effects" entry:

```markdown
- **Analog emulation on master bus** -- Tape Machine (hysteresis + wow/flutter), Transformer Saturation (flux model), Valve Amplifier (triode + plate sag), Console Bus (slew + density + air)
```

- [ ] **Step 3: Commit**

```
git add TODO.md README.md
git commit -m "docs: mark master bus analog emulation as done"
```
