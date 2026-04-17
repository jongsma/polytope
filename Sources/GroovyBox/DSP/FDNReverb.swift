import Foundation
import Accelerate

class FDNReverb: ReverbEffect {
    let name = "FDN"
    private let numLines = 8
    private var lines: [CircularBuffer]
    private var lineLengths: [Int] = [0, 0, 0, 0, 0, 0, 0, 0]
    private var lossStates: [Float]
    // Pre-delay buffer
    private var preDelay: CircularBuffer
    // Input diffusion allpass states
    private var diffuser1: CircularBuffer
    private var diffuser2: CircularBuffer
    // Output high-pass / low-pass state
    private var outHPL: Float = 0
    private var outHPR: Float = 0
    private var outLPL: Float = 0
    private var outLPR: Float = 0
    private var cachedSize: Double = -1
    private let maxLineLen: Int

    // Typed params
    private var size: Double = 1.0
    private var predelayMs: Double = 12
    private var decayS: Double = 2.5
    private var damping: Float = 0.4
    private var diffusion: Float = 0.65
    private var lowCut: Double = 80
    private var highCut: Double = 8000
    private var mix: Float = 0.3

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        // Max size 3x at 44100 -> biggest prime (1559) * 3 * (sr/44100)
        let computedMaxLineLen = Int(Float(1559) * 3.0 * sr / 44100.0) + 4
        maxLineLen = computedMaxLineLen
        lines = (0..<8).map { _ in CircularBuffer(capacity: computedMaxLineLen) }
        lossStates = [Float](repeating: 0, count: 8)
        // Pre-delay max 100ms
        preDelay = CircularBuffer(capacity: Int(sr * 0.1) + 4)
        // Diffuser allpass lengths (short, coprime)
        diffuser1 = CircularBuffer(capacity: Int(Float(142) * sr / 44100) + 4)
        diffuser2 = CircularBuffer(capacity: Int(Float(107) * sr / 44100) + 4)
    }

    func reset() {
        for i in 0..<numLines { lines[i].clear() }
        lossStates = [Float](repeating: 0, count: numLines)
        preDelay.clear()
        diffuser1.clear()
        diffuser2.clear()
        outHPL = 0; outHPR = 0
        outLPL = 0; outLPR = 0
        cachedSize = -1
    }

    func updateParams(_ params: [String: Double]) {
        size       = max(0.1, min(3.0, params["rv_size"] ?? 1.0))
        predelayMs = max(0.0, min(100.0, params["rv_predelay"] ?? 12))
        decayS     = max(0.1, min(20.0, params["rv_decay"] ?? 2.5))
        damping    = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.4)))
        diffusion  = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.65)))
        lowCut     = max(20.0, min(500.0, params["rv_low_cut"] ?? 80))
        highCut    = max(1000.0, min(20000.0, params["rv_high_cut"] ?? 8000))
        mix        = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let size = self.size
        let predelayMs = self.predelayMs
        let decayS = self.decayS
        let damping = self.damping
        let diffusion = self.diffusion
        let lowCut = self.lowCut
        let highCut = self.highCut
        let mix = self.mix

        let sr = Float(sampleRate)

        // Recompute line lengths when size changes
        if size != cachedSize {
            cachedSize = size
            for i in 0..<numLines {
                let base = Float(ReverbPrimes.fdnBaseLengths[i])
                let scaled = Int(base * Float(size) * sr / 44100.0)
                lineLengths[i] = max(4, min(maxLineLen - 1, scaled))
            }
        }

        let preDelaySamples = max(1, Int(Float(predelayMs) * sr / 1000.0))

        // Per-line loss (RT60 formula): g = exp(-6.908 * delay_s / decay)
        var lineGains = [Float](repeating: 0, count: numLines)
        for i in 0..<numLines {
            let delayS = Float(lineLengths[i]) / sr
            lineGains[i] = exp(-6.908 * delayS / Float(decayS))
        }

        // Damping: one-pole LP per line
        let dampCoeff = 0.2 + damping * 0.7

        // Output high/low cut coefficients
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(Float(highCut), sr * 0.45) / sr)

        // Diffusion coefficients
        let apGain = diffusion * 0.7

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Pre-delay
            preDelay.write(monoIn)
            let preDelayed = preDelay.read(offset: preDelaySamples)

            // Input diffusion: 2-stage allpass
            let d1Out = diffuser1.read(offset: diffuser1.capacity - 4)
            let d1In = preDelayed + d1Out * apGain
            diffuser1.write(d1In)
            let afterD1 = d1Out - d1In * apGain

            let d2Out = diffuser2.read(offset: diffuser2.capacity - 4)
            let d2In = afterD1 + d2Out * apGain
            diffuser2.write(d2In)
            let afterD2 = d2Out - d2In * apGain

            // Read delay line tails and apply loss/damping
            var x = [Float](repeating: 0, count: numLines)
            for j in 0..<numLines {
                let raw = lines[j].read(offset: lineLengths[j])
                // One-pole lowpass damping
                lossStates[j] = dampCoeff * lossStates[j] + (1 - dampCoeff) * raw
                x[j] = lossStates[j] * lineGains[j]
            }

            // Hadamard butterfly (3 stages for N=8)
            var y = [Float](repeating: 0, count: numLines)
            // Stage 1: pairs
            for k in stride(from: 0, to: numLines, by: 2) {
                y[k]   = x[k] + x[k + 1]
                y[k + 1] = x[k] - x[k + 1]
            }
            // Stage 2: stride 2
            x = y
            for k in stride(from: 0, to: numLines, by: 4) {
                y[k]     = x[k] + x[k + 2]
                y[k + 1] = x[k + 1] + x[k + 3]
                y[k + 2] = x[k] - x[k + 2]
                y[k + 3] = x[k + 1] - x[k + 3]
            }
            // Stage 3: stride 4
            x = y
            for k in 0..<4 {
                y[k]     = x[k] + x[k + 4]
                y[k + 4] = x[k] - x[k + 4]
            }
            // Scale by 1/sqrt(N) for energy preservation
            let invSqrtN: Float = 1.0 / sqrt(Float(numLines))
            for j in 0..<numLines { y[j] *= invSqrtN }

            // Inject input into all lines and write back
            for j in 0..<numLines {
                lines[j].write(y[j] + afterD2 * 0.5)
            }

            // Output tap: two different lines for stereo
            let wetL = lines[0].read(offset: lineLengths[0] / 3) + lines[2].read(offset: lineLengths[2] / 3)
            let wetR = lines[4].read(offset: lineLengths[4] / 3) + lines[6].read(offset: lineLengths[6] / 3)

            // Highpass (DC removal)
            outHPL += hpCoeff * (wetL - outHPL)
            outHPR += hpCoeff * (wetR - outHPR)
            let hpL = wetL - outHPL
            let hpR = wetR - outHPR

            // Lowpass (tone)
            outLPL += lpCoeff * (hpL - outLPL)
            outLPR += lpCoeff * (hpR - outLPR)

            left[i] = dryL * (1 - mix) + outLPL * mix
            right[i] = dryR * (1 - mix) + outLPR * mix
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
