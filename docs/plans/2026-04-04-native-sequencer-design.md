# Native Swift Sequencer Engine — Design Spec

**Goal:** Replace the Python-based sequencer with a native Swift audio-callback sequencer that renders on the audio thread with zero-lag step response. Pre-rendered one-shot samples bridge to the existing Python synth engines until those are ported natively.

**Scope:** Sequencer engine only. Synthesis stays in Python. Effects (reverb, delay) are deferred. Only the step sequencer rhythm mode is implemented; other RhythmGenerator algorithms are stubbed but not built.

---

## Architecture

Three layers, each on its own thread:

```
UI Layer (main thread)
  Writes to PendingPattern via SequencerEngine methods.
  Reads currentStep for playhead display.

Sequencer Core (audio thread, lock-free)
  AVAudioSourceNode callback. Reads ActivePattern, triggers
  pre-rendered hit samples, mixes into output buffer.
  Swaps PendingPattern into ActivePattern at step boundaries.

Sample Cache (background thread)
  Renders one-shot hit audio per track via Python/PythonKit.
  Atomically updates hit buffers when synth params change.
```

The audio callback does no allocation, no locking, and no Python calls. Everything it touches is pre-allocated and fixed-size.

---

## Data Structures

### TrackState

Per-track data read by the audio thread. Pre-allocated to max step count.

```swift
struct TrackState {
    var steps: [Bool]              // length = stepCount (max 64)
    var velocities: [Float]        // length = stepCount (max 64)
    var gain: Float                // track volume 0-1.5
    var muted: Bool
    var rhythmMode: RhythmMode     // .manual or algorithm
}
```

### SequencerPattern

The full pattern state. Two copies exist: `active` (audio reads) and `pending` (UI writes).

```swift
struct SequencerPattern {
    var stepCount: Int             // 16, 32, or 64
    var tracks: [TrackState]       // 6 tracks
    var bpm: Double
    var grooveOffsets: [Double]    // length = stepCount (max 64)
    var bassNotes: [String]       // length = stepCount (max 64)
}
```

All arrays are pre-allocated at capacity 64. `stepCount` determines how much is used. No dynamic allocation during playback.

### SequencerPosition

Tracks where the playhead is within the pattern.

```swift
struct SequencerPosition {
    var step: Int                  // 0..<stepCount
    var sampleInStep: Int          // 0..<stepSamples
    var stepSamples: Int           // derived from BPM: SR * 60 / bpm / 4
}
```

### Voice

A currently-playing hit sample. The engine maintains a fixed pool of voices.

```swift
struct Voice {
    var trackIndex: Int
    var sampleBuffer: [Float]     // reference to cached hit sample
    var position: Int             // current read position in buffer
    var velocity: Float
    var gain: Float
    var isActive: Bool
}
```

Maximum simultaneous voices: 24 (6 tracks x 4 overlapping hits). Pre-allocated at startup. When a voice finishes (position >= buffer length), it's marked inactive and recycled.

---

## Audio Callback (AVAudioSourceNode)

The callback is called by the system to fill audio buffers, typically 256-512 frames at 44100 Hz (~172 calls/second).

```
onRender(buffer, frameCount):
  for each frame in 0..<frameCount:

    if position.sampleInStep >= position.stepSamples:
      // ── Step boundary ──
      position.sampleInStep = 0
      position.step = (position.step + 1) % pattern.stepCount

      // Swap pattern if UI changed something
      if needsSwap.load():
        memcpy(active, pending)
        needsSwap.store(false)

      // Recalculate step duration (BPM may have changed)
      position.stepSamples = Int(SR * 60.0 / active.bpm / 4.0)

      // Publish step for UI playhead
      currentStep.store(position.step)

      // Trigger hits for active tracks on this step
      for each track in active.tracks:
        if track.muted: continue
        if !track.steps[position.step]: continue
        if track.hitSample == nil: continue

        // Find a free voice and start it
        voice = nextFreeVoice()
        voice.sampleBuffer = track.hitSample
        voice.position = 0  (adjusted by groove offset)
        voice.velocity = track.velocities[position.step]
        voice.gain = track.gain
        voice.isActive = true

    // ── Mix all active voices ──
    var left: Float = 0
    var right: Float = 0
    for each voice in voicePool:
      if !voice.isActive: continue
      if voice.position >= voice.sampleBuffer.count:
        voice.isActive = false
        continue
      let s = voice.sampleBuffer[voice.position] * voice.velocity * voice.gain
      left += s
      right += s
      voice.position += 1

    // Soft clip
    buffer.left[frame] = tanh(left) * 0.98
    buffer.right[frame] = tanh(right) * 0.98
    position.sampleInStep += 1
```

### Groove Offset Handling

Groove offsets shift when within a step the hit triggers. A positive offset delays the trigger:

```
grooveSamples = Int(grooveOffsets[step] * stepSamples)
voice.position = -grooveSamples  // negative = delayed start
```

During mixing, voices with negative position are silent (not yet triggered). This keeps the step boundary aligned but shifts the audible hit.

### Choke Groups

When hihat triggers, any active openhat voices are faded out over ~180 samples (4ms). The callback checks for choke relationships at trigger time:

```
if track is "hihat":
  for each active voice where voice.track == "openhat":
    mark voice for fadeout (180 samples)
```

Fadeout voices multiply their output by a linear ramp from 1.0 to 0.0.

---

## SequencerEngine

The main public API. Owns the AVAudioEngine, the pattern store, and the sample cache.

```swift
class SequencerEngine {
    // Playback
    func start()
    func stop()
    var isPlaying: Bool

    // Pattern editing (writes to pending, sets needsSwap)
    func setStep(track: String, step: Int, active: Bool)
    func setVelocity(track: String, step: Int, velocity: Float)
    func setGain(track: String, gain: Float)
    func setMuted(track: String, muted: Bool)
    func setBPM(_ bpm: Double)
    func setGroove(_ name: String)
    func setStepCount(_ count: Int)
    func setBassNote(step: Int, note: String)

    // Rhythm algorithms (generates steps, writes to pending)
    func setRhythmMode(track: String, mode: RhythmMode)

    // Observable state for UI
    var currentStep: Int        // atomic, read by UI for playhead
    var pattern: PatternView    // read-only view of pending state for UI binding
}
```

### PatternView

A read-only `@Observable` projection of the pending pattern for SwiftUI binding. The UI reads from this; writes go through `SequencerEngine` methods which update pending and set `needsSwap`.

This replaces the current `Pattern` model for all UI-facing reads.

---

## SampleCache

Manages pre-rendered one-shot audio buffers per track.

```swift
class SampleCache {
    // Render a hit for one track using Python synth engine
    func renderHit(track: String, params: [String: Double]) -> [Float]

    // Cached hits per track
    var hits: [String: [Float]]

    // Called when synth params change
    func invalidate(track: String)
}
```

**Rendering flow:**
1. UI changes a synth param (e.g. kick body_freq)
2. `SampleCache.invalidate("kick")` is called
3. Background thread calls Python `synths.synth_kick(...)` via PythonKit
4. Resulting `[Float]` is stored in `hits["kick"]`
5. Audio callback picks up the new buffer next time kick triggers

**Thread safety:** The hit buffer swap uses a simple atomic pointer pattern. The audio thread reads the current pointer; the background thread prepares a new buffer and atomically replaces the pointer.

**Startup:** All 6 tracks are pre-rendered with default params before playback is enabled.

---

## RhythmGenerator Protocol

```swift
protocol RhythmGenerator {
    var name: String { get }
    var stepCount: Int { get }
    func generate() -> [Bool]
}
```

### RhythmMode Enum

```swift
enum RhythmMode {
    case manual
    case euclidean(EuclideanGenerator)
    case aksak(AksakGenerator)
    case polyrhythm(PolyrhythmGenerator)
    case phase(PhaseGenerator)
    case golomb(GolombGenerator)
    case drunk(DrunkGenerator)
    case fibonacci
    case cellular(CellularGenerator)
}
```

For this phase, only `.manual` is fully implemented. The protocol and enum are defined so the architecture supports future algorithms without changes to the sequencer core.

When a track's `rhythmMode` is set to an algorithm:
1. `generator.generate()` produces `[Bool]`
2. Result is written to `pending.tracks[i].steps`
3. `needsSwap` is set
4. Audio picks up the new steps at the next step boundary

When mode is `.manual`, the UI writes steps directly.

---

## Pattern Swap Mechanism

```
needsSwap: AtomicBool (false)

UI thread:                          Audio thread:
  pending.tracks[0].steps[8] = true
  needsSwap.store(true)
                                      // at step boundary:
                                      if needsSwap.load():
                                        active = pending  // memcpy
                                        needsSwap.store(false)
```

The copy happens once per step boundary (every ~125ms at 120 BPM). It copies the full SequencerPattern struct which is fixed-size and small (~3KB for 64-step, 6-track pattern).

No locks, no allocation, no contention. The UI thread can write freely -- worst case the audio thread picks up changes one step late.

---

## Playhead Display

The audio callback writes `currentStep` to an atomic Int. The UI reads it via an `@Observable` property on `SequencerEngine` that polls on a display-link timer or SwiftUI's animation frame.

This replaces the current Timer-based step animation. The playhead is now driven directly by actual audio position, so it's perfectly in sync.

---

## What Gets Removed

- `AudioEngine.swift` -- replaced by `SequencerEngine`
- `AudioPlayer.swift` -- replaced by `AVAudioSourceNode` in SequencerEngine
- `AudioBridge.renderPattern()` -- replaced by callback
- `AudioBridge.renderStep()` -- replaced by callback
- `AudioBridge.buildPyPattern()` -- replaced by SampleCache
- `sequencer.render_pattern()` in Python -- no longer called
- `sequencer.render_step()` in Python -- no longer called
- The step timer in AudioEngine -- replaced by atomic currentStep

## What Stays

- `AudioBridge` -- reduced role: only used by SampleCache to call Python synths
- `synths.py` -- still renders one-shot hits (called from SampleCache)
- `fx.py` -- unused until effects engine is built
- `sequencer.py` -- only used for `PARAM_RANGES`, `DEFAULT_PARAMS`, `BASS_NOTES` constants
- All SwiftUI views -- updated to use SequencerEngine instead of AudioEngine
- `Pattern.swift` -- replaced by SequencerPattern + PatternView

## What's New

```
Sources/GroovyBox/
  Sequencer/
    SequencerEngine.swift       -- public API, owns AVAudioEngine
    SequencerCallback.swift     -- AVAudioSourceNode render callback
    SequencerPattern.swift      -- TrackState, SequencerPattern, SequencerPosition
    PatternView.swift           -- @Observable read-only projection for UI
    SampleCache.swift           -- pre-rendered hit management
    Voice.swift                 -- voice pool for sample playback
  RhythmGenerators/
    RhythmGenerator.swift       -- protocol
    RhythmMode.swift            -- enum
    ManualMode.swift            -- pass-through (existing behavior)
```

---

## Testing Strategy

**Unit tests (no audio):**
- SequencerPattern: step count changes, groove offset application
- PatternView: reflects pending state correctly
- Voice pool: allocation, recycling, max voices
- RhythmMode: manual mode passes steps through unchanged
- SampleCache: invalidation triggers re-render

**Integration tests:**
- Start/stop: engine starts and stops without crashes
- Step toggle: change propagates through swap to active pattern
- BPM change: stepSamples recalculated correctly

**Manual verification:**
- Toggle step during playback, hear it on next pass
- Change BPM, hear tempo change immediately
- Change synth param, hear new sound on next trigger
- Playhead display matches audio exactly
