import Foundation
import GroovyDSP

/// Swift owner of the C++ track-FX chain (`GDSPTrackFX`, FX to C++ item 1):
/// one lane per track plus the master (`masterLane`), each running
/// FILTER -> CRUSH -> STUTTER in place, and on the track lanes the gated
/// DELAY after them (FX to C++ item 2: `delays`, one `TrackDelay` per
/// track lane, adopted right before the lane call).
///
/// The Swift `FXState` / `FXProcessor` and `DelayProcessor` stay as the
/// reference: with `referenceMode` on, `process` runs them instead of C++
/// (on this instance only, so parallel tests do not see each other), and
/// whole-app renders can compare both pipelines in one process. Removed
/// with the Swift FX in item 4.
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

    /// One Swift `FXState` per lane while `referenceMode` is on, else empty.
    private var reference: [FXState] = []

    /// Setup only, before rendering. On: builds one Swift `FXState` per
    /// lane from the adopted controls (crush and stutter start fresh) and
    /// one Swift `DelayProcessor` per track lane from its latest delay
    /// publish and send target (`TrackDelay.reference`, ruling 9);
    /// `process` runs the Swift `FXProcessor` and delay from then on, and
    /// every delay configure, send change and reset goes to both sides.
    /// Off: drops them.
    var referenceMode: Bool = false {
        didSet {
            guard referenceMode != oldValue else { return }
            if referenceMode {
                reference = (0..<Self.laneCount).map { lane in
                    var s = FXState()
                    s.applyControls(controls(lane: lane))
                    return s
                }
            } else {
                reference = []
            }
            for d in delays { d.setReference(referenceMode) }
        }
    }

    init(sampleRate: Int) {
        let o = Owner(sampleRate: sampleRate)
        owner = o
        handle = o.handle
        filterBank = FilterBank(borrowing: gdsp_fx_filter_bank(o.handle), owner: o)
        delays = (0..<Int(GDSP_MAX_TRACKS)).map { TrackDelay(chain: o.handle, owner: o, lane: $0, sampleRate: sampleRate) }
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
    /// the gated DELAY (its newest config adopted first). `modulation` is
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
            return
        }
        if lane < delays.count { delays[lane].acquire() }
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

    /// New Pattern only (`SequencerEngine.clearFXTails`); quiescent: every
    /// lane's stutter restarts its capture; crush is untouched; every delay
    /// adopts its pending config, clears its delay lines and settles its
    /// send (`TrackDelay.reset`). Reference states included.
    func clearTails() {
        gdsp_fx_clear_tails(handle)
        for d in delays { d.reset() }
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

    /// Quiescent: the adopted controls of the track lanes (0..<GDSP_MAX_TRACKS).
    var trackControls: [FXControls] {
        (0..<Int(GDSP_MAX_TRACKS)).map { controls(lane: $0) }
    }
}
