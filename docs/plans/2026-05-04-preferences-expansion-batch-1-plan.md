# Preferences Expansion -- Batch 1 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Expand `Preferences` with General / Session / Tracks / Audio defaults, persist last-session pattern, and seed `SequencerEngine` + `PatternView` from those defaults at app launch.

**Architecture:** Add new fields to the existing `Preferences` singleton (UserDefaults write-through), introduce three small new files (`StartupMode.swift` for enums, `PreferenceSeeding.swift` for `applyPreferences` / `applyDefaults` extensions, `SessionPersistence.swift` for the last-session file), expand `PreferencesView` with two new tabs (Session, Audio) and grow Tracks (renamed from Editor) + General, then call into all of it from `GroovyBoxApp.init()`. No DSP changes; the safety-clip pref simply seeds the existing `BusLimiter.lim_ceiling` default for fresh patterns.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation, Foundation (`UserDefaults`, `NotificationCenter`, `FileManager`, `JSONEncoder/Decoder`).

**Spec:** `docs/plans/2026-05-04-preferences-expansion-batch-1-design.md`

---

## File Structure

### New files

| File | Responsibility |
|---|---|
| `Sources/GroovyBox/Models/StartupMode.swift` | `StartupMode` + `AccentOverride` Codable enums. The accent palette itself reuses `TrackPalette.entries` directly rather than maintaining a parallel list. |
| `Sources/GroovyBox/Models/PreferenceSeeding.swift` | `extension SequencerEngine { func applyPreferences(_:) }` + `extension PatternView { func applyDefaults(_:) }`. |
| `Sources/GroovyBox/Models/SessionPersistence.swift` | Last-session file (load on launch, save on terminate). Owns the `~/Library/Application Support/GroovyBox/last-session.groovy` path. |
| `Tests/GroovyBoxTests/PreferenceSeedingTests.swift` | New. |
| `Tests/GroovyBoxTests/SessionPersistenceTests.swift` | New. |
| `Tests/GroovyBoxTests/StartupModeTests.swift` | New (small, enum round-trip). |

### Modified files

| File | Change |
|---|---|
| `Sources/GroovyBox/Models/Preferences.swift` | Add new fields + UserDefaults keys + init defaults. |
| `Sources/GroovyBox/Views/PreferencesView.swift` | New Session + Audio tabs. Tracks tab (renamed from Editor) gains the per-track engine table + global default sliders. General tab gains startup mode + accent override. |
| `Sources/GroovyBox/GroovyBoxApp.swift` | Call `applyPreferences`, `applyDefaults`, `SessionPersistence.restoreOrSeed`, install terminate observer. |
| `Sources/GroovyBox/Views/DynamicsPanel.swift` | Take a `defaultLimiterCeiling: Double` init param; use as `@State` initial value. |
| `Sources/GroovyBox/Views/FXPanel.swift` | Pass the safety-clip ceiling pref through to `DynamicsPanel`. |
| `Tests/GroovyBoxTests/GroovyBoxTests.swift` (or wherever Preferences tests live -- search at task time) | Extend with round-trip tests for every new field. |
| `TODO.md` | Mark Batch 1 sub-bullets done. Leave Batch 2 (Export, Accessibility extras) bullet open. |

### Locked-down values (from spec's "Open questions to lock in the plan")

- `defaultGrooveStyle` default: `"Swing 65%"` (matches `SequencerPattern.init`).
- `defaultTrackGain` default: `1.0` (matches `TrackState.gain`).
- `defaultPanSpread` default: `0.6` (matches `TrackState.panSpread`).
- `defaultTimbreDrift` default: `0.15` (matches `TrackState.timbreDrift`).
- `safetyClipCeiling` default: `-0.3 dBFS` (matches `BusLimiter.lim_ceiling`). Plumbed into `DynamicsPanel` as `defaultLimiterCeiling`. No separate soft-clip stage exists.
- `AccentPalette.entries` = `TrackPalette.entries` (12 curated swatches; reuse the existing list rather than maintain two).
- `defaultMasterVolume` default: `0.8` (matches `SequencerEngine.masterVolume`).
- `defaultBPM` default: `120` (matches `SequencerPattern.bpm`).
- `defaultStepCount` default: `16`. Picker offers `[16]` only until v0.8 (32 / 64 light up when the editor UI ships).

---

## Task 1: `StartupMode` + `AccentOverride` enums

**Files:**
- Create: `Sources/GroovyBox/Models/StartupMode.swift`
- Create: `Tests/GroovyBoxTests/StartupModeTests.swift`

- [ ] **Step 1: Write the failing test**

```swift
// Tests/GroovyBoxTests/StartupModeTests.swift
import Testing
@testable import GroovyBox

@Suite("StartupMode")
struct StartupModeTests {
    @Test("StartupMode raw values round-trip via init?(rawValue:)")
    func startupModeRawValues() {
        for mode in StartupMode.allCases {
            #expect(StartupMode(rawValue: mode.rawValue) == mode)
        }
    }

    @Test("AccentOverride.theme has no associated colour")
    func accentOverrideTheme() {
        let override = AccentOverride.theme
        if case .palette = override {
            Issue.record("expected .theme")
        }
    }

    @Test("AccentOverride.palette stores hex string")
    func accentOverridePaletteHex() {
        let override = AccentOverride.palette(hex: "#FF3B30")
        if case .palette(let hex) = override {
            #expect(hex == "#FF3B30")
        } else {
            Issue.record("expected .palette")
        }
    }
}
```

- [ ] **Step 2: Run test to verify it fails**

Run: `swift test --filter StartupModeTests`
Expected: FAIL with "cannot find 'StartupMode' in scope".

- [ ] **Step 3: Write the file**

```swift
// Sources/GroovyBox/Models/StartupMode.swift
import Foundation

/// What pattern the app starts with on launch. Picked in Preferences ->
/// General. The factory default is `.lastPattern` -- DAW-typical resume
/// where you left off.
enum StartupMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case lastPattern
    case blankPattern
    case defaultPreset

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lastPattern:    return "Last pattern"
        case .blankPattern:   return "Blank pattern"
        case .defaultPreset:  return "Default preset"
        }
    }
}

/// Override for `theme.accent`. `.theme` keeps the active theme's accent;
/// `.palette(hex:)` replaces it with one of the curated `TrackPalette`
/// swatches. Chrome (window backgrounds, materials) stays semantic.
enum AccentOverride: Codable, Sendable, Equatable {
    case theme
    case palette(hex: String)
}
```

- [ ] **Step 4: Run test to verify it passes**

Run: `swift test --filter StartupModeTests`
Expected: 3 / 3 passing.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Models/StartupMode.swift Tests/GroovyBoxTests/StartupModeTests.swift
git commit -m "feat: add StartupMode + AccentOverride enums"
```

---

## Task 2: Extend `Preferences` with new fields

**Files:**
- Modify: `Sources/GroovyBox/Models/Preferences.swift`
- Modify or create: a Preferences test file. Search first:

```bash
grep -l "Preferences\." Tests/GroovyBoxTests/*.swift
```

If no dedicated `PreferencesTests.swift` exists, create one. If tests live inside `GroovyBoxTests.swift`, append to that file.

- [ ] **Step 1: Write the failing test (round-trip every new field)**

Drop these into the appropriate Preferences test file (use a fresh `UserDefaults` suite per test to avoid pollution):

```swift
@Test("Preferences exposes new defaults with documented factory values")
func preferencesNewFactoryDefaults() {
    let prefs = Preferences.makeForTesting(suiteName: "test.prefs.factory")
    #expect(prefs.startupMode == .lastPattern)
    #expect(prefs.accentOverride == .theme)
    #expect(prefs.defaultBPM == 120)
    #expect(prefs.defaultGrooveStyle == "Swing 65%")
    #expect(prefs.defaultStepCount == 16)
    #expect(prefs.defaultMasterVolume == 0.8)
    #expect(prefs.defaultEngineByTrack.isEmpty)
    #expect(prefs.defaultTrackGain == 1.0)
    #expect(prefs.defaultPanSpread == 0.6)
    #expect(prefs.defaultTimbreDrift == 0.15)
    #expect(prefs.safetyClipCeiling == -0.3)
    #expect(prefs.defaultPresetBookmark == nil)
}

@Test("Preferences write-through survives reload via the same suite")
func preferencesWriteThrough() {
    let suite = "test.prefs.writethrough"
    do {
        let prefs = Preferences.makeForTesting(suiteName: suite)
        prefs.startupMode = .blankPattern
        prefs.defaultBPM = 96
        prefs.defaultStepCount = 16
        prefs.defaultMasterVolume = 0.5
        prefs.defaultEngineByTrack = ["kick": "PitchSweepDrum",
                                      "snare": "Waveguide"]
        prefs.defaultTrackGain = 0.75
        prefs.defaultPanSpread = 0.3
        prefs.defaultTimbreDrift = 0.0
        prefs.safetyClipCeiling = -1.0
        prefs.accentOverride = .palette(hex: "#FF3B30")
    }
    let prefs = Preferences.makeForTesting(suiteName: suite)
    #expect(prefs.startupMode == .blankPattern)
    #expect(prefs.defaultBPM == 96)
    #expect(prefs.defaultMasterVolume == 0.5)
    #expect(prefs.defaultEngineByTrack["snare"] == "Waveguide")
    #expect(prefs.defaultTrackGain == 0.75)
    #expect(prefs.defaultPanSpread == 0.3)
    #expect(prefs.defaultTimbreDrift == 0.0)
    #expect(prefs.safetyClipCeiling == -1.0)
    #expect(prefs.accentOverride == .palette(hex: "#FF3B30"))
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter PreferencesTests` (or whichever filter matches your file)
Expected: FAIL with "type 'Preferences' has no member 'makeForTesting'" (and / or unknown property names).

- [ ] **Step 3: Add the new fields, keys, init defaults, and a test factory to `Preferences`**

In `Sources/GroovyBox/Models/Preferences.swift`:

3a. **Add UserDefaults keys** under the existing `private static let prefix` block:

```swift
static let startupModeKey = prefix + "startupMode"
static let defaultPresetBookmarkKey = prefix + "defaultPresetBookmark"
static let accentOverrideKey = prefix + "accentOverride"

static let defaultBPMKey = prefix + "defaultBPM"
static let defaultGrooveStyleKey = prefix + "defaultGrooveStyle"
static let defaultStepCountKey = prefix + "defaultStepCount"
static let defaultMasterVolumeKey = prefix + "defaultMasterVolume"

static let defaultEngineByTrackKey = prefix + "defaultEngineByTrack"
static let defaultTrackGainKey = prefix + "defaultTrackGain"
static let defaultPanSpreadKey = prefix + "defaultPanSpread"
static let defaultTimbreDriftKey = prefix + "defaultTimbreDrift"

static let safetyClipCeilingKey = prefix + "safetyClipCeiling"
```

3b. **Add stored properties** (placed just below `tooltipsEnabled`, each with `didSet` write-through). For `accentOverride` and `defaultEngineByTrack`, persist as JSON-encoded `Data` since UserDefaults cannot store enums-with-payload or `[String: String]` natively (it can store dictionaries, but JSON keeps the contract simple and uniform):

```swift
var startupMode: StartupMode {
    didSet {
        defaults.set(startupMode.rawValue, forKey: Self.startupModeKey)
    }
}

/// Security-scoped bookmark for the user-picked default preset file.
/// Only consulted when `startupMode == .defaultPreset`.
var defaultPresetBookmark: Data? {
    didSet {
        defaults.set(defaultPresetBookmark, forKey: Self.defaultPresetBookmarkKey)
    }
}

var accentOverride: AccentOverride {
    didSet {
        if let data = try? JSONEncoder().encode(accentOverride) {
            defaults.set(data, forKey: Self.accentOverrideKey)
        }
    }
}

var defaultBPM: Double {
    didSet { defaults.set(defaultBPM, forKey: Self.defaultBPMKey) }
}

var defaultGrooveStyle: String {
    didSet {
        defaults.set(defaultGrooveStyle, forKey: Self.defaultGrooveStyleKey)
    }
}

var defaultStepCount: Int {
    didSet {
        defaults.set(defaultStepCount, forKey: Self.defaultStepCountKey)
    }
}

var defaultMasterVolume: Float {
    didSet {
        defaults.set(defaultMasterVolume, forKey: Self.defaultMasterVolumeKey)
    }
}

var defaultEngineByTrack: [String: String] {
    didSet {
        if let data = try? JSONEncoder().encode(defaultEngineByTrack) {
            defaults.set(data, forKey: Self.defaultEngineByTrackKey)
        }
    }
}

var defaultTrackGain: Float {
    didSet {
        defaults.set(defaultTrackGain, forKey: Self.defaultTrackGainKey)
    }
}

var defaultPanSpread: Float {
    didSet {
        defaults.set(defaultPanSpread, forKey: Self.defaultPanSpreadKey)
    }
}

var defaultTimbreDrift: Float {
    didSet {
        defaults.set(defaultTimbreDrift, forKey: Self.defaultTimbreDriftKey)
    }
}

var safetyClipCeiling: Float {
    didSet {
        defaults.set(safetyClipCeiling, forKey: Self.safetyClipCeilingKey)
    }
}
```

3c. **Replace the stored `private init()` with one that takes an injectable `UserDefaults`,** and add a stored `defaults: UserDefaults` property the `didSet` hooks above can reference. Keep `Preferences.shared` constructed with `UserDefaults.standard`. Add a `makeForTesting(suiteName:)` factory that wipes the suite and constructs a fresh instance.

```swift
private let defaults: UserDefaults

private init(defaults: UserDefaults) {
    self.defaults = defaults
    // ... existing fields read here as before, but using `defaults`
    //     instead of `UserDefaults.standard`. Move the existing reads
    //     into this init verbatim, swapping the source.

    // New fields:
    if let raw = defaults.string(forKey: Self.startupModeKey),
       let mode = StartupMode(rawValue: raw) {
        startupMode = mode
    } else {
        startupMode = .lastPattern
        defaults.set(StartupMode.lastPattern.rawValue, forKey: Self.startupModeKey)
    }

    defaultPresetBookmark = defaults.data(forKey: Self.defaultPresetBookmarkKey)

    if let data = defaults.data(forKey: Self.accentOverrideKey),
       let decoded = try? JSONDecoder().decode(AccentOverride.self, from: data) {
        accentOverride = decoded
    } else {
        accentOverride = .theme
    }

    let bpm = defaults.double(forKey: Self.defaultBPMKey)
    defaultBPM = bpm > 0 ? bpm : 120

    defaultGrooveStyle = defaults.string(forKey: Self.defaultGrooveStyleKey)
        ?? "Swing 65%"

    let steps = defaults.integer(forKey: Self.defaultStepCountKey)
    defaultStepCount = steps > 0 ? steps : 16

    if defaults.object(forKey: Self.defaultMasterVolumeKey) == nil {
        defaultMasterVolume = 0.8
        defaults.set(0.8, forKey: Self.defaultMasterVolumeKey)
    } else {
        defaultMasterVolume = defaults.float(forKey: Self.defaultMasterVolumeKey)
    }

    if let data = defaults.data(forKey: Self.defaultEngineByTrackKey),
       let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
        defaultEngineByTrack = decoded
    } else {
        defaultEngineByTrack = [:]
    }

    if defaults.object(forKey: Self.defaultTrackGainKey) == nil {
        defaultTrackGain = 1.0
    } else {
        defaultTrackGain = defaults.float(forKey: Self.defaultTrackGainKey)
    }
    if defaults.object(forKey: Self.defaultPanSpreadKey) == nil {
        defaultPanSpread = 0.6
    } else {
        defaultPanSpread = defaults.float(forKey: Self.defaultPanSpreadKey)
    }
    if defaults.object(forKey: Self.defaultTimbreDriftKey) == nil {
        defaultTimbreDrift = 0.15
    } else {
        defaultTimbreDrift = defaults.float(forKey: Self.defaultTimbreDriftKey)
    }
    if defaults.object(forKey: Self.safetyClipCeilingKey) == nil {
        safetyClipCeiling = -0.3
    } else {
        safetyClipCeiling = defaults.float(forKey: Self.safetyClipCeilingKey)
    }
}

#if DEBUG
/// Test factory: wipes the named suite and constructs a fresh instance.
/// Production code uses `Preferences.shared`.
static func makeForTesting(suiteName: String) -> Preferences {
    let suite = UserDefaults(suiteName: suiteName)!
    suite.removePersistentDomain(forName: suiteName)
    return Preferences(defaults: suite)
}
#endif
```

3d. **Update the existing `static let shared = Preferences()`** to `static let shared = Preferences(defaults: .standard)`.

3e. **Update existing `didSet` blocks** to write to `defaults` instead of `UserDefaults.standard` (same instance for `.shared`, but the test factory needs a non-standard suite).

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter PreferencesTests` (or your file's filter)
Expected: both new tests pass; no existing test regresses.

- [ ] **Step 5: Verify the full test suite still passes**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Models/Preferences.swift Tests/GroovyBoxTests/
git commit -m "feat: extend Preferences with session/track/audio defaults"
```

---

## Task 3: `PreferenceSeeding` extensions

**Files:**
- Create: `Sources/GroovyBox/Models/PreferenceSeeding.swift`
- Create: `Tests/GroovyBoxTests/PreferenceSeedingTests.swift`

This task adds two extensions: `SequencerEngine.applyPreferences(_:)` (master volume only -- the safety-clip ceiling is plumbed via `DynamicsPanel` in Task 7), and `PatternView.applyDefaults(_:)` (BPM, groove, step count, per-track engines, gain, pan-spread, timbre-drift). Both are idempotent and intended to be called once at launch.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/GroovyBoxTests/PreferenceSeedingTests.swift
import Testing
@testable import GroovyBox

@Suite("PreferenceSeeding")
@MainActor
struct PreferenceSeedingTests {
    @Test("applyPreferences sets engine masterVolume from prefs")
    func appliesMasterVolume() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.master")
        prefs.defaultMasterVolume = 0.42
        let engine = SequencerEngine()
        engine.applyPreferences(prefs)
        #expect(abs(engine.masterVolume - 0.42) < 0.0001)
    }

    @Test("applyDefaults seeds bpm, groove, stepCount, masterVolume target")
    func appliesPatternFields() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.fields")
        prefs.defaultBPM = 96
        prefs.defaultGrooveStyle = "Straight"
        prefs.defaultStepCount = 16
        let view = PatternView()
        view.applyDefaults(prefs)
        #expect(view.bpm == 96)
        #expect(view.groove == "Straight")
        #expect(view.stepCount == 16)
    }

    @Test("applyDefaults applies global gain / spread / drift to every track")
    func appliesGlobalTrackFields() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.globals")
        prefs.defaultTrackGain = 0.5
        prefs.defaultPanSpread = 0.3
        prefs.defaultTimbreDrift = 0.0
        let view = PatternView()
        view.applyDefaults(prefs)
        for track in view.pending.tracks {
            #expect(abs(track.gain - 0.5) < 0.0001)
            #expect(abs(track.panSpread - 0.3) < 0.0001)
            #expect(abs(track.timbreDrift - 0.0) < 0.0001)
        }
    }

    @Test("applyDefaults uses per-track engine override when present")
    func appliesPerTrackEngine() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.engineoverride")
        // Pick any non-default engine identifier known to SynthEngines.all.
        // KarplusStrong is the obvious tonal candidate for the snare lane.
        prefs.defaultEngineByTrack = ["snare": "Karplus"]
        let view = PatternView()
        view.applyDefaults(prefs)
        let snareIdx = view.pending.trackIndex(for: "snare")!
        let snareEngineName = String(describing: type(of: view.pending.tracks[snareIdx].engine))
        #expect(snareEngineName.contains("Karplus"))
    }

    @Test("applyDefaults falls through to SynthEngines.defaultEngines when override missing")
    func fallsThroughWhenNoOverride() {
        let prefs = Preferences.makeForTesting(suiteName: "test.seed.fallthrough")
        // Empty dict -> every track keeps its SynthEngines.default* engine.
        let view = PatternView()
        view.applyDefaults(prefs)
        let kickIdx = view.pending.trackIndex(for: "kick")!
        let expected = SynthEngines.defaultEngines["kick"]!
        let kickType = String(describing: type(of: view.pending.tracks[kickIdx].engine))
        let expectedType = String(describing: type(of: expected))
        #expect(kickType == expectedType)
    }
}
```

If `Karplus` is not the right identifier, run `grep -n "static let all" Sources/GroovyBox/SynthEngines/SynthEngine.swift` and pick any tonal engine identifier from the `SynthEngines.all` registry. Update the test accordingly.

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter PreferenceSeedingTests`
Expected: FAIL with "value of type 'SequencerEngine' has no member 'applyPreferences'".

- [ ] **Step 3: Write the extensions**

```swift
// Sources/GroovyBox/Models/PreferenceSeeding.swift
import Foundation

/// One-shot seed of the engine's master-bus and mixer state from the
/// user's saved preferences. Idempotent. Called exactly once at app
/// launch from `GroovyBoxApp.init()`.
extension SequencerEngine {
    @MainActor
    func applyPreferences(_ preferences: Preferences) {
        masterVolume = preferences.defaultMasterVolume
    }
}

/// One-shot seed of pattern-shaped defaults. Idempotent. Called exactly
/// once at app launch from `GroovyBoxApp.init()`. The `restoreOrSeed`
/// flow in `SessionPersistence` may overwrite the result if a
/// last-session file or default-preset is loaded -- those paths run
/// after this seeding step.
extension PatternView {
    @MainActor
    func applyDefaults(_ preferences: Preferences) {
        // BPM / groove / step count.
        bpm = preferences.defaultBPM
        setGroove(preferences.defaultGrooveStyle)
        if preferences.defaultStepCount != pending.stepCount {
            pending.setStepCount(preferences.defaultStepCount)
        }

        // Per-track: engine override (when present) + global gain / spread / drift.
        for (idx, track) in pending.tracks.enumerated() {
            if let engineId = preferences.defaultEngineByTrack[track.name],
               let engine = SynthEngines.all[engineId] {
                pending.tracks[idx].engine = engine
            }
            pending.tracks[idx].gain = preferences.defaultTrackGain
            pending.tracks[idx].panSpread = preferences.defaultPanSpread
            pending.tracks[idx].timbreDrift = preferences.defaultTimbreDrift
        }

        // Refresh per-track default params + ranges so the UI reflects
        // the (possibly overridden) engine choice.
        loadDefaultsFromEngines()

        needsSwap = true
    }
}
```

If `SynthEngines.all` is keyed by something other than a `String` engine identifier, adjust the lookup. Run `grep -n "static let all" Sources/GroovyBox/SynthEngines/SynthEngine.swift` to confirm the shape; the dictionary must support `[String: any SynthEngine]`-style lookup. If it does not, add a small helper:

```swift
extension SynthEngines {
    static func engine(named name: String) -> (any SynthEngine)? {
        all.first { $0.name == name }
    }
}
```

and call `SynthEngines.engine(named: engineId)` from the loop above.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter PreferenceSeedingTests`
Expected: 5 / 5 passing.

- [ ] **Step 5: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Models/PreferenceSeeding.swift Tests/GroovyBoxTests/PreferenceSeedingTests.swift
git commit -m "feat: seed engine + pattern from preferences at launch"
```

---

## Task 4: `SessionPersistence`

**Files:**
- Create: `Sources/GroovyBox/Models/SessionPersistence.swift`
- Create: `Tests/GroovyBoxTests/SessionPersistenceTests.swift`

`SessionPersistence` owns the last-session file (`~/Library/Application Support/GroovyBox/last-session.groovy`), persists the current pattern on terminate, and restores it (or falls through to defaults / a default preset) on launch.

- [ ] **Step 1: Write the failing test**

```swift
// Tests/GroovyBoxTests/SessionPersistenceTests.swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("SessionPersistence")
@MainActor
struct SessionPersistenceTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)",
                                    isDirectory: true)
        try? FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true)
        return url
    }

    @Test("save then load returns a structurally-equal pattern")
    func saveAndLoadRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let engine = SequencerEngine()
        engine.patternView.bpm = 137
        engine.patternView.setGroove("Straight")

        try SessionPersistence.save(
            patternView: engine.patternView,
            params: engine.patternView.params,
            to: dir)

        let url = dir.appendingPathComponent("last-session.groovy")
        #expect(FileManager.default.fileExists(atPath: url.path))

        let loaded = try SessionPersistence.loadPreset(from: dir)
        #expect(loaded.bpm == 137)
        #expect(loaded.groove == "Straight")
    }

    @Test("loadPreset throws when file is missing")
    func loadMissingFile() {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        #expect(throws: Error.self) {
            _ = try SessionPersistence.loadPreset(from: dir)
        }
    }

    @Test("loadPreset throws when file is corrupt")
    func loadCorruptFile() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let url = dir.appendingPathComponent("last-session.groovy")
        try "not valid json".data(using: .utf8)!.write(to: url)

        #expect(throws: Error.self) {
            _ = try SessionPersistence.loadPreset(from: dir)
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter SessionPersistenceTests`
Expected: FAIL with "cannot find 'SessionPersistence' in scope".

- [ ] **Step 3: Write the file**

```swift
// Sources/GroovyBox/Models/SessionPersistence.swift
import Foundation
import os

/// Owns the `~/Library/Application Support/GroovyBox/last-session.groovy`
/// file that lets the app restore the user's pattern across launches.
/// Save trigger: `NSApplicationWillTerminate` (installed in
/// `GroovyBoxApp.init()`). Load trigger: `restoreOrSeed(into:preferences:)`
/// at launch, AFTER `applyDefaults` has run, so a missing or broken file
/// quietly falls through to the seeded defaults.
enum SessionPersistence {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "SessionPersistence")

    private static let fileName = "last-session.groovy"

    /// Resolved Application Support directory, creating it if needed.
    static func defaultDirectory() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true)
        let dir = support.appendingPathComponent("GroovyBox", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Encode the current pattern + params and write to `dir/last-session.groovy`.
    /// Caller is responsible for choosing `dir` -- in production that's
    /// `defaultDirectory()`; tests pass a temp directory.
    @MainActor
    static func save(patternView: PatternView,
                     params: [String: [String: Double]],
                     to dir: URL) throws {
        let preset = GroovyPreset(pattern: patternView.pending, params: params)
        let data = try preset.encode()
        let url = dir.appendingPathComponent(fileName)
        try data.write(to: url, options: .atomic)
    }

    /// Read and decode the last-session file. Throws on missing file or
    /// decode failure -- caller decides how to handle (typically: log
    /// and fall through to defaults).
    static func loadPreset(from dir: URL) throws -> GroovyPreset {
        let url = dir.appendingPathComponent(fileName)
        let data = try Data(contentsOf: url)
        return try GroovyPreset.decode(from: data)
    }

    /// One-shot launch flow. Decides whether to restore the last session,
    /// load the user's default preset, or leave the seeded defaults
    /// intact. Always returns; never throws -- failures fall through to
    /// the seeded-defaults path with a logged warning.
    @MainActor
    static func restoreOrSeed(into engine: SequencerEngine,
                              preferences: Preferences) {
        switch preferences.startupMode {
        case .blankPattern:
            return
        case .lastPattern:
            do {
                let dir = try defaultDirectory()
                let preset = try loadPreset(from: dir)
                engine.patternView.load(preset: preset)
            } catch {
                log.info("No last-session file or load failed; using seeded defaults: \(String(describing: error), privacy: .public)")
            }
        case .defaultPreset:
            guard let bookmark = preferences.defaultPresetBookmark else {
                log.info("Default-preset mode but no bookmark; using seeded defaults")
                return
            }
            do {
                var stale = false
                let url = try URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withSecurityScope],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale)
                let didStart = url.startAccessingSecurityScopedResource()
                defer {
                    if didStart { url.stopAccessingSecurityScopedResource() }
                }
                let data = try Data(contentsOf: url)
                let preset = try GroovyPreset.decode(from: data)
                engine.patternView.load(preset: preset)
            } catch {
                log.info("Default preset load failed; using seeded defaults: \(String(describing: error), privacy: .public)")
            }
        }
    }
}
```

The `engine.patternView.load(preset:)` call is the existing preset-loading path -- confirm its name with `grep -n "func load" Sources/GroovyBox/Sequencer/PatternView.swift`. From the codebase scan it appears to be `setStepCount(...)` + sub-mutations driven by `loadPreset(_:)` or similar; if the method is named differently, change the call site here. The method must exist already because preset import / export uses it.

`GroovyPreset(pattern:params:)` is similarly an existing initializer; verify with `grep -n "init(pattern" Sources/GroovyBox/Models/GroovyPreset.swift`.

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter SessionPersistenceTests`
Expected: 3 / 3 passing.

- [ ] **Step 5: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Models/SessionPersistence.swift Tests/GroovyBoxTests/SessionPersistenceTests.swift
git commit -m "feat: persist + restore last session"
```

---

## Task 5: `GroovyBoxApp` wiring

**Files:**
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`

This task plugs the new infrastructure into the app's startup and shutdown lifecycle.

- [ ] **Step 1: Update `init()` to seed and restore**

Replace the current `init()` body with:

```swift
init() {
    NSApplication.shared.setActivationPolicy(.regular)
    NSApplication.shared.activate(ignoringOtherApps: true)
    signal(SIGQUIT, SIG_IGN)

    // Preferences-driven launch sequence:
    // 1. Apply defaults to engine + pattern (idempotent).
    // 2. Restore last session / default preset if the user picked that
    //    startupMode. Failures fall through to the defaults applied in
    //    step 1.
    // 3. Install the terminate observer so the user's current pattern
    //    survives the next launch.
    let prefs = Preferences.shared
    engine.applyPreferences(prefs)
    engine.patternView.applyDefaults(prefs)
    SessionPersistence.restoreOrSeed(into: engine, preferences: prefs)

    NotificationCenter.default.addObserver(
        forName: NSApplication.willTerminateNotification,
        object: nil,
        queue: .main
    ) { [engine] _ in
        do {
            let dir = try SessionPersistence.defaultDirectory()
            try SessionPersistence.save(
                patternView: engine.patternView,
                params: engine.patternView.params,
                to: dir)
        } catch {
            // App is exiting; nothing to do beyond logging.
            // (Logger import not added to keep init() compact -- the
            //  inner save / loadPreset paths log on failure already.)
        }
    }
}
```

The `[engine]` capture list on the closure binds the `engine` `@State` value at app construction. `@State` properties are stable for the lifetime of the app, so this is safe.

- [ ] **Step 2: Build the app**

Run: `swift build`
Expected: Clean build, no warnings.

- [ ] **Step 3: Manually verify the launch path**

Run: `swift run`
Expected:
- App launches with the same default groove (`Swing 65%`) and BPM (120) as before -- the seeded defaults match the historic hard-coded values.
- Quit the app (Cmd+Q), then `ls -la ~/Library/Application\ Support/GroovyBox/`. Expected: `last-session.groovy` exists.
- `swift run` again. Expected: same pattern restored. (Visual: BPM and any tweaks survive.)

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/GroovyBoxApp.swift
git commit -m "feat: wire preferences seeding + last-session restore"
```

---

## Task 6: `DynamicsPanel` default ceiling param

**Files:**
- Modify: `Sources/GroovyBox/Views/DynamicsPanel.swift`
- Modify: `Sources/GroovyBox/Views/FXPanel.swift`

Plumb `Preferences.safetyClipCeiling` into `DynamicsPanel` so a fresh pattern's limiter starts at the user-chosen ceiling.

- [ ] **Step 1: Add `defaultLimiterCeiling` parameter to `DynamicsPanel`**

In `Sources/GroovyBox/Views/DynamicsPanel.swift`, replace the `@State` declaration for `ceiling` with one driven by an init parameter:

```swift
struct DynamicsPanel: View {
    @State var threshold: Double = -12
    @State var ratio: Double = 4
    @State var attack: Double = 3
    @State var release: Double = 0
    @State var makeup: Double = 0
    @State var mix: Double = 1.0
    @State var ceiling: Double           // <- now no default
    @State var drive: Double = 0
    @State var bypassed: Bool = false
    @State private var grDb: Float = 0
    @State private var limiterGrDb: Float = 0

    let chain: MasterBusChain
    let onChanged: ([String: Double]) -> Void

    init(chain: MasterBusChain,
         defaultLimiterCeiling: Double = -0.3,
         onChanged: @escaping ([String: Double]) -> Void) {
        self.chain = chain
        self.onChanged = onChanged
        self._ceiling = State(initialValue: defaultLimiterCeiling)
    }

    // ...rest of the file unchanged...
}
```

(The rest of the body stays exactly as it is today.)

- [ ] **Step 2: Pass the pref through from `FXPanel`**

Update the call site at `Sources/GroovyBox/Views/FXPanel.swift:329` from:

```swift
DynamicsPanel(chain: masterBusChain, onChanged: onDynamicsChanged)
```

to:

```swift
DynamicsPanel(
    chain: masterBusChain,
    defaultLimiterCeiling: Double(Preferences.shared.safetyClipCeiling),
    onChanged: onDynamicsChanged)
```

- [ ] **Step 3: Build**

Run: `swift build`
Expected: Clean build.

- [ ] **Step 4: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/DynamicsPanel.swift Sources/GroovyBox/Views/FXPanel.swift
git commit -m "feat: seed limiter ceiling default from preferences"
```

---

## Task 7: General tab expansion (startup mode + accent override)

**Files:**
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`

The `GeneralPreferences` sub-view stays in the same file; we just grow it. Window grows from `480 x 320` to `560 x 420` to fit the upcoming Tracks tab.

- [ ] **Step 1: Update `PreferencesView.body`'s tab list and frame size**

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

        AccessibilityPreferences(preferences: preferences)
            .tabItem { Label("Accessibility", systemImage: "accessibility") }
            .tag(4)
    }
    .frame(width: 560, height: 420)
}
```

- [ ] **Step 2: Replace `GeneralPreferences` with the expanded version**

```swift
private struct GeneralPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                Picker("Theme", selection: $preferences.themeRawValue) {
                    ForEach(ThemeVariant.allCases) { variant in
                        Text(variant.displayName).tag(variant.rawValue)
                    }
                }
                .pickerStyle(.menu)
                Text(themeBlurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Appearance")
            }

            Section {
                Picker("On launch", selection: $preferences.startupMode) {
                    ForEach(StartupMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.menu)

                if preferences.startupMode == .defaultPreset {
                    HStack {
                        Text(defaultPresetLabel)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer()
                        Button("Choose...") { pickDefaultPreset() }
                    }
                }
            } header: {
                Text("Startup")
            } footer: {
                Text("Last pattern resumes where you left off. Blank pattern starts from the Session defaults. Default preset loads the chosen .groovy file.")
            }

            Section {
                AccentOverrideRow(preferences: preferences)
            } header: {
                Text("Accent colour")
            } footer: {
                Text("Overrides the accent of the active theme. Chrome (window backgrounds, materials) stays semantic.")
            }
        }
        .formStyle(.grouped)
    }

    private var themeBlurb: String {
        "System follows the OS appearance. Catppuccin variants override accent colour and per-track lane colours; chrome (window backgrounds, materials) stays semantic."
    }

    private var defaultPresetLabel: String {
        guard let bookmark = preferences.defaultPresetBookmark else {
            return "No file selected"
        }
        var stale = false
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &stale) {
            return url.lastPathComponent
        }
        return "Bookmark unresolved"
    }

    private func pickDefaultPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "groovy")!]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope],
                includingResourceValuesForKeys: nil,
                relativeTo: nil)
            preferences.defaultPresetBookmark = bookmark
        } catch {
            preferences.defaultPresetBookmark = nil
        }
    }
}

private struct AccentOverrideRow: View {
    @Bindable var preferences: Preferences

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("Override theme accent", isOn: Binding(
                get: { isPaletteOverride },
                set: { newValue in
                    if newValue {
                        preferences.accentOverride = .palette(
                            hex: TrackPalette.entries.first?.hex ?? "#007AFF")
                    } else {
                        preferences.accentOverride = .theme
                    }
                }
            ))

            if isPaletteOverride {
                HStack(spacing: 6) {
                    ForEach(TrackPalette.entries, id: \.hex) { entry in
                        Button {
                            preferences.accentOverride = .palette(hex: entry.hex)
                        } label: {
                            Circle()
                                .fill(entry.color)
                                .frame(width: 22, height: 22)
                                .overlay(
                                    Circle()
                                        .stroke(Color.primary,
                                                lineWidth: isSelected(entry) ? 2 : 0))
                        }
                        .buttonStyle(.plain)
                        .help(entry.label)
                    }
                }
            }
        }
    }

    private var isPaletteOverride: Bool {
        if case .palette = preferences.accentOverride { return true }
        return false
    }

    private func isSelected(_ entry: TrackPalette.Entry) -> Bool {
        if case .palette(let hex) = preferences.accentOverride {
            return hex == entry.hex
        }
        return false
    }
}
```

The `Preferences.startupMode` and `Preferences.accentOverride` need to be `@Bindable`-friendly because we use `$preferences.startupMode`. Since `Preferences` is `@Observable`, `@Bindable var preferences` already gives us `$`-binding for any of its stored properties.

- [ ] **Step 3: Build**

Run: `swift build`
Expected: Clean build. If `Preferences.startupMode` doesn't bind via `$`, ensure it's a top-level stored property and not a computed one.

- [ ] **Step 4: Run app and exercise the General tab**

Run: `swift run`
- Open Preferences (Cmd+,).
- Switch theme, switch startup mode (verify the file picker appears for "Default preset"), pick an accent swatch, toggle override off and on.
- Quit and re-launch. Verify the choices persist.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/PreferencesView.swift
git commit -m "feat: General preferences -- startup mode + accent override"
```

---

## Task 8: Session tab

**Files:**
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`

- [ ] **Step 1: Add `SessionPreferences` sub-view**

Add to `PreferencesView.swift`, after `GeneralPreferences`:

```swift
private struct SessionPreferences: View {
    @Bindable var preferences: Preferences

    private var grooveStyles: [String] {
        Array(Const.grooveStyles.keys).sorted()
    }

    var body: some View {
        Form {
            Section {
                Stepper(value: $preferences.defaultBPM,
                        in: 40...240,
                        step: 1) {
                    HStack {
                        Text("Default BPM")
                        Spacer()
                        Text("\(Int(preferences.defaultBPM))")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
            } header: {
                Text("Tempo")
            }

            Section {
                Picker("Groove", selection: $preferences.defaultGrooveStyle) {
                    ForEach(grooveStyles, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Groove")
            }

            Section {
                Picker("Step count", selection: $preferences.defaultStepCount) {
                    Text("16").tag(16)
                    // 32 / 64 light up when v0.8 ships the editor UI.
                }
                .pickerStyle(.menu)
            } header: {
                Text("Pattern length")
            } footer: {
                Text("32 and 64 step patterns ship in a future release.")
            }

            Section {
                Slider(value: Binding(
                    get: { Double(preferences.defaultMasterVolume) },
                    set: { preferences.defaultMasterVolume = Float($0) }
                ), in: 0...1) {
                    Text("Master volume")
                } minimumValueLabel: {
                    Text("0").font(.caption).monospacedDigit()
                } maximumValueLabel: {
                    Text("100").font(.caption).monospacedDigit()
                }
                Text("\(Int(preferences.defaultMasterVolume * 100))%")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } header: {
                Text("Master volume")
            } footer: {
                Text("Used when starting from a blank pattern.")
            }
        }
        .formStyle(.grouped)
    }
}
```

- [ ] **Step 2: Build + manually verify**

Run: `swift build && swift run`
Open Preferences, click Session, exercise every control, quit, re-launch, verify persistence.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/PreferencesView.swift
git commit -m "feat: Session preferences tab"
```

---

## Task 9: Tracks tab (consolidate Editor + per-track engine table + global sliders)

**Files:**
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`

This task merges the existing Editor tab into a new Tracks tab and adds the per-track engine table plus the three global default sliders.

- [ ] **Step 1: Replace `EditorPreferences` with `TracksPreferences`**

Delete `EditorPreferences` and add:

```swift
private struct TracksPreferences: View {
    @Bindable var preferences: Preferences

    private var allEngines: [(id: String, label: String)] {
        // Snapshot the registry once. Adapt the property name if
        // SynthEngines.all is shaped differently.
        SynthEngines.all
            .map { (id: $0.name, label: $0.displayName) }
            .sorted { $0.label < $1.label }
    }

    var body: some View {
        Form {
            Section {
                Toggle("Hide mini step lane",
                       isOn: $preferences.hideMiniStepLane)
                Text(stepLaneBlurb)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } header: {
                Text("Editor")
            }

            Section {
                ForEach(Const.tracks, id: \.self) { track in
                    HStack {
                        Text(track.uppercased())
                            .font(.callout)
                            .frame(width: 80, alignment: .leading)
                        Picker("", selection: engineBinding(for: track)) {
                            Text("Default").tag(Optional<String>.none)
                            ForEach(allEngines, id: \.id) { entry in
                                Text(entry.label)
                                    .tag(Optional<String>(entry.id))
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                    }
                }
            } header: {
                Text("Default engine per track")
            } footer: {
                Text("Override the engine assigned to each track on a fresh pattern. \"Default\" uses the built-in mapping.")
            }

            Section {
                LabelledSlider(label: "Gain", value: Binding(
                    get: { Double(preferences.defaultTrackGain) },
                    set: { preferences.defaultTrackGain = Float($0) }
                ), range: 0...1.5)
                LabelledSlider(label: "Pan spread", value: Binding(
                    get: { Double(preferences.defaultPanSpread) },
                    set: { preferences.defaultPanSpread = Float($0) }
                ), range: 0...1)
                LabelledSlider(label: "Timbre drift", value: Binding(
                    get: { Double(preferences.defaultTimbreDrift) },
                    set: { preferences.defaultTimbreDrift = Float($0) }
                ), range: 0...1)
            } header: {
                Text("Global defaults")
            } footer: {
                Text("Applied to every track on a fresh pattern.")
            }
        }
        .formStyle(.grouped)
    }

    private var stepLaneBlurb: String {
        "Hides the editor's mini step lane for Manual mode (where the main grid above is already the editing surface). Phase and Polyrhythm always show the lane regardless -- their source / shifted / result rows have no other home in the UI."
    }

    private func engineBinding(for track: String) -> Binding<String?> {
        Binding(
            get: { preferences.defaultEngineByTrack[track] },
            set: { newValue in
                var dict = preferences.defaultEngineByTrack
                if let id = newValue {
                    dict[track] = id
                } else {
                    dict.removeValue(forKey: track)
                }
                preferences.defaultEngineByTrack = dict
            })
    }
}

private struct LabelledSlider: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(label)
                Spacer()
                Text(String(format: "%.2f", value))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: $value, in: range)
        }
    }
}
```

If `SynthEngine` doesn't expose a `displayName: String`, fall back to `name` for both id and label. Verify with `grep -n "var name\|displayName" Sources/GroovyBox/SynthEngines/SynthEngine.swift`.

If `SynthEngines.all` is keyed differently (e.g. a `[String: any SynthEngine]` dict), adjust the comprehension accordingly:

```swift
SynthEngines.all
    .map { (id: $0.key, label: $0.value.displayName) }
    .sorted { $0.label < $1.label }
```

- [ ] **Step 2: Build + manually verify**

Run: `swift build && swift run`
Open Preferences, click Tracks. Verify:
- Hide-mini-step-lane toggle persists (this is the renamed Editor field).
- Each row's engine picker shows "Default" plus every registered engine.
- Setting a per-track override + creating a "New pattern" (or restarting with `startupMode = .blankPattern`) makes the override take effect on that lane.
- Global gain / spread / drift sliders persist.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/PreferencesView.swift
git commit -m "feat: Tracks preferences -- per-track engines + global defaults"
```

---

## Task 10: Audio tab

**Files:**
- Modify: `Sources/GroovyBox/Views/PreferencesView.swift`

- [ ] **Step 1: Add `AudioPreferences` sub-view**

Add after `TracksPreferences`:

```swift
private struct AudioPreferences: View {
    @Bindable var preferences: Preferences

    var body: some View {
        Form {
            Section {
                HStack {
                    Text("Sample rate")
                    Spacer()
                    Text("\(Const.sampleRate) Hz")
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            } header: {
                Text("Output")
            } footer: {
                Text("Output device picker arrives in a later release.")
            }

            Section {
                Slider(value: Binding(
                    get: { Double(preferences.safetyClipCeiling) },
                    set: { preferences.safetyClipCeiling = Float($0) }
                ), in: -3...0, step: 0.1) {
                    Text("Safety-clip ceiling")
                } minimumValueLabel: {
                    Text("-3").font(.caption).monospacedDigit()
                } maximumValueLabel: {
                    Text("0").font(.caption).monospacedDigit()
                }
                Text(String(format: "%.1f dBFS", preferences.safetyClipCeiling))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            } header: {
                Text("Safety clip")
            } footer: {
                Text("Initial limiter ceiling for new patterns. Each pattern's limiter remains user-controllable in the master FX panel.")
            }
        }
        .formStyle(.grouped)
    }
}
```

- [ ] **Step 2: Build + manually verify**

Run: `swift build && swift run`
Open Preferences, click Audio. Verify the sample rate display reads `44100 Hz` and the safety-clip slider snaps in 0.1 dB steps from -3 to 0.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/PreferencesView.swift
git commit -m "feat: Audio preferences tab"
```

---

## Task 11: Apply accent override at the theme layer

**Files:**
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`
- Modify: `Sources/GroovyBox/Theme/Theme.swift`

The accent override pref is stored, but nothing yet applies it to the active `Theme`. This task wires the override through `ThemeVariant.makeTheme()` (or, if cleaner, a wrapper at the App level).

- [ ] **Step 1: Add an accent-override-aware constructor**

Pick the cleanest place. Two options -- look at the current shape and pick the one that's a smaller diff:

**Option A** -- override after construction. In `GroovyBoxApp.body`, replace:

```swift
let theme = preferences.themeVariant.makeTheme()
```

with:

```swift
let baseTheme = preferences.themeVariant.makeTheme()
let theme: Theme
if case .palette(let hex) = preferences.accentOverride,
   TrackPalette.isValidHex(hex) {
    theme = baseTheme.withAccent(Color(hex: hex))
} else {
    theme = baseTheme
}
```

**Option B** -- override during construction. Modify `ThemeVariant.makeTheme()` to take an optional accent override.

Option A keeps `Theme` immutable; preferred. Add a `withAccent(_:)` method to `Theme`:

```swift
// In Sources/GroovyBox/Theme/Theme.swift, near the existing extension:
extension Theme {
    /// Returns a copy of this theme with `accent` replaced. Used by the
    /// Preferences accent-override flow. Chrome stays semantic.
    func withAccent(_ newAccent: Color) -> Theme {
        var copy = self
        copy.accent = newAccent
        return copy
    }
}
```

If `Theme` is a `class` rather than a `struct`, make `withAccent` return a new instance with the same fields. Run `grep -n "struct Theme\|class Theme" Sources/GroovyBox/Theme/Theme.swift` to confirm.

- [ ] **Step 2: Build + manually verify**

Run: `swift build && swift run`
- Open Preferences -> General -> toggle "Override theme accent" on, pick Pink.
- Verify track-color pills, knob accents, and other accent-coloured chrome turn pink.
- Toggle off, verify they return to the theme's accent.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/GroovyBoxApp.swift Sources/GroovyBox/Theme/Theme.swift
git commit -m "feat: apply accent override at theme layer"
```

---

## Task 12: TODO.md update

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Cross off Batch 1 sub-bullets**

Replace the existing "Expand the Preferences window" bullet block with:

```markdown
- [ ] Expand the Preferences window -- Batch 2 (export defaults, accessibility extras):
  - Export: default format (WAV 16 / WAV 24 / AIFF / MIDI), default mode (Mix / Stems), default BYPASS FX state, default folder.
  - Accessibility: knob drag sensitivity, double-click-to-reset on/off. (UI font scale slider stays deferred per the Dynamic Type design.)
```

(Remove the General / Session / Per-track / Audio sub-bullets and the seeding-wiring sub-bullet -- those ship in Batch 1.)

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "docs: TODO Batch 1 of preferences expansion shipped"
```

---

## Self-review notes (engineer should verify before running tasks)

1. **`SynthEngines.all` shape.** Tasks 3 and 9 both rely on a way to look up an engine by string identifier. Run:

```bash
grep -n "static let all\|var name" Sources/GroovyBox/SynthEngines/SynthEngine.swift
```

Confirm whether `all` is `[any SynthEngine]` or `[String: any SynthEngine]` and adjust the lookup helpers in those tasks accordingly. If neither shape matches, add a small helper `SynthEngines.engine(named:)` in Task 3 and use it everywhere.

2. **Existing `PatternView.load(preset:)` API.** Task 4's `restoreOrSeed` calls a load method on `PatternView`. Verify the exact name with:

```bash
grep -n "func load\|loadPreset" Sources/GroovyBox/Sequencer/PatternView.swift
```

Some codebases name it `load(_:)`, others `applyPreset(_:)`, others rebuild via direct mutations. Adjust the call site in `SessionPersistence.swift` to match.

3. **`GroovyPreset(pattern:params:)` initializer.** Confirm with:

```bash
grep -n "init(pattern" Sources/GroovyBox/Models/GroovyPreset.swift
```

If the initializer takes more arguments (e.g. master FX state), pass through whatever the import / export code already passes -- the goal is "save-and-restore round-trips."

4. **`Theme` accent property mutability.** Task 11's `withAccent(_:)` requires `accent` to be settable on a copy. If `Theme` is a class with `let` properties, the helper must construct a new `Theme(...)` -- mirror the existing `ThemeVariant.makeTheme()` body.

5. **Test suite name for Preferences.** If a `PreferencesTests.swift` file does not exist, create one in Task 2 instead of appending to `GroovyBoxTests.swift`. Match the existing project convention (each subsystem has its own test file).
