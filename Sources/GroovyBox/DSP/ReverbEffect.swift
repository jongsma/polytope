import Foundation

protocol ReverbEffect: AnyObject {
    var name: String { get }

    /// Apply `params`. On the Swift reference path
    /// (`TrackFXChain.referenceMode`; the live path is `TrackReverb` and the
    /// C++ lane) this runs on the audio thread, at adoption
    /// (`ReverbProcessor.applyModulation`): no allocation, free or
    /// lock, and no reference to `params` or its keys may be stored (read
    /// them into typed fields). Tests and tools may call it directly, off
    /// the audio thread.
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

    /// The pre-delay at the current params, in samples at
    /// `Const.sampleRate`; 0 for types without one. UI thread.
    var predelaySamples: Int { get }

    /// Audio thread, at adoption: a new snap epoch marks the effect fresh
    /// (see `DelayEffect.markFresh`). No-op without length glides.
    func markFresh()
}

extension ReverbEffect {
    func applyModulation(_ mod: FXModulation) {}
    var predelaySamples: Int { 0 }
    func markFresh() {}
}

/// A reverb lane's full state as the UI publishes it (see `DelayConfig`).
struct ReverbConfig {
    var type: Int = 0
    var effect: (any ReverbEffect)?
    /// nil: nothing to apply (a new effect from `updateType`, at its
    /// defaults); any other value, empty included, is applied at adoption.
    var params: [String: Double]?
    /// Knob length glide (ruling 14): see `DelayConfig.snapEpoch`.
    var snapEpoch: UInt32 = 0
}

/// One track's reverb on the Swift reference path
/// (`TrackFXChain.referenceMode`; the live path is `TrackReverb` and the C++
/// lane), handed to the audio thread like `DelayProcessor` (no reverb
/// allocates in `updateParams`, so there is no `prepare`).
class ReverbProcessor {
    private let config = TripleBuffer(ReverbConfig())
    /// Writer and reader sides of the snap epoch (see `DelayProcessor`).
    private var snapEpoch: UInt32 = 0
    private var snapEpochPending = false
    private var epochEffect: ObjectIdentifier?
    private var appliedEpoch: UInt32 = 0
    /// The ramped input send (track FX bypass). It belongs to the processor,
    /// not the effect, so a type change keeps it. See `FXSendGate`.
    let sendGate = FXSendGate()

    /// The published type (UI thread).
    var type: Int { config.latest.type }

    /// UI thread: open or close the input send. A closed send lets the
    /// reverb tail ring out while the dry signal passes at unity.
    func setSendOpen(_ open: Bool) {
        sendGate.target = open ? 1 : 0
    }

    var sendTarget: Float { sendGate.target }
    var sendGain: Float { sendGate.current }

    /// The adopted effect's pre-delay in samples; 0 with no type or a
    /// closed send. Read after `adoptPending()`, with no render running
    /// (export).
    var predelaySamples: Int {
        let c = config.current
        guard c.pointee.type > 0, sendTarget > 0, let effect = c.pointee.effect else { return 0 }
        return effect.predelaySamples
    }

    static func makeEffect(type: Int, sampleRate: Int) -> (any ReverbEffect)? {
        switch type {
        case 1: return FDNReverb(sampleRate: sampleRate)
        case 2: return SpringReverb(sampleRate: sampleRate)
        case 3: return DiffusionReverb(sampleRate: sampleRate)
        case 4: return GranularReverb(sampleRate: sampleRate)
        case 5: return PlateReverb(sampleRate: sampleRate)
        case 6: return ModalReverb(sampleRate: sampleRate)
        default: return nil
        }
    }

    /// UI thread: switch to a new effect of `newType` at its default
    /// params. Publishes; nothing changes for the same type.
    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != config.latest.type else { return }
        publish(ReverbConfig(type: newType,
                                    effect: Self.makeEffect(type: newType, sampleRate: sampleRate)))
    }

    /// UI thread: set the type and params, and open or close the send
    /// (closed for a bypassed lane), as one publish. The engine's setter
    /// and the export snapshot both configure a reverb through this.
    func configure(type newType: Int, params: [String: Double], sendOpen: Bool) {
        let latest = config.latest
        if newType != latest.type {
            publish(ReverbConfig(
                type: newType,
                effect: Self.makeEffect(type: newType, sampleRate: Const.sampleRate),
                params: params))
        } else if params != latest.params {
            var c = latest
            c.params = params
            publish(c)
        }
        setSendOpen(sendOpen)
    }

    /// UI thread: publish new params for the current effect.
    func updateParams(_ params: [String: Double]) {
        var c = config.latest
        guard c.effect != nil, params != c.params else { return }
        c.params = params
        publish(c)
    }

    /// UI thread: every publish carries the current snap epoch.
    private func publish(_ c: ReverbConfig) {
        var c = c
        c.snapEpoch = snapEpoch
        snapEpochPending = false
        config.publish(c)
    }

    /// UI thread: a new snap epoch for the next publish (see
    /// `DelayProcessor.bumpSnapEpoch`).
    func bumpSnapEpoch() {
        snapEpoch &+= 1
        snapEpochPending = true
    }

    /// UI thread: publish the bumped epoch unless a publish carried it.
    func publishPendingSnapEpoch() {
        guard snapEpochPending else { return }
        publish(config.latest)
    }

    /// Reader side: apply the adopted config's params. Audio thread (from
    /// `applyModulation`), or quiescent (`adoptPending`). A new snap epoch
    /// marks the effect fresh first (as `gdsp_reverb_update`).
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
        effect.updateParams(params)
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
    /// reverb feedback buffers, envelope followers), after adopting any
    /// pending config. Only while no thread renders this processor.
    func reset() {
        adoptPending()
        config.current.pointee.effect?.reset()
        sendGate.settle()
    }
}
