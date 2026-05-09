# Modulation System -- LFO Slice D -- Design

**Date:** 2026-05-09
**Target version:** v0.8

## Goal

Replace the temporary slice-A/B/C `ModPopover` with a dedicated **routing
window** that hosts the LFO modulation configuration in a
`NavigationSplitView`, and add **assign-mode**: a click-driven workflow
where the user clicks "+ Add binding" on an LFO, then clicks any
eligible FX knob in the main window to create the binding.

Fourth slice of the v0.8 modulation roadmap. Slice E (modulated-knob
visualization) and slice F (envelope followers) build on the same
routing infrastructure.

See `TODO.md` for the full slice plan.

## Non-goals (deferred)

- **Modulated-knob visualization** (slice E). The eligible-knob ring
  during assign-mode is *not* the same as a continuous modulation halo.
- **Envelope followers** (slice F). Routing infrastructure here is
  reusable but no envelope-follower wiring lands in this slice.
- **Click-to-rebind on existing binding rows.** Slice D keeps the
  slice-B/C dropdown editors for already-set bindings; the new
  click-target affordance only applies to *adding* a binding.
- **Drag-to-bind / drag-to-unbind gestures.**
- **Right-click context menu on FX knobs.**
- **Master FX, synth params, or non-FX knobs as targets.** Slice D
  reuses the same 24-target universe as slice B (filter freq / filter
  res / crusher rate / crusher bits across 6 tracks).
- **Sticky assign-mode** (one click bind one target; no multi-bind in
  one entry).

## Decisions

| Decision | Choice | Rationale |
|---|---|---|
| Container shape | Standalone `Window` scene | Mirrors `MixerWindow`. Stays open while user clicks main-window FX knobs in assign-mode. Sheets / popovers would block or auto-dismiss. |
| Sidebar layout | Status chips (enabled dot + name + rate label + binding count) | At-a-glance state for 4 LFOs without selecting each. |
| Assign visual feedback | Banner at top of main window + green ring + glow on eligible knobs | Explicit. User always knows which LFO they're binding and which knobs are valid. |
| Assign-mode lifecycle | One-shot: click target -> binding created -> exit assign-mode | Predictable. Sticky risks the user clicking a knob and accidentally rebinding it. |
| Existing binding rows | Keep slice-B dropdowns as-is | "Click target to bind" is the *new* affordance; existing dropdowns still work for re-targeting. Per-row Assign button is slice-E polish. |
| Keyboard shortcut | `Cmd+Shift+L` ("LFO routing") | Mirrors `Cmd+Shift+M` for Mixer. |
| `ModPopover` | Deleted at end of slice D | Functionally absorbed by the routing window's detail panel. |

## Architecture

### New observable state

A new class on the main thread tracks assign-mode lifecycle:

```swift
@Observable
final class ModulationAssignState {
    /// nil when not in assign-mode. Set to (lfo index 0..3) when the
    /// user clicks "+ Add binding" on an LFO. Cleared on bind / cancel.
    var assigningLFO: Int? = nil

    func begin(forLFOIndex i: Int) { assigningLFO = i }
    func cancel() { assigningLFO = nil }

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

Stored on `SequencerEngine` as `let modAssign = ModulationAssignState()`.
The audio thread doesn't read it -- it's pure UI state. The audio
thread sees the new binding the next block after `commit` (slice-B
array CoW invariant unchanged).

### Window scene

A new scene in `GroovyBoxApp.swift`, exact same pattern as `MixerWindow`:

```swift
Window("LFO Routing", id: "routing") {
    RoutingWindowView(engine: engine)
}
.keyboardShortcut("l", modifiers: [.command, .shift])
.windowResizability(.contentSize)
```

### File layout

```
Sources/GroovyBox/Views/Routing/
    RoutingWindowView.swift      -- top-level NavigationSplitView
    LFOSidebarRow.swift          -- one row in the sidebar (status chips)
    LFODetailView.swift          -- the detail panel (factored from slice-C ModPopover.lfoRow)
    AssignmentBanner.swift       -- the top-of-window banner
    AssignableTargetModifier.swift -- view modifier wrapping an FX knob
```

`Sources/GroovyBox/Models/ModulationAssignState.swift` holds the new
state class.

## NavigationSplitView layout

```
+--------------------+----------------------------------+
| LFOs               | LFO 1                            |
| ----------------   | ----------------                 |
| * LFO 1  1/8   2|  | [enable]  [shape v]  [sync] [..] |
|   LFO 2  2.0Hz 1|  | Phase offset [---o-----] 0.25    |
|   LFO 3  off      | --------                          |
|   LFO 4  off      | Bindings                          |
|                    | kick / Filter freq  [-o--] 0.50 X|
|                    | snare / Filter Q    [---o] 0.30 X|
|                    | + Add binding                    |
+--------------------+----------------------------------+
```

### Sidebar row (`LFOSidebarRow`)

For each LFO i in 0..<4:

- Enabled dot (8pt circle): `.accent` when `lfo.enabled`, theme-secondary
  otherwise.
- Name: `"LFO \(i + 1)"` (mono callout).
- Rate label (mono footnote, secondary):
  - `lfo.rateMode == .free`: `"\(lfo.rateHz, specifier: "%.2f")Hz"` (e.g. `"2.00Hz"`)
  - `lfo.rateMode == .sync`: `lfo.division.displayName` (e.g. `"1/8"`)
  - `!lfo.enabled`: `"off"` (overrides rate label)
- Binding-count chip: shown only when `lfo.bindings.count > 0`. Small
  rounded-rect with the count.
- Selection highlight when `selectedLFO == i`.

The full row stays under ~36pt tall.

### Detail panel (`LFODetailView`)

Receives `lfo: LFO`, `lfoIndex: Int`. Renders:

- The same controls slice C built in `ModPopover.lfoRow`:
  - Enabled toggle (`.switch` style)
  - Shape Picker
  - Sync toggle (`.checkbox` style)
  - Conditional rate field: Hz `TextField` when free, division `Picker` when sync
  - Phase offset slider with `%.2f` label
- Bindings list (same layout as slice B):
  - Each binding: track Picker, param Picker, depth slider, depth label, X button.
  - "+ Add binding" button. **In slice D**, this button calls
    `engine.modAssign.begin(forLFOIndex: lfoIndex)` instead of appending
    a binding directly. The 4-binding cap (`lfo.bindings.count < 4`)
    still controls visibility.

The view occupies whatever width the detail-panel column gives it
(min ~360pt, expandable). Content is wrapped in a `ScrollView` to handle
the worst case (4 bindings + sync + phase offset).

## Assign-mode flow

State machine:

```
       click "+ Add binding" on LFO i
                  |
                  v
        assigningLFO = i  (banner appears, eligible knobs ring)
                  |
   +--------------+--------------+
   |              |              |
   v              v              v
click target   click X /     click anywhere
on knob       press Esc      that isn't a target / X
   |              |              |
   v              v              v
commit:        cancel:        no-op (still assigning)
append          assigningLFO   (banner stays)
binding,        = nil
assigningLFO
= nil
```

### Banner (`AssignmentBanner`)

Rendered as `.overlay(alignment: .top)` on `ContentView` body, gated by
`engine.modAssign.assigningLFO != nil`:

- Background: `Color.accentColor.opacity(0.9)`, full width, 28pt tall.
- Left: `"Assigning LFO \(i + 1) -- click any FX knob to bind"` (mono
  callout, white).
- Right: `"Esc to cancel"` (mono footnote, white 70%) and a
  `Button { engine.modAssign.cancel() }` with `Image(systemName:
  "xmark.circle.fill")`.
- Slides in/out with `.transition(.move(edge: .top))`.

`ContentView` body adds `.onKeyPress(.escape)` returning `.handled`
when `assigningLFO != nil`, calling `engine.modAssign.cancel()`.
Otherwise returns `.ignored`.

### `assignableTarget` modifier

```swift
struct AssignableTargetModifier: ViewModifier {
    @Bindable var engine: SequencerEngine
    let target: LFOTarget

    func body(content: Content) -> some View {
        content
            .overlay {
                if engine.modAssign.assigningLFO != nil {
                    Circle()
                        .stroke(Color.green, lineWidth: 2)
                        .shadow(color: .green.opacity(0.6), radius: 6)
                }
            }
            .onTapGesture {
                if engine.modAssign.assigningLFO != nil {
                    engine.modAssign.commit(target: target, on: engine)
                }
            }
            .allowsHitTesting(true)  // overlays don't block knob drag normally
    }
}

extension View {
    func assignableTarget(_ target: LFOTarget,
                          engine: SequencerEngine) -> some View {
        modifier(AssignableTargetModifier(engine: engine, target: target))
    }
}
```

**Important:** the existing knob (a `KnobView`) handles drag gestures
to set the value. When `assigningLFO == nil`, the modifier's
`onTapGesture` should not fire (taps on a knob without drag are a
no-op anyway). When `assigningLFO != nil`, the tap commits before the
knob's drag gesture sees it. SwiftUI's gesture priority is `tap >
drag` by default; if this proves wrong in practice, we'll switch to a
`.simultaneousGesture` with explicit precedence. The implementation
plan's smoke test covers this.

### FX panel callsites

In `Sources/GroovyBox/Views/FXPanel.swift` (or wherever each FX knob
is rendered), each of the 24 target knobs gets the modifier applied.
Per-track section:

```swift
// inside the per-track FX section, t = track index
KnobView(... bind to filterFreq ...)
    .assignableTarget(LFOTarget(trackIndex: t, kind: .filterFreq),
                      engine: engine)
KnobView(... bind to filterRes ...)
    .assignableTarget(LFOTarget(trackIndex: t, kind: .filterRes),
                      engine: engine)
KnobView(... bind to crushRate ...)
    .assignableTarget(LFOTarget(trackIndex: t, kind: .crushRate),
                      engine: engine)
KnobView(... bind to crushBits ...)
    .assignableTarget(LFOTarget(trackIndex: t, kind: .crushBits),
                      engine: engine)
```

Master FX knobs do **not** get the modifier (master is out of scope
for slice B/C/D's target universe).

## TransportToolbar / ContentView wiring

The current MOD toolbar button uses a `.popover(...)`. Slice D removes
the popover. The button becomes:

```swift
@Environment(\.openWindow) private var openWindow
...
Button {
    openWindow(id: "routing")
} label: {
    Image(systemName: "waveform.path")
}
.tooltip("Modulation routing (Cmd+Shift+L)")
.accessibilityLabel("Modulation")
```

`ContentView` adds the banner overlay and Esc handler. The
`engine.modAssign` is read in the body to drive both.

## ModPopover removal

`Sources/GroovyBox/Views/ModPopover.swift` is **deleted** at the end of
slice D. Its `lfoRow` body has been factored into
`Routing/LFODetailView.swift`. `bindingRow` -- the per-binding helper --
moves into `LFODetailView` as a private helper, since it's used in
exactly one place now.

## Threading

Same convention as slice A/B/C:

- `ModulationAssignState` is `@Observable`, mutated only on the main
  thread (UI clicks, Esc handler).
- The audio thread doesn't read `modAssign` -- only `lfos[i].bindings`,
  which it already does. `commit` mutates `bindings` on the main
  thread; the audio thread sees the new array on the next block.
- No locks added.

## Persistence

Nothing changes. `LFOPersistedConfig` already serializes `bindings`
from slice B; `rateMode / division / phaseOffset` from slice C.
Assign-mode is transient UI state and is intentionally not persisted.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Models/ModulationAssignState.swift` | **Create.** Holds the assign-mode state class. |
| `Sources/GroovyBox/Sequencer/SequencerEngine.swift` | Add `let modAssign = ModulationAssignState()`. |
| `Sources/GroovyBox/GroovyBoxApp.swift` | Add the `Window("LFO Routing", id: "routing")` scene with `Cmd+Shift+L` shortcut. |
| `Sources/GroovyBox/Views/Routing/RoutingWindowView.swift` | **Create.** Top-level NavigationSplitView. |
| `Sources/GroovyBox/Views/Routing/LFOSidebarRow.swift` | **Create.** Sidebar status-chip row. |
| `Sources/GroovyBox/Views/Routing/LFODetailView.swift` | **Create.** Factored from `ModPopover.lfoRow` + `bindingRow`. "+ Add binding" calls `engine.modAssign.begin(...)`. |
| `Sources/GroovyBox/Views/Routing/AssignmentBanner.swift` | **Create.** Top-of-window banner. |
| `Sources/GroovyBox/Views/Routing/AssignableTargetModifier.swift` | **Create.** View modifier for FX knobs. |
| `Sources/GroovyBox/Views/ContentView.swift` | Add `.overlay(alignment: .top) { AssignmentBanner(...) }` and `.onKeyPress(.escape)`. |
| `Sources/GroovyBox/Views/TransportToolbar.swift` | Replace popover toggle with `openWindow(id: "routing")`. Update tooltip. |
| `Sources/GroovyBox/Views/FXPanel.swift` (and any per-track FX knob hosts) | Apply `.assignableTarget(...)` to each of the 24 slice-B target knobs. |
| `Sources/GroovyBox/Views/ModPopover.swift` | **Delete.** |
| `Tests/GroovyBoxTests/ModulationAssignStateTests.swift` | **Create.** `begin / cancel / commit` unit tests. |

## Tests

In `ModulationAssignStateTests.swift`:

```swift
@Test("begin sets assigningLFO")
@MainActor
func begin() {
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
func commit() {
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
    state.commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                 on: engine)
    #expect(engine.lfos[0].bindings.isEmpty)
}

@Test("commit hits 4-binding cap silently")
@MainActor
func commitRespectsCap() {
    let state = ModulationAssignState()
    let engine = SequencerEngine()
    for _ in 0..<4 {
        engine.lfos[0].bindings.append(
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                       depth: 0.5)
        )
    }
    state.begin(forLFOIndex: 0)
    state.commit(target: LFOTarget(trackIndex: 1, kind: .filterRes),
                 on: engine)
    #expect(engine.lfos[0].bindings.count == 4)   // unchanged
    #expect(state.assigningLFO == nil)            // exited anyway
}
```

No SwiftUI rendering tests. UI verified manually.

## Manual smoke test

After all tasks land:

1. Launch app. Cmd+Shift+L opens the LFO Routing window. Window is
   resizable, persists across main-window clicks.
2. Sidebar shows 4 LFO rows with status chips. Click LFO 2.
3. Detail panel shows LFO 2's controls (toggle / shape / sync / rate /
   phase offset / bindings list). Identical functionality to slice-C
   popover.
4. Click "+ Add binding" on LFO 2. Routing window stays open. Top of
   main window shows blue banner: "Assigning LFO 2 -- click any FX
   knob to bind | Esc to cancel | X".
5. Hover over kick-track filter freq knob. Knob has green ring + glow.
6. Click it. Banner disappears. Routing window detail panel shows new
   binding `kick / Filter freq` with depth 0.5. Hit play, hear filter
   modulation.
7. Add a second binding via "+ Add binding" again. Press Esc instead
   of clicking. Banner disappears, no binding added.
8. Bind 4 bindings to LFO 2. The "+ Add binding" button in the detail
   panel hides. Click it shouldn't do anything (it's gone).
9. Toggle MOD toolbar button -- routing window comes forward (or opens
   if previously closed via Cmd+W).
10. Save preset, quit, relaunch. Bindings restored (slice B
    persistence still works -- nothing in slice D changes serialization).

## Out of scope (recap)

- Modulated-knob halo / continuous viz (slice E).
- Envelope followers (slice F).
- Click-to-rebind on existing rows.
- Sticky multi-bind in one assign-mode entry.
- Drag-to-bind, right-click-to-bind, and other alternative gestures.
- Master FX, synth params, or non-FX knobs as targets.
