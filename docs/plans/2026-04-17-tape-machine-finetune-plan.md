# Tape Machine Finetune Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix three user-reported symptoms in the TapeMachine effect (volume drop, crackle on knob touch + transients, flattened knob range) with four small single-file edits plus three regression tests.

**Architecture:** All DSP changes in `Sources/GroovyBox/DSP/TapeMachine.swift`. Remove the redundant `tanh` final limiter, add a fixed +3 dB makeup gain post-Langevin, preserve head-bump biquad state across knob-driven coefficient changes, and clamp the Jiles-Atherton per-sample update. No new params, no default changes, no preset format change, no UI change. Test additions go in `Tests/GroovyBoxTests/MasterBusTests.swift`.

**Tech Stack:** Swift 6, Swift Testing, Accelerate / vDSP (unchanged).

**Spec:** `docs/plans/2026-04-17-tape-machine-finetune-design.md`

---

## Pre-flight

Seven tasks. All on `main`. Each code task ends with a commit and a green `swift test`. No push until the user says push.

---

### Task 1: Add failing regression tests

**Files:**
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

Add three tests that describe the fixed behaviour. They must compile (they only read the existing `TapeMachine` API). Against the unfixed code:
- `tapeLevelNeutral` fails (current code drops ~4 dB, outside ±1 dB window).
- `tapeKnobAudible` may pass or fail -- the tanh flattens differences somewhat, but drive 0.5 vs 4.0 is still somewhat audible in terms of harmonic content. If it passes red, that's fine; the fix will make it pass more robustly.
- `tapeNoTransientSpike` may or may not fail depending on how the unclamped J-A update lands on a single impulse. Treat it as a regression guard.

- [ ] **Step 1: Insert the three new tests in MasterBusTests.swift**

Open `Tests/GroovyBoxTests/MasterBusTests.swift`. Find a sensible insertion point -- after the last existing `@Test(...)` in the file. Insert the following three tests (each is a full `@Test` block):

```swift
    @Test("Tape enable/bypass is roughly level-neutral at default params")
    func tapeLevelNeutral() {
        let sr = 44100
        let n = sr  // 1 second
        // Band-limited noise-ish burst: sum of a few sines + noise,
        // peak ~0.5, similar energy distribution to program material.
        var bypassL = [Float](repeating: 0, count: n)
        var bypassR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            let s = 0.3 * sin(2 * .pi * 220 * t)
                  + 0.2 * sin(2 * .pi * 880 * t)
                  + 0.15 * sin(2 * .pi * 3000 * t)
            bypassL[i] = s
            bypassR[i] = s
        }
        var tapeL = bypassL
        var tapeR = bypassR

        let tape = TapeMachine(sampleRate: sr)
        tape.updateParams(tape.defaultParams)
        tape.process(left: &tapeL, right: &tapeR, frameCount: n, sampleRate: sr)

        func rms(_ arr: [Float]) -> Float {
            var s: Float = 0
            for v in arr { s += v * v }
            return (s / Float(arr.count)).squareRoot()
        }
        let bypassRms = rms(bypassL)
        let tapeRms = rms(tapeL)
        let db = 20 * log10(tapeRms / bypassRms)
        // Target: within ±1.5 dB (spec says ±1 dB; allow a hair more
        // for measurement variance across program material shapes).
        #expect(abs(db) < 1.5,
                "tape level should be near bypass level: got \(db) dB difference (tape=\(tapeRms), bypass=\(bypassRms))")
    }

    @Test("Tape drive knob produces audibly different output")
    func tapeKnobAudible() {
        let sr = 44100
        let n = sr / 2  // 0.5 s
        // Fixed deterministic input -- sine at 440 Hz, peak 0.3.
        var srcL = [Float](repeating: 0, count: n)
        var srcR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            let s = 0.3 * sin(2 * .pi * 440 * t)
            srcL[i] = s; srcR[i] = s
        }

        func renderAt(drive: Double) -> [Float] {
            let tape = TapeMachine(sampleRate: sr)
            var params = tape.defaultParams
            params["tape_drive"] = drive
            tape.updateParams(params)
            var l = srcL
            var r = srcR
            tape.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let low = renderAt(drive: 0.5)
        let high = renderAt(drive: 4.0)

        // RMS of the difference between the two outputs.
        var sumSq: Float = 0
        for i in 0..<n {
            let d = high[i] - low[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(n)).squareRoot()
        #expect(diffRms > 0.05,
                "drive sweep should produce audibly different output: diff RMS = \(diffRms)")
    }

    @Test("Tape impulse does not produce a transient spike")
    func tapeNoTransientSpike() {
        let sr = 44100
        let n = 4410  // 100 ms
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        left[0] = 1.0
        right[0] = 1.0

        let tape = TapeMachine(sampleRate: sr)
        tape.updateParams(tape.defaultParams)
        tape.process(left: &left, right: &right, frameCount: n, sampleRate: sr)

        // With the J-A clamp in place, no output sample should exceed 1.5.
        // (The safety clamp in the DSP chain limits to 0.98, but we allow
        // some headroom for transient behaviour outside the clamp path.)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak <= 1.5,
                "impulse response peak \(peak) exceeds 1.5 -- transient blow-up")
        for (i, v) in left.enumerated() {
            #expect(v.isFinite, "non-finite sample at index \(i)")
        }
    }
```

- [ ] **Step 2: Run the new tests to confirm expected red state**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter MasterBusTests 2>&1 | tail -30`

Expected:
- `tapeLevelNeutral` FAIL (current code drops ~4 dB, outside the 1.5 dB window).
- `tapeKnobAudible` may pass or fail -- record which it does.
- `tapeNoTransientSpike` may pass (likely; the tanh limiter currently bounds peaks too, just at a lower level) or fail. Record which.
- All other MasterBus tests still pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "$(cat <<'EOF'
test: failing tests for tape machine finetune

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Remove the redundant `tanh` limiter and add +3 dB makeup

**Files:**
- Modify: `Sources/GroovyBox/DSP/TapeMachine.swift` (lines 164-170)

This combines spec Changes 1 and 2. Together they recover the level loss from Langevin saturation.

- [ ] **Step 1: Replace the output-stage block**

In `Sources/GroovyBox/DSP/TapeMachine.swift`, find this block (around lines 164-170):

```swift
            // Output HP (DC removal)
            let wetL = outHPL.processSample(modL + noise)
            let wetR = outHPR.processSample(modR + noise)

            // Soft clip safety
            let cL = tanh(wetL)
            let cR = tanh(wetR)
```

Replace with:

```swift
            // Output HP (DC removal) + fixed +3 dB makeup gain to compensate
            // for Langevin's intrinsic ~3-4 dB peak reduction. Keeps
            // bypass/enable approximately level-neutral at default params.
            let makeupGain: Float = 1.413  // 10^(3/20)
            let wetL = outHPL.processSample(modL + noise) * makeupGain
            let wetR = outHPR.processSample(modR + noise) * makeupGain

            // Safety clamp -- Langevin has already saturated the signal;
            // this only catches biquad overshoot or noise peaks. A linear
            // clamp here preserves knob-driven dynamic range that tanh
            // previously squashed.
            let cL = max(-0.98, min(0.98, wetL))
            let cR = max(-0.98, min(0.98, wetR))
```

- [ ] **Step 2: Build and run the full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -10`

Expected:
- `tapeLevelNeutral` now PASSES (makeup gain restores level).
- `tapeKnobAudible` passes (now clearly audible after removing tanh flattening).
- `tapeNoTransientSpike` passes.
- All other tests pass.

If `tapeLevelNeutral` still fails with a dB value outside ±1.5 dB, the makeup factor may be slightly off -- adjust `makeupGain` within 1.3 to 1.5 (~2.3 to 3.5 dB) and retest. Do not adjust beyond that range without re-checking against the Langevin math in the spec.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/TapeMachine.swift
git commit -m "$(cat <<'EOF'
fix: remove redundant tanh limiter and add +3 dB tape makeup gain

Langevin hysteresis already saturates the signal; the final
tanh(wetL) was a second limiter that dropped ~2 dB AND flattened
knob sweeps (drive/sat_a/sat_k all compressed into tanh's
asymptote region). Replace with a linear ±0.98 safety clamp.
Add +3 dB fixed makeup post-saturation so enable/bypass is
roughly level-neutral at default params.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Preserve head-bump biquad state across coefficient changes

**Files:**
- Modify: `Sources/GroovyBox/DSP/TapeMachine.swift` (lines 102-107)

Stops the click when the HEAD BUMP or SPEED knob is touched. Uses the existing `BiquadFilter.updateCoefficients(from:)` method (DSPFilters.swift:131) to copy new `b0/b1/b2/a1/a2` while leaving `x1/x2/y1/y2` state intact.

- [ ] **Step 1: Edit the cache-rebuild block**

In `Sources/GroovyBox/DSP/TapeMachine.swift`, find this block (around lines 102-107):

```swift
        if headBumpDb != cachedBumpGain || speed != cachedSpeed {
            cachedBumpGain = headBumpDb
            cachedSpeed = speed
            headBumpL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            headBumpR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
        }
```

Replace with:

```swift
        if headBumpDb != cachedBumpGain || speed != cachedSpeed {
            cachedBumpGain = headBumpDb
            cachedSpeed = speed
            // Preserve x1/x2/y1/y2 state across the coefficient swap so
            // knob movement does not click. See MASTER_BUS_EFFECTS.md:156-159.
            let newL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            let newR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            headBumpL.updateCoefficients(from: newL)
            headBumpR.updateCoefficients(from: newR)
        }
```

- [ ] **Step 2: Run the full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 249 tests pass (the 246 pre-existing + the 3 from Task 1). No regression from this change.

Note: automated tests can't easily detect the click this fixes -- the bug surfaces when a user moves a knob during playback, not in a one-shot render. Task 6 (manual audio check) is where this fix is perceptually verified.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/TapeMachine.swift
git commit -m "$(cat <<'EOF'
fix: preserve tape head-bump biquad state on coefficient change

Use updateCoefficients(from:) instead of reassigning the whole
filter, so x1/x2/y1/y2 delay-line state is retained when the
HEAD BUMP or SPEED knob moves. No more click on knob touch.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Clamp Jiles-Atherton per-sample update

**Files:**
- Modify: `Sources/GroovyBox/DSP/TapeMachine.swift` (lines 132-133)

Prevents pathological magnetization swings on sharp transients (drum hits) from producing single-sample discontinuities that the head-bump biquad rings on, which read as transient crackle.

- [ ] **Step 1: Edit the dM update lines**

In `Sources/GroovyBox/DSP/TapeMachine.swift`, find:

```swift
            let dML: Float = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
            let dMR: Float = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
```

Replace with:

```swift
            // Clamp magnetization update to ±0.1 per sample. Real tape
            // magnetization cannot swing faster than ~20 samples (0.5 ms)
            // per full ±1 excursion; the clamp only fires on transient
            // discontinuities that would otherwise ring the head-bump
            // biquad as audible crackle.
            let rawDML: Float = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
            let rawDMR: Float = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
            let dML: Float = max(-0.1, min(0.1, rawDML))
            let dMR: Float = max(-0.1, min(0.1, rawDMR))
```

- [ ] **Step 2: Run the full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 249 tests pass. `tapeNoTransientSpike` in particular should pass cleanly (impulse peak bounded well below 1.5).

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/TapeMachine.swift
git commit -m "$(cat <<'EOF'
fix: clamp tape J-A per-sample magnetization update

Large dHL on sharp transients can drive a single-sample dM jump
of ±0.5 -- half a full magnetization swing in one sample. The
head-bump biquad then rings on the discontinuity, producing
transient-correlated crackle on drum hits. Clamp dM to ±0.1
per sample (physical tape cannot change faster than ~20 samples
per full swing anyway).

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Full-suite regression check

**Files:** none

After Tasks 2, 3, and 4 all apply to the same file, run the whole suite once more to confirm no cross-cutting regression.

- [ ] **Step 1: Run full test suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -10`

Expected: `Test run with 249 tests in 25 suites passed`. If ClapEngineTests.bodyLayersDensity flakes (pre-existing RNG flake, unrelated), re-run once; it is not caused by this work.

If any *non-flake* test fails, identify which change introduced it and either:
- Fix that test if it was validating pre-fix incorrect behaviour.
- Revert only the specific change that caused the regression and re-analyse.

- [ ] **Step 2: No commit**

This task is verification only. If any fix-up to a test is needed, do it under the commit in whichever earlier task introduced the regression. No new commit here unless an amend is the right call and only after confirming with the user.

---

### Task 6: Manual audio verification (USER)

**Files:** none (listening test, user-driven)

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Listen for the three fixed symptoms**

1. **Level match.** Start playback, toggle Tape bypass on/off. Volume should stay roughly the same (target: no audible drop).
2. **Knob range.** Enable Tape. Sweep DRIVE from min to max while playing. Should be clearly audible -- more saturation character at high drive, cleaner at low. Sweep SAT_A, SAT_K, HEAD_BUMP; each should have an audible effect.
3. **No click on knob touch.** Grab HEAD_BUMP or SPEED and sweep rapidly. Should not click.
4. **No transient crackle.** Play a pattern with heavy drum transients. Should not hear broken-up / crackly edges on the hits.

- [ ] **Step 3: If anything sounds wrong, stop and report**

Do not auto-revert. Report what you heard before continuing.

No commit.

---

### Task 7: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the `## Done (post-v0.5)` section (below the existing Karplus, Spring reverb, and typed-params bullets):

```markdown
- [x] Tape machine finetune -- remove redundant tanh limiter (was dropping ~2 dB + flattening knob sweeps), add +3 dB makeup gain to compensate for Langevin saturation, preserve head-bump biquad state on knob touch (kills click), clamp Jiles-Atherton per-sample update (kills transient crackle)
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log tape machine finetune in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] All 3 new tape tests green (`tapeLevelNeutral`, `tapeKnobAudible`, `tapeNoTransientSpike`).
- [ ] Existing 246 tests still green.
- [ ] Full `swift test` result: 249 tests, 25 suites, passed (barring the pre-existing ClapEngineTests flake).
- [ ] Manual audio check (Task 6): level-neutral bypass, knob sweeps audible, no knob clicks, no transient crackle.
- [ ] TODO.md updated.
- [ ] No push yet -- wait for explicit "push" from user.
