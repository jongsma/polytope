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

            let voicePan = voicePool.voices[i].pan
            left += s * min(1.0, 1.0 - voicePan)
            right += s * min(1.0, 1.0 + voicePan)
            voicePool.voices[i].position += 1
        }

        // Soft clip
        leftPtr[frame] = tanh(left) * 0.98
        rightPtr[frame] = tanh(right) * 0.98
        position.sampleInStep += 1
    }
}
