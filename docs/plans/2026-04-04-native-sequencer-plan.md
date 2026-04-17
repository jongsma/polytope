# Native Swift Sequencer Engine — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Replace the Python-based sequencer with a native Swift AVAudioSourceNode callback that renders audio on the audio thread with zero-lag step response.

**Architecture:** Double-buffered pattern state (pending/active swap at step boundaries), pre-rendered one-shot sample cache via Python synths, lock-free audio callback with voice pool for sample playback. RhythmGenerator protocol enables per-track algorithm switching.

**Tech Stack:** Swift 6, AVFoundation (AVAudioEngine, AVAudioSourceNode), Accelerate (vDSP for mixing)

**Spec:** `docs/2026-04-04-native-sequencer-design.md`

---

## File Structure

```
Sources/GroovyBox/
  Sequencer/
    SequencerPattern.swift      # TrackState, SequencerPattern, Voice structs
    SequencerEngine.swift       # Public API, owns AVAudioEngine + source node
    SequencerCallback.swift     # Audio render callback (lock-free)
    SampleCache.swift           # Pre-rendered hit management via Python
    PatternView.swift           # @Observable projection for UI binding
  RhythmGenerators/
    RhythmGenerator.swift       # Protocol + RhythmMode enum
  Models/
    Constants.swift             # Modify: add maxSteps = 64
    Pattern.swift               # Delete (replaced by SequencerPattern + PatternView)
  AudioBridge.swift             # Modify: remove render methods, keep synth rendering
  AudioEngine.swift             # Delete (replaced by SequencerEngine)
  AudioPlayer.swift             # Delete (replaced by AVAudioSourceNode)
  ContentView.swift             # Modify: use SequencerEngine instead of AudioEngine
  Views/
    TransportBar.swift          # Modify: use PatternView
    SequencerGrid.swift         # Modify: use PatternView
    TrackRow.swift              # Modify: use PatternView
    EditorPanel.swift           # Modify: use PatternView
    SoundEditor.swift           # Modify: use PatternView
    MixerPanel.swift            # Modify: use PatternView
    BassPitchEditor.swift       # Modify: use PatternView
Tests/
  GroovyBoxTests/
    SequencerPatternTests.swift # New: pattern data structure tests
    SequencerEngineTests.swift  # New: engine API tests
    RhythmGeneratorTests.swift  # New: manual mode test
    PatternTests.swift          # Delete (replaced by SequencerPatternTests)
    AudioEngineTests.swift      # Delete (replaced by SequencerEngineTests)
```

---

## Task 1: Define SequencerPattern Data Structures

**Files:**
- Create: `Sources/GroovyBox/Sequencer/SequencerPattern.swift`
- Create: `Tests/GroovyBoxTests/SequencerPatternTests.swift`
- Modify: `Sources/GroovyBox/Models/Constants.swift`

- [ ] **Step 1: Add maxSteps to Constants**

```swift
// In Constants.swift, add to enum Const:
static let maxSteps = 64
```

- [ ] **Step 2: Write tests for SequencerPattern**

```swift
// Tests/GroovyBoxTests/SequencerPatternTests.swift
import Testing
@testable import GroovyBox

@Suite("Sequencer Pattern Tests")
struct SequencerPatternTests {

    @Test("Default pattern has 16 steps and 6 tracks")
    func defaultPattern() {
        let pattern = SequencerPattern()
        #expect(pattern.stepCount == 16)
        #expect(pattern.tracks.count == 6)
        #expect(pattern.bpm == 120.0)
    }

    @Test("All steps start inactive")
    func allStepsInactive() {
        let pattern = SequencerPattern()
        for track in pattern.tracks {
            #expect(track.steps.allSatisfy { !$0 })
        }
    }

    @Test("Default velocities are 1.0")
    func defaultVelocities() {
        let pattern = SequencerPattern()
        for track in pattern.tracks {
            #expect(track.velocities.allSatisfy { $0 == 1.0 })
        }
    }

    @Test("Step count can be changed to 32")
    func changeStepCount() {
        var pattern = SequencerPattern()
        pattern.setStepCount(32)
        #expect(pattern.stepCount == 32)
        // Arrays should be resized
        for track in pattern.tracks {
            #expect(track.steps.count == 32)
            #expect(track.velocities.count == 32)
        }
        #expect(pattern.grooveOffsets.count == 32)
        #expect(pattern.bassNotes.count == 32)
    }

    @Test("Voice pool starts with all voices inactive")
    func voicePoolInactive() {
        let pool = VoicePool()
        #expect(pool.activeCount == 0)
    }

    @Test("Voice pool allocates and recycles")
    func voicePoolAllocRecycle() {
        var pool = VoicePool()
        let sample: [Float] = [1.0, 0.5, 0.0]
        let idx = pool.activate(trackIndex: 0, sample: sample, velocity: 0.8, gain: 1.0)
        #expect(idx != nil)
        #expect(pool.activeCount == 1)
        pool.deactivate(idx!)
        #expect(pool.activeCount == 0)
    }
}
```

- [ ] **Step 3: Run tests to verify they fail**

Run: `swift test --filter SequencerPatternTests`
Expected: Compile error -- types don't exist yet.

- [ ] **Step 4: Create SequencerPattern.swift**

```swift
// Sources/GroovyBox/Sequencer/SequencerPattern.swift
import Foundation

struct TrackState {
    var name: String
    var steps: [Bool]
    var velocities: [Float]
    var gain: Float
    var muted: Bool
    var rhythmMode: RhythmMode

    init(name: String, stepCount: Int) {
        self.name = name
        self.steps = [Bool](repeating: false, count: stepCount)
        self.velocities = [Float](repeating: 1.0, count: stepCount)
        self.gain = 1.0
        self.muted = false
        self.rhythmMode = .manual
    }
}

struct SequencerPattern {
    var stepCount: Int
    var tracks: [TrackState]
    var bpm: Double
    var grooveOffsets: [Double]
    var bassNotes: [String]
    var groove: String

    init(stepCount: Int = 16) {
        self.stepCount = stepCount
        self.tracks = Const.tracks.map { TrackState(name: $0, stepCount: stepCount) }
        self.bpm = 120.0
        self.grooveOffsets = Const.grooveStyles["Swing 65%"]
            ?? [Double](repeating: 0.0, count: stepCount)
        self.bassNotes = [String](repeating: "C2", count: stepCount)
        self.groove = "Swing 65%"
    }

    mutating func setStepCount(_ count: Int) {
        let clamped = min(max(count, 1), Const.maxSteps)
        stepCount = clamped
        for i in 0..<tracks.count {
            tracks[i].steps = resized(tracks[i].steps, to: clamped, default: false)
            tracks[i].velocities = resized(tracks[i].velocities, to: clamped, default: 1.0)
        }
        grooveOffsets = resized(grooveOffsets, to: clamped, default: 0.0)
        bassNotes = resized(bassNotes, to: clamped, default: "C2")
    }

    mutating func setGroove(_ name: String) {
        groove = name
        if let offsets = Const.grooveStyles[name] {
            // Tile the groove offsets to match stepCount
            grooveOffsets = (0..<stepCount).map { offsets[$0 % offsets.count] }
        } else {
            grooveOffsets = [Double](repeating: 0.0, count: stepCount)
        }
    }

    func trackIndex(for name: String) -> Int? {
        tracks.firstIndex { $0.name == name }
    }

    private func resized<T>(_ array: [T], to count: Int, default value: T) -> [T] {
        if array.count >= count {
            return Array(array.prefix(count))
        }
        return array + [T](repeating: value, count: count - array.count)
    }
}

struct SequencerPosition {
    var step: Int = 0
    var sampleInStep: Int = 0
    var stepSamples: Int = 0

    mutating func reset(bpm: Double) {
        step = 0
        sampleInStep = 0
        stepSamples = Int(round(Double(Const.sampleRate) * 60.0 / bpm / 4.0))
    }
}

struct Voice {
    var trackIndex: Int = 0
    var sample: [Float] = []
    var position: Int = 0
    var velocity: Float = 0
    var gain: Float = 0
    var isActive: Bool = false
    var isFadingOut: Bool = false
    var fadeRemaining: Int = 0
}

struct VoicePool {
    static let maxVoices = 24
    static let fadeSamples = 180 // ~4ms at 44100

    var voices: [Voice] = (0..<maxVoices).map { _ in Voice() }

    var activeCount: Int {
        voices.count(where: { $0.isActive })
    }

    mutating func activate(trackIndex: Int, sample: [Float], velocity: Float, gain: Float) -> Int? {
        guard let idx = voices.firstIndex(where: { !$0.isActive }) else { return nil }
        voices[idx].trackIndex = trackIndex
        voices[idx].sample = sample
        voices[idx].position = 0
        voices[idx].velocity = velocity
        voices[idx].gain = gain
        voices[idx].isActive = true
        voices[idx].isFadingOut = false
        voices[idx].fadeRemaining = 0
        return idx
    }

    mutating func deactivate(_ index: Int) {
        voices[index].isActive = false
    }

    mutating func fadeOut(trackIndex: Int) {
        for i in 0..<voices.count {
            if voices[i].isActive && voices[i].trackIndex == trackIndex && !voices[i].isFadingOut {
                voices[i].isFadingOut = true
                voices[i].fadeRemaining = VoicePool.fadeSamples
            }
        }
    }
}
```

- [ ] **Step 5: Run tests**

Run: `swift test --filter SequencerPatternTests`
Expected: All 6 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerPattern.swift \
      Sources/GroovyBox/Models/Constants.swift \
      Tests/GroovyBoxTests/SequencerPatternTests.swift
git commit -m "feat: add SequencerPattern, TrackState, VoicePool data structures"
```

---

## Task 2: Define RhythmGenerator Protocol

**Files:**
- Create: `Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift`
- Create: `Tests/GroovyBoxTests/RhythmGeneratorTests.swift`

- [ ] **Step 1: Write tests**

```swift
// Tests/GroovyBoxTests/RhythmGeneratorTests.swift
import Testing
@testable import GroovyBox

@Suite("Rhythm Generator Tests")
struct RhythmGeneratorTests {

    @Test("Manual mode returns empty array")
    func manualModeReturnsEmpty() {
        let result = RhythmMode.manual.generate()
        #expect(result.isEmpty)
    }

    @Test("RhythmMode enum has manual case")
    func enumHasManual() {
        let mode: RhythmMode = .manual
        #expect(mode.name == "Manual")
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter RhythmGeneratorTests`
Expected: Compile error.

- [ ] **Step 3: Create RhythmGenerator.swift**

```swift
// Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift
import Foundation

protocol RhythmGenerator {
    var name: String { get }
    var stepCount: Int { get }
    func generate() -> [Bool]
}

enum RhythmMode: Equatable {
    case manual

    var name: String {
        switch self {
        case .manual: return "Manual"
        }
    }

    func generate() -> [Bool] {
        switch self {
        case .manual: return []
        }
    }

    static func == (lhs: RhythmMode, rhs: RhythmMode) -> Bool {
        switch (lhs, rhs) {
        case (.manual, .manual): return true
        }
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter RhythmGeneratorTests`
Expected: All 2 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/RhythmGenerators/RhythmGenerator.swift \
      Tests/GroovyBoxTests/RhythmGeneratorTests.swift
git commit -m "feat: add RhythmGenerator protocol and RhythmMode enum"
```

---

## Task 3: Build SampleCache

**Files:**
- Create: `Sources/GroovyBox/Sequencer/SampleCache.swift`
- Modify: `Sources/GroovyBox/AudioBridge.swift`

- [ ] **Step 1: Add renderHit method to AudioBridge**

Add this method to `AudioBridge`. It renders a single one-shot hit for a given track using the Python synth engine. This replaces `renderStep` and `renderPattern` which will be removed later.

```swift
// Add to AudioBridge.swift, after the loadDefaults method:

/// Render a one-shot hit sample for a single track.
/// Returns mono [Float] audio. Called from background thread only.
func renderHit(track: String, params: [String: Double], bassNote: String = "C2") -> [Float]? {
    onPythonThread { [self] in
        guard pythonReady, let sequencer = sequencer else { return nil }

        let pyPattern = sequencer.Pattern()

        // Set params for this track
        for (key, value) in params {
            pyPattern.params[PythonObject(track)][PythonObject(key)] = PythonObject(value)
        }

        // Activate step 0 at full velocity
        pyPattern.steps[PythonObject(track)][PythonObject(0)] = PythonObject(true)
        pyPattern.velocities[PythonObject(track)][PythonObject(0)] = PythonObject(1.0)

        // Set bass note if bass track
        if track == "bass" {
            pyPattern.bass_notes[PythonObject(0)] = PythonObject(bassNote)
        }

        // Render step 0 at 120 BPM (just to get the hit audio)
        let result = sequencer.render_step(
            pyPattern,
            step_index: PythonObject(0),
            bpm: PythonObject(120.0)
        )

        // Extract mono (left channel) from stereo result
        let flat = result.flatten()
        let count = Int(flat.shape[0])!
        let frameCount = count / 2
        var buffer = [Float](repeating: 0, count: frameCount)
        for i in 0..<frameCount {
            buffer[i] = Float(flat[PythonObject(i * 2)])!
        }

        // Trim trailing silence
        var lastNonZero = buffer.count - 1
        while lastNonZero > 0 && abs(buffer[lastNonZero]) < 0.0001 {
            lastNonZero -= 1
        }
        return Array(buffer.prefix(lastNonZero + 1))
    }
}
```

- [ ] **Step 2: Create SampleCache.swift**

```swift
// Sources/GroovyBox/Sequencer/SampleCache.swift
import Foundation

final class SampleCache: @unchecked Sendable {
    private let bridge: AudioBridge
    private var hits: [String: [Float]] = [:]
    private var params: [String: [String: Double]] = [:]
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")

    /// Set to true once all tracks have been rendered at least once.
    private(set) var isReady = false

    init(bridge: AudioBridge) {
        self.bridge = bridge
    }

    /// Get the current hit sample for a track. Lock-free read for audio thread.
    func hitSample(for track: String) -> [Float]? {
        hits[track]
    }

    /// Render all tracks with default params. Called once at startup.
    func renderAll(defaults: [String: [String: Double]]) {
        for track in Const.tracks {
            let trackParams = defaults[track] ?? [:]
            params[track] = trackParams
            if let sample = bridge.renderHit(track: track, params: trackParams) {
                hits[track] = sample
            }
        }
        isReady = true
    }

    /// Re-render a single track when its params change.
    func invalidate(track: String, newParams: [String: Double]) {
        params[track] = newParams
        queue.async { [self] in
            if let sample = bridge.renderHit(track: track, params: newParams) {
                hits[track] = sample
            }
        }
    }
}
```

- [ ] **Step 3: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SampleCache.swift \
      Sources/GroovyBox/AudioBridge.swift
git commit -m "feat: add SampleCache and AudioBridge.renderHit"
```

---

## Task 4: Build PatternView (Observable UI Projection)

**Files:**
- Create: `Sources/GroovyBox/Sequencer/PatternView.swift`

- [ ] **Step 1: Create PatternView.swift**

PatternView is an `@Observable` class that the UI binds to. It wraps a `SequencerPattern` and provides the same interface the views currently expect. Writes go through it and set a dirty flag for the audio thread.

```swift
// Sources/GroovyBox/Sequencer/PatternView.swift
import Foundation
import SwiftUI

@Observable
final class PatternView: @unchecked Sendable {
    private(set) var pending: SequencerPattern

    /// Atomic flag: set by UI, cleared by audio thread after swap
    var needsSwap = false

    // Synth params and ranges (for UI knobs, not used by audio thread)
    var params: [String: [String: Double]] = [:]
    var paramRanges: [String: [String: ClosedRange<Double>]] = [:]

    init(_ pattern: SequencerPattern = SequencerPattern()) {
        self.pending = pattern
    }

    // MARK: - Read accessors for UI binding

    var stepCount: Int { pending.stepCount }
    var bpm: Double {
        get { pending.bpm }
        set { pending.bpm = newValue; needsSwap = true }
    }
    var groove: String { pending.groove }
    var bassNotes: [String] {
        get { pending.bassNotes }
        set { pending.bassNotes = newValue; needsSwap = true }
    }

    // MARK: - Track accessors

    func steps(for track: String) -> [Bool] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].steps
    }

    func velocities(for track: String) -> [Float] {
        guard let idx = pending.trackIndex(for: track) else { return [] }
        return pending.tracks[idx].velocities
    }

    func gain(for track: String) -> Float {
        guard let idx = pending.trackIndex(for: track) else { return 1.0 }
        return pending.tracks[idx].gain
    }

    func isStepActive(track: String, step: Int) -> Bool {
        guard let idx = pending.trackIndex(for: track) else { return false }
        return pending.tracks[idx].steps[step]
    }

    func velocity(track: String, step: Int) -> Double {
        guard let idx = pending.trackIndex(for: track) else { return 1.0 }
        return Double(pending.tracks[idx].velocities[step])
    }

    // MARK: - Mutations (set needsSwap)

    func toggleStep(track: String, step: Int) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].steps[step].toggle()
        needsSwap = true
    }

    func setVelocity(track: String, step: Int, velocity: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].velocities[step] = velocity
        needsSwap = true
    }

    func setGain(track: String, gain: Float) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].gain = gain
        needsSwap = true
    }

    func setMuted(track: String, muted: Bool) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].muted = muted
        needsSwap = true
    }

    func setGroove(_ name: String) {
        pending.setGroove(name)
        needsSwap = true
    }

    func setStepCount(_ count: Int) {
        pending.setStepCount(count)
        needsSwap = true
    }

    func setBassNote(step: Int, note: String) {
        pending.bassNotes[step] = note
        needsSwap = true
    }

    func clearTrack(_ track: String) {
        guard let idx = pending.trackIndex(for: track) else { return }
        pending.tracks[idx].steps = [Bool](repeating: false, count: pending.stepCount)
        needsSwap = true
    }

    func clearAll() {
        for i in 0..<pending.tracks.count {
            pending.tracks[i].steps = [Bool](repeating: false, count: pending.stepCount)
        }
        needsSwap = true
    }

    // MARK: - Gains dict for UI compatibility

    var gains: [String: Double] {
        get {
            Dictionary(uniqueKeysWithValues: pending.tracks.map { ($0.name, Double($0.gain)) })
        }
        set {
            for (name, val) in newValue {
                setGain(track: name, gain: Float(val))
            }
        }
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Sequencer/PatternView.swift
git commit -m "feat: add PatternView observable projection for UI binding"
```

---

## Task 5: Build SequencerCallback (Audio Render)

**Files:**
- Create: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`

- [ ] **Step 1: Create SequencerCallback.swift**

This contains the lock-free audio render function. It's a pure function that operates on mutable state passed to it -- no class, no allocations.

```swift
// Sources/GroovyBox/Sequencer/SequencerCallback.swift
import AVFoundation
import Foundation

/// Choke group definitions: triggering the key track fades out the value track.
let chokeGroups: [Int: Int] = {
    // hihat (index 2) chokes openhat (index 3)
    let hihatIdx = Const.tracks.firstIndex(of: "hihat")!
    let openhatIdx = Const.tracks.firstIndex(of: "openhat")!
    return [hihatIdx: openhatIdx]
}()

/// Fill an audio buffer from the sequencer state.
/// Called on the audio thread -- must be lock-free, no allocations.
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    pattern: inout SequencerPattern,
    pendingPattern: SequencerPattern,
    needsSwap: inout Bool,
    voicePool: inout VoicePool,
    sampleCache: SampleCache,
    currentStep: inout Int
) {
    let ablPointer = UnsafeMutableAudioBufferListPointer(buffer)
    guard ablPointer.count >= 2 else { return }

    let leftBuffer = ablPointer[0]
    let rightBuffer = ablPointer[1]
    guard let leftPtr = leftBuffer.mData?.assumingMemoryBound(to: Float.self),
          let rightPtr = rightBuffer.mData?.assumingMemoryBound(to: Float.self)
    else { return }

    for frame in 0..<frameCount {
        // ── Step boundary ──
        if position.sampleInStep >= position.stepSamples {
            position.sampleInStep = 0
            position.step = (position.step + 1) % pattern.stepCount

            // Swap pattern if UI changed something
            if needsSwap {
                pattern = pendingPattern
                needsSwap = false
                // Recalculate step duration (BPM may have changed)
                position.stepSamples = Int(round(
                    Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0
                ))
            }

            // Publish step for UI
            currentStep = position.step

            // Trigger hits for active tracks
            for trackIdx in 0..<pattern.tracks.count {
                let track = pattern.tracks[trackIdx]
                if track.muted { continue }
                if !track.steps[position.step] { continue }
                guard let sample = sampleCache.hitSample(for: track.name) else { continue }

                // Choke groups: fade out choked track
                if let chokedIdx = chokeGroups[trackIdx] {
                    voicePool.fadeOut(trackIndex: chokedIdx)
                }

                // Calculate groove offset in samples
                let grooveOffset = pattern.grooveOffsets[position.step]
                let offsetSamples = Int(grooveOffset * Double(position.stepSamples))

                // Activate voice
                if let _ = voicePool.activate(
                    trackIndex: trackIdx,
                    sample: sample,
                    velocity: track.velocities[position.step],
                    gain: track.gain
                ) {
                    // Apply groove offset: negative position = delayed start
                    if offsetSamples > 0 {
                        voicePool.voices[voicePool.voices.count - 1].position = -offsetSamples
                    }
                }
            }
        }

        // ── Mix active voices ──
        var left: Float = 0
        var right: Float = 0

        for i in 0..<voicePool.voices.count {
            guard voicePool.voices[i].isActive else { continue }

            // Delayed by groove offset -- not yet playing
            if voicePool.voices[i].position < 0 {
                voicePool.voices[i].position += 1
                continue
            }

            let pos = voicePool.voices[i].position
            if pos >= voicePool.voices[i].sample.count {
                voicePool.voices[i].isActive = false
                continue
            }

            var s = voicePool.voices[i].sample[pos]
                * voicePool.voices[i].velocity
                * voicePool.voices[i].gain

            // Handle fadeout (choke)
            if voicePool.voices[i].isFadingOut {
                let fade = Float(voicePool.voices[i].fadeRemaining)
                    / Float(VoicePool.fadeSamples)
                s *= fade
                voicePool.voices[i].fadeRemaining -= 1
                if voicePool.voices[i].fadeRemaining <= 0 {
                    voicePool.voices[i].isActive = false
                    continue
                }
            }

            left += s
            right += s
            voicePool.voices[i].position += 1
        }

        // Soft clip
        leftPtr[frame] = tanh(left) * 0.98
        rightPtr[frame] = tanh(right) * 0.98
        position.sampleInStep += 1
    }
}
```

- [ ] **Step 2: Build and verify**

Run: `swift build`
Expected: Build complete.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift
git commit -m "feat: add lock-free audio render callback"
```

---

## Task 6: Build SequencerEngine

**Files:**
- Create: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`
- Create: `Tests/GroovyBoxTests/SequencerEngineTests.swift`

- [ ] **Step 1: Write tests**

```swift
// Tests/GroovyBoxTests/SequencerEngineTests.swift
import Testing
@testable import GroovyBox

@Suite("Sequencer Engine Tests")
struct SequencerEngineTests {

    @Test("Engine starts not playing")
    func startsNotPlaying() {
        let engine = GroovyBox.SequencerEngine()
        #expect(engine.isPlaying == false)
        #expect(engine.currentStep == -1)
    }

    @Test("Pattern view reflects default BPM")
    func defaultBPM() {
        let engine = GroovyBox.SequencerEngine()
        #expect(engine.patternView.bpm == 120.0)
    }

    @Test("Toggle step updates pattern view")
    func toggleStep() {
        let engine = GroovyBox.SequencerEngine()
        engine.setStep(track: "kick", step: 0, active: true)
        #expect(engine.patternView.isStepActive(track: "kick", step: 0) == true)
        engine.setStep(track: "kick", step: 0, active: false)
        #expect(engine.patternView.isStepActive(track: "kick", step: 0) == false)
    }

    @Test("Set BPM updates pattern view")
    func setBPM() {
        let engine = GroovyBox.SequencerEngine()
        engine.setBPM(140.0)
        #expect(engine.patternView.bpm == 140.0)
    }

    @Test("Set groove updates pattern view")
    func setGroove() {
        let engine = GroovyBox.SequencerEngine()
        engine.setGroove("Straight")
        #expect(engine.patternView.groove == "Straight")
    }

    @Test("Clear all resets all steps")
    func clearAll() {
        let engine = GroovyBox.SequencerEngine()
        engine.setStep(track: "kick", step: 0, active: true)
        engine.setStep(track: "snare", step: 4, active: true)
        engine.clearAll()
        for track in Const.tracks {
            for step in 0..<16 {
                #expect(engine.patternView.isStepActive(track: track, step: step) == false)
            }
        }
    }
}
```

- [ ] **Step 2: Run tests to verify they fail**

Run: `swift test --filter SequencerEngineTests`
Expected: Compile error.

- [ ] **Step 3: Create SequencerEngine.swift**

```swift
// Sources/GroovyBox/Sequencer/SequencerEngine.swift
import AVFoundation
import Foundation

@Observable
final class SequencerEngine: @unchecked Sendable {
    private let audioEngine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?

    // Double-buffered pattern state
    private var activePattern = SequencerPattern()
    private var _needsSwap = false

    // Voice pool for sample playback
    private var voicePool = VoicePool()

    // Playback position
    private var position = SequencerPosition()

    // Sample cache for pre-rendered hits
    private var sampleCache: SampleCache?

    // Public observable state
    let patternView: PatternView
    var isPlaying = false
    var currentStep = -1

    // Bridge for Python synth rendering
    private var bridge: AudioBridge?

    var isReady: Bool { sampleCache?.isReady ?? false }

    init() {
        self.patternView = PatternView()
    }

    /// Initialize Python bridge, load defaults, pre-render all samples.
    func initBridge() {
        guard bridge == nil else { return }
        bridge = AudioBridge()
        bridge?.loadDefaults(patternView)
        let cache = SampleCache(bridge: bridge!)
        cache.renderAll(defaults: patternView.params)
        sampleCache = cache
    }

    // MARK: - Playback

    func start() {
        guard isReady, !isPlaying else { return }

        // Copy pending into active
        activePattern = patternView.pending
        position.reset(bpm: activePattern.bpm)
        position.step = -1 // will advance to 0 on first boundary
        position.sampleInStep = position.stepSamples // force immediate step boundary
        voicePool = VoicePool()
        _needsSwap = false

        let format = AVAudioFormat(
            standardFormatWithSampleRate: Double(Const.sampleRate),
            channels: 2
        )!

        // Capture mutable state for the callback
        let cache = sampleCache!
        var pos = position
        var active = activePattern
        var pool = voicePool
        var swap = _needsSwap
        var step = currentStep

        sourceNode = AVAudioSourceNode(format: format) {
            [weak self] _, _, frameCount, bufferList -> OSStatus in

            guard let self = self else { return noErr }

            // Check for pending swap from UI
            if self.patternView.needsSwap {
                swap = true
            }

            sequencerRender(
                buffer: bufferList,
                frameCount: Int(frameCount),
                position: &pos,
                pattern: &active,
                pendingPattern: self.patternView.pending,
                needsSwap: &swap,
                voicePool: &pool,
                sampleCache: cache,
                currentStep: &step
            )

            // Write swap state back
            if !swap {
                self.patternView.needsSwap = false
            }

            // Publish step to UI
            if step != self.currentStep {
                DispatchQueue.main.async {
                    self.currentStep = step
                }
            }

            return noErr
        }

        audioEngine.attach(sourceNode!)
        audioEngine.connect(sourceNode!, to: audioEngine.mainMixerNode, format: format)

        do {
            try audioEngine.start()
            isPlaying = true
        } catch {
            print("Failed to start audio engine: \(error)")
        }
    }

    func stop() {
        isPlaying = false
        audioEngine.stop()
        if let node = sourceNode {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
        }
        sourceNode = nil
        currentStep = -1
    }

    func togglePlayback() {
        isPlaying ? stop() : start()
    }

    // MARK: - Pattern Editing

    func setStep(track: String, step: Int, active: Bool) {
        guard let idx = patternView.pending.trackIndex(for: track) else { return }
        patternView.pending.tracks[idx].steps[step] = active
        patternView.needsSwap = true
    }

    func toggleStep(track: String, step: Int) {
        patternView.toggleStep(track: track, step: step)
    }

    func setBPM(_ bpm: Double) {
        patternView.bpm = bpm
    }

    func setGroove(_ name: String) {
        patternView.setGroove(name)
    }

    func setGain(track: String, gain: Float) {
        patternView.setGain(track: track, gain: gain)
    }

    func clearAll() {
        patternView.clearAll()
    }

    /// Called when synth params change (from knob UI).
    func updateSynthParams(track: String, params: [String: Double]) {
        patternView.params[track] = params
        sampleCache?.invalidate(track: track, newParams: params)
    }
}

// MARK: - loadDefaults for PatternView

extension AudioBridge {
    func loadDefaults(_ patternView: PatternView) {
        onPythonThread { [self] in
            guard pythonReady, let sequencer = sequencer else { return }

            let pyPattern = sequencer.Pattern()

            // Copy default params
            let paramDict = pyPattern.params
            for track in Const.tracks {
                let trackParams = paramDict[PythonObject(track)]
                var swiftParams: [String: Double] = [:]
                for key in trackParams.keys() {
                    let k = String(key)!
                    swiftParams[k] = Double(trackParams[key])!
                }
                patternView.params[track] = swiftParams
            }

            // Copy param ranges
            let ranges = sequencer.PARAM_RANGES
            for track in Const.tracks {
                let trackRanges = ranges[PythonObject(track)]
                var swiftRanges: [String: ClosedRange<Double>] = [:]
                for key in trackRanges.keys() {
                    let k = String(key)!
                    let tuple = trackRanges[key]
                    let lo = Double(tuple[0])!
                    let hi = Double(tuple[1])!
                    swiftRanges[k] = lo...hi
                }
                patternView.paramRanges[track] = swiftRanges
            }
        }
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter SequencerEngineTests`
Expected: All 6 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift \
      Tests/GroovyBoxTests/SequencerEngineTests.swift
git commit -m "feat: add SequencerEngine with AVAudioSourceNode callback"
```

---

## Task 7: Wire UI to SequencerEngine

**Files:**
- Modify: `Sources/GroovyBox/ContentView.swift`
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`
- Modify: `Sources/GroovyBox/Views/SequencerGrid.swift`
- Modify: `Sources/GroovyBox/Views/TrackRow.swift`
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Modify: `Sources/GroovyBox/Views/SoundEditor.swift`
- Modify: `Sources/GroovyBox/Views/MixerPanel.swift`
- Modify: `Sources/GroovyBox/Views/BassPitchEditor.swift`

This is the biggest task. Every view currently references `Pattern` and `AudioEngine`. They need to be updated to use `SequencerEngine` and `PatternView`.

- [ ] **Step 1: Update ContentView**

Replace entire file:

```swift
import SwiftUI

struct ContentView: View {
    @State private var engine = SequencerEngine()
    @State private var selectedTrack = "kick"
    @State private var showEditor = false

    var body: some View {
        ZStack(alignment: .bottom) {
            GroovyTheme.base.ignoresSafeArea()

            if engine.isReady {
                VStack(spacing: 0) {
                    TransportBar(
                        patternView: engine.patternView,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() }
                    )

                    SequencerGrid(
                        patternView: engine.patternView,
                        selectedTrack: selectedTrack,
                        currentStep: engine.currentStep,
                        onSelectTrack: { track in
                            selectedTrack = track
                            showEditor = true
                        }
                    )
                }

                if showEditor {
                    VStack(spacing: 0) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { showEditor = false }

                        EditorPanel(
                            patternView: engine.patternView,
                            selectedTrack: $selectedTrack,
                            onParamsChanged: { track, params in
                                engine.updateSynthParams(track: track, params: params)
                            }
                        )
                        .transition(.move(edge: .bottom))
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing...")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showEditor)
        .onAppear {
            engine.initBridge()
        }
    }
}
```

- [ ] **Step 2: Update TransportBar**

Change the `pattern` parameter to `patternView`. Replace `@Bindable var pattern: Pattern` with `@Bindable var patternView: PatternView`. Update all references from `pattern.bpm` to `patternView.bpm`, `pattern.groove` to `patternView.groove`, `$pattern.groove` to binding through patternView, etc.

Key changes:
- `@Bindable var pattern: Pattern` -> `@Bindable var patternView: PatternView`
- Groove Menu selection: `patternView.setGroove(groove)` instead of separate `pattern.groove = groove; pattern.setGroove(groove)`
- BPM display: `patternView.bpm`

- [ ] **Step 3: Update SequencerGrid**

Change `@Bindable var pattern: Pattern` to `let patternView: PatternView`. Pass `patternView` to `TrackRow` instead of `pattern`.

- [ ] **Step 4: Update TrackRow**

Change `@Bindable var pattern: Pattern` to `let patternView: PatternView`. Update step cell bindings:
- `pattern.steps[track]?[step] ?? false` -> `patternView.isStepActive(track: track, step: step)`
- `pattern.velocities[track]?[step] ?? 0.8` -> `patternView.velocity(track: track, step: step)`
- `pattern.toggleStep(track: track, step: step)` -> `patternView.toggleStep(track: track, step: step)`

- [ ] **Step 5: Update EditorPanel**

Change `@Bindable var pattern: Pattern` to `@Bindable var patternView: PatternView`. Add `onParamsChanged` callback. Pass `patternView` to SoundEditor, MixerPanel, BassPitchEditor.

- [ ] **Step 6: Update SoundEditor**

Change `@Bindable var pattern: Pattern` to `@Bindable var patternView: PatternView`. Update knob bindings:
- Read from `patternView.params[track]?[key]`
- Write to `patternView.params[track]?[key]` and call `onParamsChanged`
- Range from `patternView.paramRanges[track]?[key]`

- [ ] **Step 7: Update MixerPanel**

Change `@Bindable var pattern: Pattern` to `@Bindable var patternView: PatternView`. Update gain bindings:
- Read: `patternView.gain(for: track)`
- Write: `patternView.setGain(track: track, gain: Float(newValue))`

- [ ] **Step 8: Update BassPitchEditor**

Change `@Bindable var pattern: Pattern` to `@Bindable var patternView: PatternView`. Update:
- `pattern.steps["bass"]?[step]` -> `patternView.isStepActive(track: "bass", step: step)`
- `pattern.bassNotes[step]` -> `patternView.bassNotes[step]`
- `pattern.bassNotes[step] = newNote` -> `patternView.setBassNote(step: step, note: newNote)`

- [ ] **Step 9: Build and verify**

Run: `swift build`
Expected: Build complete. All views compile against the new API.

- [ ] **Step 10: Commit**

```bash
git add Sources/GroovyBox/ContentView.swift \
      Sources/GroovyBox/Views/
git commit -m "feat: wire all views to SequencerEngine and PatternView"
```

---

## Task 8: Remove Old Code

**Files:**
- Delete: `Sources/GroovyBox/AudioEngine.swift`
- Delete: `Sources/GroovyBox/AudioPlayer.swift`
- Delete: `Sources/GroovyBox/Models/Pattern.swift`
- Delete: `Tests/GroovyBoxTests/AudioEngineTests.swift`
- Delete: `Tests/GroovyBoxTests/PatternTests.swift`
- Modify: `Sources/GroovyBox/AudioBridge.swift` (remove renderPattern, renderStep, buildPyPattern)

- [ ] **Step 1: Delete old files**

```bash
git rm Sources/GroovyBox/AudioEngine.swift \
      Sources/GroovyBox/AudioPlayer.swift \
      Sources/GroovyBox/Models/Pattern.swift \
      Tests/GroovyBoxTests/AudioEngineTests.swift \
      Tests/GroovyBoxTests/PatternTests.swift
```

- [ ] **Step 2: Clean up AudioBridge**

Remove these methods from AudioBridge.swift:
- `renderPattern(_:)` 
- `renderStep(_:step:)`
- `stepSamples(bpm:)`
- `barSamples(bpm:)`
- `buildPyPattern(_:sequencer:)`
- `randomize(_:)`

Keep:
- `init()`, `setupPython()`, `onPythonThread`
- `loadDefaults(_:)` (the PatternView version)
- `renderHit(track:params:bassNote:)`

- [ ] **Step 3: Build and run tests**

Run: `swift test`
Expected: All new tests pass (SequencerPatternTests, SequencerEngineTests, RhythmGeneratorTests). Old tests are gone.

- [ ] **Step 4: Commit**

```bash
git add -A
git commit -m "refactor: remove old AudioEngine, AudioPlayer, Pattern in favor of SequencerEngine"
```

---

## Task 9: End-to-End Verification

**Files:**
- No new files

- [ ] **Step 1: Run full test suite**

Run: `swift test`
Expected: All tests pass.

- [ ] **Step 2: Build and run**

Run: `swift run`
Expected: App launches, shows sequencer grid.

- [ ] **Step 3: Functional verification**

1. Toggle steps on kick track -- hear them on the next playhead pass
2. Toggle steps on snare -- hear both kick and snare together
3. Activate hihat steps -- hear hihat, verify openhat chokes work
4. Change BPM -- tempo changes immediately
5. Change groove -- swing applied
6. Open editor panel, change synth knobs -- sound changes after brief re-render
7. Playhead display matches audio position exactly

- [ ] **Step 4: Commit and push**

```bash
git add -A
git commit -m "polish: native sequencer engine verified end-to-end"
git push origin main
```
