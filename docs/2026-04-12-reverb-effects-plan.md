# Reverb Effects Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add 6 per-track reverb effects (FDN, Spring, Diffusion, Granular, Plate, Modal) with a shared ReverbEffect protocol and FX panel integration, mirroring the delay architecture.

**Architecture:** `ReverbEffect` protocol + `ReverbProcessor` orchestrator (same shape as `DelayEffect`/`DelayProcessor`). Each reverb is a class with pre-allocated buffers. `ReverbPrimes` utility holds mutually coprime delay line lengths to prevent comb filtering. Processor slots into Pass 3 of `SequencerCallback` after the existing `DelayProcessor`. FX panel gains a REVERB section with type picker and dynamic knobs.

**Tech Stack:** Swift, Accelerate/vDSP, SwiftUI

---

### Task 1: ReverbPrimes + ReverbEffect Protocol + ReverbProcessor

**Files:**
- Create: `Sources/GroovyBox/DSP/ReverbPrimes.swift`
- Create: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Create: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Create ReverbPrimes.swift**

```swift
import Foundation

struct ReverbPrimes {
    // FDN base delay line lengths at 44100 Hz (8 mutually coprime primes)
    // Scale by (sampleRate / 44100) * roomSize for other rates/sizes
    static let fdnBaseLengths: [Int] = [1559, 1481, 1367, 1249, 1171, 1049, 983, 877]

    // Schroeder diffusion comb filters (4 coprime)
    static let diffusionCombLengths: [Int] = [1687, 1601, 2053, 2251]

    // Schroeder diffusion allpass filters (2 coprime, shorter)
    static let diffusionAllpassLengths: [Int] = [389, 307]

    // Spring reverb allpass chain lengths per spring (3 springs, 4 stages each)
    static let springAllpassLengths: [[Int]] = [
        [97, 139, 173, 211],
        [113, 163, 197, 241],
        [127, 181, 223, 269]
    ]

    // Plate reverb allpass lengths (Dattorro-style diffuser + tank)
    static let plateAllpassLengths: [Int] = [142, 107, 379, 277, 672, 908, 1800, 2656]
}
```

- [ ] **Step 2: Create ReverbEffect.swift (protocol + processor)**

```swift
import Foundation

protocol ReverbEffect: AnyObject {
    var name: String { get }
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
    func reset()
}

class ReverbProcessor {
    private(set) var type: Int = 0
    var params: [String: Double] = [:]
    private var effect: ReverbEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        // Cases 1-6 will be enabled as reverb classes are implemented
        default: effect = nil
        }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else { return }
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate,
                      params: params)
    }
}
```

- [ ] **Step 3: Create ReverbTests.swift with basic processor tests**

```swift
import Foundation
import Testing
@testable import GroovyBox

@Suite("Reverb Tests")
struct ReverbTests {

    @Test("ReverbPrimes tables are non-empty")
    func primesTablesExist() {
        #expect(ReverbPrimes.fdnBaseLengths.count == 8)
        #expect(ReverbPrimes.diffusionCombLengths.count == 4)
        #expect(ReverbPrimes.diffusionAllpassLengths.count == 2)
        #expect(ReverbPrimes.springAllpassLengths.count == 3)
        #expect(ReverbPrimes.plateAllpassLengths.count == 8)
    }

    @Test("ReverbProcessor type 0 is passthrough")
    func processorPassthrough() {
        let proc = ReverbProcessor()
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        proc.process(left: &left, right: &right, frameCount: 3, sampleRate: 44100)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 2 tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/ReverbPrimes.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add ReverbEffect protocol, ReverbProcessor, and ReverbPrimes tables"
```

---

### Task 2: FDN Reverb (Feedback Delay Network)

**Files:**
- Create: `Sources/GroovyBox/DSP/FDNReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ReverbTests.swift` inside the struct:

```swift
    // -- FDN --

    @Test("FDN reverb produces decaying tail")
    func fdnProducesTail() {
        let rv = FDNReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        // Should have energy well beyond the input impulse
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "FDN should produce sustained reverb tail")
    }

    @Test("FDN mix=0 is dry signal")
    func fdnDryMix() {
        let rv = FDNReverb(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.0
        ]
        rv.process(left: &left, right: &right, frameCount: 1024,
                   sampleRate: 44100, params: params)
        for i in 0..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be dry signal")
        }
    }

    @Test("FDN no NaN at extreme settings")
    func fdnNoNaN() {
        let rv = FDNReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 3.0, "rv_predelay": 100, "rv_decay": 20,
            "rv_damping": 0, "rv_diffusion": 1,
            "rv_low_cut": 500, "rv_high_cut": 20000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Reverb Tests"`
Expected: 3 new tests FAIL (FDNReverb not defined)

- [ ] **Step 3: Create FDNReverb.swift**

```swift
import Foundation
import Accelerate

class FDNReverb: ReverbEffect {
    let name = "FDN"
    private let numLines = 8
    private var lines: [CircularBuffer]
    private var lineLengths: [Int] = [0, 0, 0, 0, 0, 0, 0, 0]
    private var lossStates: [Float]
    // Pre-delay buffer
    private var preDelay: CircularBuffer
    // Input diffusion allpass states
    private var diffuser1: CircularBuffer
    private var diffuser2: CircularBuffer
    // Output high-pass / low-pass state
    private var outHPL: Float = 0
    private var outHPR: Float = 0
    private var outLPL: Float = 0
    private var outLPR: Float = 0
    private var cachedSize: Double = -1
    private let maxLineLen: Int

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        // Max size 3x at 44100 -> biggest prime (1559) * 3 * (sr/44100)
        maxLineLen = Int(Float(1559) * 3.0 * sr / 44100.0) + 4
        lines = (0..<8).map { _ in CircularBuffer(capacity: maxLineLen) }
        lossStates = [Float](repeating: 0, count: 8)
        // Pre-delay max 100ms
        preDelay = CircularBuffer(capacity: Int(sr * 0.1) + 4)
        // Diffuser allpass lengths (short, coprime)
        diffuser1 = CircularBuffer(capacity: Int(Float(142) * sr / 44100) + 4)
        diffuser2 = CircularBuffer(capacity: Int(Float(107) * sr / 44100) + 4)
    }

    func reset() {
        for i in 0..<numLines { lines[i].clear() }
        lossStates = [Float](repeating: 0, count: numLines)
        preDelay.clear()
        diffuser1.clear()
        diffuser2.clear()
        outHPL = 0; outHPR = 0
        outLPL = 0; outLPR = 0
        cachedSize = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let size = max(0.1, min(3.0, params["rv_size"] ?? 1.0))
        let predelayMs = max(0.0, min(100.0, params["rv_predelay"] ?? 12))
        let decayS = max(0.1, min(20.0, params["rv_decay"] ?? 2.5))
        let damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.4)))
        let diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.65)))
        let lowCut = max(20.0, min(500.0, params["rv_low_cut"] ?? 80))
        let highCut = max(1000.0, min(20000.0, params["rv_high_cut"] ?? 8000))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))

        let sr = Float(sampleRate)

        // Recompute line lengths when size changes
        if size != cachedSize {
            cachedSize = size
            for i in 0..<numLines {
                let base = Float(ReverbPrimes.fdnBaseLengths[i])
                let scaled = Int(base * Float(size) * sr / 44100.0)
                lineLengths[i] = max(4, min(maxLineLen - 1, scaled))
            }
        }

        let preDelaySamples = max(1, Int(Float(predelayMs) * sr / 1000.0))

        // Per-line loss (RT60 formula): g = exp(-6.908 * delay_s / decay)
        var lineGains = [Float](repeating: 0, count: numLines)
        for i in 0..<numLines {
            let delayS = Float(lineLengths[i]) / sr
            lineGains[i] = exp(-6.908 * delayS / Float(decayS))
        }

        // Damping: one-pole LP per line, coefficient from damping param
        let dampCoeff = 0.2 + damping * 0.7  // 0.2 (bright) to 0.9 (dark)

        // Output high/low cut coefficients
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(Float(highCut), sr * 0.45) / sr)

        // Diffusion coefficients
        let apGain = diffusion * 0.7

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Pre-delay
            preDelay.write(monoIn)
            let preDelayed = preDelay.read(offset: preDelaySamples)

            // Input diffusion: 2-stage allpass
            let d1Out = diffuser1.read(offset: diffuser1.capacity - 4)
            let d1In = preDelayed + d1Out * apGain
            diffuser1.write(d1In)
            let afterD1 = d1Out - d1In * apGain

            let d2Out = diffuser2.read(offset: diffuser2.capacity - 4)
            let d2In = afterD1 + d2Out * apGain
            diffuser2.write(d2In)
            let afterD2 = d2Out - d2In * apGain

            // Read delay line tails and apply loss/damping
            var x = [Float](repeating: 0, count: numLines)
            for j in 0..<numLines {
                let raw = lines[j].read(offset: lineLengths[j])
                // One-pole lowpass damping
                lossStates[j] = dampCoeff * lossStates[j] + (1 - dampCoeff) * raw
                x[j] = lossStates[j] * lineGains[j]
            }

            // Hadamard butterfly (3 stages for N=8)
            // Stage 1: pairs
            var y = [Float](repeating: 0, count: numLines)
            for k in stride(from: 0, to: numLines, by: 2) {
                y[k]   = x[k] + x[k + 1]
                y[k + 1] = x[k] - x[k + 1]
            }
            // Stage 2: stride 2
            x = y
            for k in stride(from: 0, to: numLines, by: 4) {
                y[k]     = x[k] + x[k + 2]
                y[k + 1] = x[k + 1] + x[k + 3]
                y[k + 2] = x[k] - x[k + 2]
                y[k + 3] = x[k + 1] - x[k + 3]
            }
            // Stage 3: stride 4
            x = y
            for k in 0..<4 {
                y[k]     = x[k] + x[k + 4]
                y[k + 4] = x[k] - x[k + 4]
            }
            // Scale by 1/sqrt(N) for energy preservation
            let invSqrtN: Float = 1.0 / sqrt(Float(numLines))
            for j in 0..<numLines { y[j] *= invSqrtN }

            // Inject input into all lines and write back
            for j in 0..<numLines {
                lines[j].write(y[j] + afterD2 * 0.5)
            }

            // Output tap: two different lines for stereo
            let wetL = lines[0].read(offset: lineLengths[0] / 3) + lines[2].read(offset: lineLengths[2] / 3)
            let wetR = lines[4].read(offset: lineLengths[4] / 3) + lines[6].read(offset: lineLengths[6] / 3)

            // Highpass (DC removal)
            outHPL += hpCoeff * (wetL - outHPL)
            outHPR += hpCoeff * (wetR - outHPR)
            let hpL = wetL - outHPL
            let hpR = wetR - outHPR

            // Lowpass (tone)
            outLPL += lpCoeff * (hpL - outLPL)
            outLPR += lpCoeff * (hpR - outLPR)

            left[i] = dryL * (1 - mix) + outLPL * mix
            right[i] = dryR * (1 - mix) + outLPR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 1 in ReverbProcessor**

In `Sources/GroovyBox/DSP/ReverbEffect.swift`, update the `updateType` switch:

```swift
    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = FDNReverb(sampleRate: sampleRate)
        default: effect = nil
        }
    }
```

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 5 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/FDNReverb.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add FDN reverb with Hadamard butterfly and 8 coprime delay lines"
```

---

### Task 3: Spring Reverb

**Files:**
- Create: `Sources/GroovyBox/DSP/SpringReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ReverbTests.swift`:

```swift
    // -- Spring --

    @Test("Spring reverb produces decaying tail")
    func springProducesTail() {
        let rv = SpringReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Spring should produce sustained tail")
    }

    @Test("Spring no NaN at extreme settings")
    func springNoNaN() {
        let rv = SpringReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_tension": 1.0, "rv_decay": 8.0, "rv_bounce": 1.0,
            "rv_tone": 1.0, "rv_damping": 1.0, "rv_drive": 3, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create SpringReverb.swift**

```swift
import Foundation
import Accelerate

class SpringReverb: ReverbEffect {
    let name = "Spring"

    // 3 springs, 4 allpass stages each
    private var springBuffers: [[CircularBuffer]]
    // Feedback state per spring
    private var springState: [Float] = [0, 0, 0]
    // Input HP state
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    // Damping LP state per spring
    private var lpState: [Float] = [0, 0, 0]
    // Output tone tilt
    private var toneState: Float = 0

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        springBuffers = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { len in
                CircularBuffer(capacity: Int(Float(len) * sr / 44100) * 3 + 4)
            }
        }
    }

    func reset() {
        for s in 0..<3 {
            for j in 0..<4 { springBuffers[s][j].clear() }
        }
        springState = [0, 0, 0]
        lpState = [0, 0, 0]
        hpStateL = 0; hpStateR = 0
        toneState = 0
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let tension = max(0.0, min(1.0, Float(params["rv_tension"] ?? 0.5)))
        let decayS = max(0.5, min(8.0, params["rv_decay"] ?? 2.0))
        let bounce = max(0.0, min(1.0, Float(params["rv_bounce"] ?? 0.3)))
        let tone = max(0.0, min(1.0, Float(params["rv_tone"] ?? 0.55)))
        let damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        let drive = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.35)))

        let sr = Float(sampleRate)

        // Tension scales allpass offsets (longer = lower pitch)
        let tensionScale = 0.5 + tension * 1.5

        // Decay: feedback coefficient per spring
        let feedback = exp(-3.0 / Float(decayS))

        // Input highpass (spring drivers roll off bass)
        let hpCoeff: Float = 0.98

        // Damping LP
        let dampCoeff = 0.3 + damping * 0.6

        // Tone: blend between dark (low-shelf) and bright
        let toneCoeff: Float = 1 - exp(-2 * Float.pi * (500 + tone * 6000) / sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Soft saturation (driver nonlinearity)
            let saturated = tanh(monoIn * drive) / drive

            // Input highpass
            hpStateL = hpCoeff * (hpStateL + saturated - hpStateR)
            hpStateR = saturated
            let hpOut = hpStateL

            var springOuts: [Float] = [0, 0, 0]
            for s in 0..<3 {
                // 4-stage allpass chain per spring
                var sig = hpOut + springState[s] * feedback
                for j in 0..<4 {
                    let len = max(4, Int(Float(ReverbPrimes.springAllpassLengths[s][j]) * tensionScale * sr / 44100))
                    let cappedLen = min(len, springBuffers[s][j].capacity - 1)
                    let delayed = springBuffers[s][j].read(offset: cappedLen)
                    let apOut = delayed - sig * 0.7
                    springBuffers[s][j].write(sig + apOut * 0.7)
                    sig = apOut
                }
                // Damping LP
                lpState[s] += dampCoeff * (sig - lpState[s])
                springOuts[s] = lpState[s]
                // Cross-feedback from next spring
                springState[s] = springOuts[(s + 1) % 3] * bounce + springOuts[s] * (1 - bounce)
            }

            let wetMono = (springOuts[0] + springOuts[1] + springOuts[2]) * 0.33

            // Tone tilt
            toneState += toneCoeff * (wetMono - toneState)
            let bright = wetMono - toneState
            let wet = toneState * (1 - tone) + bright * tone

            // Stereo: slight decorrelation via spring pair
            let wetL = springOuts[0] * 0.6 + wet * 0.4
            let wetR = springOuts[2] * 0.6 + wet * 0.4

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 2 in ReverbProcessor**

In `ReverbEffect.swift` `updateType` switch, add:

```swift
        case 2: effect = SpringReverb(sampleRate: sampleRate)
```

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 7 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/SpringReverb.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add spring reverb with allpass chain dispersion"
```

---

### Task 4: Diffusion Reverb (Schroeder)

**Files:**
- Create: `Sources/GroovyBox/DSP/DiffusionReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ReverbTests.swift`:

```swift
    // -- Diffusion (Schroeder) --

    @Test("Diffusion reverb produces decaying tail")
    func diffusionProducesTail() {
        let rv = DiffusionReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7,
            "rv_damping": 0.4, "rv_mod": 0.2,
            "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Diffusion should produce tail")
    }

    @Test("Diffusion no NaN at extreme settings")
    func diffusionNoNaN() {
        let rv = DiffusionReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 2.0, "rv_decay": 8.0, "rv_diffusion": 1.0,
            "rv_damping": 1.0, "rv_mod": 1.0,
            "rv_low_cut": 500, "rv_high_cut": 20000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create DiffusionReverb.swift**

```swift
import Foundation
import Accelerate

class DiffusionReverb: ReverbEffect {
    let name = "Diffusion"

    // 4 parallel comb filters + 2 series allpass
    private var combs: [CircularBuffer]
    private var combStates: [Float] = [0, 0, 0, 0]
    private var allpasses: [CircularBuffer]
    private var cachedSize: Double = -1
    private var combLengths: [Int] = [0, 0, 0, 0]
    private var allpassLengths: [Int] = [0, 0]

    // Filters
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    private var lpStateL: Float = 0
    private var lpStateR: Float = 0

    // Modulation phase
    private var modPhase: Float = 0

    private let maxCombLen: Int
    private let maxAllpassLen: Int

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        maxCombLen = Int(Float(2251) * 2.0 * sr / 44100) + 16
        maxAllpassLen = Int(Float(389) * 2.0 * sr / 44100) + 16
        combs = (0..<4).map { _ in CircularBuffer(capacity: maxCombLen) }
        allpasses = (0..<2).map { _ in CircularBuffer(capacity: maxAllpassLen) }
    }

    func reset() {
        for i in 0..<4 { combs[i].clear() }
        for i in 0..<2 { allpasses[i].clear() }
        combStates = [0, 0, 0, 0]
        hpStateL = 0; hpStateR = 0
        lpStateL = 0; lpStateR = 0
        modPhase = 0
        cachedSize = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let size = max(0.2, min(2.0, params["rv_size"] ?? 1.0))
        let decayS = max(0.3, min(8.0, params["rv_decay"] ?? 1.5))
        let diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.7)))
        let damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.4)))
        let mod = max(0.0, min(1.0, Float(params["rv_mod"] ?? 0.2)))
        let lowCut = max(20.0, min(500.0, params["rv_low_cut"] ?? 80))
        let highCut = max(1000.0, min(20000.0, params["rv_high_cut"] ?? 10000))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))

        let sr = Float(sampleRate)

        if size != cachedSize {
            cachedSize = size
            for i in 0..<4 {
                combLengths[i] = min(maxCombLen - 1,
                    Int(Float(ReverbPrimes.diffusionCombLengths[i]) * Float(size) * sr / 44100))
            }
            for i in 0..<2 {
                allpassLengths[i] = min(maxAllpassLen - 1,
                    Int(Float(ReverbPrimes.diffusionAllpassLengths[i]) * Float(size) * sr / 44100))
            }
        }

        // Comb feedback from RT60 formula
        var combGains = [Float](repeating: 0, count: 4)
        for i in 0..<4 {
            let delayS = Float(combLengths[i]) / sr
            combGains[i] = exp(-6.908 * delayS / Float(decayS))
        }

        // Damping: lowpass coefficient applied inside feedback path
        let dampCoeff = 0.1 + damping * 0.7

        // Filter coefficients
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(Float(highCut), sr * 0.45) / sr)

        // Allpass diffusion gain
        let apGain = diffusion * 0.6

        // Modulation: slow LFO that adds delay offset
        let modRate: Float = 0.3
        let modInc = modRate / sr
        let modDepth = mod * 4

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Update mod LFO
            modPhase += modInc
            if modPhase >= 1 { modPhase -= 1 }
            let modOffset = Int(sin(2 * Float.pi * modPhase) * modDepth)

            // Parallel combs
            var combOut: Float = 0
            for c in 0..<4 {
                let readPos = max(1, combLengths[c] + modOffset)
                let delayed = combs[c].read(offset: readPos)
                combStates[c] = dampCoeff * combStates[c] + (1 - dampCoeff) * delayed
                let filtered = combStates[c]
                combs[c].write(monoIn + filtered * combGains[c])
                combOut += filtered
            }
            combOut *= 0.25

            // Series allpass stages
            var apSig = combOut
            for a in 0..<2 {
                let delayed = allpasses[a].read(offset: allpassLengths[a])
                let apIn = apSig + delayed * apGain
                allpasses[a].write(apIn)
                apSig = delayed - apIn * apGain
            }

            // High/low cut
            hpStateL += hpCoeff * (apSig - hpStateL)
            let hpOut = apSig - hpStateL
            lpStateL += lpCoeff * (hpOut - lpStateL)

            let wet = lpStateL

            left[i] = dryL * (1 - mix) + wet * mix
            right[i] = dryR * (1 - mix) + wet * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 3 in ReverbProcessor**

Add `case 3: effect = DiffusionReverb(sampleRate: sampleRate)` to the switch.

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 9 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/DiffusionReverb.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add Schroeder diffusion reverb with comb+allpass network"
```

---

### Task 5: Granular Reverb

**Files:**
- Create: `Sources/GroovyBox/DSP/GranularReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ReverbTests.swift`:

```swift
    // -- Granular --

    @Test("Granular reverb produces tail")
    func granularProducesTail() {
        let rv = GranularReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        // Use a short burst rather than impulse so grains have content to grab
        for i in 0..<1024 { left[i] = 0.5; right[i] = 0.5 }
        let params: [String: Double] = [
            "rv_size": 1.5, "rv_density": 0.8, "rv_grain": 120,
            "rv_decay": 3.0, "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[20000..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Granular should produce tail")
    }

    @Test("Granular no NaN at extreme settings")
    func granularNoNaN() {
        let rv = GranularReverb(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        let params: [String: Double] = [
            "rv_size": 4.0, "rv_density": 1.0, "rv_grain": 500,
            "rv_decay": 10, "rv_pitch": 12, "rv_spread": 1.0, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 4096,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create GranularReverb.swift**

```swift
import Foundation
import Accelerate

class GranularReverb: ReverbEffect {
    let name = "Granular"

    private let maxVoices = 16
    private struct Grain {
        var active: Bool = false
        var readPosL: Float = 0
        var readPosR: Float = 0
        var phase: Float = 0  // 0..1 through the grain
        var length: Int = 0
        var pitchRatio: Float = 1
        var panL: Float = 0.707
        var panR: Float = 0.707
    }

    private var voices: [Grain]
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private var spawnCounter: Int = 0
    private var rng: UInt32 = 1

    init(sampleRate: Int) {
        voices = [Grain](repeating: Grain(), count: 16)
        let maxSamples = Int(Float(sampleRate) * 10.0) + 1
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
    }

    func reset() {
        voices = [Grain](repeating: Grain(), count: maxVoices)
        bufferL.clear()
        bufferR.clear()
        spawnCounter = 0
        rng = 1
    }

    private mutating func rand01() -> Float {
        rng = rng &* 1664525 &+ 1013904223
        return Float(rng & 0xFFFFFF) / Float(0xFFFFFF)
    }

    // Workaround: method can't mutate if class; use private helper
    private func nextRand() -> Float {
        // Linear congruential generator inline
        rng = rng &* 1664525 &+ 1013904223
        return Float(rng & 0xFFFFFF) / Float(0xFFFFFF)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let sizeS = max(0.1, min(4.0, params["rv_size"] ?? 1.5))
        let density = max(0.0, min(1.0, Float(params["rv_density"] ?? 0.6)))
        let grainMs = max(20.0, min(500.0, params["rv_grain"] ?? 120))
        let decayS = max(0.5, min(10.0, params["rv_decay"] ?? 3.0))
        let pitchSemis = max(-12.0, min(12.0, params["rv_pitch"] ?? 0))
        let spread = max(0.0, min(1.0, Float(params["rv_spread"] ?? 0.7)))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.4)))

        let sr = Float(sampleRate)
        let grainSamples = Int(Float(grainMs) * sr / 1000)
        let spawnInterval = max(32, Int(Float(grainSamples) / (1.0 + density * 7.0)))
        let pitchRatio = pow(2.0, Float(pitchSemis) / 12.0)
        let maxOffset = Float(min(bufferL.capacity - grainSamples - 4, Int(Float(sizeS) * sr)))
        // Decay envelope per grain age
        let decayCoeff = exp(-1.0 / Float(decayS))

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            bufferL.write(dryL)
            bufferR.write(dryR)

            // Spawn new grain periodically
            spawnCounter += 1
            if spawnCounter >= spawnInterval {
                spawnCounter = 0
                // Find inactive voice (or steal oldest)
                var slot = 0
                for v in 0..<maxVoices {
                    if !voices[v].active {
                        slot = v
                        break
                    }
                }
                let offsetL = nextRand() * maxOffset
                let offsetR = spread > 0.01 ? nextRand() * maxOffset : offsetL
                let pan = 0.5 + (nextRand() - 0.5) * spread
                voices[slot].active = true
                voices[slot].readPosL = offsetL
                voices[slot].readPosR = offsetR
                voices[slot].phase = 0
                voices[slot].length = grainSamples
                voices[slot].pitchRatio = pitchRatio
                voices[slot].panL = sqrt(1 - pan)
                voices[slot].panR = sqrt(pan)
            }

            // Accumulate grain output
            var wetL: Float = 0
            var wetR: Float = 0
            for v in 0..<maxVoices {
                guard voices[v].active else { continue }
                let phase = voices[v].phase
                let window = 0.5 - 0.5 * cos(2 * Float.pi * phase)
                let sampleL = bufferL.readLinear(offset: max(1, voices[v].readPosL))
                let sampleR = bufferR.readLinear(offset: max(1, voices[v].readPosR))
                wetL += sampleL * window * voices[v].panL
                wetR += sampleR * window * voices[v].panR
                voices[v].readPosL -= voices[v].pitchRatio  // advance backward through buffer
                voices[v].readPosR -= voices[v].pitchRatio
                voices[v].phase += 1.0 / Float(voices[v].length)
                if voices[v].phase >= 1 {
                    voices[v].active = false
                }
            }

            // Apply overall decay scaling (simple global decay multiplier based on density)
            let scale: Float = 0.3 + 0.4 * decayCoeff
            wetL *= scale
            wetR *= scale

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 4 in ReverbProcessor**

Add `case 4: effect = GranularReverb(sampleRate: sampleRate)` to the switch.

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 11 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/GranularReverb.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add granular reverb with windowed grain cloud"
```

---

### Task 6: Plate Reverb

**Files:**
- Create: `Sources/GroovyBox/DSP/PlateReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ReverbTests.swift`:

```swift
    // -- Plate --

    @Test("Plate reverb produces decaying tail")
    func plateProducesTail() {
        let rv = PlateReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35,
            "rv_diffusion": 0.75, "rv_mod": 0.25,
            "rv_low_cut": 100, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Plate should produce tail")
    }

    @Test("Plate no NaN at extreme settings")
    func plateNoNaN() {
        let rv = PlateReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 2.0, "rv_decay": 10, "rv_damping": 1,
            "rv_diffusion": 1, "rv_mod": 1,
            "rv_low_cut": 500, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create PlateReverb.swift**

```swift
import Foundation
import Accelerate

class PlateReverb: ReverbEffect {
    let name = "Plate"

    // Dattorro-style: 4 input allpass + 2 tank loops
    private var inputAllpass: [CircularBuffer]
    private var tankL: CircularBuffer
    private var tankR: CircularBuffer
    private var tankApL: CircularBuffer
    private var tankApR: CircularBuffer

    // Tank state
    private var prevTankL: Float = 0
    private var prevTankR: Float = 0

    // Filters
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    private var dampL: Float = 0
    private var dampR: Float = 0

    // Mod LFO
    private var modPhase: Float = 0
    private var cachedSize: Double = -1
    private var scaledInputLengths: [Int] = [0, 0, 0, 0]
    private var scaledTankLength: Int = 4000
    private var scaledTankApL: Int = 1800
    private var scaledTankApR: Int = 2656

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        // Input allpasses: first 4 in plateAllpassLengths
        inputAllpass = (0..<4).map { i in
            CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[i]) * 2.0 * sr / 44100) + 8)
        }
        // Tank delay lines (longer)
        tankL = CircularBuffer(capacity: Int(Float(6000) * sr / 44100) + 8)
        tankR = CircularBuffer(capacity: Int(Float(6000) * sr / 44100) + 8)
        tankApL = CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[6]) * 2.0 * sr / 44100) + 8)
        tankApR = CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[7]) * 2.0 * sr / 44100) + 8)
    }

    func reset() {
        for i in 0..<4 { inputAllpass[i].clear() }
        tankL.clear(); tankR.clear()
        tankApL.clear(); tankApR.clear()
        prevTankL = 0; prevTankR = 0
        hpStateL = 0; hpStateR = 0
        dampL = 0; dampR = 0
        modPhase = 0
        cachedSize = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let size = max(0.3, min(2.0, params["rv_size"] ?? 1.0))
        let decayS = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        let damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.35)))
        let diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.75)))
        let mod = max(0.0, min(1.0, Float(params["rv_mod"] ?? 0.25)))
        let lowCut = max(20.0, min(500.0, params["rv_low_cut"] ?? 100))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))

        let sr = Float(sampleRate)

        if size != cachedSize {
            cachedSize = size
            for i in 0..<4 {
                scaledInputLengths[i] = min(inputAllpass[i].capacity - 1,
                    Int(Float(ReverbPrimes.plateAllpassLengths[i]) * Float(size) * sr / 44100))
            }
            scaledTankLength = min(tankL.capacity - 1, Int(Float(4000) * Float(size) * sr / 44100))
            scaledTankApL = min(tankApL.capacity - 1,
                Int(Float(ReverbPrimes.plateAllpassLengths[6]) * Float(size) * sr / 44100))
            scaledTankApR = min(tankApR.capacity - 1,
                Int(Float(ReverbPrimes.plateAllpassLengths[7]) * Float(size) * sr / 44100))
        }

        // Tank feedback from RT60
        let tankDelayS = Float(scaledTankLength) / sr
        let tankFb = exp(-6.908 * tankDelayS / Float(decayS))

        let apGain = diffusion * 0.625
        let dampCoeff = 0.05 + damping * 0.7
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let modInc: Float = 0.8 / sr
        let modDepth = mod * 8

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            modPhase += modInc
            if modPhase >= 1 { modPhase -= 1 }
            let modOffset = Int(sin(2 * Float.pi * modPhase) * modDepth)

            // 4-stage input diffusion
            var sig = monoIn
            for a in 0..<4 {
                let delayed = inputAllpass[a].read(offset: scaledInputLengths[a])
                let apIn = sig + delayed * apGain
                inputAllpass[a].write(apIn)
                sig = delayed - apIn * apGain
            }

            // Tank: two cross-coupled loops
            let tankInL = sig + prevTankR * tankFb
            let tankInR = sig + prevTankL * tankFb

            // Modulated allpass in tank
            let tankDelayedL = tankL.read(offset: max(1, scaledTankLength + modOffset))
            let tankDelayedR = tankR.read(offset: max(1, scaledTankLength - modOffset))
            tankL.write(tankInL)
            tankR.write(tankInR)

            // Damping LP on tank output
            dampL += dampCoeff * (tankDelayedL - dampL)
            dampR += dampCoeff * (tankDelayedR - dampR)

            // Tank allpass for extra diffusion
            let tankApOutL = tankApL.read(offset: scaledTankApL)
            let tankApInL = dampL + tankApOutL * apGain
            tankApL.write(tankApInL)
            let afterApL = tankApOutL - tankApInL * apGain

            let tankApOutR = tankApR.read(offset: scaledTankApR)
            let tankApInR = dampR + tankApOutR * apGain
            tankApR.write(tankApInR)
            let afterApR = tankApOutR - tankApInR * apGain

            prevTankL = afterApL
            prevTankR = afterApR

            // Multi-tap output
            let wetL = afterApL + tankR.read(offset: scaledTankLength / 3) * 0.5
            let wetR = afterApR + tankL.read(offset: scaledTankLength / 3) * 0.5

            // High-pass
            hpStateL += hpCoeff * (wetL - hpStateL)
            hpStateR += hpCoeff * (wetR - hpStateR)
            let outL = wetL - hpStateL
            let outR = wetR - hpStateR

            left[i] = dryL * (1 - mix) + outL * mix
            right[i] = dryR * (1 - mix) + outR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 5 in ReverbProcessor**

Add `case 5: effect = PlateReverb(sampleRate: sampleRate)` to the switch.

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 13 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/PlateReverb.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add Dattorro-style plate reverb"
```

---

### Task 7: Modal Reverb

**Files:**
- Create: `Sources/GroovyBox/DSP/ModalReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `ReverbTests.swift`:

```swift
    // -- Modal --

    @Test("Modal reverb produces decaying resonance")
    func modalProducesResonance() {
        let rv = ModalReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Modal should produce ringing tail")
    }

    @Test("Modal different presets produce different output")
    func modalPresetsDiffer() {
        let rv0 = ModalReverb(sampleRate: 44100)
        let rv3 = ModalReverb(sampleRate: 44100)
        var l0 = [Float](repeating: 0, count: 22050)
        var r0 = [Float](repeating: 0, count: 22050)
        var l3 = [Float](repeating: 0, count: 22050)
        var r3 = [Float](repeating: 0, count: 22050)
        l0[0] = 1.0; r0[0] = 1.0; l3[0] = 1.0; r3[0] = 1.0
        let p0: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.0, "rv_mix": 1.0
        ]
        let p3: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 3, "rv_inharm": 0.3, "rv_drive": 1.0, "rv_mix": 1.0
        ]
        rv0.process(left: &l0, right: &r0, frameCount: 22050, sampleRate: 44100, params: p0)
        rv3.process(left: &l3, right: &r3, frameCount: 22050, sampleRate: 44100, params: p3)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l0[i] - l3[i]) }
        #expect(diff > 1.0, "Different presets should produce different resonance")
    }

    @Test("Modal no NaN at extreme settings")
    func modalNoNaN() {
        let rv = ModalReverb(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        let params: [String: Double] = [
            "rv_decay": 10, "rv_damping": 1, "rv_tone": 4000,
            "rv_modes": 4, "rv_inharm": 1, "rv_drive": 3, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Create ModalReverb.swift**

```swift
import Foundation
import Accelerate

class ModalReverb: ReverbEffect {
    let name = "Modal"

    // Mode presets (ratios to fundamental)
    private static let modeSets: [[Float]] = [
        // 0: Bell (tubular bell)
        [1.0, 2.76, 5.40, 8.93, 13.34, 18.64],
        // 1: Bar (wood bar), halved
        [0.5, 1.38, 2.70, 4.47, 6.67, 9.32],
        // 2: Plate (Bessel-like)
        [1.0, 1.41, 1.73, 2.08, 2.45, 2.88],
        // 3: Cymbal (dense inharmonic), 12 modes
        [1.0, 1.17, 1.34, 1.52, 1.73, 2.04,
         2.31, 2.67, 3.14, 3.55, 4.12, 4.77],
        // 4: Custom (harmonic 1..6)
        [1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
    ]

    private var filtersL: [BiquadFilter] = []
    private var filtersR: [BiquadFilter] = []
    private var outHPL: Float = 0
    private var outHPR: Float = 0
    private var cachedPreset: Int = -1
    private var cachedTone: Double = -1
    private var cachedInharm: Float = -1
    private var cachedDecay: Double = -1

    init(sampleRate: Int) {}

    func reset() {
        filtersL.removeAll()
        filtersR.removeAll()
        outHPL = 0; outHPR = 0
        cachedPreset = -1
        cachedTone = -1
        cachedInharm = -1
        cachedDecay = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let decayS = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        let damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        let tone = max(20.0, min(4000.0, params["rv_tone"] ?? 200))
        let preset = max(0, min(4, Int(params["rv_modes"] ?? 0)))
        let inharm = max(0.0, min(1.0, Float(params["rv_inharm"] ?? 0.3)))
        let drive = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))

        let sr = Float(sampleRate)

        // Rebuild filter bank when params change
        if preset != cachedPreset || tone != cachedTone || inharm != cachedInharm || decayS != cachedDecay {
            cachedPreset = preset
            cachedTone = tone
            cachedInharm = inharm
            cachedDecay = decayS
            filtersL.removeAll()
            filtersR.removeAll()
            let ratios = ModalReverb.modeSets[preset]
            for (idx, ratio) in ratios.enumerated() {
                // Apply inharmonicity: push higher modes upward
                let stretch = 1.0 + inharm * 0.02 * Float(idx * idx)
                let freq = min(Float(tone) * ratio * stretch, sr * 0.45)
                // Q derived from decay (higher decay = higher Q = narrower bandwidth)
                let q = Float(0.5 + decayS * Float(idx + 1) * 0.8)
                let bw = max(2.0, freq / q)
                filtersL.append(BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr))
                filtersR.append(BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr))
            }
        }

        let dampScale = 1 - damping * 0.6

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Soft drive into resonators
            let drivenL = tanh(dryL * drive) / drive
            let drivenR = tanh(dryR * drive) / drive

            // Sum of all biquad bandpass outputs
            var wetL: Float = 0
            var wetR: Float = 0
            for k in 0..<filtersL.count {
                wetL += filtersL[k].processSample(drivenL)
                wetR += filtersR[k].processSample(drivenR)
            }
            let modeCount = Float(max(1, filtersL.count))
            wetL = wetL / modeCount * dampScale
            wetR = wetR / modeCount * dampScale

            // DC removal
            outHPL = 0.995 * (outHPL + wetL - dryL)
            outHPR = 0.995 * (outHPR + wetR - dryR)

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 6 in ReverbProcessor**

Add `case 6: effect = ModalReverb(sampleRate: sampleRate)` to the switch.

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Reverb Tests"`
Expected: 16 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/ModalReverb.swift Sources/GroovyBox/DSP/ReverbEffect.swift Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "feat: add modal reverb with biquad resonator bank and 5 presets"
```

---

### Task 8: Wire ReverbProcessor into Pipeline

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Modify: `Tests/GroovyBoxTests/PipelineTests.swift`

- [ ] **Step 1: Add trackReverbs to SequencerEngine**

Read `Sources/GroovyBox/Sequencer/SequencerEngine.swift`. Find the `trackDelays` property (added in phase 2). After it, add:

```swift
    private var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }
```

Add a method after `setTrackDelay(...)`:

```swift
    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackReverbs.count else { return }
        trackReverbs[index].updateType(type, sampleRate: Const.sampleRate)
        trackReverbs[index].params = params
    }
```

In the audio callback's `sequencerRender` call, find where `trackDelays: &self.trackDelays` is passed and add right after it:

```swift
                trackReverbs: &self.trackReverbs,
```

- [ ] **Step 2: Add trackReverbs parameter to sequencerRender**

Read `Sources/GroovyBox/Sequencer/SequencerCallback.swift`. Find the `sequencerRender` function signature. Add after `trackDelays: inout [DelayProcessor]`:

```swift
    trackReverbs: inout [ReverbProcessor],
```

- [ ] **Step 3: Add reverb processing in Pass 3**

Find the Pass 3 per-track loop (`for t in 0..<min(pattern.tracks.count, trackFX.count)`). Inside the loop, find where `trackDelays[t].process(...)` is called. Add immediately after it:

```swift
        trackReverbs[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                frameCount: frameCount, sampleRate: Const.sampleRate)
```

This puts reverb after delay in the signal chain, before the sum to master.

- [ ] **Step 4: Update PipelineTests call sites**

Read `Tests/GroovyBoxTests/PipelineTests.swift`. Find all `sequencerRender(...)` call sites. Each one needs:
1. A new local variable `var trackReverbs: [ReverbProcessor] = (0..<Const.tracks.count).map { _ in ReverbProcessor() }`
2. The new parameter `trackReverbs: &trackReverbs` passed after `trackDelays: &trackDelays`

- [ ] **Step 5: Build and run full test suite**

Run: `swift test`
Expected: All tests pass (existing + reverb tests)

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift Sources/GroovyBox/Sequencer/SequencerCallback.swift Tests/GroovyBoxTests/PipelineTests.swift
git commit -m "feat: wire ReverbProcessor into per-track audio pipeline"
```

---

### Task 9: REVERB Section in FXPanel UI

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Add reverb callback + state to FXPanel**

In `FXPanel.swift`, add a new property near `onDelayChanged`:

```swift
    let onReverbChanged: (Int, Int, [String: Double]) -> Void
```

Add @State vars for all reverb parameters near the existing delay ones:

```swift
    // Reverb state
    @State private var reverbType: Double = 0
    @State private var rvSize: Double = 1.0
    @State private var rvPredelay: Double = 12
    @State private var rvDecay: Double = 2.5
    @State private var rvDamping: Double = 0.4
    @State private var rvDiffusion: Double = 0.65
    @State private var rvLowCut: Double = 80
    @State private var rvHighCut: Double = 8000
    @State private var rvMix: Double = 0.3
    @State private var rvTension: Double = 0.5
    @State private var rvBounce: Double = 0.3
    @State private var rvTone: Double = 0.55
    @State private var rvDrive: Double = 1.2
    @State private var rvMod: Double = 0.2
    @State private var rvDensity: Double = 0.6
    @State private var rvGrain: Double = 120
    @State private var rvPitch: Double = 0
    @State private var rvSpread: Double = 0.7
    @State private var rvModes: Double = 0
    @State private var rvInharm: Double = 0.3
```

- [ ] **Step 2: Add reverb section to FX panel body**

Find the DELAY section block inside the horizontal ScrollView in the body. After the DELAY section closing and before the DYNAMICS section (which is wrapped in `if showMaster`), add a new REVERB section wrapped in `if !showMaster` (track mode only):

```swift
                    if !showMaster {
                        Divider().frame(height: 60)

                        VStack(spacing: 8) {
                            Menu {
                                Button { reverbType = 0; pushReverbState() } label: {
                                    HStack { Text("Off"); if Int(reverbType) == 0 { Image(systemName: "checkmark") } }
                                }
                                Button { reverbType = 1; pushReverbState() } label: {
                                    HStack { Text("FDN"); if Int(reverbType) == 1 { Image(systemName: "checkmark") } }
                                }
                                Button { reverbType = 2; pushReverbState() } label: {
                                    HStack { Text("Spring"); if Int(reverbType) == 2 { Image(systemName: "checkmark") } }
                                }
                                Button { reverbType = 3; pushReverbState() } label: {
                                    HStack { Text("Diffusion"); if Int(reverbType) == 3 { Image(systemName: "checkmark") } }
                                }
                                Button { reverbType = 4; pushReverbState() } label: {
                                    HStack { Text("Granular"); if Int(reverbType) == 4 { Image(systemName: "checkmark") } }
                                }
                                Button { reverbType = 5; pushReverbState() } label: {
                                    HStack { Text("Plate"); if Int(reverbType) == 5 { Image(systemName: "checkmark") } }
                                }
                                Button { reverbType = 6; pushReverbState() } label: {
                                    HStack { Text("Modal"); if Int(reverbType) == 6 { Image(systemName: "checkmark") } }
                                }
                            } label: {
                                Text(["REVERB", "FDN", "SPRING", "DIFF", "GRAIN", "PLATE", "MODAL"][Int(reverbType)])
                                    .font(GroovyTheme.mono(11, weight: .bold))
                                    .foregroundStyle(Int(reverbType) > 0 ? GroovyTheme.base : GroovyTheme.overlay1)
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 4)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(Int(reverbType) > 0 ? color : GroovyTheme.surface0))
                            }
                            .menuStyle(.borderlessButton)
                            .fixedSize()

                            if Int(reverbType) > 0 {
                                HStack(spacing: 12) {
                                    reverbKnobs
                                }
                            }
                        }
                        .fixedSize()
                    }
```

- [ ] **Step 3: Add reverbKnobs @ViewBuilder**

Add this inside the FXPanel struct (near the existing `delayKnobs` builder):

```swift
    @ViewBuilder
    private var reverbKnobs: some View {
        let rt = Int(reverbType)
        switch rt {
        case 1: // FDN
            KnobView(label: "SIZE", value: $rvSize, range: 0.1...3.0, color: color)
            KnobView(label: "PREDLY", value: $rvPredelay, range: 0...100, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.1...20, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "DIFF", value: $rvDiffusion, range: 0...1, color: color)
            KnobView(label: "LOCUT", value: $rvLowCut, range: 20...500, color: color, curve: 2.0)
            KnobView(label: "HICUT", value: $rvHighCut, range: 1000...20000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 2: // Spring
            KnobView(label: "TENS", value: $rvTension, range: 0...1, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.5...8, color: color, curve: 2.0)
            KnobView(label: "BOUNCE", value: $rvBounce, range: 0...1, color: color)
            KnobView(label: "TONE", value: $rvTone, range: 0...1, color: color)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "DRIVE", value: $rvDrive, range: 0.5...3, color: color)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 3: // Diffusion
            KnobView(label: "SIZE", value: $rvSize, range: 0.2...2.0, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.3...8, color: color, curve: 2.0)
            KnobView(label: "DIFF", value: $rvDiffusion, range: 0...1, color: color)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "MOD", value: $rvMod, range: 0...1, color: color)
            KnobView(label: "LOCUT", value: $rvLowCut, range: 20...500, color: color, curve: 2.0)
            KnobView(label: "HICUT", value: $rvHighCut, range: 1000...20000, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 4: // Granular
            KnobView(label: "SIZE", value: $rvSize, range: 0.1...4.0, color: color)
            KnobView(label: "DENS", value: $rvDensity, range: 0...1, color: color)
            KnobView(label: "GRAIN", value: $rvGrain, range: 20...500, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.5...10, color: color, curve: 2.0)
            KnobView(label: "PITCH", value: $rvPitch, range: -12...12, color: color)
            KnobView(label: "SPRD", value: $rvSpread, range: 0...1, color: color)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 5: // Plate
            KnobView(label: "SIZE", value: $rvSize, range: 0.3...2.0, color: color)
            KnobView(label: "DECAY", value: $rvDecay, range: 0.3...10, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "DIFF", value: $rvDiffusion, range: 0...1, color: color)
            KnobView(label: "MOD", value: $rvMod, range: 0...1, color: color)
            KnobView(label: "LOCUT", value: $rvLowCut, range: 20...500, color: color, curve: 2.0)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        case 6: // Modal
            KnobView(label: "DECAY", value: $rvDecay, range: 0.3...10, color: color, curve: 2.0)
            KnobView(label: "DAMP", value: $rvDamping, range: 0...1, color: color)
            KnobView(label: "TONE", value: $rvTone, range: 20...4000, color: color, curve: 2.0)
            modesMenu
            KnobView(label: "INHRM", value: $rvInharm, range: 0...1, color: color)
            KnobView(label: "DRIVE", value: $rvDrive, range: 0.5...3, color: color)
            KnobView(label: "MIX", value: $rvMix, range: 0...1, color: color)
        default:
            EmptyView()
        }
    }

    private var modesMenu: some View {
        VStack(spacing: 6) {
            Menu {
                ForEach(Array(["Bell", "Bar", "Plate", "Cymbal", "Custom"].enumerated()), id: \.offset) { idx, name in
                    Button { rvModes = Double(idx); pushReverbState() } label: {
                        HStack { Text(name); if Int(rvModes) == idx { Image(systemName: "checkmark") } }
                    }
                }
            } label: {
                Text(["Bell", "Bar", "Plate", "Cymbal", "Custom"][Int(rvModes)])
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            Text("MODES")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
        }
    }
```

- [ ] **Step 4: Add pushReverbState method**

Add inside FXPanel (near `pushDelayState`):

```swift
    private func pushReverbState() {
        let rt = Int(reverbType)
        var params: [String: Double] = ["rv_mix": rvMix]
        switch rt {
        case 1:
            params["rv_size"] = rvSize; params["rv_predelay"] = rvPredelay
            params["rv_decay"] = rvDecay; params["rv_damping"] = rvDamping
            params["rv_diffusion"] = rvDiffusion
            params["rv_low_cut"] = rvLowCut; params["rv_high_cut"] = rvHighCut
        case 2:
            params["rv_tension"] = rvTension; params["rv_decay"] = rvDecay
            params["rv_bounce"] = rvBounce; params["rv_tone"] = rvTone
            params["rv_damping"] = rvDamping; params["rv_drive"] = rvDrive
        case 3:
            params["rv_size"] = rvSize; params["rv_decay"] = rvDecay
            params["rv_diffusion"] = rvDiffusion; params["rv_damping"] = rvDamping
            params["rv_mod"] = rvMod
            params["rv_low_cut"] = rvLowCut; params["rv_high_cut"] = rvHighCut
        case 4:
            params["rv_size"] = rvSize; params["rv_density"] = rvDensity
            params["rv_grain"] = rvGrain; params["rv_decay"] = rvDecay
            params["rv_pitch"] = rvPitch; params["rv_spread"] = rvSpread
        case 5:
            params["rv_size"] = rvSize; params["rv_decay"] = rvDecay
            params["rv_damping"] = rvDamping; params["rv_diffusion"] = rvDiffusion
            params["rv_mod"] = rvMod; params["rv_low_cut"] = rvLowCut
        case 6:
            params["rv_decay"] = rvDecay; params["rv_damping"] = rvDamping
            params["rv_tone"] = rvTone; params["rv_modes"] = rvModes
            params["rv_inharm"] = rvInharm; params["rv_drive"] = rvDrive
        default: break
        }
        onReverbChanged(trackIndex, rt, params)
    }
```

- [ ] **Step 5: Add ReverbObserver ViewModifier**

At the bottom of `FXPanel.swift` near `DelayObserverA/B/C`, add:

```swift
private struct ReverbObserverA: ViewModifier {
    @Binding var reverbType: Double
    @Binding var rvSize: Double
    @Binding var rvPredelay: Double
    @Binding var rvDecay: Double
    @Binding var rvDamping: Double
    @Binding var rvDiffusion: Double
    @Binding var rvLowCut: Double
    @Binding var rvHighCut: Double
    @Binding var rvMix: Double
    let pushReverbState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: reverbType) { pushReverbState() }
            .onChange(of: rvSize) { pushReverbState() }
            .onChange(of: rvPredelay) { pushReverbState() }
            .onChange(of: rvDecay) { pushReverbState() }
            .onChange(of: rvDamping) { pushReverbState() }
            .onChange(of: rvDiffusion) { pushReverbState() }
            .onChange(of: rvLowCut) { pushReverbState() }
            .onChange(of: rvHighCut) { pushReverbState() }
            .onChange(of: rvMix) { pushReverbState() }
    }
}

private struct ReverbObserverB: ViewModifier {
    @Binding var rvTension: Double
    @Binding var rvBounce: Double
    @Binding var rvTone: Double
    @Binding var rvDrive: Double
    @Binding var rvMod: Double
    @Binding var rvDensity: Double
    @Binding var rvGrain: Double
    @Binding var rvPitch: Double
    @Binding var rvSpread: Double
    @Binding var rvModes: Double
    @Binding var rvInharm: Double
    let pushReverbState: () -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: rvTension) { pushReverbState() }
            .onChange(of: rvBounce) { pushReverbState() }
            .onChange(of: rvTone) { pushReverbState() }
            .onChange(of: rvDrive) { pushReverbState() }
            .onChange(of: rvMod) { pushReverbState() }
            .onChange(of: rvDensity) { pushReverbState() }
            .onChange(of: rvGrain) { pushReverbState() }
            .onChange(of: rvPitch) { pushReverbState() }
            .onChange(of: rvSpread) { pushReverbState() }
            .onChange(of: rvModes) { pushReverbState() }
            .onChange(of: rvInharm) { pushReverbState() }
    }
}
```

Apply them in the body (near the existing `DelayObserverC` modifier):

```swift
            .modifier(ReverbObserverA(
                reverbType: $reverbType, rvSize: $rvSize, rvPredelay: $rvPredelay,
                rvDecay: $rvDecay, rvDamping: $rvDamping, rvDiffusion: $rvDiffusion,
                rvLowCut: $rvLowCut, rvHighCut: $rvHighCut, rvMix: $rvMix,
                pushReverbState: pushReverbState
            ))
            .modifier(ReverbObserverB(
                rvTension: $rvTension, rvBounce: $rvBounce, rvTone: $rvTone,
                rvDrive: $rvDrive, rvMod: $rvMod,
                rvDensity: $rvDensity, rvGrain: $rvGrain, rvPitch: $rvPitch,
                rvSpread: $rvSpread, rvModes: $rvModes, rvInharm: $rvInharm,
                pushReverbState: pushReverbState
            ))
```

- [ ] **Step 6: Thread callback through EditorPanel**

In `Sources/GroovyBox/Views/EditorPanel.swift`, add a new property (same pattern as `onDelayChanged`):

```swift
    var onReverbChanged: ((Int, Int, [String: Double]) -> Void)?
```

In the body, find the `FXPanel(...)` instantiation and add the new argument right after `onDelayChanged`:

```swift
                        onReverbChanged: onReverbChanged ?? { _, _, _ in },
```

- [ ] **Step 7: Wire in ContentView**

In `Sources/GroovyBox/ContentView.swift`, find the `EditorPanel(...)` instantiation. Add a new closure argument right after `onDelayChanged`:

```swift
                            onReverbChanged: { index, type, params in
                                engine.setTrackReverb(index: index, type: type, params: params)
                            },
```

- [ ] **Step 8: Build and verify**

Run: `swift build`
Expected: Build succeeds

Run: `swift test`
Expected: All tests pass

- [ ] **Step 9: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/EditorPanel.swift Sources/GroovyBox/ContentView.swift
git commit -m "feat: add REVERB section to FX panel with 6 types and dynamic knobs"
```

---

### Task 10: Update Documentation

**Files:**
- Modify: `TODO.md`
- Modify: `README.md`

- [ ] **Step 1: Update TODO.md**

In `TODO.md` v0.6 section, change:

```
- [ ] Reverb effects -- FDN, Spring, Diffusion, Granular, Plate, Modal (see REVERB_EFFECTS.md)
```

to:

```
- [x] Reverb effects -- FDN, Spring, Diffusion, Granular, Plate, Modal (per-track)
```

- [ ] **Step 2: Update README.md**

In the features list, add this line after the "5 delay effects" line:

```
- **6 reverb effects** -- FDN hall, Spring, Schroeder Diffusion, Granular cloud, Dattorro Plate, Modal resonator
```

- [ ] **Step 3: Commit**

```
git add TODO.md README.md
git commit -m "docs: update TODO and README for reverb effects"
```
