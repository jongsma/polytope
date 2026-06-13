import Foundation

protocol ReverbEffect: AnyObject {
    var name: String { get }

    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func reset()
}

class ReverbProcessor {
    private(set) var type: Int = 0
    private var effect: ReverbEffect?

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

    /// UI thread: push a params dict into the active effect.
    func updateParams(_ params: [String: Double]) {
        effect?.updateParams(params)
    }

    /// Audio thread.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else { return }
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate)
    }

    /// Clear all internal DSP state on the inner effect (delay lines,
    /// reverb feedback buffers, envelope followers). Used before/after
    /// offline export.
    func reset() {
        effect?.reset()
    }
}
