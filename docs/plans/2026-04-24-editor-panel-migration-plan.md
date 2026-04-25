# Editor Panel Theme Migration Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Migrate 17 view files in the editor panel sub-tree off legacy `GroovyTheme.*` colour constants onto `@Environment(\.theme)` + semantic system colours. Add `mantle` and `crust` to the `Theme` struct for Catppuccin's signature layered chrome. Restore the parked rename-pill hover affordance in `SoundEditor`.

**Architecture:** Two new `Color` fields on `Theme` (`mantle`, `crust`) with Catppuccin canonical hexes for themed variants and adaptive `Color.secondary.opacity(...)` for System. Every migrated view subscribes to the theme environment, then applies a uniform legacy→new token map. `KnobView` is the sole exception: leaf-view-opt-out pattern keeps it environment-free to avoid observation cost on ~40 visible instances per frame.

**Tech Stack:** Swift 6, SwiftUI (`@Environment`, `@State`, `.onHover`, `.contentShape`), Swift Testing.

**Spec:** `docs/plans/2026-04-24-editor-panel-migration-design.md`

---

## Legacy → New token map (reference)

Every migration task applies this map. Anchor for the per-file edits below.

| Legacy `GroovyTheme.` | New |
| --- | --- |
| `.base`, `.crust` | `theme.background` |
| `.mantle`, `.surface1`, `.surface2` | `theme.mantle` |
| `.surface0` | `theme.crust` |
| `.padInactive` | `Color.primary.opacity(0.08)` |
| `.padBeat` | `Color.primary.opacity(0.16)` |
| `.text` | `Color.primary` |
| `.subtext0`, `.subtext1` | `Color.secondary` |
| `.overlay0`, `.overlay1` | `Color.secondary.opacity(0.6)` |
| `.accent` | `theme.accent` |
| `.destructive` | `theme.destructive` |
| `.kick` / `.snare` / `.hihat` / `.openhat` / `.clap` / `.bass` | `theme.kick` / `theme.snare` / ... |
| `.trackColor(x)` | `theme.trackColor(x)` |
| `.mono(...)` | **unchanged** -- typography migration is a separate sub-project |

`KnobView` exception: keeps semantic-only chrome so the view stays environment-free. See Task 8 for its specific token map.

---

## File structure

**Modified:**
- `Sources/GroovyBox/Theme/Theme.swift` -- add `mantle` / `crust` fields + populate 5 variants.
- `Sources/GroovyBox/Views/EditorPanel.swift`
- `Sources/GroovyBox/Views/SoundEditor.swift` (+ rename pill restore)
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
- `Tests/GroovyBoxTests/ThemeTests.swift` -- two new tests for mantle / crust hexes.
- `docs/UI_GUIDELINES.md`
- `TODO.md`

**Untouched:**
- `Sources/GroovyBox/Theme/GroovyTheme.swift` -- stays in place; `ExportView` still uses it. Deletion is a separate follow-up PR.
- `Sources/GroovyBox/Export/ExportView.swift` -- separate follow-up PR.

---

## Task 1: Theme struct gains `mantle` and `crust` (TDD)

**Files:**
- Modify: `Sources/GroovyBox/Theme/Theme.swift`
- Modify: `Tests/GroovyBoxTests/ThemeTests.swift`

- [ ] **Step 1: Write failing tests**

Append inside the `ThemeTests` struct in `Tests/GroovyBoxTests/ThemeTests.swift`, just before the closing `}`:

```swift
    @Test("Catppuccin mantle hexes match canonical palette values")
    func catppuccinMantles() {
        #expect(ThemeVariant.catppuccinLatte.makeTheme().mantle == Color(hex: "e6e9ef"))
        #expect(ThemeVariant.catppuccinFrappe.makeTheme().mantle == Color(hex: "292c3c"))
        #expect(ThemeVariant.catppuccinMacchiato.makeTheme().mantle == Color(hex: "1e2030"))
        #expect(ThemeVariant.catppuccinMocha.makeTheme().mantle == Color(hex: "181825"))
    }

    @Test("Catppuccin crust hexes match canonical palette values")
    func catppuccinCrusts() {
        #expect(ThemeVariant.catppuccinLatte.makeTheme().crust == Color(hex: "dce0e8"))
        #expect(ThemeVariant.catppuccinFrappe.makeTheme().crust == Color(hex: "232634"))
        #expect(ThemeVariant.catppuccinMacchiato.makeTheme().crust == Color(hex: "181926"))
        #expect(ThemeVariant.catppuccinMocha.makeTheme().crust == Color(hex: "11111b"))
    }
```

- [ ] **Step 2: Run to confirm failure**

Run: `swift test --filter ThemeTests 2>&1 | tail -10`
Expected: compile errors -- `Theme` has no member `mantle` / `crust`.

- [ ] **Step 3: Add the two new fields to the `Theme` struct**

Open `Sources/GroovyBox/Theme/Theme.swift`. Find the `Theme` struct declaration. After the `background: Color` line, insert:

```swift
    /// One shade deeper than `background`. Secondary panel fills, nested
    /// card backgrounds, tab bar strips. Corresponds to Catppuccin's
    /// "mantle" layer.
    let mantle: Color
    /// Two shades deeper than `background`. Deepest visible chrome:
    /// pressed-state button fills, inset text fields. Corresponds to
    /// Catppuccin's "crust" layer.
    let crust: Color
```

- [ ] **Step 4: Populate `mantle` / `crust` in each `makeTheme()` branch**

Find the `ThemeVariant.makeTheme()` extension. For each of the 5 branches, append the two new fields to the `Theme(...)` call. The full updated branches:

```swift
        case .system:
            return Theme(
                variant: .system,
                accent: .accentColor,
                destructive: .red,
                kick: .orange,
                snare: .yellow,
                hihat: .cyan,
                openhat: .blue,
                clap: .purple,
                bass: .green,
                preferredColorScheme: nil,
                background: Color(nsColor: .windowBackgroundColor),
                mantle: Color.secondary.opacity(0.08),
                crust: Color.secondary.opacity(0.15)
            )
        case .catppuccinMocha:
            return Theme(
                variant: .catppuccinMocha,
                accent: Color(hex: "fab387"),
                destructive: Color(hex: "f38ba8"),
                kick: Color(hex: "fab387"),
                snare: Color(hex: "f9e2af"),
                hihat: Color(hex: "89dceb"),
                openhat: Color(hex: "74c7ec"),
                clap: Color(hex: "cba6f7"),
                bass: Color(hex: "a6e3a1"),
                preferredColorScheme: .dark,
                background: Color(hex: "1e1e2e"),
                mantle: Color(hex: "181825"),
                crust: Color(hex: "11111b")
            )
        case .catppuccinMacchiato:
            return Theme(
                variant: .catppuccinMacchiato,
                accent: Color(hex: "f5a97f"),
                destructive: Color(hex: "ed8796"),
                kick: Color(hex: "f5a97f"),
                snare: Color(hex: "eed49f"),
                hihat: Color(hex: "91d7e3"),
                openhat: Color(hex: "7dc4e4"),
                clap: Color(hex: "c6a0f6"),
                bass: Color(hex: "a6da95"),
                preferredColorScheme: .dark,
                background: Color(hex: "24273a"),
                mantle: Color(hex: "1e2030"),
                crust: Color(hex: "181926")
            )
        case .catppuccinFrappe:
            return Theme(
                variant: .catppuccinFrappe,
                accent: Color(hex: "ef9f76"),
                destructive: Color(hex: "e78284"),
                kick: Color(hex: "ef9f76"),
                snare: Color(hex: "e5c890"),
                hihat: Color(hex: "99d1db"),
                openhat: Color(hex: "85c1dc"),
                clap: Color(hex: "ca9ee6"),
                bass: Color(hex: "a6d189"),
                preferredColorScheme: .dark,
                background: Color(hex: "303446"),
                mantle: Color(hex: "292c3c"),
                crust: Color(hex: "232634")
            )
        case .catppuccinLatte:
            return Theme(
                variant: .catppuccinLatte,
                accent: Color(hex: "fe640b"),
                destructive: Color(hex: "d20f39"),
                kick: Color(hex: "fe640b"),
                snare: Color(hex: "df8e1d"),
                hihat: Color(hex: "04a5e5"),
                openhat: Color(hex: "209fb5"),
                clap: Color(hex: "8839ef"),
                bass: Color(hex: "40a02b"),
                preferredColorScheme: .light,
                background: Color(hex: "eff1f5"),
                mantle: Color(hex: "e6e9ef"),
                crust: Color(hex: "dce0e8")
            )
```

- [ ] **Step 5: Run tests and confirm they pass**

Run: `swift test --filter ThemeTests 2>&1 | tail -10`
Expected: 15 tests pass (13 existing + 2 new).

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Theme/Theme.swift Tests/GroovyBoxTests/ThemeTests.swift
git commit -m "feat: add mantle and crust fields to Theme

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: Migrate `EditorPanel.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

- [ ] **Step 1: Add the environment binding**

Open `Sources/GroovyBox/Views/EditorPanel.swift`. Find the `EditorPanel` struct's stored properties (they start with `@Bindable var patternView`). Find the `@State` block at the bottom of the stored-property list (ends with `@State private var showAlgorithm = false`). Immediately after the last `@State` line, add:

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Apply the token map**

Use Edit with `replace_all: true` for each of the 20 colour references in the file. Run each of these replacements (from the global map in the plan preamble):

```
GroovyTheme.base          -> theme.background
GroovyTheme.crust         -> theme.background
GroovyTheme.mantle        -> theme.mantle
GroovyTheme.surface0      -> theme.crust
GroovyTheme.surface1      -> theme.mantle
GroovyTheme.surface2      -> theme.mantle
GroovyTheme.padInactive   -> Color.primary.opacity(0.08)
GroovyTheme.padBeat       -> Color.primary.opacity(0.16)
GroovyTheme.text          -> Color.primary
GroovyTheme.subtext0      -> Color.secondary
GroovyTheme.subtext1      -> Color.secondary
GroovyTheme.overlay0      -> Color.secondary.opacity(0.6)
GroovyTheme.overlay1      -> Color.secondary.opacity(0.6)
GroovyTheme.accent        -> theme.accent
GroovyTheme.destructive   -> theme.destructive
GroovyTheme.kick          -> theme.kick
GroovyTheme.snare         -> theme.snare
GroovyTheme.hihat         -> theme.hihat
GroovyTheme.openhat       -> theme.openhat
GroovyTheme.clap          -> theme.clap
GroovyTheme.bass          -> theme.bass
```

Tokens not present in this file will no-op (Edit with replace_all just returns "no matches"). The EditorTab's `color` computed property has `case .sound: return GroovyTheme.accent` and `case .fx: return GroovyTheme.clap`. Those become `theme.accent` / `theme.clap` -- but the enum is declared outside the `EditorPanel` struct and doesn't have access to `theme`. So those two refs require a manual fix instead of the uniform replace.

The EditorTab enum currently:

```swift
enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case fx = "FX"

    var color: Color {
        switch self {
        case .sound: return GroovyTheme.accent
        case .fx: return GroovyTheme.clap
        }
    }
}
```

This needs refactoring because it can't read the environment. Replace the enum's `color` property with a method that takes a `Theme`:

```swift
enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case fx = "FX"

    func color(theme: Theme) -> Color {
        switch self {
        case .sound: return theme.accent
        case .fx: return theme.clap
        }
    }
}
```

Then at call sites inside the `EditorPanel.body`, change `tab.color` to `tab.color(theme: theme)`.

- [ ] **Step 3: Verify the build**

Run: `swift build 2>&1 | tail -15`
Expected: clean build. If there are `tab.color` call sites still compiling to the property instead of the method, fix them.

- [ ] **Step 4: Confirm no remaining non-font `GroovyTheme.` refs**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/EditorPanel.swift`
Expected: count matches the pre-migration `mono()` count (6). Cross-check: `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/EditorPanel.swift` should return 6.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "refactor: migrate EditorPanel to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 3: Migrate `SoundEditor.swift` (+ rename pill restore)

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`

- [ ] **Step 1: Confirm `@Environment(\.theme) private var theme` already exists**

Open `Sources/GroovyBox/Views/SoundEditor.swift`. It already has `@Environment(\.theme) private var theme` from earlier work (was added during the Day 1 theme foundation when the rename pill was first attempted). Confirm with:

Run: `grep "@Environment(\\\\.theme)" Sources/GroovyBox/Views/SoundEditor.swift`
Expected: at least one match.

If the environment binding is missing, add it to the `@State` block (after the `@FocusState` line).

- [ ] **Step 2: Restore the `renameHovering` state**

Find the `@State` declarations block at the top of `SoundEditor`. Look for the line `@State private var editingName = false`. Below it add:

```swift
    @State private var renameHovering = false
```

Place this among the other `@State` lines for consistency.

- [ ] **Step 3: Restore the rename pill**

Find the `else` branch of the `editingName` conditional in the body. It currently looks like:

```swift
                } else {
                    // Rename hit target + hover affordance parked pending
                    // editor panel theme migration (see TODO.md). Reverted to
                    // the pre-migration minimal form so we don't ship a
                    // Color.primary.opacity(0.08) pill that's invisible on
                    // the legacy dark Mocha chrome in light OS mode.
                    Button {
                        nameText = patternView.displayName(for: track)
                        editingName = true
                    } label: {
                        HStack(spacing: 4) {
                            Text(patternView.displayName(for: track))
                                .font(GroovyTheme.mono(14, weight: .bold))
                                .foregroundStyle(trackColor)
                            Image(systemName: "pencil")
                                .font(.system(size: 10))
                                .foregroundStyle(GroovyTheme.overlay0)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename track")
                }
```

Replace with:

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

Note: `trackColor` (a computed property on `SoundEditor` that returns `GroovyTheme.trackColor(track)`) needs to be updated in the next step -- its underlying token moves from `GroovyTheme` to `theme`.

- [ ] **Step 4: Migrate `trackColor` to use `theme`**

Still in `SoundEditor`, find the private computed property:

```swift
    private var trackColor: Color { GroovyTheme.trackColor(track) }
```

Replace with:

```swift
    private var trackColor: Color { theme.trackColor(track) }
```

- [ ] **Step 5: Apply the rest of the token map**

Use Edit with `replace_all: true` for each remaining token in `SoundEditor.swift`. The full token list from the plan preamble. Of note: `GroovyTheme.overlay0` → `Color.secondary.opacity(0.6)` is already the new foreground for the pencil icon (in Step 3's replacement), but other occurrences (if any) get swept too.

Run each `replace_all: true` Edit for the tokens in the map.

- [ ] **Step 6: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean.

- [ ] **Step 7: Confirm only font refs remain**

Run: `grep -n "GroovyTheme\." Sources/GroovyBox/Views/SoundEditor.swift`
Expected: all results are `GroovyTheme.mono(...)` font calls (count 7).

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift
git commit -m "refactor: migrate SoundEditor + restore rename pill affordance

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 4: Migrate `FXPanel.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

This file has 81 colour refs. Mechanical replacements per the token map; no structural changes.

- [ ] **Step 1: Add the environment binding**

Open `Sources/GroovyBox/Views/FXPanel.swift`. Find the `FXPanel` struct's stored properties at the top (starts with `let track: String` or similar). After the last stored property and before the first computed property, insert:

```swift
    @Environment(\.theme) private var theme
```

If an `@Environment` binding already exists somewhere, add it alongside (don't duplicate).

- [ ] **Step 2: Apply the token map via replace_all**

Run the full sequence of `replace_all: true` Edits. Each one:

| Find | Replace |
| --- | --- |
| `GroovyTheme.base` | `theme.background` |
| `GroovyTheme.crust` | `theme.background` |
| `GroovyTheme.mantle` | `theme.mantle` |
| `GroovyTheme.surface0` | `theme.crust` |
| `GroovyTheme.surface1` | `theme.mantle` |
| `GroovyTheme.surface2` | `theme.mantle` |
| `GroovyTheme.padInactive` | `Color.primary.opacity(0.08)` |
| `GroovyTheme.padBeat` | `Color.primary.opacity(0.16)` |
| `GroovyTheme.text` | `Color.primary` |
| `GroovyTheme.subtext0` | `Color.secondary` |
| `GroovyTheme.subtext1` | `Color.secondary` |
| `GroovyTheme.overlay0` | `Color.secondary.opacity(0.6)` |
| `GroovyTheme.overlay1` | `Color.secondary.opacity(0.6)` |
| `GroovyTheme.accent` | `theme.accent` |
| `GroovyTheme.destructive` | `theme.destructive` |
| `GroovyTheme.kick` | `theme.kick` |
| `GroovyTheme.snare` | `theme.snare` |
| `GroovyTheme.hihat` | `theme.hihat` |
| `GroovyTheme.openhat` | `theme.openhat` |
| `GroovyTheme.clap` | `theme.clap` |
| `GroovyTheme.bass` | `theme.bass` |

If a `GroovyTheme.trackColor(` call exists, also run `GroovyTheme.trackColor(` → `theme.trackColor(`.

- [ ] **Step 3: Verify the build**

Run: `swift build 2>&1 | tail -15`
Expected: clean build. If you see `Cannot find 'theme' in scope` errors, a nested struct or top-level enum in the file is trying to use the environment. That's out of scope for this migration -- report those errors as DONE_WITH_CONCERNS and we'll address case-by-case.

- [ ] **Step 4: Confirm only font refs remain**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/FXPanel.swift` and `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/FXPanel.swift`
Expected: both counts match (29 -- all remaining refs are font calls).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/FXPanel.swift
git commit -m "refactor: migrate FXPanel to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 5: Migrate `DynamicsPanel.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/DynamicsPanel.swift`

- [ ] **Step 1: Add the environment binding**

Open `Sources/GroovyBox/Views/DynamicsPanel.swift`. Find the stored-property block at the top of the struct. After the last stored property, insert:

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Apply the token map**

Run the full `replace_all: true` sequence from Task 4 Step 2 against this file.

- [ ] **Step 3: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean.

- [ ] **Step 4: Confirm only font refs remain**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/DynamicsPanel.swift` -- should equal `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/DynamicsPanel.swift` (4).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/DynamicsPanel.swift
git commit -m "refactor: migrate DynamicsPanel to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 6: Migrate `BassPitchEditor.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/BassPitchEditor.swift`

- [ ] **Step 1: Add the environment binding**

Open `Sources/GroovyBox/Views/BassPitchEditor.swift`. After the last stored property, insert:

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Apply the token map**

Run the full `replace_all: true` sequence.

- [ ] **Step 3: Verify build**

Run: `swift build 2>&1 | tail -10`
Expected: clean.

- [ ] **Step 4: Confirm only font refs remain**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/BassPitchEditor.swift` should equal `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/BassPitchEditor.swift` (6).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/BassPitchEditor.swift
git commit -m "refactor: migrate BassPitchEditor to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 7: Migrate `BPMControl.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/BPMControl.swift`

- [ ] **Step 1: Add the environment binding**

Open `Sources/GroovyBox/Views/BPMControl.swift`. After the last stored property, insert:

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Apply the token map**

Run the full `replace_all: true` sequence.

- [ ] **Step 3: Verify build**

Run: `swift build 2>&1 | tail -10`
Expected: clean.

- [ ] **Step 4: Confirm only font refs remain**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/BPMControl.swift` should equal `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/BPMControl.swift` (3).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/BPMControl.swift
git commit -m "refactor: migrate BPMControl to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 8: Migrate `KnobView.swift` (semantic-only, no environment)

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`

`KnobView` intentionally does NOT subscribe to the environment. It's a leaf view that renders many instances per frame; subscribing each would bloat the dependency graph. Its chrome uses semantic `Color.secondary.opacity(...)` tokens instead of themed `theme.mantle` / `theme.crust`. The knob's track-colour already comes in via the existing `color: Color` parameter.

- [ ] **Step 1: Apply the KnobView-specific token map**

Open `Sources/GroovyBox/Views/KnobView.swift`. Use Edit with `replace_all: true` for each of these:

| Find | Replace |
| --- | --- |
| `GroovyTheme.surface0` | `Color.secondary.opacity(0.2)` |
| `GroovyTheme.padInactive` | `Color.primary.opacity(0.15)` |
| `GroovyTheme.overlay0` | `Color.secondary.opacity(0.6)` |
| `GroovyTheme.overlay1` | `Color.secondary.opacity(0.6)` |
| `GroovyTheme.text` | `Color.primary` |
| `GroovyTheme.subtext0` | `Color.secondary` |
| `GroovyTheme.subtext1` | `Color.secondary` |

Do NOT add `@Environment(\.theme) private var theme`.

These values are tuned so the knob cap (radial gradient between `Color.secondary.opacity(0.2)` and `Color.primary.opacity(0.15)`) has visible depth in both light and dark appearances. The user will iterate after seeing it rendered.

- [ ] **Step 2: Verify build**

Run: `swift build 2>&1 | tail -10`
Expected: clean.

- [ ] **Step 3: Confirm only font refs remain**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/KnobView.swift` should equal `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/KnobView.swift` (2).

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift
git commit -m "refactor: migrate KnobView to semantic chrome (leaf-view opt-out)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 9: Migrate `AlgorithmPicker.swift`

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmPicker.swift`

Trivial -- one colour ref.

- [ ] **Step 1: Add the environment binding**

Open `Sources/GroovyBox/Views/AlgorithmPicker.swift`. After the last stored property, insert:

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Apply the token map**

Run the full `replace_all: true` sequence from Task 4 Step 2.

- [ ] **Step 3: Verify build**

Run: `swift build 2>&1 | tail -10`
Expected: clean.

- [ ] **Step 4: Confirm only font refs remain**

Run: `grep -c "GroovyTheme\." Sources/GroovyBox/Views/AlgorithmPicker.swift` should equal `grep -c "GroovyTheme\.mono" Sources/GroovyBox/Views/AlgorithmPicker.swift` (1).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmPicker.swift
git commit -m "refactor: migrate AlgorithmPicker to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 10: Migrate `AlgorithmControls/*.swift` (8 files)

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/ManualControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`

One task per file would pad the plan; a single task handles all 8 because each file is tiny (0-7 colour refs).

- [ ] **Step 1: For each of the 8 files, add the environment binding**

For each file, find the struct's stored-property block. If the file has at least one non-mono `GroovyTheme.*` reference, insert after the last stored property:

```swift
    @Environment(\.theme) private var theme
```

Files that should get the environment binding (non-zero colour refs): AksakControls, CellularControls, DrunkControls, EuclideanControls, FibonacciControls, GolombControls, ManualControls, PolyrhythmControls.

`PhaseControls.swift` has zero colour refs (only `.mono` fonts) -- do NOT add the environment binding to it. (If a subagent misreads and adds it, that's harmless but pointless. It'll trigger an unused-declaration warning in Swift 6 strict mode.)

Actually, `PhaseControls.swift` had `mono=0 colour=0` per the grep: it has zero `GroovyTheme` references altogether. Skip this file entirely.

Confirmed files to edit: the 8 listed above minus PhaseControls.

Wait -- the task header lists 8 files including PolyrhythmControls but excluding PhaseControls. Re-reading the grep results:

```
AksakControls.swift: total=12 mono=5 colour=7
CellularControls.swift: total=3 mono=1 colour=2
DrunkControls.swift: total=2 mono=1 colour=1
EuclideanControls.swift: total=3 mono=1 colour=2
FibonacciControls.swift: total=2 mono=1 colour=1
GolombControls.swift: total=2 mono=1 colour=1
ManualControls.swift: total=2 mono=1 colour=1
PhaseControls.swift: total=0 mono=0 colour=0
PolyrhythmControls.swift: total=4 mono=2 colour=2
```

9 files in total; PhaseControls has zero refs so 8 files to edit.

The task header above lists the 8 files to modify correctly (PhaseControls excluded).

- [ ] **Step 2: For each of the 8 files, apply the token map**

Run the full `replace_all: true` sequence from Task 4 Step 2 against each file.

- [ ] **Step 3: Verify build**

Run: `swift build 2>&1 | tail -15`
Expected: clean.

- [ ] **Step 4: Confirm only font refs remain in each file**

Run:

```bash
for f in Sources/GroovyBox/Views/AlgorithmControls/*.swift; do
    total=$(grep -c "GroovyTheme\." "$f")
    mono=$(grep -c "GroovyTheme\.mono" "$f")
    echo "$(basename $f): total=$total mono=$mono diff=$((total - mono))"
done
```

Expected: every `diff` column reads 0.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls
git commit -m "refactor: migrate AlgorithmControls/* to @Environment(\\.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 11: Update `UI_GUIDELINES.md` and `TODO.md`

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Update `UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find the "Thematic tokens (theme-driven)" section. It currently lists:
- `theme.accent`
- `theme.destructive`
- `theme.kick` / ... / `theme.bass`
- `theme.trackColor(trackId)`

Insert two new bullets before the `trackColor` line:

```markdown
- `theme.background` -- outermost window / primary panel backdrop.
- `theme.mantle` -- secondary panel fills, nested cards, tab bar backgrounds. One "shade" deeper than `theme.background`.
- `theme.crust` -- deepest chrome. Pressed-state button fills, inset text fields, the darkest surface visible. Two shades deeper than `theme.background`.
```

(If `theme.background` is already listed from the mixer PR, only add `mantle` and `crust`.)

Find the "Examples" section. After the existing "Panel background" example, insert a new right/wrong pair:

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

Use `theme.crust` when the nested chrome should read as a distinct deeper surface (Catppuccin's signature layered look). Reserve `Color.secondary.opacity(0.06)` for truly subtle accents like beat-group row strips.
```

Find the "Legacy `GroovyTheme`" section. Update the note to read (replacing the existing paragraph that says `GroovyTheme` is legacy):

```markdown
### Legacy `GroovyTheme`

`Sources/GroovyBox/Theme/GroovyTheme.swift` is legacy. After the editor panel migration (2026-04-24), only `ExportView` still references it. The `Color(hex:)` extension lives in this file and is also reused by `Theme.swift`; both move together when the file is deleted. The follow-up PR migrates `ExportView` and deletes `GroovyTheme.swift`.
```

- [ ] **Step 2: Update `TODO.md`**

Open `TODO.md`. Find the v0.7 sub-bullet block under "Native UI refresh":

```markdown
  - [ ] Migrate remaining views to `@Environment(\.theme)` as each v0.7 sub-project touches its panel -- `EditorPanel`, `FXPanel`, `MixerPanel`, `SoundEditor`, `KnobView`, `BassPitchEditor`, `BPMControl`, `AlgorithmPicker`, `DynamicsPanel`, `AlgorithmControls/*`, `ExportView`. Until migrated, these panels stay on legacy `GroovyTheme` constants and do not respond to theme switching.
    - [ ] As part of the `SoundEditor` migration, redo the track-rename hit target + hover affordance. The state machine (Return commits, Escape cancels, click-outside commits) already works; only the visual pill is parked because `Color.primary.opacity(0.08)` renders as invisible dark-on-dark against the legacy `GroovyTheme.base` chrome in OS light mode. Needs themed chrome to land the pill correctly.
  - [ ] Delete `Sources/GroovyBox/Theme/GroovyTheme.swift` -- final cleanup step, bundled into the PR that migrates the last remaining view. Also remove the temporary `View > Theme` debug submenu once the preferences window ships.
```

Replace with:

```markdown
  - [x] Migrate editor panel sub-tree to `@Environment(\.theme)` -- `EditorPanel`, `SoundEditor` (+ rename pill restore), `FXPanel`, `DynamicsPanel`, `KnobView` (semantic-only leaf-view), `BassPitchEditor`, `BPMControl`, `AlgorithmPicker`, `AlgorithmControls/*`. Theme struct gained `mantle` + `crust` fields with Catppuccin canonical hexes. Theme switching now fully round-trips across the editor panel. Spec: `docs/plans/2026-04-24-editor-panel-migration-design.md`.
  - [ ] Migrate `ExportView` to `@Environment(\.theme)` and delete `Sources/GroovyBox/Theme/GroovyTheme.swift` -- final cleanup step. The `Color(hex:)` extension relocates into `Theme.swift` (or a small `Utilities/` file) first, then `GroovyTheme.swift` is removed. Also remove the temporary `View > Theme` debug submenu once the preferences window ships.
```

- [ ] **Step 3: Commit**

```bash
git add docs/UI_GUIDELINES.md TODO.md
git commit -m "docs: UI guidelines + TODO updates for editor panel migration

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 12: Final verification

- [ ] **Step 1: Full test suite**

Run: `swift test 2>&1 | tail -20`
Expected: all suites pass (ThemeTests has 15 now). The known pre-existing `ClapEngineTests.testMoreBodyLayersProducesDensity` statistical flake may or may not fire -- that's unrelated and acceptable.

- [ ] **Step 2: Clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean. No warnings about `theme` or `GroovyTheme` in the newly migrated files.

- [ ] **Step 3: Verify only font refs remain in the editor panel sub-tree**

Run:

```bash
for f in \
    Sources/GroovyBox/Views/EditorPanel.swift \
    Sources/GroovyBox/Views/SoundEditor.swift \
    Sources/GroovyBox/Views/FXPanel.swift \
    Sources/GroovyBox/Views/DynamicsPanel.swift \
    Sources/GroovyBox/Views/BassPitchEditor.swift \
    Sources/GroovyBox/Views/BPMControl.swift \
    Sources/GroovyBox/Views/KnobView.swift \
    Sources/GroovyBox/Views/AlgorithmPicker.swift \
    Sources/GroovyBox/Views/AlgorithmControls/*.swift; do
    total=$(grep -c "GroovyTheme\." "$f")
    mono=$(grep -c "GroovyTheme\.mono" "$f")
    diff=$((total - mono))
    if [ $diff -ne 0 ]; then
        echo "FAIL: $f has $diff non-font GroovyTheme refs"
    fi
done
echo "done"
```

Expected: only "done" printed. Any FAIL line means a reference leaked through.

- [ ] **Step 4: End-to-end manual smoke test**

Run: `swift run`. Walk through:

1. App launches on System theme. Open the editor panel (click a track label). Sound tab shows knobs with visible chrome. FX tab shows nested sections with visible layered fills. Mix tab... wait, MIX tab is gone (from mixer PR).
2. Hover the track name in the Sound editor -- rename pill appears with a subtle dark-on-light or light-on-dark tint depending on OS appearance.
3. Click pill -> text field appears with focus. Type characters (test a few). Press Return -- name commits, pill reappears with new text.
4. Hover / click pill again. Press Escape -- rename cancels, editor stays open. Click outside the field -- name commits.
5. Switch `Theme > Catppuccin Mocha`. Editor panel chrome now tinted Mocha base / mantle / crust. FX panel's nested sections should show a clear "stepping down" between base background, mantle section backgrounds, and crust button fills.
6. Switch `Theme > Catppuccin Latte`. Everything inverts to light palette correctly.
7. Switch `Theme > Catppuccin Frappé` / `Macchiato`. Both land their respective dark chrome.
8. Back to System. Under macOS light appearance, confirm the editor panel is readable (no dark-on-dark or light-on-light). Under macOS dark appearance, same check.
9. Knob chrome (in Sound tab): knob cap has visible depth (radial gradient not flat) in both light and dark OS appearance, regardless of theme.
10. Open each AlgorithmControl view (Manual, Euclidean, Aksak, Phase, Poly, Drunk, Golomb, Fibonacci, Cellular) by selecting the algorithm picker. Confirm controls render.
11. Open BassPitchEditor (select BASS track, Pitch tab). Confirm pitch grid renders with bass-coloured active cells.

If any step shows incorrect contrast or missing chrome, note it; we'll iterate in a follow-up commit.

- [ ] **Step 5: No commit for Task 12**

Verification only. Any issues uncovered land as separate `fix:` commits after.

---

## Out of scope reminder

Explicitly NOT in this PR:

- `ExportView` migration (follow-up PR)
- `GroovyTheme.swift` deletion (follow-up PR)
- `Color(hex:)` extension relocation (follow-up PR)
- Collapsible FX sections (separate TODO)
- Always-show-selected delay/reverb type (separate TODO)
- KnobView → SwiftUI Slider replacement (separate TODO)
- Editor panel `.inspector` adoption (separate TODO)
- Typography / `GroovyTheme.mono` replacement (separate v0.7 sub-project)
- Layout or control-pattern changes
