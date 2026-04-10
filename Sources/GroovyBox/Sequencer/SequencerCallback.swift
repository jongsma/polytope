import AVFoundation
import Foundation

/// Choke group definitions: triggering the key track fades out the value track.
let chokeGroups: [Int: Int] = {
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
    currentStep: inout Int,
    trackFX: inout [FXState],
    masterFX: inout FXState,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]]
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

                // Bass uses per-note samples, other tracks use single hit
                let sample: [Float]
                if track.name == "bass" {
                    let note = pattern.bassNotes[position.step]
                    guard let s = sampleCache.bassHitSample(for: note) else { continue }
                    sample = s
                } else {
                    guard let s = sampleCache.hitSample(for: track.name) else { continue }
                    sample = s
                }

                // Choke groups: fade out choked track
                if let chokedIdx = chokeGroups[trackIdx] {
                    voicePool.fadeOut(trackIndex: chokedIdx)
                }

                // Calculate groove offset in samples
                let grooveOffset = pattern.grooveOffsets[position.step]
                let offsetSamples = Int(grooveOffset * Double(position.stepSamples))

                // Multi-stem: trigger separate voices for each stem with panning
                if let stemA = track.stemA, let stemB = track.stemB {
                    let aActive = position.step < stemA.count && stemA[position.step]
                    let bActive = position.step < stemB.count && stemB[position.step]

                    if aActive {
                        if let voiceIdx = voicePool.activate(
                            trackIndex: trackIdx, sample: sample,
                            velocity: track.velocities[position.step],
                            gain: track.gain, pan: -track.panSpread
                        ) {
                            if offsetSamples > 0 {
                                voicePool.voices[voiceIdx].position = -offsetSamples
                            }
                        }
                    }
                    if bActive {
                        if let voiceIdx = voicePool.activate(
                            trackIndex: trackIdx, sample: sample,
                            velocity: track.velocities[position.step],
                            gain: track.gain, pan: track.panSpread
                        ) {
                            if offsetSamples > 0 {
                                voicePool.voices[voiceIdx].position = -offsetSamples
                            }
                        }
                    }
                } else {
                    // Single-stem: center panned
                    if let voiceIdx = voicePool.activate(
                        trackIndex: trackIdx, sample: sample,
                        velocity: track.velocities[position.step],
                        gain: track.gain
                    ) {
                        if offsetSamples > 0 {
                            voicePool.voices[voiceIdx].position = -offsetSamples
                        }
                    }
                }
            }
        }

        // ── Clear per-track accumulators for this frame ──
        for t in 0..<pattern.tracks.count {
            if frame < trackBufL[t].count {
                trackBufL[t][frame] = 0
                trackBufR[t][frame] = 0
            }
        }

        // ── Mix active voices into per-track buffers ──
        for i in 0..<voicePool.voices.count {
            guard voicePool.voices[i].isActive else { continue }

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

            let voicePan = voicePool.voices[i].pan
            let trackIdx = voicePool.voices[i].trackIndex
            if trackIdx < trackBufL.count && frame < trackBufL[trackIdx].count {
                trackBufL[trackIdx][frame] += s * min(1.0, 1.0 - voicePan)
                trackBufR[trackIdx][frame] += s * min(1.0, 1.0 + voicePan)
            }

            voicePool.voices[i].position += 1
        }

        // ── Apply per-track FX and sum to master ──
        var left: Float = 0
        var right: Float = 0

        for t in 0..<min(pattern.tracks.count, trackFX.count) {
            if frame < trackBufL[t].count {
                var tl = trackBufL[t][frame]
                var tr = trackBufR[t][frame]
                (tl, tr) = FXProcessor.process(left: tl, right: tr, state: &trackFX[t],
                                                stepSamples: position.stepSamples)
                left += tl
                right += tr
            }
        }

        // ── Apply master FX ──
        (left, right) = FXProcessor.process(left: left, right: right, state: &masterFX,
                                             stepSamples: position.stepSamples)

        // Soft clip
        leftPtr[frame] = tanh(left) * 0.98
        rightPtr[frame] = tanh(right) * 0.98
        position.sampleInStep += 1
    }
}
