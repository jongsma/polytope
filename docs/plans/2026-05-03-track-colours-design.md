# Custom Per-Track Colours -- Design

**Date:** 2026-05-03
**Target version:** v0.7

## Goal

Let the user override a track's chrome colour from a curated 12-swatch
palette. Picker lives next to the existing rename pill in `SoundEditor`.
Custom colour persists per pattern and propagates to every chrome surface
that today reads `theme.trackColor(...)` (track-name pill, channel-strip
fader, sequencer grid step-cell tint, FX badges, etc.).

## Non-goals

- Per-theme custom colours. The user's pick wins regardless of which
  theme is active. (Q2.)
- A global "set my default kick colour everywhere" preference. The
  override is per-track-per-pattern, mirroring `displayName`'s scope.
- Native `ColorPicker` (full OS colour wheel). Curated palette only -- no
  near-white / near-black foot-guns against the chrome (Q1).
- Custom colours for the master strip, phase-source rows, stem indicators.
- Importing colours from external preset packs / DAWs.
- Any audio-thread implication. Track colour is chrome only; the audio
  callback never reads it.

## Architecture

### Data model

`TrackState` (`Sources/GroovyBox/Sequencer/SequencerPattern.swift`)
gains one new field:

```swift
struct TrackState {
    // ... existing fields ...
    /// Custom track-pill / chrome colour as a hex RGB string ("#FF6B35").
    /// `nil` = use the active theme's `trackColor(name)`.
    var customColor: String?
}
```

Default in the initialiser: `self.customColor = nil`.

### Colour resolution

`Theme.trackColor(_:)` extends to take an optional custom hex. The
existing `Color(hex:)` is non-failable (returns black for unparseable
input), so the resolver validates the hex shape before delegating:

```swift
func trackColor(_ trackId: String, custom: String? = nil) -> Color {
    if let hex = custom, TrackPalette.isValidHex(hex) {
        return Color(hex: hex)
    }
    switch trackId {
    case "kick":    return kick
    case "snare":   return snare
    case "hihat":   return hihat
    case "openhat": return openhat
    case "clap":    return clap
    case "bass":    return bass
    default:        return accent
    }
}
```

`TrackPalette.isValidHex` accepts `#RRGGBB` (case-insensitive,
optional leading `#`); anything else returns `false` and the resolver
falls back to the theme palette.

Existing call sites that don't yet have a custom value (audio thread,
any non-track-bound chrome) keep working unchanged via the default
`nil`. The integration sites listed below are updated to pass
`track.customColor`.

### `TrackPalette` -- the curated swatch list

To honour the project convention that views never call `Color(hex:)`
directly (`Theme.swift:166-167`), the 12-swatch palette lives in a
new `TrackPalette` enum next to `Theme`:

```swift
// Sources/GroovyBox/Theme/TrackPalette.swift  (new)
import SwiftUI

enum TrackPalette {
    struct Entry: Sendable {
        let label: String
        let hex: String   // "#RRGGBB" -- canonical, includes #
        let color: Color  // pre-resolved Color(hex:) value
    }

    static let entries: [Entry] = [
        Entry(label: "Red",    hex: "#FF3B30", color: Color(hex: "FF3B30")),
        Entry(label: "Orange", hex: "#FF9500", color: Color(hex: "FF9500")),
        Entry(label: "Yellow", hex: "#FFCC00", color: Color(hex: "FFCC00")),
        Entry(label: "Mint",   hex: "#00C7BE", color: Color(hex: "00C7BE")),
        Entry(label: "Green",  hex: "#34C759", color: Color(hex: "34C759")),
        Entry(label: "Cyan",   hex: "#32ADE6", color: Color(hex: "32ADE6")),
        Entry(label: "Blue",   hex: "#007AFF", color: Color(hex: "007AFF")),
        Entry(label: "Indigo", hex: "#5856D6", color: Color(hex: "5856D6")),
        Entry(label: "Purple", hex: "#AF52DE", color: Color(hex: "AF52DE")),
        Entry(label: "Pink",   hex: "#FF2D55", color: Color(hex: "FF2D55")),
        Entry(label: "Brown",  hex: "#A2845E", color: Color(hex: "A2845E")),
        Entry(label: "Gray",   hex: "#8E8E93", color: Color(hex: "8E8E93"))
    ]

    /// True if `s` is a valid `#RRGGBB` (or `RRGGBB`) hex string.
    static func isValidHex(_ s: String) -> Bool {
        let cleaned = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard cleaned.count == 6 else { return false }
        return cleaned.allSatisfy { $0.isHexDigit }
    }
}
```

The view layer iterates `TrackPalette.entries` and consumes `entry.color`
directly -- no `Color(hex:)` calls in `TrackColorPicker.swift`.

### `PatternView` API

Mirroring the existing `displayName(for:)` / `setDisplayName(track:name:)`
pattern:

```swift
extension PatternView {
    func customColor(for track: String) -> String? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].customColor
    }

    func setCustomColor(track: String, hex: String?) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].customColor = hex
    }
}
```

UI thread only. No audio-thread plumbing.

### Persistence

`TrackPreset` (`Sources/GroovyBox/Models/GroovyPreset.swift`) gains
the new field next to `displayName`:

```swift
struct TrackPreset: Codable {
    // ... existing fields ...
    var displayName: String?
    var customColor: String?  // hex RGB, nil = use theme
}
```

Decoded with `decodeIfPresent` for backwards compatibility -- legacy
`.groovy` files (no `customColor` key) decode with `nil` and render
with theme colours, indistinguishable from pre-feature behaviour.

The encoder writes `customColor` whenever a track's value is non-nil.
JSONDecoder ignores unknown keys, so a new-format `.groovy` saved by
this build still loads on a hypothetical older build (which would just
ignore the field and render with theme colours).

## Picker UI

### Affordance

A 22 pt circular swatch button left of the rename pill, in the existing
`SoundEditor` rename HStack. Filled with the track's *currently
resolved* colour. 1 pt stroke in `Color.primary.opacity(0.15)` so it
remains visible against bright fills (e.g. yellow on a light theme).
Hover state matches the rename pill (`Color.primary.opacity(0.08)`
background fade) for visual parity.

```
[ * ]   [ TRACKNAME ✏ ]
 ↑           ↑
 picker      rename pill (existing)
```

Click → `.popover(isPresented:)` opens the palette below.

### Popover content

```
┌──────────────────────────────────┐
│  [ * Default ]                   │
│  ──────────────────────────────  │
│  *  *  *  *  *  *                │
│  *  *  *  *  *  *                │
└──────────────────────────────────┘
```

Top row: a "Default" button -- circle filled with the *theme's* stock
`trackColor` for this track + the word "Default". Click → sets
`customColor = nil` and dismisses.

Below: 2 × 6 grid of 28 pt swatch buttons. Click → sets `customColor`
to the swatch hex and dismisses.

Each swatch (and the Default row) shows a checkmark overlay (
`systemName: "checkmark"`, `.black` foreground per the
`feedback_track_color_foreground` memory) if it's the currently-selected
colour. Selection comparison uses `lowercased()` on both sides for
robustness against hand-edited `.groovy` files.

### Palette layout

Defined in `TrackPalette.entries` (see "Architecture > TrackPalette"
above). Layout in the popover, row × column matching the array order:

| Row 1 | Red | Orange | Yellow | Mint | Green | Cyan |
| Row 2 | Blue | Indigo | Purple | Pink | Brown | Gray |

Saved hex is canonical `#RRGGBB` upper-case (e.g. `"#FF3B30"`).
Hand-edited lower-case hex still loads — `TrackPalette.isValidHex`
accepts both cases and the selection-checkmark comparison uses
`lowercased()` on both sides.

### TrackColorPicker.swift -- full source sketch

```swift
import SwiftUI

struct TrackColorPicker: View {
    @Bindable var patternView: PatternView
    let track: String
    @Environment(\.theme) private var theme
    @State private var showPalette = false

    private var resolvedColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }
    private var currentHex: String? { patternView.customColor(for: track) }

    var body: some View {
        Button { showPalette.toggle() } label: {
            Circle()
                .fill(resolvedColor)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Track colour")
        .popover(isPresented: $showPalette, arrowEdge: .bottom) {
            paletteContent.padding(12)
        }
    }

    @ViewBuilder
    private var paletteContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                patternView.setCustomColor(track: track, hex: nil)
                showPalette = false
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(theme.trackColor(track))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        .overlay {
                            if currentHex == nil {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.black)
                            }
                        }
                    Text("Default")
                        .font(.mono(12))
                }
            }
            .buttonStyle(.plain)

            Divider()

            VStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<6, id: \.self) { col in
                            let entry = TrackPalette.entries[row * 6 + col]
                            swatchButton(entry: entry)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func swatchButton(entry: TrackPalette.Entry) -> some View {
        Button {
            patternView.setCustomColor(track: track, hex: entry.hex)
            showPalette = false
        } label: {
            Circle()
                .fill(entry.color)
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                .overlay {
                    if currentHex?.lowercased() == entry.hex.lowercased() {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.label)
    }
}
```

## Integration sites

Every place the codebase resolves a track colour today is updated to
pass `track.customColor`:

**Files added by this work** (recap from Architecture):

- `Sources/GroovyBox/Theme/TrackPalette.swift` (new) -- the 12-entry curated palette + hex validator.
- `Sources/GroovyBox/Views/TrackColorPicker.swift` (new) -- the picker button + popover.

**Files modified** (call-site updates):

| Site | Current call | After |
|---|---|---|
| `Sources/GroovyBox/Views/SoundEditor.swift:16` (the `trackColor` computed property, used by the rename pill text and per-knob colour) | `theme.trackColor(track)` | `theme.trackColor(track, custom: patternView.customColor(for: track))` |
| `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` | `theme.trackColor(track)` once | same, with `custom:` |
| `Sources/GroovyBox/Views/SequencerGrid.swift` / `TrackRow.swift` (track-name pill, step-cell tint) | `theme.trackColor(...)` once per row | same, with `custom:` |
| `Sources/GroovyBox/Views/EditorPanel.swift` (any selected-track chrome resolution) | `theme.trackColor(...)` | same, with `custom:` |
| Any of `PitchEditor` / `FXPanel` / `DynamicsPanel` colour resolution that's track-bound | `theme.trackColor(...)` | same, with `custom:` |

`TrackColorPicker` itself reads `patternView.customColor(for: track)`
and `theme.trackColor(track, custom:)` directly -- it's the source of
truth for its own swatch.

### `SoundEditor` rename HStack

Picker goes **before** the rename pill (left of it):

```swift
HStack(spacing: 16) {
    TrackColorPicker(patternView: patternView, track: track)

    if editingName {
        // ... existing TextField branch ...
    } else {
        // ... existing rename Button branch ...
    }

    Spacer()
}
.padding(.horizontal, 24)
```

A coloured tag *labels* the name; tag-then-name reads left-to-right
naturally.

## Tests

| Test | Coverage |
|---|---|
| `PresetTests.customColorRoundTrips` | Encode a `GroovyPreset` with one track's `customColor = "#FF6B35"`, decode it, verify the hex survives intact. |
| `PresetTests.legacyPresetsDecodeWithNilCustomColor` | Synthesise a JSON blob that omits `customColor` (an old `.groovy` file), decode, verify all tracks have `customColor == nil`. |
| `ThemeTests.trackColorRespectsCustomOverride` | Resolve a track colour with `theme.trackColor("kick", custom: "#FF6B35")` and assert the result matches `Color(hex: "#FF6B35")`. With `custom: nil`, falls back to `theme.kick`. |
| `ThemeTests.trackColorIgnoresInvalidHex` | Resolve with `custom: "not-a-hex"` -- falls back to the theme palette via `TrackPalette.isValidHex` returning `false`, rather than producing a degenerate Color. |
| `TrackPaletteTests.isValidHexAcceptsAndRejects` | `isValidHex("#FF6B35")` true, `isValidHex("FF6B35")` true, `isValidHex("not-a-hex")` false, `isValidHex("#GGGGGG")` false, `isValidHex("#FF6B35EXTRA")` false. |
| `PatternViewTests.customColorGetterSetter` | Set custom colour via `setCustomColor(track:hex:)`, read it back via `customColor(for:)`, expect round-trip. Set to nil, expect nil. |

No UI test for the picker -- it's pure binding glue, the popover is
system-rendered, the swatch buttons are simple `Button`s.

## Docs

| File | Change |
|---|---|
| `docs/UI_GUIDELINES.md` | Add a "Per-track custom colours" subsection near the "Per-track vs master state" content. Cover: opt-in via picker; nil = use theme; persists per pattern in `.groovy`; never use the resolved colour as a *value* (it's chrome only -- audio thread doesn't care). |
| `TODO.md` | Move "Custom per-track colors" bullet from v0.7 list to "Done (post-v0.6)" with date + summary. |
| `README.md` | Skip -- no engine-list change. |

## Migration / persistence

- **Forward compatible.** Legacy `.groovy` files without `customColor`
  decode with every track's value `nil`; render with theme colours,
  indistinguishable from pre-feature behaviour.
- **Backward compatible.** New `.groovy` files with custom colours load
  on a hypothetical older build (JSONDecoder ignores unknown keys).
- **No `Preferences` change.** Per-pattern, not global.

## Out of scope

Recorded explicitly so they don't drift in:

- Per-theme custom colours (Q2 settled this -- user's pick wins).
- A "global default colour set" preference.
- Master strip getting a colour picker.
- Phase-source row / stem-indicator custom colours.
- Importing palettes from external preset packs.
- Native OS `ColorPicker` (rejected in Q1 for contrast / chrome reasons).
