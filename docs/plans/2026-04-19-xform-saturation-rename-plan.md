# Transformer → Saturation Rename + CORE Wiring Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Wire up the CORE preset on the transformer saturation effect, surface it as a discrete UI menu, rename the section to "SAT", and sharpen HARM/RESO so more knobs feel alive.

**Architecture:** Two files touched. `TransformerSaturation.swift` gets a static preset table and applies per-preset coefficient overrides during `process(...)`. `FXPanel.swift` gets a `xformCoreMenu` view (same pattern as `tapeSpeedMenu`) and rename of two labels.

**Tech Stack:** Swift 6, SwiftUI `Menu`, Accelerate/vDSP (unchanged).

**Spec:** `docs/plans/2026-04-19-xform-saturation-rename-design.md`

---

## Pre-flight

Five tasks. All on `main`. Each code task ends with a commit and green `swift test`. Manual audio check at the end.

---

### Task 1: Add failing regression tests

**Files:**
- Modify: `Tests/GroovyBoxTests/MasterBusTests.swift`

Two tests: preset distinctness + NaN safety. Both should FAIL before the DSP fix (Task 2) because currently all presets produce identical output -- distinctness test fails. NaN test probably already passes but locks in safety as we add preset-dependent biquad rebuilds.

- [ ] **Step 1: Insert the two tests after the last existing valve/tape test**

Open `Tests/GroovyBoxTests/MasterBusTests.swift`. Find the last `@Test` in the file (the valve or tape tests). Insert after its closing `}`, before the suite's closing `}`:

```swift
    @Test("xform CORE selects audibly distinct presets")
    func xformCoreSelectsPreset() {
        let sr = 44100
        let n = sr / 2  // 0.5 s
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            // Include some low content so bass-first saturation engages.
            srcL[i] = 0.4 * sin(2 * .pi * 60 * t) + 0.2 * sin(2 * .pi * 440 * t)
        }
        func renderAt(core: Double) -> [Float] {
            let x = TransformerSaturation(sampleRate: sr)
            var params = x.defaultParams
            params["xform_core"] = core
            params["xform_drive"] = 2.5  // push it a little so preset coloration surfaces
            x.updateParams(params)
            var l = srcL
            var r = srcL
            x.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let a = renderAt(core: 0)   // Neve
        let b = renderAt(core: 1)   // API
        let c = renderAt(core: 2)   // Vintage

        func rmsDiff(_ x: [Float], _ y: [Float]) -> Float {
            var s: Float = 0
            for i in 0..<x.count { let d = x[i] - y[i]; s += d * d }
            return (s / Float(x.count)).squareRoot()
        }
        let ab = rmsDiff(a, b)
        let ac = rmsDiff(a, c)
        let bc = rmsDiff(b, c)
        // Before the fix, all three renders are identical -> diffs are 0.
        // After the fix, each preset has distinct saturation / harmonic /
        // resonance character so pairwise RMS differences exceed 0.005.
        #expect(ab > 0.005, "Neve vs API too similar: rmsDiff \(ab)")
        #expect(ac > 0.005, "Neve vs Vintage too similar: rmsDiff \(ac)")
        #expect(bc > 0.005, "API vs Vintage too similar: rmsDiff \(bc)")
    }

    @Test("xform stays finite at extreme params across all presets")
    func xformNoNaNAcrossPresets() {
        let sr = 44100
        let n = 4410
        for core in 0.0 ... 3.0 {
            let x = TransformerSaturation(sampleRate: sr)
            var params = x.defaultParams
            params["xform_core"] = core
            params["xform_drive"] = 4.0
            params["xform_sat"] = 1.0
            params["xform_resonance"] = 0.3
            params["xform_harmonic"] = 1.0
            x.updateParams(params)
            var l = [Float](repeating: 0, count: n)
            var r = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let t = Float(i) / Float(sr)
                l[i] = 0.8 * sin(2 * .pi * 440 * t)
                r[i] = l[i]
            }
            x.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            for v in l { #expect(v.isFinite, "non-finite at core=\(core)") }
        }
    }
```

Note: `for core in 0.0 ... 3.0` using a ClosedRange of Double does not iterate automatically -- Swift requires `stride` or integer iteration. Use `for coreInt in 0...3 { let core = Double(coreInt); ... }` instead:

```swift
    @Test("xform stays finite at extreme params across all presets")
    func xformNoNaNAcrossPresets() {
        let sr = 44100
        let n = 4410
        for coreInt in 0...3 {
            let core = Double(coreInt)
            let x = TransformerSaturation(sampleRate: sr)
            var params = x.defaultParams
            params["xform_core"] = core
            params["xform_drive"] = 4.0
            params["xform_sat"] = 1.0
            params["xform_resonance"] = 0.3
            params["xform_harmonic"] = 1.0
            x.updateParams(params)
            var l = [Float](repeating: 0, count: n)
            var r = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let t = Float(i) / Float(sr)
                l[i] = 0.8 * sin(2 * .pi * 440 * t)
                r[i] = l[i]
            }
            x.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            for v in l { #expect(v.isFinite, "non-finite at core=\(core)") }
        }
    }
```

(Use the integer-loop version.)

- [ ] **Step 2: Run the tests to confirm red state**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter MasterBusTests 2>&1 | tail -30`

Expected:
- `xformCoreSelectsPreset` FAILS (all three rmsDiff values are 0 because `core` is currently ignored).
- `xformNoNaNAcrossPresets` PASSES (no non-finite samples at default xform behaviour).
- Other MasterBus tests still pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/MasterBusTests.swift
git commit -m "$(cat <<'EOF'
test: failing tests for xform CORE preset wiring

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Wire up CORE in TransformerSaturation

**Files:**
- Modify: `Sources/GroovyBox/DSP/TransformerSaturation.swift`

Add the preset table, apply it in `process`, rebuild filters when the preset changes, and fix the audibility of RESO / HARM. Remove the `_ = self.core` discard.

- [ ] **Step 1: Add the preset table and cached-state fields**

At the bottom of the `TransformerSaturation` class body, just before the closing `}`, add:

```swift
    /// Core preset table.
    /// Each tuple: (saturationMul, hpFreq, resonantFreq, harmMul, harmCenter).
    /// Index: 0=Neve, 1=API, 2=Vintage, 3=Custom.
    /// For Custom, hpFreq of -1 means "use the user's xform_hp knob".
    private static let corePresets: [(satMul: Float, hpFreq: Float, resFreq: Float,
                                       harmMul: Float, harmCenter: Float)] = [
        (1.0, 30,  9000,  1.0, 400),   // 0: Neve -- warm, generous 2nd
        (0.7, 50, 12000,  0.6, 300),   // 1: API -- punchy, tighter LF
        (1.4, 20,  7000,  1.3, 500),   // 2: Vintage -- more colour, rounder top
        (1.0, -1,  9000,  1.0, 400),   // 3: Custom -- hpFreq=-1 means use knob
    ]
```

Also add two cached-state fields near the existing `cachedHP` declaration (around line 38):

```swift
    private var cachedCore: Int = -1
    private var cachedResFreq: Float = -1
    private var cachedHarmCenter: Float = -1
```

- [ ] **Step 2: Replace the `process` method body**

Find the current `process(left:right:frameCount:sampleRate:)` method body (lines 63-133). Replace the entire method with:

```swift
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let drive = self.drive
        let saturation = self.saturation
        let hpFreq = self.hpFreq
        let resonance = self.resonance
        let harmonic = self.harmonic
        let fluxLeak = self.fluxLeak
        let mix = self.mix
        let core = max(0, min(Self.corePresets.count - 1, self.core))
        let preset = Self.corePresets[core]

        let sr = self.sampleRate

        // Effective values after applying preset.
        // Custom preset (hpFreq = -1) falls through to user's HP knob.
        let effectiveHpFreq = preset.hpFreq > 0 ? preset.hpFreq : Float(hpFreq)
        let effectiveSat = max(0, min(1, saturation * preset.satMul))
        let effectiveHarm = harmonic * preset.harmMul

        // Rebuild HP biquad when effective cutoff changes.
        // updateCoefficients preserves filter state so preset switches
        // do not click.
        if Double(effectiveHpFreq) != cachedHP {
            cachedHP = Double(effectiveHpFreq)
            let newL = BiquadFilter.highpass(cutoff: effectiveHpFreq, sampleRate: sr)
            let newR = BiquadFilter.highpass(cutoff: effectiveHpFreq, sampleRate: sr)
            hpL.updateCoefficients(from: newL)
            hpR.updateCoefficients(from: newR)
        }

        // Rebuild resonant + harmonic biquads when preset changes.
        if core != cachedCore {
            cachedCore = core
            cachedResFreq = preset.resFreq
            cachedHarmCenter = preset.harmCenter
            let rL = BiquadFilter.bandpass(center: preset.resFreq, bandwidth: 3000, sampleRate: sr)
            let rR = BiquadFilter.bandpass(center: preset.resFreq, bandwidth: 3000, sampleRate: sr)
            let hL = BiquadFilter.bandpass(center: preset.harmCenter, bandwidth: 600, sampleRate: sr)
            let hR = BiquadFilter.bandpass(center: preset.harmCenter, bandwidth: 600, sampleRate: sr)
            resonantL.updateCoefficients(from: rL)
            resonantR.updateCoefficients(from: rR)
            harmonicL.updateCoefficients(from: hL)
            harmonicR.updateCoefficients(from: hR)
        }

        let dt: Float = 1.0 / sr

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP + drive
            let hp1L = hpL.processSample(dryL * drive)
            let hp1R = hpR.processSample(dryR * drive)

            // Flux integration
            fluxL += hp1L * dt
            fluxR += hp1R * dt

            // Saturate flux with preset-scaled depth.
            fluxL = fluxSaturate(fluxL, sat: effectiveSat)
            fluxR = fluxSaturate(fluxR, sat: effectiveSat)

            // Differentiate back to voltage (multiply by sr cancels dt)
            var outL = (fluxL - fluxPrevL) * sr
            var outR = (fluxR - fluxPrevR) * sr
            fluxPrevL = fluxL
            fluxPrevR = fluxR

            // Flux bleed (prevents DC buildup)
            fluxL *= (1 - fluxLeak)
            fluxR *= (1 - fluxLeak)

            // Even-harmonic shelf boost with preset-scaled trim.
            // Coefficient 1.5 (was 0.5) so the knob has audible reach
            // at typical master-bus levels.
            let harmL = harmonicL.processSample(outL)
            let harmR = harmonicR.processSample(outR)
            outL += harmL * effectiveHarm * 1.5
            outR += harmR * effectiveHarm * 1.5

            // Self-resonance injection when level high.
            // Threshold 0.3 (was 0.7) so resonance fires at real master-
            // bus program levels instead of only on extreme peaks.
            if abs(outL) > 0.3 {
                outL += resonantL.processSample(outL) * resonance
            }
            if abs(outR) > 0.3 {
                outR += resonantR.processSample(outR) * resonance
            }

            // Safety clip
            let cL = tanh(outL)
            let cR = tanh(outR)

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }
```

Note: the `_ = self.core` discard is gone because `core` is now used. The `cachedHP` comparison uses `Double(...)` to match the existing `Double` type of that field.

- [ ] **Step 3: Build and run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -10`

Expected:
- `xformCoreSelectsPreset` PASSES (rmsDiff between presets now > 0.005).
- `xformNoNaNAcrossPresets` PASSES.
- All other tests pass. Known pre-existing `ClapEngineTests.bodyLayersDensity` flake may trip; re-run once if so.
- Count: 260 tests (258 + 2 new).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/TransformerSaturation.swift
git commit -m "$(cat <<'EOF'
fix: wire up xform CORE preset + sharpen RESO/HARM audibility

CORE now drives a static preset table (Neve/API/Vintage/Custom)
that scales saturation, overrides HP cutoff, moves resonant and
harmonic bandpass centers, and adjusts harmonic trim multiplier.
Filter state preserved across preset switches via
updateCoefficients(from:). Lower RESO threshold 0.7 -> 0.3 so
resonance actually fires at master-bus program levels. Boost
HARM coefficient 0.5 -> 1.5 so even-harmonic shelf has audible
reach. Presets 1 (API) and 2 (Vintage), which previously sounded
identical to Neve, now produce their distinct characters.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: UI rename + add CORE menu

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

Rename the section labels and add a `xformCoreMenu` private view. No changes to the underlying `@State private var xformCore` binding or param push plumbing.

- [ ] **Step 1: Rename the bypass button and add CORE menu to the knob row**

Find the `xformSection` view (around line 1007). Replace its body with:

```swift
    @ViewBuilder
    private var xformSection: some View {
        VStack(spacing: 8) {
            Button {
                xformBypass.toggle()
                pushAnalogState()
            } label: {
                Text(xformBypass ? "SAT OFF" : "SAT")
                    .font(GroovyTheme.mono(11, weight: .bold))
                    .foregroundStyle(xformBypass ? GroovyTheme.overlay1 : GroovyTheme.base)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 4)
                        .fill(xformBypass ? GroovyTheme.surface0 : GroovyTheme.accent))
            }
            .buttonStyle(.plain)

            HStack(spacing: 12) {
                KnobView(label: "DRIVE", value: $xformDrive, range: 0.5...4, color: GroovyTheme.accent)
                xformCoreMenu
                KnobView(label: "AMOUNT", value: $xformSat, range: 0...1, color: GroovyTheme.accent)
                KnobView(label: "HP", value: $xformHP, range: 10...120, color: GroovyTheme.accent)
                KnobView(label: "RESO", value: $xformResonance, range: 0...0.3, color: GroovyTheme.accent)
                KnobView(label: "HARM", value: $xformHarmonic, range: 0...1, color: GroovyTheme.accent)
                KnobView(label: "LEAK", value: $xformFluxLeak, range: 0...0.05, color: GroovyTheme.accent)
                KnobView(label: "MIX", value: $xformMix, range: 0...1, color: GroovyTheme.accent)
            }
        }
        .fixedSize()
    }
```

Changes: `XFORM` -> `SAT`, `XFORM OFF` -> `SAT OFF`, old `SAT` knob renamed to `AMOUNT`, new `xformCoreMenu` inserted between `DRIVE` and `AMOUNT`.

- [ ] **Step 2: Add the `xformCoreMenu` view**

Immediately after the `xformSection` closing `}`, add:

```swift
    private var xformCoreMenu: some View {
        let labels = ["Neve", "API", "Vintage", "Custom"]
        let idx = max(0, min(labels.count - 1, Int(xformCore)))
        return VStack(spacing: 6) {
            Menu {
                ForEach(Array(labels.enumerated()), id: \.offset) { i, label in
                    Button {
                        xformCore = Double(i)
                    } label: {
                        if i == idx {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                Text(labels[idx])
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(GroovyTheme.text)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            Text("CORE")
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
                .lineLimit(1)
        }
    }
```

(Mirrors the `tapeSpeedMenu` view that was added for tape SPEED.)

- [ ] **Step 3: Build and test**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: `Build complete!`.

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 260 tests pass (re-run once if the Clap flake trips).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "$(cat <<'EOF'
fix: rename XFORM section to SAT and expose CORE preset menu

Bypass button "XFORM" -> "SAT" (conceptually a saturation master-
bus module; transformer physics is the implementation detail).
Old "SAT" knob renamed to "AMOUNT" to avoid label clash with the
section label. New xformCoreMenu shows the 4 CORE presets
(Neve/API/Vintage/Custom) as a discrete menu, same pattern as
the tape SPEED menu. Placed between DRIVE and AMOUNT in the knob
row.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Manual audio verification (USER)

**Files:** none.

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Verify the three symptoms**

1. **Section label** now reads "SAT" / "SAT OFF" (not "XFORM").
2. **CORE menu** visible in the knob row showing the current preset name.
   Click to change between Neve / API / Vintage / Custom -- each preset
   should produce an audibly different character:
   - **Neve**: warm, generous low-mid 2nd-harmonic glow.
   - **API**: punchier, tighter low end (HP at 50 Hz), less mid boost.
   - **Vintage**: more coloured / rounder top end (HP lower, resonant
     freq lower, stronger saturation).
   - **Custom**: uses your HP knob and neutral multipliers.
3. **AMOUNT knob** (old SAT) should now measurably change the saturation
   depth, especially on bass-heavy content.
4. **RESO knob** should now have audible reach -- sweep it to hear the
   high resonant band add / remove sparkle on program peaks.
5. **HARM knob** should add audible 2nd-harmonic warmth around 200-500 Hz
   depending on preset.

- [ ] **Step 3: If anything is wrong, report**

Do not auto-revert. Report what you heard.

No commit.

---

### Task 5: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the `## Done (post-v0.5)` section (below the per-track FX UI state
bullet):

```markdown
- [x] SAT (was XFORM) master effect -- wire up CORE preset table (Neve/API/Vintage/Custom actually distinct now), surface CORE as a discrete menu, rename bypass button to SAT and SAT knob to AMOUNT, lower RESO threshold 0.7 -> 0.3 and raise HARM coefficient 0.5 -> 1.5 for audible reach
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log SAT (xform) rename + CORE wiring in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] 2 new xform tests green (`xformCoreSelectsPreset`, `xformNoNaNAcrossPresets`).
- [ ] Full `swift test` suite green (260 tests, 26 suites).
- [ ] Manual audio (Task 4): SAT label, CORE menu visible, each preset audibly distinct, AMOUNT / RESO / HARM all have audible knob sweep.
- [ ] TODO.md updated.
- [ ] No push until user explicitly says push.
