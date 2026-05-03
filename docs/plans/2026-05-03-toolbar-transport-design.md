# Native Toolbar for Transport -- Design

**Date:** 2026-05-03
**Target version:** v0.7

## Goal

Move every transport / file / session control out of the custom in-body
`TransportBar` HStack and into a native macOS `.toolbar` attached to
the main window. Adopt system chrome wherever a native equivalent
exists (`Button` with SF Symbols, `Slider`, `Menu`); keep custom views
only where no native equivalent fits (`BPMControl`, `TapTempoButton`,
`MeterView`). Frees ~50 pt of vertical space inside the window for the
sequencer grid + editor.

## Non-goals

- User-customisable toolbar (right-click "Customize Toolbar..."). Adds
  complexity for marginal value at this stage.
- Toolbar overflow tuning. SwiftUI auto-collapses items into a "..."
  menu when the window is too narrow; no extra work.
- Migrating `BPMControl` or `TapTempoButton` to native chrome. They
  have no good native equivalents and they're already small + focused.
- Real logo asset. The current `GROOVY.SWIFT` text logo is deleted as
  part of this work; a proper logo design (commissioned externally)
  is tracked as a separate v0.7 / v0.8 TODO entry.

## Toolbar layout

```
[ Open ][ Save ][ Export ]   |   [ Mixer ] [ GRV ▼ ] [ TAP ] [ BPM ] [ 🔊──●──── ║║ ] [▶]
   .navigation group                              .primaryAction group
```

| Placement | Item | Native or custom? |
|---|---|---|
| `.navigation` (leading) | **Open** Button — `Label("Open", systemImage: "folder")` + `Cmd+O` | Native |
| `.navigation` | **Save** Button — `Label("Save", systemImage: "square.and.arrow.down")` + `Cmd+S` | Native |
| `.navigation` | **Export** Button — `Label("Export", systemImage: "square.and.arrow.up")` + `Cmd+E` | Native |
| `.primaryAction` (trailing) | **Mixer** Button — `Label("Mixer", systemImage: "slider.vertical.3")` opens mixer window via `openWindow(id: "mixer")` | Native |
| `.primaryAction` | **GRV** Menu — system `Menu` with the groove-style entries; label `Label(patternView.groove, systemImage: "music.note")` | Native |
| `.primaryAction` | **TAP** — existing `TapTempoButton` view (active-tap pulse animation has no native equivalent) | Custom view in `ToolbarItem` |
| `.primaryAction` | **BPM** — existing `BPMControl` view (drag-to-edit number, no native equivalent) | Custom view in `ToolbarItem` |
| `.primaryAction` | **Volume + Meter** — `HStack { Image(speaker.fill); Slider(value: $masterVolume); MeterView.stereo }` inline. Slider is native; `MeterView` stays custom (no native peak meter widget) | Mixed |
| `.primaryAction` | **Play** — Button with `Image(systemName: isPlaying ? "stop.fill" : "play.fill")` + `.tint(isPlaying ? theme.destructive : theme.bass)` + `Space` shortcut | Native, tinted |

### Specifically deleted

- The `GROOVY.SWIFT` text logo (vanity chrome).
- The 48 pt circular bass-coloured Play button (replaced by a tinted system-sized Play button — colour identity preserved via `.tint(theme.bass)`, size lost).
- All `liquidGlassBackground()` modifiers on individual transport
  pills (`SAVE` / `OPEN` / `EXPORT` / `MIXER` / `GRV`-cluster /
  Volume-cluster). Toolbar items receive system chrome instead.
- `padding(.horizontal, 24)` and `padding(.vertical, 14)` on the
  outer transport HStack — the toolbar handles its own padding.

## File structure

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/TransportToolbar.swift` | **New.** `struct TransportToolbar: ToolbarContent` containing two `ToolbarItemGroup`s (`.navigation` and `.primaryAction`). Same constructor parameters as the current `TransportBar` (`patternView`, `engine`, `isPlaying`, `onPlayToggle`, `masterVolume`, optional `onSave` / `onOpen` / `onExport`). |
| `Sources/GroovyBox/Views/TransportBar.swift` | **Delete.** Replaced by the toolbar. |
| `Sources/GroovyBox/ContentView.swift` | Replace the current `TransportBar(...)` instantiation in the body with a `.toolbar { TransportToolbar(...) }` modifier on the root content view. The body becomes just the sequencer grid + editor — no transport row at the top. |

## TransportToolbar.swift -- shape

```swift
import SwiftUI

struct TransportToolbar: ToolbarContent {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?

    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { onOpen?() } label: {
                Label("Open", systemImage: "folder")
            }
            .keyboardShortcut("o", modifiers: .command)

            Button { onSave?() } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .keyboardShortcut("s", modifiers: .command)

            Button { onExport?() } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("e", modifiers: .command)
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button { openWindow(id: "mixer") } label: {
                Label("Mixer", systemImage: "slider.vertical.3")
            }

            Menu {
                ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) { groove in
                    Button(groove) { patternView.setGroove(groove) }
                }
            } label: {
                Label(patternView.groove, systemImage: "music.note")
            }

            TapTempoButton(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            BPMControl(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
                MeterView(style: .stereo(
                    leftCurrentDb: engine.meterUiState.masterLeft.currentDb,
                    leftPeakHoldDb: engine.meterUiState.masterLeft.peakHoldDb,
                    rightCurrentDb: engine.meterUiState.masterRight.currentDb,
                    rightPeakHoldDb: engine.meterUiState.masterRight.peakHoldDb
                ))
                .frame(width: 8, height: 18)
            }

            Button(action: onPlayToggle) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            }
            .tint(isPlaying ? theme.destructive : theme.bass)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
        }
    }
}
```

## ContentView wiring

In `Sources/GroovyBox/ContentView.swift`, the root `VStack` currently
opens with the `TransportBar(...)` followed by the grid + editor.
After this change:

- Delete the `TransportBar(...)` block entirely.
- The `VStack` body now starts at the sequencer grid + editor.
- Add `.toolbar { TransportToolbar(...) }` to whatever modifier chain
  is on the root view (matching the engine.isReady gate the existing
  TransportBar uses).

## Behaviour preserved

- All existing keyboard shortcuts (`Cmd+S/O/E` on file ops, `T` on TAP
  via `TapTempoButton`'s internal binding, `Space` on Play). SwiftUI
  handles them on the new toolbar buttons identically.
- BPM control's drag / click-to-type behaviour. `BPMControl` is
  unchanged — just hosted in a `ToolbarItem` instead of the body HStack.
- Tap-tempo animation. `TapTempoButton` is unchanged.
- Master meter. `MeterView` is unchanged; just smaller (height 18pt
  to fit toolbar).
- Mixer window opens on click. Same `openWindow(id: "mixer")` call.
- Theme accent for Play. Tinted via `.tint(theme.bass)` (or
  `theme.destructive` when playing). Bass-green identity preserved.

## What changes visually

- The `GROOVY.SWIFT` text logo is gone.
- The 48pt circular Play button is replaced by a system-sized Play
  button. The bass-green colour is preserved via `.tint(theme.bass)`.
- All liquid-glass pill backgrounds inside transport are gone. Toolbar
  items get their native macOS chrome (subtle border / hover state on
  the title bar).
- The whole transport row at the top of the window content disappears.
  Window content is now only the sequencer grid + editor; gains
  ~50 pt of vertical space.

## Tests

No new tests. Pure UI relocation atop existing
`PatternView` / `SequencerEngine` API. The 338 existing tests stay
green. Manual smoke-test after the implementation:

- Press all keyboard shortcuts (`Cmd+S/O/E`, `T`, `Space`) — confirm
  each toolbar button responds.
- Click each toolbar item — confirm correct action.
- Drag the BPM and Volume widgets — confirm parity with prior
  behaviour.
- Open mixer (Cmd+Shift+M from the Window menu, or click toolbar
  Mixer item) — confirm both routes work.
- Resize the window narrower until items overflow — confirm
  SwiftUI's auto-collapse behaviour kicks in (items move into a "..."
  overflow menu).

## Migration / persistence

- No `.groovy` change. Toolbar is presentational only.
- No `Preferences` change. No new persisted state.
- No DSP / audio-thread implication.

## Out of scope (separate TODOs)

- **Real logo design.** The text logo deletion is final for this
  work. A commissioned proper logo is added to the v0.7 / v0.8 TODO
  list separately (decision: where it goes — toolbar leading, app
  icon, splash — is a design question for then).
- **User-customisable toolbar.** Defer.
- **Toolbar overflow theming.** SwiftUI's default suffices.
- **Replacing `BPMControl` or `TapTempoButton` with native chrome.**
  Out of scope; they remain custom views.
