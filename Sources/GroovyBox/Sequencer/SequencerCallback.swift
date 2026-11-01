import AVFoundation
import Foundation
import Accelerate
import GroovyDSP

/// The choke table for `Const.tracks`, built once (a lazy global; warmed by
/// `SequencerEngine.warmAudioThreadGlobals`). The by-value
/// `sequencerRender`'s default, so a call does not allocate one.
let defaultChokeTargets: [Int] = makeChokeTargets()

/// Choke targets per track: entry t is the track a trigger on t chokes
/// (fades), or -1. Triggering the closed hat chokes the open hat. Built
/// off the audio thread (`SequencerEngine.chokeTargets`, at engine init)
/// and passed to the callback, so the callback never initialises a lazy
/// global or a dictionary.
func makeChokeTargets(tracks: [String] = Const.tracks) -> [Int] {
    var targets = [Int](repeating: -1, count: tracks.count)
    if let hihat = tracks.firstIndex(of: "hihat"), let openhat = tracks.firstIndex(of: "openhat") {
        targets[hihat] = openhat
    }
    return targets
}

// MARK: - Mix modulation

/// One block of LFO-driven mix modulation for a track: values at the
/// block start (`*0`) and end (`*1`), ramped linearly per sample.
/// `gain` is the absolute effective gain; `pan` / `spread` are deltas
/// added to a voice's own pan (by `panRole`). Inactive = the track's
/// knob gain and the voice's own pan, unramped.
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

// MARK: - LFO pass

/// Tick every LFO (phase advances even when disabled so toggling on
/// doesn't snap) and accumulate each switched-on binding of each
/// enabled LFO into `table`, which is zeroed first. Allocation-free: iterating the
/// `bindings` array reads a CoW buffer the UI swaps atomically.
/// `gridSteps` is the sequencer position at the block end in sixteenth
/// steps (see `LFO.tick`); synced LFOs lock to it. `sampleRate` is the
/// rate the block is rendered at (export may differ from the live rate);
/// free LFOs advance by `frameCount / sampleRate` seconds.
func accumulateLFOs(lfos: [LFO], table: ModOffsetTable, frameCount: Int, bpm: Double,
                    gridSteps: Double? = nil, sampleRate: Double = Double(Const.sampleRate)) {
    table.zero()
    let sr = sampleRate
    for i in 0..<lfos.count {
        let output = Double(lfos[i].tick(frames: frameCount, sampleRate: sr, bpm: bpm,
                                         gridSteps: gridSteps))
        let polarity = lfos[i].polarity
        guard lfos[i].enabled else { continue }
        for binding in lfos[i].bindings {
            // A muted binding (switched off in the LFO window) adds nothing.
            guard binding.enabled, binding.amount != 0 else { continue }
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

/// Choke `chokedIdx`: fade its streamed voices (only when its engine
/// streams; an unstreamed track has no voices).
private func chokeTrack(_ chokedIdx: Int, pattern: SequencerPattern, streaming: StreamingVoices) {
    if chokedIdx < pattern.tracks.count,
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

/// The live render callback body (`SequencerEngine.renderBlock`).
/// Renders `frameCount` frames into the stereo `buffer`, playing the
/// pattern `patterns` hands over: the publish it last acknowledged, and
/// the newest publish from the next step boundary on. The slot is
/// rendered in place (never copied or written), and the adopted publish
/// is acknowledged when the callback ends, so the UI may reuse the other
/// slot only after this callback no longer reads it. No lock, allocation,
/// free or dispatch.
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    patterns: PatternHandoff,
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
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState?,
    chokeTargets: [Int]
) {
    var seq = patterns.acknowledged
    var slot = patterns.slot(seq)
    sequencerRenderChunks(
        buffer: buffer, frameCount: frameCount, position: &position, slot: &slot,
        swapAtBoundary: {
            let newest = patterns.published
            guard newest != seq else { return nil }
            seq = newest
            return patterns.slot(newest)
        },
        streaming: streaming, currentStep: &currentStep,
        trackFX: &trackFX, lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
        modMonitor: modMonitor, trackDelays: &trackDelays, trackReverbs: &trackReverbs,
        masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
        trackBufL: &trackBufL, trackBufR: &trackBufR, masterL: &masterL, masterR: &masterR,
        meterState: meterState, lfoMonitor: lfoMonitor, chokeTargets: chokeTargets, sumMask: nil)
    patterns.acknowledge(seq)
}

/// The render body with a by-value pending pattern and a swap flag, for
/// tests and tools that drive the pipeline without a `PatternHandoff`:
/// at a step boundary with `needsSwap` set, `pattern` becomes
/// `pendingPattern` (copied, with its groove samples computed here, which
/// allocates). Same output as the live path for the same patterns.
///
/// `chokeTargets` is `SequencerEngine.chokeTargets`; the default is the
/// same table for `Const.tracks`, built once (`defaultChokeTargets`).
/// `sumMask[t] == false` renders track `t` (FX, choke, meter) but leaves it
/// out of the master sum; its post-FX audio stays in `trackBufL/R[t]`. nil,
/// or an index past the end, sums.
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    pattern: inout SequencerPattern,
    pendingPattern: SequencerPattern,
    needsSwap: inout Bool,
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
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState? = nil,
    chokeTargets: [Int] = defaultChokeTargets,
    sumMask: [Bool]? = nil
) {
    withUnsafeMutablePointer(to: &pattern) { p in
        var slot = p
        sequencerRenderChunks(
            buffer: buffer, frameCount: frameCount, position: &position, slot: &slot,
            swapAtBoundary: {
                guard needsSwap else { return nil }
                p.pointee = pendingPattern
                needsSwap = false
                p.pointee.recomputeGrooveSamples(
                    stepSamples: SequencerPosition.stepSamples(bpm: p.pointee.bpm))
                return p
            },
            streaming: streaming, currentStep: &currentStep,
            trackFX: &trackFX, lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
            modMonitor: modMonitor, trackDelays: &trackDelays, trackReverbs: &trackReverbs,
            masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
            trackBufL: &trackBufL, trackBufR: &trackBufR, masterL: &masterL, masterR: &masterR,
            meterState: meterState, lfoMonitor: lfoMonitor, chokeTargets: chokeTargets, sumMask: sumMask)
    }
}

/// Renders `frameCount` frames in chunks no longer than the scratch
/// buffers (at most `GDSP_MAX_FRAMES`, what the C++ voice pool renders per
/// call), so a device asking for more frames than that never writes past
/// a buffer. A request that fits is one chunk, unchanged; a larger one
/// renders exactly like consecutive callbacks of the chunk sizes.
/// `slot` is the pattern playing; at each step boundary
/// `swapAtBoundary` returns the pattern to play from there, or nil.
private func sequencerRenderChunks(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    slot: inout UnsafeMutablePointer<SequencerPattern>,
    swapAtBoundary: () -> UnsafeMutablePointer<SequencerPattern>?,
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
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState?,
    chokeTargets: [Int],
    sumMask: [Bool]?
) {
    let ablPointer = UnsafeMutableAudioBufferListPointer(buffer)
    guard ablPointer.count >= 2 else { return }
    guard let leftPtr = ablPointer[0].mData?.assumingMemoryBound(to: Float.self),
          let rightPtr = ablPointer[1].mData?.assumingMemoryBound(to: Float.self)
    else { return }

    var chunkCap = min(Int(GDSP_MAX_FRAMES), masterL.count, masterR.count)
    for t in 0..<min(slot.pointee.tracks.count, trackBufL.count, trackBufR.count) {
        chunkCap = min(chunkCap, trackBufL[t].count, trackBufR[t].count)
    }
    guard chunkCap > 0 else { return }

    var done = 0
    while done < frameCount {
        let n = min(chunkCap, frameCount - done)
        sequencerRenderChunk(
            leftPtr: leftPtr + done, rightPtr: rightPtr + done, frameCount: n,
            position: &position, slot: &slot, swapAtBoundary: swapAtBoundary,
            streaming: streaming, currentStep: &currentStep,
            trackFX: &trackFX, lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
            modMonitor: modMonitor, trackDelays: &trackDelays, trackReverbs: &trackReverbs,
            masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
            trackBufL: &trackBufL, trackBufR: &trackBufR, masterL: &masterL, masterR: &masterR,
            meterState: meterState, lfoMonitor: lfoMonitor, chokeTargets: chokeTargets,
            sumMask: sumMask)
        done += n
    }
}

/// One chunk of at most the scratch-buffer length (see `sequencerRender`).
private func sequencerRenderChunk(
    leftPtr: UnsafeMutablePointer<Float>,
    rightPtr: UnsafeMutablePointer<Float>,
    frameCount: Int,
    position: inout SequencerPosition,
    slot: inout UnsafeMutablePointer<SequencerPattern>,
    swapAtBoundary: () -> UnsafeMutablePointer<SequencerPattern>?,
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
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState?,
    chokeTargets: [Int],
    sumMask: [Bool]?
) {
    // -- LFO pass: offsets for this block (mix targets need them before
    //    voice render, FX targets before pass 3) --
    accumulateLFOs(lfos: lfos, table: modTable, frameCount: frameCount, bpm: slot.pointee.bpm,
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
            position.step = (position.step + 1) % slot.pointee.stepCount
            position.stepsElapsed += 1

            // A new pattern plays from this boundary; its groove samples
            // are already computed for its tempo.
            if let next = swapAtBoundary() {
                slot = next
                position.stepSamples = SequencerPosition.stepSamples(bpm: slot.pointee.bpm)
                // The step advanced by the old length; a shorter new
                // pattern wraps it (unchanged when it fits).
                position.step %= slot.pointee.stepCount
            }

            currentStep = position.step
            let triggerFrame = samplesProcessed

            for trackIdx in 0..<slot.pointee.tracks.count {
                let track = slot.pointee.tracks[trackIdx]
                if !slot.pointee.isAudible(track) { continue }
                if !track.steps[position.step] { continue }

                // Every voice lives in the C++ pool. A track whose engine
                // does not stream has no setup and plays nothing.
                guard track.engine.streamKind != 0, let streaming else { continue }
                if trackIdx < chokeTargets.count, chokeTargets[trackIdx] >= 0 {
                    chokeTrack(chokeTargets[trackIdx], pattern: slot.pointee, streaming: streaming)
                }
                let offsetSamples = position.step < slot.pointee.grooveOffsetSamples.count
                    ? slot.pointee.grooveOffsetSamples[position.step] : 0
                triggerStreamed(track: track, trackIdx: trackIdx, step: position.step,
                                offset: triggerFrame + offsetSamples, streaming: streaming)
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
    computeMixRamps(pattern: slot.pointee, table: modTable, ramps: &mixRamps)

    // -- Pass 2: Clear track buffers and render the streamed voices --
    for t in 0..<slot.pointee.tracks.count {
        trackBufL[t].withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
        }
        trackBufR[t].withUnsafeMutableBufferPointer { buf in
            vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(frameCount))
        }
    }

    // Streamed voices (C++ pool) render with this block's mix ramps and
    // add into the track accumulators before the per-track FX.
    if let streaming {
        // gdsp_render reads GDSP_MAX_TRACKS rows; hand it the table only
        // when it has that many.
        let hasRows = modTable.trackCount >= Int(GDSP_MAX_TRACKS)
        streaming.render(frames: frameCount,
                         synthOffsets: hasRows ? modTable.synthBase() : nil,
                         offsetStride: hasRows ? modTable.stride : 0,
                         offsetEngines: hasRows ? modTable.synthEngines() : nil,
                         ramps: mixRamps)
        for t in 0..<min(slot.pointee.tracks.count, Int(GDSP_MAX_TRACKS)) {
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

    for t in 0..<min(slot.pointee.tracks.count, trackFX.count) {
        let trackMod = modTable.modulation(track: t)
        FXProcessor.process(
            left: &trackBufL[t], right: &trackBufR[t],
            count: frameCount, state: &trackFX[t],
            stepSamples: position.stepSamples,
            filter: filterBank, channel: t,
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

        // A masked track (offline export) keeps its post-FX audio in the
        // track buffers but stays out of the master sum. Live passes nil.
        if let sumMask, t < sumMask.count, !sumMask[t] { continue }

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
                        state: &masterFX, stepSamples: position.stepSamples,
                        filter: filterBank, channel: FilterBank.masterChannel)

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
