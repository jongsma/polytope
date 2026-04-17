import Foundation
import Accelerate

class BusCompressor: MasterBusEffect {
    let name = "Compressor"
    var bypass = false

    let defaultParams: [String: Double] = [
        "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
        "comp_release": 0, "comp_makeup": 0, "comp_mix": 1.0
    ]

    // Typed params (atomic single-word stores on ARM64)
    private var threshold: Float = -12
    private var ratio: Float = 4
    private var attackMs: Float = 3
    private var releaseMs: Float = 0
    private var makeupDb: Float = 0
    private var mix: Float = 1.0

    // Internal state
    private var envelope: Float = 0
    private var slowEnvelope: Float = 0
    var gainReductionDb: Float = 0

    func updateParams(_ params: [String: Double]) {
        threshold = Float(params["comp_threshold"] ?? -12)
        ratio     = max(Float(params["comp_ratio"] ?? 4), 1)
        attackMs  = max(Float(params["comp_attack"] ?? 3), 0.1)
        releaseMs = Float(params["comp_release"] ?? 0)
        makeupDb  = Float(params["comp_makeup"] ?? 0)
        mix       = Float(params["comp_mix"] ?? 1.0)
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let threshold = self.threshold
        let ratio = self.ratio
        let attackMs = self.attackMs
        let releaseMs = self.releaseMs
        let makeupDb = self.makeupDb
        let mix = self.mix

        let sr = Float(sampleRate)
        let attackCoeff = 1 - exp(-1 / (sr * attackMs / 1000))

        let autoRelease = releaseMs < 1
        let fastReleaseMs: Float = 50
        let slowReleaseMs: Float = 200 * ratio / 4
        let releaseCoeff: Float
        let slowReleaseCoeff: Float

        if autoRelease {
            releaseCoeff = 1 - exp(-1 / (sr * fastReleaseMs / 1000))
            slowReleaseCoeff = 1 - exp(-1 / (sr * slowReleaseMs / 1000))
        } else {
            releaseCoeff = 1 - exp(-1 / (sr * releaseMs / 1000))
            slowReleaseCoeff = releaseCoeff
        }

        let makeupLinear = pow(10, makeupDb / 20)
        let dryMix = 1 - mix
        let wetMix = mix

        var dryL = [Float](repeating: 0, count: frameCount)
        var dryR = [Float](repeating: 0, count: frameCount)
        if mix < 0.999 {
            vDSP_mmov(left, &dryL, vDSP_Length(frameCount), 1,
                      vDSP_Length(frameCount), vDSP_Length(frameCount))
            vDSP_mmov(right, &dryR, vDSP_Length(frameCount), 1,
                      vDSP_Length(frameCount), vDSP_Length(frameCount))
        }

        var peakGR: Float = 0
        for i in 0..<frameCount {
            let sidechain = max(abs(left[i]), abs(right[i]))

            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            let dbGain: Float
            if autoRelease {
                let slowCoeff = sidechain > slowEnvelope ? attackCoeff : slowReleaseCoeff
                slowEnvelope += (sidechain - slowEnvelope) * slowCoeff
                let effectiveEnv = max(envelope, slowEnvelope)
                let dbInput = 20 * log10(max(effectiveEnv, 1e-6))
                let dbOver = max(0, dbInput - threshold)
                dbGain = dbOver * (1 - 1 / ratio)
            } else {
                let dbInput = 20 * log10(max(envelope, 1e-6))
                let dbOver = max(0, dbInput - threshold)
                dbGain = dbOver * (1 - 1 / ratio)
            }

            let gain = pow(10, -dbGain / 20) * makeupLinear
            left[i] *= gain
            right[i] *= gain
            if dbGain > peakGR { peakGR = dbGain }
        }
        gainReductionDb = peakGR

        if mix < 0.999 {
            var wet = wetMix
            var dry = dryMix
            vDSP_vsmul(left, 1, &wet, &left, 1, vDSP_Length(frameCount))
            vDSP_vsma(dryL, 1, &dry, left, 1, &left, 1, vDSP_Length(frameCount))
            vDSP_vsmul(right, 1, &wet, &right, 1, vDSP_Length(frameCount))
            vDSP_vsma(dryR, 1, &dry, right, 1, &right, 1, vDSP_Length(frameCount))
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
