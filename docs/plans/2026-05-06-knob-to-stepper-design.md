# Integer Knobs -> Stepper Migration -- Design

**Date:** 2026-05-06
**Target version:** v0.7

## Goal

Migrate the 18 integer pattern knobs in
`Sources/GroovyBox/Views/AlgorithmControls/*.swift` from the custom
`KnobView` to native `Stepper` controls. Closes the v0.7 sub-bullet
"Replace custom KnobView with SwiftUI Slider where appropriate
(standard controls feel native)" -- with a tactical decision that
`Stepper` is the right native control for these specific values
(integers in small ranges) rather than `Slider`.

The 123 synth / FX / Dynamics / mixer KnobView call sites remain
knobs. They're the project's hardware-pedal identity, drive continuous
DSP parameters, and should not change.

## Non-goals

- **Migrating any continuous-value knob.** `PAN SPREAD`, `TIMBRE
  DRIFT` (in `PhaseControls`, `PolyrhythmControls`) and `DENSITY` (in
  `DrunkControls`) are 0..1 continuous values and stay as `KnobView`.
  They sit in the same panels as integer knobs but are conceptually
  the same shape as FX wet/dry mixes -- knob is the right metaphor.
- **Migrating FX / synth / dynamics / sound-editor knobs.** These are
  the project's hardware-pedal identity. CLAUDE.md flags Waveguide as
  the quality benchmark for new engines; the knob aesthetic is part
  of that identity.
- **Migrating MIX / wet-dry knobs.** These appear ~8 times in
  `FXPanel.swift`, sit visually next to FREQ / DECAY / FDBK knobs,
  and migrating them in isolation would break per-row consistency.
- **`Slider` migration anywhere.** The TODO bullet says "Slider where
  appropriate" but no integer-range value in this audit benefits from
  a slider over a stepper. Slider needs more horizontal space than
  the current knob layout, breaks the existing 3-up rows, and adds
  no precision over a Stepper for ranges <= 32. The bullet is
  satisfied by Stepper as the chosen native control.
- **Renaming or relocating any algorithm controls file.** Each
  `AlgorithmControls/*.swift` keeps its current path and struct name;
  only its internal layout changes.

## Migration list

| File | Knobs migrated | Range type | Continuous knobs preserved |
|---|---|---|---|
| `EuclideanControls.swift` | BEATS (K), STEPS (N), ROTATE | int | -- |
| `PolyrhythmControls.swift` | K1, N1, K2, N2, ROTATE | int | PAN SPREAD, TIMBRE DRIFT |
| `PhaseControls.swift` | OFFSET, ROTATE | int | PAN SPREAD, TIMBRE DRIFT |
| `CellularControls.swift` | RULE (special), ROTATE | int | -- |
| `GolombControls.swift` | ORDER, ROTATE | int | -- |
| `AksakControls.swift` | ROTATE | int | -- |
| `FibonacciControls.swift` | ROTATE | int | -- |
| `ManualControls.swift` | ROTATE | int | -- |
| `DrunkControls.swift` | ROTATE | int | DENSITY |

18 knobs migrate; 5 continuous knobs stay; 9 files touched. (23 total KnobView call sites in `AlgorithmControls/`.)

## Components

A small reusable wrapper keeps the per-file diffs tight and consistent.

### `IntegerStepperRow`

New struct in `Sources/GroovyBox/Views/IntegerStepperRow.swift`. A
labelled Stepper row that replaces the current "knob with `Int(...)`
cast" pattern.

```swift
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
```

### `RuleStepperRow`

In the same file. RULE-specific variant pairing the Stepper with a
TextField so users can type "110" instead of clicking the stepper 110
times. Standard macOS pattern (System Settings, Numbers, etc.).

```swift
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

The `.onChange` clamp guards against typed values outside `0...255`.
SwiftUI's `Stepper(in:)` already clamps its own +/- presses, so the
clamp is only needed for the TextField path.

## Per-file callsite shape

Each `AlgorithmControls/*.swift` swaps its
`HStack { KnobView, KnobView, KnobView }` row for
`VStack(spacing: 8) { IntegerStepperRow, IntegerStepperRow, ... }`.
The `@State` properties change from `Double` to `Int`, dropping the
`Int(...)` casts at the use sites.

### Before / after sketch (EuclideanControls)

Before:

```swift
@State private var k: Double = 3
@State private var n: Double = 8
@State private var rotate: Double = 0

HStack(spacing: 12) {
    KnobView(label: "BEATS (K)", value: $k, range: 0...Double(patternView.stepCount), color: color)
    KnobView(label: "STEPS (N)", value: $n, range: 1...Double(Const.maxSteps), color: color)
    KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
}
.onChange(of: k) { applyGenerator() }
.onChange(of: n) { applyGenerator() }
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

After:

```swift
@State private var k: Int = 3
@State private var n: Int = 8
@State private var rotate: Int = 0

VStack(spacing: 8) {
    IntegerStepperRow(label: "BEATS (K)", value: $k, range: 0...patternView.stepCount)
    IntegerStepperRow(label: "STEPS (N)", value: $n, range: 1...Const.maxSteps)
    IntegerStepperRow(label: "ROTATE", value: $rotate, range: 0...(patternView.stepCount - 1))
}
.onChange(of: k) { applyGenerator() }
.onChange(of: n) { applyGenerator() }
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
```

The preset-button row that follows (the "ALL EVEN", "RUMBA", etc.
buttons) stays unchanged; only the knob row at the top flips.

## Layout shift

Current `AlgorithmControls/*` use horizontal `HStack { KnobView, KnobView, KnobView }`
rows where each knob is `KnobView.slotWidth = 64pt` wide. Steppers
with text labels and value readouts are wider (~140pt each in
practice), so three-up horizontal rows would overflow the panel at
typical widths.

The migration flips each row to a vertical stack of `IntegerStepperRow`
items -- one row per parameter, label on the left, stepper on the
right. This is the canonical macOS pattern for discrete-value
parameter rows (System Settings, Mac App Store search filters,
Apple Numbers cell formats).

The vertical layout adds maybe 20-30pt of total panel height per
algorithm panel but is consistent with how `Form { }` would render
these. The visual feel shifts from "control panel with three big
knobs in a row" to "settings rows with steppers" -- this IS the
"feels native" intent of the v0.7 bullet.

## State migration detail

Existing call sites cast `Int(rotate)` etc. at every usage. Migrating
the `@State` to `Int` simplifies these:

```swift
// Before:
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
let gen = EuclideanGenerator(k: Int(k), n: Int(n))

// After:
.onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
let gen = EuclideanGenerator(k: k, n: n)
```

`loadFromMode()` -- the function that initialises the @State from the
existing `RhythmMode` -- also drops the `Double(...)` casts.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/IntegerStepperRow.swift` | New. `IntegerStepperRow` + `RuleStepperRow`. |
| `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift` | Migrate 3 knobs. Flip row to VStack. Drop Int / Double casts. |
| `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift` | Migrate 5 integer knobs (K1, N1, K2, N2, ROTATE). PAN SPREAD and TIMBRE DRIFT stay knobs. |
| `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift` | Migrate 2 integer knobs (OFFSET, ROTATE). PAN SPREAD and TIMBRE DRIFT stay knobs. |
| `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift` | Migrate ROTATE. Use RuleStepperRow for RULE. |
| `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift` | Migrate ORDER, ROTATE. |
| `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift` | Migrate ROTATE. |
| `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift` | Migrate ROTATE. |
| `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift` | Migrate ROTATE. |
| `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift` | Migrate ROTATE. DENSITY stays a knob. |
| `Tests/GroovyBoxTests/IntegerStepperRowTests.swift` | New. Clamp logic for the RuleStepperRow TextField path. |
| `TODO.md` | Close out the KnobView -> Slider sub-bullet. |

## Tests

The migration is purely presentational -- no behaviour change in the
algorithm generation. Existing tests (`EuclideanGeneratorTests`,
`CellularTests`, `RotationTests`, `RhythmGeneratorTests`, etc.) cover
the underlying generators directly and continue to assert the same
properties, so no new tests are needed for those.

One small test for `RuleStepperRow`'s clamping behaviour:

```swift
// Tests/GroovyBoxTests/IntegerStepperRowTests.swift
import Testing
@testable import GroovyBox

@Suite("IntegerStepperRow")
struct IntegerStepperRowTests {
    @Test("RuleStepperRow clamps out-of-range typed input")
    func ruleClampsOutOfRange() {
        // Direct logic test: simulate the .onChange clamp rule.
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(-5) == 0)
        #expect(clamp(300) == 255)
        #expect(clamp(110) == 110)
    }
}
```

The project doesn't do SwiftUI rendering tests, so we don't add any
for the row components themselves. Visual correctness is verified
manually.

## Manual smoke test

After all files migrate, open each algorithm mode on any track and
confirm:

- Stepper +/- buttons increment the integer value.
- Hold-arrow scrubs at the macOS-default rate.
- For Cellular: typing into the RULE field accepts numbers, clamps
  out-of-range entries (e.g. 999 -> 255), and the underlying
  generator updates as the value changes.
- For all modes: the resulting pattern in the grid matches what the
  previous knob-driven version produced for the same parameter
  values.
- The continuous-value knobs (PAN SPREAD, TIMBRE DRIFT, DENSITY) in
  the affected files still work and look like knobs.

## Out of scope (recap)

- Continuous-value knobs (DENSITY, PAN SPREAD, TIMBRE DRIFT) stay as
  KnobView.
- All FX / synth / dynamics / sound-editor knobs stay as KnobView.
- No `Slider` migrations anywhere -- `Stepper` is the right native
  control for these integer ranges.
- No renaming or relocation of any AlgorithmControls file.
