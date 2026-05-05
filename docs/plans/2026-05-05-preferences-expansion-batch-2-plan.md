# Preferences Expansion -- Batch 2 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Close the v0.7 Preferences expansion: export defaults (format / mode / bypass-FX / folder) seed `ExportView` and the export panels' starting directory; accessibility extras (knob drag sensitivity preset + double-click-reset toggle) flow into `KnobView`.

**Architecture:** Add a small `KnobDragSensitivity` enum, extend `Preferences` with 6 new UserDefaults-backed fields, insert a new Export tab into `PreferencesView`, extend `AccessibilityPreferences` with two new sections, and add minimal plumbing in `ExportView` (init params + folder-bookmark resolution) and `KnobView` (sensitivity multiplier + reset gate). Both `KnobView` and `ExportView` read `Preferences.shared` directly — same convention as Batch 1's `Tooltip.swift`.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Foundation (`UserDefaults`, `URL.bookmarkData`, `JSONEncoder`).

**Spec:** `docs/plans/2026-05-05-preferences-expansion-batch-2-design.md`

---

## File Structure

### New files

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/Models/KnobDragSensitivity.swift` | Codable enum (`slow` / `medium` / `fast`) + `multiplier: Double` property used by `KnobView` to scale its drag divisor. |
| `Tests/GroovyBoxTests/KnobDragSensitivityTests.swift` | Raw-value round-trip + multiplier values. |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/Models/Preferences.swift` | Add 6 new fields (`defaultExportFormat`, `defaultExportMode`, `defaultBypassFX`, `defaultExportFolderBookmark`, `knobDragSensitivity`, `doubleClickResetEnabled`) + UserDefaults keys + init reads. |
| `Sources/GroovyBox/Views/PreferencesView.swift` | Insert Export tab into TabView. Add `ExportPreferences` sub-view. Extend `AccessibilityPreferences` with Knob-drag and Double-click-reset sections. |
| `Sources/GroovyBox/Export/ExportView.swift` | Add three init params seeding `@State` (format/mode/bypass). Add `defaultExportFolderURL()` helper. Set `panel.directoryURL` on the three NS panels. |
| `Sources/GroovyBox/Views/KnobView.swift` | Scale drag divisor by `Preferences.shared.knobDragSensitivity.multiplier`. Guard double-click reset by `Preferences.shared.doubleClickResetEnabled`. |
| `Sources/GroovyBox/ContentView.swift` (line 130 region) | Pass the three new export defaults from `Preferences.shared` into `ExportView`. |
| `Tests/GroovyBoxTests/PreferencesTests.swift` | Extend factory-defaults + write-through tests with the 6 new fields. |
| `TODO.md` | Mark Batch 2 done. Close the Preferences-expansion bullet entirely. |

---

## Task 1: `KnobDragSensitivity` enum

**Files:**
- Create: `Sources/GroovyBox/Models/KnobDragSensitivity.swift`
- Create: `Tests/GroovyBoxTests/KnobDragSensitivityTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Tests/GroovyBoxTests/KnobDragSensitivityTests.swift
import Testing
@testable import GroovyBox

@Suite("KnobDragSensitivity")
struct KnobDragSensitivityTests {
    @Test("Raw values round-trip via init?(rawValue:)")
    func rawValuesRoundTrip() {
        for sensitivity in KnobDragSensitivity.allCases {
            #expect(KnobDragSensitivity(rawValue: sensitivity.rawValue) == sensitivity)
        }
    }

    @Test("Multiplier values match the spec")
    func multiplierValues() {
        #expect(KnobDragSensitivity.slow.multiplier == 2.0)
        #expect(KnobDragSensitivity.medium.multiplier == 1.0)
        #expect(KnobDragSensitivity.fast.multiplier == 0.5)
    }

    @Test("displayName matches the picker labels")
    func displayNames() {
        #expect(KnobDragSensitivity.slow.displayName == "Slow")
        #expect(KnobDragSensitivity.medium.displayName == "Medium")
        #expect(KnobDragSensitivity.fast.displayName == "Fast")
    }
}
```

- [ ] **Step 2: Run test, verify failure**

Run: `swift test --filter KnobDragSensitivityTests`
Expected: FAIL with "cannot find 'KnobDragSensitivity' in scope".

- [ ] **Step 3: Write the implementation**

```swift
// Sources/GroovyBox/Models/KnobDragSensitivity.swift

/// Drag-rate preset for `KnobView`. Multiplier scales the knob's drag
/// divisor (default 200): larger multiplier = slower drag, more
/// precision. Picked in Preferences -> Accessibility.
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

    /// Multiplier applied to KnobView's drag divisor. Larger = slower
    /// drag (more pixels per unit of value change), more precise.
    var multiplier: Double {
        switch self {
        case .slow:   return 2.0
        case .medium: return 1.0
        case .fast:   return 0.5
        }
    }
}
```

- [ ] **Step 4: Run test, verify passing**

Run: `swift test --filter KnobDragSensitivityTests`
Expected: 3 / 3 passing.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Models/KnobDragSensitivity.swift Tests/GroovyBoxTests/KnobDragSensitivityTests.swift
git commit -m "feat: add KnobDragSensitivity enum"
```

(No emojis. No `Co-Authored-By` trailer. First line < 70 chars.)

---

## Task 2: Extend `Preferences` with 6 new fields

**Files:**
- Modify: `Sources/GroovyBox/Models/Preferences.swift`
- Modify: `Tests/GroovyBoxTests/PreferencesTests.swift`

The extension follows the exact pattern set by Batch 1: add static keys, add stored properties with `didSet` write-through, add reads in `private init(defaults:)`. `defaultBypassFX` and `doubleClickResetEnabled` use the `defaults.object(forKey:) == nil` sentinel pattern (their factory defaults are `false` and `true` respectively, distinct from Bool's zero-default of `false`).

- [ ] **Step 1: Extend the existing tests**

In `Tests/GroovyBoxTests/PreferencesTests.swift`, add to the `preferencesNewFactoryDefaults` test (inside the existing test method, after the existing `#expect`s). Use the existing test factory:

```swift
// Append to preferencesNewFactoryDefaults:
#expect(prefs.defaultExportFormat == "WAV 16-bit")
#expect(prefs.defaultExportMode == "Mix")
#expect(prefs.defaultBypassFX == false)
#expect(prefs.defaultExportFolderBookmark == nil)
#expect(prefs.knobDragSensitivity == .medium)
#expect(prefs.doubleClickResetEnabled == true)
```

And to `preferencesWriteThrough` -- add to the `do { ... }` block:

```swift
prefs.defaultExportFormat = "WAV 24-bit"
prefs.defaultExportMode = "Stems"
prefs.defaultBypassFX = true
prefs.knobDragSensitivity = .slow
prefs.doubleClickResetEnabled = false
```

And to the assertion block (after the existing reads):

```swift
#expect(suite2.string(forKey: Preferences.defaultExportFormatKey) == "WAV 24-bit")
#expect(suite2.string(forKey: Preferences.defaultExportModeKey) == "Stems")
#expect(suite2.bool(forKey: Preferences.defaultBypassFXKey) == true)
#expect(suite2.string(forKey: Preferences.knobDragSensitivityKey) == KnobDragSensitivity.slow.rawValue)
#expect(suite2.bool(forKey: Preferences.doubleClickResetEnabledKey) == false)
```

- [ ] **Step 2: Run tests, verify failure**

Run: `swift test --filter PreferencesExtendedTests`
Expected: FAIL — unknown member names.

- [ ] **Step 3: Add the 6 new UserDefaults keys**

In `Sources/GroovyBox/Models/Preferences.swift`, add to the existing key block (after the last Batch 1 key `safetyClipCeilingKey`):

```swift
static let defaultExportFormatKey = prefix + "defaultExportFormat"
static let defaultExportModeKey = prefix + "defaultExportMode"
static let defaultBypassFXKey = prefix + "defaultBypassFX"
static let defaultExportFolderBookmarkKey = prefix + "defaultExportFolderBookmark"
static let knobDragSensitivityKey = prefix + "knobDragSensitivity"
static let doubleClickResetEnabledKey = prefix + "doubleClickResetEnabled"
```

- [ ] **Step 4: Add the 6 new stored properties**

Place below the existing `safetyClipCeiling` property:

```swift
var defaultExportFormat: String {
    didSet { defaults.set(defaultExportFormat, forKey: Self.defaultExportFormatKey) }
}

var defaultExportMode: String {
    didSet { defaults.set(defaultExportMode, forKey: Self.defaultExportModeKey) }
}

var defaultBypassFX: Bool {
    didSet { defaults.set(defaultBypassFX, forKey: Self.defaultBypassFXKey) }
}

/// Security-scoped bookmark for the user-picked default export
/// folder. Only consulted when the user opens the export sheet --
/// sets the panel's starting directory.
var defaultExportFolderBookmark: Data? {
    didSet { defaults.set(defaultExportFolderBookmark, forKey: Self.defaultExportFolderBookmarkKey) }
}

var knobDragSensitivity: KnobDragSensitivity {
    didSet { defaults.set(knobDragSensitivity.rawValue, forKey: Self.knobDragSensitivityKey) }
}

var doubleClickResetEnabled: Bool {
    didSet { defaults.set(doubleClickResetEnabled, forKey: Self.doubleClickResetEnabledKey) }
}
```

- [ ] **Step 5: Add init reads**

In the `private init(defaults: UserDefaults)` body, append after the existing Batch 1 reads:

```swift
defaultExportFormat = defaults.string(forKey: Self.defaultExportFormatKey)
    ?? "WAV 16-bit"

defaultExportMode = defaults.string(forKey: Self.defaultExportModeKey)
    ?? "Mix"

// Bool defaults to false on first read; "false" is also the factory
// default here, so a plain `bool(forKey:)` works without sentinel.
defaultBypassFX = defaults.bool(forKey: Self.defaultBypassFXKey)

defaultExportFolderBookmark = defaults.data(forKey: Self.defaultExportFolderBookmarkKey)

if let raw = defaults.string(forKey: Self.knobDragSensitivityKey),
   let sensitivity = KnobDragSensitivity(rawValue: raw) {
    knobDragSensitivity = sensitivity
} else {
    knobDragSensitivity = .medium
}

// Bool defaults to false on first read; we want true.
if defaults.object(forKey: Self.doubleClickResetEnabledKey) == nil {
    doubleClickResetEnabled = true
    defaults.set(true, forKey: Self.doubleClickResetEnabledKey)
} else {
    doubleClickResetEnabled = defaults.bool(forKey: Self.doubleClickResetEnabledKey)
}
```

- [ ] **Step 6: Update the class-level doc comment**

Find the doc comment near line 9-14 (set in Batch 1's review fix). It currently lists Batch 2 items as "Future work (logged in TODO.md): export defaults + accessibility extras (Batch 2)." Update it to include the new fields and remove the future-work note since Batch 2 is now landing. Suggested replacement:

```swift
/// Covers theme + accent override, mini step-lane visibility, mixer
/// peak-hold duration, Reduce Motion / tooltip toggles, startup
/// behaviour, session defaults (BPM, groove, step count, master
/// volume), per-track defaults (engine map, gain, pan spread, timbre
/// drift), the safety-clip ceiling, export defaults (format, mode,
/// bypass FX, folder), and accessibility extras (knob drag
/// sensitivity, double-click reset).
```

- [ ] **Step 7: Run tests, verify passing**

Run: `swift test --filter PreferencesExtendedTests`
Expected: 2 / 2 still passing (factory + write-through), now covering the new fields.

- [ ] **Step 8: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Models/Preferences.swift Tests/GroovyBoxTests/PreferencesTests.swift
git commit -m "feat: extend Preferences with export + accessibility defaults"
```

---

## Task 3: Insert Export tab + `ExportPreferences` sub-view

**Files:**
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`

- [ ] **Step 1: Update `PreferencesView.body` to include the Export tab**

Find the existing `TabView { ... }` block. Insert a new tab between Audio (tag 3) and Accessibility (current tag 4), shifting Accessibility to tag 5:

```swift
var body: some View {
    TabView {
        GeneralPreferences(preferences: preferences)
            .tabItem { Label("General", systemImage: "gearshape") }
            .tag(0)

        SessionPreferences(preferences: preferences)
            .tabItem { Label("Session", systemImage: "metronome") }
            .tag(1)

        TracksPreferences(preferences: preferences)
            .tabItem { Label("Tracks", systemImage: "slider.horizontal.3") }
            .tag(2)

        AudioPreferences(preferences: preferences)
            .tabItem { Label("Audio", systemImage: "waveform") }
            .tag(3)

        ExportPreferences(preferences: preferences)
            .tabItem { Label("Export", systemImage: "square.and.arrow.up") }
            .tag(4)

        AccessibilityPreferences(preferences: preferences)
            .tabItem { Label("Accessibility", systemImage: "accessibility") }
            .tag(5)
    }
    .frame(width: 560, height: 420)
}
```

- [ ] **Step 2: Add `ExportPreferences` sub-view**

Add after `AudioPreferences` (or wherever the file's sub-view chain currently ends, before `AccessibilityPreferences`):

```swift
private struct ExportPreferences: View {
    @Bindable var preferences: Preferences

    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "PreferencesView")

    private let formats = ["WAV 16-bit", "WAV 24-bit", "AIFF 16-bit", "AIFF 24-bit", "MIDI"]
    private let modes = ["Mix", "Stems"]

    var body: some View {
        Form {
            Section {
                Picker("Format", selection: $preferences.defaultExportFormat) {
                    ForEach(formats, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Format")
            }

            Section {
                Picker("Mode", selection: $preferences.defaultExportMode) {
                    ForEach(modes, id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Mode")
            }

            Section {
                Toggle("Bypass FX during export",
                       isOn: $preferences.defaultBypassFX)
            } header: {
                Text("Bypass FX during export")
            }

            Section {
                HStack {
                    Text(folderLabel)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Choose...") { pickDefaultFolder() }
                }
            } header: {
                Text("Default folder")
            } footer: {
                Text("Saved exports start in this folder. You can still navigate elsewhere from the save dialog.")
            }
        }
        .formStyle(.grouped)
    }

    private var folderLabel: String {
        guard let bookmark = preferences.defaultExportFolderBookmark else {
            return "No folder selected"
        }
        var stale = false
        // stale flag intentionally unread here -- this is a display-only
        // path. Bookmark refresh isn't load-bearing for export folders
        // (the user can pick a different folder per-export).
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale) {
            return url.lastPathComponent
        }
        return "Bookmark unresolved"
    }

    private func pickDefaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.title = "Choose Default Export Folder"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            preferences.defaultExportFolderBookmark = bookmark
        } catch {
            Self.log.error("Failed to create bookmark for export folder: \(String(describing: error), privacy: .public)")
        }
    }
}
```

`Logger` and `os` import are already present in this file (added in Task 7's review fix during Batch 1). If for some reason `import os` isn't there, add it next to `import SwiftUI` at the top.

- [ ] **Step 3: Build**

Run: `swift build`
Expected: clean. (Stale SourceKit "cannot find type" diagnostics are noise — `swift build` is the source of truth.)

- [ ] **Step 4: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/PreferencesView.swift
git commit -m "feat: Export preferences tab"
```

---

## Task 4: Extend `AccessibilityPreferences` with knob-drag + double-click sections

**Files:**
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`

- [ ] **Step 1: Add two new sections to `AccessibilityPreferences`**

Find the existing `AccessibilityPreferences` body (which currently has Mixer-meters / Motion / Tooltips sections). Append after the Tooltips section:

```swift
Section {
    Picker("Knob drag", selection: $preferences.knobDragSensitivity) {
        ForEach(KnobDragSensitivity.allCases) { sensitivity in
            Text(sensitivity.displayName).tag(sensitivity)
        }
    }
    .pickerStyle(.segmented)
} header: {
    Text("Knob drag")
} footer: {
    Text("Slower = more precise; faster = less wrist movement.")
}

Section {
    Toggle("Reset on double-click",
           isOn: $preferences.doubleClickResetEnabled)
} header: {
    Text("Double-click reset")
} footer: {
    Text("When on, double-click any knob to reset it to the centre of its range.")
}
```

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/PreferencesView.swift
git commit -m "feat: knob-drag + double-click reset preferences"
```

---

## Task 5: `ExportView` init params + folder bookmark plumbing

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportView.swift`

- [ ] **Step 1: Replace the property block with init params + an explicit `init(...)`**

The current top of `ExportView`:

```swift
struct ExportView: View {
    let patternView: PatternView
    let sampleCache: SampleCache?
    let engine: SequencerEngine
    @Binding var isPresented: Bool

    @State private var selectedTracks: Set<Int> = Set(0..<Const.tracks.count)
    @State private var format: String = "WAV 16-bit"
    @State private var steps: Int = 16
    @State private var repetitions: Int = 1
    @State private var exportMode: String = "Mix"
    @State private var bypassFX: Bool = false
    // ...
}
```

Replace with:

```swift
struct ExportView: View {
    let patternView: PatternView
    let sampleCache: SampleCache?
    let engine: SequencerEngine
    @Binding var isPresented: Bool

    @State private var selectedTracks: Set<Int> = Set(0..<Const.tracks.count)
    @State private var format: String
    @State private var steps: Int = 16
    @State private var repetitions: Int = 1
    @State private var exportMode: String
    @State private var bypassFX: Bool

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

    // ... existing body / properties unchanged ...
}
```

`selectedTracks` / `steps` / `repetitions` keep their declaration-level defaults; only the three export-defaults are seeded via the init.

- [ ] **Step 2: Add the folder-resolution helper**

Add as a `private func` on `ExportView`, after the existing `performExport()` / `exportAudio` / `exportMIDI` functions:

```swift
/// Resolves the user-picked export folder bookmark. Returns nil when
/// no folder is set or the bookmark cannot be resolved -- callers
/// pass nil to `panel.directoryURL`, which falls back to AppKit's
/// default location.
private func defaultExportFolderURL() -> URL? {
    guard let bookmark = Preferences.shared.defaultExportFolderBookmark
    else { return nil }
    var stale = false
    // stale flag intentionally unread -- export-folder bookmarks are
    // an initial-directory convenience, not load-bearing.
    return try? URL(
        resolvingBookmarkData: bookmark,
        options: [.withSecurityScope],
        relativeTo: nil,
        bookmarkDataIsStale: &stale)
}
```

- [ ] **Step 3: Apply the directory URL in `exportAudio`**

`exportAudio` has TWO panels (NSOpenPanel for Stems, NSSavePanel for Mix). Set `directoryURL` on both before `runModal()`:

```swift
// Inside the Stems branch, after `panel.title = "Choose Export Folder"`:
panel.directoryURL = defaultExportFolderURL()

// Inside the Mix branch, after `panel.title = "Export Audio"`:
panel.directoryURL = defaultExportFolderURL()
```

- [ ] **Step 4: Apply the directory URL in `exportMIDI`**

```swift
// In exportMIDI, after `panel.title = "Export MIDI"`:
panel.directoryURL = defaultExportFolderURL()
```

- [ ] **Step 5: Build**

Run: `swift build`
Expected: clean. The `ContentView.swift` call site becomes outdated but still compiles (default values cover the missing args). Task 7 updates that call site to pass actual prefs through.

- [ ] **Step 6: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Export/ExportView.swift
git commit -m "feat: ExportView seeds defaults + uses saved folder"
```

---

## Task 6: `KnobView` drag sensitivity + reset gate

**Files:**
- Modify: `Sources/GroovyBox/Views/KnobView.swift`

- [ ] **Step 1: Scale the drag divisor**

Find the `DragGesture(minimumDistance: 2)` block (around line 60). Change:

```swift
let delta = -drag.translation.height / 200
```

to:

```swift
let divisor = 200 * Preferences.shared.knobDragSensitivity.multiplier
let delta = -drag.translation.height / divisor
```

- [ ] **Step 2: Gate the double-click reset**

Find the `.onTapGesture(count: 2)` block (around line 73). Change:

```swift
.onTapGesture(count: 2) {
    value = (range.lowerBound + range.upperBound) / 2
}
```

to:

```swift
.onTapGesture(count: 2) {
    guard Preferences.shared.doubleClickResetEnabled else { return }
    value = (range.lowerBound + range.upperBound) / 2
}
```

- [ ] **Step 3: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 4: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/KnobView.swift
git commit -m "feat: knob drag sensitivity + double-click reset toggle"
```

---

## Task 7: Update `ContentView` ExportView call site

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Pass the three new defaults from `Preferences.shared`**

Find the existing call site at `Sources/GroovyBox/ContentView.swift:130`:

```swift
ExportView(
    patternView: engine.patternView,
    sampleCache: engine.sampleCache,
    engine: engine,
    isPresented: $showExport
)
```

Replace with:

```swift
ExportView(
    patternView: engine.patternView,
    sampleCache: engine.sampleCache,
    engine: engine,
    isPresented: $showExport,
    defaultFormat: Preferences.shared.defaultExportFormat,
    defaultMode: Preferences.shared.defaultExportMode,
    defaultBypassFX: Preferences.shared.defaultBypassFX
)
```

- [ ] **Step 2: Build**

Run: `swift build`
Expected: clean.

- [ ] **Step 3: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 4: Manual smoke test**

Run: `swift run`. Open Preferences (Cmd+,) -> Export. Pick "WAV 24-bit" / "Stems" / toggle Bypass FX on / pick a folder. Quit and re-launch (verify persistence). Open the export sheet via the export button. Verify the format / mode / bypass match. Click Export -> the file picker should start in the chosen folder.

Run: open the editor, drag a knob in Default sensitivity. Open Preferences -> Accessibility, switch Knob drag to Slow. Drag the same knob again -- should feel about 2x slower. Switch to Fast, drag -- about 2x faster. Toggle "Reset on double-click" off, double-click a knob -- nothing should happen. Toggle on, double-click -- knob recentres.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/ContentView.swift
git commit -m "feat: pass export defaults through to ExportView"
```

---

## Task 8: TODO.md final close-out

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Remove the Preferences-expansion bullet entirely**

The current bullet (after Batch 1 landed) reads:

```markdown
- [ ] Expand the Preferences window -- Batch 2 (export defaults + accessibility extras):
  - Export: default format (WAV 16 / WAV 24 / AIFF / MIDI), default mode (Mix / Stems), default BYPASS FX state, default folder.
  - Accessibility: knob drag sensitivity, double-click-to-reset on/off. (UI font scale slider stays deferred per the Dynamic Type design -- v0.8 if OS Dynamic Type proves insufficient.)
  - Wire `ExportView` initial state from these defaults. (`SequencerEngine` / `PatternView` seeding shipped in Batch 1.)
```

Delete the entire bullet block (these three lines plus the parent line).

If the v0.7 section ends up with a leftover blank line where the bullet was, tidy it.

- [ ] **Step 2: Confirm no other stale references**

Run: `grep -n "Preferences" TODO.md`
Expected: only the entry under "Done" (which `git log` will absorb naturally) — no remaining open bullet referencing Preferences expansion.

- [ ] **Step 3: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO Preferences expansion complete"
```

---

## Self-review notes

1. **`ExportView` step count.** The export sheet's `steps` Picker offers 16/32/64 even though the app's editor today only handles 16. This is a pre-existing oddity (`AudioExporter.render` accepts an arbitrary step count). Out of scope for this batch — don't change.

2. **`AccessibilityPreferences` placement of `peakHoldSeconds`.** Final review of Batch 1 noted that peak-hold-seconds arguably belongs under General > Appearance rather than Accessibility. Left as-is per scope discipline; revisit when you do a Preferences UX pass.

3. **`Preferences.shared` reads from `KnobView` body.** Same pattern as `Theme/Tooltip.swift`. SwiftUI doesn't observe `@Observable` reads inside gesture handlers, so a live change to `knobDragSensitivity` will only take effect on the next gesture event — that's fine for this preference (you'd never adjust it mid-drag).

4. **No new tests for ExportView / KnobView wiring.** Per spec: pure UI plumbing, manually smoke-tested in Task 7's Step 4.

5. **Stale SourceKit diagnostics.** Throughout Batch 1, SourceKit showed phantom "cannot find type" / "cannot infer base" errors after every Preferences edit, while `swift build` stayed clean. Same pattern is expected here — trust the build.
