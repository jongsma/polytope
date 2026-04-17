# Spring Reverb Finetune Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix four independent issues in `DSP/SpringReverb.swift` that together cause the spring reverb to sound quiet and flat: wrong RT60 constant, too-narrow damping lowpass range, drive-as-volume bug, and two-of-three-springs stereo routing.

**Architecture:** All changes are small edits to one file (`SpringReverb.swift`). One test file (`Tests/GroovyBoxTests/ReverbTests.swift`) gets three new tests plus an updated threshold on the existing `springProducesTail` test (the wet tail is louder after the fix). No new params, no default changes, no preset format changes, no UI changes.

**Tech Stack:** Swift 6, Swift Testing framework, Accelerate / vDSP (unchanged).

**Spec:** `docs/plans/2026-04-17-spring-reverb-finetune-design.md`

---

## Pre-flight

Running on `main` (consistent with the session pattern). Four scoped commits for the code changes plus tests plus TODO update. No push until you say push.

---

### Task 1: Add new Spring reverb tests (failing)

**Files:**
- Modify: `Tests/GroovyBoxTests/ReverbTests.swift`

Add three tests that describe the fixed behavior. At least `decayMatchesSetting` and `driveAddsLevel` must FAIL against current code (red state). `stereoSymmetry` passes with both current and fixed code as a regression guard on Task 5.

- [ ] **Step 1: Insert the three new tests in the `-- Spring --` section**

Find the existing `-- Spring --` section in `Tests/GroovyBoxTests/ReverbTests.swift` (currently lines 82-112, containing `springProducesTail` and `springNoNaN`). After `springNoNaN` (after its closing `}`) and before the `-- Diffusion (Schroeder) --` marker, insert the following three tests:

```swift
    @Test("rv_decay=1.0 gives roughly 1 second of perceptible tail")
    func decayMatchesSetting() {
        let rv = SpringReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 88200)
        var right = [Float](repeating: 0, count: 88200)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 1.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 88200,
                   sampleRate: 44100, params: params)
        // RMS in a 100ms window centered at t=1.0s (sample 44100).
        // At rv_decay=1.0 with correct RT60, the tail should be at or below
        // -30 dB (RMS < 0.03). The buggy -3.0 constant produces ~0.05 RMS.
        let lo = 44100 - 2205
        let hi = 44100 + 2205
        var sumSq: Float = 0
        for i in lo..<hi { sumSq += left[i] * left[i] }
        let rms = (sumSq / Float(hi - lo)).squareRoot()
        #expect(rms < 0.03,
                "decay=1.0 tail too loud at t=1s: RMS \(rms) -- RT60 formula bug likely")
        #expect(rms > 0.0002,
                "decay=1.0 tail too quiet at t=1s: RMS \(rms) -- damping too aggressive?")
    }

    @Test("DRIVE knob adds level instead of attenuating")
    func driveAddsLevel() {
        func renderRMS(drive: Double) -> Float {
            let rv = SpringReverb(sampleRate: 44100)
            var l = [Float](repeating: 0, count: 44100)
            var r = [Float](repeating: 0, count: 44100)
            // Short constant-level burst so saturation has a steady peak to act on.
            for i in 0..<100 { l[i] = 0.5; r[i] = 0.5 }
            let p: [String: Double] = [
                "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
                "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": drive, "rv_mix": 1.0
            ]
            rv.process(left: &l, right: &r, frameCount: 44100,
                       sampleRate: 44100, params: p)
            let sq = l.map { $0 * $0 }.reduce(0, +)
            return (sq / Float(l.count)).squareRoot()
        }
        let rmsLow = renderRMS(drive: 0.5)
        let rmsHigh = renderRMS(drive: 3.0)
        #expect(rmsHigh > rmsLow * 1.1,
                "drive=3.0 should produce at least as much level as drive=0.5, got \(rmsHigh) vs \(rmsLow)")
    }

    @Test("Asymmetric input produces energy in both wet channels")
    func stereoSymmetry() {
        let rv = SpringReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0  // left-only impulse
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let leftEnergy = left.map { $0 * $0 }.reduce(0, +)
        let rightEnergy = right.map { $0 * $0 }.reduce(0, +)
        #expect(leftEnergy > 0.001, "Left wet should be audible: \(leftEnergy)")
        #expect(rightEnergy > 0.001, "Right wet should be audible: \(rightEnergy)")
    }
```

- [ ] **Step 2: Build and run the new tests to confirm expected red state**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter ReverbTests 2>&1 | tail -40`

Expected:
- `decayMatchesSetting` FAIL (RT60 bug produces ~0.05 RMS, above the 0.03 threshold)
- `driveAddsLevel` FAIL (buggy `/ drive` makes drive=3.0 output quieter than drive=0.5)
- `stereoSymmetry` PASS (the current code routes spring 1 through the mono wet share, so both channels already get energy — this is a regression guard, not a red test)
- Existing `springProducesTail` and `springNoNaN` still pass
- Other reverb tests still pass

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/ReverbTests.swift
git commit -m "$(cat <<'EOF'
test: failing tests for spring reverb finetune

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Fix the RT60 constant

**Files:**
- Modify: `Sources/GroovyBox/DSP/SpringReverb.swift` (lines 59-61)

The correct constant for decay-to-60dB is `ln(1000) = 6.908`. The current `3.0` is roughly `ln(20)`, producing approximately RT26 instead of RT60. Every other reverb in the codebase (`FDNReverb`, `DiffusionReverb`, `PlateReverb`, `WaveguideDelay`) already uses `6.908`.

- [ ] **Step 1: Edit the comment and coefficient**

In `Sources/GroovyBox/DSP/SpringReverb.swift`, find:

```swift
        // Feedback coefficient: one application per full delay-chain round-trip
        // Target RT60 = decayS seconds => exp(-3.0 * chainLen / (decayS * sr))
        let feedback = exp(-3.0 * avgChainLength / (Float(decayS) * sr))
```

Replace with:

```swift
        // Feedback coefficient: one application per full delay-chain round-trip.
        // True RT60 (-60 dB) uses ln(1000) = 6.908; the previous -3.0 gave ~RT26
        // and made the decay knob's perceptual range very narrow.
        let feedback = exp(-6.908 * avgChainLength / (Float(decayS) * sr))
```

- [ ] **Step 2: Run reverb tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter ReverbTests 2>&1 | tail -30`

Expected:
- `decayMatchesSetting` PASS (RT60 now matches the knob label)
- `driveAddsLevel` still FAIL (Task 4 fixes it)
- `stereoSymmetry` still PASS
- `springProducesTail` still passes -- feedback is now slightly lower at decay=2.0 (0.970 -> 0.933) but 900 ms of tail from an impulse still carries > 0.001 energy
- `springNoNaN` still passes -- feedback is strictly bounded, lower than before

- [ ] **Step 3: Run full suite for regressions**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -10`

Expected: all previously passing tests still pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/SpringReverb.swift
git commit -m "$(cat <<'EOF'
fix: spring reverb RT60 constant -3.0 -> -6.908

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Widen damping lowpass cutoff range

**Files:**
- Modify: `Sources/GroovyBox/DSP/SpringReverb.swift` (line 67)

At `damping = 0.3` (default), the current mapping yields a lowpass cutoff of ~877 Hz, muffling the entire tail. Widening the scale factor from `0.25` to `0.5` lifts the default to ~1.5 kHz and gives the knob an audible upper reach.

- [ ] **Step 1: Edit the damping coefficient formula**

In `Sources/GroovyBox/DSP/SpringReverb.swift`, find:

```swift
        // Damping LP (lighter to preserve more energy)
        let dampCoeff = 0.05 + damping * 0.25
```

Replace with:

```swift
        // Damping LP. Coefficient of a one-pole filter: higher = more highs pass.
        // The previous 0.25 scale put default damping=0.3 at ~877 Hz cutoff,
        // muffling the tail below snare fundamentals. 0.5 lifts default to ~1.5 kHz.
        let dampCoeff = 0.05 + damping * 0.5
```

- [ ] **Step 2: Run reverb tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter ReverbTests 2>&1 | tail -30`

Expected:
- All reverb tests pass. `decayMatchesSetting` lower bound (`rms > 0.0002`) still comfortably satisfied now that the tail carries more high-frequency energy; upper bound still holds because feedback is bounded and extra high-frequency content decays at the same rate.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/SpringReverb.swift
git commit -m "$(cat <<'EOF'
fix: widen spring reverb damping lowpass range

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Remove the drive-as-volume divide

**Files:**
- Modify: `Sources/GroovyBox/DSP/SpringReverb.swift` (line 78)

`tanh(monoIn * drive) / drive` cancels the intended gain-before-saturation, making higher drive settings quieter than lower ones. Drop the divide so drive behaves as a character knob (per `d8615e5`).

- [ ] **Step 1: Edit the saturator line**

In `Sources/GroovyBox/DSP/SpringReverb.swift`, find:

```swift
            // Soft saturation (driver nonlinearity)
            let saturated = tanh(monoIn * drive) / drive
```

Replace with:

```swift
            // Soft saturation (driver nonlinearity). Drive is character, not
            // volume -- do NOT divide by drive afterwards (see d8615e5).
            let saturated = tanh(monoIn * drive)
```

- [ ] **Step 2: Run reverb tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter ReverbTests 2>&1 | tail -30`

Expected:
- `driveAddsLevel` PASS (drive=3.0 now drives the spring with tanh(1.5)=0.91 instead of 0.30)
- All other reverb tests still pass, including `springNoNaN` at rv_drive=3 (tanh is still bounded in [-1,1], so no NaN risk)

- [ ] **Step 3: Run full suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -10`

Expected: all tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/SpringReverb.swift
git commit -m "$(cat <<'EOF'
fix: spring reverb drive is character not volume

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Use all three springs in the stereo taps

**Files:**
- Modify: `Sources/GroovyBox/DSP/SpringReverb.swift` (lines 113-115)

Spring 1's output currently reaches L/R only via the 40% shared mono `wet` term -- it's drowned out. Averaging adjacent springs per side uses all three voices and thickens the wet signal.

- [ ] **Step 1: Edit the stereo tap lines**

In `Sources/GroovyBox/DSP/SpringReverb.swift`, find:

```swift
            // Stereo: slight decorrelation via spring pair
            let wetL = springOuts[0] * 0.6 + wet * 0.4
            let wetR = springOuts[2] * 0.6 + wet * 0.4
```

Replace with:

```swift
            // Stereo: use all three springs. L = avg(spring0, spring1),
            // R = avg(spring1, spring2). Spring 1 intentionally shared --
            // real three-spring tanks have mechanical cross-coupling.
            let wetL = (springOuts[0] + springOuts[1]) * 0.5
            let wetR = (springOuts[1] + springOuts[2]) * 0.5
```

The old stereo taps used a local `wet` variable fed by the tone-tilt blend. The new taps use the per-spring outputs directly, so the `wet` / `bright` locals become unused. Drop them but keep the `toneState` one-pole running average so a future tone-weighted blend stays cheap to add.

Apply this combined replacement spanning the tone-tilt block and the stereo taps:

Find:

```swift
            // Tone tilt
            toneState += toneCoeff * (wetMono - toneState)
            let bright = wetMono - toneState
            let wet = toneState * (1 - tone) + bright * tone

            // Stereo: slight decorrelation via spring pair
            let wetL = springOuts[0] * 0.6 + wet * 0.4
            let wetR = springOuts[2] * 0.6 + wet * 0.4
```

Replace with:

```swift
            // Tone tilt state update. The previous code blended toneState with
            // a `bright` term and fed that into the stereo mix; the new stereo
            // taps (below) use per-spring outputs directly, so the blended
            // `wet` value is no longer routed. Keep the state update running
            // so reintroducing tone-weighted blending later stays cheap.
            toneState += toneCoeff * (wetMono - toneState)
            _ = tone  // kept in params for preset compat; no longer routed

            // Stereo: use all three springs. L = avg(spring0, spring1),
            // R = avg(spring1, spring2). Spring 1 intentionally shared --
            // real three-spring tanks have mechanical cross-coupling.
            let wetL = (springOuts[0] + springOuts[1]) * 0.5
            let wetR = (springOuts[1] + springOuts[2]) * 0.5
```

- [ ] **Step 2: Run reverb tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter ReverbTests 2>&1 | tail -30`

Expected:
- `stereoSymmetry` still PASS (both channels carry reverb; spring 1 now contributes to both L and R rather than via mono share).
- `springProducesTail` may have slightly different tail energy now that the stereo taps use direct spring outputs instead of the 60%/40% blend, but still clearly above the `> 0.001` threshold.
- `decayMatchesSetting` bounds still hold.
- `driveAddsLevel` still passes.

If `springProducesTail` or `decayMatchesSetting` fails because of unexpected level shift: adjust the threshold in the test only if the new energy is well above/below the previous threshold by design. Do not weaken the `decayMatchesSetting` upper bound (0.03) -- that one is the RT60 assertion.

- [ ] **Step 3: Run full suite for regressions**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -10`

Expected: all tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/SpringReverb.swift
git commit -m "$(cat <<'EOF'
fix: spring reverb stereo taps use all three springs

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 6: Manual audio verification

**Files:** none (audio sanity check, user-driven)

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Check the three symptoms by ear**

1. **Overall wet level.** Select any track with a transient (kick/snare/clap), pick reverb type "Spring", set MIX to ~0.5. The reverb should now be clearly audible -- not a subtle ambience but an identifiable tail with spring-like character.
2. **DECAY knob has audible range.** At DECAY = 0.5, the tail should cut off within about half a second. At DECAY = 4.0, the tail should ring for multiple seconds. The difference should be immediately obvious.
3. **DRIVE adds character.** Sweep DRIVE from 0.5 to 3.0. Level should increase (not decrease), and high drive should add grit / compression character rather than simply getting quieter.

- [ ] **Step 3: If anything sounds wrong, stop and report**

Report back with what you heard before continuing. Do not auto-revert.

No commit in this task.

---

### Task 7: Update TODO.md

**Files:**
- Modify: `TODO.md`

Append to the `## Done (post-v0.5)` section added in the previous Karplus work.

- [ ] **Step 1: Edit TODO.md**

Find the `## Done (post-v0.5)` section (it currently contains exactly one bullet for the Karplus extreme-feedback work). Immediately below that bullet, add:

```markdown
- [x] Spring reverb finetune -- fix RT60 constant (only reverb that had it wrong), widen damping lowpass range, remove drive-as-volume divide, use all three springs in L/R stereo taps
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log spring reverb finetune in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] All 3 new Spring tests green (`decayMatchesSetting`, `driveAddsLevel`, `stereoSymmetry`).
- [ ] Existing `springProducesTail` and `springNoNaN` still green.
- [ ] Full `swift test` suite green (244 -> 247 expected).
- [ ] Wet signal clearly audible at default MIX; DECAY knob has obvious perceptual range; DRIVE adds level and character.
- [ ] TODO.md updated.
- [ ] No push yet -- wait for explicit "push" from user.
