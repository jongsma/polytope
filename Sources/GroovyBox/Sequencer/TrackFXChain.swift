import Foundation
import Accelerate
import GroovyDSP

/// Swift owner of the C++ track-FX chain (`GDSPTrackFX`, FX to C++ item 1):
/// one lane per track plus the master (`masterLane`), each running
/// FILTER -> CRUSH -> STUTTER in place, and on the track lanes the gated
/// DELAY and the gated REVERB after them (FX to C++ items 2 and 3:
/// `delays` and `reverbs`, one `TrackDelay` and one `TrackReverb` per track
/// lane, adopted right before the lane call). `processTracks` runs pass 3
/// (every track lane, the peaks and the sum into the master) as one C++
/// call over a `TrackBuffers`. The master lane runs inside pass 4's one
/// C++ call (`MasterBusChain.processPass4`, `gdsp_master_process`, FX to
/// C++ item 4), which borrows `handle`.
///
/// The Swift `FXState` / `FXProcessor`, `DelayProcessor` and
/// `ReverbProcessor` stay as the reference: with `referenceMode` on, `process` runs them instead of C++
/// (on this instance only, so parallel tests do not see each other), and
/// whole-app renders can compare both pipelines in one process. They are
/// on no live path but stay after item 4 (ruling 19, the CLAUDE.md layer
/// rule): the reference for every fidelity suite, the release tripwire and
/// any later legacy seam; a change to how an effect sounds is made on both
/// sides in one item.
///
/// Threading: `adopt` and `process` run on the audio thread (or while
/// nothing renders this chain); the C++ path allocates nothing. Every
/// other member is setup or tests only.
final class TrackFXChain: @unchecked Sendable {
    static let laneCount = Int(GDSP_FX_LANES)
    static let masterLane = Int(GDSP_FX_MASTER_LANE)

    /// Owns the `GDSPTrackFX *`; separate from the chain so the borrowed
    /// `filterBank` can keep it alive on its own.
    private final class Owner {
        let handle: OpaquePointer
        init(sampleRate: Int) { handle = gdsp_fx_create(Int32(clamping: sampleRate)) }
        deinit { gdsp_fx_destroy(handle) }
    }

    private let owner: Owner
    /// The `GDSPTrackFX *` (opaque in Swift), owned by `owner`.
    let handle: OpaquePointer
    /// The chain's filter bank (one channel per lane), borrowed: it keeps
    /// the C++ chain alive for as long as it is held.
    let filterBank: FilterBank

    /// The track lanes' delays (lanes 0..<GDSP_MAX_TRACKS).
    let delays: [TrackDelay]
    /// The track lanes' reverbs (lanes 0..<GDSP_MAX_TRACKS), run after the
    /// delays.
    let reverbs: [TrackReverb]

    /// `processTracks`' per-track peaks (`GDSP_MAX_TRACKS`), chain-owned so
    /// the call allocates nothing.
    private let peaks: UnsafeMutablePointer<Float>

    /// The reference path's scratch pair (ruling 10), used only by
    /// `process(lane:leftPointer:...)` in reference mode, which
    /// `processTracksReference` calls per lane: the Swift effects take
    /// `inout [Float]`, so a lane given as pointers is copied in, run and
    /// copied back (exact copies). Empty until `referenceMode` turns on
    /// (setup), which allocates it at `GDSP_MAX_FRAMES`; a reference call
    /// larger than that grows it first (test-only path). The C++ path,
    /// `processTracks` included, never touches it.
    private var scratchL: [Float] = []
    private var scratchR: [Float] = []

    /// One Swift `FXState` per lane while `referenceMode` is on, else empty.
    private var reference: [FXState] = []

    /// Setup only, before rendering. On: builds one Swift `FXState` per
    /// lane from the adopted controls (crush and stutter start fresh) and
    /// one Swift `DelayProcessor` and `ReverbProcessor` per track lane from
    /// its latest publish and send target (`TrackDelay.reference`,
    /// `TrackReverb.reference`); `process` and `processTracks` run the
    /// Swift `FXProcessor`, delay and reverb from then on, and every
    /// configure, send change and reset goes to both sides. Off: drops them.
    var referenceMode: Bool = false {
        didSet {
            guard referenceMode != oldValue else { return }
            if referenceMode {
                reference = (0..<Self.laneCount).map { lane in
                    var s = FXState()
                    s.applyControls(controls(lane: lane))
                    return s
                }
                ensureScratch(Int(GDSP_MAX_FRAMES))
            } else {
                reference = []
                scratchL = []
                scratchR = []
            }
            for d in delays { d.setReference(referenceMode) }
            for r in reverbs { r.setReference(referenceMode) }
        }
    }

    init(sampleRate: Int) {
        let o = Owner(sampleRate: sampleRate)
        owner = o
        handle = o.handle
        filterBank = FilterBank(borrowing: gdsp_fx_filter_bank(o.handle), owner: o)
        delays = (0..<Int(GDSP_MAX_TRACKS)).map { TrackDelay(chain: o.handle, owner: o, lane: $0, sampleRate: sampleRate) }
        reverbs = (0..<Int(GDSP_MAX_TRACKS)).map { TrackReverb(chain: o.handle, owner: o, lane: $0, sampleRate: sampleRate) }
        peaks = .allocate(capacity: Int(GDSP_MAX_TRACKS))
        peaks.initialize(repeating: 0, count: Int(GDSP_MAX_TRACKS))
    }

    deinit {
        peaks.deinitialize(count: Int(GDSP_MAX_TRACKS))
        peaks.deallocate()
    }

    /// Audio thread (or quiescent): `FXState.applyControls` on `lane`. A
    /// LEN change restarts its stutter capture. Bad lane: no-op.
    func adopt(lane: Int, _ c: UnsafePointer<GDSPFXControls>) {
        guard lane >= 0, lane < Self.laneCount else { return }
        gdsp_fx_adopt_controls(handle, Int32(lane), c)
        if referenceMode { reference[lane].applyControls(FXControls(c.pointee)) }
    }

    /// `adopt(lane:_:)` from the Swift controls.
    func adopt(lane: Int, _ c: FXControls) {
        var cc = c.gdsp
        adopt(lane: lane, &cc)
    }

    /// Audio thread. FILTER -> CRUSH -> STUTTER on `lane`, in place, over
    /// `min(count, left.count, right.count)` frames, then on a track lane
    /// the gated DELAY and the gated REVERB (their newest configs adopted
    /// first; ruling 19). `modulation` is
    /// the lane's `ModOffsetTable` FX row (`fxRow(track:)`); `voices`
    /// carries the trigger envelopes of a track lane's filter. The master
    /// lane takes neither (as pass 4): both are ignored there.
    func process(lane: Int, left: inout [Float], right: inout [Float], count: Int,
                 stepSamples: Int, modulation: UnsafePointer<Double>?, voices: StreamingVoices?) {
        guard lane >= 0, lane < Self.laneCount else { return }
        let isMaster = lane == Self.masterLane
        if referenceMode {
            let row = FXModulation(storage: isMaster ? nil : modulation)
            FXProcessor.process(left: &left, right: &right, count: count,
                                state: &reference[lane], stepSamples: stepSamples,
                                filter: filterBank, channel: lane,
                                modulation: row.hasAnyOffset ? row : nil,
                                envelopes: isMaster ? nil : voices, track: isMaster ? -1 : lane)
            if lane < delays.count, let dp = delays[lane].reference {
                dp.applyModulation(row)
                dp.process(left: &left, right: &right, frameCount: count, sampleRate: delays[lane].sampleRate)
            }
            if lane < reverbs.count, let rp = reverbs[lane].reference {
                rp.applyModulation(row)
                rp.process(left: &left, right: &right, frameCount: count, sampleRate: reverbs[lane].sampleRate)
            }
            return
        }
        if lane < delays.count { delays[lane].acquire() }
        if lane < reverbs.count { reverbs[lane].acquire() }
        let frames = max(0, min(count, left.count, right.count))
        var block = GDSPFXBlock(frames: Int32(frames), stepSamples: Int32(clamping: stepSamples),
                                modRow: isMaster ? nil : modulation,
                                voices: isMaster ? nil : voices?.handle)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_fx_process_lane(handle, Int32(lane), l.baseAddress, r.baseAddress, &block)
            }
        }
    }

    /// Audio thread. `process(lane:left:right:...)` on `count` frames at
    /// `left` / `right` (each at least `count` long), in place. The C++
    /// path hands the pointers to the lane; the reference path copies them
    /// into the chain's scratch pair, runs the Swift chain and copies back
    /// (exact).
    func process(lane: Int, leftPointer left: UnsafeMutablePointer<Float>,
                 rightPointer right: UnsafeMutablePointer<Float>, count: Int, stepSamples: Int, modulation: UnsafePointer<Double>?,
                 voices: StreamingVoices?) {
        guard lane >= 0, lane < Self.laneCount else { return }
        let frames = max(0, count)
        if referenceMode {
            ensureScratch(frames)
            withScratch(left: left, right: right, frames: frames) { l, r in
                process(lane: lane, left: &l, right: &r, count: frames, stepSamples: stepSamples,
                        modulation: modulation, voices: voices)
            }
            return
        }
        let isMaster = lane == Self.masterLane
        if lane < delays.count { delays[lane].acquire() }
        if lane < reverbs.count { reverbs[lane].acquire() }
        var block = GDSPFXBlock(frames: Int32(clamping: frames), stepSamples: Int32(clamping: stepSamples),
                                modRow: isMaster ? nil : modulation,
                                voices: isMaster ? nil : voices?.handle)
        gdsp_fx_process_lane(handle, Int32(lane), left, right, &block)
    }

    /// Reference path: `body` on the scratch pair holding `frames` samples
    /// of `left` / `right`, which then get the result back (exact copies).
    /// `frames` must not exceed the scratch (`scratchCapacity`).
    private func withScratch(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int,
                     _ body: (inout [Float], inout [Float]) -> Void) {
        assert(frames <= scratchCapacity, "withScratch: \(frames) frames, scratch \(scratchCapacity)")
        let n = max(0, min(frames, scratchL.count, scratchR.count))
        scratchL.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: left, count: n) }
        scratchR.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: right, count: n) }
        body(&scratchL, &scratchR)
        scratchL.withUnsafeBufferPointer { left.update(from: $0.baseAddress!, count: n) }
        scratchR.withUnsafeBufferPointer { right.update(from: $0.baseAddress!, count: n) }
    }

    /// The scratch pair's length (0 outside reference mode, else
    /// `GDSP_MAX_FRAMES` unless a reference call grew it).
    private var scratchCapacity: Int { min(scratchL.count, scratchR.count) }

    /// Reference path only (tests): grow the scratch pair to `frames`
    /// (allocates); the C++ path never calls it.
    private func ensureScratch(_ frames: Int) {
        guard frames > scratchCapacity else { return }
        scratchL = [Float](repeating: 0, count: frames)
        scratchR = [Float](repeating: 0, count: frames)
    }

    /// Audio thread. Pass 3 (ruling 7): clears the master buffers, then
    /// for each track lane `t < trackCount` FILTER -> CRUSH -> STUTTER ->
    /// gated DELAY -> gated REVERB on `buffers`' lane in place (row
    /// `modTable.fxRow(track: t)`), the lane's peak into `meter`, and the
    /// sum into the master unless `sumMask[t] == false` (a masked lane
    /// keeps its post-FX audio in its buffer). `frames` is clamped to
    /// `min(frames, buffers.capacity, master.capacity)` (the master is
    /// `master`'s lane 0, a one-lane `TrackBuffers`; FX to C++ item 4,
    /// ruling 8) and
    /// `trackCount` to `min(trackCount, buffers.tracks, GDSP_MAX_TRACKS)`.
    ///
    /// C++ path: every track lane's delay and reverb adopt their newest
    /// slot (ruling 9), then one `gdsp_fx_process_tracks`; the peaks go to
    /// the meter after it. Allocates nothing. Reference path: today's Swift
    /// pass 3 verbatim (ruling 10), each lane through the scratch pair.
    func processTracks(_ buffers: TrackBuffers, trackCount: Int,
                       master: TrackBuffers, frames: Int,
                       stepSamples: Int, modTable: ModOffsetTable, voices: StreamingVoices?,
                       sumMask: [Bool]?, meter: MeterState) {
        guard master.tracks >= 1 else { return }
        let n = max(0, min(frames, buffers.capacity, master.capacity))
        let tracks = max(0, min(trackCount, buffers.tracks, Int(GDSP_MAX_TRACKS)))
        guard n > 0 else { return }
        let masterL = master.left(0).baseAddress!
        let masterR = master.right(0).baseAddress!
        if referenceMode {
            processTracksReference(buffers, trackCount: tracks, masterL: masterL, masterR: masterR,
                                   frames: n, stepSamples: stepSamples, modTable: modTable,
                                   voices: voices, sumMask: sumMask, meter: meter)
            return
        }
        for t in 0..<tracks {
            delays[t].acquire()
            reverbs[t].acquire()
        }
        let peaks = self.peaks
        let handle = self.handle
        func run(_ mask: UnsafePointer<Bool>?, _ maskCount: Int,
                 _ mL: UnsafeMutablePointer<Float>, _ mR: UnsafeMutablePointer<Float>) {
            var block = GDSPFXTracksBlock(
                frames: Int32(n), stepSamples: Int32(clamping: stepSamples), trackCount: Int32(tracks),
                left: buffers.leftTable, right: buffers.rightTable,
                masterL: mL, masterR: mR,
                modBase: modTable.fxRow(track: 0), modStride: Int32(clamping: modTable.stride),
                modRows: Int32(clamping: modTable.trackCount),
                voices: voices?.handle,
                sumMask: mask, sumMaskCount: Int32(clamping: maskCount),
                peaks: peaks)
            gdsp_fx_process_tracks(handle, &block)
        }
        if let sumMask {
            sumMask.withUnsafeBufferPointer { m in
                run(m.baseAddress, m.count, masterL, masterR)
            }
        } else {
            run(nil, 0, masterL, masterR)
        }
        for t in 0..<tracks { meter.writePeak(index: t, value: peaks[t]) }
    }

    /// Today's pass-3 loop body (SequencerCallback before item 3) over the
    /// reference lanes: Swift FX, delay and reverb per lane through the
    /// scratch pair, `vDSP_maxmgv` and `vDSP_vadd` on the lane pointers.
    private func processTracksReference(_ buffers: TrackBuffers, trackCount: Int,
                                        masterL: UnsafeMutablePointer<Float>, masterR: UnsafeMutablePointer<Float>,
                                        frames: Int, stepSamples: Int, modTable: ModOffsetTable,
                                        voices: StreamingVoices?, sumMask: [Bool]?, meter: MeterState) {
        let frameCount = frames
        vDSP_vclr(masterL, 1, vDSP_Length(frameCount))
        vDSP_vclr(masterR, 1, vDSP_Length(frameCount))
        for t in 0..<trackCount {
            guard let laneL = buffers.leftTable[t], let laneR = buffers.rightTable[t] else { continue }
            process(lane: t, leftPointer: laneL, rightPointer: laneR, count: frameCount, stepSamples: stepSamples,
                    modulation: modTable.fxRow(track: t), voices: voices)

            var lPeak: Float = 0
            var rPeak: Float = 0
            vDSP_maxmgv(laneL, 1, &lPeak, vDSP_Length(frameCount))
            vDSP_maxmgv(laneR, 1, &rPeak, vDSP_Length(frameCount))
            meter.writePeak(index: t, value: max(lPeak, rPeak))

            if let sumMask, t < sumMask.count, !sumMask[t] { continue }

            vDSP_vadd(laneL, 1, masterL, 1, masterL, 1, vDSP_Length(frameCount))
            vDSP_vadd(laneR, 1, masterR, 1, masterR, 1, vDSP_Length(frameCount))
        }
    }

    /// New Pattern only (`SequencerEngine.clearFXTails`); quiescent: every
    /// lane's stutter restarts its capture; crush is untouched; every delay
    /// and reverb adopts its pending config, clears its state and settles
    /// its send (`TrackDelay.reset`, `TrackReverb.reset`). Reference states
    /// included.
    func clearTails() {
        gdsp_fx_clear_tails(handle)
        for d in delays { d.reset() }
        for r in reverbs { r.reset() }
        for i in reference.indices {
            reference[i].stutterCaptured = false
            reference[i].stutterCaptureCount = 0
            reference[i].stutterPos = 0
        }
    }

    /// Quiescent: the C++ lane's adopted controls and positions, whatever
    /// the mode (the non-vacuity checks: a reference chain's C++ lanes
    /// never move). A bad lane reports a fresh `FXState` (defaults).
    func cppProbe(lane: Int) -> FXAudioSnapshot {
        guard lane >= 0, lane < Self.laneCount else { return FXAudioSnapshot(FXState()) }
        var p = GDSPFXLaneProbe()
        gdsp_fx_probe(handle, Int32(clamping: lane), &p)
        return FXAudioSnapshot(controls: FXControls(p.controls),
                               stutterCaptured: p.stutterCaptured != 0,
                               stutterCaptureCount: Int(p.stutterCaptureCount),
                               stutterPos: Int(p.stutterPos),
                               crushCounter: Int(p.crushCounter))
    }

    /// Quiescent: the lane that renders (the Swift state in reference
    /// mode, else the C++ lane). A bad lane reports defaults.
    func probe(lane: Int) -> FXAudioSnapshot {
        if referenceMode, reference.indices.contains(lane) { return FXAudioSnapshot(reference[lane]) }
        return cppProbe(lane: lane)
    }

    /// Quiescent: the controls `lane` last adopted (defaults for a bad lane).
    func controls(lane: Int) -> FXControls { cppProbe(lane: lane).controls }

    /// Quiescent: the C++ delay stage of a track lane, whatever the mode
    /// (non-vacuity: a reference chain's `processedFrames` stays 0).
    func delayProbe(lane: Int) -> GDSPDelayProbe {
        var p = GDSPDelayProbe()
        gdsp_fx_delay_probe(handle, Int32(clamping: lane), &p)
        return p
    }

    /// Quiescent: the C++ reverb stage of a track lane, whatever the mode
    /// (non-vacuity: a reference chain's `processedFrames` stays 0).
    func reverbProbe(lane: Int) -> GDSPReverbProbe {
        var p = GDSPReverbProbe()
        gdsp_fx_reverb_probe(handle, Int32(clamping: lane), &p)
        return p
    }

    /// Quiescent: the adopted controls of the track lanes (0..<GDSP_MAX_TRACKS).
    var trackControls: [FXControls] {
        (0..<Int(GDSP_MAX_TRACKS)).map { controls(lane: $0) }
    }
}
