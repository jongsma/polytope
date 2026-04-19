# Export With FX -- Design Spec

Fix the broken BYPASS FX toggle in the export dialog AND implement the
missing "with FX" render path. Today the toggle is a dangling state
variable (never read) and `AudioExporter.render` applies no FX
whatsoever -- every export is a raw sum of pre-rendered samples. The
toggle's behaviour is silently "always bypassed".

## User-facing contract

- **Mix mode + BYPASS FX off**: full live-sound chain applied to the
  rendered mix -- per-track FX (filter / crusher / stutter), per-track
  delay, per-track reverb, master-bus FX (filter / crusher / stutter),
  master bus chain (dynamics + tape + sat + valve + bus + limiter).
  Matches what you hear live.
- **Mix mode + BYPASS FX on**: dry mix, no FX (current behaviour).
- **Stems mode (either toggle state)**: always dry per-track renders
  (current behaviour). Stems are for DAW re-mixing; applying FX per
  stem would mean a single-track signal hitting the master bus chain,
  which is not meaningful.

## Root cause (two distinct bugs)

1. **Toggle never read.** `ExportView.swift:14` declares `bypassFX`,
   line 123 binds to Toggle, but `performExport` and `exportAudio`
   (lines 151-209) never reference it. Dangling state.
2. **No FX path exists to toggle.** `AudioExporter.render` (lines
   40-119) is a voice-mixer + soft-clipper. No per-track FX, no
   per-track delay / reverb, no master bus chain.

The engine-side processors that drive live playback (`trackFX`,
`trackDelays`, `trackReverbs`, `masterFX`, `masterBusChain` on
`SequencerEngine`) are the correct DSP to run offline. They already
hold the current user-facing params.

## Architecture

Reuse the live processor instances for offline rendering to avoid
duplicating FX chain construction. Isolation from the audio thread
is achieved by pausing `AVAudioEngine` around the offline call and
resetting processor state before and after.

### New method on SequencerEngine

`SequencerEngine` gets an `offlineRenderWithFX(...)` method that owns
processor access (they are `private`) and delegates DSP to a new
`AudioExporter.renderWithFX` helper:

```swift
func offlineRenderWithFX(
    pattern: SequencerPattern,
    sampleCache: SampleCache,
    trackIndices: [Int],
    steps: Int,
    repetitions: Int
) -> StereoBuffer {
    // Pause audio engine so render callback stops touching processors.
    audioEngine.pause()

    // Reset state so no live artifacts bleed into the export.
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

    // Clean processor state for live playback.
    resetFXState()

    // User must click Play to resume; we do not auto-resume because
    // export is often followed by adjustments.
    return buffer
}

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
    // masterBusChain resets are handled per-effect; most are stateless
    // between buffers but BusCompressor holds envelope state. Leaving
    // masterBusChain alone is acceptable because its state recovers
    // quickly from the next live audio buffer.
}
```

### New `AudioExporter.renderWithFX`

Mirrors `AudioExporter.render` but keeps per-track buffers separate so
each track's FX chain can run, then sums:

```swift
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
    // stepSamples param for FXProcessor (stutter alignment);
    // use the same value the live callback uses.
    let stepSamples = samplesPerStep

    // Per-track buffers.
    var perTrackL: [Int: [Float]] = [:]
    var perTrackR: [Int: [Float]] = [:]
    for idx in trackIndices {
        perTrackL[idx] = [Float](repeating: 0, count: totalSamples)
        perTrackR[idx] = [Float](repeating: 0, count: totalSamples)
    }

    // Voice-mix each track into its own buffer (same logic as render()
    // but writing to the per-track buffer instead of the shared L/R).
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
                            count: totalSamples, state: &trackFX[trackIdx],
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

    // Master FX (filter/crusher/stutter) then master bus chain.
    FXProcessor.process(left: &masterL, right: &masterR,
                        count: totalSamples, state: &masterFX,
                        stepSamples: stepSamples)
    masterBusChain.process(left: &masterL, right: &masterR,
                           frameCount: totalSamples, sampleRate: sr)

    // Soft clip.
    for i in 0..<totalSamples {
        masterL[i] = tanh(masterL[i]) * Const.softClipCeiling
        masterR[i] = tanh(masterR[i]) * Const.softClipCeiling
    }

    return StereoBuffer(left: masterL, right: masterR, name: "mix")
}
```

### `ExportView` wires it up

Pass `SequencerEngine` into `ExportView`. In `exportAudio`, branch on
`bypassFX` and `exportMode`:

```swift
if exportMode != "Stems" && !bypassFX {
    let buffer = engine.offlineRenderWithFX(
        pattern: patternView.pending,
        sampleCache: cache,
        trackIndices: indices,
        steps: steps,
        repetitions: repetitions
    )
    try? AudioExporter.write(buffer: buffer, to: url, format: audioFormat)
} else {
    // Existing dry-render path
    let buffer = AudioExporter.render(...)
    try? AudioExporter.write(...)
}
```

`ContentView` already passes `engine: engine` to the editor; we add
it to `ExportView`'s init.

## Non-goals

- No changes to `renderStems` -- stems stay dry regardless of
  `bypassFX`.
- No new params, no preset format change.
- No persistent "default bypass" preference (toggle defaults to off
  so users get full FX by default).
- No separate "per-stem FX" option. Decided out: users asking for
  per-stem FX want per-stem stems with per-stem reverb bled in, which
  is a different feature.

## Testing

Add to `Tests/GroovyBoxTests/AudioExporterTests.swift`:

1. **`exportWithFXDiffersFromBypass`**. Construct a pattern with at
   least one active track, enable a track reverb (e.g., FDN on the
   snare), enable master dynamics (default compressor). Render with
   `bypassFX=true` (via `AudioExporter.render`) and with
   `bypassFX=false` (via a new `renderWithFX` direct test, bypassing
   the `SequencerEngine.offlineRenderWithFX` wrapper). Assert the
   RMS of the difference exceeds 0.01. Proves the FX chain runs and
   contributes measurable signal.
2. **`exportWithFXIsFiniteAndBounded`**. Same setup, render with FX
   on, assert every sample is finite and absolute peak <= 1.0
   (soft-clip catches overshoot).
3. **Existing `AudioExporterTests` continue to pass**. The bypass
   path is unchanged; regressions here would indicate a mistake in
   `ExportView` branching.

Test doesn't cover `offlineRenderWithFX`'s pause/resume logic --
that's UI-thread-touching behaviour out of reach of unit tests. Manual
audio verification covers it.

## Risks

- **Pause/resume of `AVAudioEngine`** is not strictly atomic with
  render-callback activity. `AVAudioEngine.pause()` stops scheduling
  future buffer requests but may have an in-flight buffer. In practice
  the FX processors' internal buffers are small (< 10 ms) and the
  offline render loop doesn't run concurrently with new audio
  callbacks after `pause()` returns. A ~1 ms sleep between `pause()`
  and `resetFXState()` would tighten this further. Not adding
  initially; revisit if manual verification shows artifacts.
- **Processor state changes are observable on next live play.** We
  reset per-track / master FX state before and after the export, so
  playback after export starts from a clean slate. `masterBusChain`
  effects aren't reset between (they hold mostly stateless block
  operators; `BusCompressor` envelope recovers within one buffer).
- **CPU cost of offline render on long buffers.** For 64 steps × 16
  reps at 120 BPM that's ~21 seconds of 44.1 kHz stereo. Per-sample
  loops over that buffer with full FX chain should finish in well
  under 5 seconds on modern Macs. No progress UI for now; if users
  complain about unresponsive UI, add an indeterminate progress
  indicator in a follow-up.
- **`perTrackL`/`perTrackR` as dictionaries** is readable but slower
  than contiguous per-index arrays. Acceptable for offline export.

## Out-of-scope follow-ups

- Progress indicator during export (long repetitions + FX).
- Per-stem FX mode (stems with their own track FX + reverb but no
  master bus).
- Remember `bypassFX` default across sessions (currently resets each
  launch).
