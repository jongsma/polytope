import Foundation

protocol DelayEffect: AnyObject {
    var name: String { get }

    /// Apply `params`. On the Swift reference path
    /// (`TrackFXChain.referenceMode`; the live path is `TrackDelay` and the
    /// C++ lane) this runs on the audio thread, at adoption
    /// (`DelayProcessor.applyModulation`): no allocation, free or
    /// lock, and no reference to `params` or its keys may be stored (read
    /// them into typed fields). Anything that must allocate goes into
    /// `prepare`. Tests and tools may call it directly, off the audio thread.
    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func reset()

    /// Audio thread, once per block before `process`. `mod` holds this
    /// track's LFO offsets (normalised knob space). The effect copies the
    /// offsets it reads into its own fields and derives effective values
    /// from its `updateParams` bases. Must not allocate, lock or rebuild
    /// topology.
    func applyModulation(_ mod: FXModulation)

    /// The longest time from input to an echo at the current params, in
    /// samples at `Const.sampleRate` (BPM sync included, since the synced
    /// time arrives as `dl_time`; LFO offsets not). RING OUT holds at
    /// least this long so it does not end between echoes. UI thread.
    var longestDelaySamples: Int { get }

    /// UI thread: build whatever `updateParams(_:prepared:)` would have to
    /// allocate for `params` (`previous` is the last published params of
    /// this effect instance, nil for a new one). Static, so it reads no
    /// audio-owned state (plan review 5). nil: nothing to prepare (the
    /// processor then carries the previous result forward).
    static func prepare(_ params: [String: Double], previous: [String: Double]?,
                        sampleRate: Int) -> AnyObject?

    /// Audio thread, at adoption: apply `params` using `prepared` (from
    /// `prepare`, or carried forward). No allocation or free, and no
    /// reference to `params` or its keys is kept.
    func updateParams(_ params: [String: Double], prepared: AnyObject?)

    /// Audio thread, at adoption: a new snap epoch (Play, a load) marks the
    /// effect fresh, so its next block starts on the set lengths instead of
    /// gliding (knob length glide, ruling 14). Sets only the fresh-start
    /// sentinels; no allocation. No-op for an effect without length glides.
    func markFresh()
}

extension DelayEffect {
    func applyModulation(_ mod: FXModulation) {}
    var longestDelaySamples: Int { 0 }
    static func prepare(_ params: [String: Double], previous: [String: Double]?,
                        sampleRate: Int) -> AnyObject? { nil }
    func updateParams(_ params: [String: Double], prepared: AnyObject?) {
        updateParams(params)
    }
    func markFresh() {}
}

/// A delay lane's full state as the UI publishes it: the type, the effect
/// instance (built on the UI thread), its params and what `prepare` built
/// for them. The hand-off's slots are the only owners of the effect, so it
/// is freed only on the UI thread, when the writer overwrites a slot.
struct DelayConfig {
    var type: Int = 0
    var effect: (any DelayEffect)?
    /// nil: nothing to apply (a new effect from `updateType`, at its
    /// defaults). Any other value, empty included, is applied at adoption
    /// together with `prepared`, so the effect always borrows what the
    /// adopted slot holds.
    var params: [String: Double]?
    var prepared: AnyObject?
    /// Knob length glide (ruling 14): a value different from the one the
    /// adopted effect last applied marks it fresh (`markFresh`).
    var snapEpoch: UInt32 = 0
}

/// One track's delay on the Swift reference path
/// (`TrackFXChain.referenceMode`; the live path is `TrackDelay` and the C++
/// lane): the UI configures it through a `TripleBuffer` of
/// `DelayConfig`, the audio thread adopts the newest config once per block
/// in `applyModulation` (applying its params there) and renders it in
/// `process`, read in place (no copy of the config, its effect or its
/// params outlives the next adoption). `adoptPending()` adopts while no
/// thread renders (export snapshot, `reset`, standalone tests).
class DelayProcessor {
    private let config = TripleBuffer(DelayConfig())
    /// Writer side: the snap epoch every publish carries, and whether a
    /// bump still waits for its publish (`bumpSnapEpoch`).
    private var snapEpoch: UInt32 = 0
    private var snapEpochPending = false
    /// Reader side (audio thread): the effect whose epoch was last applied
    /// and that epoch (`gdsp_delay_update`'s epochSeen / snapEpoch).
    private var epochEffect: ObjectIdentifier?
    private var appliedEpoch: UInt32 = 0
    /// The ramped input send (track FX bypass). It belongs to the processor,
    /// not the effect, so a type change keeps it. See `FXSendGate`.
    let sendGate = FXSendGate()

    /// The published type (UI thread).
    var type: Int { config.latest.type }

    /// UI thread: open or close the input send. A closed send lets the
    /// delay tail ring out while the dry signal passes at unity.
    func setSendOpen(_ open: Bool) {
        sendGate.target = open ? 1 : 0
    }

    var sendTarget: Float { sendGate.target }
    var sendGain: Float { sendGate.current }

    /// The adopted effect's longest delay in samples; 0 with no type or a
    /// closed send. Read after `adoptPending()`, with no render running
    /// (export).
    var longestDelaySamples: Int {
        let c = config.current
        guard c.pointee.type > 0, sendTarget > 0, let effect = c.pointee.effect else { return 0 }
        return effect.longestDelaySamples
    }

    static func makeEffect(type: Int, sampleRate: Int) -> (any DelayEffect)? {
        switch type {
        case 1: return EuclideanDelay(sampleRate: sampleRate)
        case 2: return BBDDelay(sampleRate: sampleRate)
        case 3: return PerBandDelay(sampleRate: sampleRate)
        case 4: return PitchShiftDelay(sampleRate: sampleRate)
        case 5: return WaveguideDelay(sampleRate: sampleRate)
        default: return nil
        }
    }

    /// UI thread: switch to a new effect of `newType` at its default
    /// params. Publishes; nothing changes for the same type.
    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != config.latest.type else { return }
        publish(DelayConfig(type: newType,
                                   effect: Self.makeEffect(type: newType, sampleRate: sampleRate)))
    }

    /// UI thread: set the type and params, and open or close the send
    /// (closed for a bypassed lane), as one publish. The engine's setter
    /// and the export snapshot both configure a delay through this.
    func configure(type newType: Int, params: [String: Double], sendOpen: Bool) {
        let latest = config.latest
        if newType != latest.type {
            let effect = Self.makeEffect(type: newType, sampleRate: Const.sampleRate)
            let prepared = effect.flatMap {
                Swift.type(of: $0).prepare(params, previous: nil, sampleRate: Const.sampleRate)
            }
            publish(DelayConfig(type: newType, effect: effect, params: params,
                                       prepared: prepared))
        } else if params != latest.params {
            publish(next(latest, params: params))
        }
        setSendOpen(sendOpen)
    }

    /// UI thread: publish new params for the current effect.
    func updateParams(_ params: [String: Double]) {
        let latest = config.latest
        guard latest.effect != nil, params != latest.params else { return }
        publish(next(latest, params: params))
    }

    /// `latest` with `params`, `prepare`d against the previous params; the
    /// previous prepared object is carried forward when nothing new was
    /// built, so a slot always holds what the effect borrows.
    private func next(_ latest: DelayConfig, params: [String: Double]) -> DelayConfig {
        var c = latest
        c.params = params
        if let effect = latest.effect,
           let fresh = Swift.type(of: effect).prepare(params, previous: latest.params,
                                                      sampleRate: Const.sampleRate) {
            c.prepared = fresh
        }
        return c
    }

    /// UI thread: every publish carries the current snap epoch.
    private func publish(_ c: DelayConfig) {
        var c = c
        c.snapEpoch = snapEpoch
        snapEpochPending = false
        config.publish(c)
    }

    /// UI thread (knob length glide, ruling 14): a new snap epoch for the
    /// next publish. `publishPendingSnapEpoch` publishes it when nothing
    /// else did, so the epoch always reaches the audio side.
    func bumpSnapEpoch() {
        snapEpoch &+= 1
        snapEpochPending = true
    }

    /// UI thread: publish the latest config with the bumped epoch, unless a
    /// publish since the bump already carried it.
    func publishPendingSnapEpoch() {
        guard snapEpochPending else { return }
        publish(config.latest)
    }

    /// Reader side: adopt the newest config and apply its params. Audio
    /// thread (from `applyModulation`), or quiescent (`adoptPending`). A
    /// new snap epoch marks the effect fresh first (as `gdsp_delay_update`).
    private func applyAdopted() {
        let c = config.current
        guard let params = c.pointee.params, let effect = c.pointee.effect else { return }
        let id = ObjectIdentifier(effect)
        if epochEffect != id {
            epochEffect = id
        } else if c.pointee.snapEpoch != appliedEpoch {
            effect.markFresh()
        }
        appliedEpoch = c.pointee.snapEpoch
        effect.updateParams(params, prepared: c.pointee.prepared)
    }

    /// Quiescent adoption: only while no thread renders this processor.
    func adoptPending() {
        if config.adoptPending() { applyAdopted() }
    }

    /// The effect the audio side renders (tests).
    var adoptedEffectForTesting: AnyObject? { config.current.pointee.effect }

    /// The type the audio side renders (tests; no render running).
    var adoptedTypeForTesting: Int { config.current.pointee.type }

    /// The effect of the last publish (tests, UI thread).
    var latestEffectForTesting: AnyObject? { config.latest.effect }

    /// The params of the last publish and of the adopted config (tests;
    /// the adopted one only while no render runs).
    var latestParamsForTesting: [String: Double] { config.latest.params ?? [:] }
    var adoptedParamsForTesting: [String: Double] { config.current.pointee.params ?? [:] }

    /// The prepared payload of the adopted config (tests; no render running).
    var adoptedPreparedForTesting: AnyObject? { config.current.pointee.prepared }

    #if DEBUG
    /// Publishes so far (tests).
    var publishCountForTesting: Int { config.publishCountForTesting }
    #endif

    /// Audio thread. Renders the adopted config; never adopts.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let c = config.current
        guard c.pointee.type > 0, let effect = c.pointee.effect else {
            sendGate.settle()
            return
        }
        if frameCount > sendGate.capacity && !sendGate.isOpenAndSettled {
            // Exports render in `OfflineRender.blockSize` blocks and the
            // callback never exceeds the gate's scratch, so only a direct
            // caller (tests) gets here. See `FXSendGate.processInChunks`.
            sendGate.processInChunks(left: &left, right: &right, frameCount: frameCount) { l, r, n in
                effect.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
            }
            return
        }
        let gated = sendGate.beginBlock(left: &left, right: &right, frameCount: frameCount)
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate)
        if gated {
            sendGate.endBlock(left: &left, right: &right, frameCount: frameCount)
        }
    }

    /// Audio thread, once per block before `process`: adopts the newest
    /// config (plan review 7), then hands the LFO offsets to the effect.
    func applyModulation(_ mod: FXModulation) {
        if config.acquire() { applyAdopted() }
        let c = config.current
        guard c.pointee.type > 0, let effect = c.pointee.effect else { return }
        effect.applyModulation(mod)
    }

    /// Clear all internal DSP state on the inner effect (delay lines,
    /// filter memory, LFO phase), after adopting any pending config. Only
    /// while no thread renders this processor (stopped, export).
    func reset() {
        adoptPending()
        config.current.pointee.effect?.reset()
        sendGate.settle()
    }
}
