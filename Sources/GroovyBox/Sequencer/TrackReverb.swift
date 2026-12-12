import Foundation
import GroovyDSP

/// Owner of one C++ reverb unit (`GDSPReverb`, FX to C++ item 3, ruling 2).
/// Held in a `TrackReverb` slot and carried forward across params
/// publishes, so the TripleBuffer release rule frees it on the writer's
/// (UI) thread when the writer overwrites its last slot; a lane that still
/// borrows it is always holding a newer slot's unit first (the reader
/// adopts before the writer can overwrite).
final class ReverbUnit {
    let handle: OpaquePointer
    let type: Int

    /// nil for Off or a type C++ does not build. Setup only (allocates).
    init?(type: Int, sampleRate: Int) {
        guard let h = gdsp_reverb_create(Int32(clamping: type), Int32(clamping: sampleRate)) else { return nil }
        handle = h
        self.type = type
    }

    deinit { gdsp_reverb_destroy(handle) }
}

/// One track lane's reverb over the C++ track-FX chain (FX to C++ item 3,
/// Task 10), modelled on `TrackDelay`: the UI publishes a `Config` (the C
/// params struct, the unit it applies to, and the UI-side dictionary)
/// through a `TripleBuffer`; the audio thread adopts the newest slot once
/// per block with `acquire()`, right before the chain's lane call, which
/// hands the unit and the params (read in place) to `gdsp_fx_adopt_reverb`.
/// The send gate lives in the C++ lane (`gdsp_fx_reverb_set_send`).
///
/// Publish rules are `ReverbProcessor`'s: a new unit on a type change,
/// nothing when the dictionary is unchanged. Reverbs have no `prepare` and
/// no bank.
///
/// `reference` (set by `TrackFXChain.referenceMode`, setup only) is the
/// Swift `ReverbProcessor` the chain renders instead of the C++ stage;
/// every configure, send change and reset goes to both sides. It stays as
/// the fidelity reference (ruling 19), on no live path.
final class TrackReverb {
    /// A reverb lane's full state as the UI publishes it.
    struct Config {
        /// What C++ is given.
        var params = GDSPReverbParams(type: 0, params: nil)
        var unit: ReverbUnit?
        /// The published dictionary (UI side only: the skip-if-equal check
        /// and the test accessors; the audio side never reads it).
        var dict: [String: Double]?

        var type: Int { Int(params.type) }
        /// Knob length glide (ruling 14): carried in `params`.
        var snapEpoch: UInt32 { params.snapEpoch }
    }

    private let config = TripleBuffer(Config())
    /// The chain (`GDSPTrackFX *`) and its owner, kept alive here.
    private let chain: OpaquePointer
    private let chainOwner: AnyObject
    let lane: Int
    /// The chain's sample rate: every unit of this lane is built for it
    /// (Const.sampleRate in the app).
    let sampleRate: Int
    /// The UI's send target (1 open, 0 closed); the C++ lane holds its own
    /// atomic copy.
    private(set) var sendTarget: Float = 1

    /// The Swift reference reverb while the chain is in reference mode.
    private(set) var reference: ReverbProcessor?

    init(chain: OpaquePointer, owner: AnyObject, lane: Int, sampleRate: Int) {
        self.chain = chain
        self.chainOwner = owner
        self.lane = lane
        self.sampleRate = sampleRate
    }

    /// The lane must not borrow a unit this reverb's slots free: adopt
    /// none first. The chain is still alive here (`chainOwner` is released
    /// after deinit). Quiescent: nothing renders a lane whose reverb is
    /// going away.
    deinit {
        gdsp_fx_adopt_reverb(chain, Int32(lane), nil, nil)
    }

    // MARK: UI thread

    /// The snap epoch every publish carries, and whether a bump still waits
    /// for its publish (knob length glide, ruling 14).
    private var snapEpoch: UInt32 = 0
    private var snapEpochPending = false

    /// Every publish carries the current snap epoch.
    private func publish(_ c: Config) {
        var c = c
        c.params.snapEpoch = snapEpoch
        snapEpochPending = false
        config.publish(c)
    }

    /// A new snap epoch for the next publish (Play, a load): the unit's
    /// next block starts on the set lengths instead of gliding.
    /// `publishPendingSnapEpoch` publishes it when nothing else did.
    func bumpSnapEpoch() {
        snapEpoch &+= 1
        snapEpochPending = true
        reference?.bumpSnapEpoch()
    }

    /// Publish the latest config with the bumped epoch, unless a publish
    /// since the bump already carried it (full state, even with the
    /// dictionary unchanged).
    func publishPendingSnapEpoch() {
        if snapEpochPending { publish(config.latest) }
        reference?.publishPendingSnapEpoch()
    }

    /// The published type.
    var type: Int { config.latest.type }

    /// Open or close the input send (closed for a bypassed lane).
    func setSendOpen(_ open: Bool) {
        sendTarget = open ? 1 : 0
        gdsp_fx_reverb_set_send(chain, Int32(lane), sendTarget)
        reference?.setSendOpen(open)
    }

    /// A new unit of `newType` at its defaults (nothing applied). Nothing
    /// changes for the same type. The unit is built at the chain's rate
    /// (`rate` is the caller's `Const.sampleRate`, equal to it in the app).
    func updateType(_ newType: Int, sampleRate rate: Int) {
        assert(rate == sampleRate, "TrackReverb renders at the chain's rate (plan ruling 4)")
        guard newType != config.latest.type else { return }
        let unit = ReverbUnit(type: newType, sampleRate: sampleRate)
        publish(Config(params: GDSPReverbParams(type: newType, params: nil), unit: unit))
        reference?.updateType(newType, sampleRate: sampleRate)
    }

    /// Type, params and send as one publish (`ReverbProcessor.configure`).
    func configure(type newType: Int, params: [String: Double], sendOpen: Bool) {
        let latest = config.latest
        if newType != latest.type {
            let unit = ReverbUnit(type: newType, sampleRate: sampleRate)
            publish(Config(params: GDSPReverbParams(type: newType, params: params),
                                  unit: unit, dict: params))
        } else if params != latest.dict {
            publish(next(latest, params: params))
        }
        reference?.configure(type: newType, params: params, sendOpen: sendOpen)
        setSendOpen(sendOpen)
    }

    /// New params for the current unit.
    func updateParams(_ params: [String: Double]) {
        let latest = config.latest
        guard latest.unit != nil, params != latest.dict else { return }
        publish(next(latest, params: params))
        reference?.updateParams(params)
    }

    /// `latest` with `params`; the unit carried forward.
    private func next(_ latest: Config, params: [String: Double]) -> Config {
        var c = latest
        c.dict = params
        c.params = GDSPReverbParams(type: latest.type, params: params)
        return c
    }

    /// The adopted unit's pre-delay in samples at the chain's rate (FDN);
    /// 0 with no type or a closed send. Quiescent (after `adoptPending`).
    var predelaySamples: Int {
        if let reference { return reference.predelaySamples }
        return Int(gdsp_fx_reverb_predelay(chain, Int32(lane), Int32(sampleRate)))
    }

    /// Quiescent adoption (export snapshot, reset, tests).
    func adoptPending() {
        if config.adoptPending() { adoptCurrent() }
        reference?.adoptPending()
    }

    /// Quiescent: snap the send gate onto its target (a bypass set while
    /// stopped is silent from the first block instead of ramping in).
    func settle() {
        gdsp_fx_reverb_settle(chain, Int32(lane))
        reference?.sendGate.settle()
    }

    /// Quiescent: adopt, clear the unit's state and settle the send.
    func reset() {
        adoptPending()
        gdsp_fx_reverb_reset(chain, Int32(lane))
        reference?.reset()
    }

    /// Setup only (`TrackFXChain.referenceMode`): on builds the Swift
    /// reference from the latest publish and the send target; off drops it.
    /// A fresh Swift gate starts open; when the C++ gate is settled at the
    /// target (e.g. a lane bypassed before `prepareTransport` settled it),
    /// the reference gate is settled too, so both sides start alike.
    func setReference(_ on: Bool) {
        guard on else { reference = nil; return }
        let rp = ReverbProcessor()
        let latest = config.latest
        if let dict = latest.dict {
            rp.configure(type: latest.type, params: dict, sendOpen: sendTarget > 0)
        } else {
            rp.updateType(latest.type, sampleRate: sampleRate)
            rp.setSendOpen(sendTarget > 0)
        }
        if probe().sendCurrent == sendTarget { rp.sendGate.settle() }
        reference = rp
    }

    // MARK: audio thread

    /// Once per block, before the chain's lane call: adopt the newest slot
    /// (unit and params read in place). No allocation, lock or free.
    @inline(__always)
    func acquire() {
        if config.acquire() { adoptCurrent() }
    }

    @inline(__always)
    private func adoptCurrent() {
        let slot = config.current
        gdsp_fx_adopt_reverb(chain, Int32(lane), slot.pointee.unit?.handle, &slot.pointee.params)
    }

    // MARK: tests

    /// The send gain at the end of the last block (quiescent).
    var sendGain: Float {
        if let reference { return reference.sendGain }
        return probe().sendCurrent
    }

    /// The C++ lane's probe (quiescent), whatever the mode.
    func probe() -> GDSPReverbProbe {
        var p = GDSPReverbProbe()
        gdsp_fx_reverb_probe(chain, Int32(lane), &p)
        return p
    }

    #if DEBUG
    var adoptedTypeForTesting: Int { config.current.pointee.type }
    var latestParamsForTesting: [String: Double] { config.latest.dict ?? [:] }
    var adoptedParamsForTesting: [String: Double] { config.current.pointee.dict ?? [:] }
    var adoptedCParamsForTesting: GDSPReverbParams { config.current.pointee.params }
    var adoptedUnitForTesting: ReverbUnit? { config.current.pointee.unit }
    var latestUnitForTesting: ReverbUnit? { config.latest.unit }
    var publishCountForTesting: Int { config.publishCountForTesting }
    #endif
}
