# Native Theme Foundation -- Design

**Date:** 2026-04-20
**Status:** Proposed (foundation PR for v0.7)
**Related:** `TODO.md` v0.7, `docs/UI_GUIDELINES.md`

---

## Purpose

Replace the static `GroovyTheme` enum (hard-coded Catppuccin Mocha hex constants) with a runtime-switchable theme system backed by SwiftUI `@Environment`. The default theme ("System") follows Apple HIG semantic colours and system accent; Catppuccin variants (Latte, Frappé, Macchiato, Mocha) become opt-in themes selectable in Preferences.

This is the **foundation PR** for v0.7's Native UI + Liquid Glass direction. It unblocks all subsequent UI sub-projects by giving them a theming API to consume.

## Brainstorming outcomes

Decisions made during brainstorming before this spec was written:

- **Visual identity:** V1 Pure HIG. Stock Apple system colours for track lanes (`.orange`, `.yellow`, `.cyan`, `.blue`, `.purple`, `.green`), `Color.accentColor` for app tint, standard window materials. See `.superpowers/brainstorm/<session>/content/system-theme-direction.html` for the mockup.
- **Code architecture:** Option A, SwiftUI environment injection. `Theme` struct, propagated via `@Environment(\.theme)`. Root view applies the theme based on `@AppStorage` preference.
- **Migration strategy:** Option C, foundation + core views. This PR migrates the primary app surfaces; remaining panels migrate inside their respective v0.7 sub-project PRs.

## Non-goals

This PR deliberately does not:

- Design or ship the Preferences window (own v0.7 sub-project). It exposes the theme selection via `@AppStorage` only; the picker UI comes with the preferences window PR.
- Migrate `FXPanel`, `MixerPanel`, `SoundEditor`, `KnobView`, `BassPitchEditor`, `BPMControl`, `AlgorithmPicker`, `DynamicsPanel`, or any `AlgorithmControls/*` view. Those stay on the existing `GroovyTheme` static constants (Catppuccin Mocha) until their sub-project redesigns them. Until that migration, those panels will not respond to theme switching.
- Replace `GroovyTheme.mono(size:weight:)`. The typography refactor is its own v0.7 sub-project.
- Touch Liquid Glass surface material choices -- those are governed by `.toolbar` / `.inspector` / `.glassEffect` usage in later Structure PRs. This PR is about colour tokens only.
- Re-do custom vs stock controls (Slider vs KnobView). Pure theming here.

## Architecture

### The `Theme` type

A value type owned by the environment, built from a `ThemeVariant`:

```swift
struct Theme: Equatable {
    let variant: ThemeVariant

    // Thematic tokens -- theme-driven, override system appearance.
    // Chrome neutrals (surfaces, text, dividers, empty step cells) are NOT
    // in this struct -- they are semantic system colours so themes only
    // override accent identity, not the full chrome.
    let accent: Color
    let destructive: Color
    let kick: Color
    let snare: Color
    let hihat: Color
    let openhat: Color
    let clap: Color
    let bass: Color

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
}
```

### The `ThemeVariant` enum

```swift
enum ThemeVariant: String, CaseIterable, Codable, Identifiable {
    case system
    case catppuccinLatte
    case catppuccinFrappe
    case catppuccinMacchiato
    case catppuccinMocha

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:             return "System"
        case .catppuccinLatte:    return "Catppuccin Latte"
        case .catppuccinFrappe:   return "Catppuccin Frappé"
        case .catppuccinMacchiato: return "Catppuccin Macchiato"
        case .catppuccinMocha:    return "Catppuccin Mocha"
        }
    }

    func makeTheme() -> Theme { /* palette table below */ }
}
```

### Environment wiring

Traditional `EnvironmentKey` pattern (not `@Entry`, which requires macOS 15; this project targets macOS 14):

```swift
private struct ThemeEnvironmentKey: EnvironmentKey {
    static let defaultValue: Theme = ThemeVariant.system.makeTheme()
}

extension EnvironmentValues {
    var theme: Theme {
        get { self[ThemeEnvironmentKey.self] }
        set { self[ThemeEnvironmentKey.self] = newValue }
    }
}
```

`GroovyBoxApp` reads `@AppStorage("com.tonefreak.groovybox.preferences.theme")` (storing a `ThemeVariant.rawValue` string), derives the `Theme`, and applies it at the root:

```swift
.environment(\.theme, selectedVariant.makeTheme())
```

Views consume it:

```swift
struct TrackRow: View {
    @Environment(\.theme) private var theme
    let trackId: String
    var body: some View {
        RoundedRectangle(cornerRadius: 3)
            .fill(theme.trackColor(trackId))
    }
}
```

Previews pin a variant explicitly:

```swift
#Preview("Mocha") {
    TrackRow(trackId: "kick")
        .environment(\.theme, ThemeVariant.catppuccinMocha.makeTheme())
}
```

## Palette definitions

### Semantic tokens (always OS-driven, not in `Theme`)

These come from SwiftUI / AppKit system colours directly. Every view uses them regardless of theme. Each row lists the old `GroovyTheme` constant that gets replaced so the migration is mechanical.

| Purpose | New token | Replaces |
| --- | --- | --- |
| Window background | `Color(nsColor: .windowBackgroundColor)` | `GroovyTheme.base`, `GroovyTheme.crust` |
| Panel / card fill | `.regularMaterial` / `.thickMaterial` | `GroovyTheme.mantle`, `GroovyTheme.surface1`, `GroovyTheme.surface2` |
| Empty step cell fill | `Color(nsColor: .controlBackgroundColor)` | `GroovyTheme.padInactive` |
| Empty beat-aligned step cell (4/4 emphasis) | `Color(nsColor: .controlBackgroundColor).opacity(0.6)` or `Color.secondary.opacity(0.12)` | `GroovyTheme.padBeat` |
| Beat-group background accent | `Color.secondary.opacity(0.06)` | `GroovyTheme.surface0` |
| Primary label | `Color.primary` | `GroovyTheme.text` |
| Secondary label | `Color.secondary` | `GroovyTheme.subtext0`, `GroovyTheme.subtext1` |
| Tertiary / disabled label | `Color.secondary.opacity(0.6)` | `GroovyTheme.overlay0`, `GroovyTheme.overlay1` |
| Divider | `Divider()` or `Color.secondary.opacity(0.2)` | (ad-hoc) |

The chrome-neutral opacity values above are starting points and may be tweaked during the core-view migration to visually match the previous appearance under the System theme.

### Thematic tokens per variant

#### System (default)

Follows Apple HIG and system accent. Adapts light/dark automatically.

| Token | Value |
| --- | --- |
| accent | `Color.accentColor` |
| destructive | `Color.red` |
| kick | `Color.orange` |
| snare | `Color.yellow` |
| hihat | `Color.cyan` |
| openhat | `Color.blue` |
| clap | `Color.purple` |
| bass | `Color.green` |

#### Catppuccin Mocha (the pre-v0.7 look, preserved)

| Token | Hex |
| --- | --- |
| accent | `#fab387` (peach) |
| destructive | `#f38ba8` (red) |
| kick | `#fab387` (peach) |
| snare | `#f9e2af` (yellow) |
| hihat | `#89dceb` (sky) |
| openhat | `#74c7ec` (sapphire) |
| clap | `#cba6f7` (mauve) |
| bass | `#a6e3a1` (green) |

#### Catppuccin Macchiato

| Token | Hex |
| --- | --- |
| accent | `#f5a97f` |
| destructive | `#ed8796` |
| kick | `#f5a97f` |
| snare | `#eed49f` |
| hihat | `#91d7e3` |
| openhat | `#7dc4e4` |
| clap | `#c6a0f6` |
| bass | `#a6da95` |

#### Catppuccin Frappé

| Token | Hex |
| --- | --- |
| accent | `#ef9f76` |
| destructive | `#e78284` |
| kick | `#ef9f76` |
| snare | `#e5c890` |
| hihat | `#99d1db` |
| openhat | `#85c1dc` |
| clap | `#ca9ee6` |
| bass | `#a6d189` |

#### Catppuccin Latte (light-mode variant)

| Token | Hex |
| --- | --- |
| accent | `#fe640b` |
| destructive | `#d20f39` |
| kick | `#fe640b` |
| snare | `#df8e1d` |
| hihat | `#04a5e5` |
| openhat | `#209fb5` |
| clap | `#8839ef` |
| bass | `#40a02b` |

## Preferences integration

- Storage key: `com.tonefreak.groovybox.preferences.theme`, type `String` (stores `ThemeVariant.rawValue`)
- Default: `"system"`
- Access in app root: `@AppStorage(UserDefaults key) private var themeRawValue: String = "system"`
- Theme picker UI is **not** part of this PR. The full Preferences window is a later v0.7 sub-project. This PR adds a temporary `View > Theme` submenu via `CommandGroup(replacing: .sidebar)` in `GroovyBoxApp.swift` with one menu item per `ThemeVariant.allCases`, so the theme plumbing can be exercised end-to-end before the preferences window exists. The submenu is removed when the preferences window ships.

## View migrations in this PR

Only these views are migrated to `@Environment(\.theme)` and have their `GroovyTheme.*` references replaced:

1. `GroovyBoxApp.swift` -- applies `.environment(\.theme, ...)` at root, binds `@AppStorage` -> variant.
2. `ContentView.swift` -- background, any direct GroovyTheme reads.
3. `SequencerGrid.swift` -- step cells, active/playing/inactive colours, track accents.
4. `TrackRow.swift` -- track label colour, per-track accent.
5. `TransportBar.swift` -- play button tint, BPM label, separators.

All other views (`FXPanel`, `MixerPanel`, `SoundEditor`, `KnobView`, `BassPitchEditor`, `BPMControl`, `AlgorithmPicker`, `DynamicsPanel`, `AlgorithmControls/*`) stay on `GroovyTheme` constants until their own v0.7 sub-project touches them.

## Legacy plan for `GroovyTheme`

`GroovyTheme` is **not deleted** in this PR. It stays in place with its existing hex constants (Catppuccin Mocha) so the not-yet-migrated views keep rendering unchanged throughout v0.7.

No `@available(*, deprecated, ...)` annotations are added. Rationale: annotating every constant would generate ~190 warning sites across the 22 un-migrated files during v0.7, drowning out real warnings that matter for the audio and DSP work happening in parallel. Contributors are signposted off the old API through `docs/UI_GUIDELINES.md` (which says new code uses `@Environment(\.theme)`) and through the v0.7 migration checklist in `TODO.md`.

A cleanup bullet tracks the final deletion: when the last v0.7 sub-project PR migrates the last view, it deletes `Sources/GroovyBox/Theme/GroovyTheme.swift` in the same PR. This is recorded as a v0.7 completion item in `TODO.md` so it is not lost.

The `GroovyTheme.mono(size:weight:)` font helper is untouched -- it has no colour semantics and the typography refactor is a separate v0.7 sub-project.

## Testing

1. **Unit tests (`Tests/GroovyBoxTests/ThemeTests.swift`)**
   - Every `ThemeVariant` case produces a non-default `Theme`.
   - `System` variant's accent resolves to `Color.accentColor`.
   - Catppuccin variant hex values match the tables above (compare resolved `CGColor` component floats within a small epsilon).
   - `Theme.trackColor(_:)` returns distinct colours for `kick`, `snare`, `hihat`, `openhat`, `clap`, `bass`; falls back to `accent` for unknown ids.

2. **Preview coverage** -- deferred for this PR. The four migrated views (`ContentView`, `SequencerGrid`, `TrackRow`, `TransportBar`) all depend on `PatternView` and `SequencerEngine` state, and there are no preview fixtures in the codebase yet. Building those fixtures is its own small scope and belongs in a later v0.7 sub-project that migrates a self-contained view (e.g. `KnobView`). The environment-injection API supports previews out of the box (`.environment(\.theme, ThemeVariant.catppuccinMocha.makeTheme())`); this PR establishes the API without the first usage.

3. **Manual verification** -- launch app, use debug menu to switch through the five variants, confirm the four migrated views repaint correctly and the un-migrated views stay Mocha (expected).

## Documentation updates in this PR

- `docs/UI_GUIDELINES.md`: replace the "Colour tokens" placeholder content with the concrete tables from this doc's *Palette definitions* section; replace the "Theme system" directional text with the actual API (how to read the environment, how to register a new palette, the deprecation state). Add a right/wrong example to the *Examples* section: "Don't call `GroovyTheme.accent`; do read `@Environment(\.theme) var theme` and use `theme.accent`."
- `CONTRIBUTING.md`: add a "How to add a new theme variant" subsection under Code Style, short -- add a case to `ThemeVariant`, fill in `makeTheme()`, add a test row.
- `TODO.md`: under v0.7 Native UI refresh, add a `[x]` for "Introduce Theme environment + System / Catppuccin palettes + migrate core views" (the foundation sub-task) once shipped.

## Risk and mitigations

| Risk | Mitigation |
| --- | --- |
| Mixed state during v0.7 (some views themed, some Mocha-locked) is confusing to users experimenting with the theme switcher. | Preferences window (when built) shows a "Theme switching applies to core surfaces now; panel-level theming rolls out across v0.7 sub-projects" note next to the picker until migration completes. |
| `Color.accentColor` behaves differently across macOS versions (14 vs 15 vs 26). | System variant is the default and it is the user's explicit choice to follow the OS. Catppuccin variants hard-code accent hexes so they are OS-version-stable. |
| @Environment key collisions with other sub-projects' environments. | Use a unique, namespaced key name (`theme`). No other v0.7 sub-project should take this name. |
| GroovyTheme constants diverge from `Theme.mocha` over time. | Deprecation warnings push contributors off the old API; the last-view migration deletes `GroovyTheme` entirely, removing the divergence risk at source. |

## Out of scope (explicit)

Everything else in the v0.7 TODO section. Named specifically so there is no ambiguity:

- Preferences window
- Theme picker UI
- Sidebar / NavigationSplitView
- Inspector for editor panel
- Toolbar for transport
- MIX panel move
- Mute/solo buttons
- Custom per-track colour overrides
- Knob value display
- Pitch editor UX
- Engine picker tonal/percussion indicator
- Track rename hit target
- Collapsible FX sections
- Stutter division label
- Typography tiers / `@ScaledMetric` adoption
- Spacing grid tokens
- Dynamic Type passes
- Keyboard shortcuts
- Focus management
- Expert mode toggle

Each gets its own design doc when we brainstorm it.
