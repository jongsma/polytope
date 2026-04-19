import Foundation
import Accelerate

class ValveAmplifier: MasterBusEffect {
    let name = "Valve"
    var bypass = false

    let defaultParams: [String: Double] = [
        "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 0.3,
        "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0.0,
        "valve_out_gain": 0.7, "valve_mix": 0.6, "valve_tube": 0
    ]

    // Typed params
    private var drive: Float = 2.0
    private var bias: Float = 0.5
    private var sagAmt: Float = 0.3
    private var sagAtkMs: Float = 10
    private var sagRelMs: Float = 250
    private var even: Float = 0.0
    private var outGain: Float = 0.7
    private var mix: Float = 0.6
    private var tubeIdx: Int = 0

    // Sag envelope state per channel
    private var envL: Float = 0
    private var envR: Float = 0
    private var sagL: Float = 0
    private var sagR: Float = 0

    // Input/output highpass
    private var inHPL: BiquadFilter
    private var inHPR: BiquadFilter
    private var outHPL: BiquadFilter
    private var outHPR: BiquadFilter

    // Tube mu presets: 12AX7, 12AU7, EF86, 6SL7, Custom
    private static let tubeMus: [Float] = [100, 20, 200, 70, 100]

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        inHPL = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        inHPR = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        outHPL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        outHPR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
    }

    func updateParams(_ params: [String: Double]) {
        drive     = Float(max(0.5, min(6.0, params["valve_drive"] ?? 2.0)))
        bias      = Float(max(0.3, min(0.8, params["valve_bias"] ?? 0.5)))
        sagAmt    = Float(max(0.0, min(1.0, params["valve_sag_amt"] ?? 0.3)))
        sagAtkMs  = Float(max(1.0, min(50.0, params["valve_sag_atk"] ?? 10)))
        sagRelMs  = Float(max(50.0, min(1000.0, params["valve_sag_rel"] ?? 250)))
        even      = Float(max(0.0, min(1.0, params["valve_even"] ?? 0.0)))
        outGain   = Float(max(0.1, min(2.0, params["valve_out_gain"] ?? 0.7)))
        mix       = Float(max(0.0, min(1.0, params["valve_mix"] ?? 0.6)))
        tubeIdx   = max(0, min(4, Int(params["valve_tube"] ?? 0)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let drive = self.drive
        let bias = self.bias
        let sagAmt = self.sagAmt
        let sagAtkMs = self.sagAtkMs
        let sagRelMs = self.sagRelMs
        let even = self.even
        let outGain = self.outGain
        let mix = self.mix
        let tubeIdx = self.tubeIdx
        let mu = Self.tubeMus[tubeIdx]

        let sr = Float(sampleRate)
        let envAtk = envCoeff(timeMs: 0.5, sampleRate: sr)
        let sagAtk = envCoeff(timeMs: sagAtkMs, sampleRate: sr)
        let sagRel = envCoeff(timeMs: sagRelMs, sampleRate: sr)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP
            let hpL = inHPL.processSample(dryL)
            let hpR = inHPR.processSample(dryR)

            // Triode curve
            let triL = triodeCurve(hpL, mu: mu, drive: drive, bias: bias)
            let triR = triodeCurve(hpR, mu: mu, drive: drive, bias: bias)

            // Plate sag envelope
            envL += (abs(triL) - envL) * envAtk
            envR += (abs(triR) - envR) * envAtk
            let sagCoL: Float = envL > sagL ? sagAtk : sagRel
            let sagCoR: Float = envR > sagR ? sagAtk : sagRel
            sagL += (envL - sagL) * sagCoL
            sagR += (envR - sagR) * sagCoR
            // 3× multiplier gives ~-5 dB at max sagAmt with typical program
            // levels; the previous coefficient of 1 produced only ~-2 dB,
            // below the perceptibility threshold for "pumping" character.
            let sagGainL = 1.0 / (1.0 + 3.0 * sagAmt * sagL)
            let sagGainR = 1.0 / (1.0 + 3.0 * sagAmt * sagR)

            var outL = triL * sagGainL * outGain
            var outR = triR * sagGainR * outGain

            // Output HP
            outL = outHPL.processSample(outL)
            outR = outHPR.processSample(outR)

            // Even harmonic trim. outL² (no sign multiplication) is an even
            // function of outL, so for a sine input it generates a 2nd-harmonic
            // component (plus a DC offset removed by the outHP). Coefficient
            // 1.0 puts max even at ~-16 dB below fundamental on typical
            // program material -- clearly audible tube warmth. Previous 0.5
            // was at -22 dB; user reported it as too subtle.
            if even > 0.01 {
                outL = outL + even * 1.0 * (outL * outL)
                outR = outR + even * 1.0 * (outR * outR)
            }

            // Safety clamp -- hard limit at 0.98 preserves asymmetric peaks
            // (especially from off-center BIAS) instead of squashing them
            // through a tanh curve. Same pattern used by TapeMachine.
            let cL = max(-0.98, min(0.98, outL))
            let cR = max(-0.98, min(0.98, outR))

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }

    /// Child-Langmuir 3/2 power law triode, push-pull approximation.
    /// pow(x, 1.5) is approximated as x * sqrt(x) for x >= 0.
    /// Bias is centered at 0.5 (symmetric); moves the cutoff point at
    /// audio-unit signal scale rather than triode-physical scale. At
    /// bias=0.5 the two halves clip symmetrically; at bias=0.3 the
    /// positive half cuts off earlier (cold biasing); at bias=0.8 both
    /// halves conduct (hot biasing, more second harmonic).
    private func triodeCurve(_ x: Float, mu: Float, drive: Float, bias: Float) -> Float {
        let vgk = x * drive
        // 3x scaling maps the knob range (0.3 to 0.8) to b = (-0.6 ... +0.9).
        // At the extremes this pushes the triode toward half-wave rectification
        // (one half of the waveform is fully cut off), producing strong 2nd-
        // harmonic content and an overtly asymmetric character. Users dial
        // back for subtler settings. Default bias=0.5 still gives b=0 --
        // symmetric cutoff, no change to the neutral tone.
        let b = (bias - 0.5) * 3.0
        let pos = max(vgk + b, 0)
        let neg = max(-vgk - b, 0)
        return pos * sqrt(pos) - neg * sqrt(neg)
    }
}
