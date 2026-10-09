# Sound Presets Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Persist per-track FX in pattern presets, then let users save one track's sound (engine + params + FX) to a built-in library and recall it onto any track from a menu.

**Architecture:** `TrackFXUIState` becomes forgiving-`Codable` and is embedded in both `TrackPreset` (pattern files) and a new `SoundPreset` (`.groovysound` files). A new `SoundLibrary` enum does file IO in `~/Library/Application Support/GroovyBox/Sounds/`. `SequencerEngine` gains `applyAllTrackFX()` / `applyTrackFX(index:)` (push UI FX state to the audio engine without relying on `FXPanel`) and `applySound(_:to:)`. A new `SoundPresetMenu` view sits next to the ENGINE pulldown in `EditorPanel`.

**Tech Stack:** Swift 6, SwiftUI (`@Observable`), Foundation `JSONEncoder`/`FileManager`, `os.Logger`, Swift Testing. No new dependencies.

**Spec:** `docs/plans/2026-10-09-sound-presets-design.md`

## Global Constraints

- macOS 14+, Swift 6 strict concurrency, no external dependencies.
- No emojis anywhere (code, comments, UI strings, docs, commit messages).
- User-facing strings say "Polytope" if they name the app; code, folders and file names keep "GroovyBox". The library folder is `Application Support/GroovyBox/Sounds/` -- never rename `GroovyBox` there.
- Fonts: `.mono(...)` (the `GroovyTheme.mono` helper). Colours: `@Environment(\.theme)` tokens / semantic system colours, per `docs/UI_GUIDELINES.md`.
- Nothing in this plan touches the audio render callback (`SequencerCallback.swift`). All new code runs on the main thread.
- Backward compatibility: every `.groovy` file that loads today must still load. New fields are decoded with `decodeIfPresent`.
- Commit prefixes `fix:` / `feat:` / `docs:` / `test:` / `refactor:`, first line under 70 characters, ending with the line `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.
- New source files must also be added to `GroovyBox.xcodeproj`: after creating a file under `Sources/`, run `xcodegen generate` and include `GroovyBox.xcodeproj/project.pbxproj` in the commit. If `xcodegen` is missing, stop and report it.
- Run tests with `swift test --filter <SuiteOrTest>` while iterating, and the full `swift test` before each commit.

## Review Focus

1. A `.groovy` file saved before this change (no `fx` key per track) must open and leave every track with default FX, not the FX of the previously loaded pattern. (Test in Task 2.)
2. A user who loads a pattern whose tracks have a BPM-synced delay must hear the delay at the loaded tempo, even for tracks not shown in the FX panel. (Test in Task 2: `applyAllTrackFXUsesLoadedBPM` measures the echo position.)
3. A sound preset file hand-edited or saved by a newer build with an unknown engine name, extra keys or missing FX fields must not crash `list()` and must not wipe the track if somehow applied. (Tests in Tasks 1, 4 and 5.)
4. A sound name containing `/`, `:`, only whitespace, or 300 characters must save to a valid file and show its original name in the menu. (Test in Task 4.)
5. Loading a sound saved from a different engine must not leave stale params from the track's old engine (e.g. the kick's `pitch_start` lingering on a hihat). (Test in Task 5.)

---

### Task 1: Make `TrackFXUIState` forgiving-Codable

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/TrackFXUIState.swift` (add an extension at the end of the file)
- Test: `Tests/GroovyBoxTests/TrackFXUIStateCodableTests.swift` (create)

**Interfaces:**
- Consumes: nothing new.
- Produces: `extension TrackFXUIState: Codable` with synthesized `CodingKeys` and `encode(to:)`, and a custom `init(from:)` where every field is optional in the JSON and falls back to the property default. Later tasks encode/decode `TrackFXUIState` directly.

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/TrackFXUIStateCodableTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("TrackFXUIState Codable")
struct TrackFXUIStateCodableTests {

    private func isJSONBool(_ value: Any) -> Bool {
        CFGetTypeID(value as CFTypeRef) == CFBooleanGetTypeID()
    }

    @Test("round-trips non-default values")
    func roundTrip() throws {
        var s = TrackFXUIState()
        s.filterOn = true
        s.filterType = 1
        s.filterFreq = 2345
        s.crushBits = 6
        s.delayType = 3
        s.dlSyncBBD = true
        s.reverbType = 2
        s.rvMix = 0.8
        let data = try JSONEncoder().encode(s)
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: data)
        #expect(decoded == s)
    }

    @Test("empty object decodes to defaults")
    func emptyDecodesToDefaults() throws {
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data("{}".utf8))
        #expect(decoded == TrackFXUIState())
    }

    @Test("a single present field overrides only that field")
    func partialDecode() throws {
        let json = #"{"filterOn": true, "filterFreq": 440}"#
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data(json.utf8))
        var expected = TrackFXUIState()
        expected.filterOn = true
        expected.filterFreq = 440
        #expect(decoded == expected)
    }

    @Test("unknown keys are ignored")
    func unknownKeys() throws {
        let json = #"{"filterOn": true, "someFutureKnob": 12}"#
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: Data(json.utf8))
        #expect(decoded.filterOn == true)
    }

    @Test("every stored property is encoded")
    func encodesEveryProperty() throws {
        let dict = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        let labels = Set(Mirror(reflecting: TrackFXUIState()).children.compactMap(\.label))
        #expect(Set(dict.keys) == labels)
    }

    @Test("every stored property is decoded (no field forgotten in init(from:))")
    func decodesEveryProperty() throws {
        let base = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(TrackFXUIState())) as? [String: Any])
        // Change every value away from its default.
        var bumped: [String: Any] = [:]
        for (key, value) in base {
            if isJSONBool(value) {
                bumped[key] = !((value as? Bool) ?? false)
            } else if let d = value as? Double {
                bumped[key] = d + 1
            }
        }
        #expect(bumped.count == base.count)
        let data = try JSONSerialization.data(withJSONObject: bumped)
        let decoded = try JSONDecoder().decode(TrackFXUIState.self, from: data)
        let reencoded = try #require(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(decoded)) as? [String: Any])
        for (key, value) in bumped {
            #expect((reencoded[key] as? NSNumber) == (value as? NSNumber), "field \(key) was not decoded")
        }
    }
}
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter TrackFXUIStateCodableTests`
Expected: compile failure, "type 'TrackFXUIState' does not conform to protocol 'Decodable'" (or similar).

- [ ] **Step 3: Implement**

Append to `Sources/GroovyBox/Sequencer/TrackFXUIState.swift`. Keep the property list in the same order and grouping as the struct. The extension lives in the same file, so Swift still synthesizes `CodingKeys` and `encode(to:)`, and the memberwise / default `init()` is preserved.

```swift
// MARK: - Persistence

/// Saved in pattern presets (`TrackPreset.fx`) and sound presets
/// (`SoundPreset.fx`). Decoding is forgiving per field: a missing key
/// keeps the property default, so files written before a field existed
/// still load. Unknown keys are ignored. Encoding is synthesized.
extension TrackFXUIState: Codable {
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var s = self
        func read<T: Decodable>(_ key: CodingKeys, _ path: WritableKeyPath<TrackFXUIState, T>) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: key) { s[keyPath: path] = v }
        }
        // Per-track FX (filter / crusher / stutter)
        try read(.filterOn, \.filterOn)
        try read(.filterType, \.filterType)
        try read(.filterFreq, \.filterFreq)
        try read(.filterRes, \.filterRes)
        try read(.crushOn, \.crushOn)
        try read(.crushRate, \.crushRate)
        try read(.crushBits, \.crushBits)
        try read(.stutterOn, \.stutterOn)
        try read(.stutterLen, \.stutterLen)
        // Delay -- core
        try read(.delayType, \.delayType)
        try read(.dlTime, \.dlTime)
        try read(.dlFeedback, \.dlFeedback)
        try read(.dlMix, \.dlMix)
        // Delay -- Euclidean
        try read(.dlSteps, \.dlSteps)
        try read(.dlTaps, \.dlTaps)
        try read(.dlDecay, \.dlDecay)
        try read(.dlFilter, \.dlFilter)
        // Delay -- BBD
        try read(.dlDrive, \.dlDrive)
        try read(.dlTone, \.dlTone)
        try read(.dlLfoRate, \.dlLfoRate)
        try read(.dlLfoDepth, \.dlLfoDepth)
        try read(.dlChip, \.dlChip)
        // Delay -- Per-Band
        try read(.dlBands, \.dlBands)
        try read(.dlBase, \.dlBase)
        try read(.dlSpread, \.dlSpread)
        try read(.dlTilt, \.dlTilt)
        // Delay -- Pitch-Shift
        try read(.dlShift, \.dlShift)
        try read(.dlGrain, \.dlGrain)
        // Delay -- Waveguide
        try read(.dlFreq, \.dlFreq)
        try read(.dlPreset, \.dlPreset)
        try read(.dlLoss, \.dlLoss)
        try read(.dlImpedance, \.dlImpedance)
        // Delay -- BPM sync
        try read(.dlSyncEuclid, \.dlSyncEuclid)
        try read(.dlDivEuclid, \.dlDivEuclid)
        try read(.dlSyncBBD, \.dlSyncBBD)
        try read(.dlDivBBD, \.dlDivBBD)
        try read(.dlSyncPitch, \.dlSyncPitch)
        try read(.dlDivPitch, \.dlDivPitch)
        // Reverb -- core
        try read(.reverbType, \.reverbType)
        try read(.rvSize, \.rvSize)
        try read(.rvPredelay, \.rvPredelay)
        try read(.rvDecay, \.rvDecay)
        try read(.rvDamping, \.rvDamping)
        try read(.rvDiffusion, \.rvDiffusion)
        try read(.rvLowCut, \.rvLowCut)
        try read(.rvHighCut, \.rvHighCut)
        try read(.rvMix, \.rvMix)
        // Reverb -- Spring / FDN extras
        try read(.rvTension, \.rvTension)
        try read(.rvBounce, \.rvBounce)
        try read(.rvTone, \.rvTone)
        try read(.rvDrive, \.rvDrive)
        try read(.rvMod, \.rvMod)
        // Reverb -- Granular extras
        try read(.rvDensity, \.rvDensity)
        try read(.rvGrain, \.rvGrain)
        try read(.rvPitch, \.rvPitch)
        try read(.rvSpread, \.rvSpread)
        // Reverb -- Modal extras
        try read(.rvModes, \.rvModes)
        try read(.rvInharm, \.rvInharm)
        self = s
    }
}
```

Before running: open the struct and confirm this list matches every stored property exactly (the struct is the source of truth; the `decodesEveryProperty` test will also catch a miss). If the compiler rejects the nested function capturing `s`, replace `read` with a local closure `let read = { ... }` per type, or inline `if let v = try c.decodeIfPresent(...) { s.x = v }` lines -- the behaviour must stay identical.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter TrackFXUIStateCodableTests`
Expected: 6 tests pass.

- [ ] **Step 5: Run the full suite**

Run: `swift test`
Expected: all tests pass (TrackFXUIState had no Codable conformance before, so nothing else should change).

Do not commit yet; Task 2 completes the `fix:` commit.

---

### Task 2: Persist track FX in pattern presets and push them on load

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift` (`TrackPreset` struct ~line 34-95; `GroovyPreset.from` ~line 176-215)
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (`loadPreset(_:)` ~line 434-498)
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (add methods near `setTrackFX(index:state:)` ~line 337; add a test accessor next to `testDelayProcessors` ~line 372)
- Modify: `Sources/GroovyBox/ContentView.swift` (`openPreset()`)
- Modify: `Sources/GroovyBox/Models/SessionPersistence.swift` (`restoreOrSeed`, both `.lastPattern` and `.defaultPreset` branches)
- Test: `Tests/GroovyBoxTests/PresetTests.swift`, `Tests/GroovyBoxTests/SessionPersistenceTests.swift`, `Tests/GroovyBoxTests/SequencerEngineTests.swift`, `Tests/GroovyBoxTests/DelayWiringTests.swift`

**Interfaces:**
- Consumes: `TrackFXUIState: Codable` (Task 1).
- Produces:
  - `TrackPreset.fx: TrackFXUIState?` and a new trailing init parameter `fx: TrackFXUIState? = nil`.
  - `SequencerEngine.applyTrackFX(index: Int)` -- pushes filter/crush/stutter, delay and reverb for one track from `patternView.trackFX(Const.tracks[index])`.
  - `SequencerEngine.applyAllTrackFX()` -- calls `applyTrackFX(index:)` for every track.
  - `SequencerEngine.testTrackFXStates: [FXState]` (internal test accessor).

- [ ] **Step 1: Write the failing tests**

Append to `PresetTests` in `Tests/GroovyBoxTests/PresetTests.swift`:

```swift
    @Test("TrackPreset round-trips fx")
    func trackPresetFXRoundTrip() throws {
        var fx = TrackFXUIState()
        fx.filterOn = true
        fx.filterFreq = 900
        let tp = TrackPreset(name: "kick", steps: [true], velocities: [1], gain: 1, muted: false,
                             patternOffset: 0, panSpread: 0, timbreDrift: 0,
                             rhythmMode: RhythmModeCodable(from: .manual),
                             synthParams: [:], engineName: "PitchSweepDrum", fx: fx)
        let data = try JSONEncoder().encode(tp)
        let decoded = try JSONDecoder().decode(TrackPreset.self, from: data)
        #expect(decoded.fx == fx)
    }

    @Test("TrackPreset without fx key decodes with fx == nil")
    func trackPresetLegacyNoFX() throws {
        let json = #"""
        {"name":"kick","steps":[true],"velocities":[1],"gain":1,"muted":false,
         "patternOffset":0,"panSpread":0,"timbreDrift":0,
         "rhythmMode":{"type":"manual"},"synthParams":{},"engineName":"PitchSweepDrum"}
        """#
        let decoded = try JSONDecoder().decode(TrackPreset.self, from: Data(json.utf8))
        #expect(decoded.fx == nil)
    }
```

Append a new `@MainActor` suite to `Tests/GroovyBoxTests/PresetTests.swift` (separate struct, because the existing suite is not `@MainActor`):

```swift
@Suite("Preset FX persistence")
@MainActor
struct PresetFXPersistenceTests {

    @Test("track FX survive GroovyPreset save and load")
    func fxSurviveSaveLoad() throws {
        let source = SequencerEngine()
        var kickFX = source.patternView.trackFX("kick")
        kickFX.filterOn = true
        kickFX.filterFreq = 750
        source.patternView.setTrackFX("kick", kickFX)
        var hatFX = source.patternView.trackFX("hihat")
        hatFX.reverbType = 2
        hatFX.rvMix = 0.6
        source.patternView.setTrackFX("hihat", hatFX)

        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        let target = SequencerEngine()
        target.patternView.loadPreset(try GroovyPreset.decode(from: data))

        #expect(target.patternView.trackFX("kick") == kickFX)
        #expect(target.patternView.trackFX("hihat") == hatFX)
    }

    @Test("loading a preset without fx resets FX to defaults")
    func legacyPresetResetsFX() throws {
        let engine = SequencerEngine()
        var dirty = engine.patternView.trackFX("snare")
        dirty.crushOn = true
        engine.patternView.setTrackFX("snare", dirty)

        var preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        for i in preset.tracks.indices { preset.tracks[i].fx = nil }
        engine.patternView.loadPreset(preset)

        #expect(engine.patternView.trackFX("snare") == TrackFXUIState())
    }
}
```

Add a new `@MainActor` suite at the end of `Tests/GroovyBoxTests/SequencerEngineTests.swift` (the existing `SequencerEngineTests` suite is not `@MainActor`):

```swift
@Suite("SequencerEngine FX apply")
@MainActor
struct SequencerEngineFXApplyTests {
```

containing this test, then close the struct with `}`:

```swift
    @Test("applyAllTrackFX pushes every track's UI FX to the audio state")
    func applyAllTrackFXPushes() {
        let engine = SequencerEngine()
        for (i, name) in Const.tracks.enumerated() {
            var fx = engine.patternView.trackFX(name)
            fx.filterOn = i.isMultiple(of: 2)
            fx.crushOn = !i.isMultiple(of: 2)
            fx.crushBits = Double(4 + i)
            engine.patternView.setTrackFX(name, fx)
        }
        engine.applyAllTrackFX()
        let states = engine.testTrackFXStates
        for i in Const.tracks.indices {
            #expect(states[i].filterOn == i.isMultiple(of: 2))
            #expect(states[i].crushOn == !i.isMultiple(of: 2))
            #expect(states[i].crushBits == 4 + i)
        }
    }

Add the BPM-synced delay check to `Tests/GroovyBoxTests/DelayWiringTests.swift`, next to the existing `presetLoadResyncsDelays` test (line ~269), which already measures where the first echo lands. Copy that test into a new one named `applyAllTrackFXUsesLoadedBPM` (display name "applyAllTrackFX pushes BPM-synced delays at the loaded tempo") and change only the "push" part:

- Keep the same `uiState` setup (Euclidean, `dlSyncEuclid = true`, 1/4 division, E(4,4), feedback 0, mix 1) and the same `firstEchoPos` helper (copy it from `bpmResyncReachesAllTracks`, line ~140, if it is local to that test).
- Instead of calling `engine.setTrackDelay(...)` and `engine.setBPM(...)`, do:

```swift
        engine.patternView.setTrackFX(trackName, uiState)
        engine.patternView.bpm = bpmNew          // as if a 240 BPM preset was just loaded
        engine.applyAllTrackFX()
```

- Then assert, as the original does for its post-load phase, that the first echo is within `tolerance` of `samplesAtNew` (250 ms at 240 BPM), not `samplesAtStart`.

Append to `Tests/GroovyBoxTests/SessionPersistenceTests.swift`:

```swift
    @Test("last-session restore brings back track FX")
    func restoreBringsBackFX() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }

        let source = SequencerEngine()
        var fx = source.patternView.trackFX("clap")
        fx.stutterOn = true
        fx.stutterLen = 8
        source.patternView.setTrackFX("clap", fx)
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        target.patternView.loadPreset(preset)
        target.applyAllTrackFX()

        #expect(target.patternView.trackFX("clap") == fx)
        let idx = Const.tracks.firstIndex(of: "clap")!
        #expect(target.testTrackFXStates[idx].stutterOn == true)
    }
```

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter "PresetTests|PresetFXPersistenceTests|SequencerEngineFXApplyTests|SessionPersistence|DelayWiringTests"`
Expected: compile failures (`fx` is not a member of `TrackPreset`; `applyAllTrackFX` / `testTrackFXStates` not found).

- [ ] **Step 3: Add `fx` to `TrackPreset`**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, inside `struct TrackPreset`, after `customColor`:

```swift
    /// Per-track FX chain (filter / crusher / stutter / delay / reverb).
    /// `nil` in files written before 2026-10-09; loading such a file
    /// resets the track's FX to defaults.
    var fx: TrackFXUIState?
```

Add `fx: TrackFXUIState? = nil` as the last parameter of `init(name:...)` and assign `self.fx = fx`. In `init(from:)`, after `customColor`, add:

```swift
        fx = try c.decodeIfPresent(TrackFXUIState.self, forKey: .fx)
```

(`TrackPreset` encodes via the synthesized `encode(to:)`, which picks up `fx` automatically.)

- [ ] **Step 4: Save FX in `GroovyPreset.from`**

In `GroovyPreset.from(patternView:engine:)`, add to the `TrackPreset(...)` call after `customColor: track.customColor`:

```swift
                    customColor: track.customColor,
                    fx: patternView.trackFX(track.name)
```

- [ ] **Step 5: Restore FX in `PatternView.loadPreset`**

In `loadPreset(_:)`, inside the `for trackPreset in preset.tracks` loop, after the `customColor` line:

```swift
            // Track FX: a preset without `fx` (pre-2026-10-09) resets to
            // defaults so the previous pattern's FX do not leak through.
            trackFXUIState[trackPreset.name] = trackPreset.fx ?? TrackFXUIState()
```

Update the doc comment on `loadPreset` so the WARNING reads: "callers must follow up with engine.setBPM(patternView.bpm) and engine.applyAllTrackFX() to resync BPM-locked delays and push the restored FX to the audio engine."

- [ ] **Step 6: Add `applyTrackFX(index:)`, `applyAllTrackFX()` and the test accessor**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, directly below `setTrackFX(index:state:)`:

```swift
    /// Push one track's UI FX state (filter / crusher / stutter, delay,
    /// reverb) to the audio engine. FXPanel only pushes for the track it
    /// shows; preset loads, session restore and sound presets change FX
    /// for tracks that may not be on screen, so they call this instead.
    func applyTrackFX(index: Int) {
        guard index >= 0 && index < Const.tracks.count else { return }
        let ui = patternView.trackFX(Const.tracks[index])
        setTrackFX(index: index, state: ui.toFXState())
        setTrackDelay(index: index, type: Int(ui.delayType), params: ui.delayParams(bpm: patternView.bpm))
        setTrackReverb(index: index, type: Int(ui.reverbType), params: ui.reverbParams)
    }

    /// Push every track's UI FX state to the audio engine. Call after any
    /// preset load, once BPM is set (BPM-synced delays read it).
    func applyAllTrackFX() {
        for index in Const.tracks.indices {
            applyTrackFX(index: index)
        }
    }
```

Next to `testDelayProcessors`:

```swift
    /// Internal test accessor for the per-track filter / crusher / stutter
    /// audio state. Only accessible via `@testable import`.
    var testTrackFXStates: [FXState] { trackFX }
```

- [ ] **Step 7: Call `applyAllTrackFX()` after every preset load**

In `ContentView.openPreset()`, directly after `engine.setBPM(engine.patternView.bpm)`:

```swift
            engine.applyAllTrackFX()
```

In `SessionPersistence.restoreOrSeed`, in the `.lastPattern` branch directly after `engine.setBPM(engine.patternView.bpm)`, and in the `.defaultPreset` branch directly after its `engine.setBPM(engine.patternView.bpm)`, add the same line. Extend the existing comment above each `setBPM` with: "applyAllTrackFX then pushes the restored per-track FX (FXPanel only pushes for the visible track)."

- [ ] **Step 8: Run the tests to verify they pass**

Run: `swift test --filter "PresetTests|PresetFXPersistenceTests|SequencerEngineFXApplyTests|SessionPersistence|DelayWiringTests|TrackFXUIStateCodableTests"`
Expected: all pass.

- [ ] **Step 9: Run the full suite**

Run: `swift test`
Expected: all pass.

- [ ] **Step 10: Commit (Tasks 1 + 2)**

```bash
git add Sources/GroovyBox/Sequencer/TrackFXUIState.swift Sources/GroovyBox/Models/GroovyPreset.swift \
  Sources/GroovyBox/Sequencer/PatternView.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift \
  Sources/GroovyBox/ContentView.swift Sources/GroovyBox/Models/SessionPersistence.swift \
  Tests/GroovyBoxTests/TrackFXUIStateCodableTests.swift Tests/GroovyBoxTests/PresetTests.swift \
  Tests/GroovyBoxTests/SessionPersistenceTests.swift Tests/GroovyBoxTests/SequencerEngineTests.swift \
  Tests/GroovyBoxTests/DelayWiringTests.swift
git commit -m "fix: persist track FX in presets and last session

Track FX lived only in memory, so opening a preset or relaunching
reset every track's filter, crusher, stutter, delay and reverb.
TrackFXUIState is now Codable (forgiving per field), saved per
track, and pushed to the audio engine after every load.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

(`TrackFXUIStateCodableTests.swift` is a test file; SwiftPM picks it up without xcodegen. No new files under `Sources/` in this commit.)

---

### Task 3: `SoundPreset` model

**Files:**
- Create: `Sources/GroovyBox/Models/SoundPreset.swift`
- Test: `Tests/GroovyBoxTests/SoundPresetTests.swift` (create)

**Interfaces:**
- Consumes: `TrackFXUIState: Codable` (Task 1); `PatternView.engineName(for:)`, `PatternView.params`, `PatternView.trackFX(_:)`.
- Produces:
  ```swift
  struct SoundPreset: Codable, Equatable {
      var version: Int = 1
      var name: String
      var engineName: String
      var synthParams: [String: Double]
      var fx: TrackFXUIState
      static let fileExtension = "groovysound"
      @MainActor static func from(patternView: PatternView, track: String, name: String) -> SoundPreset
      func encode() throws -> Data
      static func decode(from data: Data) throws -> SoundPreset
  }
  ```

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/SoundPresetTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("SoundPreset")
@MainActor
struct SoundPresetTests {

    @Test("encode/decode round-trip")
    func roundTrip() throws {
        var fx = TrackFXUIState()
        fx.reverbType = 1
        let preset = SoundPreset(name: "Fat Snare", engineName: "DualOscNoise",
                                 synthParams: ["coupling": 0.3], fx: fx)
        let decoded = try SoundPreset.decode(from: preset.encode())
        #expect(decoded == preset)
        #expect(decoded.version == 1)
    }

    @Test("from(patternView:) captures engine, params and FX of the track")
    func capturesTrack() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        var fx = pv.trackFX("snare")
        fx.filterOn = true
        pv.setTrackFX("snare", fx)
        pv.params["snare"]?["coupling"] = 0.42

        let preset = SoundPreset.from(patternView: pv, track: "snare", name: "My Snare")

        #expect(preset.name == "My Snare")
        #expect(preset.engineName == pv.engineName(for: "snare"))
        #expect(preset.synthParams == (pv.params["snare"] ?? [:]))
        #expect(preset.fx == fx)
    }

    @Test("decoding tolerates missing fx fields and unknown keys")
    func forgivingDecode() throws {
        let json = #"""
        {"version":1,"name":"X","engineName":"DualOscNoise","synthParams":{},
         "fx":{"filterOn":true},"futureField":"ignored"}
        """#
        let decoded = try SoundPreset.decode(from: Data(json.utf8))
        #expect(decoded.fx.filterOn == true)
        #expect(decoded.fx.filterFreq == TrackFXUIState().filterFreq)
    }
}
```


- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter SoundPresetTests`
Expected: compile failure, "cannot find 'SoundPreset' in scope".

- [ ] **Step 3: Implement**

Create `Sources/GroovyBox/Models/SoundPreset.swift`:

```swift
import Foundation

/// One track's sound: synth engine, its params, and the track FX chain.
/// Saved as `.groovysound` JSON in the sound library (`SoundLibrary`).
/// Deliberately excludes mix (gain / pan / spread / drift), pattern,
/// notes, colour and display name -- loading a sound must not change
/// the target track's groove or balance.
struct SoundPreset: Codable, Equatable {
    var version: Int = 1
    /// Display name shown in the Sound menu. The file name is derived
    /// from it but is not the source of truth.
    var name: String
    /// `SynthEngine.name` of the engine that made this sound.
    var engineName: String
    var synthParams: [String: Double]
    var fx: TrackFXUIState

    static let fileExtension = "groovysound"

    /// Capture the current sound of `track`.
    @MainActor
    static func from(patternView: PatternView, track: String, name: String) -> SoundPreset {
        SoundPreset(
            name: name,
            engineName: patternView.engineName(for: track),
            synthParams: patternView.params[track] ?? [:],
            fx: patternView.trackFX(track)
        )
    }

    /// Pretty-printed JSON, same settings as `GroovyPreset.encode()`.
    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(from data: Data) throws -> SoundPreset {
        try JSONDecoder().decode(SoundPreset.self, from: data)
    }
}
```

Note: the synthesized decoder requires `version` in the JSON even though it has a default; every file this code writes includes it, so no custom decoder is needed.

- [ ] **Step 4: Regenerate the Xcode project**

Run: `xcodegen generate`
Expected: "Created project at .../GroovyBox.xcodeproj". `git diff --stat GroovyBox.xcodeproj` shows `SoundPreset.swift` added.

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter SoundPresetTests`
Expected: 3 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Models/SoundPreset.swift Tests/GroovyBoxTests/SoundPresetTests.swift GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: add SoundPreset model for per-track sounds

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 4: `SoundLibrary` file storage

**Files:**
- Create: `Sources/GroovyBox/Models/SoundLibrary.swift`
- Test: `Tests/GroovyBoxTests/SoundLibraryTests.swift` (create)

**Interfaces:**
- Consumes: `SoundPreset` (Task 3); `SessionPersistence.defaultDirectory()`.
- Produces:
  ```swift
  enum SoundLibrary {
      static func defaultDirectory() throws -> URL          // .../GroovyBox/Sounds, created on demand
      static func fileName(for name: String) -> String       // sanitised, with extension
      static func list(in dir: URL) -> [SoundPreset]         // sorted, broken files skipped
      static func exists(named name: String, in dir: URL) -> Bool
      static func save(_ preset: SoundPreset, in dir: URL) throws
  }
  ```

- [ ] **Step 1: Write the failing tests**

Create `Tests/GroovyBoxTests/SoundLibraryTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("SoundLibrary")
struct SoundLibraryTests {
    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-sounds-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func preset(_ name: String, engine: String = "DualOscNoise") -> SoundPreset {
        SoundPreset(name: name, engineName: engine, synthParams: [:], fx: TrackFXUIState())
    }

    @Test("save then list returns the preset")
    func saveAndList() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Snappy"), in: dir)
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Snappy"])
        #expect(SoundLibrary.exists(named: "Snappy", in: dir))
    }

    @Test("list is sorted case-insensitively")
    func sorted() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        for n in ["beta", "Alpha", "gamma"] { try SoundLibrary.save(preset(n), in: dir) }
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Alpha", "beta", "gamma"])
    }

    @Test("saving the same name overwrites")
    func overwrite() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Kick", engine: "PitchSweepDrum"), in: dir)
        try SoundLibrary.save(preset("Kick", engine: "FM2Op"), in: dir)
        let all = SoundLibrary.list(in: dir)
        #expect(all.count == 1)
        #expect(all.first?.engineName == "FM2Op")
    }

    @Test("a corrupt file is skipped, the rest still list")
    func corruptSkipped() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Good"), in: dir)
        try Data("not json".utf8).write(to: dir.appendingPathComponent("bad.groovysound"))
        try Data("{}".utf8).write(to: dir.appendingPathComponent("other.txt"))
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Good"])
    }

    @Test("missing directory lists as empty")
    func missingDir() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nope-\(UUID().uuidString)")
        #expect(SoundLibrary.list(in: dir).isEmpty)
    }

    @Test("file names are sanitised but the display name is kept")
    func sanitising() throws {
        #expect(SoundLibrary.fileName(for: "a/b:c") == "a-b-c.groovysound")
        #expect(SoundLibrary.fileName(for: "   ") == "Untitled.groovysound")
        #expect(SoundLibrary.fileName(for: "  Pad  ") == "Pad.groovysound")
        let long = String(repeating: "x", count: 300)
        #expect(SoundLibrary.fileName(for: long) == String(repeating: "x", count: 100) + ".groovysound")

        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("Hat / Open: 2"), in: dir)
        #expect(SoundLibrary.list(in: dir).map(\.name) == ["Hat / Open: 2"])
        #expect(SoundLibrary.exists(named: "Something Else", in: dir) == false)
        #expect(SoundLibrary.exists(named: "Hat / Open: 2", in: dir))
    }

    @Test("names that sanitise to the same file count as the same preset")
    func collidingNames() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        try SoundLibrary.save(preset("a/b"), in: dir)
        #expect(SoundLibrary.exists(named: "a:b", in: dir))
    }
}
```

Collision behaviour (two names mapping to the same file) is covered by `collidingNames`.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter SoundLibraryTests`
Expected: compile failure, "cannot find 'SoundLibrary' in scope".

- [ ] **Step 3: Implement**

Create `Sources/GroovyBox/Models/SoundLibrary.swift`:

```swift
import Foundation
import os

/// File storage for sound presets: one `.groovysound` JSON file per
/// sound in `~/Library/Application Support/GroovyBox/Sounds/` (inside the
/// sandbox container; the GroovyBox folder name is intentional).
/// Every function takes the directory so tests can use a temp folder.
enum SoundLibrary {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "SoundLibrary")

    private static let maxFileNameLength = 100

    /// `.../Application Support/GroovyBox/Sounds`, created if needed.
    static func defaultDirectory() throws -> URL {
        let dir = try SessionPersistence.defaultDirectory()
            .appendingPathComponent("Sounds", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// File name for a display name: `/` and `:` become `-`, surrounding
    /// whitespace is trimmed, length is capped, empty becomes "Untitled".
    static func fileName(for name: String) -> String {
        var base = name
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if base.count > maxFileNameLength {
            base = String(base.prefix(maxFileNameLength))
        }
        if base.isEmpty { base = "Untitled" }
        return base + "." + SoundPreset.fileExtension
    }

    /// Every decodable sound in `dir`, sorted by name (case-insensitive).
    /// Unreadable files are logged and skipped; a missing folder is empty.
    static func list(in dir: URL) -> [SoundPreset] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil)) ?? []
        var presets: [SoundPreset] = []
        for url in urls where url.pathExtension == SoundPreset.fileExtension {
            do {
                presets.append(try SoundPreset.decode(from: Data(contentsOf: url)))
            } catch {
                log.error("Skipping unreadable sound \(url.lastPathComponent, privacy: .public): \(String(describing: error), privacy: .public)")
            }
        }
        return presets.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// True when saving `name` would replace an existing file.
    static func exists(named name: String, in dir: URL) -> Bool {
        FileManager.default.fileExists(
            atPath: dir.appendingPathComponent(fileName(for: name)).path)
    }

    /// Write `preset` atomically, replacing any file with the same
    /// sanitised name. Callers confirm overwrites before calling.
    static func save(_ preset: SoundPreset, in dir: URL) throws {
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName(for: preset.name))
        try preset.encode().write(to: url, options: .atomic)
    }
}
```

- [ ] **Step 4: Regenerate the Xcode project**

Run: `xcodegen generate`

- [ ] **Step 5: Run the tests to verify they pass**

Run: `swift test --filter SoundLibraryTests`
Expected: 7 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Models/SoundLibrary.swift Tests/GroovyBoxTests/SoundLibraryTests.swift GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: add SoundLibrary for .groovysound files

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 5: `SequencerEngine.applySound(_:to:)`

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift` (add below `setEngine(track:engine:)` ~line 504)
- Test: `Tests/GroovyBoxTests/SoundPresetTests.swift` (add a suite)

**Interfaces:**
- Consumes: `SoundPreset` (Task 3); `applyTrackFX(index:)` (Task 2); `SynthEngines.all`; `PatternView.setEngine(track:engine:)`, `PatternView.params`, `PatternView.setTrackFX(_:_:)`; `sampleCache?.invalidate(track:userParams:resetDrift:)`.
- Produces: `@discardableResult func applySound(_ sound: SoundPreset, to track: String) -> Bool` -- `false` (and no change) when the engine name is unknown or the track does not exist.

- [ ] **Step 1: Write the failing tests**

Append to `Tests/GroovyBoxTests/SoundPresetTests.swift`:

```swift
@Suite("SequencerEngine.applySound")
@MainActor
struct ApplySoundTests {

    @Test("switches engine, merges params, replaces FX")
    func applies() throws {
        let engine = SequencerEngine()
        let pv = engine.patternView
        let target = try #require(SynthEngines.all.first { $0.name == "FM2Op" })
        let someKey = try #require(target.defaultParams.keys.sorted().first)
        var fx = TrackFXUIState()
        fx.crushOn = true
        fx.crushBits = 5
        let sound = SoundPreset(name: "Bell", engineName: target.name,
                                synthParams: [someKey: 0.123, "not_a_real_key": 9], fx: fx)

        let ok = engine.applySound(sound, to: "hihat")

        #expect(ok)
        #expect(pv.engineName(for: "hihat") == target.name)
        let params = try #require(pv.params["hihat"])
        #expect(params[someKey] == 0.123)
        #expect(params["not_a_real_key"] == nil)
        #expect(Set(params.keys) == Set(target.defaultParams.keys))
        #expect(pv.trackFX("hihat") == fx)
        let idx = try #require(Const.tracks.firstIndex(of: "hihat"))
        #expect(engine.testTrackFXStates[idx].crushOn == true)
    }

    @Test("does not leave the old engine's params behind")
    func noStaleParams() throws {
        let engine = SequencerEngine()
        let pv = engine.patternView
        let kickKeys = Set(pv.params["kick"]?.keys ?? [:].keys)
        let target = try #require(SynthEngines.all.first { $0.name == "MetallicPartials" })
        let sound = SoundPreset(name: "Hat", engineName: target.name, synthParams: [:], fx: TrackFXUIState())
        engine.applySound(sound, to: "kick")
        let stale = kickKeys.subtracting(target.defaultParams.keys)
        #expect(stale.allSatisfy { pv.params["kick"]?[$0] == nil })
    }

    @Test("leaves pattern, mix and LFO bindings untouched")
    func keepsPatternAndMix() throws {
        let engine = SequencerEngine()
        let pv = engine.patternView
        let idx = try #require(pv.pending.trackIndex(for: "snare"))
        pv.pending.tracks[idx].steps[3] = true
        pv.pending.tracks[idx].gain = 0.7
        pv.pending.tracks[idx].pan = -0.4
        pv.pending.tracks[idx].muted = true
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: idx, kind: .filterFreq), depth: 0.3)]
        let before = pv.pending.tracks[idx]

        let sound = SoundPreset(name: "S", engineName: "DualOscNoise", synthParams: [:], fx: TrackFXUIState())
        engine.applySound(sound, to: "snare")

        let after = pv.pending.tracks[idx]
        #expect(after.steps == before.steps)
        #expect(after.velocities == before.velocities)
        #expect(after.notes == before.notes)
        #expect(after.gain == before.gain)
        #expect(after.pan == before.pan)
        #expect(after.panSpread == before.panSpread)
        #expect(after.timbreDrift == before.timbreDrift)
        #expect(after.muted == before.muted)
        #expect(after.soloed == before.soloed)
        #expect(after.displayName == before.displayName)
        #expect(after.customColor == before.customColor)
        #expect(engine.lfos[0].bindings.count == 1)
    }

    @Test("unknown engine changes nothing and returns false")
    func unknownEngine() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        let engineBefore = pv.engineName(for: "clap")
        let paramsBefore = pv.params["clap"]
        let fxBefore = pv.trackFX("clap")
        var fx = TrackFXUIState()
        fx.filterOn = true
        let sound = SoundPreset(name: "?", engineName: "EngineFromTheFuture", synthParams: ["x": 1], fx: fx)

        #expect(engine.applySound(sound, to: "clap") == false)
        #expect(pv.engineName(for: "clap") == engineBefore)
        #expect(pv.params["clap"] == paramsBefore)
        #expect(pv.trackFX("clap") == fxBefore)
    }
}
```

Check the field names used on `TrackState` (`pending.tracks[idx]`) against `Sources/GroovyBox/Sequencer/SequencerPattern.swift` (`steps`, `velocities`, `notes`, `gain`, `pan`, `panSpread`, `timbreDrift`, `muted`, `soloed`, `displayName`, `customColor`). If `LFOBinding`'s initialiser differs, match `ModulationAssignState.commit` which constructs one.

- [ ] **Step 2: Run the tests to verify they fail**

Run: `swift test --filter ApplySoundTests`
Expected: compile failure, "value of type 'SequencerEngine' has no member 'applySound'".

- [ ] **Step 3: Implement**

In `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, below `setEngine(track:engine:)`:

```swift
    /// Load a saved sound onto `track`: switch to the sound's engine, set
    /// its params (engine defaults overlaid with the saved values; keys
    /// the engine does not have are dropped), replace the track FX, push
    /// the FX to the audio engine and re-render the track once. Pattern,
    /// notes, mix, colour, name and LFO bindings are left alone.
    /// Returns false, changing nothing, if the engine or track is unknown.
    @discardableResult
    func applySound(_ sound: SoundPreset, to track: String) -> Bool {
        guard let synth = SynthEngines.all.first(where: { $0.name == sound.engineName }),
              let idx = patternView.pending.trackIndex(for: track) else { return false }

        patternView.setEngine(track: track, engine: synth)
        let known = sound.synthParams.filter { synth.defaultParams[$0.key] != nil }
        patternView.params[track] = synth.defaultParams.merging(known) { _, saved in saved }
        patternView.setTrackFX(track, sound.fx)
        applyTrackFX(index: idx)
        sampleCache?.invalidate(track: patternView.pending.tracks[idx],
                                userParams: patternView.params[track] ?? [:],
                                resetDrift: true)
        return true
    }
```

`Const.tracks` order and `patternView.pending.tracks` order are the same (`SequencerPattern.init` maps `Const.tracks`), so `idx` is valid for `applyTrackFX(index:)`.

- [ ] **Step 4: Run the tests to verify they pass**

Run: `swift test --filter ApplySoundTests`
Expected: 4 tests pass.

- [ ] **Step 5: Run the full suite**

Run: `swift test`
Expected: all pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/SoundPresetTests.swift
git commit -m "feat: apply a saved sound to any track

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 6: Sound menu in the editor

**Files:**
- Create: `Sources/GroovyBox/Views/SoundPresetMenu.swift`
- Create: `Sources/GroovyBox/Views/HumanisedName.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift` (pulldown row ~line 183-188; `humanise` ~line 457-469)
- Test: `Tests/GroovyBoxTests/SoundPresetTests.swift` (grouping helper)

**Placement note (deviation from spec wording):** the spec says "next to the engine picker in the `SoundEditor` header". The ENGINE pulldown actually lives in `EditorPanel` (`engineMenu`, in the `HStack { rhythmMenu; engineMenu; Spacer() }` row), not in `SoundEditor`. The menu goes in that row, directly after `engineMenu` -- which is what the spec means.

**Menu refresh note:** SwiftUI's `Menu` has no "will open" hook on macOS, so "read when the menu opens" is implemented as: reload on appear, when the selected track changes, after every save, and when the app becomes active (covers renames/deletes in Finder, since the user has to switch back to the app).

**Interfaces:**
- Consumes: `SoundLibrary` (Task 4), `SoundPreset.from` (Task 3), `SequencerEngine.applySound(_:to:)` (Task 5), `SynthEngines.all`.
- Produces:
  - `extension String { var humanisedIdentifier: String }` -- the body of EditorPanel's current `humanise(_:)`.
  - `SoundPresetMenu(engine: SequencerEngine, track: String)` view.
  - `SoundPresetMenu.grouped(_ sounds: [SoundPreset], engines: [any SynthEngine]) -> (available: [(engineName: String, sounds: [SoundPreset])], unavailable: [SoundPreset])` -- static, pure, tested.

- [ ] **Step 1: Write the failing test for the grouping helper**

Append to `Tests/GroovyBoxTests/SoundPresetTests.swift`:

```swift
@Suite("SoundPresetMenu grouping")
struct SoundPresetMenuGroupingTests {
    private func s(_ name: String, _ engine: String) -> SoundPreset {
        SoundPreset(name: name, engineName: engine, synthParams: [:], fx: TrackFXUIState())
    }

    @Test("groups by engine in engine-picker order, unknown engines separate")
    func grouping() {
        let engines = SynthEngines.all
        let first = engines[0].name
        let second = engines[1].name
        let sounds = [s("b", second), s("a", first), s("z", "Nope"), s("c", first)]

        let result = SoundPresetMenu.grouped(sounds, engines: engines)

        #expect(result.available.map(\.engineName) == [first, second])
        #expect(result.available[0].sounds.map(\.name) == ["a", "c"])
        #expect(result.available[1].sounds.map(\.name) == ["b"])
        #expect(result.unavailable.map(\.name) == ["z"])
    }

    @Test("engines without sounds are omitted")
    func omitsEmpty() {
        let result = SoundPresetMenu.grouped([], engines: SynthEngines.all)
        #expect(result.available.isEmpty)
        #expect(result.unavailable.isEmpty)
    }

    @Test("humanisedIdentifier splits CamelCase")
    func humanise() {
        #expect("PitchSweepDrum".humanisedIdentifier == "Pitch Sweep Drum")
        #expect("FM2Op".humanisedIdentifier == "FM2 Op")
        #expect("VOSIM".humanisedIdentifier == "VOSIM")
    }
}
```

(Sound order inside a group follows the input order; `SoundLibrary.list` already sorts by name, and the test passes them pre-sorted per engine.)

- [ ] **Step 2: Run the test to verify it fails**

Run: `swift test --filter SoundPresetMenuGroupingTests`
Expected: compile failure, "cannot find 'SoundPresetMenu' in scope".

- [ ] **Step 3: Extract `humanisedIdentifier`**

Create `Sources/GroovyBox/Views/HumanisedName.swift`:

```swift
import Foundation

extension String {
    /// Split CamelCase identifiers into space-separated words for display.
    /// "PitchSweepDrum" -> "Pitch Sweep Drum"; "FM2Op" -> "FM2 Op";
    /// "VOSIM" stays "VOSIM"; already-spaced names ("Drunk Drummer") pass
    /// through unchanged.
    var humanisedIdentifier: String {
        self
            .replacingOccurrences(of: "([a-z])([A-Z])",
                                  with: "$1 $2",
                                  options: .regularExpression)
            .replacingOccurrences(of: "([A-Z]+\\d*)([A-Z][a-z])",
                                  with: "$1 $2",
                                  options: .regularExpression)
    }
}
```

In `EditorPanel.swift`, replace the body of `private func humanise(_ raw: String) -> String` with `raw.humanisedIdentifier` and shorten its doc comment to "See `String.humanisedIdentifier`."

- [ ] **Step 4: Implement `SoundPresetMenu`**

Create `Sources/GroovyBox/Views/SoundPresetMenu.swift`. It matches `engineMenu` (`.menuStyle(.button)`, `.buttonStyle(.plain)`, `.fixedSize()`, `.tooltip(...)`); its `label` reproduces `EditorPanel.pulldownLabel` (private there) exactly.

```swift
import SwiftUI
import AppKit

/// SOUND pulldown next to ENGINE in the editor: save the selected track's
/// sound to the library, load a saved sound onto it, or reveal the
/// library folder in Finder.
struct SoundPresetMenu: View {
    @Bindable var engine: SequencerEngine
    let track: String

    @State private var sounds: [SoundPreset] = []
    @State private var showSavePrompt = false
    @State private var saveName = ""
    @State private var confirmOverwrite = false
    @State private var errorMessage: String?

    var body: some View {
        let groups = Self.grouped(sounds, engines: SynthEngines.all)
        Menu {
            Button("Save Sound...") { beginSave() }
            Divider()
            if groups.available.isEmpty && groups.unavailable.isEmpty {
                Button("No saved sounds") {}.disabled(true)
            }
            ForEach(groups.available, id: \.engineName) { group in
                Menu(group.engineName.humanisedIdentifier) {
                    ForEach(Array(group.sounds.enumerated()), id: \.offset) { _, sound in
                        Button(sound.name) { engine.applySound(sound, to: track) }
                    }
                }
            }
            if !groups.unavailable.isEmpty {
                Menu("Unavailable") {
                    ForEach(Array(groups.unavailable.enumerated()), id: \.offset) { _, sound in
                        Button("\(sound.name) (\(sound.engineName))") {}.disabled(true)
                    }
                }
            }
            Divider()
            Button("Show in Finder") { showInFinder() }
        } label: {
            label
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Save or load a sound")
        .tooltip("Save or load a sound")
        .onAppear(perform: reload)
        .onChange(of: track) { reload() }
        .onReceive(NotificationCenter.default.publisher(
            for: NSApplication.didBecomeActiveNotification)) { _ in reload() }
        .alert("Save Sound", isPresented: $showSavePrompt) {
            TextField("Name", text: $saveName)
            Button("Save") { requestSave() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Saves this track's engine, parameters and FX.")
        }
        .confirmationDialog("Replace existing sound \"\(saveName)\"?",
                            isPresented: $confirmOverwrite) {
            Button("Replace", role: .destructive) { performSave() }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Could not save sound",
               isPresented: Binding(get: { errorMessage != nil },
                                    set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    @ScaledMetric private var pulldownHorizontalPadding: CGFloat = 16
    @ScaledMetric private var pulldownVerticalPadding: CGFloat = 8

    /// Same look as `EditorPanel.pulldownLabel` so RHYTHM / ENGINE / SOUND match.
    private var label: some View {
        HStack(spacing: 8) {
            Text("SOUND")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary)
            Text("Presets")
                .font(.mono(.subheadline, weight: .bold))
                .foregroundStyle(Color.primary)
            Image(systemName: "chevron.down")
                .font(.system(size: 10))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .padding(.horizontal, pulldownHorizontalPadding)
        .padding(.vertical, pulldownVerticalPadding)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(0.08))
        )
    }

    // MARK: - Actions

    private func reload() {
        guard let dir = try? SoundLibrary.defaultDirectory() else { sounds = []; return }
        sounds = SoundLibrary.list(in: dir)
    }

    private func beginSave() {
        saveName = engine.patternView.engineName(for: track).humanisedIdentifier
        showSavePrompt = true
    }

    private func requestSave() {
        let name = saveName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        saveName = name
        guard let dir = try? SoundLibrary.defaultDirectory() else {
            errorMessage = "The sound library folder could not be created."
            return
        }
        if SoundLibrary.exists(named: name, in: dir) {
            confirmOverwrite = true
        } else {
            performSave()
        }
    }

    private func performSave() {
        do {
            let dir = try SoundLibrary.defaultDirectory()
            let preset = SoundPreset.from(patternView: engine.patternView, track: track, name: saveName)
            try SoundLibrary.save(preset, in: dir)
            reload()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func showInFinder() {
        guard let dir = try? SoundLibrary.defaultDirectory() else { return }
        NSWorkspace.shared.open(dir)
    }

    // MARK: - Grouping

    /// Group sounds by engine, in `engines` order; engines with no sounds
    /// are omitted; sounds whose engine is not in `engines` go to
    /// `unavailable`. Sound order within a group follows the input.
    static func grouped(_ sounds: [SoundPreset], engines: [any SynthEngine])
        -> (available: [(engineName: String, sounds: [SoundPreset])], unavailable: [SoundPreset]) {
        let known = Set(engines.map(\.name))
        var available: [(engineName: String, sounds: [SoundPreset])] = []
        for e in engines {
            let matches = sounds.filter { $0.engineName == e.name }
            if !matches.isEmpty { available.append((engineName: e.name, sounds: matches)) }
        }
        let unavailable = sounds.filter { !known.contains($0.engineName) }
        return (available, unavailable)
    }
}
```

Implementation checks:
- If `.tooltip(...)` is a project helper with a different signature, match how `engineMenu` calls it.
- If presenting the `confirmationDialog` straight from the alert's Save button does not show it (alert still dismissing), set `confirmOverwrite = true` inside `DispatchQueue.main.async { ... }` and say so in the task report.
- `ForEach` uses enumerated offsets because two hand-copied files can share a `name`.

- [ ] **Step 5: Place the menu in `EditorPanel`**

In `EditorPanel.swift`, in the pulldown row:

```swift
            HStack(spacing: 8) {
                rhythmMenu
                engineMenu
                SoundPresetMenu(engine: engine, track: selectedTrack)
                Spacer()
            }
```

- [ ] **Step 6: Regenerate the Xcode project**

Run: `xcodegen generate`

- [ ] **Step 7: Run the tests to verify they pass**

Run: `swift test --filter SoundPresetMenuGroupingTests`
Expected: 3 tests pass.
Run: `swift test`
Expected: all pass.

- [ ] **Step 8: Manual check in the app**

Run: `swift run`. Then:
1. Open the editor on SNARE, set a filter and a reverb, choose SOUND > Save Sound..., name it "Test Snare", Save.
2. SOUND menu shows a submenu for the snare's engine containing "Test Snare".
3. Select HIHAT, choose SOUND > <engine> > Test Snare. The hihat now sounds like the snare, with the filter and reverb; its pattern and LEVEL are unchanged.
4. Save again as "Test Snare": the Replace confirmation appears.
5. SOUND > Show in Finder opens `~/Library/Containers/com.tonefreak.groovybox/...` (sandboxed Xcode build) or `~/Library/Application Support/GroovyBox/Sounds` (unsandboxed `swift run`) with `Test Snare.groovysound`.
6. Quit and relaunch: the pattern's FX are still there (Task 2).
Report what you saw for each step; if you cannot run the app, say so explicitly.

- [ ] **Step 9: Commit**

```bash
git add Sources/GroovyBox/Views/SoundPresetMenu.swift Sources/GroovyBox/Views/HumanisedName.swift \
  Sources/GroovyBox/Views/EditorPanel.swift Tests/GroovyBoxTests/SoundPresetTests.swift GroovyBox.xcodeproj/project.pbxproj
git commit -m "feat: save and recall per-track sound presets

SOUND pulldown next to ENGINE: Save Sound..., saved sounds grouped
by engine, Show in Finder. Loading replaces engine, params and FX
and keeps the track's pattern and mix.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```

---

### Task 7: Docs

**Files:**
- Modify: `README.md` (`## Features` section, line ~14)
- Modify: `TODO.md` (v0.9 "Beta feedback batch (2026-10-09, tester A)")
- Modify: `docs/UI_GUIDELINES.md` (pulldown / menu conventions section)
- Modify: `docs/plans/2026-10-09-sound-presets-design.md` (status line)

**Interfaces:** none.

- [ ] **Step 1: README**

Under `## Features`, add a bullet in the same style as its neighbours:

```markdown
- **Sound presets** -- save a track's engine, parameters and FX chain to a built-in library and load it onto any track from the SOUND menu. Pattern presets now also keep every track's FX.
```

- [ ] **Step 2: TODO.md**

In the tester-A batch, change the sound-presets line to done, keeping its text and appending the as-built note:

```markdown
  - [x] Save / recall per-track sound presets (engine + params, possibly + track FX). Separate from the whole-pattern `.groovy` preset browser item above. As built (2026-10-09): SOUND pulldown next to ENGINE; `.groovysound` files in `Application Support/GroovyBox/Sounds/`; engine + params + track FX. Spec: `docs/plans/2026-10-09-sound-presets-design.md`.
```

Directly under that item, add:

```markdown
  - [x] Track FX were never saved -- `.groovy` presets and the last session lost every track's filter / crusher / stutter / delay / reverb. Fixed 2026-10-09 (`TrackPreset.fx`, `SequencerEngine.applyAllTrackFX`).
  - [ ] Master-bus state is not saved either (MASTER-view filter / crusher / stutter, dynamics, analog stages). Found while fixing track FX persistence.
```

- [ ] **Step 3: UI_GUIDELINES.md**

Find the section describing the RHYTHM / ENGINE pulldowns (search for "pulldown"). Add one short paragraph: the editor header row holds three pulldowns in the order RHYTHM, ENGINE, SOUND; SOUND is an action menu (save / load / reveal) rather than a value picker, so its value text is the fixed word "Presets". If there is no pulldown section, add the paragraph under the closest "Controls" / "Menus" heading.

- [ ] **Step 4: Spec status**

In `docs/plans/2026-10-09-sound-presets-design.md`, change `Status: approved in conversation, awaiting spec review` to `Status: implemented 2026-10-09 (plan: docs/plans/2026-10-09-sound-presets-plan.md)`.

- [ ] **Step 5: Commit**

```bash
git add README.md TODO.md docs/UI_GUIDELINES.md docs/plans/2026-10-09-sound-presets-design.md
git commit -m "docs: document sound presets and FX persistence

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
```
