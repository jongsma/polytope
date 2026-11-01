import AVFoundation
import Foundation
import GroovyDSP

/// Offline export through the live render pipeline: the by-value
/// `sequencerRender` (the same passes, LFOs, mix ramps, choke groups with
/// the same-step rule `pattern.chokeLowerWins`, and solo as playback)
/// driven block by block with a private `ExportSnapshot`, so an export
/// sounds like the pattern does in Polytope and never touches the live
/// engine.
///
/// Every audible track plays, so an unselected track still chokes a
/// selected one; `sumMask` keeps only the selected tracks in the master
/// sum. Mix: the pipeline's master output (master FX, master bus, soft
/// clip). Stems: each selected track's post-FX buffer (`trackBufL/R`),
/// copied out after every block and soft clipped (`tanh(x) *
/// Const.softClipCeiling`, sample by sample, so the same as clipping the
/// finished stem); stems never pass the master.
///
/// Length `N = stepSamples(bpm) * steps * repetitions`, one continuous run
/// on the master clock (R9): a keep-running track shorter than `steps`
/// carries on across repetitions as in playback. A track longer than
/// `steps` is cut to `steps` (R10). The export sheet passes a LENGTH
/// choice (`ExportLength`), which is never shorter than the master length.
///
/// LOOP memory: a pass longer than `loopWarmUpCapSeconds` warms up once
/// and is not kept, so the peak is one recording of the export (at the
/// 10-minute Full cycle cap about 212 MB for the mix, about 1.27 GB for
/// six stems), up to double while `buffers()` hands it over.
///
/// Blocks are `blockSize` frames on one grid counted from the start of
/// the render, as callbacks of that size from Play would be, so the
/// per-block LFO values and mix ramps match playback.
///
/// - Dry (BYPASS FX, `snapshot.dry`): record `N` from cold; `tail` is
///   ignored.
/// - LOOP: warm up pass after pass, unrecorded, until the file is the
///   steady state of the loop, then record `N`. Each pass renders `N` and
///   goes back to the start (position `reset` + `armForStart`, synced LFOs
///   `phase = 0`, `lastGridCycles = 0`) keeping every DSP state, so a
///   delay or reverb tail longer than `N` builds up as it does in
///   playback. Warm-up ends once two consecutive passes match (max abs
///   difference of the mix, or of every stem, below `loopSteadyTolerance`)
///   or `loopWarmUpCapSeconds` of audio have been warmed up (at least one
///   pass); free LFOs and synced LFOs that do not fit `N` may never settle,
///   and the cap bounds them. Then restart and record. A pass's last block
///   ends at `N` and plays a pattern with every step off from the boundary
///   at `N`, so the step there is not triggered before the restart
///   triggers step 0. The first pass is on the block grid from Play; every
///   later pass (the recorded one included) is on the grid of playback's
///   second pass (its first block cut to `blockSize - N % blockSize`), so
///   with a tail shorter than `N` the file is the second pass of playback.
/// - RING OUT: record from cold; from the boundary at `N` on, the pattern
///   is a copy with every step off and rendering goes on until the tails
///   die. End rule, measured before the master bus (so a noise floor the
///   master adds, such as TAPE hiss, never holds the file open): let `L`
///   be the last rendered sample index at which any measured output is at
///   or above `ringOutFloor` (-60 dBFS), either channel. Mix: the sum of
///   the selected tracks' post-FX buffers (the masked sum, before master
///   FX, master bus and soft clip). Stems: every stem, as written; so
///   every stem of one export has the same length. Rendering stops once at least
///   `max(N, L + 1 + hold)` samples are rendered, i.e. the output has
///   stayed below the floor for `hold` and the pattern is over; the file
///   is that long, never longer than `N + ringOutCapSeconds *
///   Const.sampleRate`. If nothing ever reaches the floor the file is `N`
///   long. `hold` (`ringOutHold(_:pattern:)`) is 150 ms (`ringOutHold`)
///   plus the longest delay time and the longest reverb pre-delay among
///   the audible tracks whose delay / reverb is on with its send open, so
///   the file never ends in the quiet gap before an echo.
///
/// A final partial block renders a full block and keeps only what is
/// needed. Runs on any thread except the audio thread; allocates freely.
enum OfflineRender {
    static let blockSize = 512
    /// RING OUT: -60 dBFS.
    static let ringOutFloor: Float = 0.001
    /// RING OUT: how long the output must stay below the floor (150 ms),
    /// before the delay and pre-delay allowance (`ringOutHold(_:pattern:)`).
    static let ringOutHold = Const.sampleRate * 150 / 1000

    /// The RING OUT hold for an export: `ringOutHold` plus the longest
    /// active delay time and the longest active reverb pre-delay (delay /
    /// reverb on, send open) among `pattern`'s audible tracks, read from
    /// the snapshot's processors (the times they run at, BPM sync
    /// included).
    static func ringOutHold(_ snapshot: ExportSnapshot, pattern: SequencerPattern) -> Int {
        var delay = 0, predelay = 0
        for t in pattern.tracks.indices where pattern.isAudible(pattern.tracks[t]) {
            if t < snapshot.trackDelays.count {
                delay = max(delay, snapshot.trackDelays[t].longestDelaySamples)
            }
            if t < snapshot.trackReverbs.count {
                predelay = max(predelay, snapshot.trackReverbs[t].predelaySamples)
            }
        }
        return ringOutHold + delay + predelay
    }
    /// RING OUT: the hard limit past the pattern end.
    static let ringOutCapSeconds = 30
    /// LOOP: two consecutive warm-up passes within this (max abs
    /// difference) are the steady state.
    static let loopSteadyTolerance: Float = 0.001
    /// LOOP: the most audio the warm-up renders (at least one pass).
    static let loopWarmUpCapSeconds = 30

    enum Output { case mix, stems }

    /// `render(steps:)` for the export sheet's LENGTH choice:
    /// `ExportLength.steps(length, snapshot.pattern)` steps, REPEAT times,
    /// as one continuous run (R9).
    static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], length: ExportLengthChoice,
                       repetitions: Int, tail: ExportTail, output: Output) -> [StereoBuffer] {
        render(snapshot, trackIndices: trackIndices,
               steps: ExportLength.steps(length, snapshot.pattern),
               repetitions: repetitions, tail: tail, output: output)
    }

    /// Mix: one buffer named "mix". Stems: one buffer per selected track, in
    /// `trackIndices` order, named `pattern.tracks[i].name`.
    /// The snapshot is consumed (single use).
    static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], steps: Int,
                       repetitions: Int, tail: ExportTail, output: Output) -> [StereoBuffer] {
        let tracks = trackIndices.filter { $0 >= 0 && $0 < snapshot.pattern.tracks.count }
        let stepSamples = SequencerPosition.stepSamples(bpm: snapshot.pattern.bpm)
        let length = stepSamples * max(0, steps) * max(0, repetitions)

        guard !tracks.isEmpty, length > 0 else {
            switch output {
            case .mix:
                let silent = [Float](repeating: 0, count: length)
                return [StereoBuffer(left: silent, right: silent, name: "mix")]
            case .stems:
                return tracks.map {
                    StereoBuffer(left: [], right: [], name: snapshot.pattern.tracks[$0].name)
                }
            }
        }

        var pattern = snapshot.pattern
        // R10: a render shorter than the master length cuts every longer
        // track to `steps`.
        if steps < pattern.masterLength {
            pattern = pattern.clampingLengths(to: steps)
        }
        pattern.recomputeGrooveSamples(stepSamples: stepSamples)

        let pass = Pass(snapshot: snapshot, pattern: pattern, tracks: tracks, output: output)
        if snapshot.dry {
            pass.renderDry(length: length)
        } else {
            switch tail {
            case .loop: pass.renderLoop(length: length)
            case .ringOut: pass.renderRingOut(length: length)
            }
        }
        return pass.buffers()
    }

    /// One export's render state: the snapshot's DSP plus fresh voices,
    /// modulation table, mix ramps, throwaway monitors and scratch buffers.
    private final class Pass {
        let snapshot: ExportSnapshot
        let pattern: SequencerPattern
        let silent: SequencerPattern
        let tracks: [Int]
        let output: Output
        let sumMask: [Bool]

        var position = SequencerPosition()
        var playing: SequencerPattern
        var pendingPattern: SequencerPattern
        var needsSwap = false
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let modTable = ModOffsetTable(trackCount: Const.tracks.count)
        var mixRamps = [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count)
        let modMonitor = ModulationMonitorState()
        let meterState = MeterState()
        var trackBufL: [[Float]]
        var trackBufR: [[Float]]
        var masterL = [Float](repeating: 0, count: OfflineRender.blockSize)
        var masterR = [Float](repeating: 0, count: OfflineRender.blockSize)
        /// The pipeline's output (the mix) for one block.
        let outL: UnsafeMutablePointer<Float>
        let outR: UnsafeMutablePointer<Float>
        let ablRaw: UnsafeMutableRawPointer
        let abl: UnsafeMutablePointer<AudioBufferList>

        /// Samples rendered since the start (warm-up included); RING OUT's
        /// block grid and length.
        var rendered = 0
        /// Recorded output: one stereo pair for the mix, or one per stem.
        var recordedL: [[Float]]
        var recordedR: [[Float]]
        /// RING OUT: last recorded sample index at or above the floor.
        var lastLoud = -1
        /// RING OUT: the hold for this export (`OfflineRender.ringOutHold(_:pattern:)`).
        let hold: Int

        init(snapshot: ExportSnapshot, pattern: SequencerPattern, tracks: [Int], output: Output) {
            self.snapshot = snapshot
            self.pattern = pattern
            var silent = pattern
            for t in silent.tracks.indices {
                silent.tracks[t].steps = [Bool](repeating: false, count: silent.tracks[t].steps.count)
            }
            self.silent = silent
            hold = OfflineRender.ringOutHold(snapshot, pattern: pattern)
            self.tracks = tracks
            self.output = output
            var mask = [Bool](repeating: false, count: Const.tracks.count)
            for t in tracks where t < mask.count { mask[t] = true }
            sumMask = mask
            playing = pattern
            pendingPattern = silent
            let tc = Const.tracks.count
            trackBufL = (0..<tc).map { _ in [Float](repeating: 0, count: OfflineRender.blockSize) }
            trackBufR = (0..<tc).map { _ in [Float](repeating: 0, count: OfflineRender.blockSize) }
            let outputs = output == .mix ? 1 : tracks.count
            recordedL = [[Float]](repeating: [], count: outputs)
            recordedR = [[Float]](repeating: [], count: outputs)

            let frames = OfflineRender.blockSize
            outL = .allocate(capacity: frames)
            outL.initialize(repeating: 0, count: frames)
            outR = .allocate(capacity: frames)
            outR.initialize(repeating: 0, count: frames)
            // An AudioBufferList holds one AudioBuffer inline; room for two.
            let size = MemoryLayout<AudioBufferList>.size + MemoryLayout<AudioBuffer>.size
            ablRaw = .allocate(byteCount: size, alignment: MemoryLayout<AudioBufferList>.alignment)
            abl = ablRaw.bindMemory(to: AudioBufferList.self, capacity: 1)
            abl.pointee.mNumberBuffers = 2
            let buffers = UnsafeMutableAudioBufferListPointer(abl)
            let bytes = UInt32(frames * MemoryLayout<Float>.size)
            buffers[0] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(outL))
            buffers[1] = AudioBuffer(mNumberChannels: 1, mDataByteSize: bytes, mData: UnsafeMutableRawPointer(outR))

            for (t, setup) in snapshot.setups.enumerated() {
                streaming.publish(track: t, setup: setup)
            }
            // As `SequencerEngine.prepareTransport`: the first block hits
            // the step-0 boundary at its first sample.
            position.reset(bpm: pattern.bpm)
            position.armForStart()
        }

        deinit {
            outL.deinitialize(count: OfflineRender.blockSize)
            outL.deallocate()
            outR.deinitialize(count: OfflineRender.blockSize)
            outR.deallocate()
            ablRaw.deallocate()
        }

        // MARK: Modes

        func renderDry(length: Int) {
            while recordedCount < length {
                let n = OfflineRender.blockSize
                block(frames: n)
                record(count: min(n, length - recordedCount))
            }
        }

        func renderLoop(length: Int) {
            let cap = OfflineRender.loopWarmUpCapSeconds * Const.sampleRate
            // Playback's second pass starts this far into a block.
            let laterPhase = length % OfflineRender.blockSize
            var phase = 0
            var warmed = 0
            var previous: (l: [[Float]], r: [[Float]])?
            while true {
                loopPass(length: length, phase: phase, endsSilent: true)
                warmed += length
                restart()
                phase = laterPhase
                // Past the cap the pass ends warm-up whatever the compare
                // says, so stop before building `current`: a long pass (a
                // Full cycle) is then never copied (plan review 5).
                if warmed >= cap {
                    clearRecordings()
                    break
                }
                let current = (l: recordedL, r: recordedR)
                clearRecordings()
                if let previous, Self.maxDiff(previous, current) < OfflineRender.loopSteadyTolerance {
                    break
                }
                previous = current
            }
            loopPass(length: length, phase: phase, endsSilent: false)
        }

        /// Empty the recordings, keeping their capacity.
        func clearRecordings() {
            for i in recordedL.indices {
                recordedL[i].removeAll(keepingCapacity: true)
                recordedR[i].removeAll(keepingCapacity: true)
            }
        }

        /// One LOOP pass of `length`, recorded, its first block starting
        /// `phase` samples into the block grid. `endsSilent`: the last block
        /// ends at `length` and plays no step from the boundary there.
        func loopPass(length: Int, phase: Int, endsSilent: Bool) {
            var done = 0
            while done < length {
                let n = min(OfflineRender.blockSize - (phase + done) % OfflineRender.blockSize,
                            length - done)
                if endsSilent && done + n == length { swapToSilentAtNextBoundary() }
                block(frames: n)
                record(count: n)
                done += n
            }
        }

        static func maxDiff(_ a: (l: [[Float]], r: [[Float]]), _ b: (l: [[Float]], r: [[Float]])) -> Float {
            var d: Float = 0
            for (x, y) in zip(a.l + a.r, b.l + b.r) {
                guard x.count == y.count else { return .infinity }
                for j in x.indices { d = max(d, abs(x[j] - y[j])) }
            }
            return d
        }

        func renderRingOut(length: Int) {
            let cap = length + OfflineRender.ringOutCapSeconds * Const.sampleRate
            while true {
                let n = OfflineRender.blockSize
                // The block that reaches N plays the boundary at N: no new hits from there.
                if rendered < length && rendered + n >= length { swapToSilentAtNextBoundary() }
                block(frames: n)
                record(count: n, trackLoud: true)
                if rendered >= cap || rendered >= ringOutEnd(length: length) { break }
            }
            let end = min(ringOutEnd(length: length), cap)
            for i in recordedL.indices {
                recordedL[i].removeSubrange(min(end, recordedL[i].count)...)
                recordedR[i].removeSubrange(min(end, recordedR[i].count)...)
            }
        }

        /// The RING OUT file length before the cap (see `OfflineRender`).
        func ringOutEnd(length: Int) -> Int {
            lastLoud < 0 ? length : max(length, lastLoud + 1 + hold)
        }

        func buffers() -> [StereoBuffer] {
            switch output {
            case .mix:
                return [StereoBuffer(left: recordedL[0], right: recordedR[0], name: "mix")]
            case .stems:
                return tracks.indices.map {
                    StereoBuffer(left: recordedL[$0], right: recordedR[$0],
                                 name: pattern.tracks[tracks[$0]].name)
                }
            }
        }

        // MARK: Steps

        var recordedCount: Int { recordedL[0].count }

        /// From the next step boundary on, play the pattern with every step
        /// off. Called before the block that reaches `N`; that block holds
        /// no earlier boundary because a step (2205 samples at 300 BPM, the
        /// fastest tempo) is longer than a block.
        func swapToSilentAtNextBoundary() {
            pendingPattern = silent
            needsSwap = true
        }

        /// LOOP: back to the start as at Play, keeping every DSP state.
        func restart() {
            needsSwap = false
            playing = pattern
            position.reset(bpm: pattern.bpm)
            position.armForStart()
            for lfo in snapshot.lfos where lfo.rateMode == .sync {
                lfo.phase = 0
                lfo.lastGridCycles = 0
            }
        }

        /// One block through the live pipeline, into `outL` / `outR`.
        func block(frames: Int) {
            renderInto(abl, frames: frames)
            rendered += frames
        }

        private func renderInto(_ bufferList: UnsafeMutablePointer<AudioBufferList>, frames: Int) {
            sequencerRender(
                buffer: bufferList,
                frameCount: frames,
                position: &position,
                pattern: &playing,
                pendingPattern: pendingPattern,
                needsSwap: &needsSwap,
                streaming: streaming,
                trackFX: &snapshot.trackFX,
                lfos: snapshot.lfos,
                modTable: modTable,
                mixRamps: &mixRamps,
                modMonitor: modMonitor,
                trackDelays: &snapshot.trackDelays,
                trackReverbs: &snapshot.trackReverbs,
                masterFX: &snapshot.masterFX,
                filterBank: snapshot.filterBank,
                masterBusChain: snapshot.masterBusChain,
                trackBufL: &trackBufL,
                trackBufR: &trackBufR,
                masterL: &masterL,
                masterR: &masterR,
                meterState: meterState,
                lfoMonitor: nil,
                sumMask: sumMask)
        }

        /// Append the first `count` frames of the block just rendered.
        /// `trackLoud`: note the last sample at or above the RING OUT floor,
        /// measured before the master bus (see `OfflineRender`).
        func record(count: Int, trackLoud: Bool = false) {
            let start = recordedCount
            switch output {
            case .mix:
                recordedL[0] += UnsafeBufferPointer(start: outL, count: count)
                recordedR[0] += UnsafeBufferPointer(start: outR, count: count)
            case .stems:
                for (i, t) in tracks.enumerated() {
                    recordedL[i] += trackBufL[t][0..<count].lazy.map { tanh($0) * Const.softClipCeiling }
                    recordedR[i] += trackBufR[t][0..<count].lazy.map { tanh($0) * Const.softClipCeiling }
                }
            }
            guard trackLoud else { return }
            let floor = OfflineRender.ringOutFloor
            switch output {
            case .mix:
                // The masked sum: the selected tracks' post-FX buffers.
                for j in stride(from: count - 1, through: max(0, lastLoud + 1 - start), by: -1) {
                    var l: Float = 0, r: Float = 0
                    for t in tracks {
                        l += trackBufL[t][j]
                        r += trackBufR[t][j]
                    }
                    if abs(l) >= floor || abs(r) >= floor {
                        lastLoud = max(lastLoud, start + j)
                        break
                    }
                }
            case .stems:
                for i in recordedL.indices {
                    for j in stride(from: start + count - 1, through: max(start, lastLoud + 1), by: -1)
                    where abs(recordedL[i][j]) >= floor || abs(recordedR[i][j]) >= floor {
                        lastLoud = max(lastLoud, j)
                        break
                    }
                }
            }
        }
    }
}
