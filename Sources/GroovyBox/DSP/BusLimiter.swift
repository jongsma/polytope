import Foundation
import Accelerate

class BusLimiter: MasterBusEffect {
    let name = "Limiter"
    var bypass = false

    let defaultParams: [String: Double] = [
        "lim_ceiling": -0.3,
        "lim_drive": 0
    ]

    private var ceilingDb: Float = -0.3
    /// Pre-limiter input gain in dB (0...12). Boosts the signal into the
    /// envelope follower so the limiter engages without having to push hard
    /// from upstream (e.g. compressor makeup). Output ceiling is unchanged.
    private var driveDb: Float = 0
    private var envelope: Float = 0
    var gainReductionDb: Float = 0

    func updateParams(_ params: [String: Double]) {
        ceilingDb = Float(params["lim_ceiling"] ?? -0.3)
        driveDb = Float(params["lim_drive"] ?? 0)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let ceilingDb = self.ceilingDb
        let driveLinear: Float = pow(10, driveDb / 20)
        let sr = Float(sampleRate)
        let attackCoeff: Float = 1 - exp(-1 / (sr * 0.0001))
        let releaseCoeff: Float = 1 - exp(-1 / (sr * 0.050))
        let kneeWidth: Float = 3.0
        let kneeHalf = kneeWidth / 2

        var peakGR: Float = 0
        for i in 0..<frameCount {
            // Apply input drive first, then the limiter sees the boosted signal.
            let drivenL = left[i] * driveLinear
            let drivenR = right[i] * driveLinear
            let sidechain = max(abs(drivenL), abs(drivenR))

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

            if gain < 1.0 {
                let grDb = -20 * log10(gain)
                if grDb > peakGR { peakGR = grDb }
            }

            left[i] = drivenL * gain
            right[i] = drivenR * gain
        }
        gainReductionDb = peakGR
    }
}
