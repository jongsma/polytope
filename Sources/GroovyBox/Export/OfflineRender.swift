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
/// clip). Stems: each selected track's post-FX buffer (`trackBuffers`),
/// copied out after every block and soft clipped with the mix's soft clip
/// (`gdsp_soft_clip`: the portable tanh times `Const.softClipCeiling`,
/// sample by sample, so the same as clipping the finished stem; equal to
/// `PortableTanh.tanh` in Swift); stems never pass the master.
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
///   `phase = 0`, `lastGridCycles = 0`, every LFO's sample-and-hold
///   rewound to bar 1's draws) keeping every DSP state, so a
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
///   Every pass starts at master step 0, where the callback queues a
///   `GDSP_EVENT_PASS` that restarts the per-hit seed counters (A8), as
///   in playback: every pass, the file included, plays the same noise.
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
///
/// Progress (`render(..., progress:)`): after every block the render
/// reports frames done against a budget (`ExportProgress`). Dry: `N`.
/// LOOP: `N * max(1, ceil(cap / N))` warm-up frames (cap =
/// `loopWarmUpCapSeconds`) plus `N` recorded; warm-up reports frames
/// rendered, the recorded pass the warm-up budget plus its own frames, so
/// an early steady state jumps to the warm-up budget. RING OUT: `N +
/// ringOutCapSeconds`, frames rendered. Every mode reports the full budget
/// at the end. Before every block the render checks `isCancelled` and, if
/// set, stops and returns `nil`. Progress never changes what is rendered.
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
            if t < snapshot.fxChain.delays.count {
                delay = max(delay, snapshot.fxChain.delays[t].longestDelaySamples)
            }
            if t < snapshot.fxChain.reverbs.count {
                predelay = max(predelay, snapshot.fxChain.reverbs[t].predelaySamples)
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

    /// RING OUT priming (filter follow-ups C1): block 0's LFO offsets,
    /// accumulated on `exportCopy()` copies of `lfos` (the export's own LFOs
    /// are not advanced), with block 0's frame count, BPM and grid position.
    static func blockZeroModulation(lfos: [LFO], bpm: Double, gridSteps: Double,
                                    frames: Int) -> ModOffsetTable {
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        accumulateLFOs(lfos: lfos.map { $0.exportCopy() }, table: table, frameCount: frames, bpm: bpm,
                       gridSteps: gridSteps)
        return table
    }

    /// The tracks whose filter an envelope with a TRIGGER (a track or selected hits) moves (an FX
    /// route on one of the four filter targets): RING OUT arms them to prime
    /// on their first sub-block (plan ruling 18).
    static func envelopeFilterTracks(_ configs: [GDSPEnvConfig]) -> Set<Int> {
        let filterTargets: Set<Int32> = [Int32(GDSP_MODTARGET_FILTER_FREQ), Int32(GDSP_MODTARGET_FILTER_RES),
                                         Int32(GDSP_MODTARGET_FILTER_DRIVE), Int32(GDSP_MODTARGET_FILTER_BASS)]
        var out = Set<Int>()
        for c in configs where c.hasTrigger {
            let routes = withUnsafeBytes(of: c.routes) { Array($0.bindMemory(to: GDSPEnvRoute.self)) }
            for r in routes.prefix(Int(max(0, min(c.routeCount, Int32(GDSP_ENV_ROUTES)))))
            where r.dest == Int32(GDSP_ENV_DEST_FX) && filterTargets.contains(r.slot) && r.amount != 0 {
                out.insert(Int(r.track))
            }
        }
        return out
    }

    /// Re-primes every track channel of the snapshot's filter bank to its
    /// block-0 targets (`modulation`, nil for a row with no offset, as the
    /// callback passes it), so block 0 starts on the modulated cutoff with
    /// no ramp. A channel in `armed` (an envelope moves its filter) is
    /// armed instead: it primes itself to the targets of the first
    /// sub-block it processes, envelopes included (ruling 18). The master
    /// channel (no LFO path) keeps the snapshot's prime.
    static func primeTrackFilters(_ snapshot: ExportSnapshot, modulation: ModOffsetTable,
                                  armed: Set<Int> = []) {
        snapshot.filterBank.primeTracks(controls: snapshot.fxChain.trackControls, modulation: modulation,
                                        armed: armed)
    }

    /// `render(steps:)` for the export sheet's LENGTH choice:
    /// `ExportLength.steps(length, snapshot.pattern)` steps, REPEAT times,
    /// as one continuous run (R9).
    static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], length: ExportLengthChoice,
                       repetitions: Int, tail: ExportTail, output: Output) -> [StereoBuffer] {
        render(snapshot, trackIndices: trackIndices, length: length, repetitions: repetitions,
               tail: tail, output: output, progress: nil) ?? []
    }

    /// As `render(_:trackIndices:length:repetitions:tail:output:)`, reporting
    /// to `progress`; `nil` when the export was cancelled.
    static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], length: ExportLengthChoice,
                       repetitions: Int, tail: ExportTail, output: Output,
                       progress: ExportProgress?) -> [StereoBuffer]? {
        render(snapshot, trackIndices: trackIndices,
               steps: ExportLength.steps(length, snapshot.pattern),
               repetitions: repetitions, tail: tail, output: output, progress: progress)
    }

    /// Mix: one buffer named "mix". Stems: one buffer per selected track, in
    /// `trackIndices` order, named `pattern.tracks[i].name`.
    /// The snapshot is consumed (single use).
    static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], steps: Int,
                       repetitions: Int, tail: ExportTail, output: Output) -> [StereoBuffer] {
        render(snapshot, trackIndices: trackIndices, steps: steps, repetitions: repetitions,
               tail: tail, output: output, progress: nil) ?? []
    }

    /// As `render(_:trackIndices:steps:repetitions:tail:output:)`, reporting
    /// to `progress`; `nil` when the export was cancelled.
    static func render(_ snapshot: ExportSnapshot, trackIndices: [Int], steps: Int,
                       repetitions: Int, tail: ExportTail, output: Output,
                       progress: ExportProgress?) -> [StereoBuffer]? {
        if progress?.isCancelled == true { return nil }
        let tracks = trackIndices.filter { $0 >= 0 && $0 < snapshot.pattern.tracks.count }
        let stepSamples = SequencerPosition.stepSamples(bpm: snapshot.pattern.bpm)
        let length = stepSamples * max(0, steps) * max(0, repetitions)

        guard !tracks.isEmpty, length > 0 else {
            progress?.report(rendered: 1, of: 1)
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
        // The selected pattern only (R13): whatever queue the snapshot
        // carries, no derived pattern (clamped, LOOP's passes, RING OUT's
        // silent tail) ever switches.
        pattern.queuedPattern = -1
        // R10: a render shorter than the master length cuts every longer
        // track to `steps`.
        if steps < pattern.masterLength {
            pattern = pattern.clampingLengths(to: steps)
        }
        pattern.preparePublished(stepSamples: stepSamples)

        let pass = Pass(snapshot: snapshot, pattern: pattern, tracks: tracks, output: output,
                        stepSamples: stepSamples, progress: progress)
        if snapshot.dry {
            pass.total = length
            pass.renderDry(length: length)
        } else {
            switch tail {
            case .loop:
                pass.total = Pass.loopWarmUpBudget(length: length) + length
                pass.renderLoop(length: length)
            case .ringOut:
                pass.total = length + OfflineRender.ringOutCapSeconds * Const.sampleRate
                // Start every track filter on block 0's modulated targets, so
                // a FREQ LFO does not ramp from the unmodulated knob over
                // block 0; a filter an envelope moves is armed to prime on
                // its first sub-block. LOOP keeps the snapshot's prime (its warm-up makes
                // block 0 moot); the master filter has no LFO path.
                let frames = OfflineRender.blockSize
                let modulation = blockZeroModulation(
                    lfos: snapshot.lfos, bpm: pattern.bpm,
                    gridSteps: pass.position.gridSteps(afterFrames: frames), frames: frames)
                primeTrackFilters(snapshot, modulation: modulation,
                                  armed: envelopeFilterTracks(snapshot.envelopes))
                pass.renderRingOut(length: length)
            }
        }
        if pass.cancelled { return nil }
        pass.reportProgress(pass.total)
        return pass.buffers()
    }

    /// The song export (S13): the snapshot's song from row 00, as Play in
    /// SONG mode from row 00 plays it. The pattern is the snapshot's with
    /// `songMode` on, `song.loop` off and the queue dropped; the position
    /// is `reset`, `enterSong(atRow: 0)`, `armForStart(atStep: 0)`, as
    /// `SequencerEngine.placeSongStart` does. Length `N =
    /// SongTiming.totalSamples`. Always RING OUT (the ring-out loop above,
    /// with its block-0 filter prime): the callback itself goes silent at
    /// the song end, so no silent pattern is swapped in. Dry (BYPASS FX)
    /// records `N`. Progress budget: RING OUT `N + ringOutCapSeconds`, dry
    /// `N`. The recordings are reserved at their largest size up front, so
    /// they never grow by copying, and are moved out to the caller with no
    /// copy (S17). An empty song (or no track) renders nothing: an empty
    /// mix, or empty stems; so does a song past the 30-minute cap
    /// (`ExportLength.songAvailable`), which the sheet never offers, so
    /// no caller can reserve or render past it. Mix: one buffer "mix";
    /// stems: one per selected track, as `render`. The snapshot is
    /// consumed (single use).
    static func renderSong(_ snapshot: ExportSnapshot, trackIndices: [Int], output: Output,
                           progress: ExportProgress?) -> [StereoBuffer]? {
        if progress?.isCancelled == true { return nil }
        let tracks = trackIndices.filter { $0 >= 0 && $0 < snapshot.pattern.tracks.count }
        var pattern = snapshot.pattern
        pattern.queuedPattern = -1
        pattern.songMode = true
        pattern.song.loop = false
        let stepSamples = SequencerPosition.stepSamples(bpm: pattern.bpm)
        pattern.preparePublished(stepSamples: stepSamples)
        let length = pattern.songTotalSamples

        guard !tracks.isEmpty, length > 0, !pattern.song.rows.isEmpty,
              ExportLength.songAvailable(totalSamples: length) else {
            progress?.report(rendered: 1, of: 1)
            switch output {
            case .mix: return [StereoBuffer(left: [], right: [], name: "mix")]
            case .stems:
                return tracks.map { StereoBuffer(left: [], right: [], name: snapshot.pattern.tracks[$0].name) }
            }
        }

        let pass = Pass(snapshot: snapshot, pattern: pattern, tracks: tracks, output: output,
                        stepSamples: stepSamples, progress: progress, song: true)
        if snapshot.dry {
            pass.total = length
            pass.reserveRecordings(length)
            pass.renderDry(length: length)
        } else {
            pass.total = length + OfflineRender.ringOutCapSeconds * Const.sampleRate
            // The ring-out loop records whole blocks up to the cap.
            pass.reserveRecordings(pass.total + OfflineRender.blockSize)
            let frames = OfflineRender.blockSize
            let modulation = blockZeroModulation(
                lfos: snapshot.lfos, bpm: pattern.bpm,
                gridSteps: pass.position.gridSteps(afterFrames: frames), frames: frames)
            primeTrackFilters(snapshot, modulation: modulation,
                              armed: envelopeFilterTracks(snapshot.envelopes))
            pass.renderRingOut(length: length, silentTail: false)
        }
        if pass.cancelled { return nil }
        pass.reportProgress(pass.total)
        return pass.takeBuffers()
    }

    /// One export's render state: the snapshot's DSP plus fresh voices,
    /// modulation table, mix ramps, throwaway monitors and scratch buffers.
    /// Internal (not private) only so the allocation tests can count its
    /// `block(frames:)` (`AudioThreadSafetyTests.stemExportNoAlloc`).
    final class Pass {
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
        /// The track accumulators (`OfflineRender.blockSize` frames each).
        let trackBuffers = TrackBuffers(tracks: Const.tracks.count, capacity: OfflineRender.blockSize)
        /// The master buffers (one lane of `OfflineRender.blockSize` frames).
        let masterBuffers = TrackBuffers(tracks: 1, capacity: OfflineRender.blockSize)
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
        #if DEBUG
        /// Latched at creation from `MasterLegacy.appleForTesting` (FX to
        /// C++ item 4, ruling 11): the stems soft clip with libm `tanh`, as
        /// before item 4. Measuring seam only.
        let legacyStemsForTesting: Bool = MasterLegacy.appleForTesting
        #endif

        /// Where progress goes; `nil` reports nothing and never cancels.
        let progress: ExportProgress?
        /// The progress budget in frames (see `OfflineRender`).
        var total = 1
        /// Set once a block found the export cancelled; the mode unwinds.
        var cancelled = false
        /// LOOP: set for the recorded pass: `rendered` at its start and the
        /// warm-up budget its progress starts from.
        var recordStart: (rendered: Int, budget: Int)?

        /// `song`: start the pattern's song at row 00 (`renderSong`).
        init(snapshot: ExportSnapshot, pattern: SequencerPattern, tracks: [Int], output: Output,
             stepSamples: Int, progress: ExportProgress?, song: Bool = false) {
            self.progress = progress
            self.snapshot = snapshot
            self.pattern = pattern
            var silent = pattern
            for t in silent.tracks.indices {
                silent.tracks[t].steps = [Bool](repeating: false, count: silent.tracks[t].steps.count)
            }
            // The callback plays the bank row: sync the silenced working
            // copy into it now (the swap would too), queue already dropped.
            silent.queuedPattern = -1
            silent.preparePublished(stepSamples: stepSamples)
            self.silent = silent
            hold = OfflineRender.ringOutHold(snapshot, pattern: pattern)
            self.tracks = tracks
            self.output = output
            var mask = [Bool](repeating: false, count: Const.tracks.count)
            for t in tracks where t < mask.count { mask[t] = true }
            sumMask = mask
            playing = pattern
            pendingPattern = silent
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
            // The live envelopes, adopted at the first block's
            // `gdsp_env_process`.
            if !snapshot.envelopes.isEmpty {
                streaming.publishEnvelopes(snapshot.envelopes)
            }
            // As `SequencerEngine.prepareTransport`: the first block hits
            // the step-0 boundary at its first sample. A song enters row
            // 00 there, as `placeSongStart` does from row 00.
            position.reset(bpm: pattern.bpm, pattern: pattern.selectedPattern,
                           playNowGeneration: pattern.playNowGeneration)
            if song {
                withUnsafeMutablePointer(to: &playing) { position.enterSong(slot: $0, atRow: 0) }
                position.armForStart(atStep: 0)
            } else {
                position.armForStart()
            }
        }

        deinit {
            outL.deinitialize(count: OfflineRender.blockSize)
            outL.deallocate()
            outR.deinitialize(count: OfflineRender.blockSize)
            outR.deallocate()
            ablRaw.deallocate()
        }

        // MARK: Progress

        /// LOOP: the warm-up's share of the budget, `N * max(1, ceil(cap / N))`,
        /// the most the warm-up renders.
        static func loopWarmUpBudget(length: Int) -> Int {
            let cap = OfflineRender.loopWarmUpCapSeconds * Const.sampleRate
            return length * max(1, (cap + length - 1) / length)
        }

        func reportProgress(_ frames: Int) {
            progress?.report(rendered: frames, of: total)
        }

        /// Checked before every block: true once the export is cancelled.
        func shouldStop() -> Bool {
            if !cancelled, let progress, progress.isCancelled { cancelled = true }
            return cancelled
        }

        // MARK: Modes

        func renderDry(length: Int) {
            while recordedCount < length {
                if shouldStop() { return }
                let n = OfflineRender.blockSize
                block(frames: n)
                record(count: min(n, length - recordedCount))
                reportProgress(rendered)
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
                if cancelled { return }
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
            let warmBudget = Self.loopWarmUpBudget(length: length)
            recordStart = (rendered: rendered, budget: warmBudget)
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
                if shouldStop() { return }
                let n = min(OfflineRender.blockSize - (phase + done) % OfflineRender.blockSize,
                            length - done)
                if endsSilent && done + n == length { swapToSilentAtNextBoundary() }
                block(frames: n)
                record(count: n)
                done += n
                if let recordStart {
                    reportProgress(recordStart.budget + (rendered - recordStart.rendered))
                } else {
                    reportProgress(rendered)
                }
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

        /// `silentTail`: swap in the silent pattern at the boundary at
        /// `length` (a song goes silent at its end by itself).
        func renderRingOut(length: Int, silentTail: Bool = true) {
            let cap = length + OfflineRender.ringOutCapSeconds * Const.sampleRate
            while true {
                if shouldStop() { return }
                let n = OfflineRender.blockSize
                // The block that reaches N plays the boundary at N: no new hits from there.
                if silentTail && rendered < length && rendered + n >= length { swapToSilentAtNextBoundary() }
                block(frames: n)
                record(count: n, trackLoud: true)
                reportProgress(rendered)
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

        /// Reserve every recording for `frames`, so appending never
        /// reallocates (and copies) a long recording.
        func reserveRecordings(_ frames: Int) {
            for i in recordedL.indices {
                recordedL[i].reserveCapacity(frames)
                recordedR[i].reserveCapacity(frames)
            }
        }

        /// `buffers()`, moving the recordings out: the pass keeps no
        /// reference, so the caller holds the only one and nothing is
        /// copied (S17).
        func takeBuffers() -> [StereoBuffer] {
            var l: [[Float]] = [], r: [[Float]] = []
            swap(&l, &recordedL)
            swap(&r, &recordedR)
            switch output {
            case .mix:
                return [StereoBuffer(left: l[0], right: r[0], name: "mix")]
            case .stems:
                return tracks.indices.map {
                    StereoBuffer(left: l[$0], right: r[$0], name: pattern.tracks[tracks[$0]].name)
                }
            }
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
            position.reset(bpm: pattern.bpm, pattern: pattern.selectedPattern,
                           playNowGeneration: pattern.playNowGeneration)
            position.armForStart()
            for lfo in snapshot.lfos where lfo.rateMode == .sync {
                lfo.phase = 0
                lfo.lastGridCycles = 0
            }
            // Every pass replays bar 1's S&H draws, so the passes repeat
            // and the LOOP warm-up settles.
            for lfo in snapshot.lfos { lfo.rewindSampleHold() }
        }

        /// One block through the live pipeline, into `outL` / `outR`.
        ///
        /// TODO: a stem export still runs pass 4 (master lane, the full
        /// master bus, soft clip) every block and discards it, since stems
        /// record the lane buffers. Not a regression (the Swift pass 4 did
        /// the same); skipping it for stems is safe later. When that lands,
        /// relax the stems expectations that the export's C++ master bus
        /// ran (`AudioThreadSafetyTests.stemExportWithMasterNoAlloc`,
        /// `TrackFXPipelineIdentityTests.expectMasterRan`).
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
                fxChain: snapshot.fxChain,
                lfos: snapshot.lfos,
                modTable: modTable,
                mixRamps: &mixRamps,
                modMonitor: modMonitor,
                masterBusChain: snapshot.masterBusChain,
                trackBuffers: trackBuffers,
                masterBuffers: masterBuffers,
                meterState: meterState,
                lfoMonitor: nil,
                sumMask: sumMask)
        }

        /// Append `src`'s first `count` samples to `dst`, soft clipped.
        private static func appendSoftClipped(_ dst: inout [Float], _ src: UnsafeMutableBufferPointer<Float>,
                                              count: Int) {
            guard count > 0 else { return }
            let start = dst.count
            dst += src[0..<count]
            dst.withUnsafeMutableBufferPointer { gdsp_soft_clip($0.baseAddress! + start, Int32(count)) }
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
                #if DEBUG
                if legacyStemsForTesting {
                    for (i, t) in tracks.enumerated() {
                        recordedL[i] += trackBuffers.left(t)[0..<count].lazy.map { tanh($0) * Const.softClipCeiling }
                        recordedR[i] += trackBuffers.right(t)[0..<count].lazy.map { tanh($0) * Const.softClipCeiling }
                    }
                    break
                }
                #endif
                // The mix's soft clip, in C++ as pass 4's (`gdsp_soft_clip`:
                // the portable tanh times `Const.softClipCeiling`, ruling 9),
                // on the appended copy; the lane buffers stay unclipped.
                for (i, t) in tracks.enumerated() {
                    Self.appendSoftClipped(&recordedL[i], trackBuffers.left(t), count: count)
                    Self.appendSoftClipped(&recordedR[i], trackBuffers.right(t), count: count)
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
                        l += trackBuffers.left(t)[j]
                        r += trackBuffers.right(t)[j]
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
