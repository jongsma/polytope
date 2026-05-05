# Preferences Expansion -- Batch 2 Design

**Date:** 2026-05-05
**Target version:** v0.7
**Batch:** 2 of 2 (export defaults + accessibility extras)

## Goal

Wire the second batch of the deferred Preferences expansion:

- **Export defaults** -- format (WAV 16/24, AIFF 16/24, MIDI), mode (Mix /
  Stems), bypass-FX-during-export, default folder. Seed `ExportView`'s
  initial state and the export panel's starting directory.
- **Accessibility extras** -- knob drag sensitivity (3-preset picker:
  Slow / Medium / Fast) and a double-click-to-reset on/off toggle for
  knobs.

Closes the v0.7 Preferences expansion entirely.

## Non-goals

- **Preset browser / preset selection menu.** Future work; the user has
  flagged a full presets-system rework. Out of scope for this batch.
- **In-app font-scale slider.** Still deferred per the Dynamic Type
  design (`docs/plans/2026-05-04-dynamic-type-design.md`).
- **`steps` / `repetitions` defaults in ExportView.** Not in the
  original Batch 2 bullet -- users typically pick these per-export.
- **Sandboxing.** GroovyBox is not currently sandboxed. The folder
  bookmark uses `[.withSecurityScope]` anyway, matching Batch 1's
  default-preset bookmark, so a future move to the sandbox is a no-op
  for this code.

## TabView order

Insert **Export** between Audio and Accessibility:

```
General / Session / Tracks / Audio / Export / Accessibility
```

Total tabs: 6, up from 5 after Batch 1. Window stays at `560 x 420`.

## New Preferences fields

All under the existing `com.tonefreak.groovybox.preferences.*` UserDefaults
namespace, same write-through pattern as Batch 1.

### Export

| Field | Type | Default | Notes |
|---|---|---|---|
| `defaultExportFormat` | `String` | `"WAV 16-bit"` | Picker offers the existing 5 options. Stored as `String` (not an enum) so Picker tags align with `ExportView.formats` without conversion. |
| `defaultExportMode` | `String` | `"Mix"` | Same rationale; aligns with `ExportView.modes`. |
| `defaultBypassFX` | `Bool` | `false` | |
| `defaultExportFolderBookmark` | `Data?` | `nil` | Security-scoped bookmark, same pattern as `defaultPresetBookmark`. Sets `NSSavePanel.directoryURL` / `NSOpenPanel.directoryURL` as the starting location. The user can still navigate elsewhere; the bookmark is NOT auto-updated when they do. |

### Accessibility

| Field | Type | Default | Notes |
|---|---|---|---|
| `knobDragSensitivity` | `KnobDragSensitivity` enum | `.medium` | New enum: `.slow` (mult 2.0), `.medium` (mult 1.0), `.fast` (mult 0.5). The multiplier scales the existing `200` divisor in `KnobView`. |
| `doubleClickResetEnabled` | `Bool` | `true` | When false, the `onTapGesture(count: 2)` in `KnobView` is a no-op. The reset target stays at range midpoint -- the toggle is purely on/off. |

`KnobDragSensitivity` is a new file
`Sources/GroovyBox/Models/KnobDragSensitivity.swift` -- small Codable
enum, mirrors the `StartupMode` shape from Batch 1.

```swift
enum KnobDragSensitivity: String, CaseIterable, Codable, Identifiable, Sendable {
    case slow
    case medium
    case fast

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .slow:   return "Slow"
        case .medium: return "Medium"
        case .fast:   return "Fast"
        }
    }

    /// Multiplier applied to KnobView's drag divisor (default 200).
    /// Larger value = slower drag, more precise.
    var multiplier: Double {
        switch self {
        case .slow:   return 2.0
        case .medium: return 1.0
        case .fast:   return 0.5
        }
    }
}
```

## UI placement

### Export tab (new)

```
Form
  Section "Format"
    Picker bound to defaultExportFormat (5 options)
  Section "Mode"
    Picker bound to defaultExportMode (Mix / Stems)
  Section "Bypass FX during export"
    Toggle bound to defaultBypassFX
  Section "Default folder"
    HStack { folder-name label, "Choose..." button }
    Footer: "Saved exports start in this folder. You can still
             navigate elsewhere from the save dialog."
```

The "Default folder" section's "Choose..." button uses
`NSOpenPanel.canChooseDirectories = true`; the picked URL is converted
to a security-scoped bookmark via
`url.bookmarkData(options: [.withSecurityScope], ...)` and persisted to
`preferences.defaultExportFolderBookmark`. The label resolves the
bookmark with `[.withSecurityScope]` and shows the URL's
`lastPathComponent` (or "No folder selected" / "Bookmark unresolved"
fallbacks) -- exact mirror of Batch 1's `defaultPresetLabel`
implementation in `GeneralPreferences`.

If `bookmarkData(...)` throws, leave the prior bookmark intact and log
via `os.Logger`. Same pattern as the `pickDefaultPreset` fix that
landed in commit `f6b9bf3` (Batch 1, Task 7 review fix).

### Accessibility tab (extend existing)

After the existing Mixer-meters / Motion / Tooltips sections, add two
more:

```
Section "Knob drag"
  Picker (.segmented) bound to knobDragSensitivity (Slow / Medium / Fast)
  Footer: "Slower = more precise; faster = less wrist movement."
Section "Double-click reset"
  Toggle bound to doubleClickResetEnabled
  Footer: "When on, double-click any knob to reset it to the centre of its range."
```

## Plumbing

### `ExportView`

Add three new init params that seed the existing `@State` values:

```swift
init(patternView: PatternView,
     sampleCache: SampleCache?,
     engine: SequencerEngine,
     isPresented: Binding<Bool>,
     defaultFormat: String = "WAV 16-bit",
     defaultMode: String = "Mix",
     defaultBypassFX: Bool = false) {
    self.patternView = patternView
    self.sampleCache = sampleCache
    self.engine = engine
    self._isPresented = isPresented
    self._format = State(initialValue: defaultFormat)
    self._exportMode = State(initialValue: defaultMode)
    self._bypassFX = State(initialValue: defaultBypassFX)
}
```

Other existing `@State` (`selectedTracks`, `steps`, `repetitions`)
keep their declaration-level defaults -- they're not in scope for this
batch.

The single `ExportView(...)` call site passes through:

```swift
ExportView(
    patternView: patternView,
    sampleCache: sampleCache,
    engine: engine,
    isPresented: $exportPresented,
    defaultFormat: Preferences.shared.defaultExportFormat,
    defaultMode: Preferences.shared.defaultExportMode,
    defaultBypassFX: Preferences.shared.defaultBypassFX)
```

### Folder bookmark applied to panels

A small private helper inside `ExportView` resolves the bookmark and
returns the directory URL (or nil):

```swift
private func defaultExportFolderURL() -> URL? {
    guard let bookmark = Preferences.shared.defaultExportFolderBookmark
    else { return nil }
    var stale = false
    // stale flag intentionally unread here -- export-folder bookmarks
    // are an initial-directory convenience. Refresh isn't load-bearing
    // (the user can pick a different folder per-export). If the
    // bookmark goes stale enough to fail, the panel falls back to its
    // default behaviour and the user re-picks.
    let url = try? URL(
        resolvingBookmarkData: bookmark,
        options: [.withSecurityScope],
        relativeTo: nil,
        bookmarkDataIsStale: &stale)
    return url
}
```

Inside `exportAudio` / `exportMIDI`, set `panel.directoryURL =
defaultExportFolderURL()` before `panel.runModal()`. (Setting
`directoryURL = nil` is fine -- AppKit treats it as "use the default.")

### `KnobView`

Two read sites of `Preferences.shared`, both inside the existing body:

```swift
// in DragGesture.onChanged:
let divisor = 200 * Preferences.shared.knobDragSensitivity.multiplier
let delta = -drag.translation.height / divisor

// double-click handler:
.onTapGesture(count: 2) {
    guard Preferences.shared.doubleClickResetEnabled else { return }
    value = (range.lowerBound + range.upperBound) / 2
}
```

Reading `Preferences.shared` directly inside `KnobView` (not via
`@Environment`) matches the existing tooltip pattern at
`Theme/Tooltip.swift`. Live changes take effect on the next gesture
event without view-tree wiring.

## Files

| File | Change |
|---|---|
| `Sources/GroovyBox/Models/KnobDragSensitivity.swift` | New. Enum + multiplier. |
| `Sources/GroovyBox/Models/Preferences.swift` | Add 6 new fields + UserDefaults keys. |
| `Sources/GroovyBox/Views/PreferencesView.swift` | New `ExportPreferences` sub-view. Insert Export tab into TabView. Extend `AccessibilityPreferences` with two new sections. |
| `Sources/GroovyBox/Export/ExportView.swift` | Add init params for the 3 export defaults. Add `defaultExportFolderURL()` helper. Set `panel.directoryURL` on both panels in `exportAudio` and on the panel in `exportMIDI`. |
| `Sources/GroovyBox/Views/KnobView.swift` | Scale drag divisor by sensitivity. Guard double-click reset by toggle. |
| ExportView call site (find via `grep -rn "ExportView(" Sources/`) | Pass the 3 new defaults from `Preferences.shared`. |
| `Tests/GroovyBoxTests/PreferencesTests.swift` | Extend round-trip tests with the 6 new fields. |
| `Tests/GroovyBoxTests/KnobDragSensitivityTests.swift` | New. Multiplier values + raw-value round-trip. |
| `TODO.md` | Mark Batch 2 done. Close the Preferences-expansion bullet entirely. |

## Tests

- **`PreferencesTests`** (existing) -- extend the existing
  round-trip tests with the 6 new fields. Use the established
  `Preferences.makeForTesting(suiteName:)` factory.
- **`KnobDragSensitivityTests`** (new, small) -- raw-value round-trip
  + assert each case's `multiplier` matches the spec values
  (2.0 / 1.0 / 0.5).

No new tests for `ExportView` or `KnobView` plumbing -- pure UI
plumbing, smoke-tested manually:

- Open Preferences -> Export. Pick a format / mode / toggle bypass /
  pick a folder. Quit and re-launch; verify persistence.
- Open the export sheet. Verify Format / Mode / Bypass FX match the
  prefs. Click Export; verify the file dialog starts in the chosen
  folder.
- Open Preferences -> Accessibility. Switch Knob drag to Slow. Drag a
  knob in the editor -- should feel about 2x slower than before.
  Switch to Fast -- about 2x faster. Toggle "Double-click reset" off
  and verify double-clicking a knob no longer recentres it.

## Out of scope (recap)

- Preset browser / preset selection menu (separate future project).
- In-app font-scale multiplier (deferred to v0.8).
- `steps` / `repetitions` export defaults (per-export decisions).
- Engine-default reset target for double-click (option B from
  brainstorm, rejected -- threading default values through every
  KnobView call site is too much surface for marginal value).
