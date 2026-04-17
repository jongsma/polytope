import Foundation
import Accelerate

class ModalReverb: ReverbEffect {
    let name = "Modal"

    // Mode presets (ratios to fundamental)
    private static let modeSets: [[Float]] = [
        // 0: Bell (tubular bell)
        [1.0, 2.76, 5.40, 8.93, 13.34, 18.64],
        // 1: Bar (wood bar)
        [0.5, 1.38, 2.70, 4.47, 6.67, 9.32],
        // 2: Plate (Bessel-like)
        [1.0, 1.41, 1.73, 2.08, 2.45, 2.88],
        // 3: Cymbal (dense inharmonic), 12 modes
        [1.0, 1.17, 1.34, 1.52, 1.73, 2.04,
         2.31, 2.67, 3.14, 3.55, 4.12, 4.77],
        // 4: Custom (harmonic 1..6)
        [1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
    ]

    private var filtersL: [BiquadFilter] = []
    private var filtersR: [BiquadFilter] = []
    private var outHPL: Float = 0
    private var outHPR: Float = 0
    private var cachedPreset: Int = -1
    private var cachedTone: Double = -1
    private var cachedInharm: Float = -1
    private var cachedDecay: Double = -1

    // Typed params
    private var decayS: Double = 2.0
    private var damping: Float = 0.3
    private var tone: Double = 200
    private var preset: Int = 0
    private var inharm: Float = 0.3
    private var drive: Float = 1.2
    private var mix: Float = 0.3

    init(sampleRate: Int) {}

    func reset() {
        filtersL.removeAll()
        filtersR.removeAll()
        outHPL = 0; outHPR = 0
        cachedPreset = -1
        cachedTone = -1
        cachedInharm = -1
        cachedDecay = -1
    }

    func updateParams(_ params: [String: Double]) {
        decayS  = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        tone    = max(20.0, min(4000.0, params["rv_tone"] ?? 200))
        preset  = max(0, min(4, Int(params["rv_modes"] ?? 0)))
        inharm  = max(0.0, min(1.0, Float(params["rv_inharm"] ?? 0.3)))
        drive   = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        mix     = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let decayS = self.decayS
        let damping = self.damping
        let tone = self.tone
        let preset = self.preset
        let inharm = self.inharm
        let drive = self.drive
        let mix = self.mix

        let sr = Float(sampleRate)

        // Rebuild filter bank when params change
        if preset != cachedPreset || tone != cachedTone || inharm != cachedInharm || decayS != cachedDecay {
            cachedPreset = preset
            cachedTone = tone
            cachedInharm = inharm
            cachedDecay = decayS
            filtersL.removeAll()
            filtersR.removeAll()
            let ratios = ModalReverb.modeSets[preset]
            for (idx, ratio) in ratios.enumerated() {
                // Apply inharmonicity: push higher modes upward
                let stretch = 1.0 + inharm * 0.02 * Float(idx * idx)
                let freq = min(Float(tone) * ratio * stretch, sr * 0.45)
                // RT60 -> Q: T60 = Q / (pi * f), so Q = pi * f * T60.
                // Higher modes decay faster (per-mode factor).
                let idxF = Float(idx + 1)
                let decayPerMode = Float(decayS) / idxF
                let q = max(Float.pi * freq * decayPerMode, 0.5)
                let bw = freq / q
                let fL = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                let fR = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                // The biquad bandpass uses constant 0 dB peak gain form, so
                // the peak response at the resonant frequency is ~1.0. No
                // per-mode normalization needed.
                filtersL.append(fL)
                filtersR.append(fR)
            }
        }

        let dampScale = 1 - damping * 0.6

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Soft drive into resonators
            let drivenL = tanh(dryL * drive) / drive
            let drivenR = tanh(dryR * drive) / drive

            // Sum of all biquad bandpass outputs. Each mode peaks at ~1.0 at
            // its resonant frequency in steady state, but the impulse response
            // peak is much smaller (~alpha = sin(w0)/(2Q)). For percussive
            // input we need a substantial makeup gain to make the modes
            // audible; the soft clip at the end catches sustained content.
            var wetL: Float = 0
            var wetR: Float = 0
            for k in 0..<filtersL.count {
                wetL += filtersL[k].processSample(drivenL)
                wetR += filtersR[k].processSample(drivenR)
            }
            wetL = wetL * 30.0 * dampScale
            wetR = wetR * 30.0 * dampScale

            // DC removal (stored state, not fed back)
            outHPL = 0.995 * (outHPL + wetL - dryL)
            outHPR = 0.995 * (outHPR + wetR - dryR)

            // Tanh soft clip catches the rare sustained-tone-at-resonance
            // case where the makeup gain pushes per-mode output above unity.
            wetL = tanh(wetL * 0.5) * 2.0
            wetR = tanh(wetR * 0.5) * 2.0
            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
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
