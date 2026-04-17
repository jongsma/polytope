# Synth Engine Selector + Track Rename -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Allow switching synth engines per track and renaming tracks from the editor UI.

**Architecture:** Add `displayName` to `TrackState` for custom labels. Add `setEngine` to `PatternView` that swaps the engine and reloads params/ranges. `SoundEditor` gains an engine picker and name field at the top. `TrackPreset` gains `engineName` and `displayName` fields. All label displays use `TrackState.label` computed property.

**Tech Stack:** Swift 6, SwiftUI

---

## File Structure

```
Sources/GroovyBox/
  Sequencer/
    SequencerPattern.swift          # Modify: add displayName, label to TrackState
    PatternView.swift               # Modify: add setEngine, setDisplayName, displayName
    SequencerEngine.swift           # Modify: add setEngine method
  Models/
    GroovyPreset.swift              # Modify: add engineName, displayName to TrackPreset
  Views/
    SoundEditor.swift               # Modify: add engine picker + name field
    EditorPanel.swift               # Modify: use displayName for track labels, inline rename
    TrackRow.swift                  # Modify: use TrackState.label
Tests/GroovyBoxTests/
    EngineSelector Tests.swift      # Create: engine switching + rename tests
```

---

### Task 1: TrackState displayName + PatternView Engine Methods

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:3-32`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Create: `Tests/GroovyBoxTests/EngineSelectorTests.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/EngineSelectorTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Engine Selector Tests")
struct EngineSelectorTests {

    @Test("TrackState has displayName defaulting to nil")
    func trackStateDisplayName() {
        let track = TrackState(name: "kick", stepCount: 16)
        #expect(track.displayName == nil)
    }

    @Test("TrackState.label returns default when displayName is nil")
    func labelDefault() {
        let track = TrackState(name: "kick", stepCount: 16)
        #expect(track.label == "KICK")
    }

    @Test("TrackState.label returns displayName when set")
    func labelCustom() {
        var track = TrackState(name: "kick", stepCount: 16)
        track.displayName = "TOM"
        #expect(track.label == "TOM")
    }

    @Test("TrackState.label returns default for empty displayName")
    func labelEmpty() {
        var track = TrackState(name: "kick", stepCount: 16)
        track.displayName = ""
        #expect(track.label == "KICK")
    }

    @Test("Default engine for kick is PitchSweepDrum")
    func defaultEngine() {
        let track = TrackState(name: "kick", stepCount: 16)
        #expect(track.engine.name == "PitchSweepDrum")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter EngineSelectorTests 2>&1 | head -20`
Expected: Compilation errors -- `displayName` and `label` don't exist.

- [ ] **Step 3: Add displayName and label to TrackState**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, add to the TrackState struct after `var patternOffset: Int`:

```swift
    var displayName: String?

    var label: String {
        if let dn = displayName, !dn.isEmpty { return dn }
        return Const.trackLabels[name] ?? name.uppercased()
    }
```

And in `init`, after `self.patternOffset = 0`:

```swift
        self.displayName = nil
```

- [ ] **Step 4: Add setEngine, setDisplayName, displayName to PatternView**

Add to `Sources/GroovyBox/Sequencer/PatternView.swift`, after the preset loading section:

```swift
    // MARK: - Engine switching

    func setEngine(track: String, engine: any SynthEngine) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].engine = engine
        params[track] = engine.defaultParams
        paramRanges[track] = engine.paramRanges
        needsSwap = true
    }

    func engineName(for track: String) -> String {
        guard let idx = pending.trackIndex(for: track) else { return "" }
        return pending.tracks[idx].engine.name
    }

    // MARK: - Track rename

    func setDisplayName(track: String, name: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        pending.tracks[idx].displayName = trimmed.isEmpty ? nil : trimmed
    }

    func displayName(for track: String) -> String {
        guard let idx = pending.trackIndex(for: track) else { return track.uppercased() }
        return pending.tracks[idx].label
    }
```

- [ ] **Step 5: Add setEngine to SequencerEngine**

Add to `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, after `reRenderAllSamples()`:

```swift
    /// Switch synth engine for a track and re-render its sample.
    func setEngine(track: String, engine: any SynthEngine) {
        patternView.setEngine(track: track, engine: engine)
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        sampleCache?.invalidate(track: patternView.pending.tracks[idx],
                                userParams: patternView.params[track] ?? [:])
    }
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test --filter EngineSelectorTests 2>&1 | tail -10`
Expected: All 5 tests pass.

- [ ] **Step 7: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerPattern.swift \
      Sources/GroovyBox/Sequencer/PatternView.swift \
      Sources/GroovyBox/Sequencer/SequencerEngine.swift \
      Tests/GroovyBoxTests/EngineSelectorTests.swift
git commit -m "feat: add displayName to TrackState and engine switching to PatternView"
```

---

### Task 2: SoundEditor Engine Picker + Name Field

**Files:**
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Add onEngineChanged callback and engine picker to SoundEditor**

Replace the entire `Sources/GroovyBox/Views/SoundEditor.swift` with:

```swift
import SwiftUI

struct SoundEditor: View {
    @Bindable var patternView: PatternView
    let track: String
    var onParamsChanged: ((String, [String: Double]) -> Void)?
    var onEngineChanged: ((String, any SynthEngine) -> Void)?

    @State private var editingName = false
    @State private var nameText = ""

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        VStack(spacing: 12) {
            // Engine picker + track name
            HStack(spacing: 16) {
                // Track name field
                if editingName {
                    TextField("Name", text: $nameText)
                        .font(GroovyTheme.mono(14, weight: .bold))
                        .foregroundStyle(trackColor)
                        .frame(width: 100)
                        .textFieldStyle(.plain)
                        .onSubmit {
                            patternView.setDisplayName(track: track, name: nameText)
                            editingName = false
                        }
                        .onExitCommand { editingName = false }
                } else {
                    Button {
                        nameText = patternView.displayName(for: track)
                        editingName = true
                    } label: {
                        Text(patternView.displayName(for: track))
                            .font(GroovyTheme.mono(14, weight: .bold))
                            .foregroundStyle(trackColor)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename track")
                }

                // Engine picker
                Menu {
                    ForEach(Array(SynthEngines.all.enumerated()), id: \.offset) { _, engine in
                        Button {
                            onEngineChanged?(track, engine)
                        } label: {
                            HStack {
                                Text(engine.name)
                                Text("-- \(engine.subtitle)")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(patternView.engineName(for: track))
                            .font(GroovyTheme.mono(12, weight: .semibold))
                            .foregroundStyle(GroovyTheme.text)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10))
                            .foregroundStyle(GroovyTheme.overlay1)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(GroovyTheme.surface0)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton)
                .accessibilityLabel("Select synth engine")

                Spacer()
            }
            .padding(.horizontal, 24)

            // Parameter knobs
            ScrollView(.horizontal, showsIndicators: false) {
                if let params = patternView.params[track] {
                    HStack(spacing: 12) {
                        let grouped = groupedParams(params)
                        ForEach(Array(grouped.enumerated()), id: \.offset) { _, group in
                            Text(group.label)
                                .font(GroovyTheme.mono(10, weight: .bold))
                                .foregroundStyle(trackColor.opacity(0.6))
                                .rotationEffect(.degrees(-90))
                                .fixedSize()
                                .frame(width: 14)

                            ForEach(group.keys, id: \.self) { key in
                                KnobView(
                                    label: displayLabel(key),
                                    value: Binding(
                                        get: { patternView.params[track]?[key] ?? 0 },
                                        set: { newValue in
                                            patternView.params[track]?[key] = newValue
                                            if let allParams = patternView.params[track] {
                                                onParamsChanged?(track, allParams)
                                            }
                                        }
                                    ),
                                    range: patternView.paramRanges[track]?[key] ?? 0...1,
                                    color: trackColor,
                                    curve: curveForParam(key)
                                )
                            }
                        }
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 16)
                    .frame(maxWidth: .infinity)
                } else {
                    Text("No parameters")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .frame(maxWidth: .infinity)
                        .padding()
                }
            }
        }
    }

    private struct ParamGroup {
        let label: String
        let keys: [String]
    }

    private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                     "click", "sub", "pitch", "ks", "lp",
                                     "drive", "fold", "asym", "hp"]

    private func groupedParams(_ params: [String: Double]) -> [ParamGroup] {
        var buckets: [String: [String]] = [:]
        for key in params.keys {
            let prefix = stagePrefix(key)
            buckets[prefix, default: []].append(key)
        }
        for prefix in buckets.keys {
            buckets[prefix]?.sort()
        }
        let ordered = buckets.keys.sorted { a, b in
            let idxA = Self.stageOrder.firstIndex(of: a)
            let idxB = Self.stageOrder.firstIndex(of: b)
            switch (idxA, idxB) {
            case (.some(let ia), .some(let ib)): return ia < ib
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a < b
            }
        }
        return ordered.compactMap { prefix in
            guard let keys = buckets[prefix] else { return nil }
            return ParamGroup(label: prefix.uppercased(), keys: keys)
        }
    }

    private func stagePrefix(_ key: String) -> String {
        if let idx = key.firstIndex(of: "_") {
            return String(key[key.startIndex..<idx])
        }
        return key
    }

    private func displayLabel(_ key: String) -> String {
        if let idx = key.firstIndex(of: "_") {
            let suffix = key[key.index(after: idx)...]
            return suffix.replacingOccurrences(of: "_", with: " ").uppercased()
        }
        return key.uppercased()
    }

    private func curveForParam(_ key: String) -> Double {
        if key.contains("decay") || key.contains("time") {
            return 2.0
        }
        return 1.0
    }
}
```

- [ ] **Step 2: Wire onEngineChanged in ContentView**

In `Sources/GroovyBox/ContentView.swift`, update the `SoundEditor` usage inside `EditorPanel`. First, read `EditorPanel.swift` to find where `SoundEditor` is called. The EditorPanel passes `onParamsChanged` to SoundEditor. We need to also pass `onEngineChanged`.

In `Sources/GroovyBox/Views/EditorPanel.swift`, find the SoundEditor call and add `onEngineChanged`:

```swift
                case .sound:
                    SoundEditor(
                        patternView: patternView,
                        track: selectedTrack,
                        onParamsChanged: onParamsChanged,
                        onEngineChanged: onEngineChanged
                    )
```

Add `onEngineChanged` as a property on EditorPanel, after `onParamsChanged`:

```swift
    var onEngineChanged: ((String, any SynthEngine) -> Void)?
```

In `Sources/GroovyBox/ContentView.swift`, update the EditorPanel call to pass the engine change handler:

```swift
                            EditorPanel(
                                patternView: engine.patternView,
                                selectedTrack: $selectedTrack,
                                onParamsChanged: { track, params in
                                    engine.updateSynthParams(track: track, params: params)
                                },
                                onEngineChanged: { track, newEngine in
                                    engine.setEngine(track: track, engine: newEngine)
                                },
                                onClose: { showEditor = false }
                            )
```

- [ ] **Step 3: Build to verify compilation**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

- [ ] **Step 4: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/SoundEditor.swift \
      Sources/GroovyBox/Views/EditorPanel.swift \
      Sources/GroovyBox/ContentView.swift
git commit -m "feat: add engine picker and track name field to SoundEditor"
```

---

### Task 3: Track Label Updates (TrackRow + EditorPanel)

**Files:**
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

- [ ] **Step 1: Update TrackRow to use TrackState.label**

In `Sources/GroovyBox/Views/TrackRow.swift`, replace:

```swift
    private var label: String { Const.trackLabels[track] ?? track.uppercased() }
```

with:

```swift
    private var label: String { patternView.displayName(for: track) }
```

- [ ] **Step 2: Update EditorPanel track selector to use displayName**

In `Sources/GroovyBox/Views/EditorPanel.swift`, replace:

```swift
                        let label = shortLabel(track)
```

with:

```swift
                        let label = patternView.displayName(for: track)
```

- [ ] **Step 3: Build to verify compilation**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Views/TrackRow.swift \
      Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "feat: use TrackState.label for track display names everywhere"
```

---

### Task 4: Preset Engine + DisplayName Persistence

**Files:**
- Modify: `Sources/GroovyBox/Models/GroovyPreset.swift`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift` (loadPreset)
- Test: `Tests/GroovyBoxTests/PresetTests.swift`

- [ ] **Step 1: Write failing tests**

Add to `Tests/GroovyBoxTests/PresetTests.swift`:

```swift
    @Test("TrackPreset includes engineName and displayName")
    func presetEngineAndName() throws {
        let preset = GroovyPreset(
            bpm: 120,
            groove: "Straight",
            stepCount: 16,
            bassNotes: [String](repeating: "C2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [Bool](repeating: false, count: 16),
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 1.0,
                    muted: false,
                    patternOffset: 0,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:],
                    engineName: "DualOscNoise",
                    displayName: "TOM"
                )
            ]
        )

        let data = try preset.encode()
        let decoded = try GroovyPreset.decode(from: data)
        #expect(decoded.tracks[0].engineName == "DualOscNoise")
        #expect(decoded.tracks[0].displayName == "TOM")
    }
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter PresetTests 2>&1 | head -20`
Expected: Compilation error -- `engineName` and `displayName` not on `TrackPreset`.

- [ ] **Step 3: Add engineName and displayName to TrackPreset**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, update `TrackPreset`:

```swift
struct TrackPreset: Codable {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var patternOffset: Int
    var panSpread: Float
    var timbreDrift: Float
    var rhythmMode: RhythmModeCodable
    var synthParams: [String: Double]
    var engineName: String
    var displayName: String?
}
```

- [ ] **Step 4: Update GroovyPreset.from() to include engineName and displayName**

In `Sources/GroovyBox/Models/GroovyPreset.swift`, update the `from(patternView:)` method's track mapping:

```swift
                TrackPreset(
                    name: track.name,
                    steps: track.steps,
                    velocities: track.velocities,
                    gain: track.gain,
                    muted: track.muted,
                    patternOffset: track.patternOffset,
                    panSpread: track.panSpread,
                    timbreDrift: track.timbreDrift,
                    rhythmMode: RhythmModeCodable(from: track.rhythmMode),
                    synthParams: patternView.params[track.name] ?? [:],
                    engineName: track.engine.name,
                    displayName: track.displayName
                )
```

- [ ] **Step 5: Update PatternView.loadPreset() to restore engine and displayName**

In `Sources/GroovyBox/Sequencer/PatternView.swift`, in the `loadPreset` method, add after the synth params restore:

```swift
            // Restore engine
            if let engine = SynthEngines.all.first(where: { $0.name == trackPreset.engineName }) {
                pending.tracks[idx].engine = engine
                params[trackPreset.name] = trackPreset.synthParams.isEmpty
                    ? engine.defaultParams : trackPreset.synthParams
                paramRanges[trackPreset.name] = engine.paramRanges
            }

            // Restore display name
            pending.tracks[idx].displayName = trackPreset.displayName
```

And remove the existing line `params[trackPreset.name] = trackPreset.synthParams` since it's now handled above.

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 7: Commit**

```bash
git add Sources/GroovyBox/Models/GroovyPreset.swift \
      Sources/GroovyBox/Sequencer/PatternView.swift \
      Tests/GroovyBoxTests/PresetTests.swift
git commit -m "feat: persist engine name and display name in presets"
```

---

### Task 5: Final Integration Test

**Files:**
- Test: `Tests/GroovyBoxTests/EngineSelectorTests.swift`

- [ ] **Step 1: Add integration tests**

Add to `Tests/GroovyBoxTests/EngineSelectorTests.swift`:

```swift
    @Test("All engines are available for selection")
    func allEnginesAvailable() {
        #expect(SynthEngines.all.count >= 5)
        let names = SynthEngines.all.map { $0.name }
        #expect(names.contains("PitchSweepDrum"))
        #expect(names.contains("DualOscNoise"))
        #expect(names.contains("MetallicPartials"))
        #expect(names.contains("LayeredTransient"))
        #expect(names.contains("KarplusStrongEngine"))
    }

    @Test("Each engine has non-empty subtitle")
    func engineSubtitles() {
        for engine in SynthEngines.all {
            #expect(!engine.subtitle.isEmpty, "\(engine.name) has empty subtitle")
        }
    }
```

- [ ] **Step 2: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 3: Run release build**

Run: `swift build -c release 2>&1 | tail -5`
Expected: Clean build.

- [ ] **Step 4: Commit**

```bash
git add Tests/GroovyBoxTests/EngineSelectorTests.swift
git commit -m "test: add integration tests for engine selector"
```
