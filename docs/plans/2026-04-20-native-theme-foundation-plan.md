# Native Theme Foundation Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the static `GroovyTheme` enum with a runtime-switchable theme system (`Theme` struct + `@Environment(\.theme)`) offering a Pure HIG "System" default plus four Catppuccin palettes, and migrate the core visible views (ContentView, SequencerGrid, TrackRow, TransportBar, GroovyBoxApp root) to use it.

**Architecture:** SwiftUI environment injection. A `Theme` value type is derived from a `ThemeVariant` enum at the app root, bound via `@AppStorage`, and propagated through `@Environment(\.theme)`. Chrome neutrals (backgrounds, text, dividers, empty step cells) use semantic SwiftUI / AppKit tokens so only accent + track colours are theme-driven. Legacy `GroovyTheme` stays in place silently (no `@available` deprecations) until its last caller migrates in a later v0.7 sub-project.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing (`@Suite` / `@Test`), `@AppStorage`, AppKit `NSColor` semantic colours.

**Spec:** `docs/plans/2026-04-20-native-theme-foundation-design.md`

---

## File Structure

**New files:**
- `Sources/GroovyBox/Theme/Theme.swift` — `Theme` struct, `ThemeVariant` enum, all five `makeTheme()` factories, environment extension. Single file because the types are tightly coupled and the total size is ~150 lines.
- `Tests/GroovyBoxTests/ThemeTests.swift` — unit tests for the `Theme` / `ThemeVariant` API.

**Modified files:**
- `Sources/GroovyBox/GroovyBoxApp.swift` — add `@AppStorage` for theme, inject into environment, add `View > Theme` debug submenu, remove hard-coded `.preferredColorScheme(.dark)`.
- `Sources/GroovyBox/ContentView.swift` — pick up `@Environment(\.theme)`, migrate 2 `GroovyTheme.*` references to theme / semantic colours.
- `Sources/GroovyBox/Views/SequencerGrid.swift` — pick up `@Environment(\.theme)`, migrate 2 `GroovyTheme.*` references.
- `Sources/GroovyBox/Views/TrackRow.swift` — pick up `@Environment(\.theme)`, migrate 4 `GroovyTheme.*` references in `TrackRow` and `MultiStepCell`.
- `Sources/GroovyBox/Views/TransportBar.swift` — pick up `@Environment(\.theme)`, migrate 15 `GroovyTheme.*` references.
- `docs/UI_GUIDELINES.md` — populate the "Colour tokens" and "Theme system" sections with the concrete API.
- `CONTRIBUTING.md` — add "How to add a new theme variant" subsection under Code Style.
- `TODO.md` — check off the Theme foundation sub-bullet.

**Untouched:**
- `Sources/GroovyBox/Theme/GroovyTheme.swift` — stays intact. Un-migrated views keep compiling.

---

## Task 1: Create the `Theme` and `ThemeVariant` types (TDD)

**Files:**
- Create: `Tests/GroovyBoxTests/ThemeTests.swift`
- Create: `Sources/GroovyBox/Theme/Theme.swift`

- [ ] **Step 1: Write failing tests for `ThemeVariant` enum shape**

Create `Tests/GroovyBoxTests/ThemeTests.swift`:

```swift
import Testing
import SwiftUI
@testable import GroovyBox

@Suite("Theme Tests")
struct ThemeTests {

    @Test("ThemeVariant has five cases in a stable order")
    func variantCases() {
        #expect(ThemeVariant.allCases == [
            .system,
            .catppuccinLatte,
            .catppuccinFrappe,
            .catppuccinMacchiato,
            .catppuccinMocha,
        ])
    }

    @Test("ThemeVariant display names match the spec")
    func displayNames() {
        #expect(ThemeVariant.system.displayName == "System")
        #expect(ThemeVariant.catppuccinLatte.displayName == "Catppuccin Latte")
        #expect(ThemeVariant.catppuccinFrappe.displayName == "Catppuccin Frappé")
        #expect(ThemeVariant.catppuccinMacchiato.displayName == "Catppuccin Macchiato")
        #expect(ThemeVariant.catppuccinMocha.displayName == "Catppuccin Mocha")
    }

    @Test("ThemeVariant raw values are stable and lowercase")
    func rawValues() {
        #expect(ThemeVariant.system.rawValue == "system")
        #expect(ThemeVariant.catppuccinLatte.rawValue == "catppuccinLatte")
        #expect(ThemeVariant.catppuccinFrappe.rawValue == "catppuccinFrappe")
        #expect(ThemeVariant.catppuccinMacchiato.rawValue == "catppuccinMacchiato")
        #expect(ThemeVariant.catppuccinMocha.rawValue == "catppuccinMocha")
    }
}
```

- [ ] **Step 2: Run to confirm the tests fail to compile**

Run: `swift test --filter ThemeTests 2>&1 | tail -20`
Expected: compile errors — `ThemeVariant` is undefined.

- [ ] **Step 3: Create `Theme.swift` with the enum scaffolding**

Create `Sources/GroovyBox/Theme/Theme.swift`:

```swift
import SwiftUI

enum ThemeVariant: String, CaseIterable, Codable, Identifiable, Sendable {
    case system
    case catppuccinLatte
    case catppuccinFrappe
    case catppuccinMacchiato
    case catppuccinMocha

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .system:              return "System"
        case .catppuccinLatte:     return "Catppuccin Latte"
        case .catppuccinFrappe:    return "Catppuccin Frappé"
        case .catppuccinMacchiato: return "Catppuccin Macchiato"
        case .catppuccinMocha:     return "Catppuccin Mocha"
        }
    }
}

struct Theme: Equatable, Sendable {
    let variant: ThemeVariant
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

- [ ] **Step 4: Run tests to confirm the three written tests pass**

Run: `swift test --filter ThemeTests 2>&1 | tail -10`
Expected: the three variant/displayName/rawValue tests pass; no `makeTheme()` tests yet.

- [ ] **Step 5: Write failing tests for `makeTheme()` palettes**

Append to `Tests/GroovyBoxTests/ThemeTests.swift` (inside the `ThemeTests` struct):

```swift
    @Test("Each variant produces a Theme whose variant matches")
    func variantRoundTrip() {
        for variant in ThemeVariant.allCases {
            let theme = variant.makeTheme()
            #expect(theme.variant == variant)
        }
    }

    @Test("System theme accent follows system accent colour")
    func systemAccent() {
        let theme = ThemeVariant.system.makeTheme()
        #expect(theme.accent == Color.accentColor)
    }

    @Test("Catppuccin Mocha matches canonical palette values")
    func mochaPalette() {
        let t = ThemeVariant.catppuccinMocha.makeTheme()
        #expect(t.accent == Color(hex: "fab387"))
        #expect(t.destructive == Color(hex: "f38ba8"))
        #expect(t.kick == Color(hex: "fab387"))
        #expect(t.snare == Color(hex: "f9e2af"))
        #expect(t.hihat == Color(hex: "89dceb"))
        #expect(t.openhat == Color(hex: "74c7ec"))
        #expect(t.clap == Color(hex: "cba6f7"))
        #expect(t.bass == Color(hex: "a6e3a1"))
    }

    @Test("Catppuccin Latte matches canonical palette values")
    func lattePalette() {
        let t = ThemeVariant.catppuccinLatte.makeTheme()
        #expect(t.accent == Color(hex: "fe640b"))
        #expect(t.destructive == Color(hex: "d20f39"))
        #expect(t.kick == Color(hex: "fe640b"))
        #expect(t.snare == Color(hex: "df8e1d"))
        #expect(t.hihat == Color(hex: "04a5e5"))
        #expect(t.openhat == Color(hex: "209fb5"))
        #expect(t.clap == Color(hex: "8839ef"))
        #expect(t.bass == Color(hex: "40a02b"))
    }

    @Test("trackColor returns the correct per-lane colour")
    func trackColorLookup() {
        let t = ThemeVariant.catppuccinMocha.makeTheme()
        #expect(t.trackColor("kick") == t.kick)
        #expect(t.trackColor("snare") == t.snare)
        #expect(t.trackColor("hihat") == t.hihat)
        #expect(t.trackColor("openhat") == t.openhat)
        #expect(t.trackColor("clap") == t.clap)
        #expect(t.trackColor("bass") == t.bass)
    }

    @Test("trackColor falls back to accent for unknown ids")
    func trackColorFallback() {
        let t = ThemeVariant.catppuccinMocha.makeTheme()
        #expect(t.trackColor("unknown") == t.accent)
        #expect(t.trackColor("") == t.accent)
    }

    @Test("Two different Catppuccin variants produce different accents")
    func variantAccentsDiffer() {
        let mocha = ThemeVariant.catppuccinMocha.makeTheme()
        let latte = ThemeVariant.catppuccinLatte.makeTheme()
        #expect(mocha.accent != latte.accent)
    }
```

- [ ] **Step 6: Run to confirm these fail (no `makeTheme()` yet)**

Run: `swift test --filter ThemeTests 2>&1 | tail -10`
Expected: compile error — `ThemeVariant` has no member `makeTheme`.

- [ ] **Step 7: Implement `makeTheme()` with all five palettes**

Append to `Sources/GroovyBox/Theme/Theme.swift`:

```swift
extension ThemeVariant {
    func makeTheme() -> Theme {
        switch self {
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
                bass: .green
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
                bass: Color(hex: "a6e3a1")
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
                bass: Color(hex: "a6da95")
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
                bass: Color(hex: "a6d189")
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
                bass: Color(hex: "40a02b")
            )
        }
    }
}
```

Note: `Color(hex:)` is already defined in `Sources/GroovyBox/Theme/GroovyTheme.swift:56`. The existing extension is reused — no duplicate needed.

- [ ] **Step 8: Run the full theme suite; confirm all pass**

Run: `swift test --filter ThemeTests 2>&1 | tail -15`
Expected: all `ThemeTests` cases pass.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Theme/Theme.swift Tests/GroovyBoxTests/ThemeTests.swift
git commit -m "feat: add Theme struct and ThemeVariant enum with five palettes

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: Environment key for `Theme`

**Files:**
- Modify: `Sources/GroovyBox/Theme/Theme.swift` (append environment extension)
- Modify: `Tests/GroovyBoxTests/ThemeTests.swift` (add default-value test)

- [ ] **Step 1: Write failing test for the environment default value**

Append inside the `ThemeTests` struct in `Tests/GroovyBoxTests/ThemeTests.swift`:

```swift
    @Test("Environment default theme is the System variant")
    func environmentDefault() {
        let env = EnvironmentValues()
        #expect(env.theme.variant == .system)
    }
```

- [ ] **Step 2: Run to confirm failure**

Run: `swift test --filter ThemeTests 2>&1 | tail -10`
Expected: compile error — `EnvironmentValues` has no `theme` member.

- [ ] **Step 3: Add the environment key and extension**

Append to `Sources/GroovyBox/Theme/Theme.swift`:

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

Note: the traditional `EnvironmentKey` / computed-subscript pattern is used because `@Entry` requires macOS 15 and the project's deployment target is macOS 14 (see `Package.swift:6`).

- [ ] **Step 4: Run and confirm the new test passes**

Run: `swift test --filter ThemeTests 2>&1 | tail -10`
Expected: all tests including `environmentDefault` pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Theme/Theme.swift Tests/GroovyBoxTests/ThemeTests.swift
git commit -m "feat: add @Environment(\\.theme) propagation key

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 3: Wire `Theme` at the app root

**Files:**
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift:16-24`

- [ ] **Step 1: Replace the `body` of `GroovyBoxApp`**

Current content of `Sources/GroovyBox/GroovyBoxApp.swift`:

```swift
import SwiftUI

@main
struct GroovyBoxApp: App {
    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        signal(SIGQUIT, SIG_IGN)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1300, height: 880)
    }
}
```

Replace with:

```swift
import SwiftUI

@main
struct GroovyBoxApp: App {
    @AppStorage("com.tonefreak.groovybox.preferences.theme")
    private var themeRawValue: String = ThemeVariant.system.rawValue

    private var selectedVariant: ThemeVariant {
        ThemeVariant(rawValue: themeRawValue) ?? .system
    }

    init() {
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)
        signal(SIGQUIT, SIG_IGN)
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
                .environment(\.theme, selectedVariant.makeTheme())
        }
        .defaultSize(width: 1300, height: 880)
    }
}
```

Changes:
- Added `@AppStorage` binding for the selected theme variant (`com.tonefreak.groovybox.preferences.theme` per spec).
- Added computed `selectedVariant` that safely maps raw value back to the enum (falls back to `.system` on any decode failure).
- Replaced `.preferredColorScheme(.dark)` with `.environment(\.theme, selectedVariant.makeTheme())`. The OS now drives appearance; the theme only drives accent and track colour.

- [ ] **Step 2: Verify the app builds**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds. Existing views still compile because `GroovyTheme` stays in place and nothing else changed.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/GroovyBoxApp.swift
git commit -m "feat: inject Theme at app root via @AppStorage, let OS drive appearance

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 4: Temporary `View > Theme` debug submenu

**Files:**
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift` (add `.commands { ... }` to the `WindowGroup` scene)

- [ ] **Step 1: Add a `ThemeMenuCommands` scene modifier**

Edit `Sources/GroovyBox/GroovyBoxApp.swift`. In the `body` var, change the `WindowGroup { ... }.defaultSize(...)` chain to end with `.commands { ThemeMenuCommands(themeRawValue: $themeRawValue) }`:

```swift
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
                .environment(\.theme, selectedVariant.makeTheme())
        }
        .defaultSize(width: 1300, height: 880)
        .commands {
            ThemeMenuCommands(themeRawValue: $themeRawValue)
        }
    }
}

struct ThemeMenuCommands: Commands {
    @Binding var themeRawValue: String

    var body: some Commands {
        CommandMenu("Theme") {
            ForEach(ThemeVariant.allCases) { variant in
                Button {
                    themeRawValue = variant.rawValue
                } label: {
                    if variant.rawValue == themeRawValue {
                        Label(variant.displayName, systemImage: "checkmark")
                    } else {
                        Text(variant.displayName)
                    }
                }
            }
        }
    }
}
```

Note: using `CommandMenu("Theme")` rather than inserting into an existing menu keeps the debug affordance obvious and easy to delete later. The menu will appear in the macOS menu bar as "Theme" between View and Window (or wherever macOS decides to slot a custom `CommandMenu`).

- [ ] **Step 2: Verify the app builds**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds.

- [ ] **Step 3: Manual smoke test**

Run: `swift run` in one terminal, then in the running app use menu bar `Theme > Catppuccin Mocha`. The app should launch without crashing. No visual change yet — nothing has been migrated to read `theme`.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/GroovyBoxApp.swift
git commit -m "feat: add temporary Theme menu for exercising theme switching

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 5: Migrate `ContentView` to `@Environment(\.theme)`

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift:10-14, 80-82`

- [ ] **Step 1: Add theme environment and migrate background + loading text**

Edit `Sources/GroovyBox/ContentView.swift`.

Add `@Environment(\.theme) private var theme` alongside the existing `@Environment` line. The accessibility Reduce Motion environment stays; add theme next to it:

```swift
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme
```

Replace `GroovyTheme.base.ignoresSafeArea()` at line 14 with:

```swift
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
```

Replace the "Initializing..." block at lines 77-83:

```swift
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing...")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                }
```

with:

```swift
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing...")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(.secondary)
                }
```

Note: `GroovyTheme.mono(14)` is intentionally kept — the typography refactor is a separate v0.7 sub-project and changing font handling here is out of scope.

- [ ] **Step 2: Verify the app builds**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds.

- [ ] **Step 3: Manual smoke test**

Run: `swift run`. Launch the app. The window background should use the OS window background colour and follow light/dark mode based on System Settings (no more forced dark mode). Switch `Theme > Catppuccin Mocha` in the menu bar; ContentView does not change because all its tokens are semantic, not thematic. This is expected.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/ContentView.swift
git commit -m "refactor: migrate ContentView to semantic system colours

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 6: Migrate `SequencerGrid` to `@Environment(\.theme)`

**Files:**
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift:3-19`

- [ ] **Step 1: Add the environment binding**

Edit `Sources/GroovyBox/Views/SequencerGrid.swift`. Add a new line after `let onSelectTrack: (String) -> Void` (line 7):

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Migrate the three colour references in the beat marker row**

Replace lines 15-19:

```swift
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? GroovyTheme.accent
                              : (step % 4 == 0 ? GroovyTheme.surface0 : GroovyTheme.padInactive))
                        .frame(height: 4)
```

with:

```swift
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? theme.accent
                              : (step % 4 == 0
                                 ? Color.secondary.opacity(0.12)
                                 : Color(nsColor: .controlBackgroundColor)))
                        .frame(height: 4)
```

Mapping from the spec's semantic token table:
- `GroovyTheme.accent` → `theme.accent` (thematic)
- `GroovyTheme.surface0` → `Color.secondary.opacity(0.12)` (semantic beat-group accent; uplifted from `0.06` because this is a 4px-tall marker and needs to stay visible)
- `GroovyTheme.padInactive` → `Color(nsColor: .controlBackgroundColor)` (semantic empty-cell fill)

- [ ] **Step 3: Verify the app builds**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds.

- [ ] **Step 4: Manual smoke test**

Run: `swift run`. Play the pattern; the beat marker row should show a moving accent-colour indicator at the current step. Switch `Theme > Catppuccin Macchiato` via the menu — the indicator colour should change to the Macchiato peach (`#f5a97f`). Switch back to System; indicator goes to `Color.accentColor` (system blue by default).

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/SequencerGrid.swift
git commit -m "refactor: migrate SequencerGrid to @Environment(.theme)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 7: Migrate `TrackRow` + `MultiStepCell` to `@Environment(\.theme)`

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`

- [ ] **Step 1: Migrate `TrackRow`**

Edit `Sources/GroovyBox/Views/TrackRow.swift`. Add the environment binding after `let onSelect: () -> Void` (line 8):

```swift
    @Environment(\.theme) private var theme
```

Replace the existing `trackColor` computed property at line 10:

```swift
    private var trackColor: Color { GroovyTheme.trackColor(track) }
```

with:

```swift
    private var trackColor: Color { theme.trackColor(track) }
```

Replace the label `foregroundStyle` at line 28:

```swift
                        .foregroundStyle(isSelected ? GroovyTheme.base : trackColor)
```

with:

```swift
                        .foregroundStyle(isSelected ? Color(nsColor: .windowBackgroundColor) : trackColor)
```

Replace the badge `foregroundStyle` at line 32:

```swift
                            .foregroundStyle(isSelected ? GroovyTheme.base.opacity(0.7) : GroovyTheme.overlay0)
```

with:

```swift
                            .foregroundStyle(isSelected ? Color(nsColor: .windowBackgroundColor).opacity(0.7) : Color.secondary.opacity(0.6))
```

- [ ] **Step 2: Migrate `MultiStepCell`**

`MultiStepCell` does not have the theme injected — its `color` (track colour) is passed in as a parameter from `TrackRow`, which is correct. But it uses `GroovyTheme.padInactive`, `GroovyTheme.padBeat`, and `GroovyTheme.text`. Since `MultiStepCell` is per-step and lives at the bottom of a hot loop, pull the required semantic colours inside the view and skip the environment indirection.

Replace the `fillColor` computed property at lines 99-111:

```swift
    private var fillColor: Color {
        if !isActive {
            return isBeat ? GroovyTheme.padBeat : GroovyTheme.padInactive
        }
        if isMultiStem {
            if stemAOn && stemBOn {
                return color.opacity(0.5 + velocity * 0.5)
            } else if stemBOn {
                return color.opacity(0.25 + velocity * 0.3)
            }
        }
        return color.opacity(0.4 + velocity * 0.6)
    }
```

with:

```swift
    private var fillColor: Color {
        if !isActive {
            return isBeat
                ? Color.secondary.opacity(0.12)
                : Color(nsColor: .controlBackgroundColor)
        }
        if isMultiStem {
            if stemAOn && stemBOn {
                return color.opacity(0.5 + velocity * 0.5)
            } else if stemBOn {
                return color.opacity(0.25 + velocity * 0.3)
            }
        }
        return color.opacity(0.4 + velocity * 0.6)
    }
```

Replace the `borderColor` branch at line 115:

```swift
        if isCurrent {
            return GroovyTheme.text.opacity(0.5)
        }
```

with:

```swift
        if isCurrent {
            return Color.primary.opacity(0.5)
        }
```

- [ ] **Step 3: Verify the app builds**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds.

- [ ] **Step 4: Manual smoke test**

Run: `swift run`. Track labels and step cells should now follow the selected theme. Switch `Theme > Catppuccin Mocha` — kick steps should go peach, snare steps yellow, hi-hat steps sky, etc. Switch back to System — stock SwiftUI `.orange`, `.yellow`, `.cyan`, etc. The selected-track label contrast (dark text on lit chip) should remain readable in both light and dark mode because `Color(nsColor: .windowBackgroundColor)` adapts.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift
git commit -m "refactor: migrate TrackRow and MultiStepCell to theme-aware colours

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 8: Migrate `TransportBar` to `@Environment(\.theme)`

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`

- [ ] **Step 1: Add the environment binding**

Edit `Sources/GroovyBox/Views/TransportBar.swift`. Add after `var onExport: (() -> Void)?` (line 10):

```swift
    @Environment(\.theme) private var theme
```

- [ ] **Step 2: Migrate the logotype and secondary-label colours**

Replace the logotype text at lines 14-17:

```swift
            Text("GROOVY.SWIFT")
                .font(GroovyTheme.mono(20, weight: .heavy))
                .foregroundStyle(GroovyTheme.accent)
                .tracking(3)
```

with:

```swift
            Text("GROOVY.SWIFT")
                .font(GroovyTheme.mono(20, weight: .heavy))
                .foregroundStyle(theme.accent)
                .tracking(3)
```

- [ ] **Step 3: Migrate the three SAVE/OPEN/EXPORT buttons**

Each of the three buttons (lines 23-33, 37-47, 51-61) has the same pattern:

```swift
                    Text("SAVE")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
```

Replace `.foregroundStyle(GroovyTheme.overlay1)` with `.foregroundStyle(.secondary)` and `.background(GroovyTheme.mantle)` with `.background(.regularMaterial)` on all three buttons (SAVE, OPEN, EXPORT). Each label becomes:

```swift
                    Text("SAVE")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
```

(Repeat for OPEN and EXPORT with their respective label text.)

- [ ] **Step 4: Migrate the Groove menu**

Replace the menu label at lines 74-85:

```swift
            } label: {
                HStack(spacing: 8) {
                    Text("GRV")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                    Text(patternView.groove)
                        .font(GroovyTheme.mono(16, weight: .semibold))
                        .foregroundStyle(GroovyTheme.text)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(GroovyTheme.mantle)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
```

with:

```swift
            } label: {
                HStack(spacing: 8) {
                    Text("GRV")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(.secondary)
                    Text(patternView.groove)
                        .font(GroovyTheme.mono(16, weight: .semibold))
                        .foregroundStyle(.primary)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
```

- [ ] **Step 5: Migrate the volume row**

Replace lines 96-110:

```swift
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .tint(GroovyTheme.overlay1)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(GroovyTheme.mantle)
            .clipShape(RoundedRectangle(cornerRadius: 8))
```

with:

```swift
            HStack(spacing: 8) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .tint(.secondary)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.regularMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8))
```

- [ ] **Step 6: Migrate the play button**

Replace lines 113-123:

```swift
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? GroovyTheme.destructive : GroovyTheme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(GroovyTheme.base)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
```

with:

```swift
            Button(action: onPlayToggle) {
                Circle()
                    .fill(isPlaying ? theme.destructive : theme.bass)
                    .frame(width: 48, height: 48)
                    .overlay {
                        Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(Color(nsColor: .windowBackgroundColor))
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
```

Note: the play button uses `theme.bass` (green-family) when idle and `theme.destructive` (red-family) when playing — this matches the prior behaviour where stopping was implicitly destructive-coloured. The icon uses `windowBackgroundColor` to preserve contrast against both colours under light/dark.

- [ ] **Step 7: Verify the app builds**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds.

- [ ] **Step 8: Manual smoke test**

Run: `swift run`. The transport bar logotype, buttons, menus, and play button should all pick up the selected theme. Switch between `Theme > System`, `Theme > Catppuccin Mocha`, and `Theme > Catppuccin Latte` — the logotype, groove chip highlight, and play/stop button should change colour each time. Chrome (button backgrounds, dividers) follows OS light/dark.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Views/TransportBar.swift
git commit -m "refactor: migrate TransportBar to theme + semantic system colours

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 9: Populate `UI_GUIDELINES.md` with the concrete API

**Files:**
- Modify: `docs/UI_GUIDELINES.md`

- [ ] **Step 1: Replace the "Colour tokens" section**

Open `docs/UI_GUIDELINES.md`. Replace the existing "## Colour tokens" section through the end of the "### Theme system" subsection (currently ending before "## Typography") with:

```markdown
## Colour tokens

Two tiers: **semantic** (OS-driven) and **thematic** (theme-driven).

### Semantic tokens (always OS-driven)

Use for every surface, label, divider, and neutral state. Flip automatically between light and dark mode.

| Purpose | Token |
| --- | --- |
| Window background | `Color(nsColor: .windowBackgroundColor)` |
| Panel / card fill | `.regularMaterial` (default), `.thickMaterial`, `.ultraThinMaterial`, or `.glassEffect` on macOS 26+ |
| Empty step cell fill | `Color(nsColor: .controlBackgroundColor)` |
| Empty beat-aligned step cell (4/4 emphasis) | `Color.secondary.opacity(0.12)` |
| Beat-group background accent (row strip) | `Color.secondary.opacity(0.06)` |
| Primary label | `Color.primary` |
| Secondary label | `Color.secondary` |
| Tertiary / disabled label | `Color.secondary.opacity(0.6)` |
| Divider | `Divider()` or `Color.secondary.opacity(0.2)` |
| Destructive action (when not themed) | `Color.red` |

Never hard-code a hex value in a view. Every `Color(hex: "...")` call in a SwiftUI view is a bug.

### Thematic tokens (theme-driven)

Read from `@Environment(\.theme) var theme` and use the matching property. The `Theme` struct exposes:

- `theme.accent` — primary app tint
- `theme.destructive` — delete / stop / negative actions
- `theme.kick` / `.snare` / `.hihat` / `.openhat` / `.clap` / `.bass` — per-track lane colours
- `theme.trackColor(trackId)` — convenience lookup by the string id used in `Const.tracks`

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

Five variants ship:

- **System** (default) — `Color.accentColor` plus stock SwiftUI named colours (`.orange`, `.yellow`, `.cyan`, `.blue`, `.purple`, `.green`).
- **Catppuccin Latte** — light-mode palette.
- **Catppuccin Frappé** — darker warm palette.
- **Catppuccin Macchiato** — cooler darker palette.
- **Catppuccin Mocha** — darkest / highest contrast (the pre-v0.7 default).

The theme only overrides accent and track colours; chrome (backgrounds, text, materials) always comes from semantic system tokens.

### Legacy `GroovyTheme`

`Sources/GroovyBox/Theme/GroovyTheme.swift` is legacy. It stays in place while v0.7 sub-projects migrate panel by panel. New code and redesigned panels use `@Environment(\.theme)` exclusively. The last view migration deletes `GroovyTheme.swift` entirely.
```

- [ ] **Step 2: Replace the "Examples" placeholder with a real right/wrong pair**

Find the "## Examples" section (currently ending with `*To be captured from PR reviews during v0.7.*`). Replace the whole section's body with:

```markdown
## Examples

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

The legacy `GroovyTheme.accent` is a hard-coded Catppuccin Mocha hex. `theme.accent` follows the user's chosen theme and picks up `Color.accentColor` under the default System theme.

### Panel background

**Wrong:**

```swift
.background(GroovyTheme.mantle)
```

**Right:**

```swift
.background(.regularMaterial)
```

Chrome neutrals are semantic — they follow OS light/dark, not the theme.

More right/wrong pairs land here as the v0.7 sub-projects run.
```

- [ ] **Step 3: Verify the file still reads cleanly**

Run: `head -80 docs/UI_GUIDELINES.md` and skim.
Expected: sections read in order, no stale placeholders about "To be captured" in the migrated sections.

- [ ] **Step 4: Commit**

```bash
git add docs/UI_GUIDELINES.md
git commit -m "docs: populate UI_GUIDELINES colour tokens + theme system + examples

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 10: Add theme-variant contributor note to `CONTRIBUTING.md`

**Files:**
- Modify: `CONTRIBUTING.md`

- [ ] **Step 1: Add the subsection after the Code Style section**

Open `CONTRIBUTING.md`. After the "## Code Style" section (ending before "## License"), insert:

```markdown
---

## Adding a new theme variant

1. Add a case to `ThemeVariant` in `Sources/GroovyBox/Theme/Theme.swift` and fill in its `displayName`.
2. Add a branch to `ThemeVariant.makeTheme()` returning a `Theme` with the palette (accent, destructive, and six track colours).
3. Add a test row in `Tests/GroovyBoxTests/ThemeTests.swift` with `#expect` calls on the canonical hex values, following the existing Mocha / Latte examples.
4. The `View > Theme` menu (and eventually the Preferences picker) list variants via `ThemeVariant.allCases`, so no UI plumbing is needed.

Palette choices for new themes: theme only overrides accent and track colours. Chrome stays OS-driven. Keep track-colour contrast within WCAG AA against both light and dark `controlBackgroundColor`.
```

- [ ] **Step 2: Commit**

```bash
git add CONTRIBUTING.md
git commit -m "docs: add \"How to add a new theme variant\" to CONTRIBUTING

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 11: Check off the foundation bullet in `TODO.md`

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Flip the foundation sub-bullet from `[ ]` to `[x]`**

Open `TODO.md`. Find the line:

```
  - [ ] Theme foundation -- introduce `Theme` struct + `@Environment(\.theme)`, define System (Pure HIG) + Catppuccin Latte/Frappé/Macchiato/Mocha palettes, migrate core views (ContentView, SequencerGrid, TrackRow, TransportBar, GroovyBoxApp root), temporary `View > Theme` debug submenu. Spec: `docs/plans/2026-04-20-native-theme-foundation-design.md`.
```

Replace `[ ]` with `[x]`. The "Migrate remaining views..." and "Delete GroovyTheme.swift..." bullets stay unchecked — those land in later v0.7 PRs.

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: mark theme foundation sub-task complete in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 12: Final verification

- [ ] **Step 1: Full test suite**

Run: `swift test 2>&1 | tail -20`
Expected: all tests pass, including the new `ThemeTests` suite.

- [ ] **Step 2: Clean build**

Run: `swift build 2>&1 | tail -20`
Expected: build succeeds with no warnings referencing `Theme` or `GroovyTheme`.

- [ ] **Step 3: End-to-end manual smoke test**

Run: `swift run`. Walk through this checklist:

1. App launches. Window appearance follows the current OS setting (dark on a dark system, light on a light system) — no more forced dark mode.
2. The menu bar shows a new "Theme" menu.
3. The default selection is "System" (checkmark next to it).
4. Select `Theme > Catppuccin Mocha`:
   - Transport logotype turns peach.
   - Track labels go peach/yellow/sky/sapphire/mauve/green.
   - Beat-marker current-step indicator turns peach.
   - Play button is green; once playing, turns red (Mocha `destructive`).
   - Editor panel, FX panel, mixer panel stay on their existing Mocha look (they are not migrated yet — this is expected per the plan).
5. Select `Theme > Catppuccin Latte`:
   - Migrated views pick up the Latte palette.
   - Chrome (backgrounds, button materials) stays on the OS light/dark setting.
6. Select `Theme > System`:
   - Migrated views pick up `Color.accentColor` + stock SwiftUI named colours.
   - If the OS accent is anything other than blue, the logotype and play-button ring follow that accent.
7. Quit and relaunch: the previously selected theme is remembered via `@AppStorage`.

- [ ] **Step 4: No final commit**

No commit in this task. The verification uncovers nothing to commit in the happy path. If it uncovers an issue, make a `fix:` commit as a separate task.

---

## Out of scope reminder

This plan migrates only the four core views plus the app root. The remaining ~17 files that still reference `GroovyTheme` (listed in `TODO.md` under the "Migrate remaining views" bullet) are **intentionally unchanged**. They keep building against the unchanged `GroovyTheme.swift` and do not respond to theme switching until their own v0.7 sub-project redesigns them. This is the migration-as-you-touch strategy agreed in brainstorming.
