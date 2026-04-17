# vDSP Block-Based Audio Pipeline -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Restructure the audio callback from a per-frame scalar loop into a multi-pass block pipeline using Apple's Accelerate/vDSP framework for vectorized DSP.

**Architecture:** The `sequencerRender()` function becomes a 4-pass pipeline: (1) step boundary scanning and voice triggering, (2) vDSP voice rendering into per-track buffers, (3) block-based per-track FX, (4) master FX + vDSP soft clip. All scratch buffers are pre-allocated. A new `VDSPBiquad` class wraps `vDSP_biquad` for block filter processing. The existing `BiquadFilter` struct is kept for off-thread synth engine use.

**Tech Stack:** Swift 6, Accelerate framework (vDSP, vForce), Swift Testing

**Spec:** `docs/2026-04-11-vdsp-block-pipeline-design.md`

---

## File Structure

| File | Responsibility |
|------|---------------|
| `Sources/GroovyBox/DSP/DSPSaturation.swift` | Modify: replace scalar loops with vDSP/vForce calls |
| `Sources/GroovyBox/DSP/DSPUtils.swift` | Modify: replace scalar loops with vDSP calls |
| `Sources/GroovyBox/DSP/DSPFilters.swift` | Modify: add `VDSPBiquad` class |
| `Sources/GroovyBox/Sequencer/SequencerPattern.swift` | Modify: add `triggerFrame` to `Voice` |
| `Sources/GroovyBox/Sequencer/FXState.swift` | Modify: rewrite `FXProcessor` for block-based processing |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Modify: allocate scratch buffers |
| `Sources/GroovyBox/Sequencer/SequencerCallback.swift` | Rewrite: 4-pass block pipeline |
| `Tests/GroovyBoxTests/DSPTests.swift` | Modify: add vDSP comparison tests |
| `Tests/GroovyBoxTests/FXTests.swift` | Modify: adapt to block-based FX API |
| `Tests/GroovyBoxTests/PipelineTests.swift` | Create: integration tests for the block pipeline |

---

### Task 1: vDSP Saturation Functions

Replace scalar loops in `DSPSaturation.swift` with Accelerate calls. Keep function signatures identical so all existing callers (synth engines) work unchanged.

**Files:**
- Modify: `Sources/GroovyBox/DSP/DSPSaturation.swift`
- Modify: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Write A/B comparison tests for softClip**

Add to `Tests/GroovyBoxTests/DSPTests.swift`:

```swift
@Test("vDSP softClip matches scalar reference")
func softClipAB() {
    // Generate test signal: sine sweep with values exceeding [-1, 1]
    var signal: [Float] = (0..<4096).map { sin(Float($0) * 0.05) * 2.0 }
    var reference = signal

    // Scalar reference implementation
    for i in 0..<reference.count {
        reference[i] = tanh(reference[i]) * 0.98
    }

    softClip(&signal, ceiling: 0.98)

    for i in 0..<signal.count {
        #expect(abs(signal[i] - reference[i]) < 1e-5,
                "softClip mismatch at \(i): \(signal[i]) vs \(reference[i])")
    }
}
```

- [ ] **Step 2: Write A/B comparison tests for asymmetricSaturation**

Add to `Tests/GroovyBoxTests/DSPTests.swift`:

```swift
@Test("vDSP asymmetricSaturation matches scalar reference")
func asymmetricSaturationAB() {
    var signal: [Float] = (0..<4096).map { sin(Float($0) * 0.03) * 3.0 }
    var reference = signal
    let drive: Float = 3.0
    let asymmetry: Float = 0.4

    // Scalar reference
    let d = max(drive, 0.01)
    let denom = tanh(d) + 0.0001
    for i in 0..<reference.count {
        if reference[i] >= 0 {
            reference[i] = tanh(reference[i] * d * (1 + asymmetry)) / denom
        } else {
            reference[i] = tanh(reference[i] * d * (1 - asymmetry)) / denom
        }
    }

    asymmetricSaturation(&signal, drive: drive, asymmetry: asymmetry)

    for i in 0..<signal.count {
        #expect(abs(signal[i] - reference[i]) < 1e-5,
                "asymmetricSaturation mismatch at \(i): \(signal[i]) vs \(reference[i])")
    }
}
```

- [ ] **Step 3: Write A/B comparison test for waveFold**

Add to `Tests/GroovyBoxTests/DSPTests.swift`:

```swift
@Test("vDSP waveFold matches scalar reference")
func waveFoldAB() {
    var signal: [Float] = (0..<4096).map { sin(Float($0) * 0.02) * 2.5 }
    var reference = signal
    let drive: Float = 2.0

    // Scalar reference
    for i in 0..<reference.count {
        var s = min(max(reference[i] * drive, -2), 2)
        if abs(s) > 1 {
            s = s > 0 ? 2 - s : -2 - s
        }
        reference[i] = s
    }

    waveFold(&signal, drive: drive)

    for i in 0..<signal.count {
        #expect(abs(signal[i] - reference[i]) < 1e-5,
                "waveFold mismatch at \(i): \(signal[i]) vs \(reference[i])")
    }
}
```

- [ ] **Step 4: Run tests to verify they pass with current scalar code**

Run: `swift test --filter DSPTests 2>&1 | tail -20`
Expected: All tests pass (the "reference" and the function produce identical output since both are currently scalar).

- [ ] **Step 5: Replace softClip with vDSP**

Replace the contents of `Sources/GroovyBox/DSP/DSPSaturation.swift`:

```swift
import Foundation
import Accelerate

func asymmetricSaturation(_ signal: inout [Float], drive: Float, asymmetry: Float) {
    let d = max(drive, 0.01)
    let denom = tanh(d) + 0.0001

    // Split into positive and negative indices, apply different drive amounts
    let count = signal.count
    var scaled = [Float](repeating: 0, count: count)

    for i in 0..<count {
        if signal[i] >= 0 {
            scaled[i] = signal[i] * d * (1 + asymmetry)
        } else {
            scaled[i] = signal[i] * d * (1 - asymmetry)
        }
    }

    // Vectorized tanh
    var n = Int32(count)
    vvtanhf(&signal, &scaled, &n)

    // Divide by denom
    var denomVal = denom
    vDSP_vsdiv(signal, 1, &denomVal, &signal, 1, vDSP_Length(count))
}

func waveFold(_ signal: inout [Float], drive: Float) {
    // Scale by drive
    var driveVal = drive
    vDSP_vsmul(signal, 1, &driveVal, &signal, 1, vDSP_Length(signal.count))

    // Clip to [-2, 2]
    var lo: Float = -2
    var hi: Float = 2
    vDSP_vclip(signal, 1, &lo, &hi, &signal, 1, vDSP_Length(signal.count))

    // Fold: if abs(s) > 1, s = sign(s) * (2 - abs(s))
    for i in 0..<signal.count {
        let s = signal[i]
        if abs(s) > 1 {
            signal[i] = s > 0 ? 2 - s : -2 - s
        }
    }
}

func softClip(_ signal: inout [Float], ceiling: Float = 0.98) {
    var n = Int32(signal.count)
    vvtanhf(&signal, signal, &n)
    var ceil = ceiling
    vDSP_vsmul(signal, 1, &ceil, &signal, 1, vDSP_Length(signal.count))
}
```

- [ ] **Step 6: Run tests to verify A/B matches**

Run: `swift test --filter DSPTests 2>&1 | tail -20`
Expected: All tests pass. The vDSP implementations produce output within 1e-5 of the scalar references.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/DSP/DSPSaturation.swift Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: replace scalar saturation loops with vDSP/vForce"
```

---

### Task 2: vDSP Utility Functions

Replace scalar loops in `DSPUtils.swift` with Accelerate calls.

**Files:**
- Modify: `Sources/GroovyBox/DSP/DSPUtils.swift`
- Modify: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Write A/B test for normalize**

Add to `Tests/GroovyBoxTests/DSPTests.swift`:

```swift
@Test("vDSP normalize matches scalar reference")
func normalizeAB() {
    var signal: [Float] = [0, 0.5, -2.0, 1.0, 0.3, -0.8]
    var reference = signal

    // Scalar reference
    let peak = reference.map { abs($0) }.max() ?? 0
    if peak > 0.0001 {
        for i in 0..<reference.count { reference[i] /= peak }
    }

    normalize(&signal)

    for i in 0..<signal.count {
        #expect(abs(signal[i] - reference[i]) < 1e-5)
    }
}

@Test("vDSP addInPlace matches scalar reference")
func addInPlaceAB() {
    var target: [Float] = [1, 2, 3, 4, 5, 6, 7, 8]
    let source: [Float] = [10, 20, 30]
    var reference = target

    // Scalar reference
    for i in 2..<min(reference.count, 2 + source.count) {
        reference[i] += source[i - 2] * 0.5
    }

    addInPlace(&target, source, level: 0.5, offset: 2)

    for i in 0..<target.count {
        #expect(abs(target[i] - reference[i]) < 1e-5)
    }
}
```

- [ ] **Step 2: Run tests to verify they pass with current code**

Run: `swift test --filter DSPTests 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 3: Replace with vDSP implementations**

Replace the contents of `Sources/GroovyBox/DSP/DSPUtils.swift`:

```swift
import Foundation
import Accelerate

func normalize(_ signal: inout [Float]) {
    var peak: Float = 0
    vDSP_maxmgv(signal, 1, &peak, vDSP_Length(signal.count))
    guard peak > 0.0001 else { return }
    var divisor = peak
    vDSP_vsdiv(signal, 1, &divisor, &signal, 1, vDSP_Length(signal.count))
}

func mixArrays(_ a: [Float], _ b: [Float], level: Float) -> [Float] {
    let maxLen = max(a.count, b.count)
    var result = [Float](repeating: 0, count: maxLen)

    // Copy a into result
    if !a.isEmpty {
        cblas_scopy(Int32(a.count), a, 1, &result, 1)
    }

    // Add b * level
    if !b.isEmpty {
        var lvl = level
        vDSP_vsma(b, 1, &lvl, result, 1, &result, 1, vDSP_Length(min(a.count, b.count)))
        // If b is longer than a, add the tail
        if b.count > a.count {
            for i in a.count..<b.count { result[i] = b[i] * level }
        }
    }

    return result
}

func addInPlace(_ target: inout [Float], _ source: [Float], level: Float = 1.0, offset: Int = 0) {
    let end = min(target.count, offset + source.count)
    let count = end - offset
    guard count > 0 else { return }
    var lvl = level
    target.withUnsafeMutableBufferPointer { tBuf in
        source.withUnsafeBufferPointer { sBuf in
            vDSP_vsma(sBuf.baseAddress!, 1, &lvl,
                      tBuf.baseAddress! + offset, 1,
                      tBuf.baseAddress! + offset, 1,
                      vDSP_Length(count))
        }
    }
}

func ramp(from: Float, to: Float, count: Int) -> [Float] {
    guard count > 1 else { return [from] }
    var result = [Float](repeating: 0, count: count)
    var start = from
    var end = to
    vDSP_vgen(&start, &end, &result, 1, vDSP_Length(count))
    return result
}
```

- [ ] **Step 4: Run tests to verify A/B matches**

Run: `swift test --filter DSPTests 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/DSP/DSPUtils.swift Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: replace scalar DSP utility loops with vDSP"
```

---

### Task 3: VDSPBiquad Class

Add a `VDSPBiquad` class that wraps `vDSP_biquad` for block-based filter processing on the audio thread. Keep the existing `BiquadFilter` struct unchanged for off-thread synth engine use.

**Files:**
- Modify: `Sources/GroovyBox/DSP/DSPFilters.swift`
- Modify: `Tests/GroovyBoxTests/DSPTests.swift`

- [ ] **Step 1: Write test comparing VDSPBiquad to BiquadFilter**

Add to `Tests/GroovyBoxTests/DSPTests.swift`:

```swift
@Test("VDSPBiquad lowpass matches BiquadFilter")
func vdspBiquadLowpass() {
    let sr: Float = 44100
    let cutoff: Float = 1000
    let q: Float = 0.707

    // Generate impulse
    var input = [Float](repeating: 0, count: 1024)
    input[0] = 1.0

    // Scalar reference
    var scalar = BiquadFilter.lowpass(cutoff: cutoff, sampleRate: sr, q: q)
    let reference = scalar.process(input)

    // vDSP version
    let vdsp = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sr, q: q)
    var output = [Float](repeating: 0, count: 1024)
    vdsp.process(input, &output, count: 1024)

    for i in 0..<1024 {
        #expect(abs(output[i] - reference[i]) < 1e-4,
                "VDSPBiquad mismatch at \(i): \(output[i]) vs \(reference[i])")
    }
}

@Test("VDSPBiquad highpass matches BiquadFilter")
func vdspBiquadHighpass() {
    let sr: Float = 44100
    let cutoff: Float = 500
    let q: Float = 2.0

    var input: [Float] = (0..<1024).map { sin(Float($0) * 0.1) }

    var scalar = BiquadFilter.highpass(cutoff: cutoff, sampleRate: sr, q: q)
    let reference = scalar.process(input)

    let vdsp = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sr, q: q)
    var output = [Float](repeating: 0, count: 1024)
    vdsp.process(input, &output, count: 1024)

    for i in 0..<1024 {
        #expect(abs(output[i] - reference[i]) < 1e-4,
                "VDSPBiquad HP mismatch at \(i): \(output[i]) vs \(reference[i])")
    }
}

@Test("VDSPBiquad preserves state across calls")
func vdspBiquadStateful() {
    let sr: Float = 44100
    let vdsp = VDSPBiquad.lowpass(cutoff: 1000, sampleRate: sr, q: 0.707)

    // Process two consecutive blocks
    let block1: [Float] = (0..<512).map { sin(Float($0) * 0.1) }
    let block2: [Float] = (512..<1024).map { sin(Float($0) * 0.1) }
    var out1 = [Float](repeating: 0, count: 512)
    var out2 = [Float](repeating: 0, count: 512)
    vdsp.process(block1, &out1, count: 512)
    vdsp.process(block2, &out2, count: 512)

    // Process full block in one call
    let vdsp2 = VDSPBiquad.lowpass(cutoff: 1000, sampleRate: sr, q: 0.707)
    let full: [Float] = (0..<1024).map { sin(Float($0) * 0.1) }
    var outFull = [Float](repeating: 0, count: 1024)
    vdsp2.process(full, &outFull, count: 1024)

    // Compare: split processing should equal full processing
    for i in 0..<512 {
        #expect(abs(out1[i] - outFull[i]) < 1e-5, "Block 1 mismatch at \(i)")
    }
    for i in 0..<512 {
        #expect(abs(out2[i] - outFull[i + 512]) < 1e-5, "Block 2 mismatch at \(i)")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter DSPTests 2>&1 | tail -20`
Expected: FAIL -- `VDSPBiquad` type not found.

- [ ] **Step 3: Implement VDSPBiquad**

Add to the end of `Sources/GroovyBox/DSP/DSPFilters.swift`:

```swift
import Accelerate

final class VDSPBiquad: @unchecked Sendable {
    private var setup: vDSP.Biquad<Float>

    private init(coefficients: [Double]) {
        // vDSP.Biquad expects [b0, b1, b2, a1, a2]
        // Our BiquadFilter stores coefficients with a0 already divided out
        // and with positive a1, a2. vDSP expects negated a1, a2.
        self.setup = vDSP.Biquad(
            coefficients: coefficients.map { Float($0) },
            channelCount: 1,
            sectionCount: 1,
            ofType: Float.self
        )!
    }

    static func lowpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> VDSPBiquad {
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = Double(1 + alpha)
        let b0 = Double((1 - cosw0) / 2) / a0
        let b1 = Double(1 - cosw0) / a0
        let b2 = Double((1 - cosw0) / 2) / a0
        let a1 = Double(-2 * cosw0) / a0
        let a2 = Double(1 - alpha) / a0
        return VDSPBiquad(coefficients: [b0, b1, b2, a1, a2])
    }

    static func highpass(cutoff: Float, sampleRate: Float, q: Float = 0.707) -> VDSPBiquad {
        let w0 = 2 * Float.pi * min(cutoff, sampleRate * 0.49) / sampleRate
        let alpha = sin(w0) / (2 * q)
        let cosw0 = cos(w0)
        let a0 = Double(1 + alpha)
        let b0 = Double((1 + cosw0) / 2) / a0
        let b1 = Double(-(1 + cosw0)) / a0
        let b2 = Double((1 + cosw0) / 2) / a0
        let a1 = Double(-2 * cosw0) / a0
        let a2 = Double(1 - alpha) / a0
        return VDSPBiquad(coefficients: [b0, b1, b2, a1, a2])
    }

    static func bandpass(center: Float, bandwidth: Float, sampleRate: Float) -> VDSPBiquad {
        let w0 = 2 * Float.pi * min(center, sampleRate * 0.49) / sampleRate
        let bw = max(bandwidth, 10)
        let q = center / bw
        let alpha = sin(w0) / (2 * max(q, 0.1))
        let a0 = Double(1 + alpha)
        let b0 = Double(alpha) / a0
        let b1 = 0.0
        let b2 = Double(-alpha) / a0
        let a1 = Double(-2 * cos(w0)) / a0
        let a2 = Double(1 - alpha) / a0
        return VDSPBiquad(coefficients: [b0, b1, b2, a1, a2])
    }

    func process(_ input: [Float], _ output: inout [Float], count: Int) {
        let result = setup.apply(input: Array(input.prefix(count)))
        for i in 0..<min(count, result.count) {
            output[i] = result[i]
        }
    }

    func processInPlace(_ buffer: inout [Float], count: Int) {
        let result = setup.apply(input: Array(buffer.prefix(count)))
        for i in 0..<min(count, result.count) {
            buffer[i] = result[i]
        }
    }
}
```

Note: `vDSP.Biquad` is the modern Swift overlay for `vDSP_biquad`. It manages the setup pointer and delay elements internally. The `apply(input:)` method preserves state across calls automatically.

- [ ] **Step 4: Add `import Accelerate` to DSPFilters.swift if not already present**

The `import Accelerate` needs to be at the top of the file. Add it after `import Foundation`.

- [ ] **Step 5: Run tests to verify they pass**

Run: `swift test --filter DSPTests 2>&1 | tail -20`
Expected: PASS. If the coefficient sign convention differs, adjust the `a1`/`a2` signs in the factory methods (try negating them).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/DSP/DSPFilters.swift Tests/GroovyBoxTests/DSPTests.swift
git commit -m "feat: add VDSPBiquad class for block-based audio-thread filtering"
```

---

### Task 4: Voice Struct + triggerFrame

Add `triggerFrame` field to `Voice` and update `VoicePool.activate()`.

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift`

- [ ] **Step 1: Add triggerFrame to Voice**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, update the `Voice` struct:

```swift
struct Voice {
    var trackIndex: Int = 0
    var sample: [Float] = []
    var position: Int = 0
    var velocity: Float = 0
    var gain: Float = 0
    var pan: Float = 0
    var isActive: Bool = false
    var isFadingOut: Bool = false
    var fadeRemaining: Int = 0
    var triggerFrame: Int = 0
}
```

- [ ] **Step 2: Update VoicePool.activate to accept triggerFrame**

In the same file, update the `activate` method:

```swift
mutating func activate(trackIndex: Int, sample: [Float], velocity: Float, gain: Float, pan: Float = 0, triggerFrame: Int = 0) -> Int? {
    guard let idx = voices.firstIndex(where: { !$0.isActive }) else { return nil }
    voices[idx].trackIndex = trackIndex
    voices[idx].sample = sample
    voices[idx].position = 0
    voices[idx].velocity = velocity
    voices[idx].gain = gain
    voices[idx].pan = pan
    voices[idx].isActive = true
    voices[idx].isFadingOut = false
    voices[idx].fadeRemaining = 0
    voices[idx].triggerFrame = triggerFrame
    return idx
}
```

- [ ] **Step 3: Run all tests to verify nothing breaks**

Run: `swift test 2>&1 | tail -20`
Expected: PASS (default value of 0 means no callers need updating yet).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerPattern.swift
git commit -m "feat: add triggerFrame field to Voice for block-based rendering"
```

---

### Task 5: Block-Based FX Processor

Rewrite `FXProcessor` to operate on `[Float]` buffers instead of individual sample pairs. Update `FXState` to use `VDSPBiquad` for the filter.

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/FXState.swift`
- Modify: `Tests/GroovyBoxTests/FXTests.swift`

- [ ] **Step 1: Write block-based FX tests**

Replace `Tests/GroovyBoxTests/FXTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("FX Tests")
struct FXTests {

    @Test("Block filter processes signal differently from bypass")
    func filterEffect() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 500
        state.filterRes = 4.0
        state.filterType = 0  // lowpass
        state.recalculateFilter(sampleRate: 44100)

        // Impulse signal
        var bufL = [Float](repeating: 0, count: 1024)
        var bufR = [Float](repeating: 0, count: 1024)
        bufL[0] = 1.0
        bufR[0] = 1.0

        FXProcessor.applyFilter(left: &bufL, right: &bufR, count: 1024, state: &state)

        // Filtered impulse should spread energy across samples
        let energy = bufL.reduce(0) { $0 + abs($1) }
        #expect(energy > 0.01, "Filter should produce output")
        // Not all energy should be in sample 0
        #expect(abs(bufL[0]) < 0.99, "Filter should spread the impulse")
    }

    @Test("Block bit crusher reduces sample variation")
    func crushReduces() {
        var state = FXState()
        state.crushOn = true
        state.crushRate = 20
        state.crushBits = 4

        var bufL: [Float] = (0..<1024).map { sin(Float($0) * 0.1) }
        var bufR = bufL

        FXProcessor.applyCrush(left: &bufL, right: &bufR, count: 1024, state: &state)

        var uniqueValues = Set<Int>()
        for v in bufL { uniqueValues.insert(Int(v * 1000)) }
        #expect(uniqueValues.count < 100, "Crushed signal should have fewer unique values")
    }

    @Test("Block stutter captures and repeats")
    func stutterRepeat() {
        var state = FXState()
        state.stutterOn = true
        state.stutterLen = 4
        let stepSamples = 256

        // First call: capture phase -- fill with known signal
        var capL: [Float] = (0..<1024).map { sin(Float($0) * 0.01) }
        var capR = capL
        FXProcessor.applyStutter(left: &capL, right: &capR, count: 1024,
                                  state: &state, stepSamples: stepSamples)

        // Second call: playback phase -- input is silence but output should be captured signal
        var silL = [Float](repeating: 0, count: 1024)
        var silR = [Float](repeating: 0, count: 1024)
        FXProcessor.applyStutter(left: &silL, right: &silR, count: 1024,
                                  state: &state, stepSamples: stepSamples)

        let energy = silL.reduce(0) { $0 + abs($1) }
        #expect(energy > 0.1, "Stutter playback should produce non-silent output")
    }

    @Test("Block FX chain bypass passes signal unchanged")
    func fxChainBypass() {
        var state = FXState()
        // All FX off
        var bufL: [Float] = (0..<1024).map { sin(Float($0) * 0.05) * 0.5 }
        var bufR = bufL
        let original = bufL

        FXProcessor.process(left: &bufL, right: &bufR, count: 1024,
                            state: &state, stepSamples: 1000)

        for i in 0..<1024 {
            #expect(abs(bufL[i] - original[i]) < 1e-6, "Bypass should not alter signal")
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter FXTests 2>&1 | tail -20`
Expected: FAIL -- method signatures don't match.

- [ ] **Step 3: Rewrite FXState and FXProcessor for block processing**

Replace `Sources/GroovyBox/Sequencer/FXState.swift`:

```swift
import Foundation
import Accelerate

struct FXState {
    // Filter
    var filterOn: Bool = false
    var filterType: Int = 0       // 0=LP, 1=HP, 2=BP
    var filterFreq: Float = 1000
    var filterRes: Float = 2.0
    var filterL: VDSPBiquad? = nil
    var filterR: VDSPBiquad? = nil

    // Bit crusher
    var crushOn: Bool = false
    var crushRate: Int = 1
    var crushBits: Int = 16
    var crushHoldL: Float = 0
    var crushHoldR: Float = 0
    var crushCounter: Int = 0

    // Stutter
    var stutterOn: Bool = false
    var stutterLen: Int = 4
    var stutterBufferL: [Float] = []
    var stutterBufferR: [Float] = []
    var stutterPos: Int = 0
    var stutterCaptured: Bool = false

    mutating func recalculateFilter(sampleRate: Float) {
        switch filterType {
        case 1:
            filterL = VDSPBiquad.highpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            filterR = VDSPBiquad.highpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
        case 2:
            filterL = VDSPBiquad.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
            filterR = VDSPBiquad.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
        default:
            filterL = VDSPBiquad.lowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            filterR = VDSPBiquad.lowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
        }
    }
}

enum FXProcessor {

    static func applyFilter(left: inout [Float], right: inout [Float], count: Int, state: inout FXState) {
        guard state.filterOn else { return }
        if state.filterL == nil {
            state.recalculateFilter(sampleRate: Float(Const.sampleRate))
        }
        state.filterL?.processInPlace(&left, count: count)
        state.filterR?.processInPlace(&right, count: count)
    }

    static func applyCrush(left: inout [Float], right: inout [Float], count: Int, state: inout FXState) {
        guard state.crushOn else { return }

        let levels = Float(1 << state.crushBits)
        for i in 0..<count {
            state.crushCounter += 1
            if state.crushCounter >= state.crushRate {
                state.crushCounter = 0
                state.crushHoldL = left[i]
                state.crushHoldR = right[i]
            }

            left[i] = (state.crushHoldL * levels).rounded() / levels
            right[i] = (state.crushHoldR * levels).rounded() / levels
        }
    }

    static func applyStutter(left: inout [Float], right: inout [Float], count: Int,
                              state: inout FXState, stepSamples: Int) {
        guard state.stutterOn else { return }

        let stutterSamples = stepSamples * state.stutterLen

        for i in 0..<count {
            if !state.stutterCaptured {
                if state.stutterBufferL.count < stutterSamples {
                    state.stutterBufferL.append(left[i])
                    state.stutterBufferR.append(right[i])
                    continue
                } else {
                    state.stutterCaptured = true
                    state.stutterPos = 0
                }
            }

            guard !state.stutterBufferL.isEmpty else { continue }
            let idx = state.stutterPos % state.stutterBufferL.count
            left[i] = state.stutterBufferL[idx]
            right[i] = state.stutterBufferR[idx]
            state.stutterPos += 1
        }
    }

    static func process(left: inout [Float], right: inout [Float], count: Int,
                         state: inout FXState, stepSamples: Int) {
        applyFilter(left: &left, right: &right, count: count, state: &state)
        applyCrush(left: &left, right: &right, count: count, state: &state)
        applyStutter(left: &left, right: &right, count: count, state: &state, stepSamples: stepSamples)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter FXTests 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/FXState.swift Tests/GroovyBoxTests/FXTests.swift
git commit -m "feat: rewrite FXProcessor for block-based buffer processing with VDSPBiquad"
```

---

### Task 6: Scratch Buffers in SequencerEngine

Add pre-allocated scratch buffers for the block pipeline.

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

- [ ] **Step 1: Add scratch buffer declarations**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, add after the `trackBufR` declaration (line 18):

```swift
private var tempBuf = [Float](repeating: 0, count: 1024)
private var panBufL = [Float](repeating: 0, count: 1024)
private var panBufR = [Float](repeating: 0, count: 1024)
private var masterL = [Float](repeating: 0, count: 1024)
private var masterR = [Float](repeating: 0, count: 1024)
private var fadeRamp: [Float] = {
    let count = VoicePool.fadeSamples
    return (0..<count).map { Float(count - $0) / Float(count) }
}()
```

- [ ] **Step 2: Pass scratch buffers in the sourceNode closure**

Update the `sequencerRender` call in `start()` to pass the new buffers. This will be done in Task 7 when we rewrite the callback, so for now just ensure the buffers exist and compile.

- [ ] **Step 3: Run all tests**

Run: `swift test 2>&1 | tail -20`
Expected: PASS

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: pre-allocate scratch buffers for block-based pipeline"
```

---

### Task 7: Rewrite SequencerCallback as Block Pipeline

This is the core task. Rewrite `sequencerRender()` from a per-frame loop into the 4-pass block pipeline. Update `SequencerEngine.start()` to pass the new buffers.

**Files:**
- Rewrite: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Create: `Tests/GroovyBoxTests/PipelineTests.swift`

- [ ] **Step 1: Write pipeline integration tests**

Create `Tests/GroovyBoxTests/PipelineTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Pipeline Tests")
struct PipelineTests {

    /// Helper: create a minimal pattern with one active step on kick
    private func makeTestPattern() -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true  // kick on step 0
        pattern.tracks[0].gain = 1.0
        pattern.tracks[0].velocities[0] = 1.0
        return pattern
    }

    /// Helper: create a fake AudioBufferList with two channels
    private func withStereoBuffers(frameCount: Int, _ body: (UnsafeMutablePointer<AudioBufferList>, UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Void) {
        let leftBuf = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        let rightBuf = UnsafeMutablePointer<Float>.allocate(capacity: frameCount)
        leftBuf.initialize(repeating: 0, count: frameCount)
        rightBuf.initialize(repeating: 0, count: frameCount)
        defer {
            leftBuf.deallocate()
            rightBuf.deallocate()
        }

        let byteSize = UInt32(frameCount * MemoryLayout<Float>.size)
        var leftAB = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize,
                                  mData: UnsafeMutableRawPointer(leftBuf))
        var rightAB = AudioBuffer(mNumberChannels: 1, mDataByteSize: byteSize,
                                   mData: UnsafeMutableRawPointer(rightBuf))

        withUnsafeMutablePointer(to: &leftAB) { leftPtr in
            withUnsafeMutablePointer(to: &rightAB) { rightPtr in
                var abl = AudioBufferList(mNumberBuffers: 2,
                    mBuffers: leftAB)
                withUnsafeMutablePointer(to: &abl) { ablPtr in
                    // Set second buffer
                    let bufs = UnsafeMutableAudioBufferListPointer(ablPtr)
                    bufs[0] = leftAB
                    bufs[1] = rightAB
                    body(ablPtr, leftBuf, rightBuf)
                }
            }
        }
    }

    @Test("Pipeline produces non-silent output for active pattern")
    func nonSilentOutput() {
        var pattern = makeTestPattern()
        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples  // force step boundary
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let trackCount = Const.tracks.count
        var trackBufL = (0..<trackCount).map { _ in [Float](repeating: 0, count: 1024) }
        var trackBufR = (0..<trackCount).map { _ in [Float](repeating: 0, count: 1024) }
        var tempBuf = [Float](repeating: 0, count: 1024)
        var panBufL = [Float](repeating: 0, count: 1024)
        var panBufR = [Float](repeating: 0, count: 1024)
        var masterBufL = [Float](repeating: 0, count: 1024)
        var masterBufR = [Float](repeating: 0, count: 1024)
        let fadeSamples = VoicePool.fadeSamples
        var fadeRamp = (0..<fadeSamples).map { Float(fadeSamples - $0) / Float(fadeSamples) }

        // Create a fake sample cache with a click sample for kick
        let cache = SampleCache()
        let kickEngine = PitchSweepDrum()
        let params = kickEngine.defaultParams
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": params])

        let frameCount = 1024

        withStereoBuffers(frameCount: frameCount) { ablPtr, leftPtr, rightPtr in
            sequencerRender(
                buffer: ablPtr,
                frameCount: frameCount,
                position: &position,
                pattern: &pattern,
                pendingPattern: pattern,
                needsSwap: &needsSwap,
                voicePool: &voicePool,
                sampleCache: cache,
                currentStep: &currentStep,
                trackFX: &trackFX,
                masterFX: &masterFX,
                trackBufL: &trackBufL,
                trackBufR: &trackBufR,
                tempBuf: &tempBuf,
                panBufL: &panBufL,
                panBufR: &panBufR,
                masterL: &masterBufL,
                masterR: &masterBufR,
                fadeRamp: fadeRamp
            )

            // Check output is non-silent
            var peak: Float = 0
            for i in 0..<frameCount {
                peak = max(peak, abs(leftPtr[i]))
            }
            #expect(peak > 0.001, "Pipeline should produce non-silent output, got peak \(peak)")
        }
    }

    @Test("Pipeline output is bounded to [-1, 1]")
    func outputBounded() {
        var pattern = makeTestPattern()
        // Set high gain to test soft clipping
        pattern.tracks[0].gain = 5.0
        var position = SequencerPosition()
        position.reset(bpm: 120)
        position.step = -1
        position.sampleInStep = position.stepSamples
        var voicePool = VoicePool()
        var needsSwap = false
        var currentStep = -1
        var trackFX = (0..<Const.tracks.count).map { _ in FXState() }
        var masterFX = FXState()
        let trackCount = Const.tracks.count
        var trackBufL = (0..<trackCount).map { _ in [Float](repeating: 0, count: 1024) }
        var trackBufR = (0..<trackCount).map { _ in [Float](repeating: 0, count: 1024) }
        var tempBuf = [Float](repeating: 0, count: 1024)
        var panBufL = [Float](repeating: 0, count: 1024)
        var panBufR = [Float](repeating: 0, count: 1024)
        var masterBufL = [Float](repeating: 0, count: 1024)
        var masterBufR = [Float](repeating: 0, count: 1024)
        let fadeSamples = VoicePool.fadeSamples
        var fadeRamp = (0..<fadeSamples).map { Float(fadeSamples - $0) / Float(fadeSamples) }

        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: ["kick": PitchSweepDrum().defaultParams])

        let frameCount = 1024

        withStereoBuffers(frameCount: frameCount) { ablPtr, leftPtr, rightPtr in
            sequencerRender(
                buffer: ablPtr,
                frameCount: frameCount,
                position: &position,
                pattern: &pattern,
                pendingPattern: pattern,
                needsSwap: &needsSwap,
                voicePool: &voicePool,
                sampleCache: cache,
                currentStep: &currentStep,
                trackFX: &trackFX,
                masterFX: &masterFX,
                trackBufL: &trackBufL,
                trackBufR: &trackBufR,
                tempBuf: &tempBuf,
                panBufL: &panBufL,
                panBufR: &panBufR,
                masterL: &masterBufL,
                masterR: &masterBufR,
                fadeRamp: fadeRamp
            )

            for i in 0..<frameCount {
                #expect(abs(leftPtr[i]) <= 1.0, "Left output exceeds [-1,1] at frame \(i): \(leftPtr[i])")
                #expect(abs(rightPtr[i]) <= 1.0, "Right output exceeds [-1,1] at frame \(i): \(rightPtr[i])")
            }
        }
    }

    @Test("Voice triggered mid-block produces silence before triggerFrame")
    func midBlockTrigger() {
        var voicePool = VoicePool()
        let sample: [Float] = [Float](repeating: 0.5, count: 512)
        _ = voicePool.activate(trackIndex: 0, sample: sample, velocity: 1.0, gain: 1.0,
                                pan: 0, triggerFrame: 500)

        // Manually render voice into a track buffer
        let frameCount = 1024
        var trackL = [Float](repeating: 0, count: frameCount)
        var trackR = [Float](repeating: 0, count: frameCount)
        var temp = [Float](repeating: 0, count: frameCount)
        var pL = [Float](repeating: 0, count: frameCount)
        var pR = [Float](repeating: 0, count: frameCount)
        let fadeSamples = VoicePool.fadeSamples
        let fadeRamp = (0..<fadeSamples).map { Float(fadeSamples - $0) / Float(fadeSamples) }

        renderVoices(
            voicePool: &voicePool,
            trackBufL: &[trackL],
            trackBufR: &[trackR],
            tempBuf: &temp,
            panBufL: &pL,
            panBufR: &pR,
            fadeRamp: fadeRamp,
            frameCount: frameCount
        )

        // Frames 0-499 should be silent
        for i in 0..<500 {
            #expect(trackL[i] == 0, "Should be silent before triggerFrame, frame \(i)")
        }
        // Frames 500+ should have signal
        #expect(trackL[500] != 0, "Should have signal at triggerFrame")
    }
}
```

- [ ] **Step 2: Rewrite SequencerCallback.swift**

Replace `Sources/GroovyBox/Sequencer/SequencerCallback.swift`:

```swift
import AVFoundation
import Foundation
import Accelerate

/// Choke group definitions: triggering the key track fades out the value track.
let chokeGroups: [Int: Int] = {
    let hihatIdx = Const.tracks.firstIndex(of: "hihat")!
    let openhatIdx = Const.tracks.firstIndex(of: "openhat")!
    return [hihatIdx: openhatIdx]
}()

// MARK: - Pass 2: Voice Rendering

/// Render all active voices into per-track buffers using vDSP.
/// Extracted as a free function so it can be unit-tested independently.
func renderVoices(
    voicePool: inout VoicePool,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    tempBuf: inout [Float],
    panBufL: inout [Float],
    panBufR: inout [Float],
    fadeRamp: [Float],
    frameCount: Int
) {
    for i in 0..<voicePool.voices.count {
        guard voicePool.voices[i].isActive else { continue }

        let startFrame = max(0, voicePool.voices[i].triggerFrame)
        let pos = voicePool.voices[i].position
        let sampleCount = voicePool.voices[i].sample.count

        guard pos < sampleCount else {
            voicePool.voices[i].isActive = false
            continue
        }

        let available = sampleCount - pos
        let count = min(frameCount - startFrame, available)
        guard count > 0 else { continue }

        let trackIdx = voicePool.voices[i].trackIndex
        guard trackIdx < trackBufL.count else { continue }

        let vel = voicePool.voices[i].velocity
        let gain = voicePool.voices[i].gain
        let pan = voicePool.voices[i].pan
        var scale = vel * gain

        // Copy sample slice scaled by velocity * gain into tempBuf
        voicePool.voices[i].sample.withUnsafeBufferPointer { samplePtr in
            vDSP_vsmul(samplePtr.baseAddress! + pos, 1,
                       &scale,
                       &tempBuf + startFrame, 1,
                       vDSP_Length(count))
        }

        // Apply fade-out envelope for choked voices
        if voicePool.voices[i].isFadingOut {
            let fadeOffset = VoicePool.fadeSamples - voicePool.voices[i].fadeRemaining
            let fadeAvail = min(count, voicePool.voices[i].fadeRemaining)

            if fadeAvail > 0 {
                fadeRamp.withUnsafeBufferPointer { rampPtr in
                    vDSP_vmul(&tempBuf + startFrame, 1,
                              rampPtr.baseAddress! + fadeOffset, 1,
                              &tempBuf + startFrame, 1,
                              vDSP_Length(fadeAvail))
                }
                // Zero out anything after fade completes
                if fadeAvail < count {
                    vDSP_vclr(&tempBuf + startFrame + fadeAvail, 1,
                              vDSP_Length(count - fadeAvail))
                }
            }

            voicePool.voices[i].fadeRemaining -= count
            if voicePool.voices[i].fadeRemaining <= 0 {
                voicePool.voices[i].isActive = false
            }
        }

        // Pan and accumulate into track buffers
        var panL = min(1.0, 1.0 - pan)
        var panR = min(1.0, 1.0 + pan)

        // panBufL = tempBuf * panL
        vDSP_vsmul(&tempBuf + startFrame, 1, &panL,
                   &panBufL + startFrame, 1, vDSP_Length(count))
        // panBufR = tempBuf * panR
        vDSP_vsmul(&tempBuf + startFrame, 1, &panR,
                   &panBufR + startFrame, 1, vDSP_Length(count))

        // trackBufL[track] += panBufL
        vDSP_vadd(&panBufL + startFrame, 1,
                  &trackBufL[trackIdx] + startFrame, 1,
                  &trackBufL[trackIdx] + startFrame, 1,
                  vDSP_Length(count))
        // trackBufR[track] += panBufR
        vDSP_vadd(&panBufR + startFrame, 1,
                  &trackBufR[trackIdx] + startFrame, 1,
                  &trackBufR[trackIdx] + startFrame, 1,
                  vDSP_Length(count))

        voicePool.voices[i].position += count
        voicePool.voices[i].triggerFrame = 0  // reset for next block
    }
}

// MARK: - Main Pipeline

/// Fill an audio buffer from the sequencer state.
/// Called on the audio thread -- must be lock-free, no allocations.
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    pattern: inout SequencerPattern,
    pendingPattern: SequencerPattern,
    needsSwap: inout Bool,
    voicePool: inout VoicePool,
    sampleCache: SampleCache,
    currentStep: inout Int,
    trackFX: inout [FXState],
    masterFX: inout FXState,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    tempBuf: inout [Float],
    panBufL: inout [Float],
    panBufR: inout [Float],
    masterL: inout [Float],
    masterR: inout [Float],
    fadeRamp: [Float]
) {
    let ablPointer = UnsafeMutableAudioBufferListPointer(buffer)
    guard ablPointer.count >= 2 else { return }

    let leftBuffer = ablPointer[0]
    let rightBuffer = ablPointer[1]
    guard let leftPtr = leftBuffer.mData?.assumingMemoryBound(to: Float.self),
          let rightPtr = rightBuffer.mData?.assumingMemoryBound(to: Float.self)
    else { return }

    // ── Pass 1: Step boundaries and voice triggering ──
    var samplesProcessed = 0
    while samplesProcessed < frameCount {
        let samplesUntilBoundary = position.stepSamples - position.sampleInStep
        let samplesThisSegment = min(samplesUntilBoundary, frameCount - samplesProcessed)

        position.sampleInStep += samplesThisSegment
        samplesProcessed += samplesThisSegment

        if position.sampleInStep >= position.stepSamples {
            position.sampleInStep = 0
            position.step = (position.step + 1) % pattern.stepCount

            if needsSwap {
                pattern = pendingPattern
                needsSwap = false
                position.stepSamples = Int(round(
                    Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0
                ))
            }

            currentStep = position.step

            let triggerFrame = samplesProcessed  // frame offset within this block

            for trackIdx in 0..<pattern.tracks.count {
                let track = pattern.tracks[trackIdx]
                if track.muted { continue }
                if !track.steps[position.step] { continue }

                let sample: [Float]
                if track.name == "bass" {
                    let note = pattern.bassNotes[position.step]
                    guard let s = sampleCache.bassHitSample(for: note) else { continue }
                    sample = s
                } else {
                    guard let s = sampleCache.hitSample(for: track.name) else { continue }
                    sample = s
                }

                if let chokedIdx = chokeGroups[trackIdx] {
                    voicePool.fadeOut(trackIndex: chokedIdx)
                }

                let grooveOffset = pattern.grooveOffsets[position.step]
                let offsetSamples = Int(grooveOffset * Double(position.stepSamples))
                let effectiveTrigger = triggerFrame + offsetSamples

                if let stemA = track.stemA, let stemB = track.stemB {
                    let aActive = position.step < stemA.count && stemA[position.step]
                    let bActive = position.step < stemB.count && stemB[position.step]

                    if aActive {
                        _ = voicePool.activate(
                            trackIndex: trackIdx, sample: sample,
                            velocity: track.velocities[position.step],
                            gain: track.gain, pan: -track.panSpread,
                            triggerFrame: effectiveTrigger
                        )
                    }
                    if bActive {
                        _ = voicePool.activate(
                            trackIndex: trackIdx, sample: sample,
                            velocity: track.velocities[position.step],
                            gain: track.gain, pan: track.panSpread,
                            triggerFrame: effectiveTrigger
                        )
                    }
                } else {
                    _ = voicePool.activate(
                        trackIndex: trackIdx, sample: sample,
                        velocity: track.velocities[position.step],
                        gain: track.gain, pan: 0,
                        triggerFrame: effectiveTrigger
                    )
                }
            }
        }
    }

    // ── Pass 2: Clear track buffers and render voices ──
    for t in 0..<pattern.tracks.count {
        vDSP_vclr(&trackBufL[t], 1, vDSP_Length(frameCount))
        vDSP_vclr(&trackBufR[t], 1, vDSP_Length(frameCount))
    }

    renderVoices(
        voicePool: &voicePool,
        trackBufL: &trackBufL,
        trackBufR: &trackBufR,
        tempBuf: &tempBuf,
        panBufL: &panBufL,
        panBufR: &panBufR,
        fadeRamp: fadeRamp,
        frameCount: frameCount
    )

    // ── Pass 3: Per-track FX and sum to master ──
    vDSP_vclr(&masterL, 1, vDSP_Length(frameCount))
    vDSP_vclr(&masterR, 1, vDSP_Length(frameCount))

    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        FXProcessor.process(left: &trackBufL[t], right: &trackBufR[t],
                            count: frameCount, state: &trackFX[t],
                            stepSamples: position.stepSamples)

        vDSP_vadd(trackBufL[t], 1, masterL, 1, &masterL, 1, vDSP_Length(frameCount))
        vDSP_vadd(trackBufR[t], 1, masterR, 1, &masterR, 1, vDSP_Length(frameCount))
    }

    // ── Pass 4: Master FX and soft clip ──
    FXProcessor.process(left: &masterL, right: &masterR,
                        count: frameCount, state: &masterFX,
                        stepSamples: position.stepSamples)

    // Soft clip: tanh + scale by 0.98
    var n = Int32(frameCount)
    vvtanhf(&masterL, masterL, &n)
    vvtanhf(&masterR, masterR, &n)
    var ceiling: Float = 0.98
    vDSP_vsmul(masterL, 1, &ceiling, &masterL, 1, vDSP_Length(frameCount))
    vDSP_vsmul(masterR, 1, &ceiling, &masterR, 1, vDSP_Length(frameCount))

    // Copy to output AudioBufferList
    memcpy(leftPtr, masterL, frameCount * MemoryLayout<Float>.size)
    memcpy(rightPtr, masterR, frameCount * MemoryLayout<Float>.size)
}
```

- [ ] **Step 3: Update SequencerEngine.start() to pass new buffers**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, update the `sourceNode` closure in `start()`. Replace the `sequencerRender(...)` call (lines 86-100) with:

```swift
sequencerRender(
    buffer: bufferList,
    frameCount: Int(frameCount),
    position: &self.position,
    pattern: &self.activePattern,
    pendingPattern: pendingSnapshot,
    needsSwap: &swap,
    voicePool: &self.voicePool,
    sampleCache: cache,
    currentStep: &step,
    trackFX: &self.trackFX,
    masterFX: &self.masterFX,
    trackBufL: &self.trackBufL,
    trackBufR: &self.trackBufR,
    tempBuf: &self.tempBuf,
    panBufL: &self.panBufL,
    panBufR: &self.panBufR,
    masterL: &self.masterL,
    masterR: &self.masterR,
    fadeRamp: self.fadeRamp
)
```

- [ ] **Step 4: Update setTrackFX to work with new FXState**

In `SequencerEngine.swift`, update `setTrackFX(index:state:)` -- the old method references `filter.updateCoefficients(from:)` which no longer exists. Replace with:

```swift
func setTrackFX(index: Int, state: FXState) {
    guard index < trackFX.count else { return }
    trackFX[index].filterOn = state.filterOn
    trackFX[index].filterType = state.filterType
    trackFX[index].filterFreq = state.filterFreq
    trackFX[index].filterRes = state.filterRes
    trackFX[index].recalculateFilter(sampleRate: Float(Const.sampleRate))
    trackFX[index].crushOn = state.crushOn
    trackFX[index].crushRate = state.crushRate
    trackFX[index].crushBits = state.crushBits
    trackFX[index].stutterOn = state.stutterOn
    trackFX[index].stutterLen = state.stutterLen
}

func setMasterFX(state: FXState) {
    masterFX.filterOn = state.filterOn
    masterFX.filterType = state.filterType
    masterFX.filterFreq = state.filterFreq
    masterFX.filterRes = state.filterRes
    masterFX.recalculateFilter(sampleRate: Float(Const.sampleRate))
    masterFX.crushOn = state.crushOn
    masterFX.crushRate = state.crushRate
    masterFX.crushBits = state.crushBits
    masterFX.stutterOn = state.stutterOn
    masterFX.stutterLen = state.stutterLen
}
```

- [ ] **Step 5: Run all tests**

Run: `swift test 2>&1 | tail -30`
Expected: PASS. If there are compile errors, check:
- `vDSP_vsmul` / `vDSP_vadd` pointer syntax -- may need `UnsafePointer` wrappers
- `vvtanhf` import -- comes from `Accelerate` framework
- The `&array + offset` pattern may not compile in Swift -- use `withUnsafeMutableBufferPointer` instead

- [ ] **Step 6: Fix pointer arithmetic if needed**

Swift doesn't support `&array + offset`. Replace patterns like `&tempBuf + startFrame` with:

```swift
tempBuf.withUnsafeMutableBufferPointer { buf in
    let ptr = buf.baseAddress! + startFrame
    // use ptr with vDSP calls
}
```

This may require restructuring the `renderVoices` function to use nested `withUnsafeMutableBufferPointer` calls.

- [ ] **Step 7: Run all tests again**

Run: `swift test 2>&1 | tail -30`
Expected: PASS

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift \
    Sources/GroovyBox/Sequencer/SequencerEngine.swift \
    Tests/GroovyBoxTests/PipelineTests.swift
git commit -m "feat: rewrite audio callback as 4-pass vDSP block pipeline"
```

---

### Task 8: Update AudioExporter (if needed)

Check if `AudioExporter` calls `sequencerRender` or `FXProcessor` directly. If so, update to match new signatures.

**Files:**
- Check: `Sources/GroovyBox/Export/AudioExporter.swift` (or wherever export lives)

- [ ] **Step 1: Search for callers of old FXProcessor API**

Search the codebase for any remaining calls to the old per-sample `FXProcessor.process(left: Float, right: Float, ...)` or `FXProcessor.applyFilter(left: Float, right: Float, ...)` signatures. Fix any callers to use the new block-based API.

- [ ] **Step 2: Search for callers of old sequencerRender signature**

Check if any code besides `SequencerEngine.start()` calls `sequencerRender`. If the audio exporter calls it, update to pass the new scratch buffers.

- [ ] **Step 3: Run all tests**

Run: `swift test 2>&1 | tail -30`
Expected: PASS

- [ ] **Step 4: Commit (if changes were needed)**

```bash
git add -A
git commit -m "fix: update remaining callers to block-based FX and pipeline API"
```

---

### Task 9: Full Regression Test

Run the complete test suite and verify the build works end-to-end.

**Files:**
- All test files

- [ ] **Step 1: Run full test suite**

Run: `swift test 2>&1 | tail -40`
Expected: All tests PASS.

- [ ] **Step 2: Build the app**

Run: `swift build 2>&1 | tail -10`
Expected: Build succeeds with no errors.

- [ ] **Step 3: Check for any remaining scalar FX calls**

Run: `grep -rn "FXProcessor.process(left:" Sources/ --include="*.swift"` to verify no old per-sample calls remain.
Run: `grep -rn "FXProcessor.applyFilter(left:" Sources/ --include="*.swift"` for the same.

Expected: Only block-based signatures appear (taking `inout [Float]` parameters).

- [ ] **Step 4: Commit any fixes**

If any issues were found, fix and commit.
