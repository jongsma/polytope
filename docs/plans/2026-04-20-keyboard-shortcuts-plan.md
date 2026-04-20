# Keyboard Shortcuts Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add keyboard-driven beat programming (arrow keys + cursor + Return) and transport shortcuts (Space, Cmd+S/O/E, Escape cascade) to GroovyBox.

**Architecture:** A `cursorStep` `@State` on `ContentView` plus the existing `selectedTrack` identifies the edit cursor cell. Grid focus is gated by `@FocusState`; arrows/Return/Escape use SwiftUI's `.onKeyPress` API. Transport shortcuts live as `.keyboardShortcut` modifiers directly on the existing TransportBar `Button`s — no NotificationCenter bridge needed. Pure wrap math lives in a testable helper.

**Tech Stack:** Swift 6, SwiftUI (`.onKeyPress`, `@FocusState`, `.keyboardShortcut`, `.focusable`, `.defaultFocus` -- all macOS 14+), Swift Testing.

**Spec:** `docs/plans/2026-04-20-keyboard-shortcuts-design.md`

---

## File Structure

**New files:**
- `Sources/GroovyBox/KeyboardNavigation.swift` -- pure wrap-math helpers (`wrappedIndex`, `wrappedTrack`).
- `Tests/GroovyBoxTests/KeyboardNavigationTests.swift` -- unit tests for the wrap math.

**Modified files:**
- `Sources/GroovyBox/Views/TrackRow.swift` -- `TrackRow` accepts `cursorStep`, `cursorVisible`, `onCellClick`; passes `isCursor` / `cursorVisible` / `cursorColor` to `MultiStepCell`. `MultiStepCell` adds the cursor ring overlay.
- `Sources/GroovyBox/Views/SequencerGrid.swift` -- accepts `cursorStep`, `cursorVisible`, `onCellClick`; forwards to `TrackRow`.
- `Sources/GroovyBox/ContentView.swift` -- adds `cursorStep` `@State`, `gridFocused` `@FocusState`, `.focusable` + `.focused` + `.defaultFocus`, `.onKeyPress` handlers for arrows / Return / Escape, wires `onCellClick` to update selectedTrack + cursorStep.
- `Sources/GroovyBox/Views/TransportBar.swift` -- `.keyboardShortcut(.space, modifiers: [])` on the play button, `.keyboardShortcut("s" / "o" / "e", modifiers: .command)` on the three file-action buttons.
- `docs/UI_GUIDELINES.md` -- populate the "Accessibility" section with the keyboard-shortcut convention established by this sub-project.
- `TODO.md` -- check off the "Keyboard shortcuts" bullet.

---

## Task 1: `KeyboardNavigation` helper (TDD)

**Files:**
- Create: `Tests/GroovyBoxTests/KeyboardNavigationTests.swift`
- Create: `Sources/GroovyBox/KeyboardNavigation.swift`

- [ ] **Step 1: Write failing tests for `wrappedIndex`**

Create `Tests/GroovyBoxTests/KeyboardNavigationTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Keyboard Navigation Tests")
struct KeyboardNavigationTests {

    @Test("wrappedIndex advances within bounds")
    func advanceInBounds() {
        #expect(KeyboardNavigation.wrappedIndex(current: 5, delta: 1, count: 16) == 6)
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: 1, count: 16) == 1)
    }

    @Test("wrappedIndex wraps forward at the top edge")
    func wrapForward() {
        #expect(KeyboardNavigation.wrappedIndex(current: 15, delta: 1, count: 16) == 0)
    }

    @Test("wrappedIndex wraps backward at the bottom edge")
    func wrapBackward() {
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: -1, count: 16) == 15)
    }

    @Test("wrappedIndex handles large deltas")
    func largeDelta() {
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: 17, count: 16) == 1)
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: -17, count: 16) == 15)
    }

    @Test("wrappedIndex returns 0 for empty count")
    func emptyCount() {
        #expect(KeyboardNavigation.wrappedIndex(current: 0, delta: 1, count: 0) == 0)
    }
}
```

- [ ] **Step 2: Run to confirm the tests fail to compile**

Run: `swift test --filter KeyboardNavigationTests 2>&1 | tail -10`
Expected: compile errors -- `KeyboardNavigation` is undefined.

- [ ] **Step 3: Create `KeyboardNavigation.swift` with `wrappedIndex`**

Create `Sources/GroovyBox/KeyboardNavigation.swift`:

```swift
import Foundation

enum KeyboardNavigation {
    /// Shifts `current` by `delta` within `[0, count)`, wrapping at both edges.
    /// Returns 0 if `count <= 0`.
    static func wrappedIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let raw = (current + delta) % count
        return raw < 0 ? raw + count : raw
    }
}
```

- [ ] **Step 4: Run tests and confirm they pass**

Run: `swift test --filter KeyboardNavigationTests 2>&1 | tail -10`
Expected: 5 tests pass.

- [ ] **Step 5: Write failing tests for `wrappedTrack`**

Append to `Tests/GroovyBoxTests/KeyboardNavigationTests.swift` (inside the struct, before the closing `}`):

```swift
    @Test("wrappedTrack advances within the tracks array")
    func trackAdvance() {
        let tracks = ["kick", "snare", "hihat", "openhat", "clap", "bass"]
        #expect(KeyboardNavigation.wrappedTrack(current: "kick", delta: 1, tracks: tracks) == "snare")
        #expect(KeyboardNavigation.wrappedTrack(current: "snare", delta: -1, tracks: tracks) == "kick")
    }

    @Test("wrappedTrack wraps at both ends")
    func trackWrap() {
        let tracks = ["kick", "snare", "hihat", "openhat", "clap", "bass"]
        #expect(KeyboardNavigation.wrappedTrack(current: "bass", delta: 1, tracks: tracks) == "kick")
        #expect(KeyboardNavigation.wrappedTrack(current: "kick", delta: -1, tracks: tracks) == "bass")
    }

    @Test("wrappedTrack falls back to first track for unknown input")
    func trackUnknown() {
        let tracks = ["kick", "snare", "hihat"]
        #expect(KeyboardNavigation.wrappedTrack(current: "unknown", delta: 1, tracks: tracks) == "kick")
    }
```

- [ ] **Step 6: Run to confirm failure**

Run: `swift test --filter KeyboardNavigationTests 2>&1 | tail -10`
Expected: compile error -- `KeyboardNavigation.wrappedTrack` is undefined.

- [ ] **Step 7: Implement `wrappedTrack`**

Append to `Sources/GroovyBox/KeyboardNavigation.swift`:

```swift
extension KeyboardNavigation {
    /// Returns the track id at `current`'s wrapped position after shifting by `delta`.
    /// Returns the first track if `current` is not present in `tracks`. Returns
    /// `current` unchanged if `tracks` is empty.
    static func wrappedTrack(current: String, delta: Int, tracks: [String]) -> String {
        guard !tracks.isEmpty else { return current }
        guard let idx = tracks.firstIndex(of: current) else { return tracks[0] }
        let next = wrappedIndex(current: idx, delta: delta, count: tracks.count)
        return tracks[next]
    }
}
```

- [ ] **Step 8: Run full keyboard suite; confirm all 8 tests pass**

Run: `swift test --filter KeyboardNavigationTests 2>&1 | tail -10`
Expected: 8 tests pass.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/KeyboardNavigation.swift Tests/GroovyBoxTests/KeyboardNavigationTests.swift
git commit -m "feat: add KeyboardNavigation wrap-math helper

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: Add cursor ring to `MultiStepCell`

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift` (`MultiStepCell` struct only, bottom of file)

- [ ] **Step 1: Add three new parameters to `MultiStepCell`**

Edit `Sources/GroovyBox/Views/TrackRow.swift`. Find the `MultiStepCell` property block:

```swift
struct MultiStepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let isMultiStem: Bool
    let stemAOn: Bool
    let stemBOn: Bool
    let onToggle: () -> Void
```

Add three new `let`s after `let stemBOn: Bool`, before `let onToggle`:

```swift
    let isCursor: Bool
    let cursorVisible: Bool
    let cursorColor: Color
```

The final property block becomes:

```swift
struct MultiStepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let isMultiStem: Bool
    let stemAOn: Bool
    let stemBOn: Bool
    let isCursor: Bool
    let cursorVisible: Bool
    let cursorColor: Color
    let onToggle: () -> Void
```

- [ ] **Step 2: Add the cursor overlay to the body**

Find the existing `body` of `MultiStepCell`:

```swift
    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
        }
        .buttonStyle(.plain)
    }
```

Replace with:

```swift
    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isCursor && cursorVisible ? cursorColor : Color.clear,
                            lineWidth: 1.5
                        )
                )
        }
        .buttonStyle(.plain)
    }
```

The cursor ring is a separate `.overlay` after the existing playhead ring so the two can coexist on the same cell without conflict.

- [ ] **Step 3: Verify the build still fails because `TrackRow` hasn't been updated**

Run: `swift build 2>&1 | tail -10`
Expected: build fails with errors about missing arguments to `MultiStepCell` init (`isCursor`, `cursorVisible`, `cursorColor`) in `TrackRow`.

The build will stay broken until Task 3 updates `TrackRow`.

Do NOT commit yet -- this file change must land with Task 3's change to keep the commit compiling.

---

## Task 3: Plumb cursor through `TrackRow`, add cell-click closure

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift` (`TrackRow` struct, top of file)

- [ ] **Step 1: Add three new parameters to `TrackRow`**

Find the `TrackRow` property block:

```swift
struct TrackRow: View {
    let track: String
    let patternView: PatternView
    let isSelected: Bool
    let currentStep: Int
    let onSelect: () -> Void

    @Environment(\.theme) private var theme
```

Add three new `let`s after `let onSelect: () -> Void`, before the `@Environment` line:

```swift
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (Int) -> Void
```

The final property block becomes:

```swift
struct TrackRow: View {
    let track: String
    let patternView: PatternView
    let isSelected: Bool
    let currentStep: Int
    let onSelect: () -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (Int) -> Void

    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Pass the new parameters into `MultiStepCell` and wire the cell-click closure**

Find the existing `MultiStepCell(...)` invocation and its trailing closure in `TrackRow.body`:

```swift
                    MultiStepCell(
                        isActive: isActive,
                        velocity: velocity,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor,
                        isMultiStem: isMultiStem,
                        stemAOn: stemAOn,
                        stemBOn: stemBOn
                    ) {
                        let mode = patternView.rhythmMode(for: track)
                        if case .manual = mode {
                            patternView.toggleStep(track: track, step: step)
                        } else if case .phase = mode {
                            patternView.togglePhaseSource(track: track, step: step)
                        }
                    }
```

Replace with:

```swift
                    MultiStepCell(
                        isActive: isActive,
                        velocity: velocity,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor,
                        isMultiStem: isMultiStem,
                        stemAOn: stemAOn,
                        stemBOn: stemBOn,
                        isCursor: isSelected && step == cursorStep,
                        cursorVisible: cursorVisible,
                        cursorColor: theme.accent
                    ) {
                        let mode = patternView.rhythmMode(for: track)
                        if case .manual = mode {
                            patternView.toggleStep(track: track, step: step)
                        } else if case .phase = mode {
                            patternView.togglePhaseSource(track: track, step: step)
                        }
                        onCellClick(step)
                    }
```

Two changes:
- Added `isCursor: isSelected && step == cursorStep` (the cursor highlights the cursor cell only when the row's track is the selected track).
- Added `cursorVisible: cursorVisible` and `cursorColor: theme.accent` pass-throughs.
- The closure now calls `onCellClick(step)` after the mode-switch block so that clicking any cell also updates the cursor in the parent view.

- [ ] **Step 3: Verify build still fails because `SequencerGrid` hasn't been updated**

Run: `swift build 2>&1 | tail -10`
Expected: build fails with errors about missing arguments to `TrackRow` init (`cursorStep`, `cursorVisible`, `onCellClick`) in `SequencerGrid`.

Do NOT commit yet.

---

## Task 4: Plumb cursor through `SequencerGrid`

**Files:**
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift`

- [ ] **Step 1: Add three new parameters to `SequencerGrid`**

Find the `SequencerGrid` property block:

```swift
struct SequencerGrid: View {
    let patternView: PatternView
    let selectedTrack: String
    let currentStep: Int
    let onSelectTrack: (String) -> Void
    @Environment(\.theme) private var theme
```

Add three new `let`s after `let onSelectTrack`, before the `@Environment` line:

```swift
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (String, Int) -> Void
```

The final property block becomes:

```swift
struct SequencerGrid: View {
    let patternView: PatternView
    let selectedTrack: String
    let currentStep: Int
    let onSelectTrack: (String) -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (String, Int) -> Void
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Forward the new parameters into `TrackRow`**

Find the existing `TrackRow(...)` invocation in the `ForEach(Const.tracks)` loop:

```swift
                TrackRow(
                    track: track,
                    patternView: patternView,
                    isSelected: track == selectedTrack,
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) }
                )
```

Replace with:

```swift
                TrackRow(
                    track: track,
                    patternView: patternView,
                    isSelected: track == selectedTrack,
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) },
                    cursorStep: cursorStep,
                    cursorVisible: cursorVisible,
                    onCellClick: { step in onCellClick(track, step) }
                )
```

The `onCellClick` closure inside the `ForEach` partially applies the loop's `track` so `ContentView` receives `(String, Int)` pairs.

- [ ] **Step 3: Verify the build still fails because `ContentView` hasn't been updated**

Run: `swift build 2>&1 | tail -10`
Expected: build fails with errors about missing arguments to `SequencerGrid` init (`cursorStep`, `cursorVisible`, `onCellClick`) in `ContentView`.

Do NOT commit yet.

---

## Task 5: Add cursor state + grid focus to `ContentView`; wire cell-click

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Add the new state**

Find the existing `@State` block at the top of `ContentView`:

```swift
    @State private var engine = SequencerEngine()
    @State private var selectedTrack = "kick"
    @State private var showEditor = false
    @State private var showExport = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme
```

Add two new lines after `showExport`, before the `@Environment` lines:

```swift
    @State private var cursorStep: Int = 0
    @FocusState private var gridFocused: Bool
```

- [ ] **Step 2: Wire the new parameters into `SequencerGrid`**

Find the existing `SequencerGrid(...)` invocation:

```swift
                    SequencerGrid(
                        patternView: engine.patternView,
                        selectedTrack: selectedTrack,
                        currentStep: engine.currentStep,
                        onSelectTrack: { track in
                            selectedTrack = track
                            showEditor = true
                        }
                    )
```

Replace with:

```swift
                    SequencerGrid(
                        patternView: engine.patternView,
                        selectedTrack: selectedTrack,
                        currentStep: engine.currentStep,
                        onSelectTrack: { track in
                            selectedTrack = track
                            showEditor = true
                        },
                        cursorStep: cursorStep,
                        cursorVisible: gridFocused,
                        onCellClick: { track, step in
                            selectedTrack = track
                            cursorStep = step
                        }
                    )
                    .focusable(true)
                    .focused($gridFocused)
                    .defaultFocus($gridFocused, true)
```

Three new modifiers on the grid:
- `.focusable(true)` makes the grid a focus target.
- `.focused($gridFocused)` binds the `@FocusState` to the grid region.
- `.defaultFocus($gridFocused, true)` default-focuses the grid on app launch so Space / arrows work immediately.

The `onCellClick` handler mirrors the spec: clicking any cell updates both the selected track and the cursor position. It does NOT open the editor (that is reserved for `onSelectTrack`, which fires on track-label click).

- [ ] **Step 3: Verify clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build. No errors.

- [ ] **Step 4: Run tests**

Run: `swift test --filter KeyboardNavigationTests 2>&1 | tail -5`
Expected: 8 tests pass (unchanged by this task but a sanity check).

- [ ] **Step 5: Commit (bundles Tasks 2-5)**

Tasks 2-5 are a single logical change -- the cursor state and its visual plumbing through four files. Commit them together now that the build is clean.

```bash
git add Sources/GroovyBox/Views/TrackRow.swift Sources/GroovyBox/Views/SequencerGrid.swift Sources/GroovyBox/ContentView.swift
git commit -m "feat: add edit-cursor state and visual ring to the sequencer grid

Cursor position is (selectedTrack, cursorStep). Click-on-cell updates
both so keyboard picks up from where the mouse left off. Cursor ring is
theme.accent 1.5pt, only rendered when the grid has focus. Keeps the
playhead ring (Color.primary 2.5pt) distinct.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 6: Arrow + Return key handlers

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Attach the four arrow handlers to the grid**

Find the `SequencerGrid(...)` block you just updated. It ends with:

```swift
                    .focusable(true)
                    .focused($gridFocused)
                    .defaultFocus($gridFocused, true)
```

Append the four `.onKeyPress` modifiers after `.defaultFocus(...)`:

```swift
                    .focusable(true)
                    .focused($gridFocused)
                    .defaultFocus($gridFocused, true)
                    .onKeyPress(.upArrow) {
                        selectedTrack = KeyboardNavigation.wrappedTrack(
                            current: selectedTrack, delta: -1, tracks: Const.tracks)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        selectedTrack = KeyboardNavigation.wrappedTrack(
                            current: selectedTrack, delta: 1, tracks: Const.tracks)
                        return .handled
                    }
                    .onKeyPress(.leftArrow) {
                        cursorStep = KeyboardNavigation.wrappedIndex(
                            current: cursorStep, delta: -1, count: Const.steps)
                        return .handled
                    }
                    .onKeyPress(.rightArrow) {
                        cursorStep = KeyboardNavigation.wrappedIndex(
                            current: cursorStep, delta: 1, count: Const.steps)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        let mode = engine.patternView.rhythmMode(for: selectedTrack)
                        if case .manual = mode {
                            engine.patternView.toggleStep(track: selectedTrack, step: cursorStep)
                        } else if case .phase = mode {
                            engine.patternView.togglePhaseSource(track: selectedTrack, step: cursorStep)
                        }
                        return .handled
                    }
```

The Return handler mirrors the existing mouse-click path in `TrackRow` exactly: toggle the step for `manual` rhythm mode, toggle phase source for `phase` mode, and do nothing for all other algorithmic modes (Euclidean, Aksak, etc.).

Because these are attached to the `SequencerGrid` subtree and the tree is gated by `.focused($gridFocused)`, SwiftUI only routes the key events here when the grid has focus. Text fields elsewhere in the view hierarchy retain key input when they are focused.

- [ ] **Step 2: Verify clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 3: Manual smoke test**

Run `swift run`. Confirm:
1. App launches; a faint cursor ring appears on the kick row's first step (position `(kick, 0)`).
2. Pressing Right / Left moves the ring across the kick row; wraps at step 15 -> 0 and 0 -> 15.
3. Pressing Down / Up moves the ring through tracks kick -> snare -> hihat -> openhat -> clap -> bass; wraps.
4. Default track mode is `manual` for the drum tracks. Pressing Return toggles the cell at the cursor.
5. Press any algorithmic mode's track (e.g. the BASS track, which defaults to Waveguide engine but likely uses one of the algorithms): Return has no effect. Confirm the mode-gate logic matches mouse-click behavior.
6. Click a cell with the mouse; the cursor ring moves to the clicked cell and the track selection updates.

Quit (Cmd+Q).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/ContentView.swift
git commit -m "feat: arrow keys navigate the grid, Return toggles the cursor step

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 7: Escape cascade

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Attach `.onKeyPress(.escape)` at the outer ZStack**

Find the outer `ZStack(alignment: .bottom) { ... }` in `ContentView.body`. It currently ends with:

```swift
        }
        .sheet(isPresented: $showExport) {
            ExportView(
                patternView: engine.patternView,
                sampleCache: engine.sampleCache,
                engine: engine,
                isPresented: $showExport
            )
        }
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.25), value: showEditor)
        .onAppear {
            engine.initBridge()
        }
    }
```

Append `.onKeyPress(.escape)` after `.onAppear`:

```swift
        }
        .sheet(isPresented: $showExport) {
            ExportView(
                patternView: engine.patternView,
                sampleCache: engine.sampleCache,
                engine: engine,
                isPresented: $showExport
            )
        }
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.25), value: showEditor)
        .onAppear {
            engine.initBridge()
        }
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
    }
```

The cascade hits Export first, then Editor, then falls through. The `.onKeyPress(.escape)` at the ZStack level fires for any focus subtree descendant of `ContentView`, so Escape works whether the grid has focus or whether focus has drifted to another focusable region.

Note: macOS `NSSavePanel` / `NSOpenPanel` run in their own modal and do NOT fall through to this handler -- the OS closes them on Escape before this sees the event.

- [ ] **Step 2: Verify clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 3: Manual smoke test**

Run `swift run`.
1. Click a track label to open the editor. Press Escape -- editor closes.
2. Click Export. The export sheet appears. Press Escape -- sheet closes.
3. Open export, then close it, then open editor. Press Escape -- editor closes.
4. With no overlay open, press Escape -- nothing happens (no crash, no visual glitch).

Quit.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/ContentView.swift
git commit -m "feat: Escape closes topmost overlay (Export sheet then Editor panel)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 8: Transport shortcuts on TransportBar buttons

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`

- [ ] **Step 1: Add Cmd+S to the SAVE button**

Find the existing SAVE button block:

```swift
                Button {
                    onSave?()
                } label: {
                    Text("SAVE")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save preset")
```

Add `.keyboardShortcut("s", modifiers: .command)` after `.accessibilityLabel("Save preset")`:

```swift
                Button {
                    onSave?()
                } label: {
                    Text("SAVE")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save preset")
                .keyboardShortcut("s", modifiers: .command)
```

- [ ] **Step 2: Add Cmd+O to the OPEN button**

Find the OPEN button block (same pattern as SAVE). Add `.keyboardShortcut("o", modifiers: .command)` after its `.accessibilityLabel("Open preset")`:

```swift
                Button {
                    onOpen?()
                } label: {
                    Text("OPEN")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open preset")
                .keyboardShortcut("o", modifiers: .command)
```

- [ ] **Step 3: Add Cmd+E to the EXPORT button**

Find the EXPORT button. Add `.keyboardShortcut("e", modifiers: .command)` after its `.accessibilityLabel("Export pattern")`:

```swift
                Button {
                    onExport?()
                } label: {
                    Text("EXPORT")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Export pattern")
                .keyboardShortcut("e", modifiers: .command)
```

- [ ] **Step 4: Add Space to the play button**

Find the play button block:

```swift
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? theme.destructive : theme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color.black)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
```

Add `.keyboardShortcut(.space, modifiers: [])` after its `.accessibilityLabel(...)`:

```swift
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? theme.destructive : theme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color.black)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
            .keyboardShortcut(.space, modifiers: [])
```

The `modifiers: []` argument is a literal empty array, meaning "no modifier key required." Spacebar alone triggers the shortcut. Text fields still capture spacebar when focused -- SwiftUI's focus chain routes key events to focused controls before firing Button shortcuts.

- [ ] **Step 5: Verify build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 6: Manual smoke test**

Run `swift run`.
1. Press Space; transport play toggles.
2. Press Space again; transport stops.
3. Click the BPM number to edit it; press Space -- it should insert a space character into the BPM field OR the BPM field may reject non-numeric; either way, the transport does NOT toggle while the field has focus.
4. Click a track label to open the editor; click the track rename field; type characters including space; the transport stays put.
5. Press Cmd+S -- the Save dialog appears.
6. Press Cmd+O -- the Open dialog appears.
7. Press Cmd+E -- the Export sheet appears.

Quit.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/TransportBar.swift
git commit -m "feat: transport shortcuts (Space, Cmd+S/O/E) on existing buttons

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 9: Populate `UI_GUIDELINES.md` accessibility / keyboard section

**Files:**
- Modify: `docs/UI_GUIDELINES.md`

- [ ] **Step 1: Replace the Accessibility section content**

Open `docs/UI_GUIDELINES.md`. Find the `## Accessibility` section. Currently it contains a short placeholder beginning with `*To be captured during v0.7 redesign.*` Replace the entire section body (everything between `## Accessibility` and the next `---` separator) with:

```markdown
## Accessibility

Minimum rules the v0.7 redesign must preserve:

- **VoiceOver labels** on every interactive control. Custom knobs expose value + units via `.accessibilityValue`.
- **Adjustable actions** for knobs and sliders so VoiceOver users can change values.
- **Reduce Motion** suppresses non-essential animation (step playhead pulse, knob decoration, transitions). The functional playhead indicator stays visible.
- **Keyboard focus** moves predictably through the grid, editor, and transport.
- **Contrast** -- every theme variant passes WCAG AA against its background in the active appearance.

### Keyboard shortcut convention

Window-level shortcuts that sit on `Button`s in the primary UI:

- `Space` (no modifier) -- primary transport action (play/stop). Attached via `.keyboardShortcut(.space, modifiers: [])` on the play `Button`. Text fields retain spacebar for text input when focused; the shortcut only fires when focus is not in a text field.
- `Cmd+S`, `Cmd+O`, `Cmd+E` -- file actions on their respective buttons. Cmd-modified shortcuts fire even from text fields (standard macOS behaviour).

Grid-scoped shortcuts that live on `ContentView` via `.onKeyPress` with `@FocusState`-gated routing:

- `Up` / `Down` -- cycle selected track (wraps).
- `Left` / `Right` -- move step cursor within the selected track's row (wraps).
- `Return` -- mirror mouse-click at the cursor cell: toggle for `manual` rhythm mode, toggle phase source for `phase` mode, no-op for algorithmic modes.

Window-level shortcut that cascades through overlays:

- `Escape` -- close the topmost overlay. Cascade: Export sheet > Editor panel > no-op. OS-modal panels (`NSOpenPanel` / `NSSavePanel`) handle Escape themselves before the cascade sees it.

When adding a new shortcut:

1. Prefer `.keyboardShortcut(_:modifiers:)` on an existing `Button` so the shortcut auto-respects the SwiftUI focus chain.
2. Use `.onKeyPress` only when the behaviour does not correspond to a visible button (e.g. navigation, cascade dismissal).
3. Plain-key shortcuts (no modifier) are reserved for transport and navigation. Everything else needs `Cmd` or `Cmd+Shift`.
4. Register grid-scoped shortcuts behind `@FocusState` so they do not fire when focus is in the editor panel or a text field.

Use `.defaultFocus(_:value:)` to establish the initial focus target on window appearance -- the primary editing surface (the sequencer grid) is the default focus target for this app.
```

- [ ] **Step 2: Verify the file reads correctly**

Skim `docs/UI_GUIDELINES.md`. The Accessibility section should now contain concrete rules; other placeholder sections (Typography, Control patterns, Spacing grid, Section/panel layouts, Per-track vs master state) remain as placeholders.

- [ ] **Step 3: Commit**

```bash
git add docs/UI_GUIDELINES.md
git commit -m "docs: populate UI_GUIDELINES accessibility + keyboard section

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 10: Check off the TODO bullet

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Flip the keyboard-shortcuts bullet from `[ ]` to `[x]`**

Open `TODO.md`. Find the line under v0.7:

```
- [ ] Keyboard shortcuts -- Cmd+Space for play/stop, arrow keys for track navigation
```

(Note: the spec expanded "Cmd+Space" to plain Space following HIG. The TODO text predates the design; update it for accuracy as well.)

Replace with:

```
- [x] Keyboard shortcuts -- Space play/stop, arrow keys navigate grid + Return toggles cursor, Cmd+S/O/E, Escape cascade. Spec: `docs/plans/2026-04-20-keyboard-shortcuts-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: mark keyboard shortcuts task complete in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 11: Final verification

- [ ] **Step 1: Full test suite**

Run: `swift test 2>&1 | tail -15`
Expected: `KeyboardNavigationTests` 8 tests pass; no regressions in other suites. The pre-existing `ClapEngineTests.testMoreBodyLayersProducesDensity` failure is unrelated and acceptable.

- [ ] **Step 2: Clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean, no warnings.

- [ ] **Step 3: Focused end-to-end manual smoke test**

Run `swift run`. Walk through:

1. App launches with the grid focused; cursor ring visible on `(kick, 0)`.
2. Arrow Right four times; cursor lands on `(kick, 4)`.
3. Arrow Down twice; cursor lands on `(hihat, 4)`. (Kick -> snare -> hihat.)
4. Return; step `(hihat, 4)` toggles (if hihat is in manual mode). If hihat is on an algorithmic mode by default, use one of the drum tracks that IS manual for the toggle test.
5. Space; playback starts. Playhead sweeps across the grid. Cursor ring stays put at the cursor position.
6. Space; playback stops.
7. Click a random cell with the mouse; cursor ring jumps to the clicked cell; `selectedTrack` updates to match.
8. Click the track label; editor panel opens. Click the rename field in the editor; type `test name` (includes a space); the transport does NOT start; the space becomes part of the text.
9. Press Escape; editor panel closes. Grid re-focuses.
10. Cmd+S; Save dialog opens. Escape it. Cmd+O; Open dialog opens. Escape it. Cmd+E; Export sheet opens. Escape dismisses the sheet.
11. Switch to `Theme > Catppuccin Mocha`. Cursor ring colour changes to peach.

- [ ] **Step 4: No commit for Task 11**

Verification only. If any step fails, file a `fix:` commit in a separate task.

---

## Out of scope reminder

Deferred to later sub-projects:

- Tab / Shift+Tab navigation in the editor panel.
- Number-key jumps (1-6) to select a specific track.
- Cmd+Z / Cmd+Shift+Z undo/redo.
- Shift+arrow for beat-sized (4-step) jumps.
- Cmd+, for Preferences (ships with the Preferences window).
- Keyboard control of knob values.
- VoiceOver announcement of cursor moves (cursor ring is a visual affordance; VoiceOver users use VO+arrows).
