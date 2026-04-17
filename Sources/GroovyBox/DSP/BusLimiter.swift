import Foundation
import Accelerate

class BusLimiter: MasterBusEffect {
    let name = "Limiter"
    var bypass = false

    let defaultParams: [String: Double] = [
        "lim_ceiling": -0.3
    ]

    private var ceilingDb: Float = -0.3
    private var envelope: Float = 0

    func updateParams(_ params: [String: Double]) {
        ceilingDb = Float(params["lim_ceiling"] ?? -0.3)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let ceilingDb = self.ceilingDb
        let sr = Float(sampleRate)
        let attackCoeff: Float = 1 - exp(-1 / (sr * 0.0001))
        let releaseCoeff: Float = 1 - exp(-1 / (sr * 0.050))
        let kneeWidth: Float = 3.0
        let kneeHalf = kneeWidth / 2

        for i in 0..<frameCount {
            let sidechain = max(abs(left[i]), abs(right[i]))

            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            let dbInput = 20 * log10(max(envelope, 1e-6))

            let gain: Float
            if dbInput < ceilingDb - kneeHalf {
                gain = 1.0
            } else if dbInput > ceilingDb + kneeHalf {
                gain = pow(10, (ceilingDb - dbInput) / 20)
            } else {
                let x = dbInput - (ceilingDb - kneeHalf)
                let dbReduction = (x * x) / (2 * kneeWidth)
                gain = pow(10, -dbReduction / 20)
            }

            left[i] *= gain
            right[i] *= gain
        }
    }

    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
