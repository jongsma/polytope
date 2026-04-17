import Foundation
import Accelerate

class TransformerSaturation: MasterBusEffect {
    let name = "Transformer"
    var bypass = false

    let defaultParams: [String: Double] = [
        "xform_drive": 1.8, "xform_sat": 0.4, "xform_hp": 30,
        "xform_resonance": 0.05, "xform_harmonic": 0.3,
        "xform_flux_leak": 0.001, "xform_mix": 0.7, "xform_core": 0
    ]

    // Typed params
    private var drive: Float = 1.8
    private var saturation: Float = 0.4
    private var hpFreq: Double = 30
    private var resonance: Float = 0.05
    private var harmonic: Float = 0.3
    private var fluxLeak: Float = 0.001
    private var mix: Float = 0.7
    private var core: Int = 0

    // Flux state per channel
    private var fluxL: Float = 0
    private var fluxR: Float = 0
    private var fluxPrevL: Float = 0
    private var fluxPrevR: Float = 0

    // Filters
    private var hpL: BiquadFilter
    private var hpR: BiquadFilter
    private var harmonicL: BiquadFilter
    private var harmonicR: BiquadFilter
    private var resonantL: BiquadFilter
    private var resonantR: BiquadFilter

    private var cachedHP: Double = -1
    private let sampleRate: Float

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        self.sampleRate = sr
        hpL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        hpR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        harmonicL = BiquadFilter.bandpass(center: 400, bandwidth: 600, sampleRate: sr)
        harmonicR = BiquadFilter.bandpass(center: 400, bandwidth: 600, sampleRate: sr)
        resonantL = BiquadFilter.bandpass(center: 9000, bandwidth: 3000, sampleRate: sr)
        resonantR = BiquadFilter.bandpass(center: 9000, bandwidth: 3000, sampleRate: sr)
    }

    func updateParams(_ params: [String: Double]) {
        drive      = Float(max(0.5, min(4.0, params["xform_drive"] ?? 1.8)))
        saturation = Float(max(0.0, min(1.0, params["xform_sat"] ?? 0.4)))
        hpFreq     = params["xform_hp"] ?? 30
        resonance  = Float(max(0.0, min(0.3, params["xform_resonance"] ?? 0.05)))
        harmonic   = Float(max(0.0, min(1.0, params["xform_harmonic"] ?? 0.3)))
        fluxLeak   = Float(max(0.0, min(0.05, params["xform_flux_leak"] ?? 0.001)))
        mix        = Float(max(0.0, min(1.0, params["xform_mix"] ?? 0.7)))
        core       = max(0, min(3, Int(params["xform_core"] ?? 0)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let drive = self.drive
        let saturation = self.saturation
        let hpFreq = self.hpFreq
        let resonance = self.resonance
        let harmonic = self.harmonic
        let fluxLeak = self.fluxLeak
        let mix = self.mix
        _ = self.core

        let sr = self.sampleRate

        if hpFreq != cachedHP {
            cachedHP = hpFreq
            hpL = BiquadFilter.highpass(cutoff: Float(hpFreq), sampleRate: sr)
            hpR = BiquadFilter.highpass(cutoff: Float(hpFreq), sampleRate: sr)
        }

        let dt: Float = 1.0 / sr

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP + drive
            let hp1L = hpL.processSample(dryL * drive)
            let hp1R = hpR.processSample(dryR * drive)

            // Flux integration
            fluxL += hp1L * dt
            fluxR += hp1R * dt

            // Saturate flux (polynomial even-harmonic curve)
            fluxL = fluxSaturate(fluxL, sat: saturation)
            fluxR = fluxSaturate(fluxR, sat: saturation)

            // Differentiate back to voltage (multiply by sr cancels dt)
            var outL = (fluxL - fluxPrevL) * sr
            var outR = (fluxR - fluxPrevR) * sr
            fluxPrevL = fluxL
            fluxPrevR = fluxR

            // Flux bleed (prevents DC buildup)
            fluxL *= (1 - fluxLeak)
            fluxR *= (1 - fluxLeak)

            // Even-harmonic shelf boost
            let harmL = harmonicL.processSample(outL)
            let harmR = harmonicR.processSample(outR)
            outL += harmL * harmonic * 0.5
            outR += harmR * harmonic * 0.5

            // Self-resonance injection when level high
            if abs(outL) > 0.7 {
                outL += resonantL.processSample(outL) * resonance
            }
            if abs(outR) > 0.7 {
                outR += resonantR.processSample(outR) * resonance
            }

            // Safety clip
            let cL = tanh(outL)
            let cR = tanh(outR)

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }

    /// Polynomial flux saturation: x * (1 - sat*x^2 * (1 - sat*x^2 * 0.333))
    private func fluxSaturate(_ x: Float, sat: Float) -> Float {
        let x2 = x * x
        return x * (1 - sat * x2 * (1 - sat * x2 * 0.333))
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
