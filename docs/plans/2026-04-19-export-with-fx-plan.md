# Export With FX Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix the dangling BYPASS FX toggle in the export dialog AND implement the missing "with FX" render path so audio export produces either full-chain output (default) or dry mix (bypass ON).

**Architecture:** Reuse the live FX processor instances by pausing the audio engine around offline render and resetting state before/after. Add a new `AudioExporter.renderWithFX` helper that mirrors live pass 3+4 (per-track FX + delay + reverb → sum → master FX + master bus chain). `SequencerEngine.offlineRenderWithFX` owns processor access and delegates DSP to the helper.

**Tech Stack:** Swift 6, AVFoundation, existing DSP processors unchanged.

**Spec:** `docs/plans/2026-04-19-export-with-fx-design.md`

---

## Pre-flight

Seven tasks on `main`. Each ends with a commit and green `swift test`. Manual audio check at the end.

---

### Task 1: Add `reset()` passthroughs on `DelayProcessor` and `ReverbProcessor`

**Files:**
- Modify: `Sources/GroovyBox/DSP/DelayEffect.swift`
- Modify: `Sources/GroovyBox/DSP/ReverbEffect.swift`

Both container classes wrap a private `effect: DelayEffect?` / `ReverbEffect?`. The inner effect protocols already require `reset()`; the containers just need to forward.

- [ ] **Step 1: Add `reset()` to `DelayProcessor`**

Open `Sources/GroovyBox/DSP/DelayEffect.swift`. Find the `DelayProcessor` class body. Inside, next to `updateType` and `process`, add:

```swift
    /// Clear all internal DSP state on the inner effect (delay lines,
    /// filter memory, LFO phase). Used before/after offline export.
    func reset() {
        effect?.reset()
    }
```

- [ ] **Step 2: Add `reset()` to `ReverbProcessor`**

Open `Sources/GroovyBox/DSP/ReverbEffect.swift`. Inside the `ReverbProcessor` class body, add the same method:

```swift
    /// Clear all internal DSP state on the inner effect (delay lines,
    /// reverb feedback buffers, envelope followers). Used before/after
    /// offline export.
    func reset() {
        effect?.reset()
    }
```

- [ ] **Step 3: Build and run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 260 tests pass. Purely additive methods.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/DSP/DelayEffect.swift Sources/GroovyBox/DSP/ReverbEffect.swift
git commit -m "$(cat <<'EOF'
refactor: add reset() passthrough on DelayProcessor/ReverbProcessor

Inner effect protocols already require reset(); expose it on the
container class so callers (offline export) can clear state
between runs.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 2: Add `AudioExporter.renderWithFX`

**Files:**
- Modify: `Sources/GroovyBox/Export/AudioExporter.swift`

Mirror `AudioExporter.render` but keep per-track buffers separate so each track's FX chain can run, then sum, then master. Use the exact same pass ordering as `SequencerCallback.swift:256-289`.

- [ ] **Step 1: Add the new static method**

In `Sources/GroovyBox/Export/AudioExporter.swift`, inside the `AudioExporter` enum (between the existing `render(...)` and `renderStems(...)` methods, or at the end of the enum), add:

```swift
    /// Render selected tracks through the full live FX chain. Caller
    /// provides the engine's existing processor instances; callers are
    /// responsible for pausing audio and resetting processor state
    /// before/after to avoid concurrency with the live render callback.
    /// Mirrors the pass 2-4 pipeline in SequencerCallback: per-track FX,
    /// per-track delay, per-track reverb, sum, master FX, master bus.
    static func renderWithFX(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int,
        trackFX: inout [FXState],
        trackDelays: [DelayProcessor],
        trackReverbs: [ReverbProcessor],
        masterFX: inout FXState,
        masterBusChain: MasterBusChain,
        sampleRate: Int
    ) -> StereoBuffer {
        let sr = sampleRate
        let samplesPerStep = Int(round(Double(sr) * 60.0 / pattern.bpm / 4.0))
        let totalSteps = steps * repetitions
        let totalSamples = samplesPerStep * totalSteps
        let stepSamples = samplesPerStep

        // Per-track buffers. Dictionary keyed by track index; acceptable
        // perf for offline export.
        var perTrackL: [Int: [Float]] = [:]
        var perTrackR: [Int: [Float]] = [:]
        for idx in trackIndices {
            perTrackL[idx] = [Float](repeating: 0, count: totalSamples)
            perTrackR[idx] = [Float](repeating: 0, count: totalSamples)
        }

        // Voice mixing: same logic as render() but writing to the
        // per-track buffer instead of a shared L/R.
        for rep in 0..<repetitions {
            let repOffset = rep * steps * samplesPerStep
            for step in 0..<steps {
                let stepOffset = repOffset + step * samplesPerStep
                let grooveIdx = step % pattern.grooveOffsets.count
                let grooveOffset = Int(pattern.grooveOffsets[grooveIdx] * Double(samplesPerStep))

                for trackIdx in trackIndices {
                    guard trackIdx < pattern.tracks.count else { continue }
                    let track = pattern.tracks[trackIdx]
                    if track.muted { continue }
                    let stepIdx = step % track.steps.count
                    if !track.steps[stepIdx] { continue }

                    let sampleRef: SampleRef?
                    if track.name == "bass" {
                        let noteIdx = step % pattern.bassNotes.count
                        let note = pattern.bassNotes[noteIdx]
                        sampleRef = sampleCache.bassHitSample(for: note)
                    } else {
                        sampleRef = sampleCache.hitSample(for: track.name)
                    }
                    guard let hitSample = sampleRef else { continue }

                    let velocity = track.velocities[stepIdx]
                    let gain = track.gain
                    let pan: Float
                    if let stemA = track.stemA, let stemB = track.stemB {
                        let aOn = stepIdx < stemA.count && stemA[stepIdx]
                        let bOn = stepIdx < stemB.count && stemB[stepIdx]
                        if aOn && bOn { pan = 0 }
                        else if aOn { pan = -track.panSpread }
                        else if bOn { pan = track.panSpread }
                        else { pan = 0 }
                    } else {
                        pan = 0
                    }
                    let leftGain = min(1.0, 1.0 - pan) * velocity * gain
                    let rightGain = min(1.0, 1.0 + pan) * velocity * gain

                    let writeStart = max(0, stepOffset + grooveOffset)
                    for s in 0..<hitSample.count {
                        let idx = writeStart + s
                        if idx >= totalSamples { break }
                        perTrackL[trackIdx]![idx] += hitSample.data[s] * leftGain
                        perTrackR[trackIdx]![idx] += hitSample.data[s] * rightGain
                    }
                }
            }
        }

        // Per-track FX chain + sum to master.
        var masterL = [Float](repeating: 0, count: totalSamples)
        var masterR = [Float](repeating: 0, count: totalSamples)

        for trackIdx in trackIndices {
            guard trackIdx < trackFX.count else { continue }
            var trackL = perTrackL[trackIdx]!
            var trackR = perTrackR[trackIdx]!

            FXProcessor.process(left: &trackL, right: &trackR,
                                count: totalSamples,
                                state: &trackFX[trackIdx],
                                stepSamples: stepSamples)

            if trackIdx < trackDelays.count {
                trackDelays[trackIdx].process(left: &trackL, right: &trackR,
                                              frameCount: totalSamples,
                                              sampleRate: sr)
            }
            if trackIdx < trackReverbs.count {
                trackReverbs[trackIdx].process(left: &trackL, right: &trackR,
                                                frameCount: totalSamples,
                                                sampleRate: sr)
            }
            for i in 0..<totalSamples {
                masterL[i] += trackL[i]
                masterR[i] += trackR[i]
            }
        }

        // Master FX (filter/crusher/stutter).
        FXProcessor.process(left: &masterL, right: &masterR,
                            count: totalSamples, state: &masterFX,
                            stepSamples: stepSamples)

        // Master bus chain (dynamics + tape + sat + valve + bus + limiter).
        masterBusChain.process(left: &masterL, right: &masterR,
                               frameCount: totalSamples, sampleRate: sr)

        // Soft clip (matches AudioExporter.render).
        for i in 0..<totalSamples {
            masterL[i] = tanh(masterL[i]) * Const.softClipCeiling
            masterR[i] = tanh(masterR[i]) * Const.softClipCeiling
        }

        return StereoBuffer(left: masterL, right: masterR, name: "mix")
    }
```

Add `import Foundation` if it's not already imported (it is -- top of file).

- [ ] **Step 2: Build**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: `Build complete!`. New method with no callers yet.

- [ ] **Step 3: Run full tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 260 tests pass.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Export/AudioExporter.swift
git commit -m "$(cat <<'EOF'
feat: add AudioExporter.renderWithFX for full-chain offline export

Mirrors SequencerCallback's pass 2-4: per-track FX + delay +
reverb, sum to master, master FX + master bus chain, soft clip.
Takes inout references to the live FX state so callers can reuse
configured processors. No caller wired up yet; that comes in the
ExportView + SequencerEngine changes.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 3: Add `offlineRenderWithFX` + `resetFXState` on `SequencerEngine`

**Files:**
- Modify: `Sources/GroovyBox/Sequencer/SequencerEngine.swift`

Engine owns the private `trackFX`, `trackDelays`, `trackReverbs`, `masterFX`, `masterBusChain` properties. Add a public method that pauses the audio engine, resets state, delegates to `AudioExporter.renderWithFX`, and resets again.

- [ ] **Step 1: Add the two methods**

Open `Sources/GroovyBox/Sequencer/SequencerEngine.swift`. Find a sensible insertion point near the end of the `SequencerEngine` class (after `setTrackReverb` and `setMasterFX`, before the final closing `}` of the class). Add:

```swift
    // MARK: - Offline render (export with FX)

    /// Render selected tracks with the full live FX chain applied.
    /// Pauses the audio engine around the offline DSP so the live
    /// render callback does not race on shared processor state; resets
    /// per-track / master FX state before and after so any live
    /// artifacts do not bleed into the export and playback restarts
    /// clean.
    ///
    /// The caller is responsible for restarting playback (via `start()`)
    /// if desired. Audio remains paused on return.
    func offlineRenderWithFX(
        pattern: SequencerPattern,
        sampleCache: SampleCache,
        trackIndices: [Int],
        steps: Int,
        repetitions: Int
    ) -> StereoBuffer {
        audioEngine.pause()
        resetFXState()

        let buffer = AudioExporter.renderWithFX(
            pattern: pattern,
            sampleCache: sampleCache,
            trackIndices: trackIndices,
            steps: steps,
            repetitions: repetitions,
            trackFX: &trackFX,
            trackDelays: trackDelays,
            trackReverbs: trackReverbs,
            masterFX: &masterFX,
            masterBusChain: masterBusChain,
            sampleRate: Const.sampleRate
        )

        resetFXState()
        return buffer
    }

    /// Reset per-track and master FX state (filter memory, stutter
    /// buffers) and per-track delay / reverb internal state. Master bus
    /// chain state is left intact -- its effects are mostly stateless
    /// between buffers, and the compressor envelope recovers within one
    /// buffer of live playback.
    private func resetFXState() {
        for i in 0..<trackFX.count {
            trackFX[i].filterL = nil
            trackFX[i].filterR = nil
            trackFX[i].stutterBufferL = []
            trackFX[i].stutterBufferR = []
            trackFX[i].stutterPos = 0
            trackFX[i].stutterCaptured = false
        }
        masterFX.filterL = nil
        masterFX.filterR = nil
        masterFX.stutterBufferL = []
        masterFX.stutterBufferR = []
        masterFX.stutterPos = 0
        masterFX.stutterCaptured = false
        for i in 0..<trackDelays.count { trackDelays[i].reset() }
        for i in 0..<trackReverbs.count { trackReverbs[i].reset() }
    }
```

- [ ] **Step 2: Build**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: clean build.

- [ ] **Step 3: Run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 260 tests pass. No callers of the new method yet.

- [ ] **Step 4: Commit**

```bash
git add Sources/GroovyBox/Sequencer/SequencerEngine.swift
git commit -m "$(cat <<'EOF'
feat: add SequencerEngine.offlineRenderWithFX for with-FX export

Pauses audio engine, resets per-track / master FX state, delegates
offline DSP to AudioExporter.renderWithFX using the live processor
instances, resets again so post-export playback starts clean.
Audio stays paused on return -- caller restarts via start() if
needed.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 4: Wire `ExportView` to use the FX path when toggle is OFF

**Files:**
- Modify: `Sources/GroovyBox/Export/ExportView.swift`
- Modify: `Sources/GroovyBox/ContentView.swift`

Pass the engine into `ExportView` so it can call `offlineRenderWithFX`. Branch on `bypassFX` and `exportMode`:
- Mix mode + `bypassFX=false` → call `offlineRenderWithFX`.
- Mix mode + `bypassFX=true` → current `AudioExporter.render`.
- Stems mode → current `AudioExporter.renderStems` regardless of toggle.

- [ ] **Step 1: Add `engine` parameter to `ExportView`**

Open `Sources/GroovyBox/Export/ExportView.swift`. Update the struct declaration (top of file) from:

```swift
struct ExportView: View {
    let patternView: PatternView
    let sampleCache: SampleCache?
    @Binding var isPresented: Bool
```

to:

```swift
struct ExportView: View {
    let patternView: PatternView
    let sampleCache: SampleCache?
    let engine: SequencerEngine
    @Binding var isPresented: Bool
```

- [ ] **Step 2: Branch `exportAudio` on `bypassFX` for mix mode**

Replace the existing `exportAudio(indices:)` method (lines 161-209) with:

```swift
    private func exportAudio(indices: [Int]) {
        guard let cache = sampleCache else { return }

        let audioFormat: AudioExportFormat
        switch format {
        case "WAV 24-bit": audioFormat = .wav24
        case "AIFF 16-bit": audioFormat = .aiff16
        case "AIFF 24-bit": audioFormat = .aiff24
        default: audioFormat = .wav16
        }

        if exportMode == "Stems" {
            // Stems are always dry regardless of bypassFX.
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.title = "Choose Export Folder"
            guard panel.runModal() == .OK, let folder = panel.url else { return }

            let stems = AudioExporter.renderStems(
                pattern: patternView.pending,
                sampleCache: cache,
                trackIndices: indices,
                steps: steps,
                repetitions: repetitions
            )
            for stem in stems {
                let url = folder.appendingPathComponent("\(stem.name).\(audioFormat.fileExtension)")
                try? AudioExporter.write(buffer: stem, to: url, format: audioFormat)
            }
        } else {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [UTType(filenameExtension: audioFormat.fileExtension)!]
            panel.nameFieldStringValue = "export.\(audioFormat.fileExtension)"
            panel.title = "Export Audio"
            guard panel.runModal() == .OK, let url = panel.url else { return }

            let buffer: StereoBuffer
            if bypassFX {
                buffer = AudioExporter.render(
                    pattern: patternView.pending,
                    sampleCache: cache,
                    trackIndices: indices,
                    steps: steps,
                    repetitions: repetitions
                )
            } else {
                buffer = engine.offlineRenderWithFX(
                    pattern: patternView.pending,
                    sampleCache: cache,
                    trackIndices: indices,
                    steps: steps,
                    repetitions: repetitions
                )
            }
            try? AudioExporter.write(buffer: buffer, to: url, format: audioFormat)
        }

        isPresented = false
    }
```

- [ ] **Step 3: Update `ContentView` to pass `engine`**

Open `Sources/GroovyBox/ContentView.swift`. Around line 87, update the `ExportView(...)` call site from:

```swift
            ExportView(
                patternView: engine.patternView,
                sampleCache: engine.sampleCache,
                isPresented: $showExport
            )
```

to:

```swift
            ExportView(
                patternView: engine.patternView,
                sampleCache: engine.sampleCache,
                engine: engine,
                isPresented: $showExport
            )
```

- [ ] **Step 4: Build**

Run: `cd /Users/grandcru/git/groovy-box && swift build 2>&1 | tail -5`

Expected: clean build.

- [ ] **Step 5: Run tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 260 tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/GroovyBox/Export/ExportView.swift Sources/GroovyBox/ContentView.swift
git commit -m "$(cat <<'EOF'
fix: wire BYPASS FX toggle on export dialog

ExportView gains an `engine` parameter so it can call
offlineRenderWithFX when bypassFX is off and the mix mode is
selected. Stems mode stays dry regardless. ContentView passes
engine through. Toggle now actually does something.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 5: Regression tests for the FX export path

**Files:**
- Modify: `Tests/GroovyBoxTests/AudioExporterTests.swift`

Add two tests directly against `AudioExporter.renderWithFX` using standalone processor instances (no `SequencerEngine` needed for the test).

- [ ] **Step 1: Insert the two tests after the last existing test**

Open `Tests/GroovyBoxTests/AudioExporterTests.swift`. Find the last `@Test` in the suite. Insert before the suite's closing `}`:

```swift
    @Test("renderWithFX produces different output from bypass render")
    func exportWithFXDiffersFromBypass() {
        // Build a simple pattern with snare hits on every step.
        var pattern = SequencerPattern()
        pattern.bpm = 120
        if let idx = pattern.trackIndex(for: "snare") {
            pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
            pattern.tracks[idx].velocities = [Float](repeating: 0.8, count: pattern.stepCount)
        }
        pattern.recomputeGrooveSamples(stepSamples: 0)

        // Real sample cache, rendered synchronously.
        let cache = SampleCache()
        var userParams: [String: [String: Double]] = [:]
        for track in pattern.tracks {
            userParams[track.name] = track.engine.defaultParams
        }
        cache.renderAll(tracks: pattern.tracks, userParams: userParams)

        let snareIdx = pattern.trackIndex(for: "snare") ?? 1
        let indices = [snareIdx]

        // Dry render.
        let dry = AudioExporter.render(
            pattern: pattern, sampleCache: cache,
            trackIndices: indices, steps: 16, repetitions: 1
        )

        // With-FX render: give the snare a healthy FDN reverb.
        var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
        let trackDelays = (0..<pattern.tracks.count).map { _ in DelayProcessor() }
        let trackReverbs = (0..<pattern.tracks.count).map { _ in ReverbProcessor() }
        trackReverbs[snareIdx].updateType(1, sampleRate: Const.sampleRate)  // FDN
        trackReverbs[snareIdx].updateParams([
            "rv_size": 1.0, "rv_decay": 3.0, "rv_damping": 0.4,
            "rv_diffusion": 0.65, "rv_mix": 0.5
        ])
        var masterFX = FXState()
        let masterBusChain = MasterBusChain()
        masterBusChain.effects = [BusCompressor(), BusLimiter()]
        masterBusChain.updateParams([
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0,
            "lim_ceiling": -0.3
        ])

        let wet = AudioExporter.renderWithFX(
            pattern: pattern, sampleCache: cache,
            trackIndices: indices, steps: 16, repetitions: 1,
            trackFX: &trackFX, trackDelays: trackDelays,
            trackReverbs: trackReverbs, masterFX: &masterFX,
            masterBusChain: masterBusChain, sampleRate: Const.sampleRate
        )

        #expect(wet.left.count == dry.left.count)

        // RMS of the difference must be clearly non-zero: the reverb
        // adds tail, the compressor changes envelope. bypass-FX path
        // is the baseline; with-FX should diverge measurably.
        var sumSq: Float = 0
        for i in 0..<dry.left.count {
            let d = wet.left[i] - dry.left[i]
            sumSq += d * d
        }
        let rmsDiff = (sumSq / Float(dry.left.count)).squareRoot()
        #expect(rmsDiff > 0.01,
                "FX render should differ from bypass: rmsDiff=\(rmsDiff)")
    }

    @Test("renderWithFX output stays finite and within soft-clip bounds")
    func exportWithFXIsFiniteAndBounded() {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        if let idx = pattern.trackIndex(for: "snare") {
            pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
            pattern.tracks[idx].velocities = [Float](repeating: 1.0, count: pattern.stepCount)
        }
        pattern.recomputeGrooveSamples(stepSamples: 0)

        let cache = SampleCache()
        var userParams: [String: [String: Double]] = [:]
        for track in pattern.tracks {
            userParams[track.name] = track.engine.defaultParams
        }
        cache.renderAll(tracks: pattern.tracks, userParams: userParams)

        let snareIdx = pattern.trackIndex(for: "snare") ?? 1
        let indices = [snareIdx]

        var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
        let trackDelays = (0..<pattern.tracks.count).map { _ in DelayProcessor() }
        let trackReverbs = (0..<pattern.tracks.count).map { _ in ReverbProcessor() }
        trackReverbs[snareIdx].updateType(1, sampleRate: Const.sampleRate)
        trackReverbs[snareIdx].updateParams([
            "rv_decay": 6.0, "rv_mix": 0.8
        ])
        var masterFX = FXState()
        let masterBusChain = MasterBusChain()
        masterBusChain.effects = [BusCompressor(), BusLimiter()]

        let buffer = AudioExporter.renderWithFX(
            pattern: pattern, sampleCache: cache,
            trackIndices: indices, steps: 16, repetitions: 1,
            trackFX: &trackFX, trackDelays: trackDelays,
            trackReverbs: trackReverbs, masterFX: &masterFX,
            masterBusChain: masterBusChain, sampleRate: Const.sampleRate
        )

        for v in buffer.left { #expect(v.isFinite, "non-finite sample") }
        for v in buffer.right { #expect(v.isFinite, "non-finite sample") }
        let peakL = buffer.left.map { abs($0) }.max() ?? 0
        let peakR = buffer.right.map { abs($0) }.max() ?? 0
        // Soft-clip ceiling is 0.98; allow a tiny margin for rounding.
        #expect(peakL <= 1.0, "left peak \(peakL) exceeds soft-clip ceiling")
        #expect(peakR <= 1.0, "right peak \(peakR) exceeds soft-clip ceiling")
    }
```

- [ ] **Step 2: Run the new tests**

Run: `cd /Users/grandcru/git/groovy-box && swift test --filter AudioExporterTests 2>&1 | tail -20`

Expected: both new tests PASS. Other AudioExporterTests still pass.

- [ ] **Step 3: Run full suite**

Run: `cd /Users/grandcru/git/groovy-box && swift test 2>&1 | tail -5`

Expected: 262 tests pass (260 existing + 2 new). Re-run once if the Clap RNG flake trips.

- [ ] **Step 4: Commit**

```bash
git add Tests/GroovyBoxTests/AudioExporterTests.swift
git commit -m "$(cat <<'EOF'
test: regression tests for export-with-FX path

Two tests against AudioExporter.renderWithFX directly (construct
standalone processors, no SequencerEngine required):
exportWithFXDiffersFromBypass verifies the FX chain contributes
measurable signal; exportWithFXIsFiniteAndBounded confirms output
stays within soft-clip bounds with long reverb + master dynamics.

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

### Task 6: Manual audio verification (USER)

**Files:** none.

- [ ] **Step 1: Run the app**

Run: `cd /Users/grandcru/git/groovy-box && swift run`

- [ ] **Step 2: Set up a known-FX pattern**

1. Enable a pattern with drums on a few tracks.
2. On Snare: enable FDN reverb, tweak decay and mix so the tail is obvious.
3. On the master: enable SAT (transformer) with Vintage preset.

- [ ] **Step 3: Test both export modes**

1. Click Export. Keep Mix mode, BYPASS FX **off** (the default).
   Save the file (e.g. `with-fx.wav`). Open it in Finder / Audition /
   any audio app. Should sound like live playback, with Snare reverb
   tail and SAT colouration baked in.
2. Export again. BYPASS FX **on**. Save `dry.wav`. Should be a clean
   mix -- no reverb tail, no SAT colouration.
3. A/B the two files. The bypass version should be clearly drier.

- [ ] **Step 4: Stems export**

1. Switch to Stems mode, toggle state doesn't matter.
2. Export to a folder. Each stem should be dry per-track content with
   no FX, no reverb -- standard stems convention.

- [ ] **Step 5: Playback after export**

1. After the export completes, click Play in the main UI. Playback
   should sound normal (processor state reset before and after).
2. If audio stutters or is silent: report. The pause/reset/resume
   handling may need tuning.

- [ ] **Step 6: If anything is wrong, report**

Do not auto-revert. Report what you heard and which case.

No commit.

---

### Task 7: Update TODO.md

**Files:**
- Modify: `TODO.md`

- [ ] **Step 1: Add entry under Done (post-v0.5)**

Append to the `## Done (post-v0.5)` section (below the SAT rename entry):

```markdown
- [x] Export with FX -- BYPASS FX toggle now actually works. Mix mode + bypass OFF runs the full live FX chain (per-track FX, per-track delay/reverb, master FX, master bus chain). Mix + bypass ON stays dry. Stems always dry. New AudioExporter.renderWithFX + SequencerEngine.offlineRenderWithFX pause audio and reset processor state so live playback is clean after export.
```

- [ ] **Step 2: Commit**

```bash
git add TODO.md
git commit -m "$(cat <<'EOF'
docs: log export-with-FX fix in TODO

Co-Authored-By: Claude Opus 4.7 (1M context) <noreply@anthropic.com>
EOF
)"
```

---

## Done-when checklist

- [ ] Tasks 1-5 and 7 committed on main.
- [ ] `swift test` green (262 tests, 26 suites).
- [ ] Two new FX tests pass.
- [ ] Manual audio (Task 6): with-FX export sounds like live playback, bypass export is dry, stems always dry, post-export playback is clean.
- [ ] TODO.md updated.
- [ ] No push until user explicitly says push.
