# 2-Operator FM Engine -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a 2-operator FM synthesis engine with 4 algorithms and 4 waveforms.

**Architecture:** Single `FM2OpEngine` struct conforming to `SynthEngine`. Waveform selection via a helper function. Algorithm routing via a switch on the integer param. Register in `SynthEngines.all` and add prefixes to SoundEditor's stageOrder.

**Tech Stack:** Swift 6, existing DSP primitives

---

## File Structure

```
Sources/GroovyBox/
  SynthEngines/
    FM2OpEngine.swift               # Create: 2-op FM engine
    SynthEngine.swift               # Modify: add to SynthEngines.all
  Views/
    SoundEditor.swift               # Modify: add fm, op1, op2 to stageOrder
Tests/GroovyBoxTests/
    FM2OpTests.swift                # Create: FM-specific tests
```

---

### Task 1: Implement FM2OpEngine

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`
- Create: `Tests/GroovyBoxTests/FM2OpTests.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/FM2OpTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("FM 2-Op Engine Tests")
struct FM2OpTests {

    let engine = FM2OpEngine()

    @Test("FM2Op has 14 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 14)
        #expect(engine.paramRanges.count == 14)
    }

    @Test("FM2Op has correct parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("fm_algo"))
        #expect(keys.contains("fm_pitch"))
        #expect(keys.contains("fm_attack"))
        #expect(keys.contains("fm_drive"))
        #expect(keys.contains("fm_hp"))
        #expect(keys.contains("op1_freq"))
        #expect(keys.contains("op1_wave"))
        #expect(keys.contains("op1_level"))
        #expect(keys.contains("op1_decay"))
        #expect(keys.contains("op2_freq"))
        #expect(keys.contains("op2_wave"))
        #expect(keys.contains("op2_level"))
        #expect(keys.contains("op2_decay"))
        #expect(keys.contains("op2_feedback"))
    }

    @Test("FM2Op renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("Serial algo produces different output than parallel")
    func algoDifference() {
        var serialParams = engine.defaultParams
        serialParams["fm_algo"] = 1
        let serial = engine.render(sampleCount: 44100, sampleRate: 44100, params: serialParams)

        var parallelParams = engine.defaultParams
        parallelParams["fm_algo"] = 3
        let parallel = engine.render(sampleCount: 44100, sampleRate: 44100, params: parallelParams)

        // Compare energy distribution -- they should differ
        let serialEnergy = serial.map { $0 * $0 }.reduce(0, +)
        let parallelEnergy = parallel.map { $0 * $0 }.reduce(0, +)
        #expect(abs(serialEnergy - parallelEnergy) > 1.0,
                "Algo 1 and 3 should produce different energy profiles")
    }

    @Test("Different waveforms produce different output")
    func waveformDifference() {
        var sineParams = engine.defaultParams
        sineParams["op1_wave"] = 0
        let sine = engine.render(sampleCount: 44100, sampleRate: 44100, params: sineParams)

        var absParams = engine.defaultParams
        absParams["op1_wave"] = 2
        let absSine = engine.render(sampleCount: 44100, sampleRate: 44100, params: absParams)

        var diff: Float = 0
        for i in 0..<min(sine.count, absSine.count) {
            diff += abs(sine[i] - absSine[i])
        }
        #expect(diff > 10.0, "Sine and abs sine waveforms should produce audibly different output")
    }

    @Test("All 4 algorithms render without crashing")
    func allAlgos() {
        for algo in 1...4 {
            var params = engine.defaultParams
            params["fm_algo"] = Double(algo)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
            #expect(output.count == 4410, "Algo \(algo) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Algo \(algo) silent")
        }
    }

    @Test("All 4 waveforms render without crashing")
    func allWaveforms() {
        for wave in 0...3 {
            var params = engine.defaultParams
            params["op1_wave"] = Double(wave)
            params["op2_wave"] = Double(wave)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
            #expect(output.count == 4410, "Wave \(wave) wrong count")
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter FM2OpTests 2>&1 | head -20`
Expected: Compilation error -- `FM2OpEngine` not defined.

- [ ] **Step 3: Implement FM2OpEngine**

Create `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`:

```swift
import Foundation

struct FM2OpEngine: SynthEngine {
    let name = "FM2Op"
    let subtitle = "2-op FM synth"

    let defaultParams: [String: Double] = [
        "fm_algo": 1, "fm_pitch": 220, "fm_attack": 0.003, "fm_drive": 1.5, "fm_hp": 30,
        "op1_freq": 1.0, "op1_wave": 0, "op1_level": 1.0, "op1_decay": 0.3,
        "op2_freq": 2.0, "op2_wave": 0, "op2_level": 0.8, "op2_decay": 0.2, "op2_feedback": 0
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "fm_algo": 1...4, "fm_pitch": 40...2000, "fm_attack": 0.001...0.05, "fm_drive": 0.5...11, "fm_hp": 20...400,
        "op1_freq": 0.5...16, "op1_wave": 0...3, "op1_level": 0...1, "op1_decay": 0.01...2,
        "op2_freq": 0.5...16, "op2_wave": 0...3, "op2_level": 0...1, "op2_decay": 0.01...2, "op2_feedback": 0...1
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let algo = max(1, min(4, Int(params["fm_algo"] ?? 1)))
        let pitch = Float(params["fm_pitch"] ?? 220)
        let attack = Float(max(params["fm_attack"] ?? 0.003, 0.0001))
        let drive = Float(params["fm_drive"] ?? 1.5)
        let hpFreq = Float(params["fm_hp"] ?? 30)

        let op1Freq = Float(params["op1_freq"] ?? 1.0)
        let op1Wave = max(0, min(3, Int(params["op1_wave"] ?? 0)))
        let op1Level = Float(params["op1_level"] ?? 1.0)
        let op1Decay = Float(max(params["op1_decay"] ?? 0.3, 0.0001))

        let op2Freq = Float(params["op2_freq"] ?? 2.0)
        let op2Wave = max(0, min(3, Int(params["op2_wave"] ?? 0)))
        let op2Level = Float(params["op2_level"] ?? 0.8)
        let op2Decay = Float(max(params["op2_decay"] ?? 0.2, 0.0001))
        let op2Feedback = Float(params["op2_feedback"] ?? 0)

        let op1EnvDecay = expDecayEnvelope(sampleCount: n, decay: op1Decay, sampleRate: sampleRate)
        let op2EnvDecay = expDecayEnvelope(sampleCount: n, decay: op2Decay, sampleRate: sampleRate)

        let freq1 = pitch * op1Freq
        let freq2 = pitch * op2Freq
        let twoPi = Float.pi * 2

        var sig = [Float](repeating: 0, count: n)
        var op2Phase: Float = 0
        var op1Phase: Float = 0
        var op2Prev: Float = 0

        for i in 0..<n {
            let t = Float(i) / sr
            let attackEnv: Float = min(t / attack, 1.0)
            let env1 = attackEnv * op1EnvDecay[i]
            let env2 = attackEnv * op2EnvDecay[i]

            // Op2 with optional self-feedback
            let fb: Float = (algo == 2 || algo == 4) ? op2Prev * op2Feedback * twoPi : 0
            let op2Out = fmWaveform(op2Phase + fb, op2Wave) * env2
            op2Prev = op2Out

            // Routing
            switch algo {
            case 1, 2:
                // Serial: Op2 modulates Op1
                let mod = op2Out * op2Level * twoPi
                sig[i] = fmWaveform(op1Phase + mod, op1Wave) * env1 * op1Level
            case 3, 4:
                // Parallel: both are carriers
                let out1 = fmWaveform(op1Phase, op1Wave) * env1 * op1Level
                let out2 = op2Out * op2Level
                sig[i] = out1 + out2
            default:
                sig[i] = fmWaveform(op1Phase, op1Wave) * env1 * op1Level
            }

            op1Phase += twoPi * freq1 / sr
            op2Phase += twoPi * freq2 / sr
        }

        // Output chain
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }

    /// TX81Z waveform subset: sine, half sine, abs sine, squared sine
    private func fmWaveform(_ phase: Float, _ wave: Int) -> Float {
        let s = sin(phase)
        switch wave {
        case 1: return max(0, s)
        case 2: return abs(s)
        case 3: return s * s
        default: return s
        }
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter FM2OpTests 2>&1 | tail -15`
Expected: All 7 FM tests pass.

- [ ] **Step 5: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/FM2OpEngine.swift \
      Tests/GroovyBoxTests/FM2OpTests.swift
git commit -m "feat: add 2-operator FM synthesis engine with 4 algorithms and 4 waveforms"
```

---

### Task 2: Register Engine + Update SoundEditor Stage Order

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift`
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`

- [ ] **Step 1: Add FM2OpEngine to SynthEngines.all**

In `Sources/GroovyBox/SynthEngines/SynthEngine.swift`, add `FM2OpEngine()` to the `all` array, before `QuindarTone()`:

```swift
        ModalEngine(),
        FM2OpEngine(),
        QuindarTone()
```

- [ ] **Step 2: Add fm, op1, op2 to SoundEditor stageOrder**

In `Sources/GroovyBox/Views/SoundEditor.swift`, find the `stageOrder` array and add the FM prefixes. Insert `"fm"`, `"op1"`, `"op2"` after `"air"`:

```swift
    private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                     "fm", "op1", "op2",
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
git commit -m "feat: register FM2OpEngine and add fm/op1/op2 to SoundEditor stage order"
```
