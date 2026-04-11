import Foundation

class MasterBusChain {
    var effects: [MasterBusEffect] = []
    var params: [String: Double] = [:]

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
