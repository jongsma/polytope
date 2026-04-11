import Foundation

class MasterBusChain {
    var effects: [MasterBusEffect] = []
    var params: [String: Double] = [:]

    /// Current compressor gain reduction in dB. Read from UI thread for metering.
    var gainReductionDb: Float {
        (effects.first { $0 is BusCompressor } as? BusCompressor)?.gainReductionDb ?? 0
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        for effect in effects {
            if !effect.bypass {
                effect.process(left: &left, right: &right,
                              frameCount: frameCount, sampleRate: sampleRate,
                              params: params)
            }
        }
    }
}
