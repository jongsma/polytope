import Foundation

protocol DelayEffect: AnyObject {
    var name: String { get }

    func updateParams(_ params: [String: Double])

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int)

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])

    func reset()
}

extension DelayEffect {
    func updateParams(_ params: [String: Double]) {}

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate,
                params: [:])
    }
}

class DelayProcessor {
    private(set) var type: Int = 0
    private var effect: DelayEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = EuclideanDelay(sampleRate: sampleRate)
        case 2: effect = BBDDelay(sampleRate: sampleRate)
        case 3: effect = PerBandDelay(sampleRate: sampleRate)
        case 4: effect = PitchShiftDelay(sampleRate: sampleRate)
        case 5: effect = WaveguideDelay(sampleRate: sampleRate)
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
