# Integer Knobs -> Stepper Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate the 18 integer pattern knobs in `Sources/GroovyBox/Views/AlgorithmControls/*.swift` from custom `KnobView` to native `Stepper`-based rows, closing the v0.7 sub-bullet "Replace custom KnobView with SwiftUI Slider where appropriate (standard controls feel native)".

**Architecture:** Add a small reusable `IntegerStepperRow` component (plus a `RuleStepperRow` variant pairing Stepper with TextField for the 0..255 range), then walk each algorithm-controls file swapping `HStack { KnobView, KnobView, ... }` for a vertical stack of stepper rows. `@State` properties flip from `Double` to `Int`; `Int(...)` / `Double(...)` casts at the call sites collapse. Continuous-value knobs (PAN SPREAD, TIMBRE DRIFT, DENSITY) stay as `KnobView`.

**Tech Stack:** Swift 6, SwiftUI (`Stepper`, `TextField` with `format: .number`).

**Spec:** `docs/plans/2026-05-06-knob-to-stepper-design.md`

---

## File Structure

### New files

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/Views/IntegerStepperRow.swift` | `IntegerStepperRow` (label + Stepper + value readout) and `RuleStepperRow` (label + TextField + Stepper, with clamp guard for 0..255). |
| `Tests/GroovyBoxTests/IntegerStepperRowTests.swift` | One small unit test for the RuleStepperRow clamping behaviour. |

### Modified files (9)

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift` | ROTATE knob -> stepper. |
| `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift` | ROTATE knob -> stepper. |
| `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift` | ROTATE knob -> stepper. |
| `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift` | ROTATE knob -> stepper. DENSITY stays a knob. |
| `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift` | BEATS (K), STEPS (N), ROTATE. Flip 3-up HStack to VStack of stepper rows. |
| `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift` | OFFSET, ROTATE. PAN SPREAD + TIMBRE DRIFT stay knobs. Split into two rows: stepper rows on top, continuous knobs below. |
| `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift` | ORDER, ROTATE. |
| `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift` | K1, N1, K2, N2, ROTATE. Nested STEM A / STEM B groups become labelled VStacks of stepper rows. |
| `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift` | RULE -> RuleStepperRow. ROTATE -> IntegerStepperRow. Keep preset-button row. |
| `TODO.md` | Close out the KnobView -> Slider sub-bullet. |

---

## Task 1: `IntegerStepperRow` + `RuleStepperRow` components

**Files:**
- Create: `Sources/GroovyBox/Views/IntegerStepperRow.swift`
- Create: `Tests/GroovyBoxTests/IntegerStepperRowTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Tests/GroovyBoxTests/IntegerStepperRowTests.swift
import Testing
@testable import GroovyBox

@Suite("IntegerStepperRow")
struct IntegerStepperRowTests {
    @Test("RuleStepperRow clamp logic clamps below the lower bound")
    func clampBelow() {
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(-5) == 0)
    }

    @Test("RuleStepperRow clamp logic clamps above the upper bound")
    func clampAbove() {
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(300) == 255)
    }

    @Test("RuleStepperRow clamp logic preserves in-range values")
    func clampInRange() {
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(110) == 110)
    }
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter IntegerStepperRowTests`
Expected: FAIL — module compiles but file structure missing. (Or simply: cannot find test target. The test imports the module; once the test file exists alongside the module's other tests, it compiles regardless of whether the new view file exists, because the tests don't reference `IntegerStepperRow` directly. The clamp logic is duplicated inline.)

If the tests pass on first run because the clamp logic is self-contained — that's fine. The test exists to lock in the invariant before the view code uses it. Move on to Step 3.

- [ ] **Step 3: Write the implementation**

```swift
// Sources/GroovyBox/Views/IntegerStepperRow.swift
import SwiftUI

/// Labelled Stepper row used by the AlgorithmControls panels for
/// integer pattern parameters (BEATS, STEPS, ROTATE, ORDER, OFFSET,
/// K1/N1/K2/N2). Replaces the previous "KnobView with Int(...) cast"
/// pattern. The label sits on the left, the value readout sits inside
/// the stepper's label slot on the right.
struct IntegerStepperRow: View {
    let label: String
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text(label)
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            Stepper(value: $value, in: range, step: 1) {
                Text("\(value)")
                    .font(.mono(.callout, weight: .semibold))
                    .monospacedDigit()
                    .frame(minWidth: 30, alignment: .trailing)
            }
            .labelsHidden()
        }
    }
}

/// RULE-specific stepper row pairing a TextField with a Stepper.
/// 0..255 is too wide for stepper-only entry, so users can type the
/// rule number directly. The `.onChange` clamp guards typed values
/// outside the range. SwiftUI's `Stepper(in:)` already clamps its own
/// +/- presses; the clamp is only needed for the TextField path.
struct RuleStepperRow: View {
    @Binding var value: Int
    let range: ClosedRange<Int>

    var body: some View {
        HStack {
            Text("RULE")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            TextField("", value: $value, format: .number)
                .textFieldStyle(.roundedBorder)
                .frame(width: 56)
                .multilineTextAlignment(.trailing)
                .monospacedDigit()
                .onChange(of: value) {
                    value = min(range.upperBound, max(range.lowerBound, value))
                }
            Stepper("", value: $value, in: range, step: 1)
                .labelsHidden()
        }
    }
}
```

- [ ] **Step 4: Run, verify passing**

Run: `swift test --filter IntegerStepperRowTests`
Expected: 3 / 3 passing.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: existing test count + 3 new tests pass.

- [ ] **Step 6: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/IntegerStepperRow.swift Tests/GroovyBoxTests/IntegerStepperRowTests.swift
git commit -m "feat: add IntegerStepperRow + RuleStepperRow components"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars. Match the project's recent-commit style.)

---

## Task 2: Migrate the four ROTATE-only files

**Files (modify):**
- `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`

These four files each have a single integer knob (`ROTATE`). The migration is mechanical: change the `@State` from `Double` to `Int`, replace the `KnobView` with `IntegerStepperRow`, drop the `Int(rotate)` and `Double(...)` casts.

- [ ] **Step 1: Migrate `AksakControls.swift`**

Replace the file's `@State private var rotate: Double = 0` with `@State private var rotate: Int = 0`.

Replace the `KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)` line with:

```swift
IntegerStepperRow(label: "ROTATE",
                  value: $rotate,
                  range: 0...(patternView.stepCount - 1))
```

Update `.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }` to:

```swift
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
```

Update `loadFromMode()`'s `rotate = Double(patternView.patternOffset(for: track))` to:

```swift
rotate = patternView.patternOffset(for: track)
```

The rest of the file (groups buttons, presets, formula text) stays unchanged.

- [ ] **Step 2: Migrate `FibonacciControls.swift`**

Same pattern as AksakControls. The file currently has:

```swift
@State private var rotate: Double = 0
// ...
KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
// ...
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
.onAppear { rotate = Double(patternView.patternOffset(for: track)) }
```

Becomes:

```swift
@State private var rotate: Int = 0
// ...
IntegerStepperRow(label: "ROTATE",
                  value: $rotate,
                  range: 0...(patternView.stepCount - 1))
// ...
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
.onAppear { rotate = patternView.patternOffset(for: track) }
```

- [ ] **Step 3: Migrate `ManualControls.swift`**

The file has:

```swift
@State private var rotate: Double = 0
// ...
KnobView(label: "ROTATE", value: $rotate, range: 0...Double(max(patternView.stepCount - 1, 1)), color: color)
// ...
.onChange(of: rotate) { applyRotation(Int(rotate)) }
.onAppear { rotate = Double(patternView.patternOffset(for: track)) }
```

Becomes:

```swift
@State private var rotate: Int = 0
// ...
IntegerStepperRow(label: "ROTATE",
                  value: $rotate,
                  range: 0...max(patternView.stepCount - 1, 1))
// ...
.onChange(of: rotate) { applyRotation(rotate) }
.onAppear { rotate = patternView.patternOffset(for: track) }
```

- [ ] **Step 4: Migrate `DrunkControls.swift`**

This file has TWO knobs but only ROTATE migrates. DENSITY stays a `KnobView`.

Current:

```swift
@State private var density: Double = 0.4
@State private var rotate: Double = 0
// ...
HStack(spacing: 12) {
    KnobView(label: "DENSITY", value: $density, range: 0...1, color: color)

    Button { applyGenerator() } label: { /* REROLL button */ }
    .buttonStyle(.plain)

    KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
}
// ...
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
// ...
.onAppear { loadFromMode() }
```

Becomes (split into two rows: a horizontal row for the DENSITY knob + REROLL button; a stepper row for ROTATE below):

```swift
@State private var density: Double = 0.4
@State private var rotate: Int = 0
// ...
VStack(spacing: 12) {
    HStack(spacing: 12) {
        KnobView(label: "DENSITY", value: $density, range: 0...1, color: color)

        Button { applyGenerator() } label: { /* REROLL button -- unchanged */ }
        .buttonStyle(.plain)
    }

    IntegerStepperRow(label: "ROTATE",
                      value: $rotate,
                      range: 0...(patternView.stepCount - 1))
}
// ...
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
// ...
```

In `loadFromMode()`, replace `rotate = Double(patternView.patternOffset(for: track))` with:

```swift
rotate = patternView.patternOffset(for: track)
```

The REROLL button literal stays exactly as it is — only the wrapping HStack/VStack structure shifts.

- [ ] **Step 5: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: green (no behaviour change).

- [ ] **Step 7: Manual smoke test**

Run: `swift run`. Pick the Aksak / Fibonacci / Manual / Drunk rhythm modes on any track. Confirm:
- ROTATE stepper +/- buttons increment the value.
- The pattern in the grid rotates correctly.
- For Drunk: DENSITY knob still works as a knob; REROLL button still rerolls.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift
git commit -m "feat: ROTATE steppers in Aksak/Fibonacci/Manual/Drunk"
```

---

## Task 3: Migrate `EuclideanControls.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`

EuclideanControls has 3 integer knobs (BEATS, STEPS, ROTATE) currently in a 3-up `HStack`. Migrate to a `VStack` of stepper rows.

- [ ] **Step 1: Replace the @State block**

Find:

```swift
@State private var k: Double = 3
@State private var n: Double = 8
@State private var rotate: Double = 0
```

Replace with:

```swift
@State private var k: Int = 3
@State private var n: Int = 8
@State private var rotate: Int = 0
```

- [ ] **Step 2: Replace the knob HStack with a VStack of stepper rows**

Find:

```swift
HStack(spacing: 12) {
    KnobView(label: "BEATS (K)", value: $k, range: 0...Double(patternView.stepCount), color: color)
    KnobView(label: "STEPS (N)", value: $n, range: 1...Double(Const.maxSteps), color: color)
    KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
}
```

Replace with:

```swift
VStack(spacing: 8) {
    IntegerStepperRow(label: "BEATS (K)",
                      value: $k,
                      range: 0...patternView.stepCount)
    IntegerStepperRow(label: "STEPS (N)",
                      value: $n,
                      range: 1...Const.maxSteps)
    IntegerStepperRow(label: "ROTATE",
                      value: $rotate,
                      range: 0...(patternView.stepCount - 1))
}
```

- [ ] **Step 3: Update onChange / loadFromMode / applyGenerator**

The `.onChange(of: k) { applyGenerator() }` and `.onChange(of: n) { applyGenerator() }` lines stay as-is (the bindings are now Int but the closure body doesn't need changes).

Update `.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }` to:

```swift
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
```

Update `applyGenerator()`:

```swift
private func applyGenerator() {
    let gen = EuclideanGenerator(k: k, n: n)
    patternView.setRhythmMode(track: track, mode: .euclidean(gen))
}
```

(Drop the `Int(...)` casts.)

Update `loadFromMode()`:

```swift
private func loadFromMode() {
    if case .euclidean(let gen) = patternView.rhythmMode(for: track) {
        k = gen.k
        n = gen.n
    }
    rotate = patternView.patternOffset(for: track)
}
```

(Drop the `Double(...)` casts.)

The preset buttons block (`ForEach(EuclideanGenerator.presets, ...)`) stays exactly as-is, but inside the button action the `k = Double(preset.k)` / `n = Double(preset.n)` lines become:

```swift
k = preset.k
n = preset.n
```

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: green.

- [ ] **Step 6: Manual smoke test**

Open the Euclidean mode. Use the steppers to set BEATS=3, STEPS=8, ROTATE=2 and verify the pattern matches what the previous knob-driven version produced (a classic 3-against-8 with a 2-step rotation). Click a preset button (e.g. "RUMBA") and verify k/n update.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift
git commit -m "feat: integer steppers in EuclideanControls"
```

---

## Task 4: Migrate `PhaseControls.swift` and `GolombControls.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`

PhaseControls has 2 integer knobs (OFFSET, ROTATE) and 2 continuous knobs (PAN SPREAD, TIMBRE DRIFT) that stay. GolombControls has 2 integer knobs (ORDER, ROTATE) plus a descriptive `Text` between them.

### Step 1: Migrate `PhaseControls.swift`

Replace the @State block:

```swift
// Before
@State private var offset: Double = 0
@State private var panSpread: Double = 0.6
@State private var timbreDrift: Double = 0.15
@State private var rotate: Double = 0

// After
@State private var offset: Int = 0
@State private var panSpread: Double = 0.6
@State private var timbreDrift: Double = 0.15
@State private var rotate: Int = 0
```

Replace the body's HStack with a VStack split into integer-stepper-rows on top and continuous-knobs below:

```swift
var body: some View {
    VStack(spacing: 12) {
        VStack(spacing: 8) {
            IntegerStepperRow(label: "OFFSET",
                              value: $offset,
                              range: 0...(patternView.stepCount - 1))
            IntegerStepperRow(label: "ROTATE",
                              value: $rotate,
                              range: 0...(patternView.stepCount - 1))
        }
        HStack(spacing: 12) {
            KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
            KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
        }
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 16)
    .onChange(of: offset) { applyGenerator() }
    .onChange(of: panSpread) {
        patternView.setPanSpread(track: track, spread: Float(panSpread))
    }
    .onChange(of: timbreDrift) {
        patternView.setTimbreDrift(track: track, drift: Float(timbreDrift))
    }
    .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
    .onAppear { loadFromMode() }
}
```

(Note: the `Int(rotate)` cast in the `.onChange(of: rotate)` closure is dropped.)

Update `applyGenerator()`:

```swift
private func applyGenerator() {
    let source: [Bool]
    if case .phase(let existing) = patternView.rhythmMode(for: track) {
        source = existing.source
    } else {
        source = patternView.steps(for: track)
    }
    let gen = PhaseGenerator(source: source, offset: offset)
    patternView.setRhythmMode(track: track, mode: .phase(gen))
}
```

(Drop `Int(offset)`.)

Update `loadFromMode()`:

```swift
private func loadFromMode() {
    if case .phase(let gen) = patternView.rhythmMode(for: track) {
        offset = gen.offset
    }
    panSpread = Double(patternView.panSpread(for: track))
    timbreDrift = Double(patternView.timbreDrift(for: track))
    rotate = patternView.patternOffset(for: track)
}
```

(Drop `Double(gen.offset)` and `Double(patternView.patternOffset(for: track))`. The `panSpread` / `timbreDrift` Float-to-Double casts stay since those are Float on the model side.)

### Step 2: Migrate `GolombControls.swift`

Replace the @State block:

```swift
// Before
@State private var order: Double = 5
@State private var rotate: Double = 0

// After
@State private var order: Int = 5
@State private var rotate: Int = 0
```

Replace the body's HStack with a VStack:

```swift
var body: some View {
    VStack(spacing: 8) {
        IntegerStepperRow(label: "ORDER",
                          value: $order,
                          range: 4...8)

        Text("Order \(order) Golomb ruler")
            .font(.mono(.body))
            .foregroundStyle(Color.secondary.opacity(0.6))

        IntegerStepperRow(label: "ROTATE",
                          value: $rotate,
                          range: 0...(patternView.stepCount - 1))
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 16)
    .onChange(of: order) { applyGenerator() }
    .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
    .onAppear { loadFromMode() }
}
```

(The descriptive Text gets `\(order)` directly since order is now Int.)

Update `applyGenerator()`:

```swift
private func applyGenerator() {
    let gen = GolombGenerator(order: order, totalSteps: patternView.stepCount)
    patternView.setRhythmMode(track: track, mode: .golomb(gen))
}
```

Update `loadFromMode()`:

```swift
private func loadFromMode() {
    if case .golomb(let gen) = patternView.rhythmMode(for: track) {
        order = gen.order
    }
    rotate = patternView.patternOffset(for: track)
}
```

### Step 3: Build

Run: `swift build`
Expected: clean.

### Step 4: Run full suite

Run: `swift test`
Expected: green.

### Step 5: Manual smoke test

Open Phase mode and confirm OFFSET / ROTATE steppers work and the PAN SPREAD / TIMBRE DRIFT knobs still drag continuously. Open Golomb mode and confirm ORDER stepper updates the descriptive text and the pattern.

### Step 6: Commit

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift
git commit -m "feat: integer steppers in Phase + Golomb controls"
```

---

## Task 5: Migrate `PolyrhythmControls.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`

The most complex layout. Five integer knobs (K1, N1, K2, N2, ROTATE) currently in nested STEM A / STEM B horizontal groups, plus PAN SPREAD / TIMBRE DRIFT continuous knobs.

- [ ] **Step 1: Replace the @State block**

```swift
// Before
@State private var k1: Double = 3
@State private var n1: Double = 8
@State private var k2: Double = 4
@State private var n2: Double = 8
@State private var panSpread: Double = 0.6
@State private var timbreDrift: Double = 0.15
@State private var rotate: Double = 0

// After
@State private var k1: Int = 3
@State private var n1: Int = 8
@State private var k2: Int = 4
@State private var n2: Int = 8
@State private var panSpread: Double = 0.6
@State private var timbreDrift: Double = 0.15
@State private var rotate: Int = 0
```

- [ ] **Step 2: Replace the body**

```swift
var body: some View {
    VStack(spacing: 16) {
        HStack(alignment: .top, spacing: 24) {
            VStack(spacing: 4) {
                Text("STEM A")
                    .font(.mono(.callout, weight: .bold))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                VStack(spacing: 8) {
                    IntegerStepperRow(label: "K1",
                                      value: $k1,
                                      range: 0...patternView.stepCount)
                    IntegerStepperRow(label: "N1",
                                      value: $n1,
                                      range: 1...Const.maxSteps)
                }
            }

            VStack(spacing: 4) {
                Text("STEM B")
                    .font(.mono(.callout, weight: .bold))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                VStack(spacing: 8) {
                    IntegerStepperRow(label: "K2",
                                      value: $k2,
                                      range: 0...patternView.stepCount)
                    IntegerStepperRow(label: "N2",
                                      value: $n2,
                                      range: 1...Const.maxSteps)
                }
            }
        }

        HStack(spacing: 12) {
            KnobView(label: "PAN SPREAD", value: $panSpread, range: 0...1, color: color)
            KnobView(label: "TIMBRE DRIFT", value: $timbreDrift, range: 0...1, color: color)
        }

        IntegerStepperRow(label: "ROTATE",
                          value: $rotate,
                          range: 0...(patternView.stepCount - 1))
    }
    .padding(.horizontal, 24)
    .padding(.vertical, 16)
    .onChange(of: k1) { applyGenerator() }
    .onChange(of: n1) { applyGenerator() }
    .onChange(of: k2) { applyGenerator() }
    .onChange(of: n2) { applyGenerator() }
    .onChange(of: panSpread) {
        patternView.setPanSpread(track: track, spread: Float(panSpread))
    }
    .onChange(of: timbreDrift) {
        patternView.setTimbreDrift(track: track, drift: Float(timbreDrift))
    }
    .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
    .onAppear { loadFromMode() }
}
```

The STEM A / STEM B header layout is preserved (VStacks with the bold label on top). The two integer steppers per stem stack vertically inside each. ROTATE moves to its own row at the bottom for clarity. PAN SPREAD / TIMBRE DRIFT continuous knobs sit in the middle row.

- [ ] **Step 3: Update `applyGenerator()`**

```swift
private func applyGenerator() {
    let gen = PolyrhythmGenerator(k1: k1, n1: n1, k2: k2, n2: n2)
    patternView.setRhythmMode(track: track, mode: .polyrhythm(gen))
}
```

- [ ] **Step 4: Update `loadFromMode()`**

```swift
private func loadFromMode() {
    if case .polyrhythm(let gen) = patternView.rhythmMode(for: track) {
        k1 = gen.k1
        n1 = gen.n1
        k2 = gen.k2
        n2 = gen.n2
    }
    panSpread = Double(patternView.panSpread(for: track))
    timbreDrift = Double(patternView.timbreDrift(for: track))
    rotate = patternView.patternOffset(for: track)
}
```

- [ ] **Step 5: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: green.

- [ ] **Step 7: Manual smoke test**

Open Polyrhythm mode. Set K1=3, N1=8, K2=4, N2=8 and verify the resulting two-stem pattern matches the previous knob-driven version. Drag the PAN SPREAD knob and confirm it still feels continuous.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift
git commit -m "feat: integer steppers in PolyrhythmControls"
```

---

## Task 6: Migrate `CellularControls.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`

CellularControls is the only file using `RuleStepperRow` for the 0..255 RULE input. ROTATE uses the standard `IntegerStepperRow`.

- [ ] **Step 1: Replace the @State block**

```swift
// Before
@State private var rule: Double = 90
@State private var rotate: Double = 0

// After
@State private var rule: Int = 90
@State private var rotate: Int = 0
```

- [ ] **Step 2: Replace the body's knob row**

The current knob row:

```swift
HStack(spacing: 12) {
    KnobView(label: "RULE \(Int(rule))", value: $rule, range: 0...255, color: color)
    KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
}
```

Becomes:

```swift
VStack(spacing: 8) {
    RuleStepperRow(value: $rule, range: 0...255)
    IntegerStepperRow(label: "ROTATE",
                      value: $rotate,
                      range: 0...(patternView.stepCount - 1))
}
```

The preset-button row that follows (`ForEach(CellularGenerator.presets, ...)`) stays exactly as it is. Inside the button action, change `rule = Double(ruleNum)` to:

```swift
rule = ruleNum
```

- [ ] **Step 3: Update `.onChange` and `loadFromMode`**

`.onChange(of: rule) { applyGenerator() }` stays as-is (closure body unchanged).

Update `.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }` to:

```swift
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
```

Update `applyGenerator()`:

```swift
private func applyGenerator() {
    let gen = CellularGenerator(rule: rule, totalSteps: patternView.stepCount)
    patternView.setRhythmMode(track: track, mode: .cellular(gen))
}
```

Update `loadFromMode()`:

```swift
private func loadFromMode() {
    if case .cellular(let gen) = patternView.rhythmMode(for: track) {
        rule = gen.rule
    }
    rotate = patternView.patternOffset(for: track)
}
```

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: green.

- [ ] **Step 6: Manual smoke test**

Open Cellular mode. Type "110" in the RULE TextField — the underlying generator should switch to rule 110 (a Turing-complete classic). Try typing "999" — the value should clamp to 255 on commit. Click a preset button (e.g. "Rule 30") and verify the TextField updates. Use the +/- stepper to step through nearby rules.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift
git commit -m "feat: RULE TextField + ROTATE stepper in CellularControls"
```

---

## Task 7: TODO close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Update the v0.7 KnobView bullet**

Find the line in the "Native UI refresh" sub-bullet section:

```markdown
- [ ] Replace custom KnobView with SwiftUI Slider where appropriate (standard controls feel native)
```

Change it to:

```markdown
- [x] Replace custom KnobView with native control where appropriate -- 18 integer pattern knobs in `AlgorithmControls/*` migrated to `Stepper` (RULE uses `TextField` + `Stepper`). Synth / FX / Dynamics / SoundEditor knobs stay as `KnobView` (hardware-pedal identity). See `docs/plans/2026-05-06-knob-to-stepper-design.md`.
```

- [ ] **Step 2: Verify**

Run: `grep -n "KnobView" TODO.md`
Expected: only the closed-bullet line above plus any historical mentions in `## Done` sections; no remaining open work referencing the migration.

- [ ] **Step 3: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO knob-to-stepper migration complete"
```

---

## Manual smoke test (full)

After all 7 tasks, run `swift run` and walk every algorithm mode in turn (Aksak, Cellular, Drunk, Euclidean, Fibonacci, Golomb, Manual, Phase, Polyrhythm). For each:

- Confirm every stepper +/- works.
- Confirm the resulting pattern in the grid matches expectations.
- For Cellular: type a value into the RULE field and verify the pattern updates.
- For files with surviving continuous knobs (Drunk DENSITY, Phase PAN SPREAD / TIMBRE DRIFT, Polyrhythm PAN SPREAD / TIMBRE DRIFT): confirm those still drag like knobs.

If any panel layout looks wrong (overflow, weird spacing), file as a follow-up — the underlying behaviour change is the spec, layout polish can iterate separately.

---

## Self-review notes

1. **`Const.maxSteps`.** Verified to exist (`grep -n "maxSteps" Sources/GroovyBox/Models/Constants.swift`); used in EuclideanControls / PolyrhythmControls. The migration preserves its use unchanged.

2. **Stepper accessibility.** `Stepper` is fully VoiceOver-friendly out of the box; the `IntegerStepperRow`'s `Text(label)` doubles as the row label. No additional `.accessibilityLabel` needed.

3. **The plan does not introduce tooltips on the new controls.** The original knobs didn't carry `.tooltip(...)` either (these are pattern-shape values; tooltip pressure is on engine/FX knobs). If we want to add `.help` for future polish, that's a separate small follow-up.

4. **`.padding(.horizontal, 24)` and `.padding(.vertical, 16)` on each AlgorithmControls panel are preserved.** The migration keeps the outer panel padding identical so the editor layout doesn't shift relative to its container.
