import Foundation

protocol ReverbEffect: AnyObject {
    var name: String { get }

    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])

    func reset()
}

extension ReverbEffect {
    func updateParams(_ params: [String: Double]) {}

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate,
                params: [:])
    }
}

class ReverbProcessor {
    private(set) var type: Int = 0
    private var effect: ReverbEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = FDNReverb(sampleRate: sampleRate)
        case 2: effect = SpringReverb(sampleRate: sampleRate)
        case 3: effect = DiffusionReverb(sampleRate: sampleRate)
        case 4: effect = GranularReverb(sampleRate: sampleRate)
        case 5: effect = PlateReverb(sampleRate: sampleRate)
        case 6: effect = ModalReverb(sampleRate: sampleRate)
        default: effect = nil
        }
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
}
