# LayeredTransient Clap Engine Redesign -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Rewrite the clap synth engine with a four-stage signal chain (smack, body, tone, air) for punchy 808-style default with range to acoustic.

**Architecture:** Complete rewrite of `LayeredTransient.render()` with four sequential signal stages, each with independent generators and envelopes. SoundEditor gets stage group headers for visual organization.

**Tech Stack:** Swift 6, existing DSP primitives (BiquadFilter, expDecayEnvelope, pinkNoise, whiteNoise, waveFold, asymmetricSaturation, normalize)

---

## File Structure

```
Sources/GroovyBox/
  SynthEngines/
    LayeredTransient.swift          # Rewrite: new params, four-stage render
  Views/
    SoundEditor.swift               # Modify: add stage group headers
Tests/GroovyBoxTests/
    SynthEngineTests.swift          # Existing tests cover this engine already
    ClapEngineTests.swift           # Create: clap-specific tests
```

---

### Task 1: Rewrite LayeredTransient Engine

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/LayeredTransient.swift`
- Create: `Tests/GroovyBoxTests/ClapEngineTests.swift`

- [ ] **Step 1: Write failing tests for new clap engine**

Create `Tests/GroovyBoxTests/ClapEngineTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Clap Engine Tests")
struct ClapEngineTests {

    let engine = LayeredTransient()

    @Test("Clap engine has 11 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 11)
        #expect(engine.paramRanges.count == 11)
    }

    @Test("Clap engine has four-stage parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        // Smack
        #expect(keys.contains("smack_level"))
        // Body
        #expect(keys.contains("body_layers"))
        #expect(keys.contains("body_spread"))
        #expect(keys.contains("body_level"))
        // Tone
        #expect(keys.contains("tone_freq"))
        #expect(keys.contains("tone_decay"))
        #expect(keys.contains("tone_level"))
        // Air
        #expect(keys.contains("air_decay"))
        #expect(keys.contains("air_level"))
        // Output
        #expect(keys.contains("drive"))
        #expect(keys.contains("fold_amt"))
    }

    @Test("Smack level 0 reduces initial transient")
    func smackLevelZero() {
        var params = engine.defaultParams
        params["smack_level"] = 0

        let withoutSmack = engine.render(sampleCount: 44100, sampleRate: 44100, params: params)
        let withSmack = engine.render(sampleCount: 44100, sampleRate: 44100, params: engine.defaultParams)

        // First 88 samples (~2ms at 44100) should be quieter without smack
        let earlyWithout = withoutSmack.prefix(88).map { abs($0) }.max() ?? 0
        let earlyWith = withSmack.prefix(88).map { abs($0) }.max() ?? 0
        #expect(earlyWithout < earlyWith, "Smack level 0 should reduce initial transient")
    }

    @Test("Air level 0 produces dry clap with no tail")
    func airLevelZero() {
        var params = engine.defaultParams
        params["air_level"] = 0

        let output = engine.render(sampleCount: 44100, sampleRate: 44100, params: params)

        // After 200ms (8820 samples) there should be near silence
        let tail = output.suffix(from: 8820).map { abs($0) }.max() ?? 0
        #expect(tail < 0.01, "Air level 0 should produce no tail, got peak \(tail)")
    }

    @Test("More body layers produces denser output")
    func bodyLayersDensity() {
        var params3 = engine.defaultParams
        params3["body_layers"] = 3
        let output3 = engine.render(sampleCount: 44100, sampleRate: 44100, params: params3)

        var params8 = engine.defaultParams
        params8["body_layers"] = 8
        let output8 = engine.render(sampleCount: 44100, sampleRate: 44100, params: params8)

        // More layers should produce more energy in the body region (88-660 samples, ~2-15ms)
        let energy3 = output3[88..<660].map { $0 * $0 }.reduce(0, +)
        let energy8 = output8[88..<660].map { $0 * $0 }.reduce(0, +)
        #expect(energy8 > energy3, "8 layers should have more body energy than 3")
    }

    @Test("Clap renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Clap produced silent output")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter ClapEngineTests 2>&1 | head -20`
Expected: Failures -- old engine has different param names and count.

- [ ] **Step 3: Rewrite LayeredTransient**

Replace the entire contents of `Sources/GroovyBox/SynthEngines/LayeredTransient.swift`:

```swift
import Foundation

struct LayeredTransient: SynthEngine {
    let name = "LayeredTransient"
    let subtitle = "Hand clap"

    let defaultParams: [String: Double] = [
        "smack_level": 0.8,
        "body_layers": 4, "body_spread": 8, "body_level": 0.7,
        "tone_freq": 1200, "tone_decay": 0.04, "tone_level": 0.5,
        "air_decay": 0.09, "air_level": 0.3,
        "drive": 2.0, "fold_amt": 0.1
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "smack_level": 0...1,
        "body_layers": 3...8, "body_spread": 1...25, "body_level": 0...1,
        "tone_freq": 800...3000, "tone_decay": 0.01...0.12, "tone_level": 0...1,
        "air_decay": 0.03...0.25, "air_level": 0...1,
        "drive": 0.5...4, "fold_amt": 0...0.8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let smackLevel = Float(params["smack_level"] ?? 0.8)
        let bodyLayers = max(1, min(Int(params["body_layers"] ?? 4), 8))
        let bodySpread = Float(params["body_spread"] ?? 8)
        let bodyLevel = Float(params["body_level"] ?? 0.7)
        let toneFreq = Float(params["tone_freq"] ?? 1200)
        let toneDecay = Float(max(params["tone_decay"] ?? 0.04, 0.0001))
        let toneLevel = Float(params["tone_level"] ?? 0.5)
        let airDecay = Float(max(params["air_decay"] ?? 0.09, 0.0001))
        let airLevel = Float(params["air_level"] ?? 0.3)
        let drive = Float(params["drive"] ?? 2.0)
        let foldAmt = Float(params["fold_amt"] ?? 0.1)

        var sig = [Float](repeating: 0, count: n)

        // ── Stage 1: Smack (0-2ms) ──
        if smackLevel > 0.001 {
            let smackN = min(Int(sr * 0.002), n)
            var smack = whiteNoise(sampleCount: smackN)
            var smackBP = BiquadFilter.bandpass(center: 1500, bandwidth: 800, sampleRate: sr)
            smack = smackBP.process(smack)
            let smackEnv = expDecayEnvelope(sampleCount: smackN, decay: 0.0015, sampleRate: sampleRate)
            for i in 0..<smackN {
                sig[i] += smack[i] * smackEnv[i] * smackLevel
            }
        }

        // ── Stage 2: Body (2-15ms) ──
        if bodyLevel > 0.001 {
            let layerDuration = min(Int(sr * 0.032), n)
            let layerDecay: Float = 0.008

            for layer in 0..<bodyLayers {
                let offset = Int(sr * bodySpread * Float(layer) / Float(max(bodyLayers - 1, 1)) / 1000)
                let startSample = min(Int(sr * 0.002) + offset, n)
                let layerN = min(layerDuration, n - startSample)
                if layerN <= 0 { break }

                let pink = pinkNoise(sampleCount: layerN)
                let white = whiteNoise(sampleCount: layerN)
                var layerSig = [Float](repeating: 0, count: layerN)
                for i in 0..<layerN {
                    layerSig[i] = pink[i] * 0.65 + white[i] * 0.35
                }

                // Each layer gets slightly different bandpass center
                let bpCenter: Float = 1000 * (1 + Float(layer) * 0.06)
                var bp = BiquadFilter.bandpass(center: bpCenter, bandwidth: 1500, sampleRate: sr)
                layerSig = bp.process(layerSig)

                let env = expDecayEnvelope(sampleCount: layerN, decay: layerDecay, sampleRate: sampleRate)
                for i in 0..<layerN {
                    sig[startSample + i] += layerSig[i] * env[i] * bodyLevel
                }
            }
        }

        // ── Stage 3: Tone (15-60ms) ──
        if toneLevel > 0.001 {
            let toneStart = min(Int(sr * 0.015), n)
            let toneN = min(Int(sr * 0.06), n - toneStart)
            if toneN > 0 {
                var toneNoise = pinkNoise(sampleCount: toneN)
                let toneBW = toneFreq * 0.5
                var toneBP = BiquadFilter.bandpass(center: toneFreq, bandwidth: toneBW, sampleRate: sr)
                toneNoise = toneBP.process(toneNoise)
                let toneEnv = expDecayEnvelope(sampleCount: toneN, decay: toneDecay, sampleRate: sampleRate)
                for i in 0..<toneN {
                    sig[toneStart + i] += toneNoise[i] * toneEnv[i] * toneLevel
                }
            }
        }

        // ── Stage 4: Air (60-200ms) ──
        if airLevel > 0.001 {
            let airStart = min(Int(sr * 0.06), n)
            let airN = min(Int(sr * 0.2), n - airStart)
            if airN > 0 {
                var airNoise = whiteNoise(sampleCount: airN)
                var airHP = BiquadFilter.highpass(cutoff: 2000, sampleRate: sr)
                airNoise = airHP.process(airNoise)
                let airEnv = expDecayEnvelope(sampleCount: airN, decay: airDecay, sampleRate: sampleRate)
                for i in 0..<airN {
                    sig[airStart + i] += airNoise[i] * airEnv[i] * airLevel
                }
            }
        }

        // ── Output chain ──
        if foldAmt > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 2.0)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - foldAmt) + folded[i] * foldAmt
            }
        }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.25)
        var hp = BiquadFilter.highpass(cutoff: 120, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
```

- [ ] **Step 4: Run clap tests to verify they pass**

Run: `swift test --filter ClapEngineTests 2>&1 | tail -15`
Expected: All 5 clap tests pass.

- [ ] **Step 5: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass (existing SynthEngineTests still pass with new params).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/LayeredTransient.swift \
      Tests/GroovyBoxTests/ClapEngineTests.swift
git commit -m "feat: rewrite clap engine with four-stage signal chain (smack/body/tone/air)"
```

---

### Task 2: SoundEditor Stage Group Headers

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`

The current SoundEditor renders all param knobs in a flat sorted HStack. We need to group them by stage prefix. The param keys are already named with stage context (e.g. `smack_level`, `body_layers`, `tone_freq`). We'll group by extracting the first word before the underscore and inserting a stage label when it changes.

- [ ] **Step 1: Update SoundEditor to show grouped knobs with stage headers**

Replace the entire contents of `Sources/GroovyBox/Views/SoundEditor.swift`:

```swift
import SwiftUI

struct SoundEditor: View {
    @Bindable var patternView: PatternView
    let track: String
    var onParamsChanged: ((String, [String: Double]) -> Void)?

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let params = patternView.params[track] {
                HStack(spacing: 12) {
                    let grouped = groupedParams(params)
                    ForEach(Array(grouped.enumerated()), id: \.offset) { _, group in
                        // Stage header
                        Text(group.label)
                            .font(GroovyTheme.mono(10, weight: .bold))
                            .foregroundStyle(trackColor.opacity(0.6))
                            .rotationEffect(.degrees(-90))
                            .fixedSize()
                            .frame(width: 14)

                        ForEach(group.keys, id: \.self) { key in
                            KnobView(
                                label: displayLabel(key),
                                value: Binding(
                                    get: { patternView.params[track]?[key] ?? 0 },
                                    set: { newValue in
                                        patternView.params[track]?[key] = newValue
                                        if let allParams = patternView.params[track] {
                                            onParamsChanged?(track, allParams)
                                        }
                                    }
                                ),
                                range: patternView.paramRanges[track]?[key] ?? 0...1,
                                color: trackColor
                            )
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            } else {
                Text("Tap RAND to generate sounds")
                    .font(GroovyTheme.mono(14))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }

    private struct ParamGroup {
        let label: String
        let keys: [String]
    }

    private func groupedParams(_ params: [String: Double]) -> [ParamGroup] {
        let sortedKeys = params.keys.sorted()
        var groups: [ParamGroup] = []
        var currentPrefix = ""
        var currentKeys: [String] = []

        for key in sortedKeys {
            let prefix = stagePrefix(key)
            if prefix != currentPrefix {
                if !currentKeys.isEmpty {
                    groups.append(ParamGroup(label: currentPrefix.uppercased(), keys: currentKeys))
                }
                currentPrefix = prefix
                currentKeys = [key]
            } else {
                currentKeys.append(key)
            }
        }
        if !currentKeys.isEmpty {
            groups.append(ParamGroup(label: currentPrefix.uppercased(), keys: currentKeys))
        }
        return groups
    }

    private func stagePrefix(_ key: String) -> String {
        // Extract first word: "body_layers" -> "body", "tone_freq" -> "tone"
        if let idx = key.firstIndex(of: "_") {
            return String(key[key.startIndex..<idx])
        }
        return key
    }

    private func displayLabel(_ key: String) -> String {
        // Remove stage prefix: "body_layers" -> "LAYERS", "smack_level" -> "LEVEL"
        if let idx = key.firstIndex(of: "_") {
            let suffix = key[key.index(after: idx)...]
            return suffix.replacingOccurrences(of: "_", with: " ").uppercased()
        }
        return key.uppercased()
    }
}
```

- [ ] **Step 2: Build to verify compilation**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

- [ ] **Step 3: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift
git commit -m "feat: group SoundEditor knobs by stage with rotated labels"
```

---

### Task 3: Update Preset Encoding for New Params

**Files:**
- Test: `Tests/GroovyBoxTests/PresetTests.swift`

The preset system uses `synthParams: [String: Double]` which is a plain dictionary -- it automatically handles new param names without code changes. But we should verify a preset saved with old param names loads gracefully (missing params get engine defaults).

- [ ] **Step 1: Add backward compatibility test**

Add to `Tests/GroovyBoxTests/PresetTests.swift`:

```swift
    @Test("Preset with old clap params loads without crash")
    func oldClapParamsLoad() throws {
        let json = """
        {
            "version": 1,
            "bpm": 120,
            "groove": "Straight",
            "stepCount": 16,
            "bassNotes": ["C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2","C2"],
            "tracks": [{
                "name": "clap",
                "steps": [false,false,false,false,true,false,false,false,false,false,false,false,true,false,false,false],
                "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
                "gain": 1.0,
                "muted": false,
                "patternOffset": 0,
                "panSpread": 0.6,
                "timbreDrift": 0.15,
                "rhythmMode": {"type": "manual"},
                "synthParams": {"n_layers": 5, "spread_ms": 12, "layer_decay": 0.009, "body_decay": 0.09}
            }]
        }
        """
        let data = json.data(using: .utf8)!
        let preset = try GroovyPreset.decode(from: data)
        #expect(preset.tracks[0].name == "clap")
        #expect(preset.tracks[0].synthParams["n_layers"] == 5)
        // Old params are stored but won't match new engine params -- that's fine,
        // the engine uses defaultParams for any missing keys
    }
```

- [ ] **Step 2: Run test**

Run: `swift test --filter PresetTests 2>&1 | tail -10`
Expected: All preset tests pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/PresetTests.swift
git commit -m "test: add backward compatibility test for old clap preset params"
```
