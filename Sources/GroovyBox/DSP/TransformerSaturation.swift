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
    private var cachedCore: Int = -1
    private var cachedResFreq: Float = -1
    private var cachedHarmCenter: Float = -1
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
        let core = max(0, min(Self.corePresets.count - 1, self.core))
        let preset = Self.corePresets[core]

        let sr = self.sampleRate

        // HP is a multiplier on top of the preset's base cutoff. User's
        // knob default (30) is neutral (1x); 60 doubles the cutoff; 15
        // halves it. Custom preset (hpFreq = -1) uses 30 as its base so
        // the user's knob acts as an absolute value there.
        let presetHp: Float = preset.hpFreq > 0 ? preset.hpFreq : 30
        let effectiveHpFreq = presetHp * (Float(hpFreq) / 30.0)
        let effectiveSat = max(0, min(1, saturation * preset.satMul))
        let effectiveHarm = harmonic * preset.harmMul

        // Rebuild HP biquad when effective cutoff changes.
        // updateCoefficients preserves filter state so preset switches
        // do not click.
        if Double(effectiveHpFreq) != cachedHP {
            cachedHP = Double(effectiveHpFreq)
            let newL = BiquadFilter.highpass(cutoff: effectiveHpFreq, sampleRate: sr)
            let newR = BiquadFilter.highpass(cutoff: effectiveHpFreq, sampleRate: sr)
            hpL.updateCoefficients(from: newL)
            hpR.updateCoefficients(from: newR)
        }

        // Rebuild resonant + harmonic biquads when preset changes.
        if core != cachedCore {
            cachedCore = core
            cachedResFreq = preset.resFreq
            cachedHarmCenter = preset.harmCenter
            let rL = BiquadFilter.bandpass(center: preset.resFreq, bandwidth: 6000, sampleRate: sr)
            let rR = BiquadFilter.bandpass(center: preset.resFreq, bandwidth: 6000, sampleRate: sr)
            let hL = BiquadFilter.bandpass(center: preset.harmCenter, bandwidth: 600, sampleRate: sr)
            let hR = BiquadFilter.bandpass(center: preset.harmCenter, bandwidth: 600, sampleRate: sr)
            resonantL.updateCoefficients(from: rL)
            resonantR.updateCoefficients(from: rR)
            harmonicL.updateCoefficients(from: hL)
            harmonicR.updateCoefficients(from: hR)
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

            // Pre-scale flux into the polynomial's bite zone (flux magnitudes
            // at typical audio levels are ~0.001-0.01 but the fluxSaturate
            // curve only bends meaningfully above ~0.3). Scale up before
            // saturation, scale back afterwards -- the nonlinearity now
            // engages on real-world signals. fluxScale=150 maps 0.003 peak
            // flux into ~0.45 for the polynomial.
            let fluxScale: Float = 150
            fluxL = fluxSaturate(fluxL * fluxScale, sat: effectiveSat) / fluxScale
            fluxR = fluxSaturate(fluxR * fluxScale, sat: effectiveSat) / fluxScale

            // Differentiate back to voltage (multiply by sr cancels dt)
            var outL = (fluxL - fluxPrevL) * sr
            var outR = (fluxR - fluxPrevR) * sr
            fluxPrevL = fluxL
            fluxPrevR = fluxR

            // Flux bleed (prevents DC buildup)
            fluxL *= (1 - fluxLeak)
            fluxR *= (1 - fluxLeak)

            // Even-harmonic shelf boost with preset-scaled trim.
            // Coefficient 1.5 (was 0.5) so the knob has audible reach
            // at typical master-bus levels.
            let harmL = harmonicL.processSample(outL)
            let harmR = harmonicR.processSample(outR)
            outL += harmL * effectiveHarm * 1.5
            outR += harmR * effectiveHarm * 1.5

            // Self-resonance injection when level high. Coefficient 3.0
            // (was implicit 1.0) so at max reso=0.3 the injected band
            // reaches 0.9x the bandpass output -- perceptibly bright.
            // Threshold 0.3 so resonance fires at real master-bus program
            // levels, not only on extreme peaks.
            if abs(outL) > 0.3 {
                outL += resonantL.processSample(outL) * resonance * 3.0
            }
            if abs(outR) > 0.3 {
                outR += resonantR.processSample(outR) * resonance * 3.0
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

    /// Core preset table.
    /// Each tuple: (saturationMul, hpFreq, resonantFreq, harmMul, harmCenter).
    /// Index: 0=Neve, 1=API, 2=Vintage, 3=Custom.
    /// For Custom, hpFreq of -1 means "use the user's xform_hp knob".
    private static let corePresets: [(satMul: Float, hpFreq: Float, resFreq: Float,
                                       harmMul: Float, harmCenter: Float)] = [
        (1.0, 30,  9000,  1.0, 400),   // 0: Neve -- warm, generous 2nd
        (0.7, 50, 12000,  0.6, 300),   // 1: API -- punchy, tighter LF
        (1.4, 20,  7000,  1.3, 500),   // 2: Vintage -- more colour, rounder top
        (1.0, -1,  9000,  1.0, 400),   // 3: Custom -- hpFreq=-1 means use knob
    ]
}
