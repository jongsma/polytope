import Foundation
import Accelerate

class TapeMachine: MasterBusEffect {
    let name = "Tape"
    var bypass = false

    let defaultParams: [String: Double] = [
        "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
        "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
        "tape_noise": 0.004, "tape_mix": 0.85, "tape_speed": 1
    ]

    // Typed params
    private var drive: Float = 1.5
    private var satA: Float = 0.5
    private var satK: Float = 1.2
    private var headBumpDb: Float = 3.0
    private var wowDepth: Float = 0.003
    private var flutterDepth: Float = 0.001
    private var noiseLevel: Float = 0.004
    private var mix: Float = 0.85
    private var speed: Int = 1

    // Hysteresis state
    private var magL: Float = 0
    private var magR: Float = 0
    private var hPrevL: Float = 0
    private var hPrevR: Float = 0

    // LFO phases
    private var wowPhase: Float = 0
    private var flutterPhase: Float = 0

    // Wow/flutter circular buffers (~500ms)
    private var bufL: CircularBuffer
    private var bufR: CircularBuffer

    // Head bump biquads
    private var headBumpL: BiquadFilter
    private var headBumpR: BiquadFilter
    private var cachedBumpGain: Float = -1
    private var cachedSpeed: Int = -1

    // Input/output highpass
    private var inHPL: BiquadFilter
    private var inHPR: BiquadFilter
    private var outHPL: BiquadFilter
    private var outHPR: BiquadFilter

    // Pink noise state (3-stage approximation)
    private var pinkState: [Float] = [0, 0, 0]

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        let maxSamples = Int(sr * 0.5) + 4
        bufL = CircularBuffer(capacity: maxSamples)
        bufR = CircularBuffer(capacity: maxSamples)
        headBumpL = BiquadFilter.peak(freq: 120, gain_dB: 3, q: 1, sampleRate: sr)
        headBumpR = BiquadFilter.peak(freq: 120, gain_dB: 3, q: 1, sampleRate: sr)
        inHPL = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        inHPR = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        outHPL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        outHPR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
    }

    func updateParams(_ params: [String: Double]) {
        drive        = Float(max(0.5, min(4.0, params["tape_drive"] ?? 1.5)))
        satA         = Float(max(0.1, min(2.0, params["tape_sat_a"] ?? 0.5)))
        satK         = Float(max(0.1, min(5.0, params["tape_sat_k"] ?? 1.2)))
        headBumpDb   = Float(max(0.0, min(8.0, params["tape_head_bump"] ?? 3.0)))
        wowDepth     = Float(max(0.0, min(0.02, params["tape_wow"] ?? 0.003)))
        flutterDepth = Float(max(0.0, min(0.01, params["tape_flutter"] ?? 0.001)))
        noiseLevel   = Float(max(0.0, min(0.05, params["tape_noise"] ?? 0.004)))
        mix          = Float(max(0.0, min(1.0, params["tape_mix"] ?? 0.85)))
        speed        = max(0, min(2, Int(params["tape_speed"] ?? 1)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let drive = self.drive
        let satA = self.satA
        let satK = self.satK
        let headBumpDb = self.headBumpDb
        let wowDepth = self.wowDepth
        let flutterDepth = self.flutterDepth
        let noiseLevel = self.noiseLevel
        let mix = self.mix
        let speed = self.speed

        let sr = Float(sampleRate)

        let bumpFreqs: [Float] = [60, 120, 240]
        let wowRates: [Float] = [1.0, 0.6, 0.4]
        let flutterRates: [Float] = [10, 12, 15]
        let bumpFreq = bumpFreqs[speed]
        let wowRate = wowRates[speed]
        let flutterRate = flutterRates[speed]

        if headBumpDb != cachedBumpGain || speed != cachedSpeed {
            cachedBumpGain = headBumpDb
            cachedSpeed = speed
            // Preserve x1/x2/y1/y2 state across the coefficient swap so
            // knob movement does not click. See MASTER_BUS_EFFECTS.md:156-159.
            let newL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            let newR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            headBumpL.updateCoefficients(from: newL)
            headBumpR.updateCoefficients(from: newR)
        }

        let wowInc = wowRate / sr
        let flutterInc = flutterRate / sr
        let nominalDelay: Float = 256

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP
            let hp1L = inHPL.processSample(dryL)
            let hp1R = inHPR.processSample(dryR)

            // Jiles-Atherton hysteresis
            let hL = hp1L * drive
            let hR = hp1R * drive
            let dHL = hL - hPrevL
            let dHR = hR - hPrevR
            let manL = langevin(hL, a: satA)
            let manR = langevin(hR, a: satA)
            let deltaL: Float = dHL >= 0 ? 1.0 : -1.0
            let deltaR: Float = dHR >= 0 ? 1.0 : -1.0
            let denomL = satK * deltaL - 0.02 * (manL - magL)
            let denomR = satK * deltaR - 0.02 * (manR - magR)
            // Clamp magnetization update to ±0.1 per sample. Real tape
            // magnetization cannot swing faster than ~20 samples (0.5 ms)
            // per full ±1 excursion; the clamp only fires on transient
            // discontinuities that would otherwise ring the head-bump
            // biquad as audible crackle.
            let rawDML: Float = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
            let rawDMR: Float = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
            let dML: Float = max(-0.1, min(0.1, rawDML))
            let dMR: Float = max(-0.1, min(0.1, rawDMR))
            magL += dML
            magR += dMR
            hPrevL = hL
            hPrevR = hR

            // Head bump
            let bumpL = headBumpL.processSample(magL)
            let bumpR = headBumpR.processSample(magR)

            // Write into circular buffer
            bufL.write(bumpL)
            bufR.write(bumpR)

            // Wow/flutter modulation
            wowPhase += wowInc
            if wowPhase >= 1 { wowPhase -= 1 }
            flutterPhase += flutterInc
            if flutterPhase >= 1 { flutterPhase -= 1 }
            let wowMod = sin(2 * Float.pi * wowPhase) * wowDepth * sr
            let flutterMod = sin(2 * Float.pi * flutterPhase) * flutterDepth * sr
            let readOffset = max(1, nominalDelay + wowMod + flutterMod)
            let modL = bufL.readLinear(offset: readOffset)
            let modR = bufR.readLinear(offset: readOffset)

            // Pink noise (3-stage approximation)
            pinkState[0] = 0.99 * pinkState[0] + 0.0555 * Float.random(in: -1...1)
            pinkState[1] = 0.96 * pinkState[1] + 0.0750 * Float.random(in: -1...1)
            pinkState[2] = 0.85 * pinkState[2] + 0.1538 * Float.random(in: -1...1)
            let noise = (pinkState[0] + pinkState[1] + pinkState[2]) * noiseLevel

            // Output HP (DC removal) + fixed +3 dB makeup gain to compensate
            // for Langevin's intrinsic ~3-4 dB peak reduction. Keeps
            // bypass/enable approximately level-neutral at default params.
            let makeupGain: Float = 1.413  // 10^(3/20)
            let wetL = outHPL.processSample(modL + noise) * makeupGain
            let wetR = outHPR.processSample(modR + noise) * makeupGain

            // Safety clamp -- Langevin has already saturated the signal;
            // this only catches biquad overshoot or noise peaks. A linear
            // clamp here preserves knob-driven dynamic range that tanh
            // previously squashed.
            let cL = max(-0.98, min(0.98, wetL))
            let cR = max(-0.98, min(0.98, wetR))

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
        }
    }

    /// Langevin function coth(x/a) - a/x. Linear near zero.
    private func langevin(_ x: Float, a: Float) -> Float {
        if abs(x) < 1e-5 { return x / (3 * a) }
        let xa = x / a
        return 1 / tanh(xa) - a / x
    }
}
