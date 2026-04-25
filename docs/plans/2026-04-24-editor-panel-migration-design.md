# Editor Panel Theme Migration -- Design

**Date:** 2026-04-24
**Status:** Proposed (v0.7 sub-project)
**Related:** `TODO.md` v0.7 "Migrate remaining views to @Environment(\\.theme)"; `docs/plans/2026-04-20-native-theme-foundation-design.md`; `docs/plans/2026-04-21-mixer-window-design.md`; `docs/UI_GUIDELINES.md`

---

## Purpose

Migrate the editor panel sub-tree -- `EditorPanel`, `SoundEditor`, `FXPanel`, `DynamicsPanel`, `BassPitchEditor`, `BPMControl`, `KnobView`, `AlgorithmPicker`, and nine `AlgorithmControls/*` views -- off the legacy `GroovyTheme.*` colour constants and onto the new theme system (`@Environment(\.theme)` + semantic system colours). This is the largest remaining chunk of v0.7 visual debt: 162 colour references across 17 files, with `FXPanel` alone accounting for 81.

When this lands, theme switching fully round-trips across the entire editor panel surface. Catppuccin variants get their signature layered chrome look (base / mantle / crust), and the rename-pill affordance that was parked on Day 1 of the theme foundation finally ships.

## Brainstorming outcomes

Decisions captured during brainstorming before this spec was written:

- **Theme struct grows by two fields:** `mantle: Color` and `crust: Color`. Catppuccin variants get their canonical hexes; System maps them to adaptive `Color.secondary.opacity(...)` values.
- **Scope: 17 files** (everything in the editor panel subtree). `ExportView` migration is deferred to its own follow-up PR because it is a modal sheet, conceptually not part of the editor panel.
- **Rename pill ships here.** The Day 1 Color.primary.opacity(0.08) hover affordance gets restored; it works correctly once `SoundEditor` chrome is themed.
- **`GroovyTheme.swift` is NOT deleted** in this PR. `ExportView` still references it. Deletion moves to the ExportView migration follow-up.
- **`Color(hex:)` extension stays in `GroovyTheme.swift` for now.** Relocates when `GroovyTheme.swift` is actually deleted.
- **Out of scope:** collapsible FX sections, always-show-selected delay/reverb type, KnobView → SwiftUI Slider replacement, editor panel `.inspector` adoption, typography refactor (`GroovyTheme.mono` stays), layout changes, control-pattern changes.

## Non-goals

Explicitly NOT in this PR:

- `ExportView` migration -- separate follow-up (~13 colour refs).
- Deletion of `Sources/GroovyBox/Theme/GroovyTheme.swift`.
- Relocation of the `Color(hex:)` extension.
- Removal of the temporary `View > Theme` debug menu (stays until Preferences ships).
- Typography migration. Every `GroovyTheme.mono(size:weight:)` call stays untouched; the typography refactor is a separate v0.7 sub-project.
- Any layout restructuring (panel ordering, tab layout, knob size, row spacing, etc.).
- Any stock-control replacement (KnobView stays a custom control; Sliders, Pickers, Buttons keep their current styles).
- New UI features. Rename pill is the only net-new visual; it's a previously-specced feature unblocking now that themed chrome is available.

## Theme struct additions

Two new stored `Color` properties on `Theme`:

```swift
struct Theme: Equatable, Sendable {
    // ...existing fields: variant, accent, destructive, kick, snare, hihat,
    //   openhat, clap, bass, preferredColorScheme, background
    let mantle: Color
    let crust: Color
    // ...
}
```

Design intent:

- **`background`** (existing): outermost window / primary panel backdrop.
- **`mantle`**: one layer deeper. Secondary panel fills, nested card backgrounds, the filled area under a tab bar, toolbar strips. Roughly "background - 1 shade."
- **`crust`**: two layers deeper. Deepest chrome. Pressed-state button fills, inset text fields, the darkest surface visible. Roughly "background - 2 shades."

### Per-variant values

| Variant | `background` (existing) | `mantle` (new) | `crust` (new) |
| --- | --- | --- | --- |
| System | `Color(nsColor: .windowBackgroundColor)` | `Color.secondary.opacity(0.08)` | `Color.secondary.opacity(0.15)` |
| Latte | `#eff1f5` | `#e6e9ef` | `#dce0e8` |
| Frappé | `#303446` | `#292c3c` | `#232634` |
| Macchiato | `#24273a` | `#1e2030` | `#181926` |
| Mocha | `#1e1e2e` | `#181825` | `#11111b` |

System uses adaptive secondary opacities because there is no standard macOS semantic colour for "one or two shades deeper than window bg." The secondary-opacity values adapt automatically between light and dark OS appearance, giving a subtle layered effect without a custom colour table.

Catppuccin variants use the canonical mantle / crust hexes from the Catppuccin palette spec (same source as the `background` hexes from the mixer PR).

### Tests

New tests in `Tests/GroovyBoxTests/ThemeTests.swift`:

```swift
@Test("Catppuccin mantle hexes match canonical values")
func catppuccinMantles() {
    #expect(ThemeVariant.catppuccinLatte.makeTheme().mantle == Color(hex: "e6e9ef"))
    #expect(ThemeVariant.catppuccinFrappe.makeTheme().mantle == Color(hex: "292c3c"))
    #expect(ThemeVariant.catppuccinMacchiato.makeTheme().mantle == Color(hex: "1e2030"))
    #expect(ThemeVariant.catppuccinMocha.makeTheme().mantle == Color(hex: "181825"))
}

@Test("Catppuccin crust hexes match canonical values")
func catppuccinCrusts() {
    #expect(ThemeVariant.catppuccinLatte.makeTheme().crust == Color(hex: "dce0e8"))
    #expect(ThemeVariant.catppuccinFrappe.makeTheme().crust == Color(hex: "232634"))
    #expect(ThemeVariant.catppuccinMacchiato.makeTheme().crust == Color(hex: "181926"))
    #expect(ThemeVariant.catppuccinMocha.makeTheme().crust == Color(hex: "11111b"))
}
```

## Token migration map

Full mapping from legacy `GroovyTheme.*` colour constants to the new theme system. Every migrated view follows this table.

### Neutral chrome tokens (semantic / themed)

| Legacy `GroovyTheme` | New |
| --- | --- |
| `.base` | `theme.background` |
| `.crust` | `theme.background` (it's Catppuccin's "darkest global" = their background) |
| `.mantle` | `theme.mantle` |
| `.surface0` | `theme.crust` (used as pill fills / nested chrome in panels) |
| `.surface1` | `theme.mantle` (slight variants of the mantle layer) |
| `.surface2` | `theme.mantle` (slight variants of the mantle layer) |
| `.padInactive` | `Color.primary.opacity(0.08)` (already semantic per UI_GUIDELINES) |
| `.padBeat` | `Color.primary.opacity(0.16)` (already semantic) |
| `.text` | `Color.primary` |
| `.subtext0` | `Color.secondary` |
| `.subtext1` | `Color.secondary` |
| `.overlay0` | `Color.secondary.opacity(0.6)` |
| `.overlay1` | `Color.secondary.opacity(0.6)` |

### Thematic tokens (via `theme`)

| Legacy | New |
| --- | --- |
| `.accent` | `theme.accent` |
| `.destructive` | `theme.destructive` |
| `.kick` | `theme.kick` (or `theme.trackColor("kick")`) |
| `.snare` | `theme.snare` (or `theme.trackColor("snare")`) |
| `.hihat` / `.openhat` / `.clap` / `.bass` | analogous |
| `.trackColor(track)` | `theme.trackColor(track)` |

### Font helper (stays untouched)

`GroovyTheme.mono(size:weight:)` is NOT migrated. Typography refactor is a separate sub-project. Every `.font(GroovyTheme.mono(...))` call is preserved as-is.

### Tricky mapping notes

- **`surface0` → `crust`**: `surface0` in Catppuccin is actually *lighter* than `mantle` (it's the first "on top of base" layer). But in practice the codebase uses `surface0` as a darker pill fill on top of `mantle` backgrounds -- functioning as nested chrome. For the migration, mapping it to `theme.crust` (darker than mantle) preserves the visual "stepping down" behaviour. Catppuccin purists may want to revisit in a polish pass.

- **`surface1`, `surface2` → `mantle`**: these are rarely used and function as subtle mantle variants. Collapsing to `theme.mantle` is acceptable; if a specific site needs differentiation, we can split later.

- **Pad cells (`padInactive` / `padBeat`)**: already semantic per the theme foundation PR. No change from the current ContentView / SequencerGrid migration.

### Pattern for use in views

Views that render thematic tokens subscribe to the environment:

```swift
struct EditorPanel: View {
    @Environment(\.theme) private var theme
    // ...
    var body: some View {
        VStack {
            // ...
        }
        .background(theme.background)
    }
}
```

Leaf views rendered in a hot loop (many per frame) receive resolved `Color` parameters rather than subscribing to the environment -- same pattern as `MultiStepCell`. The only candidate in this PR is `KnobView`; its `color:` parameter is already external, so nothing changes there.

## Per-file scope

Each entry summarises the shape of the migration. The implementation plan breaks them into per-file tasks.

### `Sources/GroovyBox/Views/EditorPanel.swift` (20 refs)

Outer chrome of the bottom-slide editor panel. Uses `.base` / `.mantle` / `.surface0` / `.surface1` heavily for tab bar, section dividers, and the drag-handle area. Uses `.accent` / `.hihat` / `.clap` (thematic) on the tab pill fills. Uses `.overlay0` / `.overlay1` for secondary labels.

Adds `@Environment(\.theme) private var theme`. Replaces tokens per the map. Tab color mapping changes from hard `GroovyTheme.hihat` / `.clap` to `theme.hihat` / `theme.clap` so tab tints follow the theme.

### `Sources/GroovyBox/Views/SoundEditor.swift` (9 refs + rename pill)

Adds `@Environment(\.theme) private var theme`. Replaces colour tokens per the map.

**Rename pill restore:**

Inside the `else` branch of the `editingName` conditional, replace the minimal pre-parked form with:

```swift
} else {
    Button {
        nameText = patternView.displayName(for: track)
        editingName = true
    } label: {
        HStack(spacing: 6) {
            Text(patternView.displayName(for: track))
                .font(GroovyTheme.mono(14, weight: .bold))
                .foregroundStyle(trackColor)
            Image(systemName: "pencil")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 6)
                .fill(renameHovering ? Color.primary.opacity(0.08) : Color.clear)
        )
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Rename track")
    .onHover { renameHovering = $0 }
}
```

Plus `@State private var renameHovering = false` added to the struct's state block. The removal note (`// Rename hit target + hover affordance parked pending editor panel theme migration`) is deleted.

### `Sources/GroovyBox/Views/FXPanel.swift` (81 refs)

The big one. Deep nested sections (Dynamics / Saturation / Tape / Delay / Reverb / etc.), each with a title bar, its own toggle button, knobs, and discrete-parameter menus. Uses `.surface0` / `.padInactive` heavily as pill fills; `.mantle` as section backgrounds; `.overlay0` / `.overlay1` for labels; `.accent` for active toggles; per-track thematic tokens (`.kick` / `.snare` / ...) for track-colour accents on the per-track FX sections.

Adds `@Environment(\.theme) private var theme`. Mechanical token replacement per the map. No structural changes. No new state. The file is long (~1150 lines) but the edits are uniform.

### `Sources/GroovyBox/Views/DynamicsPanel.swift` (15 refs)

Compressor + limiter knobs. Uses `.mantle` / `.surface0` / `.overlay1` / `.accent` / `.destructive`. Mechanical replacement. Adds `@Environment(\.theme) private var theme`.

### `Sources/GroovyBox/Views/BassPitchEditor.swift` (11 refs)

Per-step pitch picker for the bass track. Uses `.bass` / `.padInactive` / `.overlay0` / `.overlay1` / `.accent`. Adds environment. Replaces per the map. `theme.bass` for the track colour references.

### `Sources/GroovyBox/Views/BPMControl.swift` (4 refs)

BPM numeric control in transport. Uses `.text` / `.overlay1` / `.accent` / `.mantle`. Adds environment. Replaces per the map.

### `Sources/GroovyBox/Views/KnobView.swift` (4 refs)

Custom knob. Uses `.surface0` / `.padInactive` (radial gradient for the knob cap) / `.overlay0`. The knob's track colour comes in via a `color: Color` parameter (already external) -- no environment subscription needed. Replaces the chrome tokens per the map.

Because `KnobView` instances appear many times per frame (~20-40 visible knobs in the editor panel at once), the leaf-view-pure-parameter pattern is preserved: chrome uses semantic `Color.secondary.opacity(...)` tokens so the view has no `@Environment(\.theme)` dependency. Catppuccin variants will render knob chrome as semantic secondary rather than themed mantle/crust -- acceptable because the track colour (via the existing `color:` parameter) carries the visual identity.

### `Sources/GroovyBox/Views/AlgorithmPicker.swift` (1 ref)

Tiny file. One `.accent` reference. Replaces with `theme.accent` + adds environment.

### `Sources/GroovyBox/Views/AlgorithmControls/*.swift` (17 refs across 8 files)

Per-algorithm controls (Euclidean, Aksak, Polyrhythm, Phase, Drunk, Golomb, Fibonacci, Cellular, Manual). Each file has 0-7 colour refs. Mechanical replacement.

Files: `AksakControls.swift` (7), `CellularControls.swift` (2), `DrunkControls.swift` (1), `EuclideanControls.swift` (2), `FibonacciControls.swift` (1), `GolombControls.swift` (1), `ManualControls.swift` (1), `PhaseControls.swift` (0 -- no chrome refs, only `.mono` fonts), `PolyrhythmControls.swift` (2).

## Rename pill -- interaction details

Confirming the state-machine pieces that stay unchanged:

- `.onSubmit { ... }` commits on Return (existing).
- `.onKeyPress(.escape) { editingName = false; return .handled }` cancels without save (existing).
- `.onExitCommand { editingName = false }` is the AppKit responder-chain fallback (existing).
- `.onChange(of: nameFieldFocused) { ... commit on blur ... }` commits when focus leaves (existing).

Only the visual -- hit target + hover pill -- is restored. All state machine behaviour stays exactly as it was during the parked state.

## UI_GUIDELINES.md updates

Expand the Thematic tokens section to list `theme.mantle` and `theme.crust`:

```markdown
- `theme.background` -- outermost window / primary panel backdrop.
- `theme.mantle` -- secondary panel fills, nested cards, tab bar backgrounds. One "shade" deeper than `background`.
- `theme.crust` -- deepest chrome. Pressed-state button fills, inset text fields, the darkest surface visible. Two shades deeper than `background`.
```

Add a new right/wrong example under Examples:

```markdown
### Nested panel chrome

**Wrong:**

```swift
.background(GroovyTheme.surface0)   // or Color.secondary.opacity(0.06)
```

**Right:**

```swift
.background(theme.crust)            // for clearly-pronounced nested cards
.background(Color.secondary.opacity(0.06))  // for subtle row strips only
```

Use `theme.crust` when the nested chrome should read as a distinct deeper surface (Catppuccin's signature layered look). Reserve `Color.secondary.opacity(0.06)` for truly subtle accents like beat-group row strips. See the token mapping table in the theme foundation spec for legacy `.surface0` / `.surface1` / `.surface2` translations.
```

Add a line to the Legacy section: after this PR, only `ExportView` references `GroovyTheme`. Deletion is bundled into the ExportView migration.

## TODO.md updates

Exact edits:

1. The sub-bullet currently reading:
   ```
   - [ ] Migrate remaining views to `@Environment(\.theme)` as each v0.7 sub-project touches its panel -- `EditorPanel`, `FXPanel`, `MixerPanel`, `SoundEditor`, `KnobView`, `BassPitchEditor`, `BPMControl`, `AlgorithmPicker`, `DynamicsPanel`, `AlgorithmControls/*`, `ExportView`. Until migrated, these panels stay on legacy `GroovyTheme` constants and do not respond to theme switching.
     - [ ] As part of the `SoundEditor` migration, redo the track-rename hit target + hover affordance...
   ```
   Is ticked at the parent, and the nested sub-bullet is removed (it's done, bundled into this migration). Parent text updated to note the completion and mention that `ExportView` remains as its own follow-up:
   ```
   - [x] Migrate remaining views to `@Environment(\.theme)` -- EditorPanel, SoundEditor (+ rename pill restore), FXPanel, DynamicsPanel, KnobView, BassPitchEditor, BPMControl, AlgorithmPicker, AlgorithmControls/*. Theme switching now fully round-trips across the editor panel. `ExportView` migration + `GroovyTheme.swift` deletion tracked separately below. Spec: `docs/plans/2026-04-24-editor-panel-migration-design.md`.
   ```

2. Update the "Delete `Sources/GroovyBox/Theme/GroovyTheme.swift`" bullet text to mention that it happens alongside the ExportView migration:
   ```
   - [ ] Migrate `ExportView` to `@Environment(\.theme)` and delete `Sources/GroovyBox/Theme/GroovyTheme.swift` -- final cleanup step, bundled into a single PR. The `Color(hex:)` extension relocates into `Theme.swift` (or a small Utilities/ file) first, then GroovyTheme.swift is removed. Also remove the temporary `View > Theme` debug submenu once the preferences window ships.
   ```
   (This replaces the current two bullets: the "Delete GroovyTheme.swift" bullet merges with the implicit ExportView migration that was in the parent list.)

## Testing

- Two new tests in `Tests/GroovyBoxTests/ThemeTests.swift`: Catppuccin mantle/crust hex values (shown above).
- No UI tests (project convention; visual verification is manual).
- Manual smoke test checklist lives in the implementation plan's verification task:
  - Open editor panel in each theme (System / Latte / Frappé / Macchiato / Mocha), in both OS appearances where System is active.
  - Verify every panel (MANUAL tab's algorithm controls, SOUND tab's knobs, FX tab's all sections) renders without legacy Mocha-dark fragments.
  - Verify the rename pill shows on hover, commits on Return, cancels on Escape, commits on click-outside, in all themes.
  - Verify the editor panel cleanly closes (Escape cascade) in all themes.

## Risk and mitigations

| Risk | Mitigation |
| --- | --- |
| Large mechanical migration introduces typos that only show up visually in a specific theme. | Each file gets an isolated build+test check after its migration. Manual smoke test at the end covers all 5 themes × 2 OS appearances for the System one. |
| `surface0` mapping to `theme.crust` changes the visual "depth" of nested chrome compared to the original Catppuccin Mocha look. | Acceptable per brainstorm: the nested-down-shading behaviour is preserved; the absolute shade may shift slightly. Catppuccin purists can revisit in a polish pass. |
| `FXPanel.swift` is ~1150 lines; one large diff is hard to review. | The implementation plan breaks the FXPanel migration into per-section sub-tasks so the diff reads as a sequence of small edits. |
| Rename pill's hover background may still look subtle against `theme.mantle` in Catppuccin Mocha. | `Color.primary.opacity(0.08)` gives ~8% white on dark mantle = a clearly visible but restrained pill. Verified by the same token working on dark-mode semantic chrome in the main window today. |
| Adding 2 Theme fields breaks any external code that constructs a `Theme` via the memberwise init with positional args. | Only `makeTheme()` constructs `Theme`. Tests compare individual properties, not full struct equality. Safe. |
| ExportView continues to reference `GroovyTheme` after this PR -- mixed theming in a rarely-used view. | Documented. Follow-up PR (small, ~13 refs) wraps it up along with `GroovyTheme.swift` deletion. |

## Files touched

### Created
- None

### Modified

- `Sources/GroovyBox/Theme/Theme.swift` -- add `mantle` / `crust` fields + all 5 variant populations.
- `Sources/GroovyBox/Views/EditorPanel.swift`
- `Sources/GroovyBox/Views/SoundEditor.swift` (+ rename pill)
- `Sources/GroovyBox/Views/FXPanel.swift`
- `Sources/GroovyBox/Views/DynamicsPanel.swift`
- `Sources/GroovyBox/Views/BassPitchEditor.swift`
- `Sources/GroovyBox/Views/BPMControl.swift`
- `Sources/GroovyBox/Views/KnobView.swift`
- `Sources/GroovyBox/Views/AlgorithmPicker.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift`
- `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`
- `Tests/GroovyBoxTests/ThemeTests.swift` -- mantle/crust tests.
- `docs/UI_GUIDELINES.md` -- mantle/crust additions, new example, legacy note update.
- `TODO.md` -- bullet updates per section above.

### Deleted
- None

## Compat notes

- No deployment-target changes. macOS 14+ throughout.
- `Theme` is `Equatable`; adding `Color` fields does not affect Sendable or macOS version gates.
- All new Theme values use `Color(hex:)` which already exists in `GroovyTheme.swift` -- no extension relocation needed in this PR.
