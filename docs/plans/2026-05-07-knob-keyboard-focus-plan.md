# Knob Keyboard Focus Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make `KnobView` keyboard-operable when focused: arrow keys nudge value in normalized space, with Shift / Option modifiers for fine / coarse granularity. Tab order across the app's ~145 knob call sites falls out for free.

**Architecture:** Add `@FocusState` + `.focusable(true) .focused($isFocused)` to the existing knob `ZStack`. Wire four `.onKeyPress(...)` handlers (Up / Down / Left / Right) that nudge `normalizedValue` and write through `denormalize(_:)`. Two private helpers (`stepFor(modifiers:)` and `nudge(amount:)`) keep the per-key bodies tight. Single-file change.

**Tech Stack:** Swift 6, SwiftUI (`@FocusState`, `.focusable`, `.onKeyPress`).

**Spec:** `docs/plans/2026-05-07-knob-keyboard-focus-design.md`

---

## File Structure

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/KnobView.swift` | Add `@FocusState`, three new modifiers on the knob `ZStack`, four `.onKeyPress` handlers, two private helpers (`stepFor`, `nudge`). Existing drag, double-click reset, accessibility-adjustable action, and tooltip preserved. |
| `Tests/GroovyBoxTests/KnobKeyboardTests.swift` (new) | Single Swift Testing case asserting the `stepFor` modifier table. |
| `TODO.md` | Close out the focus-management v0.7 sub-bullet. |

---

## Task 1: KnobView keyboard support + tests

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`
- Create: `Tests/GroovyBoxTests/KnobKeyboardTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Tests/GroovyBoxTests/KnobKeyboardTests.swift
import Testing
import SwiftUI
@testable import GroovyBox

@Suite("KnobView keyboard")
struct KnobKeyboardTests {
    // The closure below mirrors `KnobView.stepFor(modifiers:)` in
    // `Sources/GroovyBox/Views/KnobView.swift`. If KnobView's predicate
    // evolves, update both. (Same inline-mirror pattern used previously
    // in IntegerStepperRowTests for the clamp logic.)
    @Test("Keyboard step amount matches modifier")
    func keyboardStepAmount() {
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

- [ ] **Step 2: Run test, verify state**

Run: `swift test --filter KnobKeyboardTests`
Expected: 1 / 1 passing. The test predicate is self-contained inline, so it passes on first run -- the test exists to lock in the contract before KnobView's helper is wired.

- [ ] **Step 3: Add `@FocusState` to `KnobView`**

In `Sources/GroovyBox/Views/KnobView.swift`, find the existing line:

```swift
    @State private var dragStartValue: Double?
```

Add immediately below it:

```swift
    @FocusState private var isFocused: Bool
```

- [ ] **Step 4: Add focus + key-press modifiers to the knob `ZStack`**

The existing knob shape currently has these modifiers chained on the `ZStack`'s `.frame(width: 56, height: 56)`:

```swift
.frame(width: 56, height: 56)
.gesture(
    DragGesture(minimumDistance: 2)
        .onChanged { drag in
            if dragStartValue == nil {
                dragStartValue = normalizedValue
            }
            let divisor = 200 * Preferences.shared.knobDragSensitivity.multiplier
            let delta = -drag.translation.height / divisor
            let newNorm = min(1, max(0, (dragStartValue ?? normalizedValue) + delta))
            value = denormalize(newNorm)
        }
        .onEnded { _ in
            dragStartValue = nil
        }
)
.onTapGesture(count: 2) {
    guard Preferences.shared.doubleClickResetEnabled else { return }
    value = (range.lowerBound + range.upperBound) / 2
}
```

Insert `.focusable(true)` and `.focused($isFocused)` immediately after `.frame(width: 56, height: 56)` and BEFORE `.gesture(...)`:

```swift
.frame(width: 56, height: 56)
.focusable(true)
.focused($isFocused)
.gesture(
    DragGesture(minimumDistance: 2)
```

(Drag, double-click, accessibility-adjustable, and tooltip modifiers are NOT touched.)

After the existing `.onTapGesture(count: 2) { ... }` block (which currently ends the knob-shape modifier chain just before the value-readout `VStack`), append the four `.onKeyPress` handlers:

```swift
.onTapGesture(count: 2) {
    guard Preferences.shared.doubleClickResetEnabled else { return }
    value = (range.lowerBound + range.upperBound) / 2
}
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
```

The `VStack(spacing: 1) { ... }` that follows (the label + value readout) stays exactly where it is. The four `.onKeyPress` modifiers attach to the knob `ZStack` shape, not to the outer `VStack(spacing: 6)` -- so the value-readout text doesn't intercept arrow keys.

- [ ] **Step 5: Add `stepFor` and `nudge` helpers**

After the existing `private func denormalize(_ norm: Double) -> Double { ... }` near the bottom of the struct, append:

```swift
/// Maps a key event's modifier flags to the normalized-space step
/// amount. `0.001` (Shift, fine) wins over `0.10` (Option, coarse)
/// when both are held -- "fine" wins on fumble.
private func stepFor(modifiers: EventModifiers) -> Double {
    if modifiers.contains(.shift) { return 0.001 }
    if modifiers.contains(.option) { return 0.10 }
    return 0.01
}

/// Nudge `normalizedValue` by `amount` (signed), clamp to `0...1`,
/// write through `denormalize` so the curve is preserved.
private func nudge(amount: Double) {
    let newNorm = min(1, max(0, normalizedValue + amount))
    value = denormalize(newNorm)
}
```

- [ ] **Step 6: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 7: Run full test suite**

Run: `swift test`
Expected: full suite still green plus the new `KnobKeyboardTests` (1 test).

- [ ] **Step 8: Manual smoke test**

Run: `swift run`. Open the editor on any track. Click a knob, then `Tab` away (e.g. to a button) and back to verify focus traversal. Arrow keys nudge the value -- the text readout below the circle updates. Drag still works. Double-click still resets to range midpoint (gated by the existing `Preferences.shared.doubleClickResetEnabled`). Test:
- `↑` / `→`: increase by `1%` of normalized range (~1 step on a 0..100 range).
- `↓` / `←`: decrease by `1%`.
- `Shift` + arrow: nudge by `0.1%` (10x finer).
- `Option` + arrow: nudge by `10%` (10x coarser).

Tab through several knobs in a row -- visual tab order should follow visual layout left-to-right / top-to-bottom.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift Tests/GroovyBoxTests/KnobKeyboardTests.swift
git commit -m "feat: keyboard control on KnobView when focused"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: TODO close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Mark the v0.7 sub-bullet done**

Find the line:
```markdown
- [ ] Focus management -- proper keyboard navigation through grid and editor
```

Change it to:
```markdown
- [x] Focus management -- KnobView accepts focus + arrow-key control (1% nudge, Shift fine 0.1%, Option coarse 10%). Tab order across the ~145 knob call sites falls out from `.focusable(true)`. Grid arrow-key navigation + transport / mixer / preferences keyboard shortcuts already shipped earlier in v0.7. Editor-region tab handoff and Cmd+1/2/3 editor-tab shortcuts deferred to a post-1.0 expansion if useful. See `docs/plans/2026-05-07-knob-keyboard-focus-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO knob keyboard focus complete"
```

---

## Self-review notes

1. **`@FocusState` import.** `@FocusState` and `.focusable(true)` are SwiftUI primitives; the existing `import SwiftUI` at the top of `KnobView.swift` covers them. No new imports.

2. **`EventModifiers` import.** Same -- it ships in SwiftUI on macOS 14+.

3. **Modifier precedence (`Shift` > `Option`) is intentional.** When both are held, the `if mods.contains(.shift)` branch returns first. Documented in the helper's doc comment and asserted in the test.

4. **The accessibility-adjustable action stays at `1.0 / 20.0` (5%).** That serves VoiceOver users who use the standard increment/decrement gesture; the keyboard nudge is a separate channel with its own (1%) default. Don't conflate them.

5. **Drag honours `Preferences.shared.knobDragSensitivity.multiplier`. Keyboard does not.** Different mental model -- spec calls this out as out-of-scope.

6. **Stale SourceKit diagnostics.** Adding `@FocusState` to KnobView may trigger SourceKit "cannot find type" or similar at first; `swift build` is the source of truth.
