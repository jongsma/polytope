# UI Guidelines

Living reference for contributors adding or updating UI in GroovyBox. This document is populated incrementally as v0.7 work lands; sections marked *To be captured during redesign* will be filled in as we make the decisions, not speculated about up front.

When you add or change UI, do two things:

1. Check this document for the relevant rule. If one exists, follow it.
2. If your change establishes a new convention (a new control pattern, a spacing value you reused three times, an accessibility behaviour), add it here in the same PR.

The goal is that a new contributor can implement a consistent panel without asking, and a reviewer has something concrete to check against.

---

## Design principles

GroovyBox is a native macOS application. Its visual language follows Apple's Human Interface Guidelines by default. The app was originally designed around a Catppuccin Mocha palette; as of v0.7 that palette is demoted to an opt-in theme and the default chrome follows the OS.

Core principles:

- **Native first.** Prefer stock SwiftUI controls (`Slider`, `Toggle`, `Picker`, `Button` with `.bordered` / `.borderedProminent` styles) over custom shapes. A custom control needs a concrete reason -- a standard control could not express the parameter, or the standard control fought the audio workflow.
- **Follow the OS.** Light and dark appearance are driven by the system. Surfaces, text, and chrome use semantic colours (`Color.primary`, `Color.secondary`, `Color.windowBackground`, materials) so the app tracks the user's appearance choice without our intervention.
- **Liquid Glass where available.** On macOS 26+, translucent surfaces use Liquid Glass (`.glassEffect` and related APIs). On macOS 14/15 we fall back to `.regularMaterial` / `.ultraThinMaterial`. Gate the newer APIs with `@available(macOS 26, *)`; never branch on OS version inside audio code.
- **Theme as accent, not as chrome.** The theme switcher (System, Catppuccin Latte, Frappé, Macchiato, Mocha) only overrides accent colour and per-track lane colours. It does not repaint window chrome, backgrounds, or materials. That keeps the app feeling native regardless of theme.
- **No hard-coded hex in views.** All colours come from the theme system. Every `Color(hex: "...")` in a SwiftUI view is a bug to be fixed.

---

## Colour tokens

Two tiers: **semantic** (OS-driven) and **thematic** (theme-driven).

### Semantic tokens (always OS-driven)

Use for every surface, label, divider, and neutral state. Flip automatically between light and dark mode. Never hard-code a hex value in a view -- every `Color(hex: "...")` call in a SwiftUI view is a bug.

| Purpose | Token |
| --- | --- |
| Window background | `Color(nsColor: .windowBackgroundColor)` |
| Panel / card fill | `.regularMaterial` (default), `.thickMaterial`, `.ultraThinMaterial`, or `.glassEffect` on macOS 26+ |
| Empty step cell fill | `Color.primary.opacity(0.08)` |
| Empty beat-aligned step cell (4/4 emphasis) | `Color.primary.opacity(0.16)` |
| Beat-group background accent (row strip) | `Color.secondary.opacity(0.06)` |
| Primary label | `Color.primary` |
| Secondary label | `Color.secondary` |
| Tertiary / disabled label | `Color.secondary.opacity(0.6)` |
| Divider | `Divider()` or `Color.secondary.opacity(0.2)` |
| Destructive action (when not themed) | `Color.red` |

Chrome opacities: use `Color.primary.opacity(0.08)` for empty step cells and `Color.primary.opacity(0.16)` for 4/4 beat emphasis. `Color.primary` adapts to the OS appearance (white in dark mode, black in light mode), so opacities yield symmetric visibility. Use `Color.secondary.opacity(0.06)` for full-row background strips where a subtler accent is desired.

### Thematic tokens (theme-driven)

Read from `@Environment(\.theme) var theme` and use the matching property. The `Theme` struct exposes:

- `theme.accent` -- primary app tint
- `theme.destructive` -- delete / stop / negative actions (currently used for the playing state of the transport play button; acceptable carry-over, revisit when a future `alert` / `recording` token is added)
- `theme.kick` / `.snare` / `.hihat` / `.openhat` / `.clap` / `.bass` -- per-track lane colours
- `theme.trackColor(trackId)` -- convenience lookup by the string id used in `Const.tracks`

#### Foreground contrast on themed fills

Across all current theme variants, every track colour and `theme.bass` / `theme.destructive` is a light-family pastel. When a foreground sits on top of one of those fills (selected-track chip label, play-button icon, etc.), use hard-coded `.black` rather than an adaptive token. `Color(nsColor: .windowBackgroundColor)` resolves to near-white in OS light mode, which produces near-white-on-pastel and fails WCAG AA contrast.

Do not introduce a `Theme.contrastColor(for:)` helper until either a third site needs this rule, or a variant ships with dark-family track colours where the rule flips. With two sites (`TrackRow` selected chip, `TransportBar` play-button icon) the hard-code is simpler.

### Theme system

The active theme is stored under the `@AppStorage` key `com.tonefreak.groovybox.preferences.theme` as a `ThemeVariant.rawValue` string. The app root reads it, constructs a `Theme`, and injects it through the environment:

```swift
// GroovyBoxApp.swift
.environment(\.theme, selectedVariant.makeTheme())
```

Views consume it:

```swift
struct MyPanel: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Circle().fill(theme.accent)
    }
}
```

Previews pin a variant:

```swift
#Preview("Mocha") {
    MyPanel()
        .environment(\.theme, ThemeVariant.catppuccinMocha.makeTheme())
}
```

#### When to subscribe to the environment vs pass a `Color` parameter

A view that renders a thematic token reads `@Environment(\.theme)` directly. For leaf views that render in a tight loop (many instances per frame), prefer receiving the resolved colour as a `color: Color` parameter from the parent. The current canonical example is `MultiStepCell`: its parent `TrackRow` reads `@Environment(\.theme)` once per row, resolves `theme.trackColor(track)`, and passes the `Color` down into each of 16 step cells per track. This keeps the dependency graph small and the leaf view previewable without environment scaffolding.

#### Theme switcher styling decisions

A few choices made during Task 8 (TransportBar migration) worth recording so future contributors do not "fix" them:

- **Play button uses `theme.bass` (idle) and `theme.destructive` (playing), not `theme.accent`.** Carry-over from the drum-machine "transport green" convention; distinct from the rest of the interface so the primary transport control reads as its own object, not a tinted pill.
- **Master-volume slider uses `.tint(.secondary)`, not `theme.accent`.** The volume pill lives inside a chrome cluster (speaker icon + slider) that reads as one semantic unit with the surrounding SAVE / OPEN / EXPORT / Groove pills. Tinting it to the theme accent breaks that cohesion.
- **Logotype uses `theme.accent`.** This IS the primary "app personality" signal and should always follow the selected theme.

### Five variants ship

- **System** (default) -- `Color.accentColor` plus stock SwiftUI named colours (`.orange`, `.yellow`, `.cyan`, `.blue`, `.purple`, `.green`).
- **Catppuccin Latte** -- light-mode palette.
- **Catppuccin Frappé** -- darker warm palette.
- **Catppuccin Macchiato** -- cooler darker palette.
- **Catppuccin Mocha** -- darkest / highest contrast (the pre-v0.7 default).

The theme only overrides accent and track colours; chrome (backgrounds, text, materials) always comes from semantic system tokens.

### Legacy `GroovyTheme`

`Sources/GroovyBox/Theme/GroovyTheme.swift` is legacy. It stays in place while v0.7 sub-projects migrate panel by panel. New code and redesigned panels use `@Environment(\.theme)` exclusively. The last view migration deletes `GroovyTheme.swift` entirely.

The `GroovyTheme.mono(size:weight:)` font helper is NOT legacy -- typography is a separate v0.7 sub-project and still uses this helper. Only the colour constants are legacy.

---

## Typography

*To be captured during v0.7 redesign.*

Direction: define semantic tiers (`title`, `section`, `control`, `value`, `caption`, `monoValue`) and map them to sizes via `@ScaledMetric` so Dynamic Type scales the UI. The 16-step grid stays fixed-pitch by design; everything else scales. Today all text goes through `GroovyTheme.mono(size:weight:)` -- that helper will be replaced by semantic modifiers.

---

## Control patterns

*To be captured during v0.7 redesign.*

The decision we need to make per parameter: knob vs slider vs stepper vs menu vs toggle. Rough direction:

- Continuous audio parameters (gain, pan, filter cutoff, time) -- SwiftUI `Slider`, unless the musician interaction benefits from circular drag (TBD per-control).
- Discrete enumerations (algorithm pickers, tape speed, saturation core) -- `Picker` with `.menu` style.
- On/off (mute, solo, bypass, expert mode) -- `Toggle` with `.switch` or `.button` style as appropriate.
- Numeric with units (BPM) -- editable `TextField` with stepper, not a knob.

The custom `KnobView` stays available for controls where circular drag is genuinely better, but it should become the exception, not the rule.

---

## Spacing grid

*To be captured during v0.7 redesign.*

Direction: adopt a 4 pt grid with named tokens (`Spacing.xs`, `.sm`, `.md`, `.lg`, `.xl`). Scale padding via `@ScaledMetric`. Audit current views and replace ad-hoc `.padding(n)` calls.

---

## Section and panel layouts

*To be captured during v0.7 redesign.*

Wireframes and layout rules for:

- Transport bar (toolbar vs in-window).
- Sequencer grid (fixed pitch, track list on the left).
- Editor panel (inspector vs sheet vs inline).
- Mixer panel (global, moves out of editor into the transport area).
- FX panel (collapsible effect groups).
- Preferences window (standard sections).

The **Mixer window** (`Sources/GroovyBox/Views/Mixer/MixerWindow.swift`) is the reference example of the v0.7 visual language: a standalone `Window` scene with `.regularMaterial` chrome, `@Environment(\.theme)` for accent / track colours, and semantic system colours (`Color.primary` / `Color.secondary`) for neutrals. Mixer meters deliberately use stock `Color.green` / `.yellow` / `.red` rather than theme tokens so "red means clip" regardless of theme variant. New panel designs should follow its pattern unless there's a concrete reason to diverge.

---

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

- `Escape` -- close the topmost overlay. Cascade: Export sheet > Editor panel > no-op. Both close branches set `gridFocused = true` to re-arm grid keyboard after the overlay closes. OS-modal panels (`NSOpenPanel` / `NSSavePanel`) handle Escape themselves before the cascade sees it.

When adding a new shortcut:

1. Prefer `.keyboardShortcut(_:modifiers:)` on an existing `Button` so the shortcut auto-respects the SwiftUI focus chain.
2. Use `.onKeyPress` only when the behaviour does not correspond to a visible button (e.g. navigation, cascade dismissal).
3. Plain-key shortcuts (no modifier) are reserved for transport and navigation. Everything else needs `Cmd` or `Cmd+Shift`.
4. Register grid-scoped shortcuts behind `@FocusState` so they do not fire when focus is in the editor panel or a text field.

Use `.defaultFocus(_:value:)` to establish the initial focus target on window appearance -- the primary editing surface (the sequencer grid) is the default focus target for this app.

---

## Per-track vs master state

Two state lifetimes live in the UI:

- **Per-track state** (engine, step pattern, per-track FX, rename, mute, solo, level, pan) lives in `PatternView.pending` (the observable projection) and per-track dictionaries on `PatternView`. It serializes into `.groovy` presets.
- **Master-bus state** (compressor, saturation, limiter, master volume) lives as `@State` on the master panel views and is owned by `SequencerEngine`. It serializes as the master chain of the preset.

Rules:

- New per-track controls must bind to `patternView.pending` or a per-track dict, never to `@State` on a row view. State bled across tracks once before (see `Done (post-v0.5)` in `TODO.md`); do not re-introduce it.
- Master controls stay `@State` on the master view. They do not belong in per-track view state.
- UI writes go to `pending`; the audio thread swaps `activePattern` at the next step boundary.

---

## Examples

Right/wrong pairs captured from real PRs.

### Themed accent

**Wrong:**

```swift
Circle().fill(GroovyTheme.accent)
```

**Right:**

```swift
struct PlayButton: View {
    @Environment(\.theme) private var theme
    var body: some View {
        Circle().fill(theme.accent)
    }
}
```

`GroovyTheme.accent` is a hard-coded Catppuccin Mocha hex. `theme.accent` follows the user's chosen theme and picks up `Color.accentColor` under the default System theme.

### Panel background

**Wrong:**

```swift
.background(GroovyTheme.mantle)
```

**Right:**

```swift
.background(.regularMaterial)
```

Chrome neutrals are semantic -- they follow OS light/dark, not the theme.

### Foreground contrast on a themed fill

**Wrong:**

```swift
// Inside a chip filled with trackColor (a light-family pastel)
Text(label).foregroundStyle(Color(nsColor: .windowBackgroundColor))
```

**Right:**

```swift
Text(label).foregroundStyle(.black)
```

`windowBackgroundColor` resolves to near-white in OS light mode, producing near-white-on-pastel (WCAG AA fail). All current theme variants use light-family pastels for track colours + bass + destructive, so dark foreground is correct regardless of OS appearance.

### Leaf view in a hot loop

**Wrong:**

```swift
struct StepCell: View {
    @Environment(\.theme) private var theme  // re-subscribed per cell
    let track: String
    var body: some View {
        Rectangle().fill(theme.trackColor(track))
    }
}
```

**Right:**

```swift
// Parent (TrackRow) reads the environment once and passes the colour down.
struct StepCell: View {
    let color: Color  // supplied by parent
    var body: some View {
        Rectangle().fill(color)
    }
}
```

Keeps the dependency graph small for views that render many instances per frame (16 step cells × 6 tracks).

More right/wrong pairs land here as the v0.7 sub-projects run.

---

## Status

v0.7 is in progress. Sections marked *To be captured during v0.7 redesign* are intentionally empty and will be populated as those redesigns land. If you are the first person to redesign a panel or add a control in a new pattern, you are also the person who fills in the corresponding section.
