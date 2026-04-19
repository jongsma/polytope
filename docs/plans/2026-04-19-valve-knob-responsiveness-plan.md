# Valve Knob Responsiveness Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make BIAS, SAG (with its ATK/REL), and EVEN knobs produce audible effect on typical audio-unit-normalised signals in the Valve master-bus effect.

**Architecture:** Three DSP tweaks in `Sources/GroovyBox/DSP/ValveAmplifier.swift`. BIAS moves from `bias/mu` (near-zero offset at audio scale) to `bias - 0.5` (centered so default stays neutral). SAG gain-reduction coefficient goes from 1× to 3× so max sag gives ~-5 dB instead of ~-2 dB. EVEN second-harmonic coefficient goes from 0.1 to 0.5. No new knobs, no default changes, no preset format change.

**Tech Stack:** Swift 6, Swift Testing, Accelerate / vDSP (unchanged).

**Spec:** `docs/plans/2026-04-19-valve-knob-responsiveness-design.md`

---

## Pre-flight

Five tasks. All on `main`. Each code task commits and keeps the full suite green. Manual audio check at the end.

---

### Task 1: Add failing regression tests

**Files:**
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

Add three tests that describe the fixed behaviour. Against the current unfixed code: `valveBiasAudible` and `valveEvenAudible` both FAIL (delta < threshold); `valveSagAudible` depends on where the threshold lands relative to the current ~1.3 dB gap -- may fail marginally or pass.

- [ ] **Step 1: Insert the three new tests**

Open `Tests/GroovyBoxTests/MasterBusTests.swift`. Find the tape test block (after `tapeNoTransientSpike`, before the suite's closing `}`). Add these three new `@Test` blocks:

```swift
    @Test("Valve BIAS knob produces audibly different output")
    func valveBiasAudible() {
        let sr = 44100
        let n = sr / 2  // 0.5 s
        // Deterministic 440 Hz sine, peak 0.3.
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            srcL[i] = 0.3 * sin(2 * .pi * 440 * t)
        }
        func renderAt(bias: Double) -> [Float] {
            let v = ValveAmplifier(sampleRate: sr)
            var params = v.defaultParams
            params["valve_bias"] = bias
            v.updateParams(params)
            var l = srcL
            var r = srcL
            v.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let low = renderAt(bias: 0.3)
        let high = renderAt(bias: 0.8)
        var sumSq: Float = 0
        for i in 0..<n {
            let d = high[i] - low[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(n)).squareRoot()
        // Unfixed code produces diffRms ~0.0001 (negligible).
        // After the fix, diffRms exceeds 0.01 easily.
        #expect(diffRms > 0.01,
                "BIAS sweep should produce audibly different output: diffRms = \(diffRms)")
    }

    @Test("Valve SAG knob produces at least 3 dB of gain reduction at max")
    func valveSagAudible() {
        let sr = 44100
        let n = sr / 2
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            srcL[i] = 0.3 * sin(2 * .pi * 440 * t)
        }
        func renderRMS(sag: Double) -> Float {
            let v = ValveAmplifier(sampleRate: sr)
            var params = v.defaultParams
            params["valve_sag_amt"] = sag
            v.updateParams(params)
            var l = srcL
            var r = srcL
            v.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            var sumSq: Float = 0
            for x in l { sumSq += x * x }
            return (sumSq / Float(n)).squareRoot()
        }
        let noSag = renderRMS(sag: 0.0)
        let maxSag = renderRMS(sag: 1.0)
        let dbDelta = 20 * log10(noSag / maxSag)
        // Unfixed: ~1.9 dB. Fixed: ~4.9 dB at sagL=0.25. Require >=3 dB.
        #expect(dbDelta >= 3.0,
                "SAG at max should reduce level by at least 3 dB: got \(dbDelta) dB (noSag=\(noSag), maxSag=\(maxSag))")
    }

    @Test("Valve EVEN knob produces audibly different output")
    func valveEvenAudible() {
        let sr = 44100
        let n = sr / 2
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            srcL[i] = 0.3 * sin(2 * .pi * 440 * t)
        }
        func renderAt(even: Double) -> [Float] {
            let v = ValveAmplifier(sampleRate: sr)
            var params = v.defaultParams
            params["valve_even"] = even
            v.updateParams(params)
            var l = srcL
            var r = srcL
            v.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let off = renderAt(even: 0.0)
        let on = renderAt(even: 1.0)
        var sumSq: Float = 0
        for i in 0..<n {
            let d = on[i] - off[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(n)).squareRoot()
        // Unfixed: ~0.003. Fixed: ~0.015-0.02. Require >= 0.008.
        #expect(diffRms > 0.008,
                "EVEN at max should produce audibly different output: diffRms = \(diffRms)")
    }
```

- [ ] **Step 2: Run the new tests to confirm expected red state**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter MasterBusTests 2>&1 | tail -40`

Expected:
- `valveBiasAudible` FAIL (`diffRms ~0.0001`, well below the 0.01 threshold).
- `valveSagAudible` FAIL or marginal PASS (the current ~1.9 dB gap is below the 3 dB threshold, so this should fail; it may squeak through if measurement variance lands the gap above 3 dB, which is unlikely but possible).
- `valveEvenAudible` FAIL (`diffRms ~0.003`, below the 0.008 threshold).
- All other MasterBus tests still pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "$(cat <<'EOF'
test: failing tests for valve knob responsiveness

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Fix BIAS — apply at signal scale, centered at 0.5

**Files:**
- Modify: `Sources/GroovyBox/DSP/ValveAmplifier.swift` (lines 126-131, the `triodeCurve` function)

Replace `bias / mu` with `(bias - 0.5)` so the offset lives at signal scale instead of triode-physical scale. Default `bias = 0.5` still produces symmetric cutoff (the curve is unchanged at default).

- [ ] **Step 1: Edit the triodeCurve function**

In `Sources/GroovyBox/DSP/ValveAmplifier.swift`, find:

```swift
    /// Child-Langmuir 3/2 power law triode, push-pull approximation.
    /// pow(x, 1.5) is approximated as x * sqrt(x) for x >= 0.
    private func triodeCurve(_ x: Float, mu: Float, drive: Float, bias: Float) -> Float {
        let vgk = x * drive
        let pos = max(vgk + bias / mu, 0)
        let neg = max(-vgk + bias / mu, 0)
        return pos * sqrt(pos) - neg * sqrt(neg)
    }
```

Replace with:

```swift
    /// Child-Langmuir 3/2 power law triode, push-pull approximation.
    /// pow(x, 1.5) is approximated as x * sqrt(x) for x >= 0.
    /// Bias is centered at 0.5 (symmetric); moves the cutoff point at
    /// audio-unit signal scale rather than triode-physical scale. At
    /// bias=0.5 the two halves clip symmetrically; at bias=0.3 the
    /// positive half cuts off earlier (cold biasing); at bias=0.8 both
    /// halves conduct (hot biasing, more second harmonic).
    private func triodeCurve(_ x: Float, mu: Float, drive: Float, bias: Float) -> Float {
        let vgk = x * drive
        let b = bias - 0.5
        let pos = max(vgk + b, 0)
        let neg = max(-vgk - b, 0)
        return pos * sqrt(pos) - neg * sqrt(neg)
    }
```

Note: the `mu` parameter is now unused in the body. Keep it in the signature for API stability across the rest of `process` which still passes it.

- [ ] **Step 2: Build and run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected:
- `valveBiasAudible` PASSES (diffRms should now be well above 0.01).
- `valveSagAudible` still fails (Task 3 fixes it).
- `valveEvenAudible` still fails (Task 4 fixes it).
- All other tests pass. The BIAS change at default (0.5) is a no-op so existing tests shouldn't regress.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/ValveAmplifier.swift
git commit -m "$(cat <<'EOF'
fix: valve BIAS at signal scale, centered at 0.5

The spec formula (bias/mu) is physically accurate for triode voltages
(~1-5 V) but produces a rounding-error offset on audio-unit-normalised
signals -- sweeping BIAS changed the output by 0.065 dB. Replace with
(bias - 0.5) so bias sits at signal scale: default 0.5 is a no-op
(symmetric cutoff, matches previous near-zero behaviour), and sweeping
to 0.3 or 0.8 actually moves the triode's asymmetric clipping knee.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Fix SAG — 3× gain-reduction coefficient

**Files:**
- Modify: `Sources/GroovyBox/DSP/ValveAmplifier.swift` (lines 99-100)

Multiply the sag term by 3 so the gain reduction at max `sagAmt` matches real plate-sag behaviour (~5 dB) instead of ~2 dB.

- [ ] **Step 1: Edit the sag gain lines**

In `Sources/GroovyBox/DSP/ValveAmplifier.swift`, find:

```swift
            let sagGainL = 1.0 / (1.0 + sagAmt * sagL)
            let sagGainR = 1.0 / (1.0 + sagAmt * sagR)
```

Replace with:

```swift
            // 3× multiplier gives ~-5 dB at max sagAmt with typical program
            // levels; the previous coefficient of 1 produced only ~-2 dB,
            // below the perceptibility threshold for "pumping" character.
            let sagGainL = 1.0 / (1.0 + 3.0 * sagAmt * sagL)
            let sagGainR = 1.0 / (1.0 + 3.0 * sagAmt * sagR)
```

- [ ] **Step 2: Build and run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected:
- `valveSagAudible` PASSES (dbDelta should now be around 5 dB, comfortably above the 3 dB threshold).
- `valveBiasAudible` still passes.
- `valveEvenAudible` still fails (Task 4 fixes it).
- All other tests pass.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/ValveAmplifier.swift
git commit -m "$(cat <<'EOF'
fix: valve SAG gain reduction scaled 3x for audible pumping

Previous 1x coefficient produced ~1.9 dB gain reduction at max
sag_amt -- below the threshold for perceived tube-style pumping.
Scale the sag term by 3 so max sag_amt gives ~4.9 dB of gain
reduction. SAG_ATK and SAG_REL become audible as a downstream
consequence since they're now controlling a real gain-reduction
effect.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Fix EVEN — 5× second-harmonic coefficient

**Files:**
- Modify: `Sources/GroovyBox/DSP/ValveAmplifier.swift` (lines 110-113)

Boost the second-harmonic injection coefficient from 0.1 to 0.5 so `even = 1.0` produces ~-17 dB 2nd harmonic instead of ~-30 dB.

- [ ] **Step 1: Edit the even-harmonic lines**

In `Sources/GroovyBox/DSP/ValveAmplifier.swift`, find:

```swift
            // Even harmonic trim (mild)
            if even > 0.01 {
                outL = outL + even * 0.1 * (outL * outL) * (outL >= 0 ? 1 : -1)
                outR = outR + even * 0.1 * (outR * outR) * (outR >= 0 ? 1 : -1)
            }
```

Replace with:

```swift
            // Even harmonic trim. Coefficient 0.5 gives ~-17 dB 2nd harmonic
            // at even=1.0 with typical outL peaks (~0.3) -- clearly audible
            // warmth. The previous 0.1 coefficient produced ~-30 dB,
            // barely perceptible on complex material.
            if even > 0.01 {
                outL = outL + even * 0.5 * (outL * outL) * (outL >= 0 ? 1 : -1)
                outR = outR + even * 0.5 * (outR * outR) * (outR >= 0 ? 1 : -1)
            }
```

- [ ] **Step 2: Build and run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected:
- `valveEvenAudible` PASSES (diffRms around 0.015-0.02, above the 0.008 threshold).
- `valveBiasAudible`, `valveSagAudible` still pass.
- All three tape tests and the rest of the suite pass.
- Known pre-existing ClapEngineTests flake may or may not trip; re-run once to confirm if it does.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/DSP/ValveAmplifier.swift
git commit -m "$(cat <<'EOF'
fix: valve EVEN harmonic coefficient boosted 5x

Previous 0.1 coefficient produced ~-30 dB 2nd harmonic at
even=1.0 -- barely audible on complex material. Scale to 0.5 so
max EVEN puts second harmonic at ~-17 dB, which reads as
clear "tube warmth" character.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Manual audio verification (USER)

**Files:** none.

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Enable VALVE and listen for the four symptoms**

1. **BIAS.** Sweep from 0.3 to 0.8. At 0.3 the signal should have more asymmetric clipping (stronger 3rd harmonic, slightly edgier). At 0.8 it should be softer (both halves conducting). Default 0.5 unchanged from before.
2. **SAG.** Raise SAG to max (1.0). Should hear clear dynamic pumping / breathing on sustained passages, especially on kick/snare patterns.
3. **SAG ATK and SAG REL.** With SAG at 0.6-1.0, sweep ATK and REL. Fast ATK bites down quickly on transients; slow ATK lets them through. Long REL leaves pumping trails on tails; short REL recovers quickly.
4. **EVEN.** Sweep 0 to 1.0. Should add perceptible "tube warmth" / second-harmonic colour to the signal, most audible on clean tonal content.

- [ ] **Step 3: If any of the four still feel wrong, report**

Do not auto-revert. Report what you heard. If EVEN at 1.0 sounds too harsh, we can drop the coefficient from 0.5 to 0.3 as noted in the spec's risks.

No commit.

---

### Task 6: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the `## Done (post-v0.5)` section (below the tape bullets):

```markdown
- [x] Valve knob responsiveness -- BIAS applied at signal scale (was ~0 dB across the knob), SAG gain-reduction coefficient 3x (was ~2 dB max pumping, now ~5 dB), EVEN second-harmonic coefficient 5x (was ~-30 dB, now ~-17 dB)
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log valve knob responsiveness in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] 3 new valve tests (`valveBiasAudible`, `valveSagAudible`, `valveEvenAudible`) green.
- [ ] Full `swift test` green (255 tests expected: 252 + 3 new).
- [ ] Manual audio (Task 5): all 4 valve knob behaviours audible.
- [ ] TODO.md updated.
- [ ] No push until user explicitly says push.
