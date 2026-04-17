# Delay Effects Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add 5 per-track delay effects (Euclidean, BBD/PT2399, Per-Band, Pitch-Shift, Waveguide Network) with a shared DelayEffect protocol, CircularBuffer utility, and FX panel integration.

**Architecture:** `DelayEffect` protocol defines stateful stereo processors. `DelayProcessor` orchestrates per-track type selection. Each delay is a class with pre-allocated buffers. The processor slots into Pass 3 of `SequencerCallback` after the existing FXProcessor. The FX panel gains a DELAY section with type picker and dynamic knobs.

**Tech Stack:** Swift, Accelerate/vDSP, SwiftUI

---

### Task 1: CircularBuffer + DelayEffect Protocol + DelayProcessor

**Files:**
- Create: `Sources/GroovyBox/DSP/DSPCircularBuffer.swift`
- Create: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Test: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Create CircularBuffer**

```swift
// Sources/GroovyBox/DSP/DSPCircularBuffer.swift
import Foundation
import Accelerate

struct CircularBuffer {
    private var buffer: [Float]
    private(set) var writePos: Int = 0
    let capacity: Int

    init(capacity: Int) {
        self.capacity = max(1, capacity)
        self.buffer = [Float](repeating: 0, count: max(1, capacity))
    }

    mutating func write(_ value: Float) {
        buffer[writePos] = value
        writePos = (writePos + 1) % capacity
    }

    func read(offset: Int) -> Float {
        let idx = ((writePos - offset) % capacity + capacity) % capacity
        return buffer[idx]
    }

    func readLinear(offset: Float) -> Float {
        let idx0 = Int(offset)
        let frac = offset - Float(idx0)
        let s0 = read(offset: idx0)
        let s1 = read(offset: idx0 + 1)
        return s0 + (s1 - s0) * frac
    }

    mutating func clear() {
        buffer.withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(capacity))
        }
        writePos = 0
    }
}
```

- [ ] **Step 2: Create DelayEffect protocol and DelayProcessor**

```swift
// Sources/GroovyBox/DSP/DelayEffect.swift
import Foundation

protocol DelayEffect: AnyObject {
    var name: String { get }
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
    func reset()
}

class DelayProcessor {
    private(set) var type: Int = 0
    var params: [String: Double] = [:]
    private var effect: DelayEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = EuclideanDelay(sampleRate: sampleRate)
        case 2: effect = BBDDelay(sampleRate: sampleRate)
        case 3: effect = PerBandDelay(sampleRate: sampleRate)
        case 4: effect = PitchShiftDelay(sampleRate: sampleRate)
        case 5: effect = WaveguideDelay(sampleRate: sampleRate)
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

Note: The `case 1..5` references will not compile until the delay classes exist. For Task 1 testing, temporarily comment out cases 1-5 or use a stub. The subagent should add a `TestDelay` class for testing (same pattern as `TestGainEffect` in MasterBusTests).

- [ ] **Step 3: Write tests**

```swift
// Tests/GroovyBoxTests/DelayTests.swift
import Foundation
import Testing
@testable import GroovyBox

@Suite("Delay Tests")
struct DelayTests {

    // -- CircularBuffer --

    @Test("CircularBuffer write and read")
    func circularBufferBasic() {
        var buf = CircularBuffer(capacity: 4)
        buf.write(1.0)
        buf.write(2.0)
        buf.write(3.0)
        #expect(buf.read(offset: 1) == 3.0, "Most recent sample")
        #expect(buf.read(offset: 2) == 2.0)
        #expect(buf.read(offset: 3) == 1.0)
    }

    @Test("CircularBuffer wraps around")
    func circularBufferWrap() {
        var buf = CircularBuffer(capacity: 3)
        buf.write(1.0)
        buf.write(2.0)
        buf.write(3.0)
        buf.write(4.0)  // overwrites slot 0
        #expect(buf.read(offset: 1) == 4.0)
        #expect(buf.read(offset: 2) == 3.0)
        #expect(buf.read(offset: 3) == 2.0)  // 1.0 was overwritten
    }

    @Test("CircularBuffer linear interpolation")
    func circularBufferLinear() {
        var buf = CircularBuffer(capacity: 8)
        buf.write(0.0)
        buf.write(1.0)
        let val = buf.readLinear(offset: 1.5)
        #expect(abs(val - 0.5) < 0.001, "Midpoint interpolation")
    }

    @Test("CircularBuffer clear resets")
    func circularBufferClear() {
        var buf = CircularBuffer(capacity: 4)
        buf.write(1.0)
        buf.write(2.0)
        buf.clear()
        #expect(buf.read(offset: 1) == 0.0)
        #expect(buf.writePos == 0)
    }

    // -- DelayProcessor --

    @Test("DelayProcessor type 0 is passthrough")
    func processorPassthrough() {
        let proc = DelayProcessor()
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

Run: `swift test --filter "Delay Tests"`
Expected: 5 tests pass (circular buffer tests + processor passthrough)

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/DSPCircularBuffer.swift Sources/GroovyBox/DSP/DelayEffect.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add CircularBuffer, DelayEffect protocol, and DelayProcessor"
```

---

### Task 2: Euclidean Delay

**Files:**
- Create: `Sources/GroovyBox/DSP/EuclideanDelay.swift`
- Modify: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `DelayTests.swift`:

```swift
    // -- Euclidean Delay --

    @Test("Euclidean delay produces echoes")
    func euclideanProducesEchoes() {
        let delay = EuclideanDelay(sampleRate: 44100)
        // Impulse input
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0
        right[0] = 1.0
        let params: [String: Double] = [
            "dl_steps": 8, "dl_taps": 3, "dl_time": 50,
            "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 1.0
        ]
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100, params: params)
        // Should have energy beyond the initial impulse
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Euclidean delay should produce echoes")
    }

    @Test("Euclidean delay different taps produce different output")
    func euclideanTapsDiffer() {
        let d3 = EuclideanDelay(sampleRate: 44100)
        let d7 = EuclideanDelay(sampleRate: 44100)
        var l3 = [Float](repeating: 0, count: 22050)
        var r3 = [Float](repeating: 0, count: 22050)
        var l7 = [Float](repeating: 0, count: 22050)
        var r7 = [Float](repeating: 0, count: 22050)
        l3[0] = 1.0; r3[0] = 1.0; l7[0] = 1.0; r7[0] = 1.0
        let p3: [String: Double] = ["dl_steps": 16, "dl_taps": 3, "dl_time": 30,
                                     "dl_feedback": 0.3, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 1.0]
        let p7: [String: Double] = ["dl_steps": 16, "dl_taps": 7, "dl_time": 30,
                                     "dl_feedback": 0.3, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 1.0]
        d3.process(left: &l3, right: &r3, frameCount: 22050, sampleRate: 44100, params: p3)
        d7.process(left: &l7, right: &r7, frameCount: 22050, sampleRate: 44100, params: p7)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l3[i] - l7[i]) }
        #expect(diff > 1.0, "Different tap counts should produce different patterns")
    }

    @Test("Euclidean delay mix=0 is dry signal")
    func euclideanDryMix() {
        let delay = EuclideanDelay(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = ["dl_steps": 8, "dl_taps": 3, "dl_time": 50,
                                         "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 0.0]
        delay.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100, params: params)
        for i in 0..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be dry signal")
        }
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Delay Tests"`
Expected: 3 new tests FAIL (EuclideanDelay not defined)

- [ ] **Step 3: Implement EuclideanDelay**

```swift
// Sources/GroovyBox/DSP/EuclideanDelay.swift
import Foundation
import Accelerate

class EuclideanDelay: DelayEffect {
    let name = "Euclidean"
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private var lpStateL: Float = 0
    private var lpStateR: Float = 0
    private var tapOffsets: [Int] = []
    private var cachedSteps: Int = 0
    private var cachedTaps: Int = 0
    private var cachedTime: Float = 0

    init(sampleRate: Int) {
        // Max buffer: 32 steps * 250ms = 8000ms
        let maxSamples = Int(Float(sampleRate) * 8.0) + 1
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
    }

    func reset() {
        bufferL.clear()
        bufferR.clear()
        lpStateL = 0
        lpStateR = 0
        tapOffsets = []
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let steps = max(4, min(32, Int(params["dl_steps"] ?? 16)))
        let taps = max(1, min(16, Int(params["dl_taps"] ?? 5)))
        let stepMs = Float(params["dl_time"] ?? 60)
        let feedback = Float(params["dl_feedback"] ?? 0.4)
        let tapDecay = Float(params["dl_decay"] ?? 0.75)
        let lpCutoff = Float(params["dl_filter"] ?? 6000)
        let mix = Float(params["dl_mix"] ?? 0.5)

        let sr = Float(sampleRate)

        // Recompute tap positions when params change
        if steps != cachedSteps || taps != cachedTaps || stepMs != cachedTime {
            cachedSteps = steps
            cachedTaps = taps
            cachedTime = stepMs
            let pattern = EuclideanGenerator(k: taps, n: steps).generate()
            let samplesPerStep = Int(stepMs * sr / 1000)
            tapOffsets = []
            for (i, active) in pattern.enumerated() {
                if active && i > 0 {
                    tapOffsets.append(i * samplesPerStep)
                }
            }
            if tapOffsets.isEmpty {
                tapOffsets = [Int(stepMs * sr / 1000)]
            }
        }

        // One-pole LP coefficient
        let lpCoeff = 1 - exp(-2 * Float.pi * lpCutoff / sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Read taps and sum
            var wetL: Float = 0
            var wetR: Float = 0
            for (tapIdx, offset) in tapOffsets.enumerated() {
                let gain = pow(tapDecay, Float(tapIdx))
                wetL += bufferL.read(offset: offset) * gain
                wetR += bufferR.read(offset: offset) * gain
            }

            // Lowpass on feedback
            lpStateL += lpCoeff * (wetL - lpStateL)
            lpStateR += lpCoeff * (wetR - lpStateR)

            // Write input + feedback into buffer
            bufferL.write(dryL + lpStateL * feedback)
            bufferR.write(dryR + lpStateR * feedback)

            // Mix
            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 1 in DelayProcessor**

In `DelayEffect.swift`, uncomment or add `case 1: effect = EuclideanDelay(sampleRate: sampleRate)` in `updateType`. If the other cases reference classes that don't exist yet, keep them commented out for now.

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Delay Tests"`
Expected: 8 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/EuclideanDelay.swift Sources/GroovyBox/DSP/DelayEffect.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add Euclidean delay with Bjorklund tap distribution"
```

---

### Task 3: BBD / PT2399 Delay

**Files:**
- Create: `Sources/GroovyBox/DSP/BBDDelay.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Modify: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `DelayTests.swift`:

```swift
    // -- BBD Delay --

    @Test("BBD delay produces echoes")
    func bbdProducesEchoes() {
        let delay = BBDDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_time": 200, "dl_feedback": 0.5, "dl_drive": 1.2,
            "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0,
            "dl_chip": 0, "dl_mix": 1.0
        ]
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100, params: params)
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "BBD should produce echoes")
    }

    @Test("BBD longer delay is darker (bandwidth compression)")
    func bbdBandwidthCompression() {
        let shortD = BBDDelay(sampleRate: 44100)
        let longD = BBDDelay(sampleRate: 44100)
        // White noise input
        var lShort = (0..<4096).map { _ in Float.random(in: -1...1) }
        var rShort = lShort
        var lLong = lShort
        var rLong = lShort
        let pShort: [String: Double] = ["dl_time": 50, "dl_feedback": 0, "dl_drive": 1.0,
                                         "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0,
                                         "dl_chip": 0, "dl_mix": 1.0]
        let pLong: [String: Double] = ["dl_time": 1000, "dl_feedback": 0, "dl_drive": 1.0,
                                        "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0,
                                        "dl_chip": 0, "dl_mix": 1.0]
        shortD.process(left: &lShort, right: &rShort, frameCount: 4096, sampleRate: 44100, params: pShort)
        longD.process(left: &lLong, right: &rLong, frameCount: 4096, sampleRate: 44100, params: pLong)
        // Longer delay = lower clock = more filtering = less high-freq energy
        // Compare by checking that short delay preserves more signal variance
        let varShort = lShort.map { $0 * $0 }.reduce(0, +) / Float(lShort.count)
        let varLong = lLong.map { $0 * $0 }.reduce(0, +) / Float(lLong.count)
        #expect(varShort > varLong * 0.5, "Short delay should preserve more signal")
    }

    @Test("BBD no NaN at extreme settings")
    func bbdNoNaN() {
        let delay = BBDDelay(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = ["dl_time": 10, "dl_feedback": 0.9, "dl_drive": 3,
                                         "dl_tone": 1, "dl_lfo_rate": 10, "dl_lfo_depth": 0.5,
                                         "dl_chip": 3, "dl_mix": 1.0]
        delay.process(left: &left, right: &right, frameCount: left.count, sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Delay Tests"`
Expected: 3 new tests FAIL (BBDDelay not defined)

- [ ] **Step 3: Implement BBDDelay**

```swift
// Sources/GroovyBox/DSP/BBDDelay.swift
import Foundation
import Accelerate

class BBDDelay: DelayEffect {
    let name = "BBD"
    private var shiftRegister: [Float]
    private var regWritePos: Int = 0
    private var clockAccum: Float = 0
    private var holdValueL: Float = 0
    private var holdValueR: Float = 0
    private var inputLPStateL: Float = 0
    private var inputLPStateR: Float = 0
    private var outputLPStateL: Float = 0
    private var outputLPStateR: Float = 0
    private var lfoPhase: Float = 0
    // Separate L/R shift registers
    private var shiftRegisterR: [Float]
    private let maxStages = 4096

    init(sampleRate: Int) {
        shiftRegister = [Float](repeating: 0, count: 4096)
        shiftRegisterR = [Float](repeating: 0, count: 4096)
    }

    func reset() {
        shiftRegister = [Float](repeating: 0, count: maxStages)
        shiftRegisterR = [Float](repeating: 0, count: maxStages)
        regWritePos = 0
        clockAccum = 0
        holdValueL = 0
        holdValueR = 0
        inputLPStateL = 0; inputLPStateR = 0
        outputLPStateL = 0; outputLPStateR = 0
        lfoPhase = 0
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let delayMs = max(Float(params["dl_time"] ?? 200), 10)
        let feedback = Float(params["dl_feedback"] ?? 0.4)
        let drive = max(Float(params["dl_drive"] ?? 1.2), 0.5)
        let tone = Float(params["dl_tone"] ?? 0.5)
        let lfoRate = Float(params["dl_lfo_rate"] ?? 0)
        let lfoDepth = Float(params["dl_lfo_depth"] ?? 0)
        let chip = max(0, min(3, Int(params["dl_chip"] ?? 0)))
        let mix = Float(params["dl_mix"] ?? 0.5)

        let sr = Float(sampleRate)

        // Chip settings
        let stages: Int
        let satHard: Bool
        switch chip {
        case 0: stages = 4096; satHard = false  // MN3005
        case 1: stages = 2048; satHard = false  // MN3205
        case 2: stages = 1024; satHard = false  // SAD1024
        case 3: stages = 1024; satHard = true   // PT2399
        default: stages = 4096; satHard = false
        }

        // Clock frequency from delay time
        let delayS = delayMs / 1000
        let baseFClock = Float(stages) / (2 * delayS)

        // Anti-aliasing cutoff: tracks clock, blended with tone
        let physicalCutoff = baseFClock / 3
        let openCutoff: Float = 8000
        let aaCutoff = physicalCutoff * (1 - tone) + openCutoff * tone
        let aaCoeff = 1 - exp(-2 * Float.pi * min(aaCutoff, sr * 0.45) / sr)

        // Input HP at 20 Hz
        let hpCoeff = 1 - exp(-2 * Float.pi * 20 / sr)
        var hpStateL: Float = 0
        var hpStateR: Float = 0

        let lfoInc = lfoRate / sr

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // LFO modulates clock
            var fClock = baseFClock
            if lfoDepth > 0.001 {
                let lfoVal = sin(2 * Float.pi * lfoPhase)
                fClock = baseFClock * (1 + lfoDepth * lfoVal)
                lfoPhase += lfoInc
                if lfoPhase >= 1 { lfoPhase -= 1 }
            }

            let samplesPerTick = sr / max(fClock, 100)

            // Input anti-aliasing LP
            inputLPStateL += aaCoeff * (dryL - inputLPStateL)
            inputLPStateR += aaCoeff * (dryR - inputLPStateR)
            var inL = inputLPStateL
            var inR = inputLPStateR

            // Saturation
            if satHard {
                // PT2399: harder clip
                inL = max(-0.95, min(0.95, inL * drive))
                inR = max(-0.95, min(0.95, inR * drive))
            } else {
                // BBD: soft tanh
                inL = tanh(inL * drive) / tanh(drive)
                inR = tanh(inR * drive) / tanh(drive)
            }

            // Clock tick: advance shift register
            clockAccum += 1
            if clockAccum >= samplesPerTick {
                clockAccum -= samplesPerTick
                // Write with feedback
                shiftRegister[regWritePos] = inL + holdValueL * feedback
                shiftRegisterR[regWritePos] = inR + holdValueR * feedback
                regWritePos = (regWritePos + 1) % stages
                // Read from opposite end
                let readPos = (regWritePos) % stages
                holdValueL = shiftRegister[readPos]
                holdValueR = shiftRegisterR[readPos]
            }

            // Output reconstruction LP
            outputLPStateL += aaCoeff * (holdValueL - outputLPStateL)
            outputLPStateR += aaCoeff * (holdValueR - outputLPStateR)

            // Mix
            left[i] = dryL * (1 - mix) + outputLPStateL * mix
            right[i] = dryR * (1 - mix) + outputLPStateR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 2 in DelayProcessor**

In `DelayEffect.swift`, add `case 2: effect = BBDDelay(sampleRate: sampleRate)`.

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Delay Tests"`
Expected: 11 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/BBDDelay.swift Sources/GroovyBox/DSP/DelayEffect.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add BBD/PT2399 delay with clock-dependent bandwidth"
```

---

### Task 4: Per-Band Delay

**Files:**
- Create: `Sources/GroovyBox/DSP/PerBandDelay.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Modify: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `DelayTests.swift`:

```swift
    // -- Per-Band Delay --

    @Test("Per-band delay produces echoes")
    func perBandProducesEchoes() {
        let delay = PerBandDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_bands": 3, "dl_base": 80, "dl_spread": 120,
            "dl_feedback": 0.45, "dl_tilt": 0.85, "dl_filter": 5000, "dl_mix": 1.0
        ]
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100, params: params)
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Per-band delay should produce echoes")
    }

    @Test("Per-band delay different band counts produce different output")
    func perBandBandsDiffer() {
        let d2 = PerBandDelay(sampleRate: 44100)
        let d4 = PerBandDelay(sampleRate: 44100)
        var l2 = [Float](repeating: 0, count: 22050)
        var r2 = [Float](repeating: 0, count: 22050)
        var l4 = [Float](repeating: 0, count: 22050)
        var r4 = [Float](repeating: 0, count: 22050)
        l2[0] = 1.0; r2[0] = 1.0; l4[0] = 1.0; r4[0] = 1.0
        let p2: [String: Double] = ["dl_bands": 2, "dl_base": 50, "dl_spread": 200,
                                     "dl_feedback": 0.4, "dl_tilt": 0.85, "dl_filter": 8000, "dl_mix": 1.0]
        let p4: [String: Double] = ["dl_bands": 4, "dl_base": 50, "dl_spread": 200,
                                     "dl_feedback": 0.4, "dl_tilt": 0.85, "dl_filter": 8000, "dl_mix": 1.0]
        d2.process(left: &l2, right: &r2, frameCount: 22050, sampleRate: 44100, params: p2)
        d4.process(left: &l4, right: &r4, frameCount: 22050, sampleRate: 44100, params: p4)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l2[i] - l4[i]) }
        #expect(diff > 1.0, "Different band counts should produce different output")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Implement PerBandDelay**

```swift
// Sources/GroovyBox/DSP/PerBandDelay.swift
import Foundation
import Accelerate

class PerBandDelay: DelayEffect {
    let name = "Per-Band"
    private let maxBands = 4
    // Per-band circular buffers (L+R per band)
    private var bandBufL: [CircularBuffer]
    private var bandBufR: [CircularBuffer]
    // Linkwitz-Riley crossover filters (two cascaded biquads per crossover)
    // For N bands we need N-1 crossovers, each with LP+HP, each 2nd order cascaded twice
    private var xoverFiltersL: [[BiquadFilter]]  // [crossover][stage] -- lowpass
    private var xoverFiltersR: [[BiquadFilter]]
    // Feedback LP state per band
    private var fbLPStateL: [Float]
    private var fbLPStateR: [Float]

    init(sampleRate: Int) {
        let maxSamples = Int(Float(sampleRate) * 1.5) + 1
        bandBufL = (0..<4).map { _ in CircularBuffer(capacity: maxSamples) }
        bandBufR = (0..<4).map { _ in CircularBuffer(capacity: maxSamples) }
        xoverFiltersL = []
        xoverFiltersR = []
        fbLPStateL = [Float](repeating: 0, count: 4)
        fbLPStateR = [Float](repeating: 0, count: 4)
    }

    func reset() {
        for i in 0..<maxBands {
            bandBufL[i].clear()
            bandBufR[i].clear()
        }
        xoverFiltersL = []
        xoverFiltersR = []
        fbLPStateL = [Float](repeating: 0, count: maxBands)
        fbLPStateR = [Float](repeating: 0, count: maxBands)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let nBands = max(2, min(4, Int(params["dl_bands"] ?? 3)))
        let baseMs = Float(params["dl_base"] ?? 80)
        let spreadMs = Float(params["dl_spread"] ?? 120)
        let feedback = Float(params["dl_feedback"] ?? 0.45)
        let tilt = Float(params["dl_tilt"] ?? 0.85)
        let lpCutoff = Float(params["dl_filter"] ?? 5000)
        let mix = Float(params["dl_mix"] ?? 0.5)

        let sr = Float(sampleRate)

        // Crossover frequencies
        let xoverFreqs: [Float]
        switch nBands {
        case 2: xoverFreqs = [1200]
        case 3: xoverFreqs = [400, 3000]
        case 4: xoverFreqs = [300, 1200, 5000]
        default: xoverFreqs = [1200]
        }

        // Initialize crossover filters if needed
        if xoverFiltersL.count != xoverFreqs.count {
            xoverFiltersL = xoverFreqs.map { freq in
                [BiquadFilter.lowpass(cutoff: freq, sampleRate: sr, q: Const.butterworthQ),
                 BiquadFilter.lowpass(cutoff: freq, sampleRate: sr, q: Const.butterworthQ)]
            }
            xoverFiltersR = xoverFreqs.map { freq in
                [BiquadFilter.lowpass(cutoff: freq, sampleRate: sr, q: Const.butterworthQ),
                 BiquadFilter.lowpass(cutoff: freq, sampleRate: sr, q: Const.butterworthQ)]
            }
        }

        // Per-band delay times in samples
        var bandDelays = [Int](repeating: 0, count: nBands)
        for b in 0..<nBands {
            let ms = baseMs + (nBands > 1 ? spreadMs * Float(b) / Float(nBands - 1) : 0)
            bandDelays[b] = max(1, Int(ms * sr / 1000))
        }

        let lpCoeff = 1 - exp(-2 * Float.pi * lpCutoff / sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Split into bands via cascaded Butterworth LP (Linkwitz-Riley)
            var bandsL = [Float](repeating: 0, count: nBands)
            var bandsR = [Float](repeating: 0, count: nBands)
            var remainL = dryL
            var remainR = dryR

            for x in 0..<xoverFreqs.count {
                // Two-stage cascaded lowpass = 4th-order LR
                var lpL = xoverFiltersL[x][0].processSample(remainL)
                lpL = xoverFiltersL[x][1].processSample(lpL)
                var lpR = xoverFiltersR[x][0].processSample(remainR)
                lpR = xoverFiltersR[x][1].processSample(lpR)
                bandsL[x] = lpL
                bandsR[x] = lpR
                remainL -= lpL  // HP complement
                remainR -= lpR
            }
            bandsL[nBands - 1] = remainL  // Highest band is remainder
            bandsR[nBands - 1] = remainR

            // Per-band delay + feedback
            var wetL: Float = 0
            var wetR: Float = 0
            for b in 0..<nBands {
                let fbGain = feedback * pow(tilt, Float(b))

                // Read delayed
                let delL = bandBufL[b].read(offset: bandDelays[b])
                let delR = bandBufR[b].read(offset: bandDelays[b])

                // Feedback LP
                fbLPStateL[b] += lpCoeff * (delL - fbLPStateL[b])
                fbLPStateR[b] += lpCoeff * (delR - fbLPStateR[b])

                // Write band + feedback
                bandBufL[b].write(bandsL[b] + fbLPStateL[b] * fbGain)
                bandBufR[b].write(bandsR[b] + fbLPStateR[b] * fbGain)

                wetL += delL
                wetR += delR
            }

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 3 in DelayProcessor**

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Delay Tests"`
Expected: 13 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/PerBandDelay.swift Sources/GroovyBox/DSP/DelayEffect.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add per-band frequency-dispersive delay"
```

---

### Task 5: Pitch-Shifting Delay

**Files:**
- Create: `Sources/GroovyBox/DSP/PitchShiftDelay.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Modify: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `DelayTests.swift`:

```swift
    // -- Pitch-Shift Delay --

    @Test("Pitch-shift delay produces echoes")
    func pitchShiftProducesEchoes() {
        let delay = PitchShiftDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_time": 300, "dl_shift": 7, "dl_feedback": 0.5,
            "dl_grain": 60, "dl_filter": 12000, "dl_mix": 1.0
        ]
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100, params: params)
        let tailEnergy = left[13230..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Pitch-shift delay should produce echoes")
    }

    @Test("Pitch-shift at 0 semitones matches standard delay")
    func pitchShiftZeroIsStandard() {
        let delay = PitchShiftDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 22050)
        var right = [Float](repeating: 0, count: 22050)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_time": 200, "dl_shift": 0, "dl_feedback": 0.4,
            "dl_grain": 60, "dl_filter": 18000, "dl_mix": 1.0
        ]
        delay.process(left: &left, right: &right, frameCount: 22050,
                      sampleRate: 44100, params: params)
        // At shift=0, should have a clear echo at ~200ms = sample 8820
        let echoRegion = left[8700..<8900]
        let peak = echoRegion.map { abs($0) }.max() ?? 0
        #expect(peak > 0.1, "Shift=0 should produce standard delay echo")
    }

    @Test("Pitch-shift at +12 differs from shift=0")
    func pitchShiftOctaveDiffers() {
        let d0 = PitchShiftDelay(sampleRate: 44100)
        let d12 = PitchShiftDelay(sampleRate: 44100)
        var l0 = [Float](repeating: 0, count: 22050)
        var r0 = [Float](repeating: 0, count: 22050)
        var l12 = [Float](repeating: 0, count: 22050)
        var r12 = [Float](repeating: 0, count: 22050)
        l0[0] = 1.0; r0[0] = 1.0; l12[0] = 1.0; r12[0] = 1.0
        let p0: [String: Double] = ["dl_time": 200, "dl_shift": 0, "dl_feedback": 0.4,
                                     "dl_grain": 60, "dl_filter": 12000, "dl_mix": 1.0]
        let p12: [String: Double] = ["dl_time": 200, "dl_shift": 12, "dl_feedback": 0.4,
                                      "dl_grain": 60, "dl_filter": 12000, "dl_mix": 1.0]
        d0.process(left: &l0, right: &r0, frameCount: 22050, sampleRate: 44100, params: p0)
        d12.process(left: &l12, right: &r12, frameCount: 22050, sampleRate: 44100, params: p12)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l0[i] - l12[i]) }
        #expect(diff > 0.5, "Octave shift should produce different output")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Implement PitchShiftDelay**

```swift
// Sources/GroovyBox/DSP/PitchShiftDelay.swift
import Foundation
import Accelerate

class PitchShiftDelay: DelayEffect {
    let name = "Pitch-Shift"
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private var grainPhaseA: Float = 0
    private var grainPhaseB: Float = 0.5  // offset by half grain
    private var lpStateL: Float = 0
    private var lpStateR: Float = 0

    init(sampleRate: Int) {
        let maxSamples = Int(Float(sampleRate) * 2.0) + 1
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
    }

    func reset() {
        bufferL.clear()
        bufferR.clear()
        grainPhaseA = 0
        grainPhaseB = 0.5
        lpStateL = 0
        lpStateR = 0
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let delayMs = max(Float(params["dl_time"] ?? 300), 10)
        let shift = Float(params["dl_shift"] ?? 7)
        let feedback = Float(params["dl_feedback"] ?? 0.5)
        let grainMs = max(Float(params["dl_grain"] ?? 60), 10)
        let lpCutoff = Float(params["dl_filter"] ?? 12000)
        let mix = Float(params["dl_mix"] ?? 0.5)

        let sr = Float(sampleRate)
        let delaySamples = Int(delayMs * sr / 1000)
        let grainSamples = Int(grainMs * sr / 1000)
        let ratio = pow(2.0, shift / 12.0)
        let grainInc = 1.0 / Float(grainSamples)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(lpCutoff, sr * 0.45) / sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Granular pitch-shifting read from delay buffer
            // Two read heads crossfaded with Hann window
            let offsetA = Float(delaySamples) + grainPhaseA * Float(grainSamples) * (ratio - 1)
            let offsetB = Float(delaySamples) + grainPhaseB * Float(grainSamples) * (ratio - 1)

            let windowA = 0.5 * (1 - cos(2 * Float.pi * grainPhaseA))
            let windowB = 0.5 * (1 - cos(2 * Float.pi * grainPhaseB))

            let sampleAL = bufferL.readLinear(offset: max(1, offsetA))
            let sampleAR = bufferR.readLinear(offset: max(1, offsetA))
            let sampleBL = bufferL.readLinear(offset: max(1, offsetB))
            let sampleBR = bufferR.readLinear(offset: max(1, offsetB))

            let wetL = sampleAL * windowA + sampleBL * windowB
            let wetR = sampleAR * windowA + sampleBR * windowB

            // Advance grain phases
            grainPhaseA += grainInc
            grainPhaseB += grainInc
            if grainPhaseA >= 1 { grainPhaseA -= 1 }
            if grainPhaseB >= 1 { grainPhaseB -= 1 }

            // Feedback LP
            lpStateL += lpCoeff * (wetL - lpStateL)
            lpStateR += lpCoeff * (wetR - lpStateR)

            // Write input + feedback
            bufferL.write(dryL + lpStateL * feedback)
            bufferR.write(dryR + lpStateR * feedback)

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 4 in DelayProcessor**

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Delay Tests"`
Expected: 16 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/PitchShiftDelay.swift Sources/GroovyBox/DSP/DelayEffect.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add pitch-shifting delay with granular interval stacking"
```

---

### Task 6: Waveguide Network Delay

**Files:**
- Create: `Sources/GroovyBox/DSP/WaveguideDelay.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Modify: `Tests/GroovyBoxTests/DelayTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `DelayTests.swift`:

```swift
    // -- Waveguide Network Delay --

    @Test("Waveguide delay produces resonance")
    func waveguideProducesResonance() {
        let delay = WaveguideDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_freq": 220, "dl_preset": 1, "dl_loss": 0.995,
            "dl_impedance": 1.0, "dl_drive": 1.15, "dl_mix": 1.0
        ]
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100, params: params)
        // Should ring for a while with loss near 1
        let tailEnergy = left[22050..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Waveguide should produce sustained resonance")
    }

    @Test("Waveguide different presets produce different output")
    func waveguidePresetsDiffer() {
        let d1 = WaveguideDelay(sampleRate: 44100)
        let d2 = WaveguideDelay(sampleRate: 44100)
        var l1 = [Float](repeating: 0, count: 22050)
        var r1 = [Float](repeating: 0, count: 22050)
        var l2 = [Float](repeating: 0, count: 22050)
        var r2 = [Float](repeating: 0, count: 22050)
        l1[0] = 1.0; r1[0] = 1.0; l2[0] = 1.0; r2[0] = 1.0
        let p1: [String: Double] = ["dl_freq": 220, "dl_preset": 1, "dl_loss": 0.995,
                                     "dl_impedance": 1.0, "dl_drive": 1.0, "dl_mix": 1.0]
        let p2: [String: Double] = ["dl_freq": 220, "dl_preset": 2, "dl_loss": 0.995,
                                     "dl_impedance": 1.0, "dl_drive": 1.0, "dl_mix": 1.0]
        d1.process(left: &l1, right: &r1, frameCount: 22050, sampleRate: 44100, params: p1)
        d2.process(left: &l2, right: &r2, frameCount: 22050, sampleRate: 44100, params: p2)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l1[i] - l2[i]) }
        #expect(diff > 1.0, "Different presets should produce different resonant character")
    }

    @Test("Waveguide no NaN at extreme settings")
    func waveguideNoNaN() {
        let delay = WaveguideDelay(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = ["dl_freq": 40, "dl_preset": 2, "dl_loss": 0.9999,
                                         "dl_impedance": 10, "dl_drive": 3, "dl_mix": 1.0]
        delay.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

- [ ] **Step 3: Implement WaveguideDelay**

```swift
// Sources/GroovyBox/DSP/WaveguideDelay.swift
import Foundation
import Accelerate

class WaveguideDelay: DelayEffect {
    let name = "Waveguide"
    // 4 delay lines
    private var lines: [CircularBuffer]
    private var lineLengths: [Int] = [100, 150, 200, 250]
    // Loss filter state per line (one-pole LP)
    private var lossState: [Float] = [0, 0, 0, 0]
    private var prevInput: [Float] = [0, 0, 0, 0]
    // Allpass interpolation state per line
    private var apState: [Float] = [0, 0, 0, 0]
    private var cachedPreset: Int = -1
    private var cachedFreq: Float = 0

    init(sampleRate: Int) {
        let maxLen = sampleRate / 20 + 1  // longest line at 20 Hz
        lines = (0..<4).map { _ in CircularBuffer(capacity: maxLen) }
    }

    func reset() {
        for i in 0..<4 { lines[i].clear() }
        lossState = [0, 0, 0, 0]
        prevInput = [0, 0, 0, 0]
        apState = [0, 0, 0, 0]
        cachedPreset = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let freq = max(Float(params["dl_freq"] ?? 220), 40)
        let preset = max(0, min(3, Int(params["dl_preset"] ?? 1)))
        let loss = Float(params["dl_loss"] ?? 0.995)
        let impedance = max(Float(params["dl_impedance"] ?? 1.0), 0.1)
        let drive = max(Float(params["dl_drive"] ?? 1.15), 0.5)
        let mix = Float(params["dl_mix"] ?? 0.5)

        let sr = Float(sampleRate)
        let baseLen = sr / max(freq, 20)

        // Recompute line lengths when params change
        if preset != cachedPreset || freq != cachedFreq {
            cachedPreset = preset
            cachedFreq = freq
            let ratios: [Float]
            switch preset {
            case 0: ratios = [1.0, 1.003, 0.997, 1.006]       // Unison cluster
            case 1: ratios = [1.0, 1.5, 2.0, 3.0]             // Fifth+Octave
            case 2: ratios = [1.0, 1.414, 1.732, 2.236]       // Inharmonic (sqrt)
            case 3: ratios = [1.0, 1.5, 2.0, 3.0]             // Custom (same as fifth)
            default: ratios = [1.0, 1.5, 2.0, 3.0]
            }
            for i in 0..<4 {
                lineLengths[i] = max(2, Int(baseLen / ratios[i]))
            }
        }

        // Scattering coefficient from impedance ratio
        let r = (impedance - 1) / (impedance + 1)

        // DC-blocking HP coefficient
        let hpCoeff: Float = 0.995

        var dcStateL: Float = 0
        var dcPrevL: Float = 0
        var dcStateR: Float = 0
        var dcPrevR: Float = 0

        for i in 0..<frameCount {
            let inputL = left[i] * 0.5
            let inputR = right[i] * 0.5

            // Read from delay line ends
            var lineOuts = [Float](repeating: 0, count: 4)
            for ln in 0..<4 {
                lineOuts[ln] = lines[ln].read(offset: lineLengths[ln])
            }

            // Loss filter at terminations: one-pole LP
            for ln in 0..<4 {
                let x = lineOuts[ln]
                lossState[ln] = loss * (x + prevInput[ln]) * 0.5
                prevInput[ln] = x
                lineOuts[ln] = lossState[ln]
            }

            // Scattering junction J1: between line 0 end and line 3 end
            let scattered0 = r * lineOuts[0] + (1 - r) * lineOuts[3]
            let scattered3 = (1 + r) * lineOuts[0] - r * lineOuts[3]

            // Scattering junction J2: between line 1 end and line 2 end
            let scattered1 = r * lineOuts[1] + (1 - r) * lineOuts[2]
            let scattered2 = (1 + r) * lineOuts[1] - r * lineOuts[2]

            // Write back into delay lines with input injection
            lines[0].write(scattered0 + inputL)
            lines[1].write(scattered1)
            lines[2].write(scattered2)
            lines[3].write(scattered3 + inputR)

            // Output tap: sum of all lines
            let wetRaw = (lineOuts[0] + lineOuts[1] + lineOuts[2] + lineOuts[3]) * 0.25

            // Drive
            let wetDriven = tanh(wetRaw * drive) / tanh(drive)

            // DC-blocking HP
            dcStateL = hpCoeff * (dcStateL + wetDriven - dcPrevL)
            dcPrevL = wetDriven
            let wetL = dcStateL

            dcStateR = hpCoeff * (dcStateR + wetDriven - dcPrevR)
            dcPrevR = wetDriven
            let wetR = dcStateR

            left[i] = left[i] * (1 - mix) + wetL * mix
            right[i] = right[i] * (1 - mix) + wetR * mix
        }
    }
}
```

- [ ] **Step 4: Enable case 5 in DelayProcessor**

- [ ] **Step 5: Run tests**

Run: `swift test --filter "Delay Tests"`
Expected: 19 tests pass

- [ ] **Step 6: Commit**

```
git add Sources/GroovyBox/DSP/WaveguideDelay.swift Sources/GroovyBox/DSP/DelayEffect.swift Tests/GroovyBoxTests/DelayTests.swift
git commit -m "feat: add waveguide network coupled resonator delay"
```

---

### Task 7: Wire DelayProcessor into Pipeline

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`

- [ ] **Step 1: Add trackDelays to SequencerEngine**

In `SequencerEngine.swift`, add property near `trackFX`:

```swift
private var trackDelays: [DelayProcessor] = (0..<Const.tracks.count).map { _ in DelayProcessor() }
```

Add method for UI:

```swift
func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
    guard index >= 0 && index < trackDelays.count else { return }
    trackDelays[index].updateType(type, sampleRate: Const.sampleRate)
    trackDelays[index].params = params
}
```

Pass `trackDelays` to `sequencerRender()` in the audio callback.

- [ ] **Step 2: Add delay processing to SequencerCallback**

Add `trackDelays: inout [DelayProcessor]` parameter to `sequencerRender()`.

In Pass 3, after `FXProcessor.process()` and before the `vDSP_vadd` to master, add:

```swift
trackDelays[t].process(left: &trackBufL[t], right: &trackBufR[t],
                       frameCount: frameCount, sampleRate: Const.sampleRate)
```

- [ ] **Step 3: Update PipelineTests call sites**

Any test that calls `sequencerRender()` directly needs the new `trackDelays` parameter. Add `var trackDelays = (0..<Const.tracks.count).map { _ in DelayProcessor() }` and pass it.

- [ ] **Step 4: Build and run full test suite**

Run: `swift test`
Expected: All tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift Sources/GroovyBox/Sequencer/SequencerCallback.swift Tests/GroovyBoxTests/PipelineTests.swift
git commit -m "feat: wire DelayProcessor into per-track audio pipeline"
```

---

### Task 8: DELAY Section in FXPanel UI

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Add delay state and callback to FXPanel**

In `FXPanel.swift`, add properties:

```swift
let onDelayChanged: (Int, Int, [String: Double]) -> Void

@State private var delayType: Double = 0
@State private var dlSteps: Double = 16
@State private var dlTaps: Double = 5
@State private var dlTime: Double = 60
@State private var dlFeedback: Double = 0.4
@State private var dlDecay: Double = 0.75
@State private var dlFilter: Double = 6000
@State private var dlMix: Double = 0.5
@State private var dlDrive: Double = 1.2
@State private var dlTone: Double = 0.5
@State private var dlLfoRate: Double = 0
@State private var dlLfoDepth: Double = 0
@State private var dlChip: Double = 0
@State private var dlBands: Double = 3
@State private var dlBase: Double = 80
@State private var dlSpread: Double = 120
@State private var dlTilt: Double = 0.85
@State private var dlShift: Double = 7
@State private var dlGrain: Double = 60
@State private var dlFreq: Double = 220
@State private var dlPreset: Double = 1
@State private var dlLoss: Double = 0.995
@State private var dlImpedance: Double = 1.0
```

Add a DELAY section in the horizontal scroll (track mode only, before DYNAMICS), with a type menu and dynamic knobs based on `delayType`. Each knob change calls `pushDelayState()` which builds the param dict and calls `onDelayChanged(trackIndex, Int(delayType), params)`.

The type menu uses labels: `["Off", "Euclidean", "BBD", "Per-Band", "Pitch-Shift", "Waveguide"]`.

Show only the knobs relevant to the selected type:
- Type 1 (Euclidean): STEPS, TAPS, TIME, FEEDBACK, DECAY, FILTER, MIX
- Type 2 (BBD): TIME, FEEDBACK, DRIVE, TONE, LFO RATE, LFO DEPTH, CHIP (menu), MIX
- Type 3 (Per-Band): BANDS (menu), BASE, SPREAD, FEEDBACK, TILT, FILTER, MIX
- Type 4 (Pitch-Shift): TIME, SHIFT (menu), FEEDBACK, GRAIN, FILTER, MIX
- Type 5 (Waveguide): FREQ, PRESET (menu), LOSS, IMPEDANCE, DRIVE, MIX

Discrete menus for CHIP, BANDS, SHIFT, PRESET use `Menu` with labels, same pattern as the filter TYPE picker already in FXPanel.

- [ ] **Step 2: Thread callback through EditorPanel**

Add to `EditorPanel.swift`:

```swift
var onDelayChanged: ((Int, Int, [String: Double]) -> Void)?
```

Pass to `FXPanel`:

```swift
onDelayChanged: onDelayChanged ?? { _, _, _ in }
```

- [ ] **Step 3: Wire in ContentView**

Add to `EditorPanel` instantiation:

```swift
onDelayChanged: { index, type, params in
    engine.setTrackDelay(index: index, type: type, params: params)
}
```

- [ ] **Step 4: Build and verify**

Run: `swift build`
Expected: Build succeeds

Run: `swift test`
Expected: All tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/EditorPanel.swift Sources/GroovyBox/ContentView.swift
git commit -m "feat: add DELAY section to FX panel with type picker and dynamic knobs"
```

---

### Task 9: Update Documentation

**Files:**
- Modify: `TODO.md`
- Modify: `README.md`

- [ ] **Step 1: Update TODO.md**

In the v0.6 section, change:
```
- [ ] Delay effects -- Euclidean, Pitch-shift, Per-band, Waveguide Network, BBD (see DELAY_EFFECTS.md)
```
to:
```
- [x] Delay effects -- Euclidean, BBD/PT2399, Per-Band, Pitch-Shift, Waveguide Network (per-track)
```

- [ ] **Step 2: Update README.md**

In the features list, add after the master bus dynamics line:
```
- **5 delay effects** -- Euclidean multi-tap, BBD/PT2399, Per-Band dispersive, Pitch-Shift shimmer, Waveguide resonator
```

- [ ] **Step 3: Commit**

```
git add TODO.md README.md
git commit -m "docs: update TODO and README for delay effects"
```
