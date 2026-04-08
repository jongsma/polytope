# Waveguide Engine -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a bidirectional delay line waveguide engine with scattering junctions, 4 exciter types, and nonlinear feedback.

**Architecture:** Single `WaveguideEngine` struct conforming to `SynthEngine`. Two circular buffers for forward/backward delay lines, single-pole lowpass at junction B, tanh nonlinearity at junction A. Tonal engine (reads `note_hz`). Register in `SynthEngines.all` and add `"wg"` to SoundEditor stageOrder.

**Tech Stack:** Swift 6, existing DSP primitives

---

## File Structure

```
Sources/GroovyBox/
  SynthEngines/
    WaveguideEngine.swift           # Create: waveguide engine
    SynthEngine.swift               # Modify: add to SynthEngines.all
  Views/
    SoundEditor.swift               # Modify: add wg to stageOrder
Tests/GroovyBoxTests/
    WaveguideTests.swift            # Create: waveguide-specific tests
```

---

### Task 1: Implement WaveguideEngine

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/WaveguideEngine.swift`
- Create: `Tests/GroovyBoxTests/WaveguideTests.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/WaveguideTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Waveguide Engine Tests")
struct WaveguideTests {

    let engine = WaveguideEngine()

    @Test("Waveguide has 13 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 13)
        #expect(engine.paramRanges.count == 13)
    }

    @Test("Waveguide has correct parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("wg_pitch"))
        #expect(keys.contains("wg_excite"))
        #expect(keys.contains("wg_attack"))
        #expect(keys.contains("wg_brightness"))
        #expect(keys.contains("wg_damping"))
        #expect(keys.contains("wg_scatter"))
        #expect(keys.contains("wg_nonlin"))
        #expect(keys.contains("wg_detune"))
        #expect(keys.contains("wg_position"))
        #expect(keys.contains("wg_body"))
        #expect(keys.contains("wg_drive"))
        #expect(keys.contains("wg_hp"))
        #expect(keys.contains("wg_mix"))
    }

    @Test("Waveguide renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("All 4 exciter types render without crashing")
    func allExciters() {
        for excite in 0...3 {
            var params = engine.defaultParams
            params["wg_excite"] = Double(excite)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
            #expect(output.count == 4410, "Exciter \(excite) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Exciter \(excite) silent")
        }
    }

    @Test("High damping produces longer sustain than low damping")
    func dampingAffectsSustain() {
        var shortParams = engine.defaultParams
        shortParams["wg_damping"] = 0.85
        let short = engine.render(sampleCount: 22050, sampleRate: 44100, params: shortParams)

        var longParams = engine.defaultParams
        longParams["wg_damping"] = 0.999
        let long = engine.render(sampleCount: 22050, sampleRate: 44100, params: longParams)

        // Compare energy in the tail (last quarter)
        let tailStart = 22050 * 3 / 4
        let shortTail = short[tailStart...].map { $0 * $0 }.reduce(0, +)
        let longTail = long[tailStart...].map { $0 * $0 }.reduce(0, +)
        #expect(longTail > shortTail, "Higher damping should sustain longer")
    }

    @Test("Detune produces different output than no detune")
    func detuneEffect() {
        var noDetune = engine.defaultParams
        noDetune["wg_detune"] = 0
        noDetune["wg_excite"] = 1  // impulse for deterministic comparison
        let clean = engine.render(sampleCount: 22050, sampleRate: 44100, params: noDetune)

        var withDetune = engine.defaultParams
        withDetune["wg_detune"] = 0.05
        withDetune["wg_excite"] = 1
        let detuned = engine.render(sampleCount: 22050, sampleRate: 44100, params: withDetune)

        var diff: Float = 0
        for i in 0..<min(clean.count, detuned.count) {
            diff += abs(clean[i] - detuned[i])
        }
        #expect(diff > 1.0, "Detune should produce audibly different output")
    }

    @Test("Nonlinearity produces different output")
    func nonlinEffect() {
        var cleanParams = engine.defaultParams
        cleanParams["wg_nonlin"] = 0
        cleanParams["wg_excite"] = 1
        let clean = engine.render(sampleCount: 22050, sampleRate: 44100, params: cleanParams)

        var dirtyParams = engine.defaultParams
        dirtyParams["wg_nonlin"] = 0.8
        dirtyParams["wg_excite"] = 1
        let dirty = engine.render(sampleCount: 22050, sampleRate: 44100, params: dirtyParams)

        var diff: Float = 0
        for i in 0..<min(clean.count, dirty.count) {
            diff += abs(clean[i] - dirty[i])
        }
        #expect(diff > 1.0, "Nonlinearity should change the output")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter WaveguideTests 2>&1 | head -20`
Expected: Compilation error -- `WaveguideEngine` not defined.

- [ ] **Step 3: Implement WaveguideEngine**

Create `Sources/GroovyBox/SynthEngines/WaveguideEngine.swift`:

```swift
import Foundation

struct WaveguideEngine: SynthEngine {
    let name = "Waveguide"
    let subtitle = "Bidirectional delay"

    let defaultParams: [String: Double] = [
        "wg_pitch": 220, "wg_excite": 0, "wg_attack": 0.005,
        "wg_brightness": 0.7, "wg_damping": 0.98, "wg_scatter": 0.1,
        "wg_nonlin": 0, "wg_detune": 0, "wg_position": 0.5,
        "wg_body": 0.2, "wg_drive": 1.5, "wg_hp": 30, "wg_mix": 0.8
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "wg_pitch": 20...4000, "wg_excite": 0...3, "wg_attack": 0.0005...0.1,
        "wg_brightness": 0.05...1, "wg_damping": 0.8...0.9999, "wg_scatter": 0...1,
        "wg_nonlin": 0...1, "wg_detune": 0...0.1, "wg_position": 0.01...0.99,
        "wg_body": 0...1, "wg_drive": 0.5...11, "wg_hp": 10...800, "wg_mix": 0...1
    ]

    let discreteParams: [String: [String]] = [
        "wg_excite": ["Noise Burst", "Impulse", "Filtered Noise", "Sine Burst"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let pitch = Float(params["note_hz"] ?? params["wg_pitch"] ?? 220)
        let exciteType = max(0, min(3, Int(params["wg_excite"] ?? 0)))
        let attack = Float(max(params["wg_attack"] ?? 0.005, 0.0001))
        let brightness = Float(params["wg_brightness"] ?? 0.7)
        let damping = Float(params["wg_damping"] ?? 0.98)
        let scatter = Float(params["wg_scatter"] ?? 0.1)
        let nonlin = Float(params["wg_nonlin"] ?? 0)
        let detune = Float(params["wg_detune"] ?? 0)
        let position = Float(params["wg_position"] ?? 0.5)
        let bodyMix = Float(params["wg_body"] ?? 0.2)
        let drive = Float(params["wg_drive"] ?? 1.5)
        let hpFreq = Float(params["wg_hp"] ?? 30)
        let wetDry = Float(params["wg_mix"] ?? 0.8)

        // Delay line lengths
        let baseLength = sr / max(pitch, 20)
        let fwdLen = max(2, Int(baseLength * (1 + detune / 2)))
        let bwdLen = max(2, Int(baseLength * (1 - detune / 2)))

        // Circular buffers
        var fwdLine = [Float](repeating: 0, count: fwdLen)
        var bwdLine = [Float](repeating: 0, count: bwdLen)
        var fwdIdx = 0
        var bwdIdx = 0

        // Junction B lowpass state
        var lpState: Float = 0

        // Generate exciter signal
        let exciterN = min(Int(sr * attack), n)
        var exciter = generateExciter(type: exciteType, length: exciterN, pitch: pitch, sampleRate: sr)

        // Inject exciter into forward line at position
        let injectPoint = max(0, min(fwdLen - 1, Int(Float(fwdLen) * position)))
        for i in 0..<exciterN {
            let idx = (injectPoint + i) % fwdLen
            fwdLine[idx] += exciter[i]
        }

        // Process
        var sig = [Float](repeating: 0, count: n)
        var drySig = [Float](repeating: 0, count: n)

        // Store dry exciter for mix
        for i in 0..<exciterN where i < n {
            drySig[i] = exciter[i]
        }

        for i in 0..<n {
            // Read from forward delay line (output tap)
            let fwdOut = fwdLine[fwdIdx]

            // Junction B: lowpass filter + reflection into backward line
            lpState = brightness * fwdOut + (1 - brightness) * lpState
            let reflected = lpState * damping
            bwdLine[bwdIdx] = reflected

            // Read from backward delay line
            let bwdOut = bwdLine[(bwdIdx + bwdLen - 1) % bwdLen]

            // Junction A: scatter + nonlinearity, re-inject into forward line
            let kept = bwdOut * (1 - scatter)
            var feedback = kept
            if nonlin > 0.001 {
                let nlDrive = 1 + nonlin * 4
                feedback = tanh(feedback * nlDrive) / tanh(nlDrive)
            }
            fwdLine[fwdIdx] = feedback

            // Output
            sig[i] = fwdOut

            // Advance indices
            fwdIdx = (fwdIdx + 1) % fwdLen
            bwdIdx = (bwdIdx + 1) % bwdLen
        }

        // Body resonance: bandpass at pitch frequency
        if bodyMix > 0.001 {
            var bodySig = sig
            var bp = BiquadFilter.bandpass(center: pitch, bandwidth: pitch * 0.5, sampleRate: sr)
            bodySig = bp.process(bodySig)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - bodyMix) + bodySig[i] * bodyMix
            }
        }

        // Wet/dry mix
        for i in 0..<n {
            sig[i] = sig[i] * wetDry + drySig[i] * (1 - wetDry)
        }

        // Output chain
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        // Match output level with other engines
        for i in 0..<n { sig[i] *= 0.5 }

        return sig
    }

    private func generateExciter(type: Int, length: Int, pitch: Float, sampleRate: Float) -> [Float] {
        var exciter = [Float](repeating: 0, count: length)

        switch type {
        case 0:
            // Noise burst
            for i in 0..<length {
                exciter[i] = Float.random(in: -1...1)
                    * (1 - Float(i) / Float(length)) // linear fade
            }

        case 1:
            // Impulse + short noise tail
            if length > 0 { exciter[0] = 1.0 }
            let tailLen = min(length, Int(sampleRate * 0.001))
            for i in 1..<tailLen {
                exciter[i] = Float.random(in: -0.3...0.3)
                    * (1 - Float(i) / Float(tailLen))
            }

        case 2:
            // Filtered noise (breathy)
            var noise = pinkNoise(sampleCount: length)
            var bp = BiquadFilter.bandpass(center: pitch, bandwidth: pitch * 1.5, sampleRate: sampleRate)
            noise = bp.process(noise)
            for i in 0..<length {
                exciter[i] = noise[i] * (1 - Float(i) / Float(length))
            }

        case 3:
            // Sine burst
            for i in 0..<length {
                let t = Float(i) / sampleRate
                exciter[i] = sin(2 * Float.pi * pitch * t)
                    * (1 - Float(i) / Float(length))
            }

        default:
            break
        }

        return exciter
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter WaveguideTests 2>&1 | tail -15`
Expected: All 7 waveguide tests pass.

- [ ] **Step 5: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/WaveguideEngine.swift \
      Tests/GroovyBoxTests/WaveguideTests.swift
git commit -m "feat: add bidirectional waveguide engine with scattering junctions"
```

---

### Task 2: Register Engine + Update SoundEditor

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift`
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`

- [ ] **Step 1: Add WaveguideEngine to SynthEngines.all**

In `Sources/GroovyBox/SynthEngines/SynthEngine.swift`, add `WaveguideEngine()` to the `all` array before `QuindarTone()`:

```swift
        FM2OpEngine(),
        WaveguideEngine(),
        QuindarTone()
```

- [ ] **Step 2: Add wg to SoundEditor stageOrder**

In `Sources/GroovyBox/Views/SoundEditor.swift`, find the `stageOrder` array and add `"wg"` after `"op2"`:

```swift
    private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                     "fm", "op1", "op2", "wg",
                                     "click", "sub", "pitch", "ks", "lp",
                                     "drive", "fold", "asym", "hp"]
```

- [ ] **Step 3: Build and test**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/SynthEngine.swift \
      Sources/GroovyBox/Views/SoundEditor.swift
git commit -m "feat: register WaveguideEngine and add wg to SoundEditor stage order"
```
