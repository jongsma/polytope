import Foundation

class MasterBusChain {
    var effects: [MasterBusEffect] = []

    /// Current compressor gain reduction in dB. Read from UI thread for metering.
    var gainReductionDb: Float {
        (effects.first { $0 is BusCompressor } as? BusCompressor)?.gainReductionDb ?? 0
    }

    /// UI thread: push a params dict through to every effect.
    /// Each effect reads only its own keys.
    func updateParams(_ params: [String: Double]) {
        for effect in effects {
            effect.updateParams(params)
        }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        for effect in effects where !effect.bypass {
            effect.process(left: &left, right: &right,
                          frameCount: frameCount, sampleRate: sampleRate)
        }
    }
}
