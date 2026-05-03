# Track Identity Popover -- Design

**Date:** 2026-05-03
**Target version:** v0.7

## Goal

Relocate the per-track rename and colour picker out of `SoundEditor` (where they sit awkwardly next to engine params -- they aren't sound-design controls) and into a popover anchored to the track-name pill in the main sequencer grid (`TrackRow`). The popover is hidden by default and revealed via double-click or right-click context menu, so the editor's SOUND tab becomes purely about engine parameters.

## Non-goals

- A persistent track-identity sidebar / NavigationSplitView column. Already rejected (no useful list-of-6-tracks pattern on macOS; iPad layout in v1.0 covers that case).
- A persistent "header strip" above editor tabs. Considered, then rejected -- popover is "hidden until needed", which the user prefers.
- Putting identity controls in the mixer's ChannelStrip. Considered, then rejected -- requires opening a separate window for a frequent action.
- New persistence format. `TrackState.customColor` and `TrackPreset.customColor` already shipped (commits `04a173e`, `fc5b843`).
- New DSP. Track identity is chrome only.
- New tests. Pure UI relocation -- the underlying API (`patternView.customColor / setCustomColor / displayName / setDisplayName`) and all 338 existing tests stay green.

## Triggers

| Gesture on TrackRow's pill button | Result |
|---|---|
| Single click | Selects the track (current behaviour, unchanged). |
| Double-click | Opens identity popover, name field auto-focused with text selected. |
| Right-click | Native `.contextMenu` with one entry: "Edit Track..." → opens popover. |

Implementation:
- Existing `Button(action: onSelect)` keeps its single-click behaviour.
- `.simultaneousGesture(TapGesture(count: 2))` adds the double-click handler. SwiftUI dispatches the double-tap *after* the first single tap fires, so a double-click both selects (the implicit single-tap) and opens the popover (the double-tap).
- `.contextMenu { Button("Edit Track...") { ... } }` adds the right-click route. Right-click does *not* fire the single-tap action, so right-clicking does NOT change selection -- the popover operates on the clicked track's identity regardless of which track is currently selected.
- Both routes set a single `@State private var showIdentity = false` to `true`. `.popover(isPresented: $showIdentity, arrowEdge: .bottom) { TrackIdentityPopover(...) }` does the rest.

## Popover layout

```
┌──────────────────────────┐
│  Name                    │
│  ┌────────────────────┐  │
│  │ KICK               │  │   ← TextField, auto-focused, text selected
│  └────────────────────┘  │
│                          │
│  Colour                  │
│  [ ●  Default      ✓ ]   │
│  ──────────────────────  │
│   ●  ●  ●  ●  ●  ●       │   ← 2 × 6 swatches (TrackPalette)
│   ●  ●  ●  ●  ●  ●       │
└──────────────────────────┘
```

- ~240 pt wide, 12 pt padding.
- `.popover(arrowEdge: .bottom)` anchors below the pill.
- `Name` and `Colour` are small section labels (`.mono(11, weight: .semibold)`, `.foregroundStyle(.secondary.opacity(0.6))`) above their fields.

### Rename field behaviour

- `TextField` with a `@FocusState` binding. On `.popover` `isPresented` going `true`, focus the field and select-all so typing immediately replaces the existing name.
- `.onSubmit { commit; showIdentity = false }` -- Return saves and dismisses.
- `.onExitCommand { showIdentity = false }` -- Esc cancels and dismisses (does NOT save).
- `.onChange(of: nameFieldFocused) { focused in if !focused && showIdentity { commit } }` -- click-outside-popover commits before dismissal. Same shape as the current SoundEditor rename pill.

### Colour palette behaviour

- Renders `TrackColorPalette` inline (no nested popover).
- "Default" row clears `customColor` to `nil`.
- Swatch grid sets `customColor` to the hex.
- Both close the popover after a successful pick (`showIdentity = false`).
- Selection checkmark on the active swatch (or "Default" row if `customColor == nil`). Same `.lowercased()` comparison the previous picker used.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Views/TrackColorPalette.swift` | **New.** Extracted from `TrackColorPicker.swift`'s popover content. Pure inline view -- takes `patternView: PatternView`, `track: String`, and an optional `onPick: () -> Void` callback that the parent (`TrackIdentityPopover`) uses to dismiss after a pick. Renders the "Default" row + 2 × 6 swatch grid via `TrackPalette.entries`. |
| `Sources/GroovyBox/Views/TrackIdentityPopover.swift` | **New.** Rename TextField + TrackColorPalette stacked vertically. Owns the focus state. Calls `patternView.setDisplayName / setCustomColor` on commit. |
| `Sources/GroovyBox/Views/TrackRow.swift` | Wrap the existing pill `Button` (lines 43-61) in `.contextMenu { ... }` and add `.simultaneousGesture(TapGesture(count: 2)) { showIdentity = true }`. Add `@State private var showIdentity = false`. Add `.popover(isPresented: $showIdentity)` after the button. |
| `Sources/GroovyBox/Views/TrackColorPicker.swift` | **Delete.** Replaced by `TrackColorPalette` (the inline content) used inside `TrackIdentityPopover`. |
| `Sources/GroovyBox/Views/SoundEditor.swift` | Delete the entire rename HStack (lines 21-85) including the `TrackColorPicker(...)` call. Delete the four related `@State` declarations (`editingName`, `nameText`, `nameFieldFocused`, `renameHovering`). The body now starts directly at the parameter knobs row. The `trackColor` resolver (line 16) stays -- still used for the param-knob colour. |
| `docs/UI_GUIDELINES.md` | Update the "Per-track custom colours" subsection: picker is no longer in SoundEditor; the trigger is now double-click or right-click on the track pill in the grid. |
| `TODO.md` | Add a "Done" entry summarising the relocation. |

## Behaviour preserved

- Single-click selection on the track pill -- unchanged.
- `TrackPalette` enum, `Theme.trackColor(_:custom:)`, `TrackState.customColor`, `TrackPreset.customColor`, the load/save round-trip -- all unchanged.
- The 13 `theme.trackColor(...)` call sites with `custom:` propagation -- unchanged.
- The `trackColor` resolver in SoundEditor -- still resolves with `custom:`, used for the param knob colours.
- Display name vs. label fallback: `patternView.displayName(for:)` already returns the canonical track label when no display name is set.

## Edge cases

- **Double-click while popover is open**: SwiftUI's `.popover` handles the second double-click as outside the popover, dismissing it. Re-opening on the next gesture is fine.
- **Right-click while popover is open**: same -- macOS dismisses the popover and shows the new context menu.
- **Track is already selected, user double-clicks**: `onSelect` fires (no-op since track is already selected), then popover opens. Correct.
- **User right-clicks a different track than the currently-selected one**: popover opens for the right-clicked track, edits go to that track. The editor's selection does NOT change. This is the intended behaviour -- you can recolour a non-selected track without leaving the track you're sound-designing.
- **Empty name on commit**: `setDisplayName` already trims and stores nil for empty strings. `displayName(for:)` falls back to `Const.trackLabels[name]` (e.g. "KICK"). Existing behaviour preserved.

## Out of scope

- Adding mute/solo/gain to the popover. Natural extension point, not in this scope.
- A "..." pencil icon on the pill for additional discoverability. Considered; A+B (double-click + context menu) is sufficient for now.
- Per-theme custom colours. Already settled (custom colour wins regardless of active theme).
- Modifying `TrackColorPicker.swift` instead of deleting it. The popover-button-with-popover pattern is no longer needed since the palette renders inline in the new identity popover.
