import Foundation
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
/// The C++ chain is pinned by the fixtures under
/// `Tests/GroovyBoxTests/Fixtures/`.
///
/// Threading: `adopt` and `process` run on the audio thread (or while
/// nothing renders this chain) and allocate nothing. Every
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

    /// Audio thread (or quiescent): adopt the controls `c` on `lane`. A
    /// LEN change restarts its stutter capture. Bad lane: no-op.
    func adopt(lane: Int, _ c: UnsafePointer<GDSPFXControls>) {
        guard lane >= 0, lane < Self.laneCount else { return }
        gdsp_fx_adopt_controls(handle, Int32(lane), c)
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
    /// `left` / `right` (each at least `count` long), in place: the
    /// pointers go straight to the C++ lane.
    func process(lane: Int, leftPointer left: UnsafeMutablePointer<Float>,
                 rightPointer right: UnsafeMutablePointer<Float>, count: Int, stepSamples: Int, modulation: UnsafePointer<Double>?,
                 voices: StreamingVoices?) {
        guard lane >= 0, lane < Self.laneCount else { return }
        let frames = max(0, count)
        let isMaster = lane == Self.masterLane
        if lane < delays.count { delays[lane].acquire() }
        if lane < reverbs.count { reverbs[lane].acquire() }
        var block = GDSPFXBlock(frames: Int32(clamping: frames), stepSamples: Int32(clamping: stepSamples),
                                modRow: isMaster ? nil : modulation,
                                voices: isMaster ? nil : voices?.handle)
        gdsp_fx_process_lane(handle, Int32(lane), left, right, &block)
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
    /// Every track lane's delay and reverb adopt their newest slot
    /// (ruling 9), then one `gdsp_fx_process_tracks`; the peaks go to the
    /// meter after it. Allocates nothing.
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

    /// New Session only (`SequencerEngine.clearFXTails`); quiescent: every
    /// lane's stutter restarts its capture; crush is untouched; every delay
    /// and reverb adopts its pending config, clears its state and settles
    /// its send (`TrackDelay.reset`, `TrackReverb.reset`).
    func clearTails() {
        gdsp_fx_clear_tails(handle)
        for d in delays { d.reset() }
        for r in reverbs { r.reset() }
    }

    /// Quiescent: the C++ lane's adopted controls and positions. A bad
    /// lane reports a fresh lane (default controls).
    func cppProbe(lane: Int) -> FXAudioSnapshot {
        guard lane >= 0, lane < Self.laneCount else { return FXAudioSnapshot(controls: .defaults) }
        var p = GDSPFXLaneProbe()
        gdsp_fx_probe(handle, Int32(clamping: lane), &p)
        return FXAudioSnapshot(controls: FXControls(p.controls),
                               stutterCaptured: p.stutterCaptured != 0,
                               stutterCaptureCount: Int(p.stutterCaptureCount),
                               stutterPos: Int(p.stutterPos),
                               crushCounter: Int(p.crushCounter))
    }

    /// Quiescent: the lane that renders (`cppProbe`). A bad lane reports
    /// defaults.
    func probe(lane: Int) -> FXAudioSnapshot { cppProbe(lane: lane) }

    /// Quiescent: the controls `lane` last adopted (defaults for a bad lane).
    func controls(lane: Int) -> FXControls { cppProbe(lane: lane).controls }

    /// Quiescent: the C++ delay stage of a track lane.
    func delayProbe(lane: Int) -> GDSPDelayProbe {
        var p = GDSPDelayProbe()
        gdsp_fx_delay_probe(handle, Int32(clamping: lane), &p)
        return p
    }

    /// Quiescent: the C++ reverb stage of a track lane.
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
