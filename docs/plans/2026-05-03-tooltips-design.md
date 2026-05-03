# Tooltips Coverage -- Design

**Date:** 2026-05-03
**Target version:** v0.7

## Goal

Bring tooltip coverage from the current 6 call sites to ~220 across the
entire interactive surface (Tier 1 + 2 + 3 from the scope survey):
toolbar items, section title pills, rhythm-mode pickers, engine knobs,
FX-panel knobs, Dynamics-panel knobs, track pill, and palette swatches.
Add a user preference to disable tooltips globally. Establish
`.tooltip(_:)` as the canonical modifier going forward, replacing the
existing `.help(...)` call sites and codifying tooltip-coverage as a
mandatory PR checklist item in `CONTRIBUTING.md`.

## Non-goals

- Tier 4 (step cells, fader, pan dial -- clicking is the whole point,
  no tooltip value).
- Localization. All tooltips in English. If localization happens, the
  `paramHelp` dictionaries become NSLocalizedString-keyed.
- Visual styling of tooltips. Native macOS tooltip chrome is fine.
- Auto-generating help text from `docs/engines/SYNTH_ENGINES.md` at
  build time. We hand-port once during this work; future divergence is
  acceptable since the docs are authoritative for spec, not for help
  text.
- Tooltip delay / duration preferences. Just on/off.
- Sanity tests verifying every engine has paramHelp coverage. The
  CONTRIBUTING.md PR-checklist rule is the enforcement mechanism.

## Architecture

### Custom `.tooltip(_:)` modifier

Wraps `.help(...)` and reads the user's preference. Empty / nil text
short-circuits the modifier so it's a no-op.

```swift
// Sources/GroovyBox/Theme/Tooltip.swift  (new)
import SwiftUI

struct TooltipModifier: ViewModifier {
    let text: String
    @Environment(\.preferences) private var preferences

    func body(content: Content) -> some View {
        if preferences.tooltipsEnabled, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

extension View {
    /// Tooltip honouring the user's `Preferences.tooltipsEnabled`
    /// toggle. Use in place of SwiftUI's `.help(...)` everywhere in
    /// the app -- raw `.help(...)` bypasses the toggle.
    func tooltip(_ text: String?) -> some View {
        modifier(TooltipModifier(text: text ?? ""))
    }
}
```

### `Preferences.tooltipsEnabled`

New `Bool` field on `Preferences` (default `true`), UserDefaults-backed
under `com.tonefreak.groovybox.preferences.tooltipsEnabled`. Exposed in
the Accessibility tab of the existing Preferences window:

```swift
Toggle("Show tooltips", isOn: $preferences.tooltipsEnabled)
```

The Accessibility tab already exists (`AccessibilityPreferences` sub-view
in `PreferencesView.swift`) and already houses "Respect Reduce Motion"
and the upcoming knob-drag-sensitivity / double-click-to-reset items
(deferred to the wider Preferences expansion task). The new tooltip
toggle slots in there as a one-line addition.

### `SynthEngine.paramHelp`

New optional protocol field. Each engine populates a `[String: String]`
mapping param-key to terse help text, mined from `docs/engines/SYNTH_ENGINES.md`.

```swift
protocol SynthEngine: Sendable {
    // ... existing fields ...
    var paramHelp: [String: String] { get }
}

extension SynthEngine {
    var paramHelp: [String: String] { [:] }
}
```

Default `[:]` keeps existing engines compiling unchanged. Engines that
provide help (initially: all 13) declare `let paramHelp: [String: String] = [...]`.

### `KnobView.help` parameter

```swift
struct KnobView: View {
    // ... existing label / value / range / color / curve / unit / valueScale ...
    var help: String? = nil

    var body: some View {
        // ... existing rendering ...
            .tooltip(help)
    }
}
```

Default `nil` means existing call sites without help compile unchanged.

### Engine-knob plumbing in `SoundEditor`

When `SoundEditor` renders engine knobs (the loop over `engine.paramRanges`
keys), pass `engine.paramHelp[key]` into `KnobView`'s help parameter.
Single-line addition to the existing call site. Every engine knob picks
up its tooltip automatically once `paramHelp` is populated.

## Tooltip text style

Terse, mac-HIG convention. ~50-80 chars typical, 120 max. Format guide:

> **"What it does (units / range hint)"**

Examples:

- `"Algorithm number (1-8)"`
- `"Carrier base frequency (Hz)"`
- `"Output saturation drive"`
- `"Modulator self-feedback amount (0-1)"`
- `"Bypass the dynamics chain"`

For toolbar / menu items, include the keyboard shortcut where one
exists, using the standard ⌘ / ⇧ / ⌥ glyphs:

- `"Save preset (⌘S)"`
- `"Open preset (⌘O)"`
- `"Export pattern (⌘E)"`
- `"Toggle playback (Space)"`
- `"Tap tempo (T)"`

## Tier breakdown

### Tier 1 -- toolbar + section titles (~20 tooltips)

Inline `.tooltip(...)` at each call site. Help text is straightforward
since these are app-level affordances:

- `TransportToolbar.swift`: Open / Save / Export / Mixer / Play /
  Groove / Volume slider / Master meter (~8).
- `FXPanel.swift` section title pills: FILTER / CRUSH / STUTTER /
  DYNAMICS / TAPE / SAT / VALVE / BUS / DELAY / REVERB (~10).
- `EditorPanel.swift` rhythm / engine pulldowns: 2.

### Tier 2 -- cross-cutting controls (~50 tooltips)

- `EditorPanel.swift` rhythm-mode picker buttons: Manual / Euclidean /
  Aksak / Polyrhythm / Phase / Golomb / Drunk / Fibonacci / Cellular
  (9). Each tooltip is a 1-liner describing the algorithm.
- `EditorPanel.swift` engine pulldown entries: use the existing
  `engine.subtitle` ("2-op FM synth", etc.) as the tooltip text -- 13
  engines, free win.
- `TrackRow.swift`: pill button gets `"Click to select, double-click
  or right-click to edit identity"`.
- `TrackRow.swift` mute/solo chips: extend or add `.tooltip("Mute
  \(label)")` / `.tooltip("Solo \(label)")`.
- `TrackColorPalette.swift` swatch buttons: each `.tooltip(entry.label)`
  (Red / Orange / Yellow / etc., 12 + 1 default).
- `TransportToolbar.swift` GRV menu items: `.tooltip(...)` per groove
  name.
- `DynamicsPanel.swift` LIM / COMP section title pills, etc.

### Tier 3 -- per-knob descriptions (~150 tooltips)

Each engine's `paramHelp` dictionary, mined from `docs/engines/SYNTH_ENGINES.md`'s
parameter tables. Engine count: 13. Total params across engines: ~150.

Mining process: for each engine, copy the "Description" column from
its parameter table in `SYNTH_ENGINES.md` into the engine's `paramHelp`
declaration as a key-value pair. Some descriptions need light editing
to fit the terse style (drop trailing periods, prefer "Algorithm
number (1-8)" over "Algorithm number 1 to 8").

FX panel knobs (~30) and Dynamics panel knobs (~10) get inline
`.tooltip(...)` since they aren't engine-bound.

## File structure

| File | Change |
|---|---|
| `Sources/GroovyBox/Theme/Tooltip.swift` | **New.** `TooltipModifier` + `View.tooltip(_:)` extension. |
| `Sources/GroovyBox/Models/Preferences.swift` | Add `var tooltipsEnabled: Bool` field (default `true`), UserDefaults-backed at `com.tonefreak.groovybox.preferences.tooltipsEnabled`. |
| `Sources/GroovyBox/Views/PreferencesView.swift` | Add `Toggle("Show tooltips", isOn: $preferences.tooltipsEnabled)` to the `AccessibilityPreferences` sub-view. |
| `Sources/GroovyBox/SynthEngines/SynthEngine.swift` | Add `var paramHelp: [String: String] { get }` to protocol; default `[:]` via extension. |
| `Sources/GroovyBox/SynthEngines/*.swift` (13 engines) | Each adds `let paramHelp: [String: String] = [...]` mined from `docs/engines/SYNTH_ENGINES.md`. |
| `Sources/GroovyBox/Views/KnobView.swift` | Add `var help: String? = nil` parameter; emit `.tooltip(help)` on the knob view. |
| `Sources/GroovyBox/Views/SoundEditor.swift` | Pass `engine.paramHelp[key]` into `KnobView`'s help param when rendering engine knobs. |
| `Sources/GroovyBox/Views/TransportToolbar.swift` | Add `.tooltip(...)` to ~8 toolbar items. |
| `Sources/GroovyBox/Views/FXPanel.swift` | Replace existing 4 `.help(...)` calls with `.tooltip(...)`. Add `.tooltip(...)` to ~30 knob call sites + ~10 section title pills. |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | Add `.tooltip(...)` to ~10 knob call sites + section title pills. |
| `Sources/GroovyBox/Views/EditorPanel.swift` | Add `.tooltip(...)` to rhythm-mode picker buttons, rhythm pulldown, engine pulldown nested entries (using `engine.subtitle`). |
| `Sources/GroovyBox/Views/TrackRow.swift` | Add `.tooltip("...")` to the pill button + extend M/S chip tooltips. |
| `Sources/GroovyBox/Views/TrackColorPalette.swift` | Add `.tooltip(entry.label)` to swatch buttons (already have `accessibilityLabel`). |
| `Sources/GroovyBox/Views/TapTempoButton.swift` | Replace existing `.help(...)` with `.tooltip(...)`. |
| `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` | Replace existing `.help(...)` with `.tooltip(...)`. |
| `CONTRIBUTING.md` | Add a "Tooltips" section codifying the rule (see below). |
| `docs/UI_GUIDELINES.md` | Add a tooltip subsection cross-referencing CONTRIBUTING.md. |
| `TODO.md` | Add Done entry. |

## CONTRIBUTING.md addition

New section, placed near the existing "Conventions" or test-related
guidance:

```markdown
## Tooltips

Every new interactive control (`Button`, `Menu`, `KnobView` call site,
`Toggle`, custom press-able view, etc.) MUST attach a `.tooltip(...)`
modifier with a brief, mac-HIG-style description.

- Use `.tooltip(...)`, NOT `.help(...)` -- the custom modifier honours
  the user's `Preferences.tooltipsEnabled` toggle.
- Style: terse, ~50-80 chars typical, 120 max. Format: "What it does
  (units / range hint)". Include the keyboard shortcut for toolbar
  items, e.g. "Save preset (⌘S)".
- Engine knobs get their tooltip automatically from the engine's
  `paramHelp` dictionary -- when adding a new engine param, add an
  entry to `paramHelp` alongside `defaultParams`.

PR checklist:
- [ ] Every new interactive control has a `.tooltip(...)`.
- [ ] Every new engine param has a `paramHelp` entry.
```

## UI_GUIDELINES.md addition

New subsection placed near the "Native toolbar for transport" entry:

```markdown
### Tooltips

Use `.tooltip(_:)` (defined in `Theme/Tooltip.swift`) on every
interactive control. The custom modifier honours
`Preferences.tooltipsEnabled` so a user who finds tooltips noisy can
disable them globally without losing accessibility for users who don't.

Style: terse, ~50-80 chars, "what it does (units / range hint)" format.
For toolbar items include the keyboard shortcut. See `CONTRIBUTING.md`
for the PR checklist rule.

Engine knobs read their tooltip from `engine.paramHelp[paramKey]`,
plumbed automatically by `SoundEditor`. New engines populate
`paramHelp` alongside `defaultParams`. FX-panel and Dynamics-panel
knobs use inline `.tooltip(...)` at the call site since they aren't
engine-bound.
```

## Tests

No new tests. SwiftUI's `.help(...)` (and our `.tooltip(...)`) is
presentational; no behavioural surface to test. The CONTRIBUTING.md
rule is the enforcement mechanism for future coverage. Manual hover
verification covers the initial pass.

## Migration

- All 6 existing `.help(...)` call sites become `.tooltip(...)`. Single
  grep + replace.
- Pre-feature presets and pre-feature builds load unchanged. The
  preference defaults to `true` so existing users get tooltips on
  first launch -- they can disable in Preferences.

## Out of scope (recap)

- Tier 4 (step cells, fader, pan dial).
- Localization.
- Visual styling of tooltips.
- Auto-generating help text from `SYNTH_ENGINES.md` at build time.
- Tooltip delay / duration preferences.
- Sanity tests for `paramHelp` coverage.
