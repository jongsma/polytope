import AVFoundation
import Foundation
import Accelerate

/// Choke group definitions: triggering the key track fades out the value track.
let chokeGroups: [Int: Int] = {
    let hihatIdx = Const.tracks.firstIndex(of: "hihat")!
    let openhatIdx = Const.tracks.firstIndex(of: "openhat")!
    return [hihatIdx: openhatIdx]
}()

// MARK: - Pass 2: Voice Rendering

func renderVoices(
    voicePool: inout VoicePool,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    tempBuf: inout [Float],
    panBufL: inout [Float],
    panBufR: inout [Float],
    fadeRamp: [Float],
    frameCount: Int
) {
    for i in 0..<voicePool.voices.count {
        guard voicePool.voices[i].isActive else { continue }

        let startFrame = max(0, voicePool.voices[i].triggerFrame)
        let pos = voicePool.voices[i].position

        let sampleCount = voicePool.voices[i].sampleCount
        guard pos < sampleCount else {
            voicePool.voices[i].isActive = false
            continue
        }

        let available = sampleCount - pos
        let count = min(frameCount - startFrame, available)
        if count <= 0 {
            // Voice triggers beyond this block -- carry forward to next block
            voicePool.voices[i].triggerFrame -= frameCount
            continue
        }

        let trackIdx = voicePool.voices[i].trackIndex
        guard trackIdx < trackBufL.count else { continue }

        var scale = voicePool.voices[i].velocity * voicePool.voices[i].gain
        let pan = voicePool.voices[i].pan

        // Copy sample slice scaled by velocity * gain into tempBuf
        guard let sampleRef = voicePool.voices[i].sample else { continue }
        sampleRef.data.withUnsafeBufferPointer { sampleBuf in
            tempBuf.withUnsafeMutableBufferPointer { tmpBuf in
                vDSP_vsmul(sampleBuf.baseAddress! + pos, 1,
                           &scale,
                           tmpBuf.baseAddress! + startFrame, 1,
                           vDSP_Length(count))
            }
        }

        // Apply fade-out for choked voices
        if voicePool.voices[i].isFadingOut {
            let fadeOffset = VoicePool.fadeSamples - voicePool.voices[i].fadeRemaining
            let fadeAvail = min(count, voicePool.voices[i].fadeRemaining)

            if fadeAvail > 0 {
                fadeRamp.withUnsafeBufferPointer { rampBuf in
                    tempBuf.withUnsafeMutableBufferPointer { tmpBuf in
                        vDSP_vmul(tmpBuf.baseAddress! + startFrame, 1,
                                  rampBuf.baseAddress! + fadeOffset, 1,
                                  tmpBuf.baseAddress! + startFrame, 1,
                                  vDSP_Length(fadeAvail))
                    }
                }
                if fadeAvail < count {
                    tempBuf.withUnsafeMutableBufferPointer { tmpBuf in
                        vDSP_vclr(tmpBuf.baseAddress! + startFrame + fadeAvail, 1,
                                  vDSP_Length(count - fadeAvail))
                    }
                }
            }

            voicePool.voices[i].fadeRemaining -= count
            if voicePool.voices[i].fadeRemaining <= 0 {
                voicePool.voices[i].isActive = false
            }
        }

        // Pan: L = temp * min(1, 1-pan), R = temp * min(1, 1+pan)
        var panL = min(1.0 as Float, 1.0 - pan)
        var panR = min(1.0 as Float, 1.0 + pan)

        tempBuf.withUnsafeBufferPointer { tmpBuf in
            panBufL.withUnsafeMutableBufferPointer { pLBuf in
                vDSP_vsmul(tmpBuf.baseAddress! + startFrame, 1, &panL,
                           pLBuf.baseAddress! + startFrame, 1, vDSP_Length(count))
            }
            panBufR.withUnsafeMutableBufferPointer { pRBuf in
                vDSP_vsmul(tmpBuf.baseAddress! + startFrame, 1, &panR,
                           pRBuf.baseAddress! + startFrame, 1, vDSP_Length(count))
            }
        }

        // Accumulate into track buffers
        panBufL.withUnsafeBufferPointer { pLBuf in
            trackBufL[trackIdx].withUnsafeMutableBufferPointer { tBuf in
                vDSP_vadd(pLBuf.baseAddress! + startFrame, 1,
                          tBuf.baseAddress! + startFrame, 1,
                          tBuf.baseAddress! + startFrame, 1,
                          vDSP_Length(count))
            }
        }
        panBufR.withUnsafeBufferPointer { pRBuf in
            trackBufR[trackIdx].withUnsafeMutableBufferPointer { tBuf in
                vDSP_vadd(pRBuf.baseAddress! + startFrame, 1,
                          tBuf.baseAddress! + startFrame, 1,
                          tBuf.baseAddress! + startFrame, 1,
                          vDSP_Length(count))
            }
        }

        voicePool.voices[i].position += count
        voicePool.voices[i].triggerFrame = 0
    }
}

// MARK: - Main Pipeline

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
    lfos: [LFO],                          // class instances; mutate via reference, no inout needed
    lfoModulation: inout [FXModulation],
    modMonitor: ModulationMonitorState,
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
    let ablPointer = UnsafeMutableAudioBufferListPointer(buffer)
    guard ablPointer.count >= 2 else { return }
    let leftBuffer = ablPointer[0]
    let rightBuffer = ablPointer[1]
    guard let leftPtr = leftBuffer.mData?.assumingMemoryBound(to: Float.self),
          let rightPtr = rightBuffer.mData?.assumingMemoryBound(to: Float.self)
    else { return }

    // -- Pass 1: Step boundaries and voice triggering --
    var samplesProcessed = 0
    while samplesProcessed < frameCount {
        let samplesUntilBoundary = position.stepSamples - position.sampleInStep
        let samplesThisSegment = min(samplesUntilBoundary, frameCount - samplesProcessed)

        position.sampleInStep += samplesThisSegment
        samplesProcessed += samplesThisSegment

        if position.sampleInStep >= position.stepSamples {
            position.sampleInStep = 0
            position.step = (position.step + 1) % pattern.stepCount

            if needsSwap {
                pattern = pendingPattern
                needsSwap = false
                position.stepSamples = Int(round(
                    Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0
                ))
                pattern.recomputeGrooveSamples(stepSamples: position.stepSamples)
            }

            currentStep = position.step
            let triggerFrame = samplesProcessed

            for trackIdx in 0..<pattern.tracks.count {
                let track = pattern.tracks[trackIdx]
                if !pattern.isAudible(track) { continue }
                if !track.steps[position.step] { continue }

                let sample: SampleRef
                if track.engine.isTonal {
                    let note = track.notes[position.step]
                    guard let s = sampleCache.tonalHitSample(for: track.name, note: note) else { continue }
                    sample = s
                } else {
                    guard let s = sampleCache.hitSample(for: track.name) else { continue }
                    sample = s
                }

                if let chokedIdx = chokeGroups[trackIdx] {
                    voicePool.fadeOut(trackIndex: chokedIdx)
                }

                let offsetSamples = position.step < pattern.grooveOffsetSamples.count
                    ? pattern.grooveOffsetSamples[position.step] : 0
                let effectiveTrigger = triggerFrame + offsetSamples

                if let stemA = track.stemA, let stemB = track.stemB {
                    let aActive = position.step < stemA.count && stemA[position.step]
                    let bActive = position.step < stemB.count && stemB[position.step]
                    if aActive {
                        _ = voicePool.activate(trackIndex: trackIdx, sample: sample,
                                               velocity: track.velocities[position.step],
                                               gain: track.gain, pan: -track.panSpread,
                                               triggerFrame: effectiveTrigger)
                    }
                    if bActive {
                        // Stem B plays the timbre-drifted variant; the cache
                        // falls back to the plain sample when there is none.
                        let driftedSample = track.engine.isTonal
                            ? sampleCache.tonalHitSample(for: track.name,
                                                         note: track.notes[position.step],
                                                         drifted: true)
                            : sampleCache.hitSample(for: track.name, drifted: true)
                        _ = voicePool.activate(trackIndex: trackIdx, sample: driftedSample ?? sample,
                                               velocity: track.velocities[position.step],
                                               gain: track.gain, pan: track.panSpread,
                                               triggerFrame: effectiveTrigger)
                    }
                } else {
                    _ = voicePool.activate(trackIndex: trackIdx, sample: sample,
                                           velocity: track.velocities[position.step],
                                           gain: track.gain, pan: track.pan,
                                           triggerFrame: effectiveTrigger)
                }
            }
        }
    }

    // -- Pass 2: Clear track buffers and render voices --
    for t in 0..<pattern.tracks.count {
        trackBufL[t].withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
        }
        trackBufR[t].withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
        }
    }

    renderVoices(voicePool: &voicePool, trackBufL: &trackBufL, trackBufR: &trackBufR,
                 tempBuf: &tempBuf, panBufL: &panBufL, panBufR: &panBufR,
                 fadeRamp: fadeRamp, frameCount: frameCount)

    // -- Pass 3: Per-track FX and sum to master --
    masterL.withUnsafeMutableBufferPointer { buf in
        vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
    }
    masterR.withUnsafeMutableBufferPointer { buf in
        vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
    }

    // -- LFO tick + per-binding modulation accumulation (slice B) --
    // Reset accumulator (struct-copy assignment; no heap allocation).
    for t in 0..<lfoModulation.count {
        lfoModulation[t] = FXModulation()
    }

    // Tick every LFO so phase advances even when disabled (so toggling
    // on doesn't snap to a weird position). Then accumulate offsets
    // from each enabled LFO's bindings into the per-track accumulator.
    let sr = Double(Const.sampleRate)
    for i in 0..<lfos.count {
        let output = Double(lfos[i].tick(frames: frameCount, sampleRate: sr, bpm: pattern.bpm))
        guard lfos[i].enabled else { continue }
        for binding in lfos[i].bindings {
            guard binding.depth != 0 else { continue }
            let trackIdx = binding.target.trackIndex
            guard trackIdx >= 0 && trackIdx < lfoModulation.count else { continue }
            let offset = output * binding.depth
            switch binding.target.kind {
            case .filterFreq: lfoModulation[trackIdx].filterFreqOffset += offset
            case .filterRes:  lfoModulation[trackIdx].filterResOffset += offset
            case .crushRate:  lfoModulation[trackIdx].crushRateOffset += offset
            case .crushBits:  lfoModulation[trackIdx].crushBitsOffset += offset
            }
        }
    }

    // -- Publish per-(track, kind) offsets to the UI monitor (slice E) --
    // Audio thread writes 24 single-aligned Doubles. UI reads at
    // display refresh via `TimelineView(.animation)` in `KnobView`.
    for t in 0..<lfoModulation.count {
        let m = lfoModulation[t]
        modMonitor.write(trackIndex: t, kind: .filterFreq, offset: m.filterFreqOffset)
        modMonitor.write(trackIndex: t, kind: .filterRes,  offset: m.filterResOffset)
        modMonitor.write(trackIndex: t, kind: .crushRate,  offset: m.crushRateOffset)
        modMonitor.write(trackIndex: t, kind: .crushBits,  offset: m.crushBitsOffset)
    }

    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        let trackMod = lfoModulation[t]
        FXProcessor.process(
            left: &trackBufL[t], right: &trackBufR[t],
            count: frameCount, state: &trackFX[t],
            stepSamples: position.stepSamples,
            modulation: trackMod.hasAnyOffset ? trackMod : nil
        )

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

    // -- Pass 4: Master FX + dynamics --
    FXProcessor.process(left: &masterL, right: &masterR, count: frameCount,
                        state: &masterFX, stepSamples: position.stepSamples)

    masterBusChain.process(left: &masterL, right: &masterR,
                           frameCount: frameCount, sampleRate: Const.sampleRate)

    // Soft clip -- in-place on the pre-allocated master buffers; zero allocation.
    // Restores the documented pass-4 soft clip that was present before
    // MasterBusChain landed and is used by the exporter for export/live parity.
    // vvtanhf is the vForce vectorised tanh (allocation-free).
    masterL.withUnsafeMutableBufferPointer { buf in
        var n = Int32(frameCount)
        vvtanhf(buf.baseAddress!, buf.baseAddress!, &n)
        var ceiling = Const.softClipCeiling
        vDSP_vsmul(buf.baseAddress!, 1, &ceiling, buf.baseAddress!, 1, vDSP_Length(frameCount))
    }
    masterR.withUnsafeMutableBufferPointer { buf in
        var n = Int32(frameCount)
        vvtanhf(buf.baseAddress!, buf.baseAddress!, &n)
        var ceiling = Const.softClipCeiling
        vDSP_vsmul(buf.baseAddress!, 1, &ceiling, buf.baseAddress!, 1, vDSP_Length(frameCount))
    }

    // Master stereo peak (post-soft-clip).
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
