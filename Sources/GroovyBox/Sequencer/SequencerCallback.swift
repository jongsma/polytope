import AVFoundation
import Foundation
import Accelerate
import GroovyDSP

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

/// The mix ramps a block ending where `table` was taken leaves for the
/// next one (Play from a song row, S6): every track active, ending on
/// its modulated gain / pan / spread (the knob gain and no pan delta for
/// an unmodulated track, which `computeMixRamps` then lets go to the
/// inactive path at once). UI thread, quiescent.
func primedMixRamps(pattern: SequencerPattern, table: ModOffsetTable, count: Int) -> [TrackMixRamp] {
    var ramps = [TrackMixRamp](repeating: TrackMixRamp(), count: count)
    computeMixRamps(pattern: pattern, table: table, ramps: &ramps)
    for t in 0..<min(pattern.tracks.count, count) where !ramps[t].active {
        let g = pattern.tracks[t].gain
        ramps[t] = TrackMixRamp(active: true, gain0: g, gain1: g)
    }
    return ramps
}

// MARK: - LFO pass

/// Tick every LFO (phase advances even when disabled so toggling on
/// doesn't snap) and accumulate each switched-on route of each enabled
/// LFO into `table`, which is zeroed first. Reads only the config each
/// `tick` adopted (`runtime.current`), in place: no observed `LFO` field,
/// and no copy of the config or its routes array lives past this call
/// (protection window). Allocation-free.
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
        let config = lfos[i].runtime.current
        guard config.pointee.enabled else { continue }
        let polarity = config.pointee.polarity
        for r in 0..<config.pointee.routes.count {
            let route = config.pointee.routes[r]
            // A muted binding (switched off in the LFO window) adds nothing.
            guard route.enabled, route.amount != 0 else { continue }
            if route.kind == .synth {
                // Slot resolved on the main thread; -1 = the track's engine
                // lacks the key (or is not streamed): inactive, no effect.
                // The row is tagged with the engine the slot indexes
                // (ruling J); the voice pool applies it to that engine only.
                if route.synthSlot >= 0 {
                    table.addSynth(polarity.contribution(output: output, amount: route.amount),
                                   track: route.trackIndex, slot: route.synthSlot,
                                   engine: route.synthEngine)
                }
            } else {
                table.add(polarity.contribution(output: output, amount: route.amount),
                          track: route.trackIndex, target: route.kind)
            }
        }
    }
}

// MARK: - Streamed triggers (pass 1 helpers)

/// Choke the group of `trackIdx`, whose hit starts at `offset`: fade
/// every other track in `group` whose engine streams (an unstreamed track
/// has no voices), muted or solo-silenced or not, from the hit's sample.
/// Both play (`chokeLowerWins` off): voices that start at or after
/// `offset` in this block (a same-step hit) are spared. Lower track wins:
/// nothing is spared, so a lower track's choke, queued after the upper
/// track's trigger at the same offset, cuts that hit, while the upper
/// track's choke comes before the lower trigger exists.
private func chokeGroup(of trackIdx: Int, group: Int, offset: Int,
                        pattern: UnsafeMutablePointer<SequencerPattern>,
                        streaming: StreamingVoices) {
    let spare = !pattern.pointee.chokeLowerWins
    for u in 0..<pattern.pointee.tracks.count where u != trackIdx {
        guard pattern.pointee.tracks[u].chokeGroup == group,
              pattern.pointee.tracks[u].engine.streamKind != 0 else { continue }
        streaming.addChoke(track: u, offset: offset, spareSameOffset: spare)
    }
}

/// Queue the step's trigger(s) for a streamed track: one per active stem
/// on multi-stem tracks (stem B plays the drifted params), else one. The
/// rhythm (stems, velocity, note index) comes from bank row
/// `pattern.pointee.patterns[bank].tracks[trackIdx]`, the kit (engine,
/// gain, pan, spread) from `pattern.pointee.tracks[trackIdx]`; both read in
/// place (no `TrackState` / `TrackRhythm` copy; protection window).
private func triggerStreamed(pattern: UnsafeMutablePointer<SequencerPattern>, bank: Int,
                             trackIdx: Int, step: Int, offset: Int,
                             streaming: StreamingVoices) {
    // Note indices are resolved when a row is stored and at publish (A7);
    // a row without them resolves the name here.
    var noteIndex = -1
    if pattern.pointee.tracks[trackIdx].engine.isTonal {
        if step < pattern.pointee.patterns[bank].tracks[trackIdx].publishedNoteIndices.count {
            noteIndex = pattern.pointee.patterns[bank].tracks[trackIdx].publishedNoteIndices[step]
        } else {
            noteIndex = StreamedEngines.resolveNoteIndex(
                pattern.pointee.patterns[bank].tracks[trackIdx].notes[step])
        }
    }
    let velocity = pattern.pointee.patterns[bank].tracks[trackIdx].velocities[step]
    let gain = pattern.pointee.tracks[trackIdx].gain
    // The stem bindings are array references that die with this call,
    // before the next `takeNewest()` (protection window).
    if let stemA = pattern.pointee.patterns[bank].tracks[trackIdx].stemA,
       let stemB = pattern.pointee.patterns[bank].tracks[trackIdx].stemB {
        let spread = pattern.pointee.tracks[trackIdx].panSpread
        if step < stemA.count && stemA[step] {
            streaming.addTrigger(track: trackIdx, offset: offset, noteIndex: noteIndex,
                                 velocity: velocity, gain: gain, pan: -spread,
                                 panRole: -1, stemB: 0)
        }
        if step < stemB.count && stemB[step] {
            streaming.addTrigger(track: trackIdx, offset: offset, noteIndex: noteIndex,
                                 velocity: velocity, gain: gain, pan: spread,
                                 panRole: 1, stemB: 1)
        }
    } else {
        streaming.addTrigger(track: trackIdx, offset: offset, noteIndex: noteIndex,
                             velocity: velocity, gain: gain,
                             pan: pattern.pointee.tracks[trackIdx].pan,
                             panRole: 0, stemB: 0)
    }
}

// MARK: - Main Pipeline

/// The live render callback body (`SequencerEngine.renderBlock`).
/// Renders `frameCount` frames into the stereo `buffer`, playing the
/// pattern `patterns` hands over: the slot it last adopted, and the
/// newest publish from the next step boundary on (`takeNewest`). The slot
/// is rendered in place (never copied or written); the UI releases old
/// slot contents when it overwrites them. No lock, allocation, free or
/// dispatch.
func sequencerRender(
    buffer: UnsafeMutablePointer<AudioBufferList>,
    frameCount: Int,
    position: inout SequencerPosition,
    patterns: PatternHandoff,
    streaming: StreamingVoices?,
    trackFX: inout [FXState],
    lfos: [LFO],                          // class instances; mutate via reference, no inout needed
    modTable: ModOffsetTable,
    mixRamps: inout [TrackMixRamp],
    modMonitor: ModulationMonitorState,
    trackDelays: [DelayProcessor],
    trackReverbs: [ReverbProcessor],
    masterFX: inout FXState,
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState?
) {
    var slot = patterns.current
    sequencerRenderChunks(
        buffer: buffer, frameCount: frameCount, position: &position, slot: &slot,
        swapAtBoundary: { patterns.takeNewest() },
        streaming: streaming,
        trackFX: &trackFX, lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
        modMonitor: modMonitor, trackDelays: trackDelays, trackReverbs: trackReverbs,
        masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
        trackBufL: &trackBufL, trackBufR: &trackBufR, masterL: &masterL, masterR: &masterR,
        meterState: meterState, lfoMonitor: lfoMonitor, sumMask: nil)
}

/// The render body with a by-value pending pattern and a swap flag, for
/// tests and tools that drive the pipeline without a `PatternHandoff`:
/// at a step boundary with `needsSwap` set, `pattern` becomes
/// `pendingPattern` (copied, with its groove samples computed here, which
/// allocates). Same output as the live path for the same patterns.
/// The callback plays the bank, so on entry a `pattern` whose `tracks`
/// changed since its last `preparePublished` (`bankStale`) is prepared
/// again here (allocates: test and export path only; the live path only
/// ever sees prepared publishes).
///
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
    trackFX: inout [FXState],
    lfos: [LFO],                          // class instances; mutate via reference, no inout needed
    modTable: ModOffsetTable,
    mixRamps: inout [TrackMixRamp],
    modMonitor: ModulationMonitorState,
    trackDelays: [DelayProcessor],
    trackReverbs: [ReverbProcessor],
    masterFX: inout FXState,
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState? = nil,
    sumMask: [Bool]? = nil
) {
    if pattern.bankStale {
        pattern.preparePublished(stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm))
    }
    withUnsafeMutablePointer(to: &pattern) { p in
        var slot = p
        sequencerRenderChunks(
            buffer: buffer, frameCount: frameCount, position: &position, slot: &slot,
            swapAtBoundary: {
                guard needsSwap else { return nil }
                p.pointee = pendingPattern
                needsSwap = false
                p.pointee.preparePublished(
                    stepSamples: SequencerPosition.stepSamples(bpm: p.pointee.bpm))
                return p
            },
            streaming: streaming,
            trackFX: &trackFX, lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
            modMonitor: modMonitor, trackDelays: trackDelays, trackReverbs: trackReverbs,
            masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
            trackBufL: &trackBufL, trackBufR: &trackBufR, masterL: &masterL, masterR: &masterR,
            meterState: meterState, lfoMonitor: lfoMonitor, sumMask: sumMask)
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
    trackFX: inout [FXState],
    lfos: [LFO],                          // class instances; mutate via reference, no inout needed
    modTable: ModOffsetTable,
    mixRamps: inout [TrackMixRamp],
    modMonitor: ModulationMonitorState,
    trackDelays: [DelayProcessor],
    trackReverbs: [ReverbProcessor],
    masterFX: inout FXState,
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState?,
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
            streaming: streaming,
            trackFX: &trackFX, lfos: lfos, modTable: modTable, mixRamps: &mixRamps,
            modMonitor: modMonitor, trackDelays: trackDelays, trackReverbs: trackReverbs,
            masterFX: &masterFX, filterBank: filterBank, masterBusChain: masterBusChain,
            trackBufL: &trackBufL, trackBufR: &trackBufR, masterL: &masterL, masterR: &masterR,
            meterState: meterState, lfoMonitor: lfoMonitor, sumMask: sumMask)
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
    trackFX: inout [FXState],
    lfos: [LFO],                          // class instances; mutate via reference, no inout needed
    modTable: ModOffsetTable,
    mixRamps: inout [TrackMixRamp],
    modMonitor: ModulationMonitorState,
    trackDelays: [DelayProcessor],
    trackReverbs: [ReverbProcessor],
    masterFX: inout FXState,
    filterBank: FilterBank,
    masterBusChain: MasterBusChain,
    trackBufL: inout [[Float]],
    trackBufR: inout [[Float]],
    masterL: inout [Float],
    masterR: inout [Float],
    meterState: MeterState,
    lfoMonitor: LFOMonitorState?,
    sumMask: [Bool]?
) {
    // -- LFO pass: offsets for this block (mix targets need them before
    //    voice render, FX targets before pass 3) --
    accumulateLFOs(lfos: lfos, table: modTable, frameCount: frameCount, bpm: slot.pointee.bpm,
                   gridSteps: position.gridSteps(afterFrames: frameCount))

    // -- Pass 1: Step boundaries and voice triggering --
    streaming?.beginBlock()
    // Tracks whose hits start an envelope (ruling 3); 0 queues no ENV event.
    let envMask = streaming?.envelopeTriggerMask ?? 0
    var samplesProcessed = 0
    while samplesProcessed < frameCount {
        let samplesUntilBoundary = position.stepSamples - position.sampleInStep
        let samplesThisSegment = min(samplesUntilBoundary, frameCount - samplesProcessed)

        position.sampleInStep += samplesThisSegment
        samplesProcessed += samplesThisSegment

        if position.sampleInStep >= position.stepSamples {
            position.sampleInStep = 0
            position.stepsElapsed += 1

            // A new pattern plays from this boundary; its groove samples
            // and master length are already computed at publish.
            if let next = swapAtBoundary() {
                slot = next
                position.stepSamples = SequencerPosition.stepSamples(bpm: slot.pointee.bpm)
                // The playing row keeps its identity under edits (S2):
                // re-find it by id; when it is gone, the stale index names
                // the row that took its place.
                if position.songActive {
                    let found = songRowIndex(slot: slot, id: position.songRowID)
                    if found >= 0 { position.songRowIndex = found }
                }
            }

            // A load while playing (R13 revised): the loaded selected
            // pattern plays from this boundary; the pattern-local clock
            // keeps running (no `patternStart` change). A load in SONG
            // mode with rows enters the song at its start row (S8); a load
            // in PATTERN mode leaves a playing song at once, the loaded
            // pattern from its step 1 (S18).
            let playNowGeneration = slot.pointee.playNowGeneration
            if playNowGeneration != position.playNowGeneration {
                position.playNowGeneration = playNowGeneration
                if slot.pointee.songMode && !slot.pointee.song.rows.isEmpty {
                    let start = songRowIndex(slot: slot, id: slot.pointee.songStartRowID)
                    position.enterSong(slot: slot, atRow: max(0, start))
                } else {
                    position.pattern = min(max(slot.pointee.playNowPattern, 0),
                                           max(0, slot.pointee.patterns.count - 1))
                    if position.songActive {
                        position.songActive = false
                        position.songEnded = false
                        position.rowMuteMask = 0
                        position.patternStart = position.stepsElapsed
                    }
                }
            }

            // The end-of-pass decision (R14, song mode): at the playing
            // pattern's wrap a queued pattern, the next pass or row of the
            // song, or a mode switch starts here.
            advanceAtWrap(slot: slot, position: &position)
            // The playing pattern's bank row. Indexed through the pointer
            // every time: a local binding of `patterns` would retain the
            // array on the audio thread.
            let bankCount = slot.pointee.patterns.count
            guard bankCount > 0 else { continue }
            let p = min(max(position.pattern, 0), bankCount - 1)

            // One master clock (R2), local to the playing pattern (R4): the
            // master step, every track's step and the groove index derive
            // from `stepsElapsed - patternStart`, so a length change never
            // leaves a step past the end and a pattern always starts on
            // its step 1. Synced LFOs keep the global `stepsElapsed`.
            let local = position.localElapsed
            position.step = local % max(1, slot.pointee.patterns[p].publishedMasterLength)
            let triggerFrame = samplesProcessed
            // Groove follows time, not the master step (plan review 2).
            let grooveIndex = local % Const.maxSteps
            let offsetSamples = grooveIndex < slot.pointee.grooveOffsetSamples.count
                ? slot.pointee.grooveOffsetSamples[grooveIndex] : 0

            // After the song's last row nothing triggers, not even the
            // PASS event; the clock runs on and tails ring until Stop (S7).
            if position.songEnded { continue }

            // A master pass starts (A8), also at a pattern start: the pool
            // restarts its per-hit seed counters before this step's
            // triggers, through the same queue, so the previous pass's last
            // hits (even in this block) keep their seeds. Every pass plays
            // the same noise.
            if position.step == 0, let streaming {
                streaming.addPassStart(offset: triggerFrame + offsetSamples)
            }

            // Rhythm fields are read in place from the bank row, kit fields
            // from the slot's tracks: no `TrackState` / `TrackRhythm` copy,
            // so nothing taken from a slot outlives the next `takeNewest()`
            // (protection window).
            let trackCount = min(slot.pointee.tracks.count, slot.pointee.patterns[p].tracks.count)
            for trackIdx in 0..<trackCount {
                let s = SequencerPattern.trackStep(
                    length: slot.pointee.patterns[p].tracks[trackIdx].length,
                    resetAtMaster: slot.pointee.patterns[p].tracks[trackIdx].resetAtMaster,
                    masterStep: position.step,
                    stepsElapsed: local)
                if s < 0 || s >= slot.pointee.patterns[p].tracks[trackIdx].steps.count
                    || !slot.pointee.patterns[p].tracks[trackIdx].steps[s] { continue }
                let offset = triggerFrame + offsetSamples

                // Envelope trigger (ruling 4): before the audibility check,
                // so a muted or solo-silenced track still fires its
                // envelopes; once per hit step (steps[s] is the OR of both
                // stems), whether or not the engine streams.
                if envMask & (Int32(1) << Int32(trackIdx)) != 0, let streaming {
                    streaming.addEnvTrigger(track: trackIdx, step: s, offset: offset,
                                            velocity: slot.pointee.patterns[p].tracks[trackIdx].velocities[s],
                                            stepSamples: position.stepSamples, pattern: p)
                }

                // Mixer mute / solo, then the playing song row's mutes
                // (0 outside a song): new hits stop, tails ring on.
                if !slot.pointee.isAudible(trackIndex: trackIdx)
                    || position.rowMuteMask & (1 << trackIdx) != 0 { continue }

                // Every voice lives in the C++ pool. A track whose engine
                // does not stream has no setup and plays nothing.
                guard slot.pointee.tracks[trackIdx].engine.streamKind != 0,
                      let streaming else { continue }
                // Per track: its chokes, then its trigger (queue order is
                // what the same-step rule relies on).
                let group = slot.pointee.tracks[trackIdx].chokeGroup
                if group > 0 {
                    chokeGroup(of: trackIdx, group: group, offset: offset,
                               pattern: slot, streaming: streaming)
                }
                // MONO: a self-choke right before the track's own
                // trigger(s), so the previous hit fades over the choke fade
                // from this hit's sample. Not sparing: the new voice (both
                // stems of a two-stem step) does not exist yet when the
                // choke runs, so it is never touched. Grooves delay a step
                // by less than one step, so hits keep their order and MONO
                // cuts the hit that sounds earlier when the later-sounding
                // hit starts. The self-choke takes one slot of the shared
                // event queue (`hitCapacity`); MONO off queues nothing.
                if slot.pointee.tracks[trackIdx].mono {
                    streaming.addChoke(track: trackIdx, offset: offset, spareSameOffset: false)
                }
                triggerStreamed(pattern: slot, bank: p, trackIdx: trackIdx, step: s,
                                offset: offset, streaming: streaming)
            }
        }
    }

    // Envelopes (C++): merge the deferred events and fill this block's
    // level buffers before the mix ramps and the voice render read them.
    streaming?.prepareBlock(frames: frameCount)

    // Halo snapshot: the LFO-only table, plus every envelope route's held
    // peak (ruling 12); then the envelopes' block-rate FX routes join the
    // table (ruling 11) before the mix ramps and pass 3 read it. The
    // filter and synth routes stay out of the table: C++ follows them per
    // sub-block.
    modMonitor.publish(from: modTable)
    if let streaming {
        modMonitor.addEnvelopes(from: streaming)
        modTable.addEnvelopeFX(from: streaming)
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
            modulation: trackMod.hasAnyOffset ? trackMod : nil,
            envelopes: streaming, track: t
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
