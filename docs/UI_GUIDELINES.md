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
- **Liquid Glass where available.** On macOS 26+, translucent surfaces use Liquid Glass (`.glassEffect` and related APIs). On macOS 14/15 we fall back to `.regularMaterial` / `.ultraThinMaterial`. Gate the newer APIs with `@available(macOS 26, *)`; never branch on OS version inside audio code. Routed through the `View.liquidGlassBackground()` helper in `Sources/GroovyBox/Theme/Materials.swift` -- call sites just say `.liquidGlassBackground()` and the OS check lives in one place. For variant-aware panel chrome (System uses material, Catppuccin uses opaque themed fill), use `View.themePanelBackground(theme:)` which delegates to the same helper.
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
- `theme.background` -- outermost window / primary panel backdrop.
- `theme.mantle` -- secondary panel fills, nested cards, tab bar backgrounds. One "shade" deeper than `theme.background`.
- `theme.crust` -- deepest chrome. Pressed-state button fills, inset text fields, the darkest surface visible. Two shades deeper than `theme.background`.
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

### Where the helpers live

`Sources/GroovyBox/Theme/GroovyTheme.swift` was deleted on 2026-04-25 once `ExportView` migrated. Two pieces it owned were salvaged:

- **`Font.mono(_:weight:)`** -- moved into `Sources/GroovyBox/Theme/Typography.swift` as a `Font` extension. Call sites read as `.font(.mono(13, weight: .bold))` (Swift type-infers the `Font` namespace from `.font(_:)`). Stays in place until the v0.7 typography sub-project replaces direct font calls with semantic tiers.
- **`Color.init(hex:)`** -- moved into `Sources/GroovyBox/Theme/Theme.swift`. Used by the Catppuccin theme palettes and not for use in views (every `Color(hex: "...")` call in a view is a bug; views consume the theme via `@Environment(\.theme)`).

---

## Typography

`Font.mono(_:Font.TextStyle, weight:)` (defined in `Theme/Typography.swift`)
is the ONLY way to declare type. Every textual element in the app uses
one of Apple's 11 semantic text styles, mapped through `mono(...)` so
the design glyph stays `.monospaced`. The system applies Dynamic Type
scaling automatically.

Tier mapping (used during the v0.7 migration; future call sites pick
the tier whose default size matches the desired visual weight):

| Apple style | Default size | Used for |
|---|---|---|
| `.caption2` | 11 pt | Mini-step labels, badges |
| `.caption` | 12 pt | Knob value readouts |
| `.footnote` | 13 pt | Tiny labels, secondary captions |
| `.callout` | 16 pt | Knob labels, section pills (most common) |
| `.body` | 17 pt | Small body text |
| `.subheadline` | 15 pt | Pulldown values |
| `.headline` | 17 pt | Track display names, headers |
| `.title3` | 20 pt | BPM big number, prominent text |
| `.title2` | 22 pt | One-off larger headings |

Note: at default Dynamic Type, `.subheadline` (15 pt) is smaller than
`.callout` (16 pt). This is intentional -- Apple's text styles are
semantic, not strictly ordered by size. The ~1 pt visual delta is
rarely noticeable.

DO NOT use `Font.system(size:)` directly anywhere in views except for
SF Symbol-adjacent text. Numeric type sizes are forbidden.

---

## Control patterns

*To be captured during v0.7 redesign.*

The decision we need to make per parameter: knob vs slider vs stepper vs menu vs toggle. Rough direction:

- Continuous audio parameters (gain, pan, filter cutoff, time) -- SwiftUI `Slider`, unless the musician interaction benefits from circular drag (TBD per-control).
- Discrete enumerations (algorithm pickers, tape speed, saturation core) -- `Picker` with `.menu` style.
- On/off (mute, solo, bypass, expert mode) -- `Toggle` with `.switch` or `.button` style as appropriate.
- Numeric with units (BPM) -- editable `TextField` with stepper, not a knob.

The custom `KnobView` stays available for controls where circular drag is genuinely better, but it should become the exception, not the rule.

### Pill buttons

The app has two distinct pill recipes. Pick the one that matches your control's role -- don't invent a third size.

**Selector pill** -- the default for any picker / selector / toggle button at the editor or transport level. Track chips, editor tab buttons (PITCH, algorithm name, SOUND, FX), and any future top-level navigation pill all use this recipe. New buttons should default to this style.

```swift
Text(label)
    .font(.mono(13, weight: .bold))
    .foregroundStyle(isActive ? .black : Color.secondary)
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(
        RoundedRectangle(cornerRadius: 8)
            .fill(isActive ? activeColor : Color.primary.opacity(0.08))
    )
```

`activeColor` is a themed fill -- usually `theme.trackColor(track)` (per-track buttons), `theme.bass` / `theme.accent` (mode-specific), or another semantic theme token. `.foregroundStyle(.black)` pairs with a pastel themed fill (see "Foreground contrast on themed fills" in the colour tokens section); for inactive state, the muted `Color.primary.opacity(0.08)` pill is always visible -- never `Color.clear`. Group selector pills in `HStack(spacing: 6)`.

Reference call sites: `EditorPanel.swift` track chips and right-side tabs.

**Section title pill** -- denser, used only inside the Section row pattern as a section header / on-off toggle. Smaller font, tighter padding, shallower corner radius:

```swift
Text(label)
    .font(.mono(11, weight: .bold))
    .foregroundStyle(isOn ? .black : Color.secondary.opacity(0.6))
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .background(
        RoundedRectangle(cornerRadius: 4)
            .fill(isOn ? color : theme.crust)
    )
```

Reference call sites: `FXPanel.swift` per-section toggles (FILTER, CRUSH, STUTTER, etc.).

Don't mix the two: section row headers stay on the smaller recipe, navigation / picker buttons stay on the selector pill.

### Pulldown menu

Use this when the control needs to show a current value and a list of options. The recipe stays consistent with the Selector pill -- same height, same corner radius, same muted neutral background -- so a row of pulldowns and a row of selector pills can sit next to each other without visual drift.

```swift
Menu {
    ForEach(options) { opt in
        Button {
            select(opt)
        } label: {
            Label {
                Text(opt.label)
            } icon: {
                if opt.id == currentId {
                    Image(systemName: "checkmark")
                }
            }
        }
    }
} label: {
    HStack(spacing: 8) {
        Text("PREFIX")
            .font(.mono(11, weight: .semibold))
            .foregroundStyle(Color.secondary)
        Text(currentValue.uppercased())
            .font(.mono(13, weight: .bold))
            .foregroundStyle(Color.primary)
        Image(systemName: "chevron.down")
            .font(.system(size: 10))
            .foregroundStyle(Color.secondary.opacity(0.6))
    }
    .padding(.horizontal, 16)
    .padding(.vertical, 8)
    .background(
        RoundedRectangle(cornerRadius: 8)
            .fill(Color.primary.opacity(0.08))
    )
}
.menuStyle(.button)
.buttonStyle(.plain)
.fixedSize()
```

The prefix is a small leading label that names the control (RHYTHM, ENGINE, GRV, etc.); the value is the current selection in bold. Always pair `.menuStyle(.button)` with `.buttonStyle(.plain)` -- the default `.borderlessButton` strips the custom background.

Reference call sites: `EditorPanel.rhythmMenu` / `engineMenu` for the editor header twin pulldowns.

The editor header row holds the pulldowns in the order RHYTHM, CHOKE, ENGINE, SOUND (CHOKE sits right after RHYTHM, before RHYTHM's action cluster, `PatternToolbar`). SOUND is an action menu (save / load / reveal) rather than a value picker, so its value text is the fixed word "Presets" (`SoundPresetMenu`), not the name of the loaded sound.

**CHOKE pulldown.** `EditorPanel.chokeMenu` sets the selected track's choke group: entries "None", "1", "2", "3" (`ChokeChipText.menuTitle`) with a checkmark on the current one, label `pulldownLabel(prefix: "CHOKE", value:)`, `.tooltip("Sounds in the same choke group cut each other off")`, `accessibilityLabel("Choke group")`. The same-step rule is app-wide, in Preferences > Tracks ("Choke groups, sounds on the same step": Both play / Lower track wins).

**Action cluster after a pulldown.** Icon-only actions that act on what a pulldown selects sit directly after that pulldown, spacing 4 inside the cluster (the row's spacing 8 separates clusters): `.bordered`, `.controlSize(.small)`, SF Symbol, a `.tooltip` and an `accessibilityLabel` that say what the action does. Example: `RollButtons` -- Mutate (`wand.and.stars`), Randomise (`dice`), Back (`clock.arrow.circlepath`) after RHYTHM (pattern) and after ENGINE (sound). After RHYTHM they sit inside `PatternToolbar`, the pattern housekeeping cluster `[undo redo] [mutate randomise back] [copy paste clear]` (spacing 8 between groups, 4 inside); `arrow.uturn.backward` / `arrow.uturn.forward` are Undo / Redo. Hover text lives in `PatternToolbarText` so it is tested, and names the key command where there is one. Use `ToolbarIconButton`, which puts `.tooltip` outside `.disabled` so a disabled button still says why ("Nothing to undo"). Every icon button carries a tooltip and an accessibility label that name its key command. Back uses `clock.arrow.circlepath` (Undo has `arrow.uturn.backward`). The Edit menu commands forward to the responder chain while a text field is edited, a modal runs, or a sheet or panel is key.

### Step grid: choke group chip

Each `TrackRow` starts with a `ChokeChip` just left of the track's name pill: a 16 pt circle (`ChokeChip.size`) holding the group number in `.mono(.caption2, weight: .bold)`, hard-coded `.black`, filled with the group's fixed colour. A track with no group (0) gets an empty slot of the same width so the names line up; the beat-marker row in `SequencerGrid` adds the slot and its spacing to its leading inset. The chip is not interactive (set the group with the CHOKE pulldown) and carries the accessibility label from `ChokeChipText.accessibilityLabel` ("Choke group 1"); the empty slot is hidden from accessibility.

Chip colours (`ChokeChipPalette`, `Theme/ChokeChipPalette.swift`) are the same in every theme, unlike track colours:

| Group | Colour | Hex |
|-------|--------|-----|
| 1 | Mint | `#00C7BE` |
| 2 | Pink | `#FF2D55` |
| 3 | Purple | `#AF52DE` |

They are saturated `TrackPalette` tones, so they read as a different thing from the pastel Catppuccin track colours, and none is the red of mute, the yellow of solo or the orange of the accent. Each passes WCAG AA (4.5:1) with black text. Never derive a chip colour from the theme or the track colour.

### Step grid: brush input

Step cells are not `Button`s. `SequencerGrid` owns one
`DragGesture(minimumDistance: 0)` and hit-tests it with `GridHitTester`
against each row's measured cell-area frame (`CellAreaFramesKey`
preference) -- never against hard-coded layout constants, so Dynamic
Type can widen the track pill safely.

- The first cell decides paint (it was off) or erase (it was on); every
  cell the stroke reaches, in any row, is set once (`BrushStroke`).
- A click is a one-cell stroke. Return and VoiceOver call
  `PatternView.toggleCell`, the same path.
- Write to the pattern only when the stroke reaches a new cell whose
  state differs, never per pointer event.
- Each cell keeps an accessibility label ("KICK step 5, on"), the
  button trait, and an accessibility action.
- Controls that must stay clickable inside a row (track pill, M/S) remain
  `Button`s; SwiftUI gives them priority over the grid gesture.

### FXPillButton

The standard section-header enable/bypass pill used inside every FX section (FILTER, CRUSH, STUTTER, DELAY, REVERB, TAPE, VALVE, BUS, etc.). It is a thin wrapper around the Section title pill recipe above, extracted into a reusable struct so the recipe stays consistent across all FX sections.

```swift
FXPillButton(label: "FILTER", isOn: state.filterOn, color: color) {
    // mutate state; FXPanel's onChange handles the engine push
    state.filterOn.toggle()
}
```

Color rules:

- **Track FX sections** (Filter, Crush, Stutter, Delay, Reverb): pass the resolved `color` from the parent (the current track's `theme.trackColor`).
- **Master FX sections** (Tape, Transformer, Valve, Bus): pass `theme.accent`.
- Active text is always hard-coded `.black` regardless of context -- the same rule as selector pills on pastel fills (see "Foreground contrast on themed fills" in the colour tokens section).

`FXPillButton` is a **pure state editor**: it mutates `TrackFXUIState` (via `patternView.fxBinding`) or `MasterAnalogUIState` (via `$analog`). It contains no engine push calls. All pushes happen in `FXPanel` via equality-gated `onChange` handlers.

Lives in `Sources/GroovyBox/Views/FX/FXControls.swift`.

### Bypassed look

One shared look marks a bypassed FX lane everywhere it appears: `View.bypassedLook(_:mark:accessibilityLabel:dims:cornerRadius:)` in `Sources/GroovyBox/Views/BypassedLook.swift`. Do not draw a second style.

- **Stripes.** `BypassStripes`: 45 degree lines, 1.5 pt wide every 6 pt, `theme.destructive` at 0.22 opacity, clipped to the host's corner radius, `allowsHitTesting(false)`. Low opacity so knob labels stay readable. The Mixer strips use the `.light` weight (`BypassStripeWeight`: 1 pt every 8 pt at 0.12), because the standard stripes overpower a whole strip.
- **Balloon.** `BypassedBalloon`: a 16 pt circle in `theme.destructive`, offset (+6, -6) from the host's top-right corner, holding "M" (`BypassedMark.master`, for the master) or the SF Symbol `nosign` (`BypassedMark.track`), both `.mono(.caption2, weight: .bold)` in hard-coded `.black` (the destructive fill is bright; see "Foreground contrast on themed fills"). It carries an accessibility label from `FXBypassText.balloonLabel` ("Master FX bypassed", "\(name) FX bypassed", using `patternView.displayName(for:)`); hidden from accessibility while not bypassed. The offset reaches outside the host, so leave padding for it and do not put the host inside a clipping ancestor or scroll view.
- **Dimming only in the FX panel.** `dims: true` (content at 0.45 opacity) is used only on the FX panel's sections. The grid name cell and the Mixer strips pass no dimming, so a bypassed track never reads as muted. Dimmed is not disabled: every knob and pill stays usable, and edits change only the stored setting.
- **Stable identity.** The stripes and balloon are always present and only their opacity switches, so toggling bypass never rebuilds the knobs underneath.
- **Where.** FX panel: FILTER, CRUSH and STUTTER (plus DELAY and REVERB in TRACK view) as one group, "M" for the master, `nosign` for a track; the master's Dynamics and analog sections get no look because they keep processing. The MASTER button carries an "M" balloon whenever the master is bypassed, in both views. Grid: the track name pill in `TrackRow`. Mixer: the whole `ChannelStrip` (apply the modifier after the `.frame`, so it spans the whole strip) and the whole `MasterStrip`.
- **Copy.** `FXBypassText.buttonTooltip`: "Bypass the master FILTER, CRUSH and STUTTER" / "Enable ..." for the master, "Bypass all \(name) FX" / "Enable all \(name) FX" for a track.

### LabeledMenu

A menu picker paired with an uppercase mono caption below it. Used for discrete parameters inside FX sections where the type name is too long or the options list is too deep for a chip row (delay chip selection, filter type, reverb modes, tape speed, transformer core, etc.).

```swift
LabeledMenu(label: "CHIP", selection: $state.dlChip, options: [
    ("MN3005", 0), ("MN3205", 1), ("SAD1024", 2), ("PT2399", 3),
])
.frame(width: KnobView.slotWidth)
```

Options are `[(name: String, tag: Double)]` -- the `Double` tag is the value written into state, matching the `Double`-typed discrete fields in `TrackFXUIState` and `MasterAnalogUIState`. The caption is rendered as `.mono(.callout, weight: .semibold)` in `Color.secondary.opacity(0.6)`.

`LabeledMenu` is a **pure state editor**: it writes only to the passed `Binding<Double>`. Engine pushes are fired by the owning view's `onChange`.

Fit `LabeledMenu` into a knob row with `.frame(width: KnobView.slotWidth)` so it occupies one standard slot (64 pt) and stays visually aligned with adjacent `KnobView`s.

Lives in `Sources/GroovyBox/Views/FX/FXControls.swift`.

---

## Spacing

Padding and spacing values that visually wrap text (pulldown labels,
section pills, popover frames) use `@ScaledMetric` so they grow
proportionally with Dynamic Type:

```swift
struct SectionRow: View {
    @ScaledMetric private var horizontalPadding: CGFloat = 16
    @ScaledMetric private var verticalPadding: CGFloat = 6

    var body: some View {
        // ... chrome ...
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
    }
}
```

### Fixed-pitch surfaces (do NOT scale)

These surfaces have geometry that must not scale with Dynamic Type:

- **Step grid cells** -- 16-step row alignment depends on raw cell
  size. `MultiStepCell` widths, beat-emphasis spacing, and step-cursor
  border widths stay raw `CGFloat`.
- **Mini step lane** -- same reason.
- **Sequencer cursor** -- sized to a step cell.
- **`KnobView` slot width and circle** -- the 56 pt circle and 64 pt
  slot stay fixed; only the LABEL and VALUE READOUT text scale.
- **`MeterView` widths** -- 3 pt / 6 pt / 8 pt bar widths are fixed
  geometry, not text-tied.
- **`PanIndicator` and `PanSpreadIndicator` widths** -- fixed
  geometry next to fixed-width fader.

When unsure: if the surface visually wraps a `Text(...)`, scale it.
If it's a fixed-pitch element of the grid / meter / knob, leave it
raw.

---

### Step grid: pages and FOLLOW

A track can be up to 64 steps; the grid, the PITCH editor and the mini lane show 16 at a time (`GridPaging`, session-only state on `SequencerEngine`; never saved).

- The page bar (buttons titled "1-16", "17-32", ... plus a FOLLOW toggle) shows only when some track is longer than 16 (`GridPaging.showsPages`). Every row shows the same page; a short last page shows only the columns inside the master length.
- FOLLOW is on by default for each session. It flips the page only when the playhead crosses into a different page than at the previous poll (and back to page 1 when the master wraps). A page picked by hand therefore stays until the next crossing. The page is held for the length of a brush drag, so a stroke never lands on a page the pointer did not start on.
- The current page and FOLLOW are UI state: not in `GroovyPreset`, not in `SessionPersistence`, not undoable.

### Step grid: past-end cells

A cell whose absolute step is at or past its track's length is *past the end*. It is drawn as an empty cell under diagonal stripes (`.pastEndStripes`, the same stripe look as "Bypassed look") in neutral `Color.primary`, never in the track colour. It is not editable: no hover, no balloon, no accessibility action, and the brush skips it. The keyboard cursor still shows on it, and Return there does nothing. VoiceOver reads "KICK step 9, past the end". Hidden steps keep their data, so lengthening a track shows them again.

## Section and panel layouts

### Section row (reference pattern)

A *section row* lays out several peer sections horizontally: per-track FX effects, sound-editor engine panes, dynamics sub-stages, etc. The FX panel row is the reference implementation (`FXPanel.fxScrollContent`).

Every section in a row has the same three-part shape: a **title pill** at the top, an optional **content block** below it (knobs, controls), and uniform spacing so every pill lands on the same horizontal line regardless of whether its content is present.

**Outer row:**

```swift
HStack(alignment: .top, spacing: 24) {
    sectionA
    Divider()
    sectionB
    Divider()
    sectionC
}
```

- `alignment: .top` is required -- without it variable-height sections (e.g. a disabled pulldown with no content) land their centres at the middle of the row instead of their pills at the top.
- `Divider()` carries no `.frame(height:)` -- it spans the full row height as a clean column separator.
- `spacing: 24` between sections.

**Each section:**

```swift
VStack(spacing: 8) {
    titlePill
    content          // knobs, controls, or OFF placeholder
}
.fixedSize()
```

- `spacing: 8` between the pill and the content.
- `.fixedSize()` on the outer VStack so the section hugs its content horizontally.

**Title pill:**

Use a `Button` for on/off toggles, a `Menu` for type selection. Both styled identically:

```swift
Text(label)
    .font(.mono(11, weight: .bold))
    .foregroundStyle(isActive ? .black : Color.secondary.opacity(0.6))
    .padding(.horizontal, 12)
    .padding(.vertical, 4)
    .background(
        RoundedRectangle(cornerRadius: 4)
            .fill(isActive ? color : theme.crust)
    )
```

For menus add `.menuStyle(.button).buttonStyle(.plain)` -- **do not** use `.menuStyle(.borderlessButton)`, which strips the custom background and leaves only invisible label text on dark chrome. See `FXPanel:335` and similar call sites.

**Content block:**

Knobs / controls sit inside an `HStack(spacing: 12)`. Use `KnobView` for continuous parameters (until the typography / control redesign lands -- see the "Control patterns" section TODO).

Every slot in a knob row is **`KnobView.slotWidth` wide** (`64pt`). `KnobView` applies this frame internally, so knob-only rows are uniform automatically. Any other control that sits in a knob row -- a discrete-param menu, a type chip, a small custom selector -- must constrain its own outer container:

```swift
VStack(spacing: 6) {
    Menu { ... } label: { typeChipLabel }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
    Text("TYPE")
        .font(.mono(11, weight: .semibold))
        .foregroundStyle(Color.secondary.opacity(0.6))
}
.frame(width: KnobView.slotWidth)
```

Without this the chip's natural width bleeds into the HStack's rhythm and adjacent knobs end up at uneven visual distances. See `FXPanel` filter section and `SoundEditor.discreteParamMenu` for the reference call sites.

**Disabled state:**

When a section is off and has no knobs to show, emit a centred placeholder instead of leaving a gap:

```swift
Text("OFF")
    .font(.mono(13, weight: .semibold))
    .foregroundStyle(Color.secondary.opacity(0.25))
    .frame(width: 120, height: 80)
```

This keeps the section's footprint roughly consistent with its enabled neighbours so the row doesn't visually collapse asymmetrically.

Exception -- LFO assign-mode: while `engine.modAssign.assigningLFO != nil`, FILTER, CRUSH and STUTTER render their bindable knobs even when off, at 0.5 opacity (applied to the knob only, so the green `assignableTarget` ring stays full strength). Binding to an off section switches it on.

**Modulation halo:**

A `KnobView` given a `modulationLookup` draws an outer `theme.accent` arc (72 pt) at base + live LFO offset when any LFO binds it. Underneath, a faint band (`theme.accent` at 0.18, 3 pt) spans base - `ModulationLookup.reachDown` to base + `ModulationLookup.reachUp` (clamped to the knob), summed over bindings on *enabled* LFOs. A bipolar binding adds `abs(amount)` to both sides; a unipolar one adds `amount` to the up side when positive, or `abs(amount)` to the down side when negative -- so a unipolar LFO draws a one-sided band. The reachable swing is visible at a glance; no band when both reaches are 0. The halo dims to 0.40 opacity when the total reach is 0 (amount 0, or the LFO disabled) and is 0.85 otherwise; it keys on reach, not the live offset, so a unipolar LFO resting at 0 does not strobe it.

The bright halo arc is anchored at the knob: it runs from the knob's own position to the modulated value (`KnobView.haloArcTrim`), with a 6 pt start dot at the knob position (`haloPoint`). Keyboard focus draws a custom ring (system ring disabled) sized by `focusRingSide(bound:)`, so a bound knob's focus box encloses the halo and its glow.

The LFO target menu and binding row use full knob names (`StreamedEngines.fullTitle`, "SMACK LEVEL"); the Sound editor keeps the short `displayTitle` under its group headings.

Binding rows read, left to right: a mini `.switch` on/off toggle, the track picker (track display names), the target menu in a fixed 150 pt column (one line, tail truncation, the full label as its tooltip), the amount slider and value, and the remove button. A muted row dims its track, target, slider and value to 0.5 opacity but stays editable; the switch and remove button stay at full strength. A muted binding counts as bound (faint halo) but adds no reach, the same rule as a switched-off LFO. Row text lives in `LFOBindingRowText`.

**Assign ring (click-to-bind):**

- Every modulatable knob uses `ModKnobView` (`FXControls.swift`). It reads its range and curve from `ModTarget.knob(delayType:reverbType:)`, never hard-coded in the view, so the knob, its halo and the audio path always agree. Keep each knob's label, unit, `valueScale`, `help` and `displayLabel` at the call site.
- Structural controls stay plain `KnobView` (Euclidean STEPS and TAPS).
- A knob's own `KnobView` (e.g. the editor's LEVEL) can opt in with `modulationLookup:` plus `.assignableTarget(..., engine:)`.
- Sound tab: every engine streams (the C++ voice pool renders all of them), so the continuous Sound knobs are LFO targets like FX knobs: `SoundEditor` passes `modulationLookup: engine.modulationLookup(trackIndex:synthParam:)` and `.assignableTarget(LFOTarget(trackIndex:kind: .synth, param: key), ...)`, and its discrete menus are `.notMappable()`. The LFO binding menu's "Sound" section lists the same params; an engine without Sound params gets no Sound section (`ModTargetMenuModel`).
- Non-knob controls (mixer fader, pan dial, pan spread indicator) get `.assignableTarget(..., ring: .rect)` and no halo. `.knob` (default) draws a 56 pt circle; `.rect` outlines the control with a 6 pt rounded rectangle.
- Menus (`LabeledMenu`, type chips, SYNC toggles) are not click-bind targets. A menu-only target (`dlShift`) is reachable from the binding row's picker only.
- Pass `assigning: false` in MASTER view; those controls edit the master bus.

**Assign-mode focus:**

- While an LFO is assigning, `ContentView` and `MixerWindow` set `\.assignFocus`. Every control is either a modulation target (`ModKnobView` or `.assignableTarget`) or wrapped in `.notMappable()`, which dims it to 0.35 opacity and disables it (clicks, drags and keyboard focus). Reduce Motion removes the fade.
- Navigation controls stay live: track selection, SOUND / FX tabs, editor close, FX section pills, type chips and the transport.
- An off DELAY / REVERB section shows a green "Turn on to map" hint while assigning in TRACK view.
- A target the assigning LFO already drives carries a green "LFO n" tag (black text). Clicking it ends assign-mode without adding a duplicate binding.
- Assign mode keeps the open editor tab (SOUND or FX) instead of switching to FX.

**Assign-mode amount drag:**

- A click on an unbound target binds at `LFOBinding.defaultAmount` (+0.15) and leaves assign mode.
- A vertical drag sets a signed amount: up is positive, `200 * Preferences.knobDragSensitivity.multiplier` points per 1.0, clamped to -1...+1. On an unbound target the drag binds on its first movement; on a bound target it edits the existing binding from its current amount. A jittery click (an unbound target whose maximum vertical travel during the drag stayed under 4 pt) counts as a click; an out-and-back drag does not.
- The range band follows the drag, and a signed readout ("+0.32") sits next to the "LFO n" tag. Releasing leaves assign mode.
- The LFO window mirrors this: a signed amount slider (-1...1) with a centre mark; double-clicking the signed readout (not the slider, which tracks its own mouse) resets it to +0.15 when double-click reset is enabled, and a segmented BI / UNI `Picker` next to the shape picker. Polarity is per LFO.

### LFO panel

The detail panel of the LFO window (`Views/Routing/LFODetailView.swift`) establishes these conventions:

- Icon shape buttons are the pattern for picking among a few waveforms or modes (`LFOShapePicker`: one button per shape, drawn as its waveform, selected state in the accent colour). Use them instead of a menu when the choices are few and have a recognisable picture.
- A live read-only display (`LFOWaveDisplay`: the LFO output over one bar with an orange playhead) allows no gestures. All editing happens on the controls next to it.
- Knobs that belong to no track (the LFO rate and phase) use `Color.accentColor`, since LFOs have no colour of their own.
- `KnobView.detents` is for stepped choices (the synced rate's eight divisions). With it, drags and double-click land on a detent, arrow keys move exactly one detent, and the accessibility adjust action does the same.
- The free rate knob maps its position logarithmically (0.05 to 20 Hz, middle 1 Hz) and shows Hz through `displayLabel`; the panel minimum width is 560 pt.

### Overflowing horizontal rows

Any horizontal row that can be wider than its space (the Sound tab's knob row in `SoundEditor`, the FX row in `FXPanel`, and any new one) wraps its content in `OverflowRow { ... }` (`Sources/GroovyBox/Views/OverflowRow.swift`) instead of a bare `ScrollView(.horizontal)`. Behaviour, as in the Music app's album rows:

- No scroll bar. Trackpad and horizontal-wheel scrolling work as in any scroll view.
- An edge that hides content fades the content out (48 pt alpha mask on the scroll view): right edge while more is to the right, left edge once scrolled. An edge with nothing hidden has no fade; a row that fits has none.
- While the pointer is over the row, a compact chevron button (`chevron.left` / `chevron.right`, 20 x 28 pt, `.regularMaterial` rounded rectangle with a hairline `Color.primary` border) fades in at each hiding edge and fades out when the pointer leaves. A click pages about one visible width (90 %), animated (instant under Reduce Motion), clamped to the content ends. The buttons carry the accessibility labels and tooltips "Scroll left" / "Scroll right", and stay usable in LFO assign mode. Only the button itself takes clicks; knobs beside or under the rest of the edge keep theirs.
- Pinned controls (the Sound row's LEVEL) sit outside the `OverflowRow`, so they never scroll.
- The decisions (which sides hide content, the page target, a 1 pt epsilon so sub-pixel offsets never flash an arrow) live in `OverflowRowState`, tested in `OverflowRowStateTests`. macOS 14 has no point-based scroll position, so the row lays invisible 8 pt scroll anchors under its content and pages with `ScrollViewReader.scrollTo` to the anchor nearest the target; offset and widths come from `onGeometryChange`.

### TRACK tab

The TRACK tab of the editor (`TrackPanel`) holds the selected track's own settings in one section row: LENGTH (a 1-64 knob, double-click resets to the default track length), the reset choice as two pills (KEEP RUNNING / RESET AT MASTER, grouped for VoiceOver as "Track reset") and CHOKE (moved here from the pulldown row above the RHYTHM panel). Nothing on it is an LFO target, so the panel is `.notMappable()`.

### Other panel layouts

*Still to be captured during v0.7 redesign:*

- Transport bar (toolbar vs in-window).
- Sequencer grid (fixed pitch, track list on the left).
- Editor panel (inspector vs sheet vs inline).
- Mixer panel (global, moves out of editor into the transport area).
- FX panel (collapsible effect groups -- extends the section-row pattern; see "FX panel layout convention" in the Per-track vs master state section for the Views/FX/ file layout and pure-state-editor rules).
- Preferences window (standard sections).

The **Mixer window** (`Sources/GroovyBox/Views/Mixer/MixerWindow.swift`) is the reference example for the broader v0.7 visual language: a standalone `Window` scene with `.regularMaterial` chrome, `@Environment(\.theme)` for accent / track colours, and semantic system colours (`Color.primary` / `Color.secondary`) for neutrals. Mixer meters deliberately use stock `Color.green` / `.yellow` / `.red` rather than theme tokens so "red means clip" regardless of theme variant. New panel designs should follow its pattern unless there's a concrete reason to diverge.

**Informational windows** (the What's New window is the example) are a standalone `Window` scene opened with `openWindow(id:)`, never modal, with `.regularMaterial` chrome and a trailing Close button bound to `.defaultAction` (Return closes it). Help-menu items use `CommandGroup(replacing: .help)`.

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
- `Cmd+N` -- File > New Pattern. It is a File-menu command (`FileCommands`, replacing the system New Window item), not a toolbar button. It is disabled while a modal session runs or the Export sheet or an app-modal Save / Open panel is open, but stays enabled while a panel such as the track-rename popover is up. From the Mixer or LFO window it brings the main window forward first.

#### Destructive confirmations

Commands that discard the session (File > New Pattern) confirm with an `NSAlert`: a sheet on the main window when it is visible, app-modal otherwise. Cancel is the default button (Return) and Escape also cancels (a scoped key monitor restores it, because making Cancel the Return button drops NSAlert's automatic Escape mapping). The destructive button is named after the action ("New Pattern"), has `hasDestructiveAction`, and carries no key equivalent. The message says to save first when the session cannot be recovered.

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
- Track length and the reset choice are per-track state (`TrackState.length`, `resetAtMaster`) and are saved in presets and the last session. Grid paging and FOLLOW are session UI state and are not saved.
- Master controls stay `@State` on the master view. They do not belong in per-track view state.
- The master view's FILTER / CRUSH / STUTTER are the exception: they bind to `trackFXUIState[PatternView.masterFXKey]` (not the selected track) and are saved as `GroovyPreset.masterFX`. Master-view knobs pass `showsModulation: false` to `ModKnobView` (no LFO halo, not assign targets). The FILTER section has FREQ, RES and DRIVE knobs, MODEL (SVF / LADDER / SCREAM), SLOPE and TYPE menus (LP / HP / BP / NOTCH) then, last, a BASS knob (shown while MODEL is LADDER or SCREAM) and a VOICE menu (CLIP / DIODE, shown while MODEL is SCREAM), at the end of the row so that toggling MODEL never moves the menus; the master-view rule applies to all of them (MODEL, SLOPE and VOICE are not LFO targets). Switching MODEL may change level and resonance (each model has its own RES law and character; nothing is matched to the SVF). Picking a model in the MODEL menu or a voice in the VOICE menu jumps SLOPE to the native slope (LADDER and DIODE 24, CLIP 12, SVF unchanged) through `TrackFXUIState.selectingModel(_:)` / `selectingVoice(_:)`, bound only by `filterModelBinding` / `filterVoiceBinding` in `FXControls.swift`; that jump belongs to the user's menu choice and must never run on preset load, session restore, sound-preset paste, pattern paste or undo. The SLOPE menu's tooltip reads "12 / 24 dB; LADDER and DIODE are natively 24, CLIP 12".
- UI writes go to `pending`; the audio thread swaps `activePattern` at the next step boundary.
- **FX bypass is per lane and follows the FX panel's view.** The BYPASS button acts on the lane shown: in TRACK view the selected track (`PatternView.fxBypassedTracks`, keyed by track id), in MASTER view the master (`masterFXBypassed`). Read it with `isFXBypassed(_:)` and change it only through `SequencerEngine.toggleFXBypass(_:)` / `setFXBypassed(_:scope:)`, which re-push the lane; never flip the flags from a view. It is session-only UI state, not in `GroovyPreset` or `SessionPersistence`: every pattern load (File > Open, last session, default preset, New Pattern) clears it, a sound preset load and undo / redo keep it. The engine setters gate every push (knobs, pills, LFO, loads), so a bypassed lane never turns audible by itself. See "Bypassed look".

### FX panel layout convention

FX panel views live under `Sources/GroovyBox/Views/FX/`. The directory contains:

| File | Contents |
|---|---|
| `FXPanel.swift` | Shell: mode buttons, scroll layout, three equality-gated `onChange` handlers, four `push*State()` functions. The BYPASS button follows the view (TRACK: selected track, MASTER: master) through `engine.toggleFXBypass`; the master gate lives in the engine (`setMasterFX`), not in `pushMasterState`. The FX sections get the bypassed look; the MASTER button carries the "M" balloon |
| `../BypassedLook.swift` | The shared bypassed look (`bypassedLook`, `BypassStripes`, `BypassedBalloon`, `FXBypassText`); also used by `TrackRow` and the Mixer strips |
| `FXControls.swift` | `FXPillButton`, `LabeledMenu`, `PatternView.fxBinding(_:_:)`, `PatternView.filterModelBinding(_:)` / `filterVoiceBinding(_:)`, `SequencerEngine.modulationLookup(trackIndex:kind:)` (takes a `ModTarget`), `ModKnobView` |
| `TrackFXSections.swift` | `FilterSection`, `CrushSection`, `StutterSection` |
| `DelaySection.swift` | `DelaySection` -- type chip, per-type knob banks, sync controls |
| `ReverbSection.swift` | `ReverbSection` -- type chip, per-type knob banks |
| `AnalogSections.swift` | `TapeSection`, `XformSection`, `ValveSection`, `BusSection` |
| `MasterAnalogUIState.swift` | `MasterAnalogUIState` struct + `toParams()` engine contract |

Architecture rules:

- **Section views are pure state editors.** They mutate `TrackFXUIState` (via `patternView.fxBinding(_:_:)`) or `MasterAnalogUIState` (via `$analog` binding). No section view contains an engine push call.
- **All engine pushes happen in `FXPanel`** via three equality-gated `onChange` handlers: one on `patternView.trackFX(track)` (routes to `pushState` / `pushDelayState` / `pushReverbState` based on which group changed), one on `patternView.bpm` (re-derives sync-locked delay times), and one on `analog` (fires `pushAnalogState`).
- **Restore-memory state that must survive section recreation** (the TRACK/MASTER toggle recreates section views) lives on `FXPanel` as `@Binding`-passed-down state, not as `@State` inside the section. The `lastDelayType` and `lastReverbType` dictionaries are the current examples -- they are owned by `FXPanel` and passed down to `DelaySection` / `ReverbSection` as `@Binding`.

Note: `DynamicsPanel` (`Sources/GroovyBox/Views/DynamicsPanel.swift`) is the one master-bus section still outside `Views/FX/` -- a candidate move in a future cleanup.

### Master FX panel hydration from engine caches

`DynamicsPanel` and `FXPanel` (master analog sections) use `@State` for their
knob values. `@State` resets to its initial value whenever SwiftUI recreates the
panel -- for example when switching between TRACK and MASTER tabs, or after a
window resize. Meanwhile `SequencerEngine` holds the authoritative parameter caches
(`lastDynamicsParams`, `lastAnalogParams`) that the audio thread reads.

Without hydration, the UI can show BYPASS while an effect is active, because the
`@State` bypass field defaults to its initial value (`true` for most stages) while
the engine cache has the user's real setting.

**Convention (shipped 2026-06-17):** panels seed their `@State` from the engine
caches in `.onAppear`:

```swift
.onAppear {
    // Hydrate from engine cache so @State reflects the last-pushed value,
    // not the default.  Fallback to defaults when the cache is absent
    // (first appearance before any user interaction).
    if let cached = engine.lastAnalogParams {
        analog = MasterAnalogUIState(from: cached)
    }
}
```

Rules when applying this pattern to a new master panel:

1. The engine exposes the cache read-only (the UI never writes to the cache
   directly -- it always goes through `pushAnalogState` / `pushDynamicsState`
   which update the cache and the audio chain simultaneously).
2. `fromParams` (the inverse of `toParams`) reconstructs the UI state struct from
   the flattened `[String: Double]` dict. Keep `toParams` / `fromParams` as a
   matched pair on the UI state struct.
3. The limiter ceiling seed is a special case: it is seeded from
   `Preferences.safetyClipCeiling` on first appearance when the cache is absent,
   not from `lastDynamicsParams["lim_ceiling"]`, to avoid double-applying the
   preference on subsequent appearances. The `onAppear` logic checks whether the
   cache is present before seeding from either source.
4. This pattern is headless-testable at the engine level: `MasterBusParamTests`
   asserts that `lastDynamicsParams` / `lastAnalogParams` expose the user's
   last-pushed values via the read API. The `onAppear` wiring itself is verified
   by `swift run` smoke (open the FX panel, set a stage active, close the panel
   and reopen -- the stage must still show active).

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
from `TrackPalette.entries` instead. The `TrackColorPalette` view
renders the inline palette grid for use inside any popover that wants
to expose colour selection.

Track identity (rename + colour) is edited via `TrackIdentityPopover`,
anchored to the track-name pill in the main sequencer grid. Triggers:
**double-click** the pill or **right-click → "Edit Track..."**.
Single-click still just selects the track. The popover is hidden by
default; the SOUND tab in the editor is purely about engine parameters
and contains no identity controls.

The resolved colour is *chrome only* — the audio thread never reads it.
Don't pipe it through any DSP path.

---

## Always-visible meters

Three meters live outside the standalone Mixer window so users can keep
glance-state without opening it:

- **Transport bar master meter.** Stereo `MeterView` inside the volume
  capsule, reading `engine.meterUiState.masterLeft` / `.masterRight`.
  The clipping cue (red gradient at the top of the meter) doubles as
  the "I'm too loud" warning.
- **DynamicsPanel COMP gain-reduction column.** 12-LED column at the
  end of the COMP knob row, reading `chain.gainReductionDb`. 24 dB
  scale. Lights yellow at ~10 dB GR, red at ~18 dB.
- **DynamicsPanel LIM gain-reduction column.** 12-LED column at the
  end of the LIM knob row, reading `chain.limiterGainReductionDb`.
  12 dB scale. Lights yellow at ~5 dB GR, red at ~9 dB.

Per-channel meters live in the standalone Mixer window. Pre/post-FX
meters and per-track meters in the main grid are not currently shipped.

---

## Native toolbar for transport

The window's native macOS toolbar (`.toolbar { TransportToolbar(...) }`
in `ContentView`) hosts every transport / file / session control:
Open / Save / Export, Mixer, groove menu, tap-tempo, BPM, volume +
master meter, and Play. Use `Button + Label(systemImage:)` with SF
Symbols where SwiftUI has a native equivalent; reserve custom views
for controls without one (`BPMControl` for drag-to-edit numeric,
`TapTempoButton` for the active-tap pulse animation, `MeterView` for
the peak meter).

The Play button is tinted via `.tint(theme.bass)` (or
`theme.destructive` when playing) to preserve the bass-green colour
identity inside the system-styled toolbar. Do not re-introduce custom
chrome (liquid-glass pills, fixed-size circles, etc.) on toolbar items
-- the whole point of moving here is to let the OS render its own
chrome.

When adding a new persistent global control, default to a `ToolbarItem`
inside `TransportToolbar` rather than a new in-body row.

---

## Logo

`PolytopeMark` sits as the first item of the toolbar's `.navigation` group, at
26 pt. `PolytopeLogo` pairs the mark with the wordmark and is for surfaces with
no other name on them -- an about box, a splash, marketing.

- **Do not put the wordmark in the main window.** The window title already reads
  "Polytope", taken from `CFBundleName`, so a wordmark in the toolbar says the
  name twice. Tried in the first pass and reverted.
- **26 pt, not 22.** The mark drops the pentagon at 24 pt and below. At 26 all
  three polygons render, so the toolbar matches the app icon; at 22 it silently
  becomes a two-shape mark.

- **The mark is three polygons sharing one vertex.** Triangle, square and
  pentagon inscribed in a common circle, meeting at the downbeat. Three cycles
  of different length starting together is a polyrhythm, so the mark states what
  the app does rather than decorating it.
- **Colour follows the track palette, not the accent.** `theme.kick` for the
  triangle, `theme.hihat` for the square, `theme.clap` for the pentagon, with
  `.primary` for the downbeat dot. It therefore re-tints with every theme
  variant for free. Do not hard-code the hexes, and do not switch it to
  `theme.accent` -- the whole point is that the shapes map to real tracks.
- **It degrades at small sizes.** Below 24 pt the pentagon is dropped and the
  stroke thickens, so the mark stays legible rather than turning to mush. Honour
  that when reusing it; do not render it under ~16 pt.
- **It is decorative to VoiceOver.** `PolytopeMark` is `accessibilityHidden`;
  `PolytopeLogo` collapses to a single element labelled "Polytope".

## Tooltips

Use `.tooltip(_:)` (defined in `Theme/Tooltip.swift`) on every
interactive control. The custom modifier honours
`Preferences.tooltipsEnabled` so a user who finds tooltips noisy can
disable them globally without losing accessibility for users who
don't.

Style: terse, ~50-80 chars, "what it does (units / range hint)"
format. For toolbar items include the keyboard shortcut. See
`CONTRIBUTING.md` for the PR checklist rule.

Engine knobs read their tooltip from `engine.paramHelp[paramKey]`,
plumbed automatically by `SoundEditor`. New engines populate
`paramHelp` alongside `defaultParams`. FX-panel and Dynamics-panel
knobs use inline `help:` arguments at the `KnobView(...)` call site
since they aren't engine-bound.

---

## Examples

Right/wrong pairs captured from real PRs.

### Themed accent

**Wrong:**

```swift
Circle().fill(Color(hex: "fab387"))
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

A hard-coded hex pins the colour to one variant. `theme.accent` follows the user's chosen theme and picks up `Color.accentColor` under the default System theme.

### Panel background

**Wrong:**

```swift
.background(theme.mantle)   // for an outermost window / sheet chrome
```

**Right:**

```swift
.background(.regularMaterial)
```

Chrome neutrals are semantic -- they follow OS light/dark, not the theme. Use `theme.mantle` only for nested panel cards inside an already-themed surface (see "Nested panel chrome" below).

### Nested panel chrome

**Wrong:**

```swift
.background(Color(hex: "313244"))   // hard-coded Mocha surface0
```

**Right:**

```swift
.background(theme.crust)            // for clearly-pronounced nested cards
.background(Color.secondary.opacity(0.06))  // for subtle row strips only
```

Use `theme.crust` when the nested chrome should read as a distinct deeper surface (Catppuccin's signature layered look). Reserve `Color.secondary.opacity(0.06)` for truly subtle accents like beat-group row strips.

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
