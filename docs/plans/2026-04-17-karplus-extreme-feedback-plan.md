# Karplus-Strong Extreme Feedback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Extend `KarplusStrongEngine` so `ks_feedback` can ride up to 1.01, a new `ks_loop_drive` knob adds asymmetric saturation inside the feedback loop, and high feedback actually rings for the full note.

**Architecture:** Three small edits (`Models/Constants.swift`, `DSP/DSPKarplus.swift`, `SynthEngines/KarplusStrongEngine.swift`) plus one new test suite. The saturator is the stability mechanism for feedback >= 1.0: when `loopDrive > 0`, each loop sample passes through an asymmetric tanh that bounds loop energy.

**Tech Stack:** Swift 6, Swift Testing framework (`@Suite`, `@Test`, `#expect`), Accelerate / vDSP (unchanged).

**Spec:** `docs/plans/2026-04-17-karplus-extreme-feedback-design.md`

---

## Pre-flight

This plan runs on `main` (consistent with how the project has been operating -- direct commits, no worktree). All changes are small and reversible. Each task ends with a commit, no pushing until the user asks.

---

### Task 1: Create Karplus engine test suite with failing tests

**Files:**
- Create: `Tests/GroovyBoxTests/KarplusEngineTests.swift`

Writes the tests that describe the new behavior before any engine change. All four will initially either fail or pass vacuously; after Tasks 2-4 they all pass.

- [ ] **Step 1: Create the test file**

Content for `Tests/GroovyBoxTests/KarplusEngineTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Karplus Engine Tests")
struct KarplusEngineTests {

    @Test("ks_feedback range extends to 1.01")
    func feedbackRangeExtended() {
        let engine = KarplusStrongEngine()
        let range = engine.paramRanges["ks_feedback"]
        #expect(range != nil, "ks_feedback must have a range")
        #expect(range!.upperBound >= 1.01, "ks_feedback upper bound should reach 1.01, got \(range!.upperBound)")
    }

    @Test("ks_loop_drive param exists with 0...1 range")
    func loopDriveParamExists() {
        let engine = KarplusStrongEngine()
        #expect(engine.defaultParams["ks_loop_drive"] != nil, "ks_loop_drive must be in defaultParams")
        let range = engine.paramRanges["ks_loop_drive"]
        #expect(range != nil, "ks_loop_drive must have a range")
        #expect(range!.lowerBound == 0.0)
        #expect(range!.upperBound == 1.0)
    }

    @Test("Extreme feedback with loop drive stays finite and bounded")
    func extremeFeedbackStable() {
        let engine = KarplusStrongEngine()
        var params = engine.defaultParams
        params["ks_feedback"] = 1.005
        params["ks_loop_drive"] = 0.5
        let sr = 44100
        let output = engine.render(sampleCount: sr * 2, sampleRate: sr, params: params)

        #expect(output.count == sr * 2)
        for (i, v) in output.enumerated() {
            #expect(v.isFinite, "sample \(i) not finite: \(v)")
        }
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak <= 1.5, "peak \(peak) exceeded 1.5 -- saturator did not bound loop energy")
        #expect(peak > 0.01, "output silent at extreme feedback")
    }

    @Test("Raised render ratio keeps loop running past the old cap")
    func loopRunsPastOldCap() {
        // Old code tail-fades from 0.25s onward -- the signal is a scaled copy
        // of a single last-sample, so it NEVER changes sign. New code keeps the
        // Karplus loop running into the new 0.80s window, producing pitched
        // oscillation with many zero crossings.
        //
        // This test is robust to the unseeded exciter RNG: we check zero
        // crossings, not bit values.
        let engine = KarplusStrongEngine()
        var params = engine.defaultParams
        params["ks_feedback"] = 0.999
        params["ks_loop_drive"] = 0.0
        params["body_decay"] = 0.8

        let sr = 44100
        let output = engine.render(sampleCount: sr, sampleRate: sr, params: params)

        // Count zero crossings in [0.40s, 0.60s] -- inside the new loop window
        // but past the old 0.25s cap.
        let tailStart = Int(Float(sr) * 0.40)
        let tailEnd = Int(Float(sr) * 0.60)
        var crossings = 0
        for i in (tailStart + 1)..<tailEnd {
            if (output[i - 1] >= 0) != (output[i] >= 0) { crossings += 1 }
        }
        #expect(crossings > 5, "only \(crossings) zero crossings in tail -- loop not running past old cap")
    }
}

// Note on test design (from plan self-review):
// The DSPKarplus exciter uses non-seeded Float.random, so two renders with
// identical params are NOT bit-identical. Tests therefore check structural
// properties (range bounds, key existence, finiteness, peak bound, zero-
// crossing count) rather than pointwise equality. This intentionally deviates
// from the spec's "bit-identical to pre-change reference buffer" tests, which
// are not implementable against the current unseeded RNG without a wider
// change (seeding or injecting an RNG), which is out of scope.
```

- [ ] **Step 2: Run the new suite; confirm the behavior tests fail in the expected way**

Run: `swift test --filter KarplusEngineTests`

Expected: build succeeds (everything compiles -- the tests only read existing APIs), and failures look like:
- `feedbackRangeExtended` FAIL (upperBound is 0.999, not >= 1.01)
- `loopDriveParamExists` FAIL (no such key)
- `extremeFeedbackStable` may pass or fail depending on how the engine reacts to 1.005 with no saturator; treat any non-finite sample as FAIL, otherwise the biquad loop filter likely damps enough to keep peak bounded
- `loopRunsPastOldCap` FAIL (tail is monotonic exp-fade past 0.25 s, zero crossings ~= 0)

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/KarplusEngineTests.swift
git commit -m "test: failing tests for Karplus extreme feedback"
```

---

### Task 2: Raise the Karplus render-window ceiling

**Files:**
- Modify: `Sources/GroovyBox/Models/Constants.swift` (line containing `karplusMaxRenderRatio`)

- [ ] **Step 1: Edit the constant**

In `Sources/GroovyBox/Models/Constants.swift`, change:

```swift
static let karplusMaxRenderRatio: Float = 0.25
```

to:

```swift
static let karplusMaxRenderRatio: Float = 0.80
```

- [ ] **Step 2: Build, run tests**

Run: `swift test --filter KarplusEngineTests`

Expected: `longRingAtHighFeedback` still fails (loop saturator not in place yet, so 0.999 feedback may still damp out via the biquad; we accept this -- the full pass comes after Task 3 / Task 4). `feedbackRangeExtended` and `loopDriveParamExists` still fail. Other engine tests (`swift test`) should all pass -- no regressions.

Run the full suite to check for regressions:

Run: `swift test`

Expected: All previously-passing tests still pass. The 4 new Karplus tests are still in their expected failing states.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Models/Constants.swift
git commit -m "refactor: raise karplusMaxRenderRatio 0.25 -> 0.80"
```

---

### Task 3: Add loopDrive parameter and in-loop saturator to DSPKarplus

**Files:**
- Modify: `Sources/GroovyBox/DSP/DSPKarplus.swift` (function signature + main loop body)

The function gains a `loopDrive: Float = 0` parameter (defaulted so existing callers stay source-compatible). When `loopDrive > 0`, an asymmetric tanh runs inside the feedback loop after the feedback multiply. `additiveBass` is **not** modified.

- [ ] **Step 1: Edit the signature and loop body**

In `Sources/GroovyBox/DSP/DSPKarplus.swift`, replace the current `karplusStrong(...)` function with:

```swift
func karplusStrong(
    frequency: Float,
    sampleCount: Int,
    sampleRate: Int,
    feedback: Float = 0.99,
    brightness: Float = 0.75,
    loopDrive: Float = 0
) -> [Float] {
    let freq = max(frequency, 10)
    let sr = Float(sampleRate)

    if freq < 80 {
        return additiveBass(frequency: freq, sampleCount: sampleCount, sampleRate: sampleRate,
                           feedback: feedback)
    }

    let delay = max(2, Int(sr / freq))
    let maxRender = min(sampleCount, Int(sr * Const.karplusMaxRenderRatio))

    var delayLine = [Float](repeating: 0, count: delay)
    let burstLen = min(delay, maxRender, Const.karplusBurstMaxLen)
    for i in 0..<burstLen {
        delayLine[i % delay] = Float.random(in: -1...1) * exp(-Float(i) / Float(burstLen) * Const.karplusBurstDecayRate)
    }

    var output = [Float](repeating: 0, count: sampleCount)
    var readPos = 0
    var prev: Float = 0

    // Biquad lowpass in the loop -- proper frequency-dependent damping
    let lpCutoff = brightness * sr * Const.karplusBrightnessCutoff  // brightness 1.0 = wide open, 0.3 = dark
    var loopFilter = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr, q: 0.5)

    // Pre-compute saturator constants so the hot loop doesn't recompute them.
    let driveActive = loopDrive > 0
    let satBias: Float = 0.25 * loopDrive
    let satGain: Float = 1 + 4 * loopDrive
    let satBiasTanh: Float = tanh(satBias)

    for i in 0..<maxRender {
        let current = delayLine[readPos]
        // Single-pole averaging + biquad for smoother roll-off
        let averaged = brightness * current + (1 - brightness) * prev
        prev = averaged
        let filtered = loopFilter.processSample(averaged)
        var fed = filtered * feedback
        if driveActive {
            // Asymmetric tanh inside the feedback loop.
            // Matches the house asymmetricSaturation shape, sample-at-a-time.
            // Bounds loop energy so feedback >= 1.0 stays stable.
            fed = tanh((fed + satBias) * satGain) - satBiasTanh
        }
        output[i] = current
        delayLine[readPos] = fed
        readPos = (readPos + 1) % delay
    }

    if maxRender < sampleCount {
        let lastSample = output[maxRender - 1]
        let tailLen = sampleCount - maxRender
        for i in 0..<tailLen {
            output[maxRender + i] = lastSample * exp(-Float(i) / Float(tailLen) * 5)
        }
    }

    return output
}
```

- [ ] **Step 2: Build and run the full test suite**

Run: `swift test`

Expected: all previously-passing tests still pass. The 4 Karplus tests we added in Task 1 continue to fail (the engine still doesn't pass `loopDrive` yet, so behavior is unchanged).

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/DSPKarplus.swift
git commit -m "feat: add in-loop asymmetric tanh saturator to karplusStrong()"
```

---

### Task 4: Wire up engine params -- widen ks_feedback, add ks_loop_drive

**Files:**
- Modify: `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift` (defaultParams, paramRanges, render)

- [ ] **Step 1: Update defaultParams**

In `Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift`, replace:

```swift
    let defaultParams: [String: Double] = [
        "note_hz": 65.41, "pitch_bend": 1.8, "bend_time": 0.038,
        "ks_feedback": 0.985, "ks_brightness": 0.72, "sub_level": 0.42,
        "sub_decay": 0.45, "body_decay": 0.30, "harmonics": 0.18,
        "drive": 1.9, "asym": 0.35, "lp_cutoff": 1400
    ]
```

with:

```swift
    let defaultParams: [String: Double] = [
        "note_hz": 65.41, "pitch_bend": 1.8, "bend_time": 0.038,
        "ks_feedback": 0.985, "ks_brightness": 0.72, "ks_loop_drive": 0.15,
        "sub_level": 0.42, "sub_decay": 0.45, "body_decay": 0.30,
        "harmonics": 0.18, "drive": 1.9, "asym": 0.35, "lp_cutoff": 1400
    ]
```

- [ ] **Step 2: Update paramRanges**

Replace:

```swift
    let paramRanges: [String: ClosedRange<Double>] = [
        "note_hz": 20...500, "pitch_bend": 1...4, "bend_time": 0.01...0.1,
        "ks_feedback": 0.95...0.999, "ks_brightness": 0.3...1, "sub_level": 0...0.8,
        "sub_decay": 0.1...1, "body_decay": 0.1...0.8, "harmonics": 0...0.5,
        "drive": 0.5...6, "asym": 0...0.8, "lp_cutoff": 200...8000
    ]
```

with:

```swift
    let paramRanges: [String: ClosedRange<Double>] = [
        "note_hz": 20...500, "pitch_bend": 1...4, "bend_time": 0.01...0.1,
        "ks_feedback": 0.95...1.01, "ks_brightness": 0.3...1, "ks_loop_drive": 0...1,
        "sub_level": 0...0.8, "sub_decay": 0.1...1, "body_decay": 0.1...0.8,
        "harmonics": 0...0.5, "drive": 0.5...6, "asym": 0...0.8, "lp_cutoff": 200...8000
    ]
```

- [ ] **Step 3: Read the new param in render() and pass it through**

In the local-binding block at the top of `render(...)` (just below `let ksBrightness = ...`), add:

```swift
        let ksLoopDrive = Float(params["ks_loop_drive"] ?? 0.15)
```

And update the `karplusStrong(...)` call site (around line 63-64) from:

```swift
        var ks = karplusStrong(frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
                               feedback: ksFeedback, brightness: ksBrightness)
```

to:

```swift
        var ks = karplusStrong(frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
                               feedback: ksFeedback, brightness: ksBrightness,
                               loopDrive: ksLoopDrive)
```

- [ ] **Step 4: Run Karplus tests -- all four should now pass**

Run: `swift test --filter KarplusEngineTests`

Expected: all 4 tests in `KarplusEngineTests` PASS.

- [ ] **Step 5: Run full suite for regressions**

Run: `swift test`

Expected: all tests pass. The generic `SynthEngineTests.paramsMatchRanges` keeps passing because we added `ks_loop_drive` to both `defaultParams` and `paramRanges`.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/SynthEngines/KarplusStrongEngine.swift
git commit -m "feat: widen ks_feedback to 1.01 and add ks_loop_drive knob"
```

---

### Task 5: Manual audio verification

**Files:** none (audio sanity check)

- [ ] **Step 1: Run the app**

Run: `swift run`

- [ ] **Step 2: Check three operating points by ear**

1. **Default bass track** (KarplusStrong is already default for `bass` -- see `SynthEngines.defaultEngines`). Play the default pattern with no preset loaded. Should sound like a plucked string with a subtle grit (drive 0.15 adds a little dirt without changing character).
2. **Crank `ks_loop_drive` to 1.0**, keep other knobs default. Growl / wire-buzz should appear; sustain should still be controllable via `ks_feedback`.
3. **Push `ks_feedback` above 1.0** with `ks_loop_drive >= 0.3`. Notes should ring much longer but not blow up or clip catastrophically. If you hear runaway DC or hard clipping at 1.01 / drive 0.3, stop and investigate (the saturator is not bounding energy as intended).

- [ ] **Step 3: If something sounds broken, escalate**

Report back here with what you heard before committing further -- do not auto-revert.

No commit in this task.

---

### Task 6: Update TODO.md

**Files:**
- Modify: `TODO.md`

Add a line under the `## Done (v0.5.0)` section (or a new `## Done (post-v0.5)` section if v0.5 is considered closed) recording the feature.

- [ ] **Step 1: Read the current TODO.md sections**

Run: review the top-level sections in `TODO.md` to decide whether this belongs under an existing "Done" section or a new one. Since the recent commits are fixes/refinements on top of v0.5, the most natural place is a new `## Done (post-v0.5)` section below `## v0.9 -- Beta (TestFlight)` and above `## Done (v0.5.0)`.

- [ ] **Step 2: Insert the new Done line**

Add, in the appropriate Done section:

```markdown
- [x] Karplus extreme feedback -- ks_feedback now 0.95...1.01, new ks_loop_drive knob (asymmetric tanh inside the feedback loop, default 0.15), karplusMaxRenderRatio raised 0.25 -> 0.80 so high feedback actually rings
```

- [ ] **Step 3: Commit**

```bash
git add TODO.md
git commit -m "docs: log Karplus extreme-feedback feature in TODO"
```

---

## Done-when checklist

- [ ] `swift test` passes with all 4 new `KarplusEngineTests` green.
- [ ] Engine audibly grittier at default params (drive 0.15) but still clearly "plucked string."
- [ ] `ks_feedback = 1.005`, `ks_loop_drive = 0.5` produces a finite, bounded 2 s render (test assertion).
- [ ] Long notes with `ks_feedback = 0.999` oscillate well past 0.25 s (zero-crossing test assertion).
- [ ] TODO.md updated.
- [ ] No push yet -- wait for user to say push.
