# Keyboard Shortcuts -- Design

**Date:** 2026-04-20
**Status:** Proposed (v0.7 sub-project)
**Related:** `TODO.md` v0.7 "Keyboard shortcuts" bullet, `docs/UI_GUIDELINES.md` Accessibility section

---

## Purpose

Enable keyboard-driven beat programming and playback control. The current app is mouse-only; adding HIG-compliant shortcuts makes the app feel like a native macOS drum machine and unblocks accessibility improvements in later v0.7 work.

## Shortcut scheme

| Key | Active when | Action |
| --- | --- | --- |
| Space | Window is key; no text field focused | Toggle play/stop |
| ↑ / ↓ | Sequencer grid has focus | Select previous / next track. Wraps (BASS → KICK → BASS). |
| ← / → | Sequencer grid has focus | Move step cursor left / right within the selected track's row. Wraps (step 15 → step 0). |
| Return / Enter | Sequencer grid has focus | Mirror the existing mouse-click-on-cell behaviour at the cursor cell: for `manual` rhythm mode, toggle the step; for `phase` mode, toggle the phase source; for every other algorithmic mode (Euclidean, Aksak, etc.), no-op. |
| Escape | Window is key | Close topmost overlay. Cascade order: Export sheet → Editor panel → no-op at root. |
| Cmd + S | Window is key; no text field focused | Save preset (existing handler). |
| Cmd + O | Window is key; no text field focused | Open preset (existing handler). |
| Cmd + E | Window is key; no text field focused | Export (existing handler). |

## State model

`ContentView` gains two new `@State` fields:

```swift
@State private var cursorStep: Int = 0
@FocusState private var gridFocused: Bool
```

The track component of the cursor reuses the existing `selectedTrack: String` state. Together `(selectedTrack, cursorStep)` identifies the cursor cell.

`gridFocused` controls whether arrow / Return keys are consumed and whether the cursor ring is rendered. Default focus is the grid on app launch via `.defaultFocus($gridFocused, true)`.

## Mouse / keyboard interaction

Clicking a step cell updates both `selectedTrack` and `cursorStep` to match so the next arrow-key press continues from the clicked position. This is a one-line change to the existing click handler on `MultiStepCell` (or to `TrackRow`'s step-click path).

Clicking a track label also updates `selectedTrack` (already does); the cursor step is left unchanged. If the clicked track's length equals `Const.steps` this is harmless; if future patterns vary step counts per track, `cursorStep` will need clamping.

## Cursor visual

A 1.5 pt outline in `theme.accent` around the `(selectedTrack, cursorStep)` cell. Visibility is gated by `cursorVisible`, which equals `gridFocused`: when the grid has focus, the cursor ring is drawn; when focus is elsewhere (editor text field, menu, OS panel), the ring is hidden so the user is not confused about which keyboard target is "live." The existing 2.5 pt `Color.primary.opacity(0.5)` playhead ring remains -- cursor and playhead are visually distinct and can overlap on the same cell without clashing (different widths, different colours).

`MultiStepCell` gets two new parameters:

```swift
let isCursor: Bool
let cursorVisible: Bool
```

Rendered via an additional `.overlay` on the rounded rectangle:

```swift
.overlay(
    RoundedRectangle(cornerRadius: 8)
        .strokeBorder(
            isCursor && cursorVisible ? theme.accent : Color.clear,
            lineWidth: 1.5
        )
)
```

The existing `borderColor` / `borderWidth` computed properties stay untouched — the cursor ring is a separate layer on top.

Note: `MultiStepCell` currently takes `color: Color` as a parameter (set by `TrackRow` from `theme.trackColor(track)`). The cursor ring is a thematic reference, but since we already pass one `Color` param we can pass `cursorColor: Color?` or `theme.accent` as another `Color` parameter without reintroducing `@Environment(\.theme)` into the cell. The parent `TrackRow` resolves the environment once and hands both down. Keeps the hot-loop leaf view pure.

## Escape cascade

`ContentView` adds a single `.onKeyPress(.escape)` handler returning `.handled` or `.ignored` based on state:

```swift
.onKeyPress(.escape) {
    if showExport {
        showExport = false
        return .handled
    } else if showEditor {
        showEditor = false
        return .handled
    }
    return .ignored
}
```

Standard macOS sheet-dismiss behaviour already handles Escape in NSSavePanel / NSOpenPanel / the SwiftUI `.sheet`, so the Export sheet arm is a safety net; the Editor panel arm is the real new behaviour (it's a custom transition, not a sheet).

## Implementation homes

- **Space, Cmd+S / O / E** live in `GroovyBoxApp.swift` as a new `ThemeMenuCommands`-style `Commands` struct (let's call it `KeyboardCommands`). They hang off the scene's `.commands { ... }` modifier. macOS routes key events through the menu, giving text fields first dibs automatically — no manual focus tracking required. The handlers wire into the existing `engine.togglePlayback()`, `savePreset()`, `openPreset()`, `onExport` bindings.

- **Arrows, Return** live on the `SequencerGrid` (or a modifier applied to it in `ContentView`) via `.onKeyPress(.upArrow)` / `.downArrow` / `.leftArrow` / `.rightArrow` / `.return`. They fire only when `gridFocused` is true, enforced by `.focusable()` + `@FocusState` binding and the fact that text fields elsewhere capture keys when focused.

- **Escape** lives on `ContentView` via `.onKeyPress(.escape)`. Window-level so it works regardless of which internal view has focus.

The three layers keep the concerns clean: window-global (menu commands), grid-local (focus-gated key presses), and window-level fallthrough (escape).

## Keyboard-navigation math

Extracted to a pure helper file `Sources/GroovyBox/KeyboardNavigation.swift` so the wrap logic is unit-testable without SwiftUI:

```swift
enum KeyboardNavigation {
    /// Wraps `(current + delta) mod count` into `[0, count)`.
    static func wrappedIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let raw = (current + delta) % count
        return raw < 0 ? raw + count : raw
    }

    /// Returns the track id at the wrapped offset.
    static func wrappedTrack(current: String, delta: Int, tracks: [String]) -> String {
        guard let idx = tracks.firstIndex(of: current), !tracks.isEmpty else {
            return tracks.first ?? current
        }
        let next = wrappedIndex(current: idx, delta: delta, count: tracks.count)
        return tracks[next]
    }
}
```

`ContentView` calls these on key press:

```swift
.onKeyPress(.leftArrow) {
    cursorStep = KeyboardNavigation.wrappedIndex(current: cursorStep, delta: -1, count: Const.steps)
    return .handled
}
.onKeyPress(.downArrow) {
    selectedTrack = KeyboardNavigation.wrappedTrack(current: selectedTrack, delta: 1, tracks: Const.tracks)
    return .handled
}
```

etc. Minimal view-local logic; all branching lives in the tested helper.

## Testing

`Tests/GroovyBoxTests/KeyboardNavigationTests.swift`:

- `wrappedIndex` wraps `(15, +1, 16)` to `0`.
- `wrappedIndex` wraps `(0, -1, 16)` to `15`.
- `wrappedIndex` no-op `(5, 0, 16)` returns `5`.
- `wrappedIndex` handles `delta > count` correctly (e.g. `(0, +17, 16)` returns `1`).
- `wrappedTrack` at end wraps to start; at start wraps to end.
- `wrappedTrack` returns first track when input is unknown.
- `wrappedIndex` returns 0 on empty count (defensive).

Keystroke dispatch itself is not unit-tested -- SwiftUI's `.onKeyPress` requires a UI test harness the project doesn't have. Manual verification during Task verification.

## Accessibility

- Set the grid as a focusable region: `.focusable(true)` bound to `$gridFocused`, plus `.focusEffect(...)` on SwiftUI 14 or a visual focus-ring fallback (the cursor ring doubles as a focus indicator).
- VoiceOver already announces tracks and steps. Selected-track changes get announced via existing `accessibilityValue` on the track button. Cursor-step changes don't need separate VoiceOver plumbing for v0.7 -- the cursor is a visual affordance for sighted users navigating by arrows; VoiceOver users use VO+arrow to traverse cells directly.
- Space shortcut does not conflict with VoiceOver (which uses VO+Space -- Ctrl+Option+Space).
- Escape follows the macOS convention: close topmost modal / overlay. VoiceOver users get the same behaviour.

The "Accessibility" section of `docs/UI_GUIDELINES.md` gets populated during Task 9-equivalent doc work for this sub-project.

## Out of scope

- Tab / Shift+Tab between editor panel sections. Standard SwiftUI behaviour applies when user tabs out of the grid.
- Number-key track jump (1-6 selects KICK-BASS). Deferred.
- Undo / redo (Cmd+Z, Cmd+Shift+Z). No undo system exists; separate project.
- Shift+arrow for beat-sized jumps (e.g. Shift+Right jumps 4 steps). Deferred.
- Modifier variations on Return (e.g. Shift+Return toggles a range). Deferred.
- Cmd+, for Preferences -- Preferences window is its own v0.7 sub-project and wires its own shortcut when shipped.
- Typing numeric keys to set BPM from anywhere. BPM control already accepts click-to-type.
- Keyboard shortcuts in the editor panel (knob arrow keys, menu pickers). Editor panel redesign is a separate v0.7 sub-project.

## Risk and mitigations

| Risk | Mitigation |
| --- | --- |
| Space consumed globally prevents typing spaces in the track rename text field. | `CommandGroup` / menu-hosted shortcuts give text fields first dibs on macOS; space in a focused `TextField` inserts a space character, doesn't fire the shortcut. Verified by SwiftUI's documented focus-chain behaviour. |
| Escape while an NSOpenPanel / NSSavePanel is open cancels the panel (OS behaviour) but then cascades into closing the editor panel too. | Those panels are modal: the `.onKeyPress(.escape)` on `ContentView` doesn't fire while the panel is up because focus is in the panel's process. No cascade needed. |
| Arrow keys intercepted globally would break VoiceOver rotor navigation and editor-panel knob nudging. | Arrows are scoped to the grid via `@FocusState`. When the editor panel gets focus (opens), `gridFocused` becomes false and arrow presses fall through to standard SwiftUI focus handling. |
| `cursorStep` could exceed a track's actual step count if per-track step counts become variable in the future. | Not a v0.7 concern -- all tracks use `Const.steps` (16). `cursorStep` is modulo-guarded by `wrappedIndex` against `Const.steps`. A comment in the helper flags this if per-track step counts ever diverge. |
| Default-focusing the grid on launch might surprise users who expect the toolbar or export panel to be first. | HIG convention: the primary editing surface (the grid) is the correct default focus target for a beat machine. |

## Files touched

- **Modify** `Sources/GroovyBox/GroovyBoxApp.swift` -- add `KeyboardCommands` struct alongside `ThemeMenuCommands`; attach via the same `.commands { }` chain.
- **Modify** `Sources/GroovyBox/ContentView.swift` -- add `cursorStep` `@State`, `gridFocused` `@FocusState`, `.focusable()`, `.onKeyPress` handlers for arrows/return/escape, wire escape cascade, wire cursor-step update into the `onSelectTrack` closure.
- **Modify** `Sources/GroovyBox/Views/SequencerGrid.swift` -- accept `cursorStep` and `cursorVisible` props, forward to `TrackRow`.
- **Modify** `Sources/GroovyBox/Views/TrackRow.swift` -- accept `cursorStep` + `cursorVisible`, pass `isCursor: step == cursorStep && isSelected` and `cursorVisible` + `cursorColor: theme.accent` into `MultiStepCell`. Update the mouse-click handler on each cell to also update `cursorStep` via a new closure param.
- **Create** `Sources/GroovyBox/KeyboardNavigation.swift` -- `KeyboardNavigation.wrappedIndex(...)` and `wrappedTrack(...)` pure functions.
- **Create** `Tests/GroovyBoxTests/KeyboardNavigationTests.swift` -- 7-ish wrap-math cases.
- **Modify** `docs/UI_GUIDELINES.md` -- populate the "Accessibility" section with the rule set established by this sub-project (focusable grid, VoiceOver passthrough, modifier-bare shortcut namespace).
- **Modify** `TODO.md` -- check off the "Keyboard shortcuts" bullet.

## Compat notes

- `.onKeyPress` requires macOS 14 — matches the project's deployment target.
- `@FocusState` is macOS 12+, no gate needed.
- `.defaultFocus(_:_:)` is macOS 14+, no gate needed.
