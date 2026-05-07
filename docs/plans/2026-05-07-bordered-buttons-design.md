# Bordered Buttons + Native Pickers -- Design

**Date:** 2026-05-07
**Target version:** v0.7

## Goal

Migrate the stateless action buttons and pulldown menus across the
codebase from custom `RoundedRectangle`-shaped `Button` / `Menu`
chrome to native SwiftUI control styles. Closes the v0.7 sub-bullet
"Use `.controlGroup` and `.bordered` button styles instead of fully
custom shapes".

The selection-pill pattern (track rows, octaves, step cells, ALG /
SOUND / FX tabs, FX section toggles, bypass buttons, Master / Track
FX tabs, accent palette swatches, Aksak group cells) carries the
project's visual identity (color = state) and stays custom. This
migration touches only stateless action buttons and pulldown menus
where the native control is unambiguously a better fit.

## Non-goals

- **`.controlGroup` wrapping.** Discussed during brainstorming;
  deferred. macOS 14+ `.controlGroup` would group preset rows
  visually, but the interaction with Liquid Glass on macOS 26+ is
  uncertain. Defer until we have a concrete reason to revisit.
- **Migrating selection pills.** Track-row pills, octave selection,
  step cells, tab buttons, FX section toggles (`filterOn`,
  `crushOn`, `stutterOn`), bypass buttons, accent palette swatches,
  Aksak group cells (`3` / `2` / `2` rectangles), Master / Track FX
  tab buttons -- all stay custom. Color = state is the project's
  visual vocabulary; `.bordered` would erase the per-track
  highlight.
- **REROLL button** (DrunkControls). Track-color fill carries
  identity; not a stateless action. Keep custom.
- **"ALL/NONE" text button** (ExportView). Pure text, no shape to
  migrate.
- **TrackColorPalette swatches.** Already use `Circle`-based shapes
  with custom selection rings; native `.bordered` doesn't fit a
  swatch palette.
- **Renaming or relocating any view file.** Each file keeps its
  current path and struct name; only the chrome inside the changed
  Buttons / Menus moves.

## Migration list

### `.bordered` action buttons

7 call sites (3 of which are `ForEach` rows producing N buttons each, so the total button count is closer to 15-18):

| File | Site | Notes |
|---|---|---|
| `TapTempoButton.swift` | TAP TEMPO button | Drops `liquidGlassBackground` + custom `RoundedRectangle`. |
| `AlgorithmControls/EuclideanControls.swift` | Preset row (`ForEach(EuclideanGenerator.presets)`) | Buttons named RUMBA, ALL EVEN, SAMBA, etc. |
| `AlgorithmControls/CellularControls.swift` | Preset row (`ForEach(CellularGenerator.presets)`) | Rule 30, Rule 90, Rule 110, etc. |
| `AlgorithmControls/AksakControls.swift` | Preset row (`ForEach(AksakGenerator.presets)`) | Bulgarian, Greek, etc. |
| `AlgorithmControls/AksakControls.swift` | `+2` button | Adds a `2` group. |
| `AlgorithmControls/AksakControls.swift` | `+3` button | Adds a `3` group. |
| `Export/ExportView.swift` | Cancel button | Export already `.borderedProminent`. |

### `Picker(.menu)` pulldowns

7 pulldowns in `FXPanel.swift`. All currently `Menu { Button(...) Button(...) ... } label: { pulldownPill(...) } .menuStyle(.button) .buttonStyle(.plain) .fixedSize()`:

| Pulldown | State binding (existing) | Options |
|---|---|---|
| Filter type | `trackFX.filterType: Float` | LP / HP / BP |
| Delay type | `trackFX.delayType: Float` | -- / EUCLID / BBD / BAND / PITCH / WGUIDE |
| Reverb type | `trackFX.reverbType: Float` | -- / FDN / SPRING / DIFF / GRAIN / PLATE / MODAL |
| Chip type | `trackFX.dlChip: Float` | MN3005 / MN3205 / SAD1024 / PT2399 |
| Bands count | `trackFX.dlBands: Float` | Numeric range (formatted) |
| Shift (semitones) | `trackFX.dlShift: Float` | Numeric range with sign |
| Preset | `trackFX.dlPreset: Float` | Unison / Fifth / Metal / Custom |

After all 7 migrate, delete the `pulldownPill(_:compact:)` helper from
`FXPanel.swift` -- it has no other callers.

## Component shapes

### `.bordered` action buttons

Pattern collapses from a `Button { ... } label: { Text + padding + background } .buttonStyle(.plain)` to:

```swift
Button(name) {
    // existing action body unchanged
}
.buttonStyle(.bordered)
.controlSize(.small)
```

`.controlSize(.small)` keeps the buttons tight in preset rows (default
`.regular` is taller and visually heavier than the current pill).
Drops the explicit `font`, `padding`, and `background` modifiers --
`.bordered` provides all of that natively, with system colors, hover
state, and focus ring.

The TAP TEMPO migration also drops the `liquidGlassBackground()` +
`clipShape(RoundedRectangle(cornerRadius: 6))` chain. The `.bordered`
button style provides its own surface and shape.

### `Picker(.menu)` pulldowns

Pattern collapses from `Menu { ... } label: { pulldownPill(...) }
.menuStyle(.button) .buttonStyle(.plain) .fixedSize()` to:

```swift
Picker("Filter type", selection: filterTypeBinding) {
    Text("LP").tag(Float(0))
    Text("HP").tag(Float(1))
    Text("BP").tag(Float(2))
}
.pickerStyle(.menu)
.labelsHidden()
.fixedSize()
```

The `tag(Float(N))` casts match the underlying state type
(`trackFX.filterType: Float`). `.labelsHidden()` suppresses the
"Filter type" prefix that `Picker` would otherwise show alongside the
selected value -- the surrounding `Text("TYPE")` label already
contextualises the control.

`filterTypeBinding` (and equivalents for delay / reverb / chip / bands
/ shift / preset) routes through the existing `trackBinding(\.filterType)`
helper that other `KnobView` calls in the same file already use.

For numeric pulldowns (bands, shift) where the option text is
formatted (`"\(Int(value))"`, `"\(sign)\(value) st"`), each `Text(...).tag(Float(value))`
inside the `Picker` content builder enumerates the same finite range
the current `Menu`'s `Button`s do.

### Tooltip preservation

The delay-type and reverb-type `Menu`s currently carry
`.tooltip(helpText)` modifiers. `Picker(.menu)` accepts `.tooltip(...)`
the same way; preserve those calls verbatim.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/TapTempoButton.swift` | Replace custom Button body with `.bordered` style. Drop `liquidGlassBackground` + custom shape. |
| `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift` | Preset row buttons -> `.bordered .controlSize(.small)`. |
| `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift` | Preset row buttons -> `.bordered .controlSize(.small)`. |
| `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift` | Preset row + `+2`/`+3` buttons -> `.bordered .controlSize(.small)`. Group cells stay custom. |
| `Sources/GroovyBox/Export/ExportView.swift` | Cancel button -> `.bordered`. Export already `.borderedProminent`; leave it. ALL/NONE text button stays custom. |
| `Sources/GroovyBox/Views/FXPanel.swift` | All 7 pulldown Menus -> `Picker(.menu)`. Delete `pulldownPill(_:compact:)` helper. Preserve `.tooltip(...)` modifiers. |
| `TODO.md` | Close out the `.controlGroup` / `.bordered` sub-bullet. |

## Tests

Pure presentational migration -- no behaviour change. Existing tests
cover the underlying state mutations (`patternView.setRhythmMode`,
`patternView.setTrackFX`, etc.); the UI control type swap doesn't
touch them.

No new tests. Manual smoke verification:

- Click each preset button in Euclidean / Cellular / Aksak -- confirm
  the pattern updates.
- TAP TEMPO repeatedly -- confirm the BPM converges as before.
- Open FX panel for any track -- exercise filter / delay / reverb /
  chip / bands / shift / preset pickers. Confirm each selection
  updates the underlying state and the pill text matches the
  selected option.
- Hover over delay / reverb pickers -- confirm tooltips still fire.
- Close and re-open the export sheet -- Cancel button is `.bordered`
  and behaves natively.
- Toggle FX section bypass buttons (filterOn, crushOn, stutterOn) and
  Master FX tab buttons -- confirm they still look custom (color =
  state preserved).
- REROLL button still has the track-color fill.

## Out of scope (recap)

- `.controlGroup` wrapping (deferred).
- Selection pills, REROLL, ALL/NONE, TrackColorPalette swatches stay
  custom.
- Master / Track FX tab buttons stay custom.
- No file renames or relocations.
