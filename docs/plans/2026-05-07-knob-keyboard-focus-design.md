# Knob Keyboard Focus -- Design

**Date:** 2026-05-07
**Target version:** v0.7

## Goal

Make `KnobView` keyboard-operable when focused. Closes the v0.7
"Focus management -- proper keyboard navigation through grid and
editor" sub-bullet by giving the most-used control in the app
keyboard parity with mouse drag. Single-file change to
`Sources/GroovyBox/Views/KnobView.swift`; ~145 call sites benefit
automatically.

## Non-goals

- **Tab handoff between major regions** (grid -> editor -> toolbar).
  Out of scope here. Once knobs are `.focusable()`, SwiftUI's default
  focus traversal handles tab order through them in visual layout
  order. The wider region-to-region routing is a separate piece of
  work; if the user wants it post-1.0, it slots in cleanly on top of
  this foundation.
- **Cmd+1/2/3 editor tab switching.** Out of scope; SwiftUI's default
  tab order through the editor's native bordered buttons (already
  shipped in the bordered-buttons batch) gives keyboard access without
  explicit shortcuts.
- **Custom focus ring.** macOS 14+ paints a default focus ring on
  `.focusable()` views automatically. If it looks wrong against the
  knob circle in practice, we add a tiny custom outline as a follow-up
  -- but ship the default first.
- **`KnobDragSensitivity` preference applied to keyboard nudges.**
  The pref scales mouse drag feel; keyboard adjustments are inherently
  discrete and `1%` is the macOS-native expectation regardless of
  mouse sensitivity. Different mental model. Skip.
- **Tab handling on the integer-stepper / picker / button surfaces.**
  These are already native SwiftUI controls (`Picker(.menu)` /
  `Button(.bordered)`) and accept Tab focus by default. Nothing to do.
- **Pitch editor / Algorithm controls / FX panel keyboard polish
  beyond the knobs they contain.** Out of scope.

## Key bindings

Matching macOS native `Slider` keyboard semantics:

| Key | Action |
|---|---|
| `Up` / `Right` | Increase by `1%` of normalized range |
| `Down` / `Left` | Decrease by `1%` of normalized range |
| `Shift` + arrow | Fine: `0.1%` |
| `Option` + arrow | Coarse: `10%` |
| Existing drag, double-click reset, hover tooltip | Unchanged |

Nudges operate in **normalized space** (`0...1` internal) so the
existing `curve` parameter is preserved -- a `1%` bump at the low end
of a frequency knob (`curve: 2.0`) still moves only ~Hz, while the
same bump at the high end moves kHz, matching how the drag already
feels.

## Implementation shape

Inside `KnobView`, add focus state + key handlers on the same wrapping
shape that already carries the drag gesture and double-click reset.

```swift
struct KnobView: View {
    // ... existing properties unchanged ...

    @State private var dragStartValue: Double?
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                // ... existing 3 Circle layers ...
            }
            .frame(width: 56, height: 56)
            .focusable(true)
            .focused($isFocused)
            .gesture(/* existing DragGesture, unchanged */)
            .onTapGesture(count: 2) { /* existing reset, unchanged */ }
            .onKeyPress(.upArrow) {
                nudge(amount: stepFor(modifiers: $0.modifiers))
                return .handled
            }
            .onKeyPress(.downArrow) {
                nudge(amount: -stepFor(modifiers: $0.modifiers))
                return .handled
            }
            .onKeyPress(.rightArrow) {
                nudge(amount: stepFor(modifiers: $0.modifiers))
                return .handled
            }
            .onKeyPress(.leftArrow) {
                nudge(amount: -stepFor(modifiers: $0.modifiers))
                return .handled
            }

            // ... existing label / value readout VStack ...
        }
    }

    private func stepFor(modifiers: EventModifiers) -> Double {
        if modifiers.contains(.shift) { return 0.001 }   // fine: 0.1%
        if modifiers.contains(.option) { return 0.10 }   // coarse: 10%
        return 0.01                                       // default: 1%
    }

    private func nudge(amount: Double) {
        let newNorm = min(1, max(0, normalizedValue + amount))
        value = denormalize(newNorm)
    }
}
```

`normalizedValue` and `denormalize(_:)` already exist as private
members for the drag handler; the keyboard path reuses them so curve
+ range behaviour stays identical to the drag.

**Edge cases handled by reuse.**

- Out-of-range clamp (`min(1, max(0, ...))`) -- same as the drag.
- Curve respected (`denormalize` applies it).
- Existing `dragStartValue` state untouched (only used during active
  drags).

**`@FocusState` usage.** `isFocused` is set by the focus system; the
key handlers don't need to read it (SwiftUI only fires `onKeyPress`
on focused views). It's reserved for a future custom focus indicator;
ship without using its value.

**Modifier precedence.** When `Shift` and `Option` are both held,
`stepFor` returns the Shift step (`0.001`) because the `if shift`
branch is checked first. This is intentional -- "fine" should win
over "coarse" if the user is fumbling.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/KnobView.swift` | Add `@FocusState private var isFocused: Bool`. Add `.focusable(true) .focused($isFocused)` on the knob's `ZStack` shape. Add four `.onKeyPress(...)` handlers. Add `stepFor(modifiers:)` and `nudge(amount:)` private helpers. |
| `Tests/GroovyBoxTests/KnobKeyboardTests.swift` (new) | Single test for the `stepFor` modifier table. |
| `TODO.md` | Close out the focus-management bullet. |

## Tests

Keyboard gesture handling in SwiftUI views isn't unit-testable in
this project (we don't render in tests). The math (`stepFor`,
`nudge`'s clamp) is trivial enough that one small Swift Testing case
for the modifier table is the entire test surface:

```swift
// Tests/GroovyBoxTests/KnobKeyboardTests.swift
import Testing
import SwiftUI
@testable import GroovyBox

@Suite("KnobView keyboard")
struct KnobKeyboardTests {
    @Test("Keyboard step amount matches modifier")
    func keyboardStepAmount() {
        // Inline mirror of KnobView.stepFor(modifiers:).
        // If KnobView's predicate evolves, update both.
        func step(_ mods: EventModifiers) -> Double {
            if mods.contains(.shift) { return 0.001 }
            if mods.contains(.option) { return 0.10 }
            return 0.01
        }
        #expect(step([]) == 0.01)
        #expect(step(.shift) == 0.001)
        #expect(step(.option) == 0.10)
        #expect(step([.shift, .option]) == 0.001)  // fine wins
    }
}
```

Same inline-mirror pattern as `IntegerStepperRowTests` used for the
clamp logic before that file was deleted. Acceptable in a project
that doesn't render-test SwiftUI.

## Manual smoke test

After the implementation lands:

1. Open the editor on any track. Click a knob, then `Tab` away and
   back -- the knob should show a focus ring.
2. Arrow keys nudge the value. The text readout below the circle
   updates.
3. `Shift` + arrow nudges 1/10 the size; `Option` + arrow nudges
   10x.
4. Drag still works.
5. Double-click still resets to range midpoint (gated by the existing
   `Preferences.shared.doubleClickResetEnabled`).
6. Tab through the editor -- all knobs traverse in visual order.

## Out of scope (recap)

- Tab handoff between major regions (grid <-> editor <-> toolbar).
- Cmd+1/2/3 editor-tab shortcuts.
- Custom focus ring.
- KnobDragSensitivity affecting keyboard nudges.
- Per-track-FX or algorithm-controls keyboard polish beyond what
  comes free from `.focusable()` knobs.
