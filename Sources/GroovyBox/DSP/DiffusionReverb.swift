import Foundation
import Accelerate

class DiffusionReverb: ReverbEffect {
    let name = "Diffusion"

    // 4 parallel comb filters + 2 series allpass
    private var combs: [CircularBuffer]
    private var combStates: [Float] = [0, 0, 0, 0]
    private var allpasses: [CircularBuffer]
    private var cachedSize: Double = -1
    private var combLengths: [Int] = [0, 0, 0, 0]
    private var allpassLengths: [Int] = [0, 0]

    // Filters
    private var hpStateL: Float = 0
    private var lpStateL: Float = 0

    // Modulation phase
    private var modPhase: Float = 0

    private let maxCombLen: Int
    private let maxAllpassLen: Int

    // Typed params
    private var size: Double = 1.0
    private var decayS: Double = 1.5
    private var diffusion: Float = 0.7
    private var damping: Float = 0.4
    private var mod: Float = 0.2
    private var lowCut: Double = 80
    private var highCut: Double = 10000
    private var mix: Float = 0.3

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        maxCombLen = Int(Float(2251) * 2.0 * sr / 44100) + 16
        maxAllpassLen = Int(Float(389) * 2.0 * sr / 44100) + 16
        let maxComb = maxCombLen
        let maxAp = maxAllpassLen
        combs = (0..<4).map { _ in CircularBuffer(capacity: maxComb) }
        allpasses = (0..<2).map { _ in CircularBuffer(capacity: maxAp) }
    }

    func reset() {
        for i in 0..<4 { combs[i].clear() }
        for i in 0..<2 { allpasses[i].clear() }
        combStates = [0, 0, 0, 0]
        hpStateL = 0
        lpStateL = 0
        modPhase = 0
        cachedSize = -1
    }

    func updateParams(_ params: [String: Double]) {
        size      = max(0.2, min(2.0, params["rv_size"] ?? 1.0))
        decayS    = max(0.3, min(8.0, params["rv_decay"] ?? 1.5))
        diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.7)))
        damping   = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.4)))
        mod       = max(0.0, min(1.0, Float(params["rv_mod"] ?? 0.2)))
        lowCut    = max(20.0, min(500.0, params["rv_low_cut"] ?? 80))
        highCut   = max(1000.0, min(20000.0, params["rv_high_cut"] ?? 10000))
        mix       = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let size = self.size
        let decayS = self.decayS
        let diffusion = self.diffusion
        let damping = self.damping
        let mod = self.mod
        let lowCut = self.lowCut
        let highCut = self.highCut
        let mix = self.mix

        let sr = Float(sampleRate)

        if size != cachedSize {
            cachedSize = size
            for i in 0..<4 {
                combLengths[i] = min(maxCombLen - 1,
                    Int(Float(ReverbPrimes.diffusionCombLengths[i]) * Float(size) * sr / 44100))
            }
            for i in 0..<2 {
                allpassLengths[i] = min(maxAllpassLen - 1,
                    Int(Float(ReverbPrimes.diffusionAllpassLengths[i]) * Float(size) * sr / 44100))
            }
        }

        // Comb feedback from RT60 formula
        var combGains = [Float](repeating: 0, count: 4)
        for i in 0..<4 {
            let delayS = Float(combLengths[i]) / sr
            combGains[i] = exp(-6.908 * delayS / Float(decayS))
        }

        // Damping: lowpass coefficient applied inside feedback path
        let dampCoeff = 0.1 + damping * 0.7

        // Filter coefficients
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(Float(highCut), sr * 0.45) / sr)

        // Allpass diffusion gain
        let apGain = diffusion * 0.6

        // Modulation: slow LFO that adds delay offset
        let modRate: Float = 0.3
        let modInc = modRate / sr
        let modDepth = mod * 4

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Update mod LFO
            modPhase += modInc
            if modPhase >= 1 { modPhase -= 1 }
            let modOffset = Int(sin(2 * Float.pi * modPhase) * modDepth)

            // Parallel combs
            var combOut: Float = 0
            for c in 0..<4 {
                let readPos = max(1, combLengths[c] + modOffset)
                let delayed = combs[c].read(offset: readPos)
                combStates[c] = dampCoeff * combStates[c] + (1 - dampCoeff) * delayed
                let filtered = combStates[c]
                combs[c].write(monoIn + filtered * combGains[c])
                combOut += filtered
            }
            combOut *= 0.25

            // Series allpass stages
            var apSig = combOut
            for a in 0..<2 {
                let delayed = allpasses[a].read(offset: allpassLengths[a])
                let apIn = apSig + delayed * apGain
                allpasses[a].write(apIn)
                apSig = delayed - apIn * apGain
            }

            // High/low cut
            hpStateL += hpCoeff * (apSig - hpStateL)
            let hpOut = apSig - hpStateL
            lpStateL += lpCoeff * (hpOut - lpStateL)

            let wet = lpStateL

            left[i] = dryL * (1 - mix) + wet * mix
            right[i] = dryR * (1 - mix) + wet * mix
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
