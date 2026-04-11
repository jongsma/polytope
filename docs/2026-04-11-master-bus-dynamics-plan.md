# Master Bus Dynamics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an SSL-style bus compressor with parallel compression and a soft-knee limiter to the master bus, replacing the current `vvtanhf` + `softClip` ceiling.

**Architecture:** A `MasterBusEffect` protocol defines stateful stereo processors. `BusCompressor` and `BusLimiter` implement it. `MasterBusChain` orchestrates them in order. The chain slots into the existing Pass 4 of `SequencerCallback`, replacing the `vvtanhf`/`softClipCeiling` block. A `DynamicsPanel` view provides 8 controls.

**Tech Stack:** Swift, Accelerate/vDSP, SwiftUI, AVFoundation

---

### Task 1: MasterBusEffect Protocol + MasterBusChain

**Files:**
- Create: `Sources/GroovyBox/DSP/MasterBusEffect.swift`
- Create: `Sources/GroovyBox/DSP/MasterBusChain.swift`
- Test: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Create the protocol and chain**

```swift
// Sources/GroovyBox/DSP/MasterBusEffect.swift
import Foundation

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
}
```

```swift
// Sources/GroovyBox/DSP/MasterBusChain.swift
import Foundation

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

- [ ] **Step 2: Write a basic chain test**

```swift
// Tests/GroovyBoxTests/MasterBusTests.swift
import Testing
@testable import GroovyBox

@Suite("Master Bus Tests")
struct MasterBusTests {

    @Test("Empty chain is passthrough")
    func emptyChainPassthrough() {
        let chain = MasterBusChain()
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        chain.process(left: &left, right: &right, frameCount: 3, sampleRate: 44100)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    @Test("Bypassed effect is skipped")
    func bypassedEffectSkipped() {
        let chain = MasterBusChain()
        let effect = TestGainEffect(gain: 0.5)
        effect.bypass = true
        chain.effects = [effect]
        var left: [Float] = [1.0, 1.0]
        var right: [Float] = [1.0, 1.0]
        chain.process(left: &left, right: &right, frameCount: 2, sampleRate: 44100)
        #expect(left[0] == 1.0, "Bypassed effect should not modify signal")
    }
}

/// Test helper: simple gain effect for verifying chain behavior
class TestGainEffect: MasterBusEffect {
    let name = "TestGain"
    var bypass = false
    var defaultParams: [String: Double] { [:] }
    let gain: Float

    init(gain: Float) { self.gain = gain }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        for i in 0..<frameCount {
            left[i] *= gain
            right[i] *= gain
        }
    }
}
```

- [ ] **Step 3: Run tests**

Run: `swift test --filter "Master Bus"`
Expected: 2 tests pass

- [ ] **Step 4: Commit**

```
git add Sources/GroovyBox/DSP/MasterBusEffect.swift Sources/GroovyBox/DSP/MasterBusChain.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add MasterBusEffect protocol and MasterBusChain"
```

---

### Task 2: BusCompressor -- SSL-Style Feedforward

**Files:**
- Create: `Sources/GroovyBox/DSP/BusCompressor.swift`
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write failing tests for compressor behavior**

Add to `MasterBusTests.swift`:

```swift
    @Test("Compressor at ratio 1:1 is passthrough")
    func compressorUnityRatio() {
        let comp = BusCompressor()
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "comp_threshold": 0, "comp_ratio": 1, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        comp.process(left: &left, right: &right, frameCount: 1024,
                     sampleRate: 44100, params: params)
        // At ratio 1:1 no gain reduction occurs -- signal unchanged
        for i in 512..<1024 {
            #expect(abs(left[i] - 0.5) < 0.01, "Ratio 1:1 should be near passthrough")
        }
    }

    @Test("Compressor reduces gain above threshold")
    func compressorReducesGain() {
        let comp = BusCompressor()
        // Loud signal at 0.9 (~-0.9 dB), threshold at -12 dB
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right: [Float] = Array(repeating: 0.9, count: 4096)
        let params: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        comp.process(left: &left, right: &right, frameCount: 4096,
                     sampleRate: 44100, params: params)
        // After attack settles, signal should be reduced
        let tail = left[3000..<4096]
        let peak = tail.max() ?? 0
        #expect(peak < 0.7, "Compressor should reduce signal above threshold")
        #expect(peak > 0.1, "Signal should not be silent")
    }

    @Test("Higher ratio produces more gain reduction")
    func compressorRatioEffect() {
        let params4: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        let params20: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 20, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        let comp4 = BusCompressor()
        var l4: [Float] = Array(repeating: 0.9, count: 4096)
        var r4: [Float] = Array(repeating: 0.9, count: 4096)
        comp4.process(left: &l4, right: &r4, frameCount: 4096,
                      sampleRate: 44100, params: params4)

        let comp20 = BusCompressor()
        var l20: [Float] = Array(repeating: 0.9, count: 4096)
        var r20: [Float] = Array(repeating: 0.9, count: 4096)
        comp20.process(left: &l20, right: &r20, frameCount: 4096,
                       sampleRate: 44100, params: params20)

        let peak4 = l4[3000..<4096].max() ?? 0
        let peak20 = l20[3000..<4096].max() ?? 0
        #expect(peak20 < peak4, "Higher ratio should produce more reduction")
    }

    @Test("Parallel mix blends dry and compressed")
    func compressorParallelMix() {
        let paramsFull: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 20, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        let paramsHalf: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 20, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 0.5
        ]
        let compFull = BusCompressor()
        var lFull: [Float] = Array(repeating: 0.9, count: 4096)
        var rFull: [Float] = Array(repeating: 0.9, count: 4096)
        compFull.process(left: &lFull, right: &rFull, frameCount: 4096,
                         sampleRate: 44100, params: paramsFull)

        let compHalf = BusCompressor()
        var lHalf: [Float] = Array(repeating: 0.9, count: 4096)
        var rHalf: [Float] = Array(repeating: 0.9, count: 4096)
        compHalf.process(left: &lHalf, right: &rHalf, frameCount: 4096,
                         sampleRate: 44100, params: paramsHalf)

        let peakFull = lFull[3000..<4096].max() ?? 0
        let peakHalf = lHalf[3000..<4096].max() ?? 0
        #expect(peakHalf > peakFull, "Mix 0.5 should be louder than full compression")
    }

    @Test("Makeup gain compensates for reduction")
    func compressorMakeupGain() {
        let comp = BusCompressor()
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right: [Float] = Array(repeating: 0.9, count: 4096)
        let params: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 12, "comp_mix": 1.0
        ]
        comp.process(left: &left, right: &right, frameCount: 4096,
                     sampleRate: 44100, params: params)
        let peak = left[3000..<4096].max() ?? 0
        #expect(peak > 0.5, "Makeup gain should boost compressed signal")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Master Bus"`
Expected: 5 new tests FAIL (BusCompressor not defined), 2 existing pass

- [ ] **Step 3: Implement BusCompressor**

```swift
// Sources/GroovyBox/DSP/BusCompressor.swift
import Foundation
import Accelerate

class BusCompressor: MasterBusEffect {
    let name = "Compressor"
    var bypass = false

    let defaultParams: [String: Double] = [
        "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
        "comp_release": 0, "comp_makeup": 0, "comp_mix": 1.0
    ]

    // Persistent state
    private var envelope: Float = 0
    private var slowEnvelope: Float = 0

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let threshold = Float(params["comp_threshold"] ?? -12)
        let ratio = max(Float(params["comp_ratio"] ?? 4), 1)
        let attackMs = max(Float(params["comp_attack"] ?? 3), 0.1)
        let releaseMs = Float(params["comp_release"] ?? 0)
        let makeupDb = Float(params["comp_makeup"] ?? 0)
        let mix = Float(params["comp_mix"] ?? 1.0)

        let sr = Float(sampleRate)
        let attackCoeff = 1 - exp(-1 / (sr * attackMs / 1000))

        // Auto-release: dual time constants
        let autoRelease = releaseMs < 1
        let fastReleaseMs: Float = 50
        let slowReleaseMs: Float = 200 * ratio / 4
        let releaseCoeff: Float
        let slowReleaseCoeff: Float

        if autoRelease {
            releaseCoeff = 1 - exp(-1 / (sr * fastReleaseMs / 1000))
            slowReleaseCoeff = 1 - exp(-1 / (sr * slowReleaseMs / 1000))
        } else {
            releaseCoeff = 1 - exp(-1 / (sr * releaseMs / 1000))
            slowReleaseCoeff = releaseCoeff
        }

        let makeupLinear = pow(10, makeupDb / 20)
        let dryMix = 1 - mix
        let wetMix = mix

        // Pre-allocate dry copy for parallel compression
        var dryL = [Float](repeating: 0, count: frameCount)
        var dryR = [Float](repeating: 0, count: frameCount)
        if mix < 0.999 {
            vDSP_mmov(left, &dryL, vDSP_Length(frameCount), 1,
                      vDSP_Length(frameCount), vDSP_Length(frameCount))
            vDSP_mmov(right, &dryR, vDSP_Length(frameCount), 1,
                      vDSP_Length(frameCount), vDSP_Length(frameCount))
        }

        // Per-sample processing: sidechain detection + gain computation
        for i in 0..<frameCount {
            // Linked stereo sidechain
            let sidechain = max(abs(left[i]), abs(right[i]))

            // Envelope follower
            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            // Slow envelope for auto-release
            if autoRelease {
                let slowCoeff = sidechain > slowEnvelope ? attackCoeff : slowReleaseCoeff
                slowEnvelope += (sidechain - slowEnvelope) * slowCoeff
                // Use the louder of the two envelopes
                let effectiveEnv = max(envelope, slowEnvelope)
                let dbInput = 20 * log10(max(effectiveEnv, 1e-6))
                let dbOver = max(0, dbInput - threshold)
                let dbGain = dbOver * (1 - 1 / ratio)
                let gain = pow(10, -dbGain / 20) * makeupLinear
                left[i] *= gain
                right[i] *= gain
            } else {
                let dbInput = 20 * log10(max(envelope, 1e-6))
                let dbOver = max(0, dbInput - threshold)
                let dbGain = dbOver * (1 - 1 / ratio)
                let gain = pow(10, -dbGain / 20) * makeupLinear
                left[i] *= gain
                right[i] *= gain
            }
        }

        // Parallel mix: output = dry * dryMix + compressed * wetMix
        if mix < 0.999 {
            var wet = wetMix
            var dry = dryMix
            vDSP_vsmul(left, 1, &wet, &left, 1, vDSP_Length(frameCount))
            vDSP_vsma(dryL, 1, &dry, left, 1, &left, 1, vDSP_Length(frameCount))
            vDSP_vsmul(right, 1, &wet, &right, 1, vDSP_Length(frameCount))
            vDSP_vsma(dryR, 1, &dry, right, 1, &right, 1, vDSP_Length(frameCount))
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter "Master Bus"`
Expected: 7 tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/BusCompressor.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add SSL-style bus compressor with parallel compression"
```

---

### Task 3: BusLimiter -- Soft-Knee Brickwall

**Files:**
- Create: `Sources/GroovyBox/DSP/BusLimiter.swift`
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write failing tests for limiter behavior**

Add to `MasterBusTests.swift`:

```swift
    @Test("Limiter clamps peaks at ceiling")
    func limiterClampsPeaks() {
        let lim = BusLimiter()
        // Signal at 0.95, ceiling at -1 dB (~0.891)
        var left: [Float] = Array(repeating: 0.95, count: 4096)
        var right: [Float] = Array(repeating: 0.95, count: 4096)
        let params: [String: Double] = ["lim_ceiling": -1]
        lim.process(left: &left, right: &right, frameCount: 4096,
                    sampleRate: 44100, params: params)
        let peak = left[1000..<4096].max() ?? 0
        let ceilingLinear = pow(Float(10), Float(-1.0) / 20)
        #expect(peak <= ceilingLinear + 0.02,
                "Peak \(peak) should be near ceiling \(ceilingLinear)")
    }

    @Test("Limiter is transparent below ceiling")
    func limiterTransparentBelowCeiling() {
        let lim = BusLimiter()
        // Signal at 0.3, well below any ceiling
        var left: [Float] = Array(repeating: 0.3, count: 1024)
        var right: [Float] = Array(repeating: 0.3, count: 1024)
        let params: [String: Double] = ["lim_ceiling": -0.3]
        lim.process(left: &left, right: &right, frameCount: 1024,
                    sampleRate: 44100, params: params)
        for i in 512..<1024 {
            #expect(abs(left[i] - 0.3) < 0.01,
                    "Below ceiling, signal should be unchanged")
        }
    }

    @Test("No NaN or Inf at extreme settings")
    func limiterNoNaN() {
        let lim = BusLimiter()
        var left: [Float] = [0, 1, -1, 0.0001, -0.0001, 10, -10]
        var right = left
        let params: [String: Double] = ["lim_ceiling": -3]
        lim.process(left: &left, right: &right, frameCount: left.count,
                    sampleRate: 44100, params: params)
        let hasNaN = left.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Limiter should not produce NaN/Inf")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter "Master Bus"`
Expected: 3 new tests FAIL (BusLimiter not defined), 7 existing pass

- [ ] **Step 3: Implement BusLimiter**

```swift
// Sources/GroovyBox/DSP/BusLimiter.swift
import Foundation
import Accelerate

class BusLimiter: MasterBusEffect {
    let name = "Limiter"
    var bypass = false

    let defaultParams: [String: Double] = [
        "lim_ceiling": -0.3
    ]

    // Persistent state
    private var envelope: Float = 0

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let ceilingDb = Float(params["lim_ceiling"] ?? -0.3)
        let ceilingLinear = pow(10, ceilingDb / 20)

        let sr = Float(sampleRate)
        let attackCoeff: Float = 1 - exp(-1 / (sr * 0.0001))   // ~0.1ms
        let releaseCoeff: Float = 1 - exp(-1 / (sr * 0.050))   // 50ms

        let kneeWidth: Float = 3.0 // dB
        let kneeHalf = kneeWidth / 2

        for i in 0..<frameCount {
            let sidechain = max(abs(left[i]), abs(right[i]))

            // Envelope follower
            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            let dbInput = 20 * log10(max(envelope, 1e-6))

            let gain: Float
            if dbInput < ceilingDb - kneeHalf {
                // Below knee: no reduction
                gain = 1.0
            } else if dbInput > ceilingDb + kneeHalf {
                // Above knee: full limiting
                gain = pow(10, (ceilingDb - dbInput) / 20)
            } else {
                // In knee: quadratic interpolation
                let x = dbInput - (ceilingDb - kneeHalf)
                let dbReduction = (x * x) / (2 * kneeWidth)
                gain = pow(10, -dbReduction / 20)
            }

            left[i] *= gain
            right[i] *= gain
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter "Master Bus"`
Expected: 10 tests pass

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/DSP/BusLimiter.swift Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "feat: add soft-knee brickwall limiter"
```

---

### Task 4: Full Chain Integration Test

**Files:**
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

- [ ] **Step 1: Write chain integration test**

Add to `MasterBusTests.swift`:

```swift
    @Test("Full chain: compressor + limiter produces bounded output")
    func fullChainBounded() {
        let chain = MasterBusChain()
        chain.effects = [BusCompressor(), BusLimiter()]
        chain.params = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 6, "comp_mix": 1.0,
            "lim_ceiling": -0.3
        ]
        // Hot signal
        var left: [Float] = Array(repeating: 0.95, count: 8192)
        var right: [Float] = Array(repeating: 0.95, count: 8192)
        chain.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)

        let peak = left.max() ?? 0
        let ceilingLinear = pow(Float(10), Float(-0.3) / 20)
        #expect(peak <= ceilingLinear + 0.05,
                "Chain output should be bounded by limiter ceiling")
        #expect(peak > 0.1, "Signal should not be silent")
        let hasNaN = left.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Chain should not produce NaN/Inf")
    }

    @Test("Chain bypass produces passthrough")
    func chainBypassPassthrough() {
        let chain = MasterBusChain()
        let comp = BusCompressor()
        comp.bypass = true
        let lim = BusLimiter()
        lim.bypass = true
        chain.effects = [comp, lim]
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        let origR = right
        chain.process(left: &left, right: &right, frameCount: 4, sampleRate: 44100)
        for i in 0..<4 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }
```

- [ ] **Step 2: Run tests**

Run: `swift test --filter "Master Bus"`
Expected: 12 tests pass

- [ ] **Step 3: Commit**

```
git add Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "test: add full chain integration tests for compressor + limiter"
```

---

### Task 5: Wire Chain into SequencerEngine + SequencerCallback

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`

- [ ] **Step 1: Add MasterBusChain to SequencerEngine**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, add a property alongside the existing `masterFX`:

```swift
// After: private var masterFX = FXState()
var masterBusChain = MasterBusChain()
```

In the `init()` or `start()` method, initialize the chain:

```swift
masterBusChain.effects = [BusCompressor(), BusLimiter()]
```

Pass `masterBusChain` to the `sequencerRender` call. Add a new parameter to the `sequencerRender` function signature:

```swift
masterBusChain: MasterBusChain,
```

- [ ] **Step 2: Replace softClip in SequencerCallback**

In `Sources/GroovyBox/Sequencer/SequencerCallback.swift`, in the `sequencerRender` function signature, add the `masterBusChain` parameter:

```swift
masterBusChain: MasterBusChain,
```

Replace the Pass 4 soft clip block (lines ~272-289):

```swift
// -- Pass 4: Master FX and soft clip --
FXProcessor.process(left: &masterL, right: &masterR, count: frameCount,
                    state: &masterFX, stepSamples: position.stepSamples)

var n = Int32(frameCount)
masterL.withUnsafeMutableBufferPointer { buf in
    vvtanhf(buf.baseAddress!, buf.baseAddress!, &n)
}
masterR.withUnsafeMutableBufferPointer { buf in
    vvtanhf(buf.baseAddress!, buf.baseAddress!, &n)
}
var ceiling: Float = Const.softClipCeiling
masterL.withUnsafeMutableBufferPointer { buf in
    vDSP_vsmul(buf.baseAddress!, 1, &ceiling, buf.baseAddress!, 1, vDSP_Length(frameCount))
}
masterR.withUnsafeMutableBufferPointer { buf in
    vDSP_vsmul(buf.baseAddress!, 1, &ceiling, buf.baseAddress!, 1, vDSP_Length(frameCount))
}
```

With:

```swift
// -- Pass 4: Master FX + dynamics --
FXProcessor.process(left: &masterL, right: &masterR, count: frameCount,
                    state: &masterFX, stepSamples: position.stepSamples)

masterBusChain.process(left: &masterL, right: &masterR,
                       frameCount: frameCount, sampleRate: Const.sampleRate)
```

- [ ] **Step 3: Add a method to SequencerEngine for UI param updates**

```swift
func setDynamicsParams(_ params: [String: Double]) {
    masterBusChain.params = params
}
```

- [ ] **Step 4: Build and run full test suite**

Run: `swift test`
Expected: All tests pass (including existing pipeline tests -- the limiter's default ceiling of -0.3 dB ≈ 0.966 linear provides equivalent protection to the old softClip ceiling of 0.98)

- [ ] **Step 5: Commit**

```
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift Sources/GroovyBox/Sequencer/SequencerCallback.swift
git commit -m "feat: wire MasterBusChain into audio pipeline, replace softClip"
```

---

### Task 6: DynamicsPanel UI

**Files:**
- Create: `Sources/GroovyBox/Views/DynamicsPanel.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Create DynamicsPanel view**

```swift
// Sources/GroovyBox/Views/DynamicsPanel.swift
import SwiftUI

struct DynamicsPanel: View {
    @State var threshold: Double = -12
    @State var ratio: Double = 4
    @State var attack: Double = 3
    @State var release: Double = 0
    @State var makeup: Double = 0
    @State var mix: Double = 1.0
    @State var ceiling: Double = -0.3
    @State var bypassed: Bool = false

    let onChanged: ([String: Double]) -> Void

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text("DYNAMICS")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(GroovyTheme.overlay0)
                Spacer()
                Button {
                    bypassed.toggle()
                    pushParams()
                } label: {
                    Text(bypassed ? "OFF" : "ON")
                        .font(GroovyTheme.mono(10, weight: .bold))
                        .foregroundStyle(bypassed ? GroovyTheme.overlay0 : GroovyTheme.accent)
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 16) {
                KnobView(label: "THRESH", value: $threshold,
                         range: -40...0, format: "%.0f dB")
                    .onChange(of: threshold) { pushParams() }
                KnobView(label: "RATIO", value: $ratio,
                         range: 1...20, format: "%.1f:1")
                    .onChange(of: ratio) { pushParams() }
                KnobView(label: "ATTACK", value: $attack,
                         range: 0.1...30, format: "%.1f ms")
                    .onChange(of: attack) { pushParams() }
                KnobView(label: "RELEASE", value: $release,
                         range: 0...1200,
                         format: release < 1 ? "AUTO" : "%.0f ms")
                    .onChange(of: release) { pushParams() }
            }

            HStack(spacing: 16) {
                KnobView(label: "MAKEUP", value: $makeup,
                         range: 0...20, format: "%.1f dB")
                    .onChange(of: makeup) { pushParams() }
                KnobView(label: "MIX", value: $mix,
                         range: 0...1, format: "%.0f%%",
                         displayTransform: { $0 * 100 })
                    .onChange(of: mix) { pushParams() }
                KnobView(label: "CEILING", value: $ceiling,
                         range: -3...0, format: "%.1f dB")
                    .onChange(of: ceiling) { pushParams() }
            }
        }
    }

    private func pushParams() {
        onChanged([
            "comp_threshold": threshold,
            "comp_ratio": ratio,
            "comp_attack": attack,
            "comp_release": release,
            "comp_makeup": makeup,
            "comp_mix": mix,
            "lim_ceiling": ceiling,
            "comp_bypass": bypassed ? 1 : 0
        ])
    }
}
```

- [ ] **Step 2: Wire DynamicsPanel into FXPanel master section**

In `Sources/GroovyBox/Views/FXPanel.swift`, in the master FX section (where `showMaster` is true), add the `DynamicsPanel` below the existing master FX knobs. Pass the engine's `setDynamicsParams` as the callback.

The exact integration depends on how `FXPanel` is structured, but the pattern is:

```swift
DynamicsPanel { params in
    // Route to engine
    engine.setDynamicsParams(params)
}
```

Also handle the bypass flag in `setDynamicsParams`:

```swift
func setDynamicsParams(_ params: [String: Double]) {
    masterBusChain.params = params
    let bypassed = (params["comp_bypass"] ?? 0) > 0.5
    for effect in masterBusChain.effects {
        effect.bypass = bypassed
    }
}
```

- [ ] **Step 3: Build and verify UI renders**

Run: `swift build`
Expected: Build succeeds. Launch the app and verify the DYNAMICS section appears in the master FX area with 7 knobs and a bypass toggle.

- [ ] **Step 4: Commit**

```
git add Sources/GroovyBox/Views/DynamicsPanel.swift Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/ContentView.swift
git commit -m "feat: add DynamicsPanel UI for master bus compressor and limiter"
```

---

### Task 7: Update Documentation

**Files:**
- Modify: `TODO.md`
- Modify: `README.md`

- [ ] **Step 1: Update TODO.md**

Add under v0.6:
```markdown
- [x] Master bus rework -- SSL-style compressor with NY parallel mix + soft-knee limiter
```

- [ ] **Step 2: Update README.md**

In the features list, add:
```markdown
- **Master bus dynamics** -- SSL-style compressor with parallel compression (NY mix) and brickwall limiter
```

In the architecture section under "Block-Based Audio Pipeline", update Pass 4 description to mention the dynamics chain.

- [ ] **Step 3: Commit**

```
git add TODO.md README.md
git commit -m "docs: update TODO and README for master bus dynamics"
```
