# Modulation LFO Slice D Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the slice-A/B/C `ModPopover` with a dedicated routing window (`Cmd+Shift+L`) that hosts the LFO configuration in a `NavigationSplitView`, and add assign-mode: click "+ Add binding" on an LFO, then click any FX knob in the main window to bind.

**Architecture:** A new `ModulationAssignState` class (`@Observable`) on the main thread tracks the assign lifecycle. A new `Window("LFO Routing")` scene with `RoutingWindowView` hosts a `NavigationSplitView` (sidebar of 4 LFOs + detail panel). The detail content is factored out of `ModPopover.lfoRow` into `LFODetailView`. `ContentView` overlays an `AssignmentBanner` and intercepts `Esc`. A `assignableTarget` view modifier on each FX knob renders a green ring during assign-mode and commits the binding on tap. `ModPopover` is deleted at the end of the slice.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Foundation. No new dependencies.

**Spec:** `docs/plans/2026-05-09-modulation-lfo-slice-d-design.md`

---

## File Structure

### New files

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/Models/ModulationAssignState.swift` | `ModulationAssignState` class -- `assigningLFO: Int?` + `begin / cancel / commit`. |
| `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift` | Top-level `NavigationSplitView` body. |
| `Sources/GroovyBox/Views/Routing/LFOSidebarRow.swift` | Sidebar status-chip row (enabled dot + name + rate label + binding count). |
| `Sources/GroovyBox/Views/Routing/LFODetailView.swift` | Detail panel -- factored from `ModPopover.lfoRow`. Owns the binding list editor. |
| `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift` | Top-of-window banner shown during assign-mode. |
| `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift` | View modifier wrapping an FX knob with green ring + tap-commit. |
| `Tests/GroovyBoxTests/ModulationAssignStateTests.swift` | Unit tests for `begin / cancel / commit` (incl. cap and no-op cases). |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add `let modAssign = ModulationAssignState()`. |
| `Sources/GroovyBox/GroovyBoxApp.swift` | Add `Window("LFO Routing", id: "routing")` scene with `Cmd+Shift+L` shortcut. |
| `Sources/GroovyBox/Views/ContentView.swift` | Banner overlay + Esc handler when `engine.modAssign.assigningLFO != nil`. Pass `engine` down to `EditorPanel`. |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Add `engine` parameter; pass into `FXPanel`. |
| `Sources/GroovyBox/Views/FXPanel.swift` | Add `engine` parameter. Apply `.assignableTarget(...)` to the 4 FX knobs (filterFreq, filterRes, crushRate, crushBits). |
| `Sources/GroovyBox/Views/TransportToolbar.swift` | Replace the MOD `.popover(...)` with a `Button { openWindow(id: "routing") }`. Update tooltip. |
| `Sources/GroovyBox/Views/ModPopover.swift` | **Delete** at end of slice. |
| `TODO.md` | Mark slice D shipped. |

---

## Task 1: `ModulationAssignState` + tests + engine wiring

**Files:**
- Create: `Sources/GroovyBox/Models/ModulationAssignState.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Create: `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/ModulationAssignStateTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("ModulationAssignState")
struct ModulationAssignStateTests {

    @Test("begin sets assigningLFO")
    @MainActor
    func beginSets() {
        let state = ModulationAssignState()
        state.begin(forLFOIndex: 2)
        #expect(state.assigningLFO == 2)
    }

    @Test("cancel clears assigningLFO")
    @MainActor
    func cancelClears() {
        let state = ModulationAssignState()
        state.begin(forLFOIndex: 1)
        state.cancel()
        #expect(state.assigningLFO == nil)
    }

    @Test("commit appends binding and clears state")
    @MainActor
    func commitAppendsAndClears() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        state.begin(forLFOIndex: 0)
        let target = LFOTarget(trackIndex: 2, kind: .filterFreq)
        state.commit(target: target, on: engine)
        #expect(state.assigningLFO == nil)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].target == target)
        #expect(engine.lfos[0].bindings[0].depth == 0.5)
    }

    @Test("commit no-op when not in assign-mode")
    @MainActor
    func commitNoOpWhenIdle() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        state.commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq), on: engine)
        #expect(engine.lfos[0].bindings.isEmpty)
    }

    @Test("commit hits 4-binding cap silently and exits")
    @MainActor
    func commitRespectsCap() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        for _ in 0..<4 {
            engine.lfos[0].bindings.append(
                LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), depth: 0.5)
            )
        }
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 1, kind: .filterRes), on: engine)
        #expect(engine.lfos[0].bindings.count == 4)
        #expect(state.assigningLFO == nil)
    }

    @Test("SequencerEngine exposes modAssign")
    @MainActor
    func engineHasModAssign() {
        let engine = SequencerEngine()
        #expect(engine.modAssign.assigningLFO == nil)
    }
}
```

- [ ] **Step 2: Run, verify failure**

Run: `swift test --filter ModulationAssignStateTests`
Expected: FAIL -- `ModulationAssignState` doesn't exist; `engine.modAssign` doesn't exist.

- [ ] **Step 3: Create `ModulationAssignState.swift`**

Create `Sources/GroovyBox/Models/ModulationAssignState.swift`:

```swift
import Foundation

/// Transient main-thread state tracking the assign-mode lifecycle.
/// Slice D introduces "click target to bind": user clicks "+ Add
/// binding" on an LFO (sets `assigningLFO`); the FX panel knobs render
/// a green ring; the user clicks a knob (calls `commit`); a binding is
/// appended to the LFO's `bindings` array and `assigningLFO` clears.
///
/// Audio thread doesn't read this -- pure UI state. The audio thread
/// sees the new binding on its next block via slice-B's array-CoW
/// invariant.
@Observable
@MainActor
final class ModulationAssignState {
    /// nil when not in assign-mode. Set to the LFO index (0..3) when
    /// the user clicks "+ Add binding" on that LFO. Cleared on commit
    /// or cancel.
    var assigningLFO: Int? = nil

    func begin(forLFOIndex i: Int) {
        assigningLFO = i
    }

    func cancel() {
        assigningLFO = nil
    }

    /// Append a new binding to the assigning LFO with default depth
    /// 0.5 and exit assign-mode. No-op when not in assign-mode or when
    /// the LFO is already at the 4-binding cap.
    func commit(target: LFOTarget, on engine: SequencerEngine) {
        guard let i = assigningLFO, i < engine.lfos.count else { return }
        guard engine.lfos[i].bindings.count < 4 else {
            assigningLFO = nil
            return
        }
        engine.lfos[i].bindings.append(
            LFOBinding(target: target, depth: 0.5)
        )
        assigningLFO = nil
    }
}
```

- [ ] **Step 4: Add `modAssign` to `SequencerEngine`**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, find the line declaring `let meterState = MeterState()` (around line 48). Add immediately after:

```swift
    /// Slice-D modulation assign-mode state. Lives here so any view
    /// with `engine` access can read or mutate it on the main thread.
    let modAssign = ModulationAssignState()
```

- [ ] **Step 5: Run, verify passing**

Run: `swift test --filter ModulationAssignStateTests`
Expected: 6 new tests pass.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: 390 tests pass (384 baseline + 6 new).

- [ ] **Step 7: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Models/ModulationAssignState.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/ModulationAssignStateTests.swift
git commit -m "feat: ModulationAssignState scaffolding for slice D"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: Routing window scene + sidebar + detail view

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/LFOSidebarRow.swift`
- Create: `Sources/GroovyBox/Views/Routing/LFODetailView.swift`
- Create: `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift`
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`

This task creates the routing window with a fully functional sidebar + detail panel. `LFODetailView` is factored from `ModPopover.lfoRow` so the routing window is feature-equivalent to the slice-C popover. `ModPopover` is **not** modified or deleted in this task -- both surfaces coexist temporarily.

In this task, `LFODetailView`'s "+ Add binding" still calls `lfo.bindings.append(...)` directly (slice-C behaviour). Task 3 swaps it for `engine.modAssign.begin(...)`.

- [ ] **Step 1: Create `LFOSidebarRow.swift`**

Create `Sources/GroovyBox/Views/Routing/LFOSidebarRow.swift`:

```swift
import SwiftUI

/// One row in the routing window sidebar. Status chips: enabled dot,
/// name, rate label (Hz or sync division), and binding-count chip.
struct LFOSidebarRow: View {
    let index: Int
    let lfo: LFO
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(lfo.enabled ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(width: 8, height: 8)

            Text("LFO \(index + 1)")
                .font(.mono(.callout, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(rateLabel)
                .font(.mono(.footnote))
                .foregroundStyle(.secondary)

            if lfo.bindings.count > 0 {
                Text("\(lfo.bindings.count)")
                    .font(.mono(.footnote, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.secondary.opacity(0.2))
                    )
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
    }

    private var rateLabel: String {
        guard lfo.enabled else { return "off" }
        switch lfo.rateMode {
        case .free: return String(format: "%.2fHz", lfo.rateHz)
        case .sync: return lfo.division.displayName
        }
    }
}
```

- [ ] **Step 2: Create `LFODetailView.swift`**

Create `Sources/GroovyBox/Views/Routing/LFODetailView.swift`:

```swift
import SwiftUI

/// Detail panel for the selected LFO in the routing window. Same
/// controls as slice-C `ModPopover.lfoRow`: toggle / shape / sync
/// toggle / rate or division / phase offset slider / bindings list /
/// "+ Add binding" button.
///
/// Slice D (Task 3) swaps the "+ Add binding" handler from a direct
/// `lfo.bindings.append(...)` to `engine.modAssign.begin(...)`. This
/// task lands the UI; Task 3 wires assign-mode.
struct LFODetailView: View {
    let lfoIndex: Int
    @Bindable var lfo: LFO
    @Bindable var engine: SequencerEngine

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("LFO \(lfoIndex + 1)")
                    .font(.mono(.title3, weight: .bold))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    Toggle("", isOn: $lfo.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)

                    Picker("Shape", selection: $lfo.shape) {
                        ForEach(LFOShape.allCases, id: \.self) { shape in
                            Text(shape.displayName).tag(shape)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 110)

                    Toggle("Sync", isOn: Binding(
                        get: { lfo.rateMode == .sync },
                        set: { lfo.rateMode = $0 ? .sync : .free }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.mono(.footnote))

                    if lfo.rateMode == .sync {
                        Picker("Division", selection: $lfo.division) {
                            ForEach(LFODivision.allCases, id: \.self) { div in
                                Text(div.displayName).tag(div)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 80)
                    } else {
                        HStack(spacing: 4) {
                            TextField("", value: Binding(
                                get: { lfo.rateHz },
                                set: { lfo.rateHz = min(20, max(0.05, $0)) }
                            ), format: .number.precision(.fractionLength(2)))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 64)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                            Text("Hz")
                                .font(.mono(.callout))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                }

                HStack(spacing: 8) {
                    Text("Phase offset")
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                    Slider(value: $lfo.phaseOffset, in: 0...1)
                        .frame(width: 200)
                    Text(String(format: "%.2f", lfo.phaseOffset))
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }

                Divider()

                Text("Bindings")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lfo.bindings.enumerated()), id: \.element.id) { offset, _ in
                        bindingRow(index: offset)
                    }
                    if lfo.bindings.count < 4 {
                        Button {
                            // Slice D Task 2: direct append, matches slice-C behaviour.
                            // Task 3 replaces this with engine.modAssign.begin(...).
                            lfo.bindings.append(LFOBinding(
                                target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                                depth: 0.5
                            ))
                        } label: {
                            Text("+ Add binding")
                                .font(.mono(.footnote))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Spacer()
            }
            .padding(20)
        }
    }

    @ViewBuilder
    private func bindingRow(index: Int) -> some View {
        if index < lfo.bindings.count {
            HStack(spacing: 8) {
                Picker("Track", selection: Binding(
                    get: { lfo.bindings[index].target.trackIndex },
                    set: { lfo.bindings[index].target.trackIndex = $0 }
                )) {
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, name in
                        Text(name.uppercased()).tag(idx)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 100)

                Picker("Param", selection: Binding(
                    get: { lfo.bindings[index].target.kind },
                    set: { lfo.bindings[index].target.kind = $0 }
                )) {
                    ForEach(LFOParamKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 120)

                Slider(value: Binding(
                    get: { lfo.bindings[index].depth },
                    set: { lfo.bindings[index].depth = $0 }
                ), in: 0...1)
                    .frame(width: 140)

                Text(String(format: "%.2f", lfo.bindings[index].depth))
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)

                Button {
                    lfo.bindings.remove(at: index)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
```

- [ ] **Step 3: Create `RoutingWindowView.swift`**

Create `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift`:

```swift
import SwiftUI

/// Top-level view of the LFO Routing window scene. NavigationSplitView
/// with a sidebar listing the 4 LFOs and a detail panel showing the
/// selected LFO's full configuration.
struct RoutingWindowView: View {
    @Bindable var engine: SequencerEngine
    @State private var selectedLFO: Int = 0

    var body: some View {
        NavigationSplitView {
            List(0..<4, id: \.self, selection: Binding(
                get: { selectedLFO },
                set: { newValue in
                    if let i = newValue { selectedLFO = i }
                }
            )) { i in
                LFOSidebarRow(
                    index: i,
                    lfo: engine.lfos[i],
                    isSelected: selectedLFO == i
                )
                .tag(i)
            }
            .navigationTitle("LFOs")
            .frame(minWidth: 220)
        } detail: {
            LFODetailView(
                lfoIndex: selectedLFO,
                lfo: engine.lfos[selectedLFO],
                engine: engine
            )
            .navigationTitle("LFO \(selectedLFO + 1)")
            .frame(minWidth: 480)
        }
        .frame(minWidth: 720, minHeight: 420)
    }
}
```

- [ ] **Step 4: Add the Window scene in `GroovyBoxApp.swift`**

Open `Sources/GroovyBox/GroovyBoxApp.swift`. Find the existing scenes (probably starting with `WindowGroup` for the main app and `Window` for the Mixer). Add a new `Window` scene alongside them:

```swift
        Window("LFO Routing", id: "routing") {
            RoutingWindowView(engine: engine)
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
        .windowResizability(.contentSize)
```

(The `engine` reference here matches whatever variable is used by the existing Mixer Window scene. Mirror the same access pattern.)

- [ ] **Step 5: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 6: Run full suite**

Run: `swift test`
Expected: 390 tests pass (no test changes; UI plumbing only).

- [ ] **Step 7: Manual smoke**

Run: `swift run`. Press `Cmd+Shift+L`. Routing window opens. Sidebar shows 4 LFO rows with status chips. Click LFO 2 in sidebar; detail panel shows LFO 2's full controls and bindings list. Toggle enabled, change shape, change to sync mode, slide phase offset -- all controls work and propagate to the engine state. Click "+ Add binding" -- a binding row appears with `kick / Filter freq / 0.50` (current Task 2 behaviour, swapped in Task 3).

The slice-C `MOD` toolbar button still opens its popover -- both surfaces coexist for now.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Views/Routing/LFOSidebarRow.swift Sources/GroovyBox/Views/Routing/LFODetailView.swift Sources/GroovyBox/Views/Routing/RoutingWindowView.swift Sources/GroovyBox/GroovyBoxApp.swift
git commit -m "feat: LFO Routing window scene with sidebar + detail"
```

---

## Task 3: AssignmentBanner + ContentView overlay + Esc handler

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift`
- Modify: `Sources/GroovyBox/Views/Routing/LFODetailView.swift`
- Modify: `Sources/GroovyBox/Views/ContentView.swift`

This task makes the assign-mode UX visible. After this task, clicking "+ Add binding" shows the banner; Esc cancels. FX knobs still don't have the assignable-target affordance -- that's Task 4. So end-to-end binding doesn't work yet, but the banner and exit work.

- [ ] **Step 1: Create `AssignmentBanner.swift`**

Create `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift`:

```swift
import SwiftUI

/// Top-of-window banner shown while assign-mode is active. Tells the
/// user which LFO they're binding and offers an explicit cancel.
/// Rendered as `.overlay(alignment: .top)` on the main `ContentView`
/// body, gated by `engine.modAssign.assigningLFO != nil`.
struct AssignmentBanner: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        if let i = engine.modAssign.assigningLFO {
            HStack(spacing: 12) {
                Text("Assigning LFO \(i + 1) -- click any FX knob to bind")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.white)

                Spacer()

                Text("Esc to cancel")
                    .font(.mono(.footnote))
                    .foregroundStyle(.white.opacity(0.7))

                Button {
                    engine.modAssign.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(Color.accentColor.opacity(0.9))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
```

- [ ] **Step 2: Wire "+ Add binding" to `engine.modAssign.begin(...)`**

In `Sources/GroovyBox/Views/Routing/LFODetailView.swift`, find the "+ Add binding" `Button { ... }` block (created in Task 2):

```swift
                        Button {
                            // Slice D Task 2: direct append, matches slice-C behaviour.
                            // Task 3 replaces this with engine.modAssign.begin(...).
                            lfo.bindings.append(LFOBinding(
                                target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                                depth: 0.5
                            ))
                        } label: {
```

Replace with:

```swift
                        Button {
                            engine.modAssign.begin(forLFOIndex: lfoIndex)
                        } label: {
```

(Drop the inline-append code and the explanatory comment block.)

- [ ] **Step 3: Add banner overlay + Esc handler to `ContentView`**

Open `Sources/GroovyBox/Views/ContentView.swift`. Find the body's outermost view (where the existing structure is composed -- `ZStack`, `VStack`, etc.). Append two modifiers to the outermost view -- typically near the top of the body:

```swift
        .overlay(alignment: .top) {
            AssignmentBanner(engine: engine)
                .animation(.easeOut(duration: 0.18),
                           value: engine.modAssign.assigningLFO)
        }
        .onKeyPress(.escape) {
            if engine.modAssign.assigningLFO != nil {
                engine.modAssign.cancel()
                return .handled
            }
            return .ignored
        }
```

The exact placement depends on the file's existing structure: append to the topmost view that fills the window so the banner anchors at the very top of the main window.

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: still 390 tests pass.

- [ ] **Step 6: Manual smoke**

Run: `swift run`. Open routing window via `Cmd+Shift+L`. Click "+ Add binding" on LFO 1.
- Top of main window: blue banner "Assigning LFO 1 -- click any FX knob to bind | Esc to cancel | X".
- Banner has slide-in animation.
- Press `Esc` -- banner disappears.
- Click "+ Add binding" again, then click the X in the banner -- banner disappears.
- Clicking elsewhere (sidebar, sequencer grid) does NOT cancel -- assign-mode persists. Only Esc and the X cancel.
- No binding is added yet because FX knobs aren't wired (Task 4).

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/Routing/AssignmentBanner.swift Sources/GroovyBox/Views/Routing/LFODetailView.swift Sources/GroovyBox/Views/ContentView.swift
git commit -m "feat: assignment banner + Esc cancel for LFO assign-mode"
```

---

## Task 4: AssignableTargetModifier + apply to FX knobs

**Files:**
- Create: `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/ContentView.swift`

This task lets users complete the click-to-bind workflow. Each of the 24 slice-B target knobs gets the modifier; tapping while in assign-mode commits a binding.

- [ ] **Step 1: Create `AssignableTargetModifier.swift`**

Create `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift`:

```swift
import SwiftUI

/// View modifier marking an FX knob as a click-to-bind target during
/// assign-mode. When `engine.modAssign.assigningLFO != nil`, the
/// wrapped view renders a green ring overlay and intercepts taps to
/// commit the binding. When idle, the modifier is transparent --
/// existing knob drag/click behaviour is unchanged.
struct AssignableTargetModifier: ViewModifier {
    @Bindable var engine: SequencerEngine
    let target: LFOTarget

    func body(content: Content) -> some View {
        let active = engine.modAssign.assigningLFO != nil
        content
            .overlay {
                if active {
                    Circle()
                        .stroke(Color.green, lineWidth: 2)
                        .shadow(color: Color.green.opacity(0.6), radius: 6)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                if active {
                    engine.modAssign.commit(target: target, on: engine)
                }
            }
    }
}

extension View {
    /// Wrap an FX knob so it acts as a click-to-bind target during
    /// LFO assign-mode. Outside assign-mode, this modifier is inert.
    func assignableTarget(_ target: LFOTarget,
                          engine: SequencerEngine) -> some View {
        modifier(AssignableTargetModifier(engine: engine, target: target))
    }
}
```

- [ ] **Step 2: Add `engine` to `FXPanel`**

Open `Sources/GroovyBox/Views/FXPanel.swift`. Find the property declarations at the top of `struct FXPanel` (around lines 3-13):

```swift
struct FXPanel: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    let onFXChanged: (Int, FXState) -> Void
    let onMasterFXChanged: (FXState) -> Void
    let onDynamicsChanged: ([String: Double]) -> Void
    let onDelayChanged: (Int, Int, [String: Double]) -> Void
    let onReverbChanged: (Int, Int, [String: Double]) -> Void
    let onAnalogChanged: ([String: Double]) -> Void
    let masterBusChain: MasterBusChain
```

Add a new line after `let masterBusChain: MasterBusChain`:

```swift
    @Bindable var engine: SequencerEngine
```

- [ ] **Step 3: Apply `.assignableTarget(...)` to filterFreq + filterRes knobs**

In the same file, find the `filterSection` body's `KnobView` calls (around lines 341-344):

```swift
                KnobView(label: "FREQ", value: trackBinding(\.filterFreq), range: 20...20000, color: color, curve: 2.0, unit: "Hz",
                         help: "Filter cutoff frequency (Hz)")
                KnobView(label: "RES", value: trackBinding(\.filterRes), range: 0.5...20, color: color,
                         help: "Filter resonance (0.5–20)")
```

Replace with:

```swift
                KnobView(label: "FREQ", value: trackBinding(\.filterFreq), range: 20...20000, color: color, curve: 2.0, unit: "Hz",
                         help: "Filter cutoff frequency (Hz)")
                    .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterFreq), engine: engine)
                KnobView(label: "RES", value: trackBinding(\.filterRes), range: 0.5...20, color: color,
                         help: "Filter resonance (0.5–20)")
                    .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .filterRes), engine: engine)
```

- [ ] **Step 4: Apply `.assignableTarget(...)` to crushRate + crushBits knobs**

In the same file, find the `crushSection` body's `KnobView` calls (around lines 395-398):

```swift
                    KnobView(label: "RATE", value: trackBinding(\.crushRate), range: 1...44, color: color,
                             help: "Sample-rate reduction (1–44 kHz)")
                    KnobView(label: "BITS", value: trackBinding(\.crushBits), range: 1...16, color: color, unit: "bit",
                             help: "Bit-depth reduction (1–16 bit)")
```

Replace with:

```swift
                    KnobView(label: "RATE", value: trackBinding(\.crushRate), range: 1...44, color: color,
                             help: "Sample-rate reduction (1–44 kHz)")
                        .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .crushRate), engine: engine)
                    KnobView(label: "BITS", value: trackBinding(\.crushBits), range: 1...16, color: color, unit: "bit",
                             help: "Bit-depth reduction (1–16 bit)")
                        .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .crushBits), engine: engine)
```

- [ ] **Step 5: Add `engine` to `EditorPanel` and pass into `FXPanel`**

Open `Sources/GroovyBox/Views/EditorPanel.swift`. Find the `struct EditorPanel: View` property declarations (top of the struct). Add a new property:

```swift
    @Bindable var engine: SequencerEngine
```

(Place it near the other `@Bindable` properties.)

Find the `FXPanel(...)` call (around line 217-228):

```swift
                    FXPanel(
                        track: selectedTrack,
                        trackIndex: Const.tracks.firstIndex(of: selectedTrack) ?? 0,
                        patternView: patternView,
                        onFXChanged: onFXChanged ?? { _, _ in },
                        onMasterFXChanged: onMasterFXChanged ?? { _ in },
                        onDynamicsChanged: onDynamicsChanged ?? { _ in },
                        onDelayChanged: onDelayChanged ?? { _, _, _ in },
                        onReverbChanged: onReverbChanged ?? { _, _, _ in },
                        onAnalogChanged: onAnalogChanged ?? { _ in },
                        masterBusChain: masterBusChain ?? MasterBusChain()
                    )
```

Add `engine: engine` as the last argument:

```swift
                    FXPanel(
                        track: selectedTrack,
                        trackIndex: Const.tracks.firstIndex(of: selectedTrack) ?? 0,
                        patternView: patternView,
                        onFXChanged: onFXChanged ?? { _, _ in },
                        onMasterFXChanged: onMasterFXChanged ?? { _ in },
                        onDynamicsChanged: onDynamicsChanged ?? { _ in },
                        onDelayChanged: onDelayChanged ?? { _, _, _ in },
                        onReverbChanged: onReverbChanged ?? { _, _, _ in },
                        onAnalogChanged: onAnalogChanged ?? { _ in },
                        masterBusChain: masterBusChain ?? MasterBusChain(),
                        engine: engine
                    )
```

- [ ] **Step 6: Pass `engine` into `EditorPanel` from `ContentView`**

Open `Sources/GroovyBox/Views/ContentView.swift`. Find the `EditorPanel(...)` instantiation. Add an `engine: engine` argument to the call. (The exact placement depends on the file; insert it alongside the other `@Bindable` properties already passed.)

- [ ] **Step 7: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 8: Run full suite**

Run: `swift test`
Expected: still 390 tests pass.

- [ ] **Step 9: Manual smoke**

Run: `swift run`. Open routing window via `Cmd+Shift+L`. Click "+ Add binding" on LFO 1.
- Banner appears.
- In the main window, switch a track's editor panel to FX. Confirm filter section is on (toggle `FILTER` if needed). FREQ and RES knobs render a green ring + glow.
- Click on FREQ. Banner disappears. Routing window detail panel shows new binding `<track> / Filter freq / 0.50`.
- Hit play. Hear the filter modulating that track.
- Click "+ Add binding" again on LFO 1. Click the crusher RATE knob on a different track (must have CRUSH on). Binding appears.
- Press Esc when not in assign-mode -- nothing happens. Press Esc when in assign-mode -- banner clears, no binding added.

- [ ] **Step 10: Commit**

```bash
git add Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/EditorPanel.swift Sources/GroovyBox/Views/ContentView.swift
git commit -m "feat: assignable target ring + click-to-bind on FX knobs"
```

---

## Task 5: TransportToolbar wiring + ModPopover deletion

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportToolbar.swift`
- Delete: `Sources/GroovyBox/Views/ModPopover.swift`

The slice-C `ModPopover` is now redundant. Replace the MOD button's `.popover(...)` with a window-open action and delete the file.

- [ ] **Step 1: Inspect existing TransportToolbar MOD button**

Open `Sources/GroovyBox/Views/TransportToolbar.swift`. Find the existing MOD button. Currently it owns a `@State` flag and a `.popover` modifier with `ModPopover(engine: engine)` content. Identify:

- The state variable (e.g. `@State private var showModPopover = false`).
- The button declaration (typically `Button { showModPopover.toggle() } label: { ... }`).
- The `.popover(isPresented: $showModPopover) { ModPopover(engine: engine) }` modifier.

The exact existing code may look like:

```swift
@State private var showModPopover = false
...
Button {
    showModPopover.toggle()
} label: {
    Image(systemName: "waveform.path")
}
.popover(isPresented: $showModPopover) {
    ModPopover(engine: engine)
}
.tooltip("Modulation -- 4 LFOs with configurable per-track FX routing")
.accessibilityLabel("Modulation")
```

(Field names and exact wording may differ; preserve whatever is there structurally.)

- [ ] **Step 2: Replace popover with `openWindow` action**

Add `@Environment(\.openWindow) private var openWindow` to the `TransportToolbar` properties (near the top of the struct).

Replace the MOD button block (state variable + button + popover modifier) with:

```swift
Button {
    openWindow(id: "routing")
} label: {
    Image(systemName: "waveform.path")
}
.tooltip("Modulation routing (Cmd+Shift+L)")
.accessibilityLabel("Modulation")
```

Remove the `@State private var showModPopover = false` declaration -- no longer needed.

- [ ] **Step 3: Delete `ModPopover.swift`**

```bash
rm Sources/GroovyBox/Views/ModPopover.swift
```

- [ ] **Step 4: Build**

Run: `swift build`
Expected: clean.

If the build fails with "cannot find 'ModPopover'", grep the codebase to confirm no other file references `ModPopover`:

```bash
grep -rn "ModPopover" Sources/ Tests/
```

Expected: no matches. If matches found, remove those references before continuing.

- [ ] **Step 5: Run full suite**

Run: `swift test`
Expected: 390 tests pass.

- [ ] **Step 6: Manual smoke**

Run: `swift run`. Click the MOD toolbar button. The routing window opens (or comes forward if already open). The popover no longer appears.

`Cmd+Shift+L` and the MOD toolbar button both target the same window.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Views/TransportToolbar.swift
git rm Sources/GroovyBox/Views/ModPopover.swift
git commit -m "feat: MOD toolbar button opens routing window; drop popover"
```

---

## Task 6: TODO close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Update slice roadmap entry**

In `TODO.md`, find the v0.8 modulation-system bullet's slice list. The current slice D entry is:

```markdown
    - **Slice D.** MOD button + NavigationSplitView routing window with assign-mode (click target to bind).
```

Replace with:

```markdown
    - [x] **Slice D (shipped).** Routing window (`Cmd+Shift+L`) with `NavigationSplitView` -- sidebar of 4 LFOs (status chips: enabled dot + name + rate + binding count) + detail panel hosting the slice-A/B/C controls. Assign-mode: click "+ Add binding" -> banner at top of main window + green ring on the 24 slice-B target knobs (filter freq / Q / crush rate / bits per track) -> click any target to bind. Esc / X cancels. ModPopover deleted; MOD toolbar button now opens the routing window. See `docs/plans/2026-05-09-modulation-lfo-slice-d-design.md`.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO modulation slice D shipped"
```

---

## Self-review notes

1. **Task 2 ships a duplicate UI surface intentionally.** Both `ModPopover` and `RoutingWindowView` work after Task 2. Task 5 deletes the popover. This avoids a broken intermediate state.

2. **`@MainActor` on `ModulationAssignState`** -- the class is mutated only from SwiftUI views, all main-thread. The audio thread reads `engine.lfos[i].bindings` (already `@Observable` on `LFO`), not `modAssign`.

3. **`SequencerEngine` exposes `modAssign` as `let`** -- the property itself is immutable; the inner state is `@Observable` and mutates through method calls.

4. **Synchronous tap commit.** `onTapGesture` fires before any drag begins. `KnobView`'s drag gesture won't see the tap because a tap with no movement doesn't activate drag. If a future regression shows otherwise, switch to `simultaneousGesture` with explicit precedence.

5. **`@MainActor`-annotated class + tests on the main actor.** Each test method in `ModulationAssignStateTests` is annotated `@MainActor` to satisfy the actor-isolation requirement when calling methods on `ModulationAssignState`.

6. **`@Environment(\.openWindow)` requires macOS 13+.** The repo already targets macOS 14+ per `CLAUDE.md`, so this is safe.

7. **`Window` scene `.windowResizability(.contentSize)`** -- matches the Mixer scene pattern. Window is resizable; `RoutingWindowView` declares `minWidth / minHeight` to set lower bounds.

8. **No persistence changes.** Slice D adds no new persisted fields. The slice-B+C `LFOPersistedConfig` already serializes everything `LFODetailView` mutates.

9. **Stale SourceKit diagnostics** -- expect "cannot find type 'ModulationAssignState'" / "cannot find 'engine.modAssign'" while incremental analysis catches up. `swift build` is the source of truth.

10. **Test count baseline before slice D = 384** (slice C final). After slice D Task 1 = 390 (6 new). No further test additions in Tasks 2-6.
