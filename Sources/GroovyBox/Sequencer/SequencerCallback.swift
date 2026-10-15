import AVFoundation
import Foundation
import Accelerate
import GroovyDSP

/// Choke group definitions: triggering the key track fades out the value track.
let chokeGroups: [Int: Int] = {
    let hihatIdx = Const.tracks.firstIndex(of: "hihat")!
    let openhatIdx = Const.tracks.firstIndex(of: "openhat")!
    return [hihatIdx: openhatIdx]
}()

// MARK: - Mix modulation

/// One block of LFO-driven mix modulation for a track: values at the
/// block start (`*0`) and end (`*1`), ramped linearly per sample.
/// `gain` is the absolute effective gain; `pan` / `spread` are deltas
/// added to a voice's own pan (by `panRole`). Inactive = old path.
struct TrackMixRamp {
    var active = false
    var gain0: Float = 0, gain1: Float = 0
    var pan0: Float = 0, pan1: Float = 0
    var spread0: Float = 0, spread1: Float = 0
}

/// Build this block's mix ramps from the offset table. A track ramps
/// from where the previous block ended (or from rest when it was idle),
/// so starting, changing and stopping modulation never steps. After the
/// offsets go to zero the track takes one more block to glide back to
/// rest, then returns to the inactive (bit-identical) path.
func computeMixRamps(pattern: SequencerPattern, table: ModOffsetTable, ramps: inout [TrackMixRamp]) {
    for t in 0..<min(pattern.tracks.count, ramps.count) {
        let track = pattern.tracks[t]
        let gOff = table.offset(track: t, target: .gain)
        let pOff = table.offset(track: t, target: .pan)
        let sOff = table.offset(track: t, target: .panSpread)
        let gain = Float(ModTarget.gain.modulated(Double(track.gain), by: gOff))
        let panDelta = Float(ModTarget.pan.modulated(Double(track.pan), by: pOff)) - track.pan
        let spreadDelta = Float(ModTarget.panSpread.modulated(Double(track.panSpread), by: sOff)) - track.panSpread
        let prev = ramps[t]
        let modulated = gOff != 0 || pOff != 0 || sOff != 0
        let gliding = prev.active && (prev.gain1 != track.gain || prev.pan1 != 0 || prev.spread1 != 0)
        guard modulated || gliding else {
            ramps[t] = TrackMixRamp()
            continue
        }
        ramps[t] = TrackMixRamp(
            active: true,
            gain0: prev.active ? prev.gain1 : track.gain, gain1: gain,
            pan0: prev.active ? prev.pan1 : 0, pan1: panDelta,
            spread0: prev.active ? prev.spread1 : 0, spread1: spreadDelta
        )
    }
}

// MARK: - Pass 2: Voice Rendering

func renderVoices(
    voicePool: inout VoicePool,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    tempBuf: inout [Float],
    panBufL: inout [Float],
    panBufR: inout [Float],
    fadeRamp: [Float],
    mixRamps: [TrackMixRamp],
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

        guard let sampleRef = voicePool.voices[i].sample else { continue }

        if trackIdx < mixRamps.count, mixRamps[trackIdx].active {
            // Ramped scalar path (LFO on gain / pan / spread): gain and pan
            // interpolate per sample across the block so modulation is
            // zipper-free. The live effective gain replaces the voice's
            // trigger-time gain.
            let ramp = mixRamps[trackIdx]
            let vel = voicePool.voices[i].velocity
            let basePan = voicePool.voices[i].pan
            let role = voicePool.voices[i].panRole
            let fading = voicePool.voices[i].isFadingOut
            let fadeOffset = VoicePool.fadeSamples - voicePool.voices[i].fadeRemaining
            let fadeAvail = fading ? max(0, min(count, voicePool.voices[i].fadeRemaining)) : count
            let invN = 1 / Float(frameCount)
            sampleRef.data.withUnsafeBufferPointer { src in
                trackBufL[trackIdx].withUnsafeMutableBufferPointer { dl in
                    trackBufR[trackIdx].withUnsafeMutableBufferPointer { dr in
                        for j in 0..<count {
                            let f = startFrame + j
                            let x = Float(f) * invN
                            let g = ramp.gain0 + (ramp.gain1 - ramp.gain0) * x
                            var fade: Float = 1
                            if fading { fade = j < fadeAvail ? fadeRamp[fadeOffset + j] : 0 }
                            let s = src[pos + j] * vel * g * fade
                            let delta = role == 0
                                ? ramp.pan0 + (ramp.pan1 - ramp.pan0) * x
                                : role * (ramp.spread0 + (ramp.spread1 - ramp.spread0) * x)
                            let p = max(-1, min(1, basePan + delta))
                            dl[f] += s * min(1, 1 - p)
                            dr[f] += s * min(1, 1 + p)
                        }
                    }
                }
            }
            if fading {
                voicePool.voices[i].fadeRemaining -= count
                if voicePool.voices[i].fadeRemaining <= 0 { voicePool.voices[i].isActive = false }
            }
            voicePool.voices[i].position += count
            voicePool.voices[i].triggerFrame = 0
            continue
        }

        var scale = voicePool.voices[i].velocity * voicePool.voices[i].gain
        let pan = voicePool.voices[i].pan

        // Copy sample slice scaled by velocity * gain into tempBuf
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

// MARK: - LFO pass

/// Tick every LFO (phase advances even when disabled so toggling on
/// doesn't snap) and accumulate each enabled binding's offset into
/// `table`, which is zeroed first. Allocation-free: iterating the
/// `bindings` array reads a CoW buffer the UI swaps atomically.
/// `gridSteps` is the sequencer position at the block end in sixteenth
/// steps (see `LFO.tick`); synced LFOs lock to it.
func accumulateLFOs(lfos: [LFO], table: ModOffsetTable, frameCount: Int, bpm: Double,
                    gridSteps: Double? = nil) {
    table.zero()
    let sr = Double(Const.sampleRate)
    for i in 0..<lfos.count {
        let output = Double(lfos[i].tick(frames: frameCount, sampleRate: sr, bpm: bpm,
                                         gridSteps: gridSteps))
        let polarity = lfos[i].polarity
        guard lfos[i].enabled else { continue }
        for binding in lfos[i].bindings {
            guard binding.amount != 0 else { continue }
            if binding.target.kind == .synth {
                // Slot resolved on the main thread; -1 = the track's engine
                // lacks the key (or is not streamed): inactive, no effect.
                // The row is tagged with the engine the slot indexes
                // (ruling J); the voice pool applies it to that engine only.
                if binding.target.synthSlot >= 0 {
                    table.addSynth(polarity.contribution(output: output, amount: binding.amount), track: binding.target.trackIndex,
                                   slot: binding.target.synthSlot,
                                   engine: binding.target.synthEngine)
                }
            } else {
                table.add(polarity.contribution(output: output, amount: binding.amount), track: binding.target.trackIndex,
                          target: binding.target.kind)
            }
        }
    }
}

// MARK: - Streamed triggers (pass 1 helpers)

/// Choke `chokedIdx`: fade its cached voices and, when its engine is
/// streamed, its streamed voices too.
private func chokeTrack(_ chokedIdx: Int, pattern: SequencerPattern,
                        voicePool: inout VoicePool, streaming: StreamingVoices?) {
    voicePool.fadeOut(trackIndex: chokedIdx)
    if let streaming, chokedIdx < pattern.tracks.count,
       pattern.tracks[chokedIdx].engine.streamKind != 0 {
        streaming.addChoke(track: chokedIdx)
    }
}

/// Queue the step's trigger(s) for a streamed track: one per active stem
/// on multi-stem tracks (stem B plays the drifted params), else one.
private func triggerStreamed(track: TrackState, trackIdx: Int, step: Int, offset: Int,
                             streaming: StreamingVoices) {
    let noteIndex = track.engine.isTonal ? StreamedEngines.resolveNoteIndex(track.notes[step]) : -1
    let velocity = track.velocities[step]
    if let stemA = track.stemA, let stemB = track.stemB {
        if step < stemA.count && stemA[step] {
            streaming.addTrigger(track: trackIdx, offset: offset, noteIndex: noteIndex,
                                 velocity: velocity, gain: track.gain, pan: -track.panSpread,
                                 panRole: -1, stemB: 0)
        }
        if step < stemB.count && stemB[step] {
            streaming.addTrigger(track: trackIdx, offset: offset, noteIndex: noteIndex,
                                 velocity: velocity, gain: track.gain, pan: track.panSpread,
                                 panRole: 1, stemB: 1)
        }
    } else {
        streaming.addTrigger(track: trackIdx, offset: offset, noteIndex: noteIndex,
                             velocity: velocity, gain: track.gain, pan: track.pan,
                             panRole: 0, stemB: 0)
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
    streaming: StreamingVoices?,
    currentStep: inout Int,
    trackFX: inout [FXState],
    lfos: [LFO],                          // class instances; mutate via reference, no inout needed
    modTable: ModOffsetTable,
    mixRamps: inout [TrackMixRamp],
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
    meterState: MeterState,
    lfoMonitor: LFOMonitorState? = nil
) {
    let ablPointer = UnsafeMutableAudioBufferListPointer(buffer)
    guard ablPointer.count >= 2 else { return }
    let leftBuffer = ablPointer[0]
    let rightBuffer = ablPointer[1]
    guard let leftPtr = leftBuffer.mData?.assumingMemoryBound(to: Float.self),
          let rightPtr = rightBuffer.mData?.assumingMemoryBound(to: Float.self)
    else { return }

    // -- LFO pass: offsets for this block (mix targets need them before
    //    voice render, FX targets before pass 3) --
    accumulateLFOs(lfos: lfos, table: modTable, frameCount: frameCount, bpm: pattern.bpm,
                   gridSteps: position.gridSteps(afterFrames: frameCount))
    modMonitor.publish(from: modTable)

    // -- Pass 1: Step boundaries and voice triggering --
    streaming?.beginBlock()
    var samplesProcessed = 0
    while samplesProcessed < frameCount {
        let samplesUntilBoundary = position.stepSamples - position.sampleInStep
        let samplesThisSegment = min(samplesUntilBoundary, frameCount - samplesProcessed)

        position.sampleInStep += samplesThisSegment
        samplesProcessed += samplesThisSegment

        if position.sampleInStep >= position.stepSamples {
            position.sampleInStep = 0
            position.step = (position.step + 1) % pattern.stepCount
            position.stepsElapsed += 1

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

                // Streamed engines (Waveguide) trigger voices in the C++
                // pool instead of playing cached samples.
                if track.engine.streamKind != 0 {
                    guard let streaming else { continue }
                    if let chokedIdx = chokeGroups[trackIdx] {
                        chokeTrack(chokedIdx, pattern: pattern, voicePool: &voicePool, streaming: streaming)
                    }
                    let offsetSamples = position.step < pattern.grooveOffsetSamples.count
                        ? pattern.grooveOffsetSamples[position.step] : 0
                    triggerStreamed(track: track, trackIdx: trackIdx, step: position.step,
                                    offset: triggerFrame + offsetSamples, streaming: streaming)
                    continue
                }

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
                    chokeTrack(chokedIdx, pattern: pattern, voicePool: &voicePool, streaming: streaming)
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
                                               gain: track.gain, pan: -track.panSpread, panRole: -1,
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
                                               gain: track.gain, pan: track.panSpread, panRole: 1,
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

    // Live LFO phases (end of block: `tick` advanced the whole block in
    // the LFO pass) and the bar position (end of pass 1), for the LFO
    // panel display. The bar position counts the absolute grid
    // (`stepsElapsed`), not the pattern-wrapping `step`, so on a
    // non-16-step pattern it still matches what a synced LFO plays.
    // Aligned stores only.
    lfoMonitor?.publish(lfos: lfos,
                        barPosition: LFOMonitorState.barPosition(step: position.stepsElapsed,
                                                                 sampleInStep: position.sampleInStep,
                                                                 stepSamples: position.stepSamples))

    // Mix modulation for this block (after any pattern swap in pass 1).
    computeMixRamps(pattern: pattern, table: modTable, ramps: &mixRamps)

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
                 fadeRamp: fadeRamp, mixRamps: mixRamps, frameCount: frameCount)

    // Streamed voices (C++ pool) render with the same mix ramps and add
    // into the track accumulators before the per-track FX.
    if let streaming {
        // gdsp_render reads GDSP_MAX_TRACKS rows; hand it the table only
        // when it has that many.
        let hasRows = modTable.trackCount >= Int(GDSP_MAX_TRACKS)
        streaming.render(frames: frameCount,
                         synthOffsets: hasRows ? modTable.synthBase() : nil,
                         offsetStride: hasRows ? modTable.stride : 0,
                         offsetEngines: hasRows ? modTable.synthEngines() : nil,
                         ramps: mixRamps)
        for t in 0..<min(pattern.tracks.count, Int(GDSP_MAX_TRACKS)) {
            let srcL = streaming.output(track: t, channel: 0)
            let srcR = streaming.output(track: t, channel: 1)
            trackBufL[t].withUnsafeMutableBufferPointer { buf in
                vDSP_vadd(srcL, 1, buf.baseAddress!, 1, buf.baseAddress!, 1, vDSP_Length(frameCount))
            }
            trackBufR[t].withUnsafeMutableBufferPointer { buf in
                vDSP_vadd(srcR, 1, buf.baseAddress!, 1, buf.baseAddress!, 1, vDSP_Length(frameCount))
            }
        }
    }

    // -- Pass 3: Per-track FX and sum to master --
    masterL.withUnsafeMutableBufferPointer { buf in
        vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
    }
    masterR.withUnsafeMutableBufferPointer { buf in
        vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
    }

    for t in 0..<min(pattern.tracks.count, trackFX.count) {
        let trackMod = modTable.modulation(track: t)
        FXProcessor.process(
            left: &trackBufL[t], right: &trackBufR[t],
            count: frameCount, state: &trackFX[t],
            stepSamples: position.stepSamples,
            modulation: trackMod.hasAnyOffset ? trackMod : nil
        )

        if t < trackDelays.count {
            trackDelays[t].applyModulation(trackMod)
            trackDelays[t].process(left: &trackBufL[t], right: &trackBufR[t],
                                   frameCount: frameCount, sampleRate: Const.sampleRate)
        }

        if t < trackReverbs.count {
            trackReverbs[t].applyModulation(trackMod)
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
