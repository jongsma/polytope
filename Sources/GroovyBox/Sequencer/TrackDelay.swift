import Foundation
import GroovyDSP

/// Owner of one C++ delay unit (`GDSPDelay`, FX to C++ item 2, ruling 2).
/// Held in a `TrackDelay` slot, so the TripleBuffer release rule frees it
/// on the writer's (UI) thread when the writer overwrites its last slot;
/// a lane that still borrows it is always holding a newer slot's unit
/// first (the reader adopts before the writer can overwrite).
final class DelayUnit {
    let handle: OpaquePointer
    let type: Int

    /// nil for Off or a type C++ does not build. Setup only (allocates).
    init?(type: Int, sampleRate: Int) {
        guard let h = gdsp_delay_create(Int32(clamping: type), Int32(clamping: sampleRate)) else { return nil }
        handle = h
        self.type = type
    }

    deinit { gdsp_delay_destroy(handle) }

    /// Type 4's pitch-shift core (debug stats), else nil.
    var pitchShiftHandle: OpaquePointer? { gdsp_delay_pitchshift(handle) }
}

/// Owner of one Per-Band band bank (`GDSPDelayBank`), borrowed by a unit
/// through `GDSPDelayParams.bank`. Same lifetime rule as `DelayUnit`: every
/// slot whose unit borrows it holds it (carried forward across publishes),
/// so it is never freed while a lane can still read it.
final class DelayBank {
    let handle: OpaquePointer
    let bands: Int

    init?(bands: Int, sampleRate: Int) {
        guard let h = gdsp_delay_bank_create(Int32(clamping: bands), Int32(clamping: sampleRate)) else { return nil }
        handle = h
        self.bands = bands
    }

    deinit { gdsp_delay_bank_destroy(handle) }

    /// `PerBandDelay.prepare` for the C++ side: a new bank when the clamped
    /// `dl_bands` differs from `previous`'s, or, for a new unit (`previous`
    /// nil), when it is not the 3 of the unit's own initial bank; nil
    /// otherwise (the slot carries the previous bank forward). The band
    /// count is Swift's `Int(_:)` where that is defined and saturates where
    /// it would trap (a corrupt preset). Only type 3 has a bank.
    static func prepare(type: Int, _ params: [String: Double], previous: [String: Double]?,
                        sampleRate: Int) -> DelayBank? {
        guard type == GDSP_DELAY_PERBAND else { return nil }
        func count(_ p: [String: Double]) -> Int {
            max(2, min(4, GDSPDelayParams.saturatingInt(p["dl_bands"] ?? 3)))
        }
        let n = count(params)
        if let previous {
            guard count(previous) != n else { return nil }
        } else {
            guard n != 3 else { return nil }
        }
        return DelayBank(bands: n, sampleRate: sampleRate)
    }
}

/// One track lane's delay over the C++ track-FX chain (FX to C++ item 2,
/// Task 8): the UI publishes a `Config` (the C params struct, the unit and
/// bank that own its pointers, and the UI-side dictionary) through a
/// `TripleBuffer`; the audio thread adopts the newest slot once per block
/// with `acquire()`, right before the chain's lane call, which hands the
/// unit and the params (read in place) to `gdsp_fx_adopt_delay`. The send
/// gate lives in the C++ lane (`gdsp_fx_delay_set_send`).
///
/// Publish rules are `DelayProcessor`'s: a new unit on a type change, a new
/// `DelayBank` when `PerBandDelay.prepare` would build one (else the slot
/// carries the previous bank forward, nil-params slots included), nothing
/// when the dictionary is unchanged.
///
/// `reference` (set by `TrackFXChain.referenceMode`, setup only) is the
/// Swift `DelayProcessor` the chain renders instead of the C++ stage; every
/// configure, send change and reset goes to both sides. It stays as the
/// fidelity reference (ruling 19), on no live path.
final class TrackDelay {
    /// A delay lane's full state as the UI publishes it.
    struct Config {
        /// What C++ is given (`bank` points into `bank`'s handle).
        var params = GDSPDelayParams(type: 0, params: nil)
        var unit: DelayUnit?
        var bank: DelayBank?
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
    /// The chain's sample rate: every unit and bank of this lane is built
    /// for it (Const.sampleRate in the app).
    let sampleRate: Int
    /// The UI's send target (1 open, 0 closed); the C++ lane holds its own
    /// atomic copy.
    private(set) var sendTarget: Float = 1

    /// The Swift reference delay while the chain is in reference mode.
    private(set) var reference: DelayProcessor?

    init(chain: OpaquePointer, owner: AnyObject, lane: Int, sampleRate: Int) {
        self.chain = chain
        self.chainOwner = owner
        self.lane = lane
        self.sampleRate = sampleRate
    }

    /// The lane must not borrow a unit (or bank) this delay's slots free:
    /// adopt none first (header contract of gdsp_fx_adopt_delay). The
    /// chain is still alive here (`chainOwner` is released after deinit).
    /// Quiescent: nothing renders a lane whose delay is going away.
    deinit {
        gdsp_fx_adopt_delay(chain, Int32(lane), nil, nil)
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
        gdsp_fx_delay_set_send(chain, Int32(lane), sendTarget)
        reference?.setSendOpen(open)
    }

    /// A new unit of `newType` at its defaults (nothing applied). Nothing
    /// changes for the same type. The unit is built at the chain's rate
    /// (`DelayProcessor.updateType`'s signature; `rate` is the caller's
    /// `Const.sampleRate`, equal to it in the app).
    func updateType(_ newType: Int, sampleRate rate: Int) {
        assert(rate == sampleRate, "TrackDelay renders at the chain's rate (plan ruling 5)")
        guard newType != config.latest.type else { return }
        let unit = DelayUnit(type: newType, sampleRate: sampleRate)
        publish(Config(params: GDSPDelayParams(type: newType, params: nil), unit: unit))
        reference?.updateType(newType, sampleRate: sampleRate)
    }

    /// Type, params and send as one publish (`DelayProcessor.configure`).
    func configure(type newType: Int, params: [String: Double], sendOpen: Bool) {
        let latest = config.latest
        if newType != latest.type {
            let unit = DelayUnit(type: newType, sampleRate: sampleRate)
            let bank = unit == nil ? nil
                : DelayBank.prepare(type: newType, params, previous: nil, sampleRate: sampleRate)
            publish(Config(params: GDSPDelayParams(type: newType, params: params, bank: bank?.handle),
                                  unit: unit, bank: bank, dict: params))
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

    /// `latest` with `params`: a fresh bank when one is needed, else the
    /// previous bank carried forward, so a slot always owns the bank its
    /// unit borrows.
    private func next(_ latest: Config, params: [String: Double]) -> Config {
        var c = latest
        c.dict = params
        if latest.unit != nil,
           let fresh = DelayBank.prepare(type: latest.type, params, previous: latest.dict,
                                         sampleRate: sampleRate) {
            c.bank = fresh
        }
        c.params = GDSPDelayParams(type: latest.type, params: params, bank: c.bank?.handle)
        return c
    }

    #if DEBUG
    /// Tests: republish the current unit with `hasParams = 0` (no params
    /// applied at adoption; the unit still borrows the slot's bank, full
    /// state); the slot owns that bank, carried forward like any other.
    /// The dictionary stays, so later publishes compare against it as
    /// before. No UI path publishes this today.
    func republishWithoutParamsForTesting() {
        var c = config.latest
        c.params = GDSPDelayParams(type: c.type, params: nil, bank: c.bank?.handle)
        publish(c)
    }
    #endif

    /// The adopted unit's longest delay in samples at the chain's rate;
    /// 0 with no type or a closed send. Quiescent (after `adoptPending`).
    var longestDelaySamples: Int {
        if let reference { return reference.longestDelaySamples }
        return Int(gdsp_fx_delay_longest(chain, Int32(lane), Int32(sampleRate)))
    }

    /// Quiescent adoption (export snapshot, reset, tests).
    func adoptPending() {
        if config.adoptPending() { adoptCurrent() }
        reference?.adoptPending()
    }

    /// Quiescent: snap the send gate onto its target (a bypass set while
    /// stopped is silent from the first block instead of ramping in).
    func settle() {
        gdsp_fx_delay_settle(chain, Int32(lane))
        reference?.sendGate.settle()
    }

    /// Quiescent: adopt, clear the unit's lines and settle the send.
    func reset() {
        adoptPending()
        gdsp_fx_delay_reset(chain, Int32(lane))
        reference?.reset()
    }

    /// Setup only (`TrackFXChain.referenceMode`): on builds the Swift
    /// reference from the latest publish and the send target; off drops it.
    /// A fresh Swift gate starts open; when the C++ gate is settled at the
    /// target (e.g. a lane bypassed before `prepareTransport` settled it),
    /// the reference gate is settled too, so both sides start alike.
    func setReference(_ on: Bool) {
        guard on else { reference = nil; return }
        let dp = DelayProcessor()
        let latest = config.latest
        if let dict = latest.dict {
            dp.configure(type: latest.type, params: dict, sendOpen: sendTarget > 0)
        } else {
            dp.updateType(latest.type, sampleRate: sampleRate)
            dp.setSendOpen(sendTarget > 0)
        }
        if probe().sendCurrent == sendTarget { dp.sendGate.settle() }
        reference = dp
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
        gdsp_fx_adopt_delay(chain, Int32(lane), slot.pointee.unit?.handle, &slot.pointee.params)
    }

    // MARK: tests

    /// The send gain at the end of the last block (quiescent).
    var sendGain: Float {
        if let reference { return reference.sendGain }
        return probe().sendCurrent
    }

    /// The C++ lane's probe (quiescent), whatever the mode.
    func probe() -> GDSPDelayProbe {
        var p = GDSPDelayProbe()
        gdsp_fx_delay_probe(chain, Int32(lane), &p)
        return p
    }

    #if DEBUG
    var adoptedTypeForTesting: Int { config.current.pointee.type }
    var latestParamsForTesting: [String: Double] { config.latest.dict ?? [:] }
    var adoptedParamsForTesting: [String: Double] { config.current.pointee.dict ?? [:] }
    var adoptedCParamsForTesting: GDSPDelayParams { config.current.pointee.params }
    var adoptedUnitForTesting: DelayUnit? { config.current.pointee.unit }
    var latestUnitForTesting: DelayUnit? { config.latest.unit }
    var adoptedBankForTesting: DelayBank? { config.current.pointee.bank }
    var latestBankForTesting: DelayBank? { config.latest.bank }
    var publishCountForTesting: Int { config.publishCountForTesting }
    #endif
}
