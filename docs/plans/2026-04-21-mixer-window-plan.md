# Mixer Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Move the MIX panel out of the editor into a standalone macOS Window (Cmd+Shift+M) with vertical faders, post-fader dB peak meters, peak-hold markers, per-strip pan-spread indicators for multi-stem tracks, and a master strip with stereo metering.

**Architecture:** Lock-free per-track peak publication from the audio callback via a raw `UnsafeMutablePointer<Float>` in `MeterState`; UI-side `MixerViewState` polls at 30Hz and applies exponential decay + configurable peak-hold. A new `Window("Mixer", id: "mixer")` SwiftUI scene hosts the mixer chrome. Greenfield HIG-themed (no `GroovyTheme.*` references).

**Tech Stack:** Swift 6, SwiftUI (`Window` scene, `@Environment(\.openWindow)`, `@FocusState`, `.keyboardShortcut`), Accelerate (`vDSP_maxmgv`), Swift Testing.

**Spec:** `docs/plans/2026-04-21-mixer-window-design.md`

---

## File Structure

**New files:**
- `Sources/GroovyBox/Sequencer/MeterState.swift` -- lock-free float-pointer store; audio thread writes, UI thread reads.
- `Sources/GroovyBox/Sequencer/MixerViewState.swift` -- `@Observable` UI state; polls MeterState at 30Hz; applies decay + peak-hold.
- `Sources/GroovyBox/Views/Mixer/VerticalFader.swift` -- custom drag-based vertical fader.
- `Sources/GroovyBox/Views/Mixer/MeterView.swift` -- peak meter bar, mono or stereo variant.
- `Sources/GroovyBox/Views/Mixer/PanSpreadIndicator.swift` -- horizontal L/R dot indicator for multi-stem tracks, draggable.
- `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift` -- per-track strip composition.
- `Sources/GroovyBox/Views/Mixer/MasterStrip.swift` -- master strip composition.
- `Sources/GroovyBox/Views/Mixer/MixerWindow.swift` -- the scene body; composes 6 `ChannelStrip`s + 1 `MasterStrip`.
- `Tests/GroovyBoxTests/MeterStateTests.swift` -- read/write/reset tests.
- `Tests/GroovyBoxTests/MixerViewStateTests.swift` -- dB math, decay, peak-hold tests.

**Modified files:**
- `Sources/GroovyBox/Sequencer/SequencerEngine.swift` -- own `MeterState`, expose `MixerViewState`, reset on stop.
- `Sources/GroovyBox/Sequencer/SequencerCallback.swift` -- add signature params + peak writes after per-track FX and after master bus.
- `Sources/GroovyBox/GroovyBoxApp.swift` -- add `Window("Mixer", id: "mixer")` scene with Cmd+Shift+M.
- `Sources/GroovyBox/Views/TransportBar.swift` -- add MIXER button.
- `Sources/GroovyBox/Views/EditorPanel.swift` -- remove `.mix` tab case and `MixerPanel` invocation.
- `docs/UI_GUIDELINES.md` -- populate "Section and panel layouts" with the mixer window entry.
- `TODO.md` -- tick "Move MIX panel to transport bar"; add v0.8 per-track pan bullet; add peak-hold note on the Preferences bullet.

**Deleted:**
- `Sources/GroovyBox/Views/MixerPanel.swift` -- replaced by `MixerWindow`.

---

## Task 1: `MeterState` -- lock-free float store (TDD)

**Files:**
- Create: `Tests/GroovyBoxTests/MeterStateTests.swift`
- Create: `Sources/GroovyBox/Sequencer/MeterState.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/MeterStateTests.swift`:

```swift
import Testing
@testable import GroovyBox

@Suite("MeterState Tests")
struct MeterStateTests {

    @Test("MeterState count is 8 (6 tracks + master L/R)")
    func count() {
        let state = MeterState()
        #expect(state.count == 8)
    }

    @Test("MeterState track indices cover 0..<6")
    func trackIndices() {
        #expect(MeterState.kickIndex == 0)
        #expect(MeterState.snareIndex == 1)
        #expect(MeterState.hihatIndex == 2)
        #expect(MeterState.openhatIndex == 3)
        #expect(MeterState.clapIndex == 4)
        #expect(MeterState.bassIndex == 5)
    }

    @Test("MeterState master indices are 6 (L) and 7 (R)")
    func masterIndices() {
        #expect(MeterState.masterLeftIndex == 6)
        #expect(MeterState.masterRightIndex == 7)
    }

    @Test("writePeak + readPeak roundtrip")
    func roundtrip() {
        let state = MeterState()
        state.writePeak(index: 0, value: 0.5)
        state.writePeak(index: 7, value: 0.25)
        #expect(state.readPeak(index: 0) == 0.5)
        #expect(state.readPeak(index: 7) == 0.25)
    }

    @Test("resetAll zeroes every slot")
    func resetAll() {
        let state = MeterState()
        for i in 0..<state.count {
            state.writePeak(index: i, value: Float(i + 1))
        }
        state.resetAll()
        for i in 0..<state.count {
            #expect(state.readPeak(index: i) == 0)
        }
    }

    @Test("Initial values are zero")
    func initialZero() {
        let state = MeterState()
        for i in 0..<state.count {
            #expect(state.readPeak(index: i) == 0)
        }
    }
}
```

- [ ] **Step 2: Run to confirm the tests fail to compile**

Run: `swift test --filter MeterStateTests 2>&1 | tail -10`
Expected: compile errors -- `MeterState` is undefined.

- [ ] **Step 3: Create `MeterState.swift`**

Create `Sources/GroovyBox/Sequencer/MeterState.swift`:

```swift
import Foundation

/// Lock-free per-track peak level storage.
///
/// Layout: [kick, snare, hihat, openhat, clap, bass, masterL, masterR].
/// Writes happen from the audio thread; reads happen from the main thread.
/// Aligned-`Float` stores on ARM64 / x86_64 are naturally atomic, so
/// `writePeak` is lock-free and allocation-free -- safe for the render
/// callback per `CLAUDE.md`'s audio-thread discipline.
final class MeterState: @unchecked Sendable {
    static let kickIndex = 0
    static let snareIndex = 1
    static let hihatIndex = 2
    static let openhatIndex = 3
    static let clapIndex = 4
    static let bassIndex = 5
    static let masterLeftIndex = 6
    static let masterRightIndex = 7

    let count: Int = 8

    private let storage: UnsafeMutablePointer<Float>

    init() {
        storage = UnsafeMutablePointer<Float>.allocate(capacity: 8)
        storage.initialize(repeating: 0, count: 8)
    }

    deinit {
        storage.deinitialize(count: count)
        storage.deallocate()
    }

    /// Audio-thread write. Single aligned `Float` store -- atomic, no alloc.
    @inline(__always)
    func writePeak(index: Int, value: Float) {
        storage[index] = value
    }

    /// Main-thread read. May briefly see a stale value; acceptable for meters.
    @inline(__always)
    func readPeak(index: Int) -> Float {
        storage[index]
    }

    /// Zero every slot. Called on playback stop so meters drop to silence
    /// within one UI tick rather than decaying over seconds.
    func resetAll() {
        for i in 0..<count {
            storage[i] = 0
        }
    }
}
```

- [ ] **Step 4: Run tests and confirm they pass**

Run: `swift test --filter MeterStateTests 2>&1 | tail -10`
Expected: 6 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/MeterState.swift Tests/GroovyBoxTests/MeterStateTests.swift
git commit -m "feat: add MeterState lock-free per-track peak storage

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 2: `MixerViewState` -- polling + decay + peak-hold (TDD)

**Files:**
- Create: `Tests/GroovyBoxTests/MixerViewStateTests.swift`
- Create: `Sources/GroovyBox/Sequencer/MixerViewState.swift`

- [ ] **Step 1: Write failing tests**

Create `Tests/GroovyBoxTests/MixerViewStateTests.swift`:

```swift
import Testing
import Foundation
@testable import GroovyBox

@Suite("MixerViewState Tests")
struct MixerViewStateTests {

    @Test("linearToDb maps 1.0 to 0 dB")
    func linearToDbUnity() {
        #expect(abs(MixerViewState.linearToDb(1.0)) < 0.001)
    }

    @Test("linearToDb maps 0.5 to approximately -6.02 dB")
    func linearToDbHalf() {
        let db = MixerViewState.linearToDb(0.5)
        #expect(abs(db - (-6.0206)) < 0.01)
    }

    @Test("linearToDb maps 2.0 to approximately +6.02 dB")
    func linearToDbTwo() {
        let db = MixerViewState.linearToDb(2.0)
        #expect(abs(db - 6.0206) < 0.01)
    }

    @Test("linearToDb maps 0.0 to -infinity (clamped by caller)")
    func linearToDbZero() {
        let db = MixerViewState.linearToDb(0.0)
        #expect(db == -.infinity || db < -120)
    }

    @Test("Initial state has all meters at -60 dB")
    func initialState() {
        let meter = MeterState()
        let vs = MixerViewState(meterState: meter)
        for m in vs.trackMeters {
            #expect(m.currentDb == -60)
            #expect(m.peakHoldDb == -60)
        }
        #expect(vs.masterLeft.currentDb == -60)
        #expect(vs.masterRight.currentDb == -60)
    }

    @Test("A single tick with a peak writes through to currentDb")
    func tickCapturesPeak() {
        let meter = MeterState()
        meter.writePeak(index: MeterState.kickIndex, value: 1.0) // 0 dB
        let vs = MixerViewState(meterState: meter)
        vs.tickForTesting(dt: 1.0 / 30.0)
        #expect(abs(vs.trackMeters[0].currentDb) < 0.1)
        #expect(abs(vs.trackMeters[0].peakHoldDb) < 0.1)
    }

    @Test("Peak-hold stays at captured level for the configured duration")
    func peakHoldPersists() {
        let meter = MeterState()
        UserDefaults.standard.set(1.0, forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        defer { UserDefaults.standard.removeObject(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds") }
        let vs = MixerViewState(meterState: meter)
        meter.writePeak(index: MeterState.kickIndex, value: 1.0)
        vs.tickForTesting(dt: 1.0 / 30.0)
        meter.writePeak(index: MeterState.kickIndex, value: 0.0)
        // 20 ticks = ~0.67s -- still within 1s hold
        for _ in 0..<20 {
            vs.tickForTesting(dt: 1.0 / 30.0)
        }
        #expect(abs(vs.trackMeters[0].peakHoldDb) < 0.2)
    }

    @Test("Peak-hold releases after the configured duration")
    func peakHoldReleases() {
        let meter = MeterState()
        UserDefaults.standard.set(0.1, forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        defer { UserDefaults.standard.removeObject(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds") }
        let vs = MixerViewState(meterState: meter)
        meter.writePeak(index: MeterState.kickIndex, value: 1.0)
        vs.tickForTesting(dt: 1.0 / 30.0)
        meter.writePeak(index: MeterState.kickIndex, value: 0.0)
        // 10 ticks x 1/30s = 0.33s -- well past 0.1s hold
        for _ in 0..<10 {
            vs.tickForTesting(dt: 1.0 / 30.0)
        }
        #expect(vs.trackMeters[0].peakHoldDb < -1.0)
    }

    @Test("Current level decays towards silence at release rate")
    func currentDecays() {
        let meter = MeterState()
        let vs = MixerViewState(meterState: meter)
        meter.writePeak(index: MeterState.kickIndex, value: 1.0)
        vs.tickForTesting(dt: 1.0 / 30.0)
        meter.writePeak(index: MeterState.kickIndex, value: 0.0)
        // One full second of silence -> 30 ticks -> ~30 dB drop at 30 dB/s
        for _ in 0..<30 {
            vs.tickForTesting(dt: 1.0 / 30.0)
        }
        let db = vs.trackMeters[0].currentDb
        #expect(db < -20 && db > -40)
    }

    @Test("Default peak-hold duration is 2.0 seconds when no preference set")
    func defaultHoldDuration() {
        UserDefaults.standard.removeObject(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        let vs = MixerViewState(meterState: MeterState())
        #expect(vs.peakHoldDurationForTesting == 2.0)
    }
}
```

- [ ] **Step 2: Run to confirm the tests fail**

Run: `swift test --filter MixerViewStateTests 2>&1 | tail -10`
Expected: compile errors -- `MixerViewState` undefined.

- [ ] **Step 3: Create `MixerViewState.swift`**

Create `Sources/GroovyBox/Sequencer/MixerViewState.swift`:

```swift
import Foundation
import SwiftUI

/// UI-side smoothed meter state. Polls `MeterState` at 30 Hz and applies
/// exponential decay plus configurable peak-hold. Observed by `MixerWindow`.
@Observable
final class MixerViewState: @unchecked Sendable {
    struct MeterValues: Equatable {
        var currentDb: Float = -60
        var peakHoldDb: Float = -60
        var peakHoldTimeRemaining: Float = 0
    }

    var trackMeters: [MeterValues] = Array(repeating: .init(), count: 6)
    var masterLeft: MeterValues = .init()
    var masterRight: MeterValues = .init()

    private let meterState: MeterState
    private var pollTimer: Timer?

    /// Fall rate when current/held peak is releasing, in dB per second.
    private let releaseRateDbPerSec: Float = 30.0

    /// Floor of the meter display. Values below this clamp to -60.
    static let floorDb: Float = -60

    init(meterState: MeterState) {
        self.meterState = meterState
    }

    deinit {
        pollTimer?.invalidate()
    }

    func start() {
        guard pollTimer == nil else { return }
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            self?.tick(dt: 1.0 / 30.0)
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    private func tick(dt: Float) {
        for t in 0..<6 {
            let linear = meterState.readPeak(index: t)
            update(&trackMeters[t], newLinear: linear, dt: dt)
        }
        let lL = meterState.readPeak(index: MeterState.masterLeftIndex)
        let lR = meterState.readPeak(index: MeterState.masterRightIndex)
        update(&masterLeft, newLinear: lL, dt: dt)
        update(&masterRight, newLinear: lR, dt: dt)
    }

    /// Test-only entry point into the per-frame update logic.
    func tickForTesting(dt: Float) {
        tick(dt: dt)
    }

    private func update(_ values: inout MeterValues, newLinear: Float, dt: Float) {
        let newDb = max(Self.floorDb, Self.linearToDb(newLinear))

        // Current level: instant rise, decay at release rate.
        if newDb > values.currentDb {
            values.currentDb = newDb
        } else {
            values.currentDb = max(Self.floorDb, values.currentDb - releaseRateDbPerSec * dt)
        }

        // Peak-hold: reset on exceed, else countdown, else decay.
        if newDb >= values.peakHoldDb {
            values.peakHoldDb = newDb
            values.peakHoldTimeRemaining = peakHoldDuration
        } else if values.peakHoldTimeRemaining > 0 {
            values.peakHoldTimeRemaining -= dt
        } else {
            values.peakHoldDb = max(Self.floorDb, values.peakHoldDb - releaseRateDbPerSec * dt)
        }
    }

    // MARK: - Preferences

    /// Read via `UserDefaults.standard` rather than `@AppStorage` so tests can
    /// inject values without SwiftUI views. The Preferences window sub-project
    /// will write to this same key via `@AppStorage`.
    var peakHoldDuration: Float {
        let persisted = UserDefaults.standard.double(forKey: "com.tonefreak.groovybox.preferences.peakHoldSeconds")
        return persisted > 0 ? Float(persisted) : 2.0
    }

    /// Test-only exposure of the computed preference.
    var peakHoldDurationForTesting: Float { peakHoldDuration }

    // MARK: - dB conversion

    /// Convert linear peak amplitude (>= 0) to dB. `0` returns `-infinity`.
    static func linearToDb(_ linear: Float) -> Float {
        guard linear > 0 else { return -.infinity }
        return 20 * log10f(linear)
    }
}
```

- [ ] **Step 4: Run tests**

Run: `swift test --filter MixerViewStateTests 2>&1 | tail -15`
Expected: 9 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/MixerViewState.swift Tests/GroovyBoxTests/MixerViewStateTests.swift
git commit -m "feat: add MixerViewState with decay and peak-hold

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 3: Wire `MeterState` + `MixerViewState` into `SequencerEngine`

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

- [ ] **Step 1: Add `MeterState` and `MixerViewState` as stored properties**

Open `Sources/GroovyBox/Sequencer/SequencerEngine.swift`. Find the stored properties section (around line 20, after the `trackBufL`/`trackBufR` declarations). After the master buffer declarations at lines 27-28 (`masterL` / `masterR`), add:

```swift
    // Lock-free per-track peak levels published from the audio callback.
    let meterState = MeterState()

    // UI-side smoothed meter values; observed by MixerWindow.
    lazy var mixerViewState = MixerViewState(meterState: meterState)
```

- [ ] **Step 2: Reset meters on playback stop**

Find the `stop()` method (around line 174). Its current body:

```swift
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
```

Replace with:

```swift
    func stop() {
        isPlaying = false
        audioEngine.stop()
        if let node = sourceNode {
            audioEngine.disconnectNodeOutput(node)
            audioEngine.detach(node)
        }
        sourceNode = nil
        currentStep = -1
        meterState.resetAll()
    }
```

- [ ] **Step 3: Verify clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build. Nothing yet consumes `meterState` or `mixerViewState` from views, but the engine compiles.

- [ ] **Step 4: Verify tests still pass**

Run: `swift test --filter 'MeterStateTests|MixerViewStateTests' 2>&1 | tail -10`
Expected: 15 tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "feat: own MeterState + MixerViewState on SequencerEngine

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 4: Publish per-track + master peaks from the audio callback

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerCallback.swift`
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

The `sequencerRender` free function takes all of its state as inout parameters. To write to `MeterState` from inside the callback, add it as a new parameter.

- [ ] **Step 1: Add `meterState` parameter to `sequencerRender`**

Open `Sources/GroovyBox/Sequencer/SequencerCallback.swift`. Find the `sequencerRender` function signature (line 129). Append a final parameter:

```swift
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    pattern: inout SequencerPattern,
    pendingPattern: SequencerPattern,
    needsSwap: inout Bool,
    voicePool: inout VoicePool,
    sampleCache: SampleCache,
    currentStep: inout Int,
    trackFX: inout [FXState],
    trackDelays: inout [DelayProcessor],
    trackReverbs: inout [ReverbProcessor],
    masterFX: inout FXState,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    tempBuf: inout [Float],
    panBufL: inout [Float],
    panBufR: inout [Float],
    masterL: inout [Float],
    masterR: inout [Float],
    fadeRamp: [Float],
    meterState: MeterState
) {
```

- [ ] **Step 2: Write per-track peaks after per-track FX, before master sum**

Inside `sequencerRender`, find the per-track FX loop (around line 256). The loop body ends with the `vDSP_vadd` that sums into `masterL` / `masterR`. After the per-track sum but BEFORE the loop's closing brace, add peak writes:

```swift
    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        FXProcessor.process(left: &trackBufL[t], right: &trackBufR[t],
                            count: frameCount, state: &trackFX[t],
                            stepSamples: position.stepSamples)

        if t < trackDelays.count {
            trackDelays[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                   frameCount: frameCount, sampleRate: Const.sampleRate)
        }

        if t < trackReverbs.count {
            trackReverbs[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                    frameCount: frameCount, sampleRate: Const.sampleRate)
        }

        // Per-track peak (post-FX, post-delay, post-reverb). Mono-max of L/R.
        var lPeak: Float = 0
        var rPeak: Float = 0
        trackBufL[t].withUnsafeBufferPointer { buf in
            vDSP_maxmgv(buf.baseAddress!, 1, &lPeak, vDSP_Length(frameCount))
        }
        trackBufR[t].withUnsafeBufferPointer { buf in
            vDSP_maxmgv(buf.baseAddress!, 1, &rPeak, vDSP_Length(frameCount))
        }
        meterState.writePeak(index: t, value: max(lPeak, rPeak))

        trackBufL[t].withUnsafeBufferPointer { src in
            masterL.withUnsafeMutableBufferPointer { dst in
                vDSP_vadd(src.baseAddress!, 1, dst.baseAddress!, 1,
                          dst.baseAddress!, 1, vDSP_Length(frameCount))
            }
        }
        trackBufR[t].withUnsafeBufferPointer { src in
            masterR.withUnsafeMutableBufferPointer { dst in
                vDSP_vadd(src.baseAddress!, 1, dst.baseAddress!, 1,
                          dst.baseAddress!, 1, vDSP_Length(frameCount))
            }
        }
    }
```

`vDSP_maxmgv` stores the absolute-value maximum of the input into the passed-by-pointer scalar. The two `var lPeak: Float = 0` / `var rPeak: Float = 0` are stack locals; no heap allocation.

- [ ] **Step 3: Write master stereo peaks after the master bus chain**

After the `masterBusChain.process(...)` call (around line 289) and before the output `memcpy`s, insert:

```swift
    masterBusChain.process(left: &masterL, right: &masterR,
                           frameCount: frameCount, sampleRate: Const.sampleRate)

    // Master stereo peak (post-bus-chain).
    var masterLeftPeak: Float = 0
    var masterRightPeak: Float = 0
    masterL.withUnsafeBufferPointer { buf in
        vDSP_maxmgv(buf.baseAddress!, 1, &masterLeftPeak, vDSP_Length(frameCount))
    }
    masterR.withUnsafeBufferPointer { buf in
        vDSP_maxmgv(buf.baseAddress!, 1, &masterRightPeak, vDSP_Length(frameCount))
    }
    meterState.writePeak(index: MeterState.masterLeftIndex, value: masterLeftPeak)
    meterState.writePeak(index: MeterState.masterRightIndex, value: masterRightPeak)

    // Copy to output
    _ = masterL.withUnsafeBufferPointer { src in
        memcpy(leftPtr, src.baseAddress!, frameCount * MemoryLayout<Float>.size)
    }
    _ = masterR.withUnsafeBufferPointer { src in
        memcpy(rightPtr, src.baseAddress!, frameCount * MemoryLayout<Float>.size)
    }
}
```

- [ ] **Step 4: Update `SequencerEngine.start()` to pass `meterState`**

Open `Sources/GroovyBox/Sequencer/SequencerEngine.swift`. Find the `sourceNode = AVAudioSourceNode(...)` block (around line 115). Inside the closure body, locate the `sequencerRender(...)` call (line 125). Extend the argument list with `meterState: self.meterState`:

```swift
            sequencerRender(
                buffer: bufferList,
                frameCount: Int(frameCount),
                position: &self.position,
                pattern: &self.activePattern,
                pendingPattern: pendingSnapshot,
                needsSwap: &swap,
                voicePool: &self.voicePool,
                sampleCache: cache,
                currentStep: &step,
                trackFX: &self.trackFX,
                trackDelays: &self.trackDelays,
                trackReverbs: &self.trackReverbs,
                masterFX: &self.masterFX,
                masterBusChain: self.masterBusChain,
                trackBufL: &self.trackBufL,
                trackBufR: &self.trackBufR,
                tempBuf: &self.tempBuf,
                panBufL: &self.panBufL,
                panBufR: &self.panBufR,
                masterL: &self.masterL,
                masterR: &self.masterR,
                fadeRamp: self.fadeRamp,
                meterState: self.meterState
            )
```

- [ ] **Step 5: Verify clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 6: Verify tests**

Run: `swift test --filter 'MeterStateTests|MixerViewStateTests|SequencerEngineTests|PipelineTests' 2>&1 | tail -15`
Expected: all pass. `PipelineTests` exercise `sequencerRender` -- they need to be updated to pass a `meterState`, or they'll fail to compile.

- [ ] **Step 7: If `PipelineTests` fail to compile, fix their `sequencerRender` calls**

`Tests/GroovyBoxTests/PipelineTests.swift` calls `sequencerRender` directly. Open it and for each call site add `meterState: MeterState()` as a trailing argument. (Create a fresh `MeterState()` per call; tests don't need to inspect the values.)

Example adjustment in PipelineTests.swift:

```swift
let meterState = MeterState()
sequencerRender(
    // ... existing args ...,
    fadeRamp: fadeRamp,
    meterState: meterState
)
```

Re-run: `swift test 2>&1 | tail -10` and confirm all suites pass (except the pre-existing Clap flake).

- [ ] **Step 8: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerCallback.swift Sources/GroovyBox/Sequencer/SequencerEngine.swift Tests/GroovyBoxTests/PipelineTests.swift
git commit -m "feat: publish per-track and master peaks from audio callback

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 5: `VerticalFader` view

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/VerticalFader.swift`

- [ ] **Step 1: Create the file with the fader implementation**

Create `Sources/GroovyBox/Views/Mixer/VerticalFader.swift`:

```swift
import SwiftUI

/// Custom vertical fader. Stock SwiftUI `Slider` is horizontal only, and
/// `.rotationEffect` wrecks hit-testing + VoiceOver. A drag-based custom
/// control is cleaner and gives us full control over the handle look.
///
/// `value` is linear gain (caller chooses range, typically 0.0 ... 1.5 for
/// tracks, 0.0 ... 1.0 for master). The fader is linear in gain; a dB scale
/// is implied via tick marks at 0 dB / -6 dB / -12 dB.
struct VerticalFader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    /// Gain value that represents unity (0 dB). Used for the double-click reset
    /// and the tick position.
    let unityGain: Float
    let accessibilityLabel: String

    @State private var dragStart: Float?

    init(
        value: Binding<Float>,
        range: ClosedRange<Float>,
        unityGain: Float = 1.0,
        accessibilityLabel: String
    ) {
        self._value = value
        self.range = range
        self.unityGain = unityGain
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        GeometryReader { geom in
            ZStack(alignment: .bottom) {
                // Background track
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 6)
                    .frame(maxHeight: .infinity)
                    .frame(maxWidth: .infinity)

                // Filled track (current level)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.secondary.opacity(0.25))
                    .frame(width: 6, height: filledHeight(in: geom.size.height))
                    .frame(maxWidth: .infinity, alignment: .center)

                // Unity tick (0 dB) and -6 dB / -12 dB ticks
                ForEach(tickGains, id: \.self) { gain in
                    Rectangle()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: 14, height: 1)
                        .offset(y: -gainToY(gain, height: geom.size.height))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }

                // Handle
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.primary.opacity(0.9))
                    .frame(width: 20, height: 8)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .offset(y: -gainToY(value, height: geom.size.height))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { drag in
                        if dragStart == nil { dragStart = value }
                        let y = min(max(0, drag.location.y), geom.size.height)
                        let fraction = 1.0 - (y / geom.size.height)
                        let raw = range.lowerBound + Float(fraction) * (range.upperBound - range.lowerBound)
                        value = min(range.upperBound, max(range.lowerBound, raw))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onTapGesture(count: 2) {
                value = unityGain
            }
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(dbLabel)
            .accessibilityAdjustableAction { direction in
                let step: Float = 0.02 // ~0.5 dB near unity
                switch direction {
                case .increment:
                    value = min(range.upperBound, value + step)
                case .decrement:
                    value = max(range.lowerBound, value - step)
                default: break
                }
            }
        }
        .frame(width: 24)
    }

    // MARK: - Geometry helpers

    private func gainToY(_ gain: Float, height: CGFloat) -> CGFloat {
        let fraction = (gain - range.lowerBound) / (range.upperBound - range.lowerBound)
        return CGFloat(fraction) * height
    }

    private func filledHeight(in height: CGFloat) -> CGFloat {
        gainToY(value, height: height)
    }

    private var tickGains: [Float] {
        // Unity + half + quarter of unity, clamped to range.
        [unityGain, unityGain * 0.5, unityGain * 0.25].filter { $0 >= range.lowerBound && $0 <= range.upperBound }
    }

    private var dbLabel: String {
        let db = 20 * log10f(max(0.0001, value))
        return String(format: "%+.1f dB", db)
    }
}
```

- [ ] **Step 2: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build. `VerticalFader` is defined but not yet used by any other view.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Mixer/VerticalFader.swift
git commit -m "feat: add VerticalFader custom control

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 6: `MeterView`

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/MeterView.swift`

- [ ] **Step 1: Create the file**

Create `Sources/GroovyBox/Views/Mixer/MeterView.swift`:

```swift
import SwiftUI

/// Peak meter bar. Mono variant renders one 6 pt bar; stereo renders two
/// 3 pt bars with a 2 pt gap. Values are dB (-60 floor, 0 ceiling). A
/// peak-hold line sits at the held peak.
struct MeterView: View {
    enum Style {
        case mono(currentDb: Float, peakHoldDb: Float)
        case stereo(leftCurrentDb: Float, leftPeakHoldDb: Float,
                    rightCurrentDb: Float, rightPeakHoldDb: Float)
    }

    let style: Style

    var body: some View {
        switch style {
        case .mono(let current, let hold):
            bar(currentDb: current, peakHoldDb: hold, width: 6)
        case .stereo(let lCur, let lHold, let rCur, let rHold):
            HStack(spacing: 2) {
                bar(currentDb: lCur, peakHoldDb: lHold, width: 3)
                bar(currentDb: rCur, peakHoldDb: rHold, width: 3)
            }
        }
    }

    @ViewBuilder
    private func bar(currentDb: Float, peakHoldDb: Float, width: CGFloat) -> some View {
        GeometryReader { geom in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.08))

                // Current level fill
                if currentDb > Self.floor {
                    LinearGradient(
                        colors: [Color.green, Color.green, Color.yellow, Color.red],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                    .mask(
                        Rectangle()
                            .frame(height: heightForDb(currentDb, totalHeight: geom.size.height))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 1.5))
                }

                // Peak-hold marker
                if peakHoldDb > Self.floor && peakHoldDb > currentDb + 0.5 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.7))
                        .frame(height: 1)
                        .offset(y: -heightForDb(peakHoldDb, totalHeight: geom.size.height) + 0.5)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .frame(width: width)
    }

    private func heightForDb(_ db: Float, totalHeight: CGFloat) -> CGFloat {
        let clamped = max(Self.floor, min(0, db))
        let fraction = (clamped - Self.floor) / (0 - Self.floor)
        return CGFloat(fraction) * totalHeight
    }

    private static let floor: Float = -60
}
```

- [ ] **Step 2: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Mixer/MeterView.swift
git commit -m "feat: add MeterView peak bar with mono/stereo variants

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 7: `PanSpreadIndicator`

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/PanSpreadIndicator.swift`

- [ ] **Step 1: Create the file**

Create `Sources/GroovyBox/Views/Mixer/PanSpreadIndicator.swift`:

```swift
import SwiftUI

/// Horizontal bar with two dots at ±spread. Draggable outward to increase
/// spread, inward to decrease. Used on multi-stem (Phase / Polyrhythm) track
/// strips. Bound to `patternView.panSpread(for:)` via a `Binding<Float>`.
struct PanSpreadIndicator: View {
    @Binding var spread: Float
    let trackColor: Color
    let trackName: String

    var body: some View {
        GeometryReader { geom in
            ZStack {
                // Centerline
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity)

                // Left dot
                Circle()
                    .fill(trackColor.opacity(0.7))
                    .frame(width: 6, height: 6)
                    .offset(x: -dotOffset(in: geom.size.width))

                // Right dot
                Circle()
                    .fill(trackColor.opacity(0.7))
                    .frame(width: 6, height: 6)
                    .offset(x: dotOffset(in: geom.size.width))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { drag in
                        let center = geom.size.width / 2
                        let distanceFromCenter = abs(drag.location.x - center)
                        let fraction = min(1.0, distanceFromCenter / (center * 0.9))
                        spread = Float(fraction)
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("\(trackName) stem pan spread")
            .accessibilityValue(String(format: "spread %.0f%%", spread * 100))
            .accessibilityAdjustableAction { direction in
                let step: Float = 0.05
                switch direction {
                case .increment:
                    spread = min(1, spread + step)
                case .decrement:
                    spread = max(0, spread - step)
                default: break
                }
            }
        }
        .frame(height: 16)
    }

    private func dotOffset(in width: CGFloat) -> CGFloat {
        let maxOffset = width * 0.45
        return CGFloat(spread) * maxOffset
    }
}
```

- [ ] **Step 2: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Mixer/PanSpreadIndicator.swift
git commit -m "feat: add PanSpreadIndicator for multi-stem tracks

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 8: `ChannelStrip`

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift`

- [ ] **Step 1: Create the file**

Create `Sources/GroovyBox/Views/Mixer/ChannelStrip.swift`:

```swift
import SwiftUI

/// Per-track mixer channel strip. Name + optional pan-spread indicator +
/// vertical fader + mono peak meter + numeric dB readout.
struct ChannelStrip: View {
    @Bindable var patternView: PatternView
    let trackId: String
    let meterValues: MixerViewState.MeterValues

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            // Name
            Text(Const.trackLabels[trackId] ?? trackId.uppercased())
                .font(GroovyTheme.mono(11, weight: .bold))
                .foregroundStyle(theme.trackColor(trackId))
                .lineLimit(1)

            // Pan spread (multi-stem only) or empty slot
            Group {
                if isMultiStem {
                    PanSpreadIndicator(
                        spread: Binding(
                            get: { patternView.panSpread(for: trackId) },
                            set: { patternView.setPanSpread(track: trackId, spread: $0) }
                        ),
                        trackColor: theme.trackColor(trackId),
                        trackName: Const.trackLabels[trackId] ?? trackId
                    )
                    .frame(width: 48)
                } else {
                    Color.clear
                }
            }
            .frame(height: 16)

            // Fader + meter
            HStack(spacing: 4) {
                VerticalFader(
                    value: Binding(
                        get: { patternView.gain(for: trackId) },
                        set: { patternView.setGain(track: trackId, gain: $0) }
                    ),
                    range: 0...1.5,
                    unityGain: 1.0,
                    accessibilityLabel: "\(Const.trackLabels[trackId] ?? trackId) fader"
                )
                MeterView(style: .mono(
                    currentDb: meterValues.currentDb,
                    peakHoldDb: meterValues.peakHoldDb
                ))
                .frame(width: 6)
            }
            .frame(maxHeight: .infinity)

            // dB readout
            Text(dbLabel)
                .font(GroovyTheme.mono(10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(width: 64)
        .padding(.vertical, 12)
    }

    private var isMultiStem: Bool {
        let mode = patternView.rhythmMode(for: trackId)
        switch mode {
        case .phase, .polyrhythm: return true
        default: return false
        }
    }

    private var dbLabel: String {
        let gain = patternView.gain(for: trackId)
        guard gain > 0 else { return "-inf dB" }
        let db = 20 * log10f(gain)
        return String(format: "%+.1f dB", db)
    }
}
```

- [ ] **Step 2: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Mixer/ChannelStrip.swift
git commit -m "feat: add ChannelStrip composition (name + pan + fader + meter)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 9: `MasterStrip`

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/MasterStrip.swift`

- [ ] **Step 1: Create the file**

Create `Sources/GroovyBox/Views/Mixer/MasterStrip.swift`:

```swift
import SwiftUI

/// Master channel strip. Fixed "MASTER" label + empty pan slot +
/// vertical fader bound to the engine's masterVolume + stereo meter +
/// dB readout.
struct MasterStrip: View {
    @Binding var masterVolume: Float
    let leftMeter: MixerViewState.MeterValues
    let rightMeter: MixerViewState.MeterValues

    var body: some View {
        VStack(spacing: 8) {
            Text("MASTER")
                .font(GroovyTheme.mono(11, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            // Empty pan slot to align fader tops with the track strips.
            Color.clear.frame(height: 16)

            HStack(spacing: 4) {
                VerticalFader(
                    value: $masterVolume,
                    range: 0...1,
                    unityGain: 0.8,
                    accessibilityLabel: "Master fader"
                )
                MeterView(style: .stereo(
                    leftCurrentDb: leftMeter.currentDb,
                    leftPeakHoldDb: leftMeter.peakHoldDb,
                    rightCurrentDb: rightMeter.currentDb,
                    rightPeakHoldDb: rightMeter.peakHoldDb
                ))
                .frame(width: 8)
            }
            .frame(maxHeight: .infinity)

            Text(dbLabel)
                .font(GroovyTheme.mono(10))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(width: 64)
        .padding(.vertical, 12)
    }

    private var dbLabel: String {
        guard masterVolume > 0 else { return "-inf dB" }
        let db = 20 * log10f(masterVolume)
        return String(format: "%+.1f dB", db)
    }
}
```

- [ ] **Step 2: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Mixer/MasterStrip.swift
git commit -m "feat: add MasterStrip with stereo meter

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 10: `MixerWindow`

**Files:**
- Create: `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`

- [ ] **Step 1: Create the file**

Create `Sources/GroovyBox/Views/Mixer/MixerWindow.swift`:

```swift
import SwiftUI

/// Contents of the standalone Mixer window scene. Hosts 6 ChannelStrips +
/// a MasterStrip. Starts/stops the 30 Hz polling on appear/disappear so
/// the Timer doesn't run when the window is hidden.
struct MixerWindow: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Const.tracks.indices, id: \.self) { idx in
                ChannelStrip(
                    patternView: engine.patternView,
                    trackId: Const.tracks[idx],
                    meterValues: engine.mixerViewState.trackMeters[idx]
                )
            }

            Divider()
                .padding(.horizontal, 8)
                .padding(.vertical, 20)

            MasterStrip(
                masterVolume: Binding(
                    get: { engine.masterVolume },
                    set: { engine.masterVolume = $0 }
                ),
                leftMeter: engine.mixerViewState.masterLeft,
                rightMeter: engine.mixerViewState.masterRight
            )
        }
        .padding(16)
        .frame(minHeight: 320)
        .background(.regularMaterial)
        .onAppear { engine.mixerViewState.start() }
        .onDisappear { engine.mixerViewState.stop() }
    }
}
```

- [ ] **Step 2: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build. The window is defined but not yet reachable from the app.

- [ ] **Step 3: Commit**

```bash
git add Sources/GroovyBox/Views/Mixer/MixerWindow.swift
git commit -m "feat: add MixerWindow composition

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 11: Window scene + TransportBar MIXER button

**Files:**
- Modify: `Sources/GroovyBox/GroovyBoxApp.swift`
- Modify: `Sources/GroovyBox/Views/TransportBar.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

- [ ] **Step 1: Share the engine instance with the new window scene**

The existing app creates `SequencerEngine` inside `ContentView` as `@State`, which is private to `ContentView`. The mixer window scene needs the same engine. Lift the engine to the App level.

Open `Sources/GroovyBox/GroovyBoxApp.swift`. Its current `body`:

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
```

Replace with:

```swift
    @State private var engine = SequencerEngine()

    var body: some Scene {
        WindowGroup {
            ContentView(engine: engine)
                .frame(minWidth: 1080, minHeight: 760)
                .environment(\.theme, selectedVariant.makeTheme())
        }
        .defaultSize(width: 1300, height: 880)
        .commands {
            ThemeMenuCommands(themeRawValue: $themeRawValue)
        }

        Window("Mixer", id: "mixer") {
            MixerWindow(engine: engine)
                .environment(\.theme, selectedVariant.makeTheme())
                .frame(minWidth: 520, minHeight: 380)
        }
        .defaultSize(width: 560, height: 420)
        .keyboardShortcut("m", modifiers: [.command, .shift])
    }
```

- [ ] **Step 2: Accept the engine as a param on `ContentView`**

Open `Sources/GroovyBox/ContentView.swift`. Find the line:

```swift
    @State private var engine = SequencerEngine()
```

Replace with:

```swift
    @Bindable var engine: SequencerEngine
```

No init customization needed -- SwiftUI synthesizes the memberwise init.

- [ ] **Step 3: Add a MIXER button to TransportBar**

Open `Sources/GroovyBox/Views/TransportBar.swift`. After the EXPORT button's `Button { ... }.keyboardShortcut("e", modifiers: .command)` and before the Groove selector Menu, insert:

```swift
                Button {
                    openWindow(id: "mixer")
                } label: {
                    Text("MIXER")
                        .font(GroovyTheme.mono(12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(.regularMaterial)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open mixer")
```

At the top of `TransportBar`, alongside the other `@Environment` declarations, add:

```swift
    @Environment(\.openWindow) private var openWindow
```

- [ ] **Step 4: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build.

- [ ] **Step 5: Manual smoke**

Run `swift run`. Confirm:
1. App launches.
2. Transport bar now shows a MIXER button next to EXPORT.
3. Click MIXER -> a new macOS window titled "Mixer" opens.
4. Window menu shows "Mixer" with "Shift + Cmd + M" label.
5. `Cmd+Shift+M` from anywhere opens the mixer window (or brings it to front).
6. Mixer shows 6 channel strips + master. Levels move when playing back a pattern.
7. Close the window (red button). `Cmd+Shift+M` re-opens it.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/GroovyBoxApp.swift Sources/GroovyBox/ContentView.swift Sources/GroovyBox/Views/TransportBar.swift
git commit -m "feat: Mixer Window scene + TransportBar button (Cmd+Shift+M)

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 12: Remove MIX tab from EditorPanel; delete `MixerPanel`

**Files:**
- Modify: `Sources/GroovyBox/Views/EditorPanel.swift`
- Delete: `Sources/GroovyBox/Views/MixerPanel.swift`

- [ ] **Step 1: Remove the `.mix` case from the `EditorTab` enum**

Open `Sources/GroovyBox/Views/EditorPanel.swift`. Find the enum:

```swift
enum EditorTab: String, CaseIterable {
    case sound = "SOUND"
    case mix = "MIX"
    case fx = "FX"

    var color: Color {
        switch self {
        case .sound: return GroovyTheme.accent
        case .mix: return GroovyTheme.hihat
        case .fx: return GroovyTheme.clap
        }
    }
}
```

Replace with:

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

- [ ] **Step 2: Remove the `.mix` branch from the switch in `body`**

Find the `switch activeTab` block (around line 179):

```swift
                switch activeTab {
                case .sound:
                    SoundEditor(
                        patternView: patternView,
                        track: selectedTrack,
                        onParamsChanged: onParamsChanged,
                        onEngineChanged: onEngineChanged
                    )
                case .mix:
                    MixerPanel(patternView: patternView)
                case .fx:
                    FXPanel(
                        // ...
                    )
                }
```

Delete the `.mix` case (two lines). The switch becomes:

```swift
                switch activeTab {
                case .sound:
                    SoundEditor(
                        patternView: patternView,
                        track: selectedTrack,
                        onParamsChanged: onParamsChanged,
                        onEngineChanged: onEngineChanged
                    )
                case .fx:
                    FXPanel(
                        // ...
                    )
                }
```

- [ ] **Step 3: Delete `MixerPanel.swift`**

Run:

```bash
rm Sources/GroovyBox/Views/MixerPanel.swift
```

- [ ] **Step 4: Verify the build**

Run: `swift build 2>&1 | tail -10`
Expected: clean build. `MixerPanel` has no other callers.

- [ ] **Step 5: Manual smoke**

Run `swift run`. Open the editor panel (click a track name). Confirm:
1. Tab bar shows only `SOUND` and `FX` (no `MIX`).
2. Clicking `SOUND` shows SoundEditor.
3. Clicking `FX` shows FXPanel.
4. No crash or missing state.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Views/EditorPanel.swift Sources/GroovyBox/Views/MixerPanel.swift
git commit -m "refactor: remove MIX tab from editor panel, delete MixerPanel

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 13: Docs + TODO updates

**Files:**
- Modify: `docs/UI_GUIDELINES.md`
- Modify: `TODO.md`

- [ ] **Step 1: Add the mixer to `docs/UI_GUIDELINES.md`**

Open `docs/UI_GUIDELINES.md`. Find the section `## Section and panel layouts`. Its current body ends with `- Preferences window (standard sections).`. Append after that list, as a new prose paragraph (separated by a blank line):

```markdown
The **Mixer window** (`Sources/GroovyBox/Views/Mixer/MixerWindow.swift`) is the reference example of the v0.7 visual language: a standalone `Window` scene with `.regularMaterial` chrome, `@Environment(\.theme)` for accent / track colours, and semantic system colours (`Color.primary` / `Color.secondary`) for neutrals. Mixer meters deliberately use stock `Color.green` / `.yellow` / `.red` rather than theme tokens so "red means clip" regardless of theme variant. New panel designs should follow its pattern unless there's a concrete reason to diverge.
```

- [ ] **Step 2: Update `TODO.md`**

Open `TODO.md`. Find the line:

```
- [ ] Move MIX panel to transport bar -- mixer is a global control, not per-track editor content
```

Replace with:

```
- [x] Move MIX panel to transport bar -- mixer is a global control, not per-track editor content. Standalone Window (Cmd+Shift+M) with vertical faders, post-fader dB peak meters + peak-hold, stem-spread indicator on Phase / Polyrhythm tracks, master strip with stereo meter. Spec: `docs/plans/2026-04-21-mixer-window-design.md`.
```

Find the v0.8 section heading (`## v0.8 -- Polish + Features`). After the existing bullets under that heading, add a new bullet:

```markdown
- [ ] Per-track static pan for single-stem tracks -- new `pan: Float` per `TrackState` (range -1...1, default 0), wire through `SequencerCallback` (single-stem voice trigger currently hardcodes `pan: 0` at `SequencerCallback.swift:227`), expose as a pan knob above the fader in the mixer's `ChannelStrip`. Multi-stem tracks continue to use `panSpread`; the two are mutually exclusive per track.
```

Find the v0.7 "Preferences window" bullet's Accessibility sub-list. Add a new bullet:

```markdown
  - Mixer peak-hold duration -- seconds the peak-hold marker stays at the captured peak before releasing. Default 2.0, range 0.5...5.0. Key `com.tonefreak.groovybox.preferences.peakHoldSeconds`. Live-read by `MixerViewState`.
```

- [ ] **Step 3: Commit**

```bash
git add docs/UI_GUIDELINES.md TODO.md
git commit -m "docs: mixer window in UI guidelines, tick TODO, add v0.8 pan bullet

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>"
```

---

## Task 14: Final verification

- [ ] **Step 1: Full test suite**

Run: `swift test 2>&1 | tail -20`
Expected: `MeterStateTests` 6 pass, `MixerViewStateTests` 9 pass, all other suites pass (except the pre-existing `ClapEngineTests.testMoreBodyLayersProducesDensity` statistical flake).

- [ ] **Step 2: Clean build**

Run: `swift build 2>&1 | tail -10`
Expected: clean, no warnings referencing mixer code.

- [ ] **Step 3: End-to-end manual smoke test**

Run `swift run`. Walk through:

1. App launches.
2. Transport bar: MIXER button visible between EXPORT and the Groove menu.
3. Click MIXER -> new window opens. Window shows 6 strips (kick / snare / hihat / openhat / clap / bass) + divider + master.
4. Each track strip: track name in track colour, fader at unity, meter at silence.
5. Phase track (BASS defaults to Waveguide -- set it to Phase via AlgorithmPicker to test): now the BASS strip shows a pan-spread indicator with two dots. Drag outward -> dots separate. Close editor and confirm the `PhaseControls` slider moved in sync.
6. Press Space to play. Meters move for active tracks. Peak-hold line sits at the highest recent peak, drops after ~2s.
7. Adjust a fader by drag -> level changes. Numeric readout updates.
8. Double-click a fader -> resets to unity (0 dB).
9. Master strip: stereo meter (two bars). Shows non-zero output during playback.
10. Drag master fader; transport volume slider stays in sync (same `masterVolume`).
11. Press Space to stop. Meters drop to silence within one frame (`resetAll`).
12. Close Mixer window. Open editor panel. Tab bar shows SOUND / FX only (no MIX).
13. `Cmd+Shift+M` reopens the Mixer window.
14. `View > Theme > Catppuccin Mocha` -> track colours in the mixer update. Meter zones stay stock green/yellow/red.

- [ ] **Step 4: No commit for Task 14**

Verification only. If anything fails, file a separate `fix:` commit in its own task.

---

## Out of scope reminder

Per spec, NOT in this PR:

- True per-track pan for single-stem tracks (v0.8 bullet).
- Mute / Solo (separate v0.7 sub-project).
- Preferences window UI (this only adds the UserDefaults key).
- FX sends / aux returns.
- RMS or VU metering.
- Mixer preset save/load.
- Editor panel theme migration (legacy `GroovyTheme.base` chrome on SoundEditor / FXPanel stays for its own sub-project).
