import Foundation

protocol DelayEffect: AnyObject {
    var name: String { get }
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double])
    func reset()
}

class DelayProcessor {
    private(set) var type: Int = 0
    var params: [String: Double] = [:]
    private var effect: DelayEffect?

    func updateType(_ newType: Int, sampleRate: Int) {
        guard newType != type else { return }
        type = newType
        switch newType {
        case 1: effect = EuclideanDelay(sampleRate: sampleRate)
        case 2: effect = BBDDelay(sampleRate: sampleRate)
        case 3: effect = PerBandDelay(sampleRate: sampleRate)
        case 4: effect = PitchShiftDelay(sampleRate: sampleRate)
        // Case 5 will be added as delay classes are implemented
        default: effect = nil
        }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        guard type > 0, let effect else { return }
        effect.process(left: &left, right: &right,
                      frameCount: frameCount, sampleRate: sampleRate,
                      params: params)
    }
}
