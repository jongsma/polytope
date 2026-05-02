# FM4Op Engine Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add an `FM4OpEngine` synth engine alongside `FM2OpEngine`, with 8 TX81Z-inspired algorithms, 8 sine-derived waveforms per op, per-op AD envelopes and self-feedback, and a nested "FM" sub-menu in the engine pulldown.

**Architecture:** New standalone `FM4OpEngine.swift` mirroring `FM2OpEngine.swift`'s shape (dict-typed params, single `render()` with phase accumulators per op). Routing is data-driven: two `static let` arrays of `(src, tgt)` edges and carrier indices, indexed by algorithm number, drive a uniform per-sample loop that walks ops in topological order 4 → 1. A new optional `group: String?` field on the `SynthEngine` protocol lets the engine pulldown collect `FM2Op` and `FM4Op` under a nested "FM" sub-menu.

**Tech Stack:** Swift 6, Accelerate (`vDSP_vramp`, `vDSP_vclip`, `vDSP_vmul`, `vDSP_vsmul`), shared DSP primitives (`expDecayEnvelope`, `BiquadFilter.highpass`, `normalize`, `asymmetricSaturation`), Swift Testing framework, SwiftUI menus.

**Spec:** `docs/plans/2026-05-02-fm4op-engine-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/SynthEngines/SynthEngine.swift` | Add `group: String?` to the protocol with default `nil`. Append `FM4OpEngine()` to `SynthEngines.all`. |
| `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift` | Set `let group: String? = "FM"` so it nests next to the new engine. |
| `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift` | **New.** The 4-op engine. ~250 lines. |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Replace the flat `engineMenu` ForEach with a two-pass partition (ungrouped + grouped). |
| `Sources/GroovyBox/Views/SoundEditor.swift` | Append `"op3", "op4"` to `stageOrder` (line ~160). |
| `Tests/GroovyBoxTests/FM4OpTests.swift` | **New.** Swift Testing suite, ~10 tests. |
| `docs/engines/SYNTH_ENGINES.md` | Add `### FM4Op` section after FM2Op block. |
| `docs/engines/NEW_SYNTH_ENGINES.md` | Mark item 1's 4-op portion `[DONE]`; remove the obsolete 2-algo proposal. |
| `TODO.md` | Move "FM 4-operator engine" bullet to "Done (post-v0.6)" with date + summary. |
| `README.md` | Bump engine count if enumerated. |

---

## Task 1: Add `group` field to `SynthEngine` protocol

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift`

- [ ] **Step 1: Add the protocol requirement and default extension**

Edit `Sources/GroovyBox/SynthEngines/SynthEngine.swift`. Find the protocol declaration and add `group` after `isTonal`:

```swift
protocol SynthEngine: Sendable {
    var name: String { get }
    var subtitle: String { get }
    var defaultParams: [String: Double] { get }
    var paramRanges: [String: ClosedRange<Double>] { get }
    var discreteParams: [String: [String]] { get }
    var isTonal: Bool { get }
    /// Optional grouping key for the engine pulldown. Engines that share a
    /// non-nil `group` value are nested under a sub-menu titled with that
    /// value. `nil` engines render as flat top-level entries.
    var group: String? { get }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float]
}

extension SynthEngine {
    var discreteParams: [String: [String]] { [:] }
    var isTonal: Bool { false }
    var group: String? { nil }
}
```

- [ ] **Step 2: Verify the build still passes**

Run: `swift build`
Expected: no errors. All existing engines inherit `group = nil` via the extension default.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/SynthEngine.swift
git commit -m "feat: add optional group field to SynthEngine protocol"
```

---

## Task 2: Set `FM2OpEngine.group = "FM"`

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/FM2OpEngine.swift`

- [ ] **Step 1: Add the field to FM2OpEngine**

Edit the top of the struct, alongside `name` / `subtitle` / `isTonal`:

```swift
struct FM2OpEngine: SynthEngine {
    let name = "FM2Op"
    let subtitle = "2-op FM synth"
    let isTonal = true
    let group: String? = "FM"

    let defaultParams: [String: Double] = [
        // ... unchanged ...
    ]
    // ... rest unchanged ...
}
```

- [ ] **Step 2: Verify the build still passes**

Run: `swift build`
Expected: no errors.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/FM2OpEngine.swift
git commit -m "feat: tag FM2Op with group=\"FM\" for engine pulldown nesting"
```

---

## Task 3: Create `FM4OpEngine` skeleton

Goal: a compilable, registered engine that returns silence so we can write tests against it incrementally.

**Files:**
- Create: `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`
- Modify: `Sources/GroovyBox/SynthEngines/SynthEngine.swift`

- [ ] **Step 1: Create the engine file with metadata + silent render**

Create `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`:

```swift
import Accelerate
import Foundation

struct FM4OpEngine: SynthEngine {
    let name = "FM4Op"
    let subtitle = "4-op FM synth"
    let isTonal = true
    let group: String? = "FM"

    // Filled in across subsequent tasks. Empty for now -- engine returns silence.
    let defaultParams: [String: Double] = [:]
    let paramRanges: [String: ClosedRange<Double>] = [:]
    let discreteParams: [String: [String]] = [:]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        return [Float](repeating: 0, count: sampleCount)
    }
}
```

- [ ] **Step 2: Register in `SynthEngines.all`**

Edit `Sources/GroovyBox/SynthEngines/SynthEngine.swift`, append `FM4OpEngine()` to the `all` array after `FM2OpEngine()`:

```swift
enum SynthEngines {
    static let all: [any SynthEngine] = [
        PitchSweepDrum(),
        DualOscNoise(),
        MetallicPartials(),
        LayeredTransient(),
        KarplusStrongEngine(),
        ModalEngine(),
        FM2OpEngine(),
        FM4OpEngine(),
        WaveguideEngine(),
        VosimEngine(),
        PulsarEngine(),
        StochasticEngine(),
        PhaseDistEngine(),
        ScannedEngine()
    ]

    static let defaultEngines: [String: any SynthEngine] = [
        // ... unchanged ...
    ]
}
```

- [ ] **Step 3: Verify build + run still works**

Run: `swift build`
Expected: no errors.

Run: `swift run` (briefly, just to confirm the app launches; quit with Cmd+Q after the window appears).
Expected: window opens, no crash. The `FM4Op` entry is now picked up but won't render anything yet (silence).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/FM4OpEngine.swift Sources/GroovyBox/SynthEngines/SynthEngine.swift
git commit -m "feat: register FM4OpEngine skeleton in SynthEngines.all"
```

---

## Task 4: Define defaults, ranges, and discrete labels

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`
- Create: `Tests/GroovyBoxTests/FM4OpTests.swift`

- [ ] **Step 1: Write the failing parameter-count test**

Create `Tests/GroovyBoxTests/FM4OpTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("FM 4-Op Engine Tests")
struct FM4OpTests {

    let engine = FM4OpEngine()

    @Test("FM4Op has 28 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 28)
        #expect(engine.paramRanges.count == 28)
    }
}
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `swift test --filter FM4OpTests.paramCount`
Expected: FAIL -- defaultParams has 0 entries, expected 28.

- [ ] **Step 3: Fill in `defaultParams`, `paramRanges`, and `discreteParams`**

Replace the empty dictionaries in `FM4OpEngine.swift`:

```swift
let defaultParams: [String: Double] = [
    "fm_algo": 1, "fm_pitch": 110, "fm_drive": 2.0, "fm_hp": 30,
    "op1_freq": 1.0, "op1_wave": 0, "op1_level": 1.0,
    "op1_attack": 0.002, "op1_decay": 0.5, "op1_feedback": 0,
    "op2_freq": 1.0, "op2_wave": 0, "op2_level": 0.85,
    "op2_attack": 0.001, "op2_decay": 0.18, "op2_feedback": 0,
    "op3_freq": 3.0, "op3_wave": 0, "op3_level": 0.6,
    "op3_attack": 0.001, "op3_decay": 0.08, "op3_feedback": 0,
    "op4_freq": 7.0, "op4_wave": 0, "op4_level": 0.4,
    "op4_attack": 0.001, "op4_decay": 0.04, "op4_feedback": 0.5
]

let paramRanges: [String: ClosedRange<Double>] = [
    "fm_algo": 1...8, "fm_pitch": 40...2000, "fm_drive": 0.5...11, "fm_hp": 20...400,
    "op1_freq": 0.5...16, "op1_wave": 0...7, "op1_level": 0...1,
    "op1_attack": 0.001...0.5, "op1_decay": 0.01...2, "op1_feedback": 0...1,
    "op2_freq": 0.5...16, "op2_wave": 0...7, "op2_level": 0...1,
    "op2_attack": 0.001...0.5, "op2_decay": 0.01...2, "op2_feedback": 0...1,
    "op3_freq": 0.5...16, "op3_wave": 0...7, "op3_level": 0...1,
    "op3_attack": 0.001...0.5, "op3_decay": 0.01...2, "op3_feedback": 0...1,
    "op4_freq": 0.5...16, "op4_wave": 0...7, "op4_level": 0...1,
    "op4_attack": 0.001...0.5, "op4_decay": 0.01...2, "op4_feedback": 0...1
]

let discreteParams: [String: [String]] = [
    "fm_algo": [
        "1: 4->3->2->1",
        "2: (4,3)->2->1",
        "3: 4->3->1, 2->1",
        "4: 4->3, 2->1",
        "5: 4->1, 3->1, 2->1",
        "6: 4->3, +1+2+3",
        "7: 3->2, +1+2+4",
        "8: 1+2+3+4"
    ],
    "op1_wave": Self.waveformLabels,
    "op2_wave": Self.waveformLabels,
    "op3_wave": Self.waveformLabels,
    "op4_wave": Self.waveformLabels
]

private static let waveformLabels: [String] = [
    "Sine", "Half Sine", "Abs Sine", "Quarter Sine",
    "Alt Sine", "Sine Sq", "Half Sine Sq", "Abs Sine Sq"
]
```

- [ ] **Step 4: Run the test and verify it passes**

Run: `swift test --filter FM4OpTests.paramCount`
Expected: PASS.

- [ ] **Step 5: Add the `paramNames` test**

Add to `FM4OpTests.swift`:

```swift
@Test("FM4Op has correct parameter names")
func paramNames() {
    let keys = Set(engine.defaultParams.keys)
    #expect(keys.contains("fm_algo"))
    #expect(keys.contains("fm_pitch"))
    #expect(keys.contains("fm_drive"))
    #expect(keys.contains("fm_hp"))
    for op in 1...4 {
        for suffix in ["_freq", "_wave", "_level", "_attack", "_decay", "_feedback"] {
            #expect(keys.contains("op\(op)\(suffix)"),
                    "missing op\(op)\(suffix)")
        }
    }
}
```

- [ ] **Step 6: Run the new test**

Run: `swift test --filter FM4OpTests.paramNames`
Expected: PASS.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/FM4OpEngine.swift Tests/GroovyBoxTests/FM4OpTests.swift
git commit -m "feat: define FM4Op param defaults, ranges, and discrete labels"
```

---

## Task 5: Add static routing tables + topology test

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`
- Modify: `Tests/GroovyBoxTests/FM4OpTests.swift`

- [ ] **Step 1: Write the failing topology test**

Add to `FM4OpTests.swift`:

```swift
@Test("Algorithm edges are topological (src > tgt)")
func algoEdgesAreTopological() {
    for (algoIdx, edges) in FM4OpEngine.algoEdges.enumerated() {
        for edge in edges {
            #expect(edge.src > edge.tgt,
                    "Algo \(algoIdx + 1): edge \(edge.src)->\(edge.tgt) violates topological order")
        }
    }
    #expect(FM4OpEngine.algoEdges.count == 8)
    #expect(FM4OpEngine.algoCarriers.count == 8)
}
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `swift test --filter FM4OpTests.algoEdgesAreTopological`
Expected: FAIL with "Cannot find 'algoEdges' in scope" (the static fields don't exist yet).

- [ ] **Step 3: Add the routing tables to FM4OpEngine**

In `FM4OpEngine.swift`, change visibility to `static internal` so the test can read them, and add inside the struct:

```swift
// MARK: - Algorithm routing tables
//
// algoEdges[algo - 1] = list of (src, tgt) op-index pairs (1-based).
// Empty list = pure additive (algo 8).
// Invariant: every edge has src > tgt so topological iteration 4->1 is correct.
static let algoEdges: [[(src: Int, tgt: Int)]] = [
    [(4, 3), (3, 2), (2, 1)],   // 1: linear chain
    [(4, 2), (3, 2), (2, 1)],   // 2: stacked mods
    [(4, 3), (3, 1), (2, 1)],   // 3: dual mod path
    [(4, 3), (2, 1)],           // 4: two pairs
    [(4, 1), (3, 1), (2, 1)],   // 5: triple mod, one carrier
    [(4, 3)],                   // 6: one mod, three carriers
    [(3, 2)],                   // 7: mid mod
    []                          // 8: full additive
]

// algoCarriers[algo - 1] = list of op indices whose output sums into the mix.
static let algoCarriers: [[Int]] = [
    [1],          // 1
    [1],          // 2
    [1],          // 3
    [1, 3],       // 4
    [1],          // 5
    [1, 2, 3],    // 6
    [1, 2, 4],    // 7
    [1, 2, 3, 4]  // 8
]
```

- [ ] **Step 4: Run the test and verify it passes**

Run: `swift test --filter FM4OpTests.algoEdgesAreTopological`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/FM4OpEngine.swift Tests/GroovyBoxTests/FM4OpTests.swift
git commit -m "feat: add FM4Op algorithm routing tables with topology test"
```

---

## Task 6: Implement the render loop

This is the largest task. It writes the full per-sample render including envelopes, the topological op walk, edge-driven phase modulation, self-feedback, and the output stage.

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/FM4OpEngine.swift`
- Modify: `Tests/GroovyBoxTests/FM4OpTests.swift`

- [ ] **Step 1: Write the failing "renders audio" test**

Add to `FM4OpTests.swift`:

```swift
@Test("FM4Op renders non-silent output with default params")
func rendersAudio() {
    let output = engine.render(sampleCount: 22050, sampleRate: 44100,
                               params: engine.defaultParams)
    #expect(output.count == 22050)
    let peak = output.map { abs($0) }.max() ?? 0
    #expect(peak > 0.01, "Default patch should be audible")
    let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
    #expect(!hasNaN, "Output must not contain NaN or Inf")
}
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `swift test --filter FM4OpTests.rendersAudio`
Expected: FAIL -- the skeleton render returns silence, peak is 0.

- [ ] **Step 3: Replace the silent render with the real one**

In `FM4OpEngine.swift`, replace the `render(...)` body and add the `fmWaveform` + `buildEnv` helpers below it:

```swift
func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
    let sr = Float(sampleRate)
    let n = sampleCount
    let twoPi = Float.pi * 2

    // Shared params
    let algo = max(1, min(8, Int(params["fm_algo"] ?? 1)))
    let pitch = Float(params["note_hz"] ?? params["fm_pitch"] ?? 110)
    let drive = Float(params["fm_drive"] ?? 2.0)
    let hpFreq = Float(params["fm_hp"] ?? 30)

    // Per-op params, indexed 0..3 (op1..op4)
    var opFreq = [Float](repeating: 1, count: 4)
    var opWave = [Int](repeating: 0, count: 4)
    var opLevel = [Float](repeating: 1, count: 4)
    var opAttack = [Float](repeating: 0.002, count: 4)
    var opDecay = [Float](repeating: 0.3, count: 4)
    var opFb = [Float](repeating: 0, count: 4)

    for k in 0..<4 {
        let op = k + 1
        opFreq[k] = Float(params["op\(op)_freq"] ?? 1.0)
        opWave[k] = max(0, min(7, Int(params["op\(op)_wave"] ?? 0)))
        opLevel[k] = Float(params["op\(op)_level"] ?? 1.0)
        opAttack[k] = Float(max(params["op\(op)_attack"] ?? 0.002, 0.0001))
        opDecay[k] = Float(max(params["op\(op)_decay"] ?? 0.3, 0.0001))
        opFb[k] = Float(params["op\(op)_feedback"] ?? 0)
    }

    // Per-op envelopes (attack ramp * exp decay), built once before the sample loop
    let env: [[Float]] = (0..<4).map { k in
        buildEnv(attack: opAttack[k], decay: opDecay[k],
                 n: n, sr: sr, sampleRate: sampleRate)
    }

    // Per-op phase increments per sample
    let dPhase: [Float] = (0..<4).map { k in twoPi * pitch * opFreq[k] / sr }

    // State
    var phase = [Float](repeating: 0, count: 4)
    var prev = [Float](repeating: 0, count: 4)
    var sig = [Float](repeating: 0, count: n)

    let edges = Self.algoEdges[algo - 1]
    let carriers = Self.algoCarriers[algo - 1]

    for i in 0..<n {
        var out = [Float](repeating: 0, count: 4)

        // Compute ops in topological order 4 -> 3 -> 2 -> 1
        for opIdx in stride(from: 4, through: 1, by: -1) {
            var phaseIn = phase[opIdx - 1]

            // Self-feedback: previous-sample output feeds back into phase
            phaseIn += prev[opIdx - 1] * opFb[opIdx - 1] * twoPi

            // Incoming modulation from any edges that target this op
            for e in edges where e.tgt == opIdx {
                phaseIn += out[e.src - 1] * opLevel[e.src - 1] * twoPi
            }

            let s = fmWaveform(phaseIn, opWave[opIdx - 1])
            out[opIdx - 1] = s * env[opIdx - 1][i]
        }

        prev = out

        // Sum carriers
        var sample: Float = 0
        for c in carriers { sample += out[c - 1] * opLevel[c - 1] }
        sig[i] = sample

        // Advance phases
        for k in 0..<4 { phase[k] += dPhase[k] }
    }

    // Output stage (CLAUDE.md invariant: normalise before saturation)
    var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
    hp.processInPlace(&sig, count: n)
    normalize(&sig)
    asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

    var scale: Float = 0.45
    sig.withUnsafeMutableBufferPointer { buf in
        vDSP_vsmul(buf.baseAddress!, 1, &scale, buf.baseAddress!, 1, vDSP_Length(n))
    }

    return sig
}

/// 8 sine-derived waveforms (TX81Z-inspired). Indices 0..3 match FM2Op so
/// presets that ever migrate keep their character on those slots.
private func fmWaveform(_ phase: Float, _ wave: Int) -> Float {
    let s = sin(phase)
    switch wave {
    case 1: return max(0, s)                                        // half sine
    case 2: return abs(s)                                           // abs sine
    case 3: return max(0, sin(phase * 2))                           // quarter sine
    case 4:                                                          // alt sine
        let two = sin(phase * 2)
        let p = phase.truncatingRemainder(dividingBy: 2 * .pi)
        let pp = p < 0 ? p + 2 * .pi : p
        return pp < .pi ? two : 0
    case 5: return s * s                                             // sine squared
    case 6:
        let h = max(Float(0), s)
        return h * h                                                 // half sine squared
    case 7:
        let a = abs(s)
        return a * a                                                 // abs sine squared
    default: return s                                                // sine
    }
}

/// Build a per-op AD envelope: attack ramp clamped to [0,1] times exp decay.
/// Same vDSP pattern FM2Op uses, just per-op.
private func buildEnv(attack: Float, decay: Float, n: Int,
                       sr: Float, sampleRate: Int) -> [Float] {
    var decayEnv = [Float](repeating: 0, count: n)
    expDecayEnvelope(into: &decayEnv, count: n, decay: decay, sampleRate: sampleRate)

    var attackRamp = [Float](repeating: 0, count: n)
    var rampStart: Float = 0
    var rampStep: Float = 1.0 / (sr * attack)
    vDSP_vramp(&rampStart, &rampStep, &attackRamp, 1, vDSP_Length(n))

    var clipLo: Float = 0, clipHi: Float = 1
    var attackEnv = [Float](repeating: 0, count: n)
    vDSP_vclip(&attackRamp, 1, &clipLo, &clipHi, &attackEnv, 1, vDSP_Length(n))

    var env = [Float](repeating: 0, count: n)
    decayEnv.withUnsafeBufferPointer { pd in
        attackEnv.withUnsafeBufferPointer { pa in
            vDSP_vmul(pa.baseAddress!, 1, pd.baseAddress!, 1, &env, 1, vDSP_Length(n))
        }
    }
    return env
}
```

- [ ] **Step 4: Run the rendersAudio test and verify it passes**

Run: `swift test --filter FM4OpTests.rendersAudio`
Expected: PASS.

- [ ] **Step 5: Run the full FM4OpTests suite to confirm nothing else regressed**

Run: `swift test --filter FM4OpTests`
Expected: all 4 tests pass (paramCount, paramNames, algoEdgesAreTopological, rendersAudio).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/FM4OpEngine.swift Tests/GroovyBoxTests/FM4OpTests.swift
git commit -m "feat: implement FM4Op render loop with topological op walk"
```

---

## Task 7: Coverage tests for algorithms, waveforms, feedback, pitch

**Files:**
- Modify: `Tests/GroovyBoxTests/FM4OpTests.swift`

- [ ] **Step 1: Add the all-algorithms test**

```swift
@Test("All 8 algorithms render audibly")
func allAlgosRender() {
    for algo in 1...8 {
        var params = engine.defaultParams
        params["fm_algo"] = Double(algo)
        let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
        #expect(output.count == 4410, "Algo \(algo) wrong count")
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Algo \(algo) silent")
        let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Algo \(algo) produced NaN/Inf")
    }
}
```

Run: `swift test --filter FM4OpTests.allAlgosRender`
Expected: PASS.

- [ ] **Step 2: Add the algorithm-difference test**

```swift
@Test("Linear chain (algo 1) and full additive (algo 8) produce different output")
func algoDifference() {
    var chainParams = engine.defaultParams
    chainParams["fm_algo"] = 1
    let chain = engine.render(sampleCount: 22050, sampleRate: 44100, params: chainParams)

    var additiveParams = engine.defaultParams
    additiveParams["fm_algo"] = 8
    let additive = engine.render(sampleCount: 22050, sampleRate: 44100, params: additiveParams)

    var diff: Float = 0
    for i in 0..<min(chain.count, additive.count) {
        diff += abs(chain[i] - additive[i])
    }
    #expect(diff > 50.0,
            "Algo 1 (linear chain) and algo 8 (additive) should produce audibly different signals")
}
```

Run: `swift test --filter FM4OpTests.algoDifference`
Expected: PASS.

- [ ] **Step 3: Add the all-waveforms test**

```swift
@Test("All 8 waveforms render without crashing")
func allWaveforms() {
    for wave in 0...7 {
        var params = engine.defaultParams
        // Apply same waveform to all four ops so the change actually affects output
        for op in 1...4 { params["op\(op)_wave"] = Double(wave) }
        let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
        #expect(output.count == 4410, "Wave \(wave) wrong count")
        let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Wave \(wave) produced NaN/Inf")
    }
}
```

Run: `swift test --filter FM4OpTests.allWaveforms`
Expected: PASS.

- [ ] **Step 4: Add the waveform-difference test**

```swift
@Test("Different waveforms produce different output")
func waveformDifference() {
    var sineParams = engine.defaultParams
    for op in 1...4 { sineParams["op\(op)_wave"] = 0 }
    let sine = engine.render(sampleCount: 22050, sampleRate: 44100, params: sineParams)

    var absParams = engine.defaultParams
    for op in 1...4 { absParams["op\(op)_wave"] = 2 }
    let absSine = engine.render(sampleCount: 22050, sampleRate: 44100, params: absParams)

    var diff: Float = 0
    for i in 0..<min(sine.count, absSine.count) {
        diff += abs(sine[i] - absSine[i])
    }
    #expect(diff > 10.0,
            "Sine and abs sine waveforms should produce audibly different output")
}
```

Run: `swift test --filter FM4OpTests.waveformDifference`
Expected: PASS.

- [ ] **Step 5: Add the note_hz test**

```swift
@Test("note_hz overrides fm_pitch and changes output")
func noteHzAffectsOutput() {
    var lowParams = engine.defaultParams
    lowParams["note_hz"] = 110
    let low = engine.render(sampleCount: 22050, sampleRate: 44100, params: lowParams)

    var highParams = engine.defaultParams
    highParams["note_hz"] = 440
    let high = engine.render(sampleCount: 22050, sampleRate: 44100, params: highParams)

    var diff: Float = 0
    for i in 0..<min(low.count, high.count) {
        diff += abs(low[i] - high[i])
    }
    #expect(diff > 50.0,
            "note_hz=110 and note_hz=440 should produce audibly different output")
}
```

Run: `swift test --filter FM4OpTests.noteHzAffectsOutput`
Expected: PASS.

- [ ] **Step 6: Add the feedback-changes-output test**

```swift
@Test("op4_feedback in algo 1 changes output")
func feedbackChangesOutput() {
    var noFb = engine.defaultParams
    noFb["fm_algo"] = 1
    noFb["op4_feedback"] = 0
    let dry = engine.render(sampleCount: 22050, sampleRate: 44100, params: noFb)

    var fbParams = engine.defaultParams
    fbParams["fm_algo"] = 1
    fbParams["op4_feedback"] = 0.8
    let wet = engine.render(sampleCount: 22050, sampleRate: 44100, params: fbParams)

    var diff: Float = 0
    for i in 0..<min(dry.count, wet.count) {
        diff += abs(dry[i] - wet[i])
    }
    #expect(diff > 20.0,
            "Op4 self-feedback should change the output spectrum measurably")
}
```

Run: `swift test --filter FM4OpTests.feedbackChangesOutput`
Expected: PASS.

- [ ] **Step 7: Add the clamping tests**

```swift
@Test("Out-of-range fm_algo clamps without crash")
func algoIndexClamped() {
    for algoVal in [-1.0, 0.0, 9.0, 99.0] {
        var params = engine.defaultParams
        params["fm_algo"] = algoVal
        let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
        #expect(output.count == 4410)
        let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Out-of-range algo \(algoVal) produced NaN/Inf")
    }
}

@Test("Out-of-range op_wave clamps without crash")
func waveformIndexClamped() {
    for waveVal in [-5.0, 8.0, 99.0] {
        var params = engine.defaultParams
        for op in 1...4 { params["op\(op)_wave"] = waveVal }
        let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params)
        #expect(output.count == 4410)
        let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Out-of-range wave \(waveVal) produced NaN/Inf")
    }
}
```

Run: `swift test --filter FM4OpTests.algoIndexClamped`
Expected: PASS.

Run: `swift test --filter FM4OpTests.waveformIndexClamped`
Expected: PASS.

- [ ] **Step 8: Run the full FM4Op suite**

Run: `swift test --filter FM4OpTests`
Expected: all 12 tests pass (paramCount, paramNames, algoEdgesAreTopological, rendersAudio, allAlgosRender, algoDifference, allWaveforms, waveformDifference, noteHzAffectsOutput, feedbackChangesOutput, algoIndexClamped, waveformIndexClamped).

- [ ] **Step 9: Commit**

```bash
git add Tests/GroovyBoxTests/FM4OpTests.swift
git commit -m "test: cover FM4Op algorithms, waveforms, feedback, pitch, clamping"
```

---

## Task 8: Update `SoundEditor.stageOrder` for op3 / op4

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`

- [ ] **Step 1: Append `op3` and `op4` to `stageOrder`**

In `Sources/GroovyBox/Views/SoundEditor.swift` around line 160, change:

```swift
private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                 "fm", "op1", "op2", "wg", "vo", "pu", "st", "pd", "sc",
                                 "click", "sub", "pitch", "ks", "lp",
                                 "drive", "fold", "asym", "hp"]
```

to:

```swift
private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                 "fm", "op1", "op2", "op3", "op4", "wg", "vo", "pu", "st", "pd", "sc",
                                 "click", "sub", "pitch", "ks", "lp",
                                 "drive", "fold", "asym", "hp"]
```

- [ ] **Step 2: Build, run the app, and verify the SoundEditor layout for FM4Op**

Run: `swift run`

Then in the running app:
1. Click any track to select it.
2. In the editor, open the **ENGINE** pulldown and pick **FM4 Op** (after Task 9 lands the nested menu, it will be under "FM"; for now it's a flat entry).
3. Open the SOUND tab.
4. Verify the rows appear in this order: `[FM]`, `[OP1]`, `[OP2]`, `[OP3]`, `[OP4]`, then any output-stage rows.

Expected: five sections in 1→2→3→4 order, six knobs/menus per op-row.

- [ ] **Step 3: Quit the app and run all tests once more as a regression check**

Run: `swift test`
Expected: full test suite passes.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift
git commit -m "feat: render FM4Op op3 / op4 stages in SoundEditor"
```

---

## Task 9: Nested "FM" sub-menu in `EditorPanel.engineMenu`

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

- [ ] **Step 1: Replace the flat ForEach with a partition + nested rendering**

In `Sources/GroovyBox/Views/EditorPanel.swift`, find `engineMenu` (around line 366) and replace its body:

```swift
@ViewBuilder
private var engineMenu: some View {
    let allEngines = SynthEngines.all
    let ungrouped = allEngines.filter { $0.group == nil }
    let groupNames = uniqueGroupNames(in: allEngines)

    Menu {
        ForEach(Array(ungrouped.enumerated()), id: \.offset) { _, engine in
            engineButton(engine)
        }
        if !groupNames.isEmpty && !ungrouped.isEmpty {
            Divider()
        }
        ForEach(groupNames, id: \.self) { groupName in
            let members = allEngines.filter { $0.group == groupName }
            Menu(groupName) {
                ForEach(Array(members.enumerated()), id: \.offset) { _, engine in
                    engineButton(engine)
                }
            }
        }
    } label: {
        pulldownLabel(prefix: "ENGINE",
                      value: humanise(patternView.engineName(for: selectedTrack)))
    }
    .menuStyle(.button)
    .buttonStyle(.plain)
    .fixedSize()
    .accessibilityLabel("Select synth engine")
}

/// Collect unique group names in encounter order so the pulldown list is stable.
private func uniqueGroupNames(in engines: [any SynthEngine]) -> [String] {
    var seen: Set<String> = []
    var ordered: [String] = []
    for engine in engines {
        guard let g = engine.group else { continue }
        if seen.insert(g).inserted { ordered.append(g) }
    }
    return ordered
}

@ViewBuilder
private func engineButton(_ engine: any SynthEngine) -> some View {
    Button {
        onEngineChanged?(selectedTrack, engine)
    } label: {
        Label {
            HStack {
                Text(humanise(engine.name))
                Text("-- \(engine.subtitle)")
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: engine.isTonal ? "pianokeys" : "drum")
        }
    }
}
```

- [ ] **Step 2: Build the app**

Run: `swift build`
Expected: no errors.

- [ ] **Step 3: Run the app and verify the nested menu**

Run: `swift run`

Then:
1. Click any track to select it.
2. Open the **ENGINE** pulldown.
3. Verify the layout: ungrouped engines (Pitch Sweep Drum, Dual Osc Noise, Metallic Partials, Layered Transient, Karplus Strong, Modal, Waveguide, VOSIM, Pulsar, Stochastic, Phase Dist, Scanned), a **divider**, then an **FM ▶** entry that opens a sub-menu containing **FM2 Op** and **FM4 Op**.
4. Hover over **FM** -- the sub-menu should slide out with both FM engines and the tonal piano-keys icon on each.
5. Pick **FM4 Op** -- the pulldown's main label should now read "ENGINE  FM4 Op".

Expected: nested menu works, selection updates correctly.

- [ ] **Step 4: Quit, run tests as regression check**

Run: `swift test`
Expected: full test suite passes (no UI tests, but compile-correctness regression check).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "feat: nest FM2Op and FM4Op under FM sub-menu in engine pulldown"
```

---

## Task 10: Documentation updates

**Files:**
- Modify: `docs/engines/SYNTH_ENGINES.md`
- Modify: `docs/engines/NEW_SYNTH_ENGINES.md`
- Modify: `TODO.md`
- Modify: `README.md` (if it enumerates engines)

- [ ] **Step 1: Add the FM4Op section to `docs/engines/SYNTH_ENGINES.md`**

Insert immediately after the existing FM2Op section (after the line that closes the FM2Op param table -- look for the `op2_feedback` row, then the trailing `---` separator):

```markdown
### FM4Op -- 4-Operator FM Synthesis

**Technique:** Inspired-by-TX81Z 4-op FM. Four operators with independent
frequency ratios, waveforms, AD envelopes, and self-feedback. Eight static
routing graphs cover the timbral range from linear-chain bass through
parallel-additive bell. Operators iterate in topological order 4 → 1 each
sample so source ops are always available when consumed.

**Algorithms (8):**
| # | Edges | Carriers | Sound |
|---|---|---|---|
| 1 | 4->3, 3->2, 2->1 | {1} | Linear chain -- brightest serial FM, brassy / lead |
| 2 | 4->2, 3->2, 2->1 | {1} | Stacked mods -- two mods sum into Op2 then chain |
| 3 | 4->3, 3->1, 2->1 | {1} | Dual mod path -- thick / detuned-feeling |
| 4 | 4->3, 2->1 | {1, 3} | Two pairs -- DX7 EP gesture |
| 5 | 4->1, 3->1, 2->1 | {1} | Triple mod, one carrier -- dense |
| 6 | 4->3 | {1, 2, 3} | One mod, three carriers -- additive + sparkle |
| 7 | 3->2 | {1, 2, 4} | Mid mod -- single-mod, three-carrier |
| 8 | (none) | {1,2,3,4} | Full additive -- bell, organ cluster |

**Waveforms (per operator, 8):**
| # | Waveform | Character |
|---|---|---|
| 0 | Sine | Pure |
| 1 | Half Sine | Bright, odd harmonics |
| 2 | Abs Sine | Octave up, even harmonics |
| 3 | Quarter Sine | Sharp, very bright |
| 4 | Alt Sine | PWM character |
| 5 | Sine Sq | Mellow, smoothed |
| 6 | Half Sine Sq | Soft odd-harmonic |
| 7 | Abs Sine Sq | Soft octave up |

**Parameters (28):**
| Parameter | Range | Default | Description |
|---|---|---|---|
| fm_algo | 1-8 | 1 | Algorithm |
| fm_pitch | 40-2000 | 110 | Base pitch (Hz, overridden by note_hz) |
| fm_drive | 0.5-11 | 2.0 | Output saturation |
| fm_hp | 20-400 | 30 | Highpass cutoff (Hz) |
| op{1..4}_freq | 0.5-16 | 1.0 / 1.0 / 3.0 / 7.0 | Pitch ratio |
| op{1..4}_wave | 0-7 | 0 | Waveform |
| op{1..4}_level | 0-1 | 1.0 / 0.85 / 0.6 / 0.4 | Output / mod-depth level |
| op{1..4}_attack | 0.001-0.5 | 0.002 / 0.001 / 0.001 / 0.001 | Attack ramp (s) |
| op{1..4}_decay | 0.01-2 | 0.5 / 0.18 / 0.08 / 0.04 | Exp decay (s) |
| op{1..4}_feedback | 0-1 | 0 / 0 / 0 / 0.5 | Self-feedback |

Default patch: algo 1 linear chain, cascading decays (Op4 fastest), Op4
self-feedback at 0.5. Sound: punchy "Solid Bass" / "Lately Bass" archetype --
metallic attack click decaying into a clean fundamental.

---
```

- [ ] **Step 2: Mark the 4-op portion DONE in `docs/engines/NEW_SYNTH_ENGINES.md`**

Find the heading `### 1. [DONE] FM -- 2-Operator Frequency Modulation (4-Op planned)` and:

1. Change the heading to `### 1. [DONE] FM -- 2-Operator and 4-Operator Frequency Modulation`.
2. Remove the now-stale 4-operator subsection (`**Algorithms (4-operator):**`, `**Signal chain (4-operator, adds to above):**`, and `**Additional parameters (4-operator, 4 extra):**`). The 4-op spec lives in `SYNTH_ENGINES.md` now and the old "2 algorithms" / "4 extra params" proposal contradicts what shipped.
3. Leave the 2-op portion of the entry intact.

- [ ] **Step 3: Update `TODO.md`**

In `TODO.md`:

1. Find the bullet `- [ ] FM 4-operator engine -- extend 2-op with DX7-style algorithms, full TX81Z 8 waveforms, engine grouping sub-menu` under "v0.7 -- Native UI + Liquid Glass" and **remove** it.
2. Add a new bullet at the top of the "## Done (post-v0.6)" section (before the most-recent existing entry):

```markdown
- [x] **FM 4-operator engine** -- new `FM4OpEngine` alongside `FM2OpEngine`. 8 TX81Z-inspired routing algorithms, 8 sine-derived waveforms per op, per-op AD envelopes and self-feedback, default patch tuned to a "Solid Bass" / "Lately Bass" archetype (algo 1 linear chain, cascading decays, Op4 self-feedback). Engine pulldown gains a nested "FM" sub-menu via a new optional `group: String?` field on the `SynthEngine` protocol; FM2Op stays alongside FM4Op so older / smaller iPads (post-v1.0) can pick the cheaper engine. SoundEditor renders the engine as five rows (FM / OP1 / OP2 / OP3 / OP4) via a one-line `stageOrder` extension. Spec: `docs/plans/2026-05-02-fm4op-engine-design.md`. (2026-05-02)
```

- [ ] **Step 4: Bump engine count in `README.md` if enumerated**

Run: `grep -n "engine\|synth" README.md | head -20`

If the README mentions an engine count (e.g. "13 synth engines"), bump it to 14. If no count is mentioned, skip this step.

- [ ] **Step 5: Verify the docs build cleanly (visual check)**

The docs are markdown -- no build step. Open `docs/engines/SYNTH_ENGINES.md` and `TODO.md` in any markdown viewer / preview to confirm the tables render correctly.

- [ ] **Step 6: Run the full test suite as a final regression check**

Run: `swift test`
Expected: full test suite passes.

- [ ] **Step 7: Commit**

```bash
git add docs/engines/SYNTH_ENGINES.md docs/engines/NEW_SYNTH_ENGINES.md TODO.md README.md
git commit -m "docs: document FM4Op engine in SYNTH_ENGINES, mark TODO done"
```

---

## Done

After Task 10 you'll have:

- A new 14th engine, `FM4OpEngine`, registered and selectable via the editor's nested `FM ▶` sub-menu.
- 11 unit tests verifying parameters, every algorithm, every waveform, feedback, pitch, and clamping.
- The SoundEditor rendering FM4Op as 5 rows (FM / OP1-4) in the right order.
- Docs in sync: `SYNTH_ENGINES.md` documents the engine, `NEW_SYNTH_ENGINES.md` retires the obsolete 4-op proposal, `TODO.md` records completion.
- Zero changes to FM2Op's behaviour (older / smaller iPads keep the cheap engine via the v1.0 NavigationSplitView work).
