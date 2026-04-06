# Pattern Rotation + Preset Save/Load -- Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add a rotation offset to generated rhythm patterns and implement preset save/load via macOS file dialogs.

**Architecture:** Rotation is a `patternOffset` field on `TrackState`, applied in `PatternView.regenerateSteps` after generation. Presets use a `Codable` `GroovyPreset` struct serialized as pretty-printed JSON with `.groovy` extension, saved/loaded via `NSSavePanel`/`NSOpenPanel`.

**Tech Stack:** Swift 6, SwiftUI, Foundation (Codable, JSONEncoder/Decoder), AppKit (NSSavePanel, NSOpenPanel)

---

## File Structure

```
Sources/GroovyBox/
  Sequencer/
    SequencerPattern.swift          # Modify: add patternOffset to TrackState
    PatternView.swift               # Modify: apply rotation in regenerateSteps, add preset load
  RhythmGenerators/
    RhythmGenerator.swift           # Modify: add Codable wrapper for RhythmMode
  Models/
    GroovyPreset.swift              # Create: Codable preset structs + save/load logic
  Views/
    TransportBar.swift              # Modify: add SAVE/OPEN buttons
    AlgorithmControls/
      EuclideanControls.swift       # Modify: add ROTATE knob
      AksakControls.swift           # Modify: add ROTATE knob
      GolombControls.swift          # Modify: add ROTATE knob
      DrunkControls.swift           # Modify: add ROTATE knob
      CellularControls.swift        # Modify: add ROTATE knob
      PolyrhythmControls.swift      # Modify: add ROTATE knob
      PhaseControls.swift           # Modify: add ROTATE knob
    EditorPanel.swift               # Modify: add ROTATE knob to Fibonacci view
Tests/GroovyBoxTests/
    RotationTests.swift             # Create: rotation tests
    PresetTests.swift               # Create: preset encoding/decoding tests
```

---

### Task 1: Pattern Rotation Offset

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerPattern.swift:3-30`
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift:184-205`
- Test: `Tests/GroovyBoxTests/RotationTests.swift`

- [ ] **Step 1: Write failing tests for rotation**

Create `Tests/GroovyBoxTests/RotationTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("Pattern Rotation Tests")
struct RotationTests {

    @Test("Rotation offset 0 produces unrotated pattern")
    func rotationZero() {
        let pattern: [Bool] = [true, true, false, false, false, false, false, false]
        let rotated = rotateRight(pattern, by: 0)
        #expect(rotated == pattern)
    }

    @Test("Rotation offset 2 shifts pattern right by 2")
    func rotationTwo() {
        let pattern: [Bool] = [true, true, false, false, false, false, false, false]
        let rotated = rotateRight(pattern, by: 2)
        #expect(rotated == [false, false, true, true, false, false, false, false])
    }

    @Test("Rotation wraps around")
    func rotationWraps() {
        let pattern: [Bool] = [true, false, false, false, false, false, false, true]
        let rotated = rotateRight(pattern, by: 1)
        #expect(rotated == [true, true, false, false, false, false, false, false])
    }

    @Test("TrackState has patternOffset defaulting to 0")
    func trackStateHasOffset() {
        let track = TrackState(name: "kick", stepCount: 8)
        #expect(track.patternOffset == 0)
    }

    // Helper matching the implementation
    private func rotateRight(_ arr: [Bool], by amount: Int) -> [Bool] {
        guard !arr.isEmpty else { return arr }
        let n = arr.count
        let s = ((amount % n) + n) % n
        if s == 0 { return arr }
        return Array(arr.suffix(s) + arr.prefix(n - s))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RotationTests 2>&1 | head -20`
Expected: Compilation error -- `patternOffset` not defined.

- [ ] **Step 3: Add patternOffset to TrackState**

In `Sources/GroovyBox/Sequencer/SequencerPattern.swift`, add `patternOffset` to TrackState. After the `stemB` field (line 15):

```swift
    var patternOffset: Int
```

And in the `init` (after `self.stemB = nil`, line 29):

```swift
        self.patternOffset = 0
```

- [ ] **Step 4: Apply rotation in PatternView.regenerateSteps**

In `Sources/GroovyBox/Sequencer/PatternView.swift`, replace the `regenerateSteps(trackIndex:)` method (lines 184-205) with:

```swift
    private func regenerateSteps(trackIndex idx: Int) {
        let mode = pending.tracks[idx].rhythmMode
        let offset = pending.tracks[idx].patternOffset

        if let multiResult = mode.multiStemResult() {
            let len = pending.stepCount
            pending.tracks[idx].steps = rotated(padded(multiResult.combined, to: len), by: offset)
            pending.tracks[idx].stemA = rotated(padded(multiResult.stemA, to: len), by: offset)
            pending.tracks[idx].stemB = rotated(padded(multiResult.stemB, to: len), by: offset)
        } else {
            var result = mode.generate()
            if case .fibonacci = mode {
                result = FibonacciGenerator(totalSteps: pending.stepCount).generate()
            }
            if !result.isEmpty {
                pending.tracks[idx].steps = rotated(padded(result, to: pending.stepCount), by: offset)
            }
            pending.tracks[idx].stemA = nil
            pending.tracks[idx].stemB = nil
        }

        needsSwap = true
    }
```

- [ ] **Step 5: Add rotated helper and setPatternOffset to PatternView**

Add after the existing `padded` helper method:

```swift
    private func rotated(_ arr: [Bool], by amount: Int) -> [Bool] {
        guard !arr.isEmpty, amount != 0 else { return arr }
        let n = arr.count
        let s = ((amount % n) + n) % n
        if s == 0 { return arr }
        return Array(arr.suffix(s) + arr.prefix(n - s))
    }

    func setPatternOffset(track: String, offset: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].patternOffset = max(0, min(pending.stepCount - 1, offset))
        if case .manual = pending.tracks[idx].rhythmMode { return }
        regenerateSteps(trackIndex: idx)
    }

    func patternOffset(for track: String) -> Int {
        guard let idx = pending.trackIndex(for: track) else { return 0 }
        return pending.tracks[idx].patternOffset
    }
```

- [ ] **Step 6: Run tests to verify they pass**

Run: `swift test --filter RotationTests 2>&1 | tail -10`
Expected: All rotation tests pass.

- [ ] **Step 7: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerPattern.swift \
      Sources/GroovyBox/Sequencer/PatternView.swift \
      Tests/GroovyBoxTests/RotationTests.swift
git commit -m "feat: add pattern rotation offset to TrackState and regenerateSteps"
```

---

### Task 2: Add ROTATE Knob to All Algorithm Controls

**Files:**
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`
- Modify: `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`

Each algorithm control view gets a ROTATE knob. The pattern is the same for all -- add a `@State private var rotate: Double = 0` property, a `KnobView(label: "ROTATE", ...)`, an `onChange` that calls `patternView.setPatternOffset`, and load it in `onAppear`.

- [ ] **Step 1: Update EuclideanControls**

In `Sources/GroovyBox/Views/AlgorithmControls/EuclideanControls.swift`, add state:

After `@State private var n: Double = 8`:
```swift
    @State private var rotate: Double = 0
```

Add knob to the first HStack (after the N knob):
```swift
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (after the existing `.onChange(of: n)`):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 2: Update AksakControls**

In `Sources/GroovyBox/Views/AlgorithmControls/AksakControls.swift`, add state:

After `@State private var groups: [Int] = [3, 2, 2]`:
```swift
    @State private var rotate: Double = 0
```

Add a ROTATE knob row after the presets HStack, before the closing `.padding`:
```swift
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (before `.onAppear`):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 3: Update GolombControls**

In `Sources/GroovyBox/Views/AlgorithmControls/GolombControls.swift`, add state:

After `@State private var order: Double = 5`:
```swift
    @State private var rotate: Double = 0
```

Add knob to the HStack (after the order knob and text):
```swift
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (after `.onChange(of: order)`):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 4: Update DrunkControls**

In `Sources/GroovyBox/Views/AlgorithmControls/DrunkControls.swift`, add state:

After `@State private var density: Double = 0.4`:
```swift
    @State private var rotate: Double = 0
```

Add knob to the HStack (after the REROLL button):
```swift
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (after `.onChange(of: density)`):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 5: Update CellularControls**

In `Sources/GroovyBox/Views/AlgorithmControls/CellularControls.swift`, add state:

After `@State private var rule: Double = 90`:
```swift
    @State private var rotate: Double = 0
```

Add knob row after the rule knob (before the presets HStack):
```swift
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (after `.onChange(of: rule)`):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 6: Update PolyrhythmControls**

In `Sources/GroovyBox/Views/AlgorithmControls/PolyrhythmControls.swift`, add state:

After `@State private var timbreDrift: Double = 0.15`:
```swift
    @State private var rotate: Double = 0
```

Add knob to the second HStack (pan spread / timbre drift row):
```swift
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (after the timbreDrift onChange):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 7: Update PhaseControls**

In `Sources/GroovyBox/Views/AlgorithmControls/PhaseControls.swift`, add state:

After `@State private var timbreDrift: Double = 0.15`:
```swift
    @State private var rotate: Double = 0
```

Add knob to the HStack (after the existing three knobs):
```swift
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
```

Add onChange (after the timbreDrift onChange):
```swift
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
```

Add to `loadFromMode()`:
```swift
        rotate = Double(patternView.patternOffset(for: track))
```

- [ ] **Step 8: Update EditorPanel fibonacci case**

In `Sources/GroovyBox/Views/EditorPanel.swift`, replace the `.fibonacci` case in `algorithmControlsView`:

```swift
        case .fibonacci:
            FibonacciControls(track: selectedTrack, patternView: patternView, color: color)
```

Create `Sources/GroovyBox/Views/AlgorithmControls/FibonacciControls.swift`:

```swift
import SwiftUI

struct FibonacciControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rotate: Double = 0

    var body: some View {
        HStack(spacing: 24) {
            Text("Beats at Fibonacci positions: 0, 1, 2, 3, 5, 8, 13")
                .font(GroovyTheme.mono(13))
                .foregroundStyle(GroovyTheme.overlay1)

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { rotate = Double(patternView.patternOffset(for: track)) }
    }
}
```

- [ ] **Step 9: Build to verify compilation**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

- [ ] **Step 10: Commit**

```bash
git add Sources/GroovyBox/Views/AlgorithmControls/ \
      Sources/GroovyBox/Views/EditorPanel.swift
git commit -m "feat: add ROTATE knob to all algorithm control views"
```

---

### Task 3: RhythmMode Codable Wrapper

**Files:**
- Create: `Sources/GroovyBox/Models/GroovyPreset.swift`
- Test: `Tests/GroovyBoxTests/PresetTests.swift`

- [ ] **Step 1: Write failing tests for preset encoding/decoding**

Create `Tests/GroovyBoxTests/PresetTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("Preset Tests")
struct PresetTests {

    @Test("RhythmModeCodable round-trips manual")
    func codableManual() throws {
        let original = RhythmModeCodable(from: .manual)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        #expect(decoded.toRhythmMode() == .manual)
    }

    @Test("RhythmModeCodable round-trips euclidean")
    func codableEuclidean() throws {
        let original = RhythmModeCodable(from: .euclidean(EuclideanGenerator(k: 3, n: 8)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        #expect(decoded.toRhythmMode() == .euclidean(EuclideanGenerator(k: 3, n: 8)))
    }

    @Test("RhythmModeCodable round-trips aksak")
    func codableAksak() throws {
        let original = RhythmModeCodable(from: .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: 16)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        if case .aksak(let gen) = decoded.toRhythmMode() {
            #expect(gen.groups == [3, 2, 2])
        } else {
            Issue.record("Expected aksak")
        }
    }

    @Test("RhythmModeCodable round-trips polyrhythm")
    func codablePolyrhythm() throws {
        let original = RhythmModeCodable(from: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        if case .polyrhythm(let gen) = decoded.toRhythmMode() {
            #expect(gen.k1 == 3)
            #expect(gen.n1 == 8)
            #expect(gen.k2 == 4)
            #expect(gen.n2 == 8)
        } else {
            Issue.record("Expected polyrhythm")
        }
    }

    @Test("RhythmModeCodable round-trips phase")
    func codablePhase() throws {
        let source: [Bool] = [true, false, true, false]
        let original = RhythmModeCodable(from: .phase(PhaseGenerator(source: source, offset: 2)))
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        if case .phase(let gen) = decoded.toRhythmMode() {
            #expect(gen.source == source)
            #expect(gen.offset == 2)
        } else {
            Issue.record("Expected phase")
        }
    }

    @Test("RhythmModeCodable round-trips fibonacci")
    func codableFibonacci() throws {
        let original = RhythmModeCodable(from: .fibonacci)
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
        #expect(decoded.toRhythmMode() == .fibonacci)
    }

    @Test("GroovyPreset round-trips full session")
    func presetRoundTrip() throws {
        let preset = GroovyPreset(
            bpm: 135.0,
            groove: "Shuffle",
            stepCount: 16,
            bassNotes: [String](repeating: "D2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [true, false, false, false, true, false, false, false,
                            true, false, false, false, true, false, false, false],
                    velocities: [Float](repeating: 1.0, count: 16),
                    gain: 0.8,
                    muted: false,
                    patternOffset: 2,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .euclidean(EuclideanGenerator(k: 4, n: 16))),
                    synthParams: ["decay": 0.5, "pitch": 60.0]
                )
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(preset)
        let decoded = try JSONDecoder().decode(GroovyPreset.self, from: data)

        #expect(decoded.bpm == 135.0)
        #expect(decoded.groove == "Shuffle")
        #expect(decoded.tracks.count == 1)
        #expect(decoded.tracks[0].name == "kick")
        #expect(decoded.tracks[0].patternOffset == 2)
        #expect(decoded.tracks[0].gain == 0.8)
    }

    @Test("GroovyPreset JSON is human-readable")
    func presetIsReadable() throws {
        let preset = GroovyPreset(
            bpm: 120.0,
            groove: "Straight",
            stepCount: 16,
            bassNotes: [String](repeating: "C2", count: 16),
            tracks: [
                TrackPreset(
                    name: "kick",
                    steps: [true, false, false, false],
                    velocities: [1.0, 1.0, 1.0, 1.0],
                    gain: 1.0,
                    muted: false,
                    patternOffset: 0,
                    panSpread: 0.6,
                    timbreDrift: 0.15,
                    rhythmMode: RhythmModeCodable(from: .manual),
                    synthParams: [:]
                )
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(preset)
        let json = String(data: data, encoding: .utf8)!
        #expect(json.contains("\"bpm\""))
        #expect(json.contains("\"kick\""))
        #expect(json.contains("\"version\""))
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter PresetTests 2>&1 | head -20`
Expected: Compilation error -- types not defined.

- [ ] **Step 3: Implement GroovyPreset.swift**

Create `Sources/GroovyBox/Models/GroovyPreset.swift`:

```swift
import Foundation

struct GroovyPreset: Codable {
    var version: Int = 1
    var bpm: Double
    var groove: String
    var stepCount: Int
    var bassNotes: [String]
    var tracks: [TrackPreset]
}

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
}

struct RhythmModeCodable: Codable, Equatable {
    var type: String
    var k: Int?
    var n: Int?
    var k1: Int?
    var n1: Int?
    var k2: Int?
    var n2: Int?
    var groups: [Int]?
    var source: [Bool]?
    var offset: Int?
    var order: Int?
    var density: Float?
    var rule: Int?

    init(from mode: RhythmMode) {
        switch mode {
        case .manual:
            type = "manual"
        case .euclidean(let g):
            type = "euclidean"; k = g.k; n = g.n
        case .aksak(let g):
            type = "aksak"; groups = g.groups; n = g.totalSteps
        case .polyrhythm(let g):
            type = "polyrhythm"; k1 = g.k1; n1 = g.n1; k2 = g.k2; n2 = g.n2
        case .phase(let g):
            type = "phase"; source = g.source; offset = g.offset
        case .golomb(let g):
            type = "golomb"; order = g.order; n = g.totalSteps
        case .drunk(let g):
            type = "drunk"; density = g.density; n = g.totalSteps
        case .fibonacci:
            type = "fibonacci"
        case .cellular(let g):
            type = "cellular"; rule = g.rule; n = g.totalSteps
        }
    }

    func toRhythmMode() -> RhythmMode {
        switch type {
        case "euclidean":
            return .euclidean(EuclideanGenerator(k: k ?? 3, n: n ?? 8))
        case "aksak":
            return .aksak(AksakGenerator(groups: groups ?? [3, 2, 2], totalSteps: n ?? 16))
        case "polyrhythm":
            return .polyrhythm(PolyrhythmGenerator(k1: k1 ?? 3, n1: n1 ?? 8, k2: k2 ?? 4, n2: n2 ?? 8))
        case "phase":
            return .phase(PhaseGenerator(source: source ?? [], offset: offset ?? 0))
        case "golomb":
            return .golomb(GolombGenerator(order: order ?? 5, totalSteps: n ?? 16))
        case "drunk":
            return .drunk(DrunkGenerator(density: density ?? 0.4, totalSteps: n ?? 16))
        case "fibonacci":
            return .fibonacci
        case "cellular":
            return .cellular(CellularGenerator(rule: rule ?? 90, totalSteps: n ?? 16))
        default:
            return .manual
        }
    }
}

// MARK: - Conversion helpers

extension GroovyPreset {
    /// Create a preset from the current PatternView state.
    static func from(patternView: PatternView) -> GroovyPreset {
        let pattern = patternView.pending
        return GroovyPreset(
            bpm: pattern.bpm,
            groove: pattern.groove,
            stepCount: pattern.stepCount,
            bassNotes: pattern.bassNotes,
            tracks: pattern.tracks.map { track in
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
                    synthParams: patternView.params[track.name] ?? [:]
                )
            }
        )
    }

    /// Encode to pretty-printed JSON data.
    func encode() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    /// Decode from JSON data.
    static func decode(from data: Data) throws -> GroovyPreset {
        try JSONDecoder().decode(GroovyPreset.self, from: data)
    }
}
```

- [ ] **Step 4: Run tests to verify they pass**

Run: `swift test --filter PresetTests 2>&1 | tail -15`
Expected: All preset tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Models/GroovyPreset.swift \
      Tests/GroovyBoxTests/PresetTests.swift
git commit -m "feat: add GroovyPreset Codable structs with RhythmMode encoding"
```

---

### Task 4: Apply Preset to PatternView

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/PatternView.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

- [ ] **Step 1: Add loadPreset method to PatternView**

Add to `Sources/GroovyBox/Sequencer/PatternView.swift`, after the `patternOffset(for:)` method:

```swift
    // MARK: - Preset loading

    func loadPreset(_ preset: GroovyPreset) {
        pending.bpm = preset.bpm
        pending.setGroove(preset.groove)
        pending.setStepCount(preset.stepCount)
        pending.bassNotes = preset.bassNotes

        for trackPreset in preset.tracks {
            guard let idx = pending.trackIndex(for: trackPreset.name) else { continue }
            pending.tracks[idx].steps = trackPreset.steps
            pending.tracks[idx].velocities = trackPreset.velocities
            pending.tracks[idx].gain = trackPreset.gain
            pending.tracks[idx].muted = trackPreset.muted
            pending.tracks[idx].patternOffset = trackPreset.patternOffset
            pending.tracks[idx].panSpread = trackPreset.panSpread
            pending.tracks[idx].timbreDrift = trackPreset.timbreDrift
            pending.tracks[idx].manualSteps = trackPreset.steps

            let mode = trackPreset.rhythmMode.toRhythmMode()
            pending.tracks[idx].rhythmMode = mode

            // Restore stems for multi-stem modes
            if let multiResult = mode.multiStemResult() {
                let len = pending.stepCount
                let offset = trackPreset.patternOffset
                pending.tracks[idx].stemA = rotated(padded(multiResult.stemA, to: len), by: offset)
                pending.tracks[idx].stemB = rotated(padded(multiResult.stemB, to: len), by: offset)
            } else {
                pending.tracks[idx].stemA = nil
                pending.tracks[idx].stemB = nil
            }

            // Restore synth params
            params[trackPreset.name] = trackPreset.synthParams
        }

        needsSwap = true
    }
```

- [ ] **Step 2: Add reRenderAllSamples to SequencerEngine**

Add to `Sources/GroovyBox/Sequencer/SequencerEngine.swift`, after `updateSynthParams`:

```swift
    /// Re-render all samples after loading a preset.
    func reRenderAllSamples() {
        sampleCache?.renderAll(tracks: patternView.pending.tracks, userParams: patternView.params)
    }
```

- [ ] **Step 3: Build to verify compilation**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift \
      Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: add preset loading to PatternView and sample re-render to SequencerEngine"
```

---

### Task 5: Save/Open UI in TransportBar

**Files:**
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Add save/open callbacks to TransportBar**

In `Sources/GroovyBox/Views/TransportBar.swift`, add two new properties after `@Binding var masterVolume: Float`:

```swift
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
```

Add save/open buttons in the body, after the `Spacer()` and before the groove selector (after line 16):

```swift
            // Save/Open
            HStack(spacing: 4) {
                Button {
                    onSave?()
                } label: {
                    Text("SAVE")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Save preset")

                Button {
                    onOpen?()
                } label: {
                    Text("OPEN")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(GroovyTheme.overlay1)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(GroovyTheme.mantle)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open preset")
            }
```

- [ ] **Step 2: Wire save/open in ContentView**

In `Sources/GroovyBox/ContentView.swift`, update the TransportBar call to pass save/open handlers:

```swift
                    TransportBar(
                        patternView: engine.patternView,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() },
                        masterVolume: Binding(
                            get: { engine.masterVolume },
                            set: { engine.masterVolume = $0 }
                        ),
                        onSave: { savePreset() },
                        onOpen: { openPreset() }
                    )
```

Add the save/open methods to ContentView:

```swift
    private func savePreset() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "groovy")!]
        panel.nameFieldStringValue = "pattern.groovy"
        panel.title = "Save Preset"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let preset = GroovyPreset.from(patternView: engine.patternView)
            let data = try preset.encode()
            try data.write(to: url)
        } catch {
            print("Failed to save preset: \(error)")
        }
    }

    private func openPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "groovy")!]
        panel.title = "Open Preset"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let preset = try GroovyPreset.decode(from: data)
            engine.patternView.loadPreset(preset)
            engine.reRenderAllSamples()
        } catch {
            print("Failed to open preset: \(error)")
        }
    }
```

Add import at the top of ContentView.swift:
```swift
import AppKit
```

- [ ] **Step 3: Build to verify compilation**

Run: `swift build 2>&1 | tail -5`
Expected: Build succeeds.

- [ ] **Step 4: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Views/TransportBar.swift \
      Sources/GroovyBox/ContentView.swift
git commit -m "feat: add SAVE/OPEN buttons to transport bar with NSSavePanel/NSOpenPanel"
```

---

### Task 6: Final Integration Test

**Files:**
- Test: `Tests/GroovyBoxTests/PresetTests.swift`

- [ ] **Step 1: Add full round-trip integration test**

Add to `Tests/GroovyBoxTests/PresetTests.swift`:

```swift
    @Test("Full preset with all rhythm modes encodes and decodes")
    func allModesRoundTrip() throws {
        let modes: [(String, RhythmMode)] = [
            ("manual", .manual),
            ("euclidean", .euclidean(EuclideanGenerator(k: 5, n: 16))),
            ("aksak", .aksak(AksakGenerator(groups: [2, 3, 2], totalSteps: 16))),
            ("polyrhythm", .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 5, n2: 8))),
            ("phase", .phase(PhaseGenerator(source: [true, false, true, false], offset: 1))),
            ("golomb", .golomb(GolombGenerator(order: 6, totalSteps: 16))),
            ("drunk", .drunk(DrunkGenerator(density: 0.7, totalSteps: 16))),
            ("fibonacci", .fibonacci),
            ("cellular", .cellular(CellularGenerator(rule: 110, totalSteps: 16))),
        ]

        for (name, mode) in modes {
            let codable = RhythmModeCodable(from: mode)
            let data = try JSONEncoder().encode(codable)
            let decoded = try JSONDecoder().decode(RhythmModeCodable.self, from: data)
            let restored = decoded.toRhythmMode()
            #expect(restored == mode, "Round-trip failed for \(name)")
        }
    }
```

- [ ] **Step 2: Run full test suite**

Run: `swift test 2>&1 | tail -5`
Expected: All tests pass.

- [ ] **Step 3: Commit**

```bash
git add Tests/GroovyBoxTests/PresetTests.swift
git commit -m "test: add full round-trip integration test for all rhythm modes"
```

- [ ] **Step 4: Run release build**

Run: `swift build -c release 2>&1 | tail -5`
Expected: Build succeeds with no errors.
