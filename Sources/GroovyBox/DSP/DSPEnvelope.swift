import Foundation

func expDecayEnvelope(sampleCount: Int, decay: Float, sampleRate: Int) -> [Float] {
    let sr = Float(sampleRate)
    let d = max(decay, Const.minDecay)
    return (0..<sampleCount).map { i in
        exp(-Float(i) / sr / d)
    }
}
