# Typed Effect Parameters Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Eliminate the race condition between UI and audio threads on `[String: Double]` parameter dicts by replacing them with typed stored `Float`/`Bool`/`Int` properties on every effect. Fixes the `BusCompressor` startup crash and the same class of bug in 16 other effects.

**Architecture:** Additive protocol migration. Phase 1 adds new API (`updateParams(_:)` + `process(...)` without `params:`) alongside the existing dict-based API via protocol-extension defaults -- nothing breaks. Phase 2 migrates all 17 effects to implement the new API. Phase 3 switches containers and UI callers to the new API. Phase 4 removes the old API. Phase 5 adds stress tests.

**Tech Stack:** Swift 6, Swift Testing. The safety argument rests on ARM64-atomic aligned `Float`/`Bool`/`Int32` loads and stores: individual stored-property assignments on a class are atomic at the hardware level.

**Spec:** `docs/plans/2026-04-17-typed-effect-params-design.md`

---

## Pre-flight

Nine tasks. All on `main`. Each task commits, and the full test suite should be green at each task boundary. No push until the end.

**Migration template (for every effect, same recipe):**

Given an effect that today looks like:

```swift
class SomeEffect: SomeProtocol {
    let name = "X"
    var bypass = false
    let defaultParams: [String: Double] = [
        "key_a": 1.0, "key_b": 2.0, // ...
    ]

    // ...internal state...

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let a = Float(params["key_a"] ?? 1.0)
        let b = max(Float(params["key_b"] ?? 2.0), 0.1)
        // ...DSP reads a and b...
    }
}
```

Transform to:

```swift
class SomeEffect: SomeProtocol {
    let name = "X"
    var bypass = false
    let defaultParams: [String: Double] = [
        "key_a": 1.0, "key_b": 2.0, // ...
    ]

    // NEW: one stored property per param, initialised to the same
    // default as in defaultParams. All Float (or Int/Bool as
    // appropriate), aligned so their single-word stores are atomic
    // on ARM64.
    private var a: Float = 1.0
    private var b: Float = 2.0

    // ...internal state unchanged...

    // NEW: UI-thread setter. Dict-to-typed unpack, with the same
    // clamps / fallbacks that previously lived inside process().
    func updateParams(_ params: [String: Double]) {
        a = Float(params["key_a"] ?? 1.0)
        b = max(Float(params["key_b"] ?? 2.0), 0.1)
    }

    // NEW: audio-thread process(), no params arg. Take a local
    // snapshot of each typed field so the buffer sees a coherent
    // view even if the UI thread writes mid-buffer.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let a = self.a
        let b = self.b
        // ...DSP reads local a and b...
    }

    // LEGACY: keep the old signature for now (Phase 2 leaves it in
    // place); it will be removed in Phase 4. During Phase 2 it simply
    // forwards to the new API for any caller that still passes a dict.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
```

**Key rules when applying the template:**

1. Match each `params["key"] ?? default` expression to a single stored property of the matching type (`Float`, `Int`, or `Bool`).
2. Move any clamping or coercion (`max`, `min`, `Int(...)`, `> 0.5` for bools) from `process` into `updateParams`. `process` reads the stored value as-is.
3. Stored-property defaults MUST match the `defaultParams` dict defaults -- verify key by key.
4. DO NOT change the effect's DSP logic. This refactor is purely mechanical; any behavioural drift is a bug.
5. Do NOT remove `defaultParams` -- the UI still uses it to seed knobs.
6. Leave the effect's pre-existing internal state (`envelope`, `lpState`, buffers, etc.) exactly where it was. Private stored params are additions, not replacements for state.

---

### Task 1: Add new protocol methods with additive defaults

**Files:**
- Modify: `Sources/GroovyBox/DSP/MasterBusEffect.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`

All three protocols gain:
- `func updateParams(_ params: [String: Double])` -- default no-op so existing effects still compile.
- `func process(left:right:frameCount:sampleRate:)` (no `params`) -- default that just calls the existing dict-based `process` with an empty dict. Harmless for now because containers still use the dict-based signature. The compile is unaffected.

- [ ] **Step 1: MasterBusEffect protocol**

Replace the existing contents of `Sources/GroovyBox/DSP/MasterBusEffect.swift` with:

```swift
import Foundation

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// UI-thread entry point. Unpacks dict into typed stored fields.
    /// Default no-op allows effects to migrate one at a time.
    func updateParams(_ params: [String: Double])

    /// Audio-thread entry point. Reads typed fields directly.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    /// Legacy dict-based entry point. Default forwards to the new API
    /// via updateParams + new process. Removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
}

extension MasterBusEffect {
    func updateParams(_ params: [String: Double]) {}

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate,
                params: [:])
    }
}
```

- [ ] **Step 2: ReverbEffect protocol**

Replace the existing contents of `Sources/GroovyBox/DSP/ReverbEffect.swift` with:

```swift
import Foundation

protocol ReverbEffect: AnyObject {
    var name: String { get }

    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])

    func reset()
}

extension ReverbEffect {
    func updateParams(_ params: [String: Double]) {}

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate,
                params: [:])
    }
}

class ReverbProcessor {
    private(set) var type: Int = 0
    var params: [String: Double] = [:]
    private var effect: ReverbEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = FDNReverb(sampleRate: sampleRate)
        case 2: effect = SpringReverb(sampleRate: sampleRate)
        case 3: effect = DiffusionReverb(sampleRate: sampleRate)
        case 4: effect = GranularReverb(sampleRate: sampleRate)
        case 5: effect = PlateReverb(sampleRate: sampleRate)
        case 6: effect = ModalReverb(sampleRate: sampleRate)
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

(The `ReverbProcessor` class is kept untouched in this task; it will be migrated in Task 5.)

- [ ] **Step 3: DelayEffect protocol**

Open `Sources/GroovyBox/DSP/DelayEffect.swift` and apply the same additive pattern: add `updateParams` and the no-params `process` to the protocol, with default implementations in an extension. Leave the existing `DelayProcessor` class untouched. If you are unsure about the file's current shape, read it first and make the minimal additive change that mirrors Task 1 Step 2 above.

- [ ] **Step 4: Build and run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: `Test run with 246 tests in 24 suites passed`. All protocol changes are additive; no effect or test changes.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/DSP/MasterBusEffect.swift \
        Sources/GroovyBox/DSP/ReverbEffect.swift \
        Sources/GroovyBox/DSP/DelayEffect.swift
git commit -m "$(cat <<'EOF'
refactor: additive protocol methods for typed effect params

Part 1 of the typed-params migration. Adds updateParams(_:) and a
no-params process(...) to MasterBusEffect, ReverbEffect, and
DelayEffect protocols. Default implementations keep existing
effects compiling until they migrate individually.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Migrate 6 master bus effects to typed params

**Files:**
- Modify: `Sources/GroovyBox/DSP/BusCompressor.swift`
- Modify: `Sources/GroovyBox/DSP/BusLimiter.swift`
- Modify: `Sources/GroovyBox/DSP/TapeMachine.swift`
- Modify: `Sources/GroovyBox/DSP/TransformerSaturation.swift`
- Modify: `Sources/GroovyBox/DSP/ValveAmplifier.swift`
- Modify: `Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift`

Apply the migration template from Pre-flight to each effect. Leave the legacy `process(..., params:)` method in place at the END of each file; it forwards to the new API. It will be deleted in Task 6.

- [ ] **Step 1: Migrate BusCompressor**

Replace the BusCompressor body with the following. The old `process(..., params:)` method is retained at the end, now forwarding:

```swift
import Foundation
import Accelerate

class BusCompressor: MasterBusEffect {
    let name = "Compressor"
    var bypass = false

    let defaultParams: [String: Double] = [
        "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
        "comp_release": 0, "comp_makeup": 0, "comp_mix": 1.0
    ]

    // Typed params (atomic single-word stores on ARM64)
    private var threshold: Float = -12
    private var ratio: Float = 4
    private var attackMs: Float = 3
    private var releaseMs: Float = 0
    private var makeupDb: Float = 0
    private var mix: Float = 1.0

    // Internal state
    private var envelope: Float = 0
    private var slowEnvelope: Float = 0
    var gainReductionDb: Float = 0

    func updateParams(_ params: [String: Double]) {
        threshold = Float(params["comp_threshold"] ?? -12)
        ratio     = max(Float(params["comp_ratio"] ?? 4), 1)
        attackMs  = max(Float(params["comp_attack"] ?? 3), 0.1)
        releaseMs = Float(params["comp_release"] ?? 0)
        makeupDb  = Float(params["comp_makeup"] ?? 0)
        mix       = Float(params["comp_mix"] ?? 1.0)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let threshold = self.threshold
        let ratio = self.ratio
        let attackMs = self.attackMs
        let releaseMs = self.releaseMs
        let makeupDb = self.makeupDb
        let mix = self.mix

        let sr = Float(sampleRate)
        let attackCoeff = 1 - exp(-1 / (sr * attackMs / 1000))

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

        var dryL = [Float](repeating: 0, count: frameCount)
        var dryR = [Float](repeating: 0, count: frameCount)
        if mix < 0.999 {
            vDSP_mmov(left, &dryL, vDSP_Length(frameCount), 1,
                      vDSP_Length(frameCount), vDSP_Length(frameCount))
            vDSP_mmov(right, &dryR, vDSP_Length(frameCount), 1,
                      vDSP_Length(frameCount), vDSP_Length(frameCount))
        }

        var peakGR: Float = 0
        for i in 0..<frameCount {
            let sidechain = max(abs(left[i]), abs(right[i]))

            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            let dbGain: Float
            if autoRelease {
                let slowCoeff = sidechain > slowEnvelope ? attackCoeff : slowReleaseCoeff
                slowEnvelope += (sidechain - slowEnvelope) * slowCoeff
                let effectiveEnv = max(envelope, slowEnvelope)
                let dbInput = 20 * log10(max(effectiveEnv, 1e-6))
                let dbOver = max(0, dbInput - threshold)
                dbGain = dbOver * (1 - 1 / ratio)
            } else {
                let dbInput = 20 * log10(max(envelope, 1e-6))
                let dbOver = max(0, dbInput - threshold)
                dbGain = dbOver * (1 - 1 / ratio)
            }

            let gain = pow(10, -dbGain / 20) * makeupLinear
            left[i] *= gain
            right[i] *= gain
            if dbGain > peakGR { peakGR = dbGain }
        }
        gainReductionDb = peakGR

        if mix < 0.999 {
            var wet = wetMix
            var dry = dryMix
            vDSP_vsmul(left, 1, &wet, &left, 1, vDSP_Length(frameCount))
            vDSP_vsma(dryL, 1, &dry, left, 1, &left, 1, vDSP_Length(frameCount))
            vDSP_vsmul(right, 1, &wet, &right, 1, vDSP_Length(frameCount))
            vDSP_vsma(dryR, 1, &dry, right, 1, &right, 1, vDSP_Length(frameCount))
        }
    }

    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
```

- [ ] **Step 2: Run tests after BusCompressor migration**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: all 246 tests still pass. The legacy forwarder ensures containers that still pass a dict get the same behaviour as before.

- [ ] **Step 3: Migrate BusLimiter**

Open `Sources/GroovyBox/DSP/BusLimiter.swift`. Apply the migration template. BusLimiter has ONE param (`lim_ceiling`). The new body is:

```swift
import Foundation
import Accelerate

class BusLimiter: MasterBusEffect {
    let name = "Limiter"
    var bypass = false

    let defaultParams: [String: Double] = [
        "lim_ceiling": -0.3
    ]

    private var ceilingDb: Float = -0.3
    private var envelope: Float = 0

    func updateParams(_ params: [String: Double]) {
        ceilingDb = Float(params["lim_ceiling"] ?? -0.3)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let ceilingDb = self.ceilingDb
        let sr = Float(sampleRate)
        let attackCoeff: Float = 1 - exp(-1 / (sr * 0.0001))
        let releaseCoeff: Float = 1 - exp(-1 / (sr * 0.050))
        let kneeWidth: Float = 3.0
        let kneeHalf = kneeWidth / 2

        for i in 0..<frameCount {
            let sidechain = max(abs(left[i]), abs(right[i]))

            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            let dbInput = 20 * log10(max(envelope, 1e-6))

            let gain: Float
            if dbInput < ceilingDb - kneeHalf {
                gain = 1.0
            } else if dbInput > ceilingDb + kneeHalf {
                gain = pow(10, (ceilingDb - dbInput) / 20)
            } else {
                let x = dbInput - (ceilingDb - kneeHalf)
                let dbReduction = (x * x) / (2 * kneeWidth)
                gain = pow(10, -dbReduction / 20)
            }

            left[i] *= gain
            right[i] *= gain
        }
    }

    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
```

- [ ] **Step 4: Migrate TapeMachine, TransformerSaturation, ValveAmplifier, ConsoleBusAccumulation**

For each of these four files, apply the migration template from Pre-flight. The mechanics are identical to Steps 1 and 3:

1. Read the file's current `process(..., params:)`.
2. For each `params["key"] ?? default` expression, add a matching `private var` with the same default.
3. If any expression wraps the lookup in `max(...)`, `min(...)`, `Int(...)`, or a comparison like `> 0.5`, move that coercion into `updateParams`.
4. Implement `updateParams(_:)` that populates every stored field from the dict.
5. Implement new `process(left:right:frameCount:sampleRate:)` that snapshots each field into a local `let` and then runs the existing DSP body, reading the locals in place of the old dict lookups.
6. Add the legacy forwarder at the end:
   ```swift
   func process(left: inout [Float], right: inout [Float],
                frameCount: Int, sampleRate: Int,
                params: [String: Double]) {
       updateParams(params)
       process(left: &left, right: &right,
               frameCount: frameCount, sampleRate: sampleRate)
   }
   ```

Do NOT change any DSP constants, coefficients, buffer sizes, or intermediate state handling. If a constant is inline in the body, leave it inline.

- [ ] **Step 5: Run full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 246 tests pass. Any regression in `MasterBusTests` means the DSP body drifted during migration -- review the diff and restore exact behaviour.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/DSP/BusCompressor.swift \
        Sources/GroovyBox/DSP/BusLimiter.swift \
        Sources/GroovyBox/DSP/TapeMachine.swift \
        Sources/GroovyBox/DSP/TransformerSaturation.swift \
        Sources/GroovyBox/DSP/ValveAmplifier.swift \
        Sources/GroovyBox/DSP/ConsoleBusAccumulation.swift
git commit -m "$(cat <<'EOF'
refactor: master bus effects use typed params

Part 2 of typed-params migration. All 6 master bus effects now
expose updateParams(_:) (UI-thread) and a no-params process(...)
(audio-thread) using typed stored Float fields. The legacy
dict-based process(..., params:) forwarder is retained until
callers migrate in Phase 3.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Migrate 6 reverb effects to typed params

**Files:**
- Modify: `Sources/GroovyBox/DSP/FDNReverb.swift`
- Modify: `Sources/GroovyBox/DSP/SpringReverb.swift`
- Modify: `Sources/GroovyBox/DSP/DiffusionReverb.swift`
- Modify: `Sources/GroovyBox/DSP/GranularReverb.swift`
- Modify: `Sources/GroovyBox/DSP/PlateReverb.swift`
- Modify: `Sources/GroovyBox/DSP/ModalReverb.swift`

Apply the Pre-flight migration template to each of the 6 reverb effects. Same mechanical recipe as Task 2. `ReverbEffect` already has the additive protocol methods from Task 1.

- [ ] **Step 1: Migrate each reverb effect**

For each file:

1. Read the current `process(..., params:)` implementation.
2. Enumerate every `params["key"] ?? default` and any wrapping clamp/cast.
3. Add matching `private var` stored fields with matching defaults.
4. Implement `updateParams(_:)` (all clamping/casting lives here).
5. Implement new `process(left:right:frameCount:sampleRate:)` that snapshots each field to a local `let` at the top and runs the existing DSP body unchanged except for replacing dict lookups with the local `let`s.
6. Retain the legacy `process(..., params:)` as a forwarder:
   ```swift
   func process(left: inout [Float], right: inout [Float],
                frameCount: Int, sampleRate: Int,
                params: [String: Double]) {
       updateParams(params)
       process(left: &left, right: &right,
               frameCount: frameCount, sampleRate: sampleRate)
   }
   ```

**SpringReverb note:** recent changes added `_ = tone` in the body (unused local) and renamed mapping constants. Preserve those exactly. The `tone` param still needs to be read into `updateParams` since presets will carry it, even though the current `process` body leaves it unrouted.

**ModalReverb note:** this effect caches `cachedPreset`, `cachedTone`, `cachedInharm`, `cachedDecay` and rebuilds a filter bank when they differ from current params. The cache-check logic stays in `process` (it's comparing against new typed fields now rather than dict values). The cache rebuild itself is a known pre-existing allocation-on-audio-thread issue and is explicitly out of scope for this refactor -- leave it as-is.

- [ ] **Step 2: Run full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 246 tests pass. `ReverbTests` in particular should be green.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/FDNReverb.swift \
        Sources/GroovyBox/DSP/SpringReverb.swift \
        Sources/GroovyBox/DSP/DiffusionReverb.swift \
        Sources/GroovyBox/DSP/GranularReverb.swift \
        Sources/GroovyBox/DSP/PlateReverb.swift \
        Sources/GroovyBox/DSP/ModalReverb.swift
git commit -m "$(cat <<'EOF'
refactor: reverb effects use typed params

Part 3 of typed-params migration. All 6 reverb effects now expose
updateParams(_:) and a no-params process(...). Legacy dict-based
process(..., params:) forwarder retained until Phase 4.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Migrate 5 delay effects to typed params

**Files:**
- Modify: `Sources/GroovyBox/DSP/EuclideanDelay.swift`
- Modify: `Sources/GroovyBox/DSP/BBDDelay.swift`
- Modify: `Sources/GroovyBox/DSP/PerBandDelay.swift`
- Modify: `Sources/GroovyBox/DSP/PitchShiftDelay.swift`
- Modify: `Sources/GroovyBox/DSP/WaveguideDelay.swift`

Same mechanical recipe as Tasks 2-3. `DelayEffect` already has the additive protocol methods from Task 1.

- [ ] **Step 1: Migrate each delay effect**

For each of the 5 files, apply the migration template from Pre-flight:
1. Add `private var` for each param previously read via `params["key"]`.
2. Implement `updateParams(_:)` to populate them (with all clamping/casting from the old `process`).
3. Implement new `process(left:right:frameCount:sampleRate:)` that snapshots typed fields into locals at the top and uses them throughout the DSP body.
4. Retain legacy `process(..., params:)` as a forwarder that calls `updateParams` then the new process.

- [ ] **Step 2: Run full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 246 tests pass. `DelayTests` in particular should be green.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/EuclideanDelay.swift \
        Sources/GroovyBox/DSP/BBDDelay.swift \
        Sources/GroovyBox/DSP/PerBandDelay.swift \
        Sources/GroovyBox/DSP/PitchShiftDelay.swift \
        Sources/GroovyBox/DSP/WaveguideDelay.swift
git commit -m "$(cat <<'EOF'
refactor: delay effects use typed params

Part 4 of typed-params migration. All 5 delay effects now expose
updateParams(_:) and a no-params process(...). Legacy dict-based
process(..., params:) forwarder retained until Phase 4.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Switch containers and UI callers to the new API

**Files:**
- Modify: `Sources/GroovyBox/DSP/MasterBusChain.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift` (the `ReverbProcessor` class at the bottom)
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift` (the `DelayProcessor` class at the bottom)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

This task removes `params: [String: Double]` from the three container classes and from every UI-thread caller. The cross-thread dict goes away here. Effects' legacy `process(..., params:)` forwarders remain until Task 6.

- [ ] **Step 1: MasterBusChain**

Replace the contents of `Sources/GroovyBox/DSP/MasterBusChain.swift` with:

```swift
import Foundation

class MasterBusChain {
    var effects: [MasterBusEffect] = []

    /// Current compressor gain reduction in dB. Read from UI thread for metering.
    var gainReductionDb: Float {
        (effects.first { $0 is BusCompressor } as? BusCompressor)?.gainReductionDb ?? 0
    }

    /// UI thread: push a params dict through to every effect.
    /// Each effect reads only its own keys.
    func updateParams(_ params: [String: Double]) {
        for effect in effects {
            effect.updateParams(params)
        }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        for effect in effects where !effect.bypass {
            effect.process(left: &left, right: &right,
                          frameCount: frameCount, sampleRate: sampleRate)
        }
    }
}
```

The `var params: [String: Double]` field is gone. Audio callback no longer touches a dict.

- [ ] **Step 2: ReverbProcessor**

In `Sources/GroovyBox/DSP/ReverbEffect.swift`, replace the `ReverbProcessor` class at the bottom with:

```swift
class ReverbProcessor {
    private(set) var type: Int = 0
    private var effect: ReverbEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = FDNReverb(sampleRate: sampleRate)
        case 2: effect = SpringReverb(sampleRate: sampleRate)
        case 3: effect = DiffusionReverb(sampleRate: sampleRate)
        case 4: effect = GranularReverb(sampleRate: sampleRate)
        case 5: effect = PlateReverb(sampleRate: sampleRate)
        case 6: effect = ModalReverb(sampleRate: sampleRate)
        default: effect = nil
        }
    }

    /// UI thread: push a params dict into the active effect.
    func updateParams(_ params: [String: Double]) {
        effect?.updateParams(params)
    }

    /// Audio thread.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else { return }
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate)
    }
}
```

The `var params: [String: Double] = [:]` field is gone.

- [ ] **Step 3: DelayProcessor**

Open `Sources/GroovyBox/DSP/DelayEffect.swift`. Apply the same shape as Step 2: remove the `params: [String: Double]` stored property from `DelayProcessor`; add a `func updateParams(_:)` that forwards to the inner effect; rewrite `process(...)` to no longer take or pass a `params:` dict; keep the `updateType` and state management untouched.

- [ ] **Step 4: SequencerEngine -- setDynamicsParams, setAnalogParams**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, replace `setDynamicsParams` (around lines 288-298) and `setAnalogParams` (around lines 301-318):

Old `setDynamicsParams`:

```swift
    func setDynamicsParams(_ params: [String: Double]) {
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

New `setDynamicsParams`:

```swift
    func setDynamicsParams(_ params: [String: Double]) {
        masterBusChain.updateParams(params)
        let bypassed = (params["comp_bypass"] ?? 0) > 0.5
        for effect in masterBusChain.effects {
            if effect is BusCompressor || effect is BusLimiter {
                effect.bypass = bypassed
            }
        }
    }
```

Old `setAnalogParams`:

```swift
    func setAnalogParams(_ params: [String: Double]) {
        for (key, value) in params {
            masterBusChain.params[key] = value
        }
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

New `setAnalogParams`:

```swift
    func setAnalogParams(_ params: [String: Double]) {
        masterBusChain.updateParams(params)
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

- [ ] **Step 5: SequencerEngine -- setTrackDelay, setTrackReverb**

Around lines 253-263, replace:

```swift
    func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackDelays.count else { return }
        trackDelays[index].updateType(type, sampleRate: Const.sampleRate)
        trackDelays[index].params = params
    }

    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackReverbs.count else { return }
        trackReverbs[index].updateType(type, sampleRate: Const.sampleRate)
        trackReverbs[index].params = params
    }
```

With:

```swift
    func setTrackDelay(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackDelays.count else { return }
        trackDelays[index].updateType(type, sampleRate: Const.sampleRate)
        trackDelays[index].updateParams(params)
    }

    func setTrackReverb(index: Int, type: Int, params: [String: Double]) {
        guard index >= 0 && index < trackReverbs.count else { return }
        trackReverbs[index].updateType(type, sampleRate: Const.sampleRate)
        trackReverbs[index].updateParams(params)
    }
```

- [ ] **Step 6: SequencerCallback**

Run `grep -n "trackDelays\[\|trackReverbs\[\|masterBusChain" Sources/GroovyBox/Sequencer/SequencerCallback.swift` to find the places the audio callback invokes these.

For each call site of `trackDelays[t].process(...)` and `trackReverbs[t].process(...)`: the container's `process` no longer takes a `params:` arg (Task 5 steps 2 and 3 removed it), so simply delete the `params:` argument from each call. The audio callback should have no dict references after this step.

For `masterBusChain.process(...)`: already has the right signature (no `params:`), no change.

- [ ] **Step 7: Run full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 246 tests pass. No audio-thread dict access remains.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/DSP/MasterBusChain.swift \
        Sources/GroovyBox/DSP/ReverbEffect.swift \
        Sources/GroovyBox/DSP/DelayEffect.swift \
        Sources/GroovyBox/Sequencer/SequencerEngine.swift \
        Sources/GroovyBox/Sequencer/SequencerCallback.swift
git commit -m "$(cat <<'EOF'
refactor: wire containers and UI to typed effect params

Part 5 of typed-params migration. MasterBusChain, ReverbProcessor,
and DelayProcessor no longer hold shared params dicts. UI-side
callers (setDynamicsParams, setAnalogParams, setTrackDelay,
setTrackReverb) push dict values via updateParams, which unpacks
them into typed fields on each effect. Audio callback no longer
touches any dict.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 6: Drop the legacy dict-based process API

**Files:**
- Modify: `Sources/GroovyBox/DSP/MasterBusEffect.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Modify: all 17 effect source files (remove the legacy forwarder added in Tasks 2-4)

At this point, no caller passes a `params:` dict to a process method. The legacy API is dead code. Drop it.

- [ ] **Step 1: Remove legacy signature from MasterBusEffect protocol**

Update `Sources/GroovyBox/DSP/MasterBusEffect.swift`:

```swift
import Foundation

protocol MasterBusEffect: AnyObject {
    var name: String { get }
    var bypass: Bool { get set }
    var defaultParams: [String: Double] { get }

    /// UI-thread: unpack dict into typed stored fields.
    func updateParams(_ params: [String: Double])

    /// Audio-thread: read typed fields directly.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)
}
```

The protocol extension defaults are also removed (they're no longer needed).

- [ ] **Step 2: Remove legacy signature from ReverbEffect and DelayEffect protocols**

Apply the same minimal protocol shape to both protocols -- drop the legacy `process(..., params:)` method and drop the protocol extension defaults. Keep `reset()` on `ReverbEffect`.

- [ ] **Step 3: Remove legacy forwarders from all 17 effect files**

In each of the 17 effect source files, delete the three-line legacy forwarder block:

```swift
    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
```

Use `grep -rn "Legacy API -- removed in Phase 4" Sources/GroovyBox/DSP/` to locate all 17 occurrences. Remove each.

- [ ] **Step 4: Build and confirm**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: `Build complete!` with no errors. The build will fail if any caller still tries to use the old signature -- fix those call sites.

- [ ] **Step 5: Run full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 246 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/DSP/
git commit -m "$(cat <<'EOF'
refactor: drop legacy dict-based process(..., params:) API

Part 6 of typed-params migration. All callers are on the typed
path. Protocols and effects now expose only updateParams(_:) plus
a no-params process(...). The cross-thread [String: Double]
dictionaries are completely gone from the audio path.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 7: Concurrent stress tests + parity tests

**Files:**
- Create: `Tests/GroovyBoxTests/TypedParamsStressTests.swift`
- Modify: existing tests if any were referencing the old API (should be none)

- [ ] **Step 1: Create the stress test file**

Create `Tests/GroovyBoxTests/TypedParamsStressTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Typed Params Stress Tests")
struct TypedParamsStressTests {

    /// Drives a single master bus effect with concurrent updateParams on
    /// one thread and process on another for a fixed wall-clock window.
    /// Pre-refactor this would reliably crash; post-refactor it runs clean.
    @Test("Master bus compressor survives concurrent updates")
    func compressorSurvivesRace() async {
        let comp = BusCompressor()
        let duration: TimeInterval = 2.0
        let end = Date().addingTimeInterval(duration)
        let frameCount = 128
        let sampleRate = 44100

        // Writer: hammer updateParams from a background queue
        let writer = Task.detached(priority: .userInitiated) {
            while Date() < end {
                let p: [String: Double] = [
                    "comp_threshold": Double.random(in: -30 ... 0),
                    "comp_ratio": Double.random(in: 1 ... 20),
                    "comp_attack": Double.random(in: 0.1 ... 100),
                    "comp_release": Double.random(in: 0 ... 500),
                    "comp_makeup": Double.random(in: 0 ... 12),
                    "comp_mix": Double.random(in: 0 ... 1)
                ]
                comp.updateParams(p)
            }
        }

        // Reader: call process on this task
        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        while Date() < end {
            // Sinusoid input so DSP sees non-trivial signal
            for i in 0..<frameCount {
                let t = Float(i) / 44100.0
                let s = sin(2 * .pi * 440 * t) * 0.5
                left[i] = s
                right[i] = s
            }
            comp.process(left: &left, right: &right,
                         frameCount: frameCount, sampleRate: sampleRate)
            for v in left { #expect(v.isFinite) }
            for v in right { #expect(v.isFinite) }
        }

        await writer.value
    }

    /// Same race test against MasterBusChain with all 6 master effects.
    @Test("Full master bus chain survives concurrent updates")
    func masterBusChainSurvivesRace() async {
        let chain = MasterBusChain()
        chain.effects = [
            BusCompressor(),
            TapeMachine(sampleRate: 44100),
            TransformerSaturation(sampleRate: 44100),
            ValveAmplifier(sampleRate: 44100),
            ConsoleBusAccumulation(sampleRate: 44100),
            BusLimiter()
        ]

        let duration: TimeInterval = 2.0
        let end = Date().addingTimeInterval(duration)
        let frameCount = 128
        let sampleRate = 44100

        let writer = Task.detached(priority: .userInitiated) {
            while Date() < end {
                var p: [String: Double] = [:]
                for e in chain.effects {
                    for (k, v) in e.defaultParams {
                        p[k] = v * Double.random(in: 0.5 ... 1.5)
                    }
                }
                chain.updateParams(p)
            }
        }

        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        while Date() < end {
            for i in 0..<frameCount {
                let t = Float(i) / 44100.0
                let s = sin(2 * .pi * 440 * t) * 0.3
                left[i] = s
                right[i] = s
            }
            chain.process(left: &left, right: &right,
                          frameCount: frameCount, sampleRate: sampleRate)
            for v in left { #expect(v.isFinite) }
            for v in right { #expect(v.isFinite) }
        }

        await writer.value
    }

    /// Smoke parity: calling updateParams(defaultParams) followed by
    /// process produces finite, non-silent output for every effect
    /// (they would have before the refactor; this checks nothing
    /// regressed semantically).
    @Test("Every effect produces finite output from defaults")
    func allEffectsRenderFromDefaults() {
        let sr = 44100
        let frameCount = 4410  // 100 ms

        func check(_ name: String, _ render: (inout [Float], inout [Float]) -> Void) {
            var l = [Float](repeating: 0, count: frameCount)
            var r = [Float](repeating: 0, count: frameCount)
            for i in 0..<frameCount {
                let t = Float(i) / Float(sr)
                let s = sin(2 * .pi * 440 * t) * 0.3
                l[i] = s; r[i] = s
            }
            render(&l, &r)
            for v in l { #expect(v.isFinite, "\(name) emitted non-finite sample") }
            for v in r { #expect(v.isFinite, "\(name) emitted non-finite sample") }
            let peak = l.map { abs($0) }.max() ?? 0
            #expect(peak > 0.001, "\(name) produced silent output")
        }

        // Master bus
        for (name, e) in [
            ("BusCompressor", BusCompressor() as MasterBusEffect),
            ("BusLimiter", BusLimiter()),
            ("TapeMachine", TapeMachine(sampleRate: sr)),
            ("TransformerSaturation", TransformerSaturation(sampleRate: sr)),
            ("ValveAmplifier", ValveAmplifier(sampleRate: sr)),
            ("ConsoleBusAccumulation", ConsoleBusAccumulation(sampleRate: sr))
        ] {
            e.updateParams(e.defaultParams)
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }

        // Reverbs
        for (name, e) in [
            ("FDNReverb", FDNReverb(sampleRate: sr) as ReverbEffect),
            ("SpringReverb", SpringReverb(sampleRate: sr)),
            ("DiffusionReverb", DiffusionReverb(sampleRate: sr)),
            ("GranularReverb", GranularReverb(sampleRate: sr)),
            ("PlateReverb", PlateReverb(sampleRate: sr)),
            ("ModalReverb", ModalReverb(sampleRate: sr))
        ] {
            // reverbs don't expose defaultParams on the protocol; query the
            // concrete type's dict via a helper that each class already has.
            // Pass an empty dict if not available; effects fall back to
            // their built-in defaults via updateParams's `?? default` path.
            e.updateParams([:])
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }

        // Delays
        for (name, e) in [
            ("EuclideanDelay", EuclideanDelay(sampleRate: sr) as DelayEffect),
            ("BBDDelay", BBDDelay(sampleRate: sr)),
            ("PerBandDelay", PerBandDelay(sampleRate: sr)),
            ("PitchShiftDelay", PitchShiftDelay(sampleRate: sr)),
            ("WaveguideDelay", WaveguideDelay(sampleRate: sr))
        ] {
            e.updateParams([:])
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }
    }
}
```

Note: if any concrete Reverb or Delay effect class doesn't match the initialiser shape `EffectName(sampleRate:)` used above, adjust the initialiser call to match the actual constructor. Do not change the DSP itself.

- [ ] **Step 2: Run the new suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter TypedParamsStressTests 2>&1 | tail -15`

Expected: all tests pass. `compressorSurvivesRace` and `masterBusChainSurvivesRace` run for ~2 s each with no crashes. `allEffectsRenderFromDefaults` passes for every effect.

If any reverb/delay test fails with silent output, debug the concrete effect -- it likely needs a non-empty `updateParams` call with its real defaults, not `[:]`. In that case, replace `e.updateParams([:])` with `e.updateParams(<concrete-type>.defaultParams)` if the concrete class exposes a defaults dict.

- [ ] **Step 3: Run the full suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 246 + 3 = 249 tests pass.

- [ ] **Step 4: Commit**

```bash
git add Tests/GroovyBoxTests/TypedParamsStressTests.swift
git commit -m "$(cat <<'EOF'
test: concurrent stress + per-effect parity for typed params

Part 7 of typed-params migration. compressorSurvivesRace and
masterBusChainSurvivesRace hammer updateParams from a background
task while process runs on the main task, for 2 s each. Pre-
refactor those would crash; post-refactor they run clean.
allEffectsRenderFromDefaults verifies every migrated effect still
produces finite, non-silent output.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 8: Manual audio verification (USER)

**Files:** none

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Exercise FX controls**

1. Start playback. Confirm no startup crash (the original symptom).
2. Enable the bus compressor; sweep THRESH and RATIO knobs rapidly. No crash, no dropouts.
3. Enable the analog emulation effects (Tape, Transformer, Valve, Console). Sweep each.
4. On one track, enable a reverb, pick each type (FDN, Spring, Diffusion, Granular, Plate, Modal) in turn. Sweep knobs.
5. On one track, enable a delay, pick each type. Sweep knobs.
6. Save a preset. Load it back. Sound should be identical.

- [ ] **Step 3: If anything sounds wrong or crashes, report**

Do not auto-revert. Report what you heard or saw.

No commit.

---

### Task 9: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the existing `## Done (post-v0.5)` section (below the Karplus and Spring reverb bullets):

```markdown
- [x] Typed effect parameters -- replaced [String: Double] params dicts on all 17 master/reverb/delay effects with typed stored properties; eliminates the cross-thread dict race that crashed BusCompressor on startup
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log typed effect params refactor in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] All 9 tasks committed.
- [ ] `swift build` clean.
- [ ] `swift test` green (246 + 3 new = 249 tests).
- [ ] No `[String: Double]` dict lookups remain inside any effect's `process(...)` -- verify with `grep -rn 'params\[' Sources/GroovyBox/DSP/`.
- [ ] No `params: [String: Double]` stored property remains on `MasterBusChain`, `DelayProcessor`, or `ReverbProcessor` -- verify with `grep -n 'var params' Sources/GroovyBox/DSP/MasterBusEffect.swift Sources/GroovyBox/DSP/ReverbEffect.swift Sources/GroovyBox/DSP/DelayEffect.swift Sources/GroovyBox/DSP/MasterBusChain.swift`.
- [ ] Manual audio check (Task 8) confirmed no startup crash and FX sweeps are stable.
- [ ] TODO.md updated.
- [ ] No push yet -- wait for explicit "push" from user.
