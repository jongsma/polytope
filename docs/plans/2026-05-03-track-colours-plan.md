# Custom Per-Track Colours Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let the user override a track's chrome colour from a curated 12-swatch palette via a picker placed next to the existing rename pill in `SoundEditor`. The override persists per-pattern in `.groovy` files and propagates everywhere the codebase resolves a track colour.

**Architecture:** Add `customColor: String?` (hex) to `TrackState` and `TrackPreset`. Extend `Theme.trackColor(_:)` with an optional `custom:` parameter so the resolver returns the override when valid and falls back to the theme palette otherwise. Introduce a new `TrackPalette` enum holding the 12 swatch entries (label / hex / pre-built `Color`) so view code never calls `Color(hex:)` directly (project convention). New `TrackColorPicker` SwiftUI view renders a circular swatch button and a popover with the palette + a "Default" reset row.

**Tech Stack:** Swift 6, SwiftUI `@Observable` + `@Bindable`, Codable for preset round-trip, Swift Testing (`@Test` / `@Suite` / `#expect`).

**Spec:** `docs/plans/2026-05-03-track-colours-design.md`

---

## File Structure

| File | Role |
|---|---|
| `Sources/GroovyBox/Theme/TrackPalette.swift` | **New.** Curated 12-entry swatch palette + `isValidHex(_:)` validator. |
| `Sources/GroovyBox/Theme/Theme.swift` | Extend `trackColor(_:)` with optional `custom:` parameter. |
| `Sources/GroovyBox/Sequencer/SequencerPattern.swift` | Add `customColor: String?` to `TrackState` (default `nil`). |
| `Sources/GroovyBox/Sequencer/PatternView.swift` | Add `customColor(for:)` getter and `setCustomColor(track:hex:)` setter mirroring the existing `displayName` API. |
| `Sources/GroovyBox/Models/GroovyPreset.swift` | Add `customColor: String?` to `TrackPreset` (Codable, decodeIfPresent for legacy presets). Wire through `from(patternView:)`. |
| `Sources/GroovyBox/Views/TrackColorPicker.swift` | **New.** The picker button + popover. |
| `Sources/GroovyBox/Views/SoundEditor.swift` | Add `TrackColorPicker` to the rename HStack; resolve `trackColor` with `custom:`. |
| `Sources/GroovyBox/Views/PitchEditor.swift` | Resolve `trackColor` with `custom:`. |
| `Sources/GroovyBox/Views/TrackRow.swift` | Resolve `trackColor` with `custom:`. |
| `Sources/GroovyBox/Views/EditorPanel.swift` | 4 `theme.trackColor(...)` call sites — pass `custom:`. |
| `Sources/GroovyBox/Views/FXPanel.swift` | 1 call site — pass `custom:`. |
| `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` | 4 call sites — pass `custom:`. |
| `Sources/GroovyBox/Export/ExportView.swift` | 1 call site — pass `custom:`. |
| `Tests/GroovyBoxTests/TrackPaletteTests.swift` | **New.** Validates `isValidHex` accepts/rejects. |
| `Tests/GroovyBoxTests/ThemeTests.swift` | Add tests for `trackColor(_:custom:)` override and invalid-hex fallback. |
| `Tests/GroovyBoxTests/PresetTests.swift` | Add round-trip test + legacy-preset (no `customColor` key) decode test. |
| `Tests/GroovyBoxTests/PatternViewTrackFXTests.swift` (or sibling) | Add `customColor` getter/setter round-trip test. If a more specific file is appropriate, mirror existing pattern (`PatternViewTrackFXTests` is the closest namesake). |
| `docs/UI_GUIDELINES.md` | New "Per-track custom colours" subsection near "Per-track vs master state". |
| `TODO.md` | Move "Custom per-track colors" bullet to "Done (post-v0.6)" with date + summary. |

---

## Task 1: `TrackPalette` enum (TDD)

**Files:**
- Create: `Sources/GroovyBox/Theme/TrackPalette.swift`
- Create: `Tests/GroovyBoxTests/TrackPaletteTests.swift`

- [ ] **Step 1: Write the failing isValidHex test**

Create `Tests/GroovyBoxTests/TrackPaletteTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Track Palette Tests")
struct TrackPaletteTests {

    @Test("isValidHex accepts canonical and lenient forms, rejects garbage")
    func isValidHexAcceptsAndRejects() {
        #expect(TrackPalette.isValidHex("#FF6B35") == true)
        #expect(TrackPalette.isValidHex("FF6B35") == true)
        #expect(TrackPalette.isValidHex("#ff6b35") == true)
        #expect(TrackPalette.isValidHex("not-a-hex") == false)
        #expect(TrackPalette.isValidHex("#GGGGGG") == false)
        #expect(TrackPalette.isValidHex("#FF6B35EXTRA") == false)
        #expect(TrackPalette.isValidHex("#FF6") == false)
        #expect(TrackPalette.isValidHex("") == false)
    }

    @Test("Palette has exactly 12 entries with valid hex values")
    func paletteShape() {
        #expect(TrackPalette.entries.count == 12)
        for entry in TrackPalette.entries {
            #expect(TrackPalette.isValidHex(entry.hex),
                    "Entry \(entry.label) has invalid hex \(entry.hex)")
        }
    }
}
```

- [ ] **Step 2: Run the tests and verify they fail**

Run: `swift test --filter "TrackPaletteTests"`
Expected: FAIL with `Cannot find 'TrackPalette' in scope`.

- [ ] **Step 3: Create the TrackPalette file**

Create `Sources/GroovyBox/Theme/TrackPalette.swift`:

```swift
import SwiftUI

/// Curated palette for the per-track colour picker. The 12 entries below
/// are SwiftUI's named colour set resolved to fixed hex so saved values
/// stay stable across themes / light-dark mode. Lives in `Theme/` so the
/// view layer never needs to call `Color(hex:)` directly (per the
/// `Theme.swift` convention against `Color(hex:)` in views).
enum TrackPalette {
    struct Entry: Sendable {
        let label: String
        /// Canonical "#RRGGBB" with leading hash, upper-case.
        let hex: String
        /// Pre-resolved `Color(hex:)` so view code can consume the typed
        /// value directly.
        let color: Color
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
    /// Accepts both upper- and lower-case digits.
    static func isValidHex(_ s: String) -> Bool {
        let cleaned = s.hasPrefix("#") ? String(s.dropFirst()) : s
        guard cleaned.count == 6 else { return false }
        return cleaned.allSatisfy { $0.isHexDigit }
    }
}
```

- [ ] **Step 4: Run the tests and verify they pass**

Run: `swift test --filter "TrackPaletteTests"`
Expected: PASS — both tests green.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Theme/TrackPalette.swift Tests/GroovyBoxTests/TrackPaletteTests.swift
git commit -m "$(cat <<'EOF'
feat: add TrackPalette enum -- 12-swatch curated picker palette

Pre-resolved Color values + an isValidHex helper. Lives in Theme/ so
view code never needs to call Color(hex:) directly (per the Theme.swift
convention). Supports both #RRGGBB and bare RRGGBB casings; rejects
short, long, or non-hex strings.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 2: Extend `Theme.trackColor` with `custom:` parameter (TDD)

**Files:**
- Modify: `Sources/GroovyBox/Theme/Theme.swift`
- Modify: `Tests/GroovyBoxTests/ThemeTests.swift`

- [ ] **Step 1: Write the failing tests**

Append to `Tests/GroovyBoxTests/ThemeTests.swift` (find the closing `}` of the suite struct and insert these two tests immediately before it):

```swift
    @Test("trackColor returns custom override when valid hex provided")
    func trackColorRespectsCustomOverride() {
        let theme = ThemeVariant.system.makeTheme()
        let custom = theme.trackColor("kick", custom: "#FF6B35")
        let expected = Color(hex: "FF6B35")
        #expect(custom == expected,
                "Custom hex should override theme.kick")
    }

    @Test("trackColor falls back to theme palette when custom is nil")
    func trackColorFallsBackWhenNil() {
        let theme = ThemeVariant.system.makeTheme()
        let resolved = theme.trackColor("kick", custom: nil)
        #expect(resolved == theme.kick,
                "Nil custom should fall back to theme.kick")
    }

    @Test("trackColor falls back to theme when custom hex is invalid")
    func trackColorIgnoresInvalidHex() {
        let theme = ThemeVariant.system.makeTheme()
        let resolved = theme.trackColor("kick", custom: "not-a-hex")
        #expect(resolved == theme.kick,
                "Invalid hex should fall back to theme.kick, not crash")
    }
```

- [ ] **Step 2: Run the tests and verify they fail**

Run: `swift test --filter "ThemeTests.trackColor"`
Expected: FAIL with `extra argument 'custom' in call` (the parameter doesn't exist yet).

- [ ] **Step 3: Extend `Theme.trackColor` with the `custom:` parameter**

In `Sources/GroovyBox/Theme/Theme.swift`, find the existing `trackColor` method (around line 52):

```swift
func trackColor(_ trackId: String) -> Color {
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

Replace with:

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

The default value `nil` keeps every existing call site working unchanged. New call sites pass `track.customColor` (or whatever the local accessor is).

- [ ] **Step 4: Run the tests and verify they pass**

Run: `swift test --filter "ThemeTests.trackColor"`
Expected: PASS — all three new tests green.

- [ ] **Step 5: Run the full suite as a regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Theme/Theme.swift Tests/GroovyBoxTests/ThemeTests.swift
git commit -m "$(cat <<'EOF'
feat: Theme.trackColor accepts optional custom hex override

When a custom hex is provided and validates, returns Color(hex:). When
nil or invalid, falls back to the theme palette. Default-nil parameter
keeps every existing call site working unchanged.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 3: Add `customColor` to `TrackState` + `PatternView` API (TDD)

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
- Modify: `Tests/GroovyBoxTests/PatternViewTrackFXTests.swift`

- [ ] **Step 1: Write the failing test**

Append to the body of the existing `@Suite` in `Tests/GroovyBoxTests/PatternViewTrackFXTests.swift` (just before the closing `}` of the suite struct):

```swift
    @Test("customColor getter and setter round-trip")
    func customColorRoundTrip() {
        let pv = PatternView()
        // Default: every track has nil customColor
        #expect(pv.customColor(for: "kick") == nil)
        // Set, read back
        pv.setCustomColor(track: "kick", hex: "#FF6B35")
        #expect(pv.customColor(for: "kick") == "#FF6B35")
        // Clear, read back nil
        pv.setCustomColor(track: "kick", hex: nil)
        #expect(pv.customColor(for: "kick") == nil)
    }
```

- [ ] **Step 2: Run the test and verify it fails**

Run: `swift test --filter "customColorRoundTrip"`
Expected: FAIL with `value of type 'PatternView' has no member 'customColor'`.

- [ ] **Step 3: Add the `customColor` field to `TrackState`**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, find the `TrackState` struct's stored properties (around line 27, just after `var notes: [String]`). Add:

```swift
    /// Custom track-pill / chrome colour as a hex RGB string ("#FF6B35").
    /// `nil` = use the active theme's `trackColor(name)`.
    var customColor: String?
```

Then find the `init(name:stepCount:)` initialiser (around line 34). Add the default-nil assignment alongside the other defaults (e.g. after `self.displayName = nil`):

```swift
        self.customColor = nil
```

- [ ] **Step 4: Add the `PatternView` getter and setter**

In `Sources/GroovyBox/Sequencer/PatternView.swift`, find the existing `displayName(for:)` method (around line 442). Add the new methods immediately after it (anywhere in the type body works; placing them next to `displayName` makes the parallel obvious):

```swift
    func customColor(for track: String) -> String? {
        guard let idx = pending.trackIndex(for: track) else { return nil }
        return pending.tracks[idx].customColor
    }

    func setCustomColor(track: String, hex: String?) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].customColor = hex
    }
```

- [ ] **Step 5: Run the test and verify it passes**

Run: `swift test --filter "customColorRoundTrip"`
Expected: PASS.

- [ ] **Step 6: Run the full suite as a regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerPattern.swift Sources/GroovyBox/Sequencer/PatternView.swift Tests/GroovyBoxTests/PatternViewTrackFXTests.swift
git commit -m "$(cat <<'EOF'
feat: TrackState.customColor + PatternView getter/setter

Per-track optional hex override stored alongside displayName. UI thread
only -- audio thread doesn't read it. API mirrors the existing
displayName(for:) / setDisplayName(track:name:) shape.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 4: Persist `customColor` in `TrackPreset` (TDD)

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
- Modify: `Tests/GroovyBoxTests/PresetTests.swift`

- [ ] **Step 1: Write the failing round-trip test**

Append to the suite in `Tests/GroovyBoxTests/PresetTests.swift` (just before the closing `}` of the suite struct):

```swift
    @Test("customColor round-trips through encode/decode")
    func customColorRoundTrips() throws {
        let pv = PatternView()
        pv.setCustomColor(track: "kick", hex: "#FF6B35")
        let preset = GroovyPreset.from(patternView: pv)
        let data = try preset.encode()
        let decoded = try GroovyPreset.decode(from: data)
        let kickTrack = decoded.tracks.first { $0.name == "kick" }
        #expect(kickTrack?.customColor == "#FF6B35",
                "customColor should round-trip; got \(String(describing: kickTrack?.customColor))")
    }

    @Test("Legacy presets without customColor decode with nil")
    func legacyPresetsDecodeWithNilCustomColor() throws {
        // Hand-craft a minimal preset JSON that omits the customColor key
        // from every track. Must include all keys TrackPreset's decoder
        // does not mark decodeIfPresent.
        let legacyJSON = """
        {
          "bpm": 120,
          "groove": "Swing 65%",
          "stepCount": 16,
          "tracks": [
            {
              "name": "kick",
              "steps": [false, false, false, false, false, false, false, false,
                        false, false, false, false, false, false, false, false],
              "velocities": [1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1],
              "gain": 1.0,
              "muted": false,
              "patternOffset": 0,
              "panSpread": 0.6,
              "timbreDrift": 0.15,
              "rhythmMode": {"type": "manual"},
              "synthParams": {}
            }
          ]
        }
        """
        let data = legacyJSON.data(using: .utf8)!
        let decoded = try GroovyPreset.decode(from: data)
        for track in decoded.tracks {
            #expect(track.customColor == nil,
                    "Legacy preset without customColor key should decode to nil for \(track.name)")
        }
    }
```

- [ ] **Step 2: Run the tests and verify they fail**

Run: `swift test --filter "PresetTests"`
Expected: at least the round-trip test fails because `TrackPreset.customColor` doesn't exist yet (compile error: `no member 'customColor'`).

- [ ] **Step 3: Add the `customColor` field to `TrackPreset`**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, find the `TrackPreset` struct's stored properties (around line 32, just after `var displayName: String?`). Add:

```swift
    /// Custom chrome colour as a hex RGB string. `nil` = use the active
    /// theme's `trackColor(name)`. `decodeIfPresent` keeps pre-2026-05-03
    /// presets loadable.
    var customColor: String?
```

Then find the memberwise initialiser around line 33 (`init(name: ... displayName: String? = nil)`). Add `customColor: String? = nil` to the parameter list (place it last so existing callers keep working without re-ordering):

```swift
    init(name: String, steps: [Bool], velocities: [Float], gain: Float,
         muted: Bool, soloed: Bool, notes: [String], patternOffset: Int,
         panSpread: Float, pan: Float = 0, timbreDrift: Float,
         rhythmMode: RhythmModeCodable, synthParams: [String: Double],
         engineName: String, displayName: String? = nil,
         customColor: String? = nil) {
        // ... existing assignments ...
        self.displayName = displayName
        self.customColor = customColor
    }
```

(Add `self.customColor = customColor` at the end of the init body, after `self.displayName = displayName`.)

Then find the `init(from decoder:)` decoder around line 56. Add the decodeIfPresent line at the end (after the `displayName` line at line 75):

```swift
        customColor = try c.decodeIfPresent(String.self, forKey: .customColor)
```

- [ ] **Step 4: Add the new key to `CodingKeys` if explicitly declared**

Check whether `TrackPreset` declares its own `enum CodingKeys`. If yes, add `case customColor`. If no (synthesised), Swift derives it from the property name automatically.

Search for `enum CodingKeys` in `Sources/GroovyBox/Models/GroovyPreset.swift`:

```bash
grep -n "enum CodingKeys" Sources/GroovyBox/Models/GroovyPreset.swift
```

If grep returns a hit inside `TrackPreset`, edit that enum to add `case customColor` next to `case displayName`. If grep returns nothing inside `TrackPreset`, the keys are synthesised and you can skip this step.

- [ ] **Step 5: Wire `customColor` through the preset save path**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, find `static func from(patternView:)` (around line 145). The `TrackPreset(...)` constructor call at line 153-169 currently ends with `displayName: track.displayName`. Add the new field on a new line before the closing parenthesis:

```swift
                TrackPreset(
                    name: track.name,
                    steps: track.steps,
                    velocities: track.velocities,
                    gain: track.gain,
                    muted: track.muted,
                    soloed: track.soloed,
                    notes: track.notes,
                    patternOffset: track.patternOffset,
                    panSpread: track.panSpread,
                    pan: track.pan,
                    timbreDrift: track.timbreDrift,
                    rhythmMode: RhythmModeCodable(from: track.rhythmMode),
                    synthParams: patternView.params[track.name] ?? [:],
                    engineName: track.engine.name,
                    displayName: track.displayName,
                    customColor: track.customColor
                )
```

- [ ] **Step 6: Wire `customColor` through the preset load path**

In `Sources/GroovyBox/Sequencer/PatternView.swift`, find `func loadPreset(_ preset:)` (around line 340). Look for the line `pending.tracks[idx].displayName = trackPreset.displayName` (around line 391). Add the customColor copy directly after:

```swift
            pending.tracks[idx].displayName = trackPreset.displayName
            pending.tracks[idx].customColor = trackPreset.customColor
```

- [ ] **Step 7: Run the tests and verify they pass**

Run: `swift test --filter "PresetTests"`
Expected: both `customColorRoundTrips` and `legacyPresetsDecodeWithNilCustomColor` pass, plus all existing PresetTests still pass.

- [ ] **Step 8: Run the full suite as a regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Models/GroovyPreset.swift Sources/GroovyBox/Sequencer/PatternView.swift Tests/GroovyBoxTests/PresetTests.swift
git commit -m "$(cat <<'EOF'
feat: persist customColor in TrackPreset round-trip

Saved as an optional hex string next to displayName. decodeIfPresent
keeps every legacy .groovy file loadable -- missing key decodes to nil
and the track renders with theme colours.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 5: Create `TrackColorPicker.swift`

**Files:**
- Create: `Sources/GroovyBox/Views/TrackColorPicker.swift`

No new tests — pure SwiftUI binding glue, the popover and `Button` machinery are system-rendered and the underlying `customColor` getter/setter are already covered by Task 3.

- [ ] **Step 1: Create the picker view**

Create `Sources/GroovyBox/Views/TrackColorPicker.swift`:

```swift
import SwiftUI

/// Circular swatch button + popover with the curated `TrackPalette`.
/// Sits next to the rename pill in `SoundEditor`. Selection wins over
/// the theme; "Default" row sets `customColor = nil` and the track
/// reverts to `theme.trackColor(name)`.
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
            // "Default (theme)" row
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

            // 2 x 6 swatch grid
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

- [ ] **Step 2: Verify build**

Run: `swift build`
Expected: clean. No call site uses `TrackColorPicker` yet — the file just compiles.

- [ ] **Step 3: Run tests as a regression check**

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/TrackColorPicker.swift
git commit -m "$(cat <<'EOF'
feat: TrackColorPicker view with swatch button and palette popover

Reads / writes patternView.customColor(for:) / setCustomColor(...).
12-swatch grid plus a "Default (theme)" reset row. Active selection
shows a checkmark overlay (.black foreground per the track-color-pill
convention). Not yet wired into SoundEditor -- that's Task 6.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 6: Wire picker + propagate `custom:` to all `theme.trackColor` call sites

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`
- Modify: `Sources/GroovyBox/Views/PitchEditor.swift`
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`
- Modify: `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift`
- Modify: `Sources/GroovyBox/Export/ExportView.swift`

This task is mechanical: every existing `theme.trackColor(...)` call gains a `custom:` argument that pulls from `patternView.customColor(for: ...)`. List of call sites was confirmed by `grep -rn "theme.trackColor(" Sources/`.

- [ ] **Step 1: Wire the picker into SoundEditor's rename HStack**

In `Sources/GroovyBox/Views/SoundEditor.swift`, find the rename HStack (around line 21):

```swift
HStack(spacing: 16) {
    // Track name field
    if editingName {
        // ...
```

Replace with:

```swift
HStack(spacing: 16) {
    TrackColorPicker(patternView: patternView, track: track)

    // Track name field
    if editingName {
        // ...
```

(The opening `HStack(spacing: 16) {` stays; insert the `TrackColorPicker(...)` line as the first child, keeping existing children unchanged.)

- [ ] **Step 2: Update SoundEditor's `trackColor` resolver**

Still in `Sources/GroovyBox/Views/SoundEditor.swift`, find the `trackColor` computed property (line 16):

```swift
private var trackColor: Color { theme.trackColor(track) }
```

Replace with:

```swift
private var trackColor: Color {
    theme.trackColor(track, custom: patternView.customColor(for: track))
}
```

- [ ] **Step 3: Update PitchEditor's `trackColor` resolver**

In `Sources/GroovyBox/Views/PitchEditor.swift` (line 15):

```swift
private var trackColor: Color { theme.trackColor(track) }
```

Replace with:

```swift
private var trackColor: Color {
    theme.trackColor(track, custom: patternView.customColor(for: track))
}
```

(`PitchEditor` already takes `patternView` as a parameter — confirmed via existing usage. If not, that's an unexpected refactor; STOP and report.)

- [ ] **Step 4: Update TrackRow's `trackColor` resolver**

In `Sources/GroovyBox/Views/TrackRow.swift` (line 15):

```swift
private var trackColor: Color { theme.trackColor(track) }
```

Replace with:

```swift
private var trackColor: Color {
    theme.trackColor(track, custom: patternView.customColor(for: track))
}
```

(Verify `TrackRow` has a `patternView` property. If not — same STOP rule.)

- [ ] **Step 5: Update EditorPanel's 4 call sites**

In `Sources/GroovyBox/Views/EditorPanel.swift`, replace each of the four `theme.trackColor(...)` calls. Lines 78, 144, 168, 235, 260 — there are 4 distinct call sites at those rough locations.

Find each and update:

- Line ~78: `let color = theme.trackColor(track)` →
  ```swift
  let color = theme.trackColor(track, custom: patternView.customColor(for: track))
  ```
- Line ~144: `? theme.trackColor(selectedTrack)` →
  ```swift
  ? theme.trackColor(selectedTrack, custom: patternView.customColor(for: selectedTrack))
  ```
- Line ~168: same pattern as line 144 — same edit.
- Line ~235: `let color = theme.trackColor(selectedTrack)` →
  ```swift
  let color = theme.trackColor(selectedTrack, custom: patternView.customColor(for: selectedTrack))
  ```
- Line ~260: same pattern as line 235 — same edit.

(`EditorPanel` already has `patternView` in scope — confirmed.)

- [ ] **Step 6: Update FXPanel's call site**

In `Sources/GroovyBox/Views/FXPanel.swift` (line 88):

```swift
private var color: Color { theme.trackColor(track) }
```

Replace with:

```swift
private var color: Color {
    theme.trackColor(track, custom: patternView.customColor(for: track))
}
```

(`FXPanel` has `patternView: PatternView` already.)

- [ ] **Step 7: Update ChannelStrip's 4 call sites**

In `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift`, find each `theme.trackColor(trackId)` call and add `custom: patternView.customColor(for: trackId)`. Lines 36, 81, 91, 164.

Each call follows the same shape:
- `theme.trackColor(trackId)` → `theme.trackColor(trackId, custom: patternView.customColor(for: trackId))`

(`ChannelStrip` has `patternView: PatternView` as a property — confirmed via existing pattern in MixerWindow → `patternView: engine.patternView`.)

- [ ] **Step 8: Update ExportView's call site**

In `Sources/GroovyBox/Export/ExportView.swift` (line 52):

```swift
let color = theme.trackColor(track)
```

Replace with:

```swift
let color = theme.trackColor(track, custom: patternView.customColor(for: track))
```

If `ExportView` has no `patternView` in scope, STOP and report — that's an integration concern that needs widening the call signature, not a mechanical swap.

- [ ] **Step 9: Verify build + tests**

Run: `swift build`
Expected: clean.

Run: `swift test`
Expected: full suite passes.

- [ ] **Step 10: Smoke-test in the app**

Skip the `swift run` UI verification — the user will verify visually after this task lands. Build + tests passing is sufficient at the subagent level. If the build succeeds and the tests pass, the picker is wired correctly.

- [ ] **Step 11: Verify zero remaining bare-form call sites**

Run: `grep -rn "theme.trackColor(" Sources/ | grep -v "custom:"`
Expected: zero hits. Every call site now passes `custom:`.

If hits exist, those call sites also need updating — match the pattern from the appropriate task step above.

- [ ] **Step 12: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift Sources/GroovyBox/Views/PitchEditor.swift Sources/GroovyBox/Views/TrackRow.swift Sources/GroovyBox/Views/EditorPanel.swift Sources/GroovyBox/Views/FXPanel.swift Sources/GroovyBox/Views/Mixer/ChannelStrip.swift Sources/GroovyBox/Export/ExportView.swift
git commit -m "$(cat <<'EOF'
feat: wire TrackColorPicker into SoundEditor, propagate customColor

Picker drops into the rename HStack (left of the rename pill). All 13
existing theme.trackColor(...) call sites now pass the per-track custom
override; tracks with nil customColor render exactly as before via the
default-nil fallback in Theme.trackColor.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Task 7: Documentation updates

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Add the "Per-track custom colours" subsection to `docs/UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find the "Per-track vs master state" section (search for that heading). Add a new subsection immediately after it:

```markdown
### Per-track custom colours

Each track has an optional user-set chrome colour (`TrackState.customColor`,
hex string or `nil`). The colour resolution rule is:

```swift
theme.trackColor(track.name, custom: track.customColor)
```

`nil` falls back to the theme palette; a valid hex (`TrackPalette.isValidHex`)
overrides the palette. Custom colours win over the active theme — they
are intentionally per-pattern, not per-theme, and persist in `.groovy`
files via `TrackPreset.customColor`.

The view layer must never call `Color(hex:)` directly; consume swatches
from `TrackPalette.entries` instead. The picker (`TrackColorPicker`)
sits next to the rename pill in `SoundEditor` and is the only surface
that mutates `customColor` in normal use.

The resolved colour is *chrome only* — the audio thread never reads it.
Don't pipe it through any DSP path.
```

- [ ] **Step 2: Update `TODO.md`**

Open `TODO.md`. Find the bullet `- [ ] Custom per-track colors` under the v0.7 section and **delete** that single line.

Then add a new bullet at the **top** of the "## Done (post-v0.6)" section (immediately after the section heading, before whatever entry is currently most-recent):

```markdown
- [x] **Custom per-track colours** -- new `TrackColorPicker` next to the rename pill in `SoundEditor`. Optional `customColor: String?` on `TrackState` and `TrackPreset` (decodeIfPresent for legacy presets). `Theme.trackColor(_:custom:)` resolves the override when valid, falls back to the theme palette otherwise. New `TrackPalette` enum holds the curated 12-swatch set (Red / Orange / Yellow / Mint / Green / Cyan / Blue / Indigo / Purple / Pink / Brown / Gray) so the view layer never calls `Color(hex:)` directly. Picker shows a "Default" row to revert to theme. Spec: `docs/plans/2026-05-03-track-colours-design.md`. (2026-05-03)
```

- [ ] **Step 3: Verify docs render**

```bash
head -10 TODO.md
grep -A 18 "Per-track custom colours" docs/UI_GUIDELINES.md
```

Expected: TODO bullet sits at the top of "Done (post-v0.6)"; UI_GUIDELINES section reads cleanly with no broken markdown.

- [ ] **Step 4: Run the test suite as a final regression check**

Run: `swift test`
Expected: clean.

- [ ] **Step 5: Commit**

```bash
git add docs/UI_GUIDELINES.md TODO.md
git commit -m "$(cat <<'EOF'
docs: document per-track custom colours

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done

After Task 7 you'll have:

- `TrackPalette` enum exposing 12 curated swatch entries + `isValidHex(_:)` helper.
- `Theme.trackColor(_:custom:)` resolves custom hex overrides with theme fallback.
- `TrackState.customColor` runtime field, `PatternView.customColor(for:)` / `setCustomColor(track:hex:)` API.
- `TrackPreset.customColor` persists per pattern in `.groovy` (legacy presets continue to load via `decodeIfPresent`).
- `TrackColorPicker` view rendering a 22 pt swatch button + popover (Default row + 2 × 6 swatch grid).
- 13 `theme.trackColor(...)` call sites across the editor, mixer, FX panel, export, and grid all pass the per-track custom override.
- 6 new tests (palette validation, theme resolution, customColor round-trip, legacy preset decode, getter/setter round-trip).
- Docs in sync (`UI_GUIDELINES.md` + `TODO.md`).
