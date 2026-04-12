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
    private var filterGains: [Float] = []   // per-mode gain normalization
    private var outHPL: Float = 0
    private var outHPR: Float = 0
    private var cachedPreset: Int = -1
    private var cachedTone: Double = -1
    private var cachedInharm: Float = -1
    private var cachedDecay: Double = -1

    init(sampleRate: Int) {}

    func reset() {
        filtersL.removeAll()
        filtersR.removeAll()
        filterGains.removeAll()
        outHPL = 0; outHPR = 0
        cachedPreset = -1
        cachedTone = -1
        cachedInharm = -1
        cachedDecay = -1
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        let decayS = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        let damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        let tone = max(20.0, min(4000.0, params["rv_tone"] ?? 200))
        let preset = max(0, min(4, Int(params["rv_modes"] ?? 0)))
        let inharm = max(0.0, min(1.0, Float(params["rv_inharm"] ?? 0.3)))
        let drive = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        let mix = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))

        let sr = Float(sampleRate)

        // Rebuild filter bank when params change
        if preset != cachedPreset || tone != cachedTone || inharm != cachedInharm || decayS != cachedDecay {
            cachedPreset = preset
            cachedTone = tone
            cachedInharm = inharm
            cachedDecay = decayS
            filtersL.removeAll()
            filtersR.removeAll()
            filterGains.removeAll()
            let ratios = ModalReverb.modeSets[preset]
            for (idx, ratio) in ratios.enumerated() {
                // Apply inharmonicity: push higher modes upward
                let stretch = 1.0 + inharm * 0.02 * Float(idx * idx)
                let freq = min(Float(tone) * ratio * stretch, sr * 0.45)
                // Decay bandwidth: T60 = Q / (pi * f), so Q = pi * f * T60
                // Higher modes decay faster (multiply by per-mode factor)
                let idxF = Float(idx + 1)
                let decayPerMode = Float(decayS) / idxF
                let q = Float.pi * freq * decayPerMode
                // BiquadFilter.bandpass enforces max(bw, 10) so pass freq/q directly;
                // for narrow resonators the effective bw will be max(freq/q, 10)
                let bw = freq / max(q, 0.1)
                let fL = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                let fR = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                // Normalize: for constant-skirt bandpass, b0 = alpha/a0 ≈ alpha
                // where alpha = sin(w0)/(2*Q). Scale output so peak response is ~0.5.
                let w0 = 2 * Float.pi * freq / sr
                let effectiveQ = max(freq / max(bw, 10.0), 0.1)
                let alpha = sin(w0) / (2 * effectiveQ)
                let normGain = min(1.0 / max(alpha, 1e-10) * 0.5, 5000.0)
                filtersL.append(fL)
                filtersR.append(fR)
                filterGains.append(normGain)
            }
        }

        let dampScale = 1 - damping * 0.6

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Soft drive into resonators
            let drivenL = tanh(dryL * drive) / drive
            let drivenR = tanh(dryR * drive) / drive

            // Sum of all biquad bandpass outputs (each normalized to unity peak gain)
            var wetL: Float = 0
            var wetR: Float = 0
            for k in 0..<filtersL.count {
                let g = filterGains[k]
                wetL += filtersL[k].processSample(drivenL) * g
                wetR += filtersR[k].processSample(drivenR) * g
            }
            let modeCount = Float(max(1, filtersL.count))
            wetL = wetL / modeCount * dampScale
            wetR = wetR / modeCount * dampScale

            // DC removal (stored state, not fed back)
            outHPL = 0.995 * (outHPL + wetL - dryL)
            outHPR = 0.995 * (outHPR + wetR - dryR)

            // Soft clip to prevent runaway at extreme settings
            wetL = max(-2.0, min(2.0, wetL))
            wetR = max(-2.0, min(2.0, wetR))
            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
