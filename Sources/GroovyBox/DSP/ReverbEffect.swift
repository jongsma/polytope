import Foundation

protocol ReverbEffect: AnyObject {
    var name: String { get }

    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func reset()

    /// Audio thread, once per block before `process`. `mod` holds this
    /// track's LFO offsets (normalised knob space). The effect copies the
    /// offsets it reads into its own fields and derives effective values
    /// from its `updateParams` bases. Must not allocate, lock or rebuild
    /// topology. Effects not yet migrated use the no-op default.
    func applyModulation(_ mod: FXModulation)

    /// The pre-delay at the current params, in samples at
    /// `Const.sampleRate`; 0 for types without one. UI thread.
    var predelaySamples: Int { get }
}

extension ReverbEffect {
    func applyModulation(_ mod: FXModulation) {}
    var predelaySamples: Int { 0 }
}

class ReverbProcessor {
    private(set) var type: Int = 0
    private var effect: ReverbEffect?
    /// The ramped input send (track FX bypass). It belongs to the processor,
    /// not the effect, so `updateType` keeps it. See `FXSendGate`.
    let sendGate = FXSendGate()

    /// UI thread: open or close the input send. A closed send lets the
    /// reverb tail ring out while the dry signal passes at unity.
    func setSendOpen(_ open: Bool) {
        sendGate.target = open ? 1 : 0
    }

    var sendTarget: Float { sendGate.target }
    var sendGain: Float { sendGate.current }

    /// The active effect's pre-delay in samples; 0 with no type or a
    /// closed send. UI thread (export).
    var predelaySamples: Int {
        guard type > 0, sendTarget > 0, let effect else { return 0 }
        return effect.predelaySamples
    }

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        // Thread-safety posture (accepted codebase pattern): this method runs on the
        // UI thread; process() runs on the audio thread.  See DelayProcessor.updateType
        // for the full rationale and the accepted trade-off (single assignment after
        // full construction; NaN flush guards recover a corrupted boundary block).
        //
        // Build + configure the new instance fully BEFORE the single reference
        // assignment so the audio thread never sees a partially-initialised engine.
        let newEffect: (any ReverbEffect)?
        switch newType {
        case 1: newEffect = FDNReverb(sampleRate: sampleRate)
        case 2: newEffect = SpringReverb(sampleRate: sampleRate)
        case 3: newEffect = DiffusionReverb(sampleRate: sampleRate)
        case 4: newEffect = GranularReverb(sampleRate: sampleRate)
        case 5: newEffect = PlateReverb(sampleRate: sampleRate)
        case 6: newEffect = ModalReverb(sampleRate: sampleRate)
        default: newEffect = nil
        }
        // Single assignment after full construction.
        effect = newEffect
    }

    /// UI thread: set the type and params, and open or close the send
    /// (closed for a bypassed lane). The engine's setter and the export
    /// snapshot both configure a reverb through this.
    func configure(type: Int, params: [String: Double], sendOpen: Bool) {
        updateType(type, sampleRate: Const.sampleRate)
        updateParams(params)
        setSendOpen(sendOpen)
    }

    /// UI thread: push a params dict into the active effect.
    func updateParams(_ params: [String: Double]) {
        effect?.updateParams(params)
    }

    /// Audio thread.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else {
            sendGate.settle()
            return
        }
        if frameCount > sendGate.capacity && !sendGate.isOpenAndSettled {
            // Export processes a whole file in one call; the callback never
            // exceeds the gate's scratch. See `FXSendGate.processInChunks`.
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

    /// Audio thread, before `process`.
    func applyModulation(_ mod: FXModulation) {
        guard type > 0, let effect else { return }
        effect.applyModulation(mod)
    }

    /// Clear all internal DSP state on the inner effect (delay lines,
    /// reverb feedback buffers, envelope followers). Used before/after
    /// offline export.
    func reset() {
        effect?.reset()
        sendGate.settle()
    }
}
