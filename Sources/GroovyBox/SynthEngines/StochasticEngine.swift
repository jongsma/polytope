import Foundation
import GroovyDSP

struct StochasticEngine: SynthEngine {
    let name = "Stochastic"
    let subtitle = "Xenakis probability"
    var streamKind: Int32 { Int32(GDSP_ENGINE_STOCHASTIC) }

    let defaultParams: [String: Double] = [
        "st_density": 2000, "st_dist": 1, "st_interp": 1,
        "st_walk": 0.3, "st_step": 0.6,
        "st_resonance": 0, "st_res_freq": 1000,
        "st_body_decay": 0.15, "st_chaos": 0.3,
        "st_crush": 0, "st_drive": 1.5, "st_hp": 40, "st_fold": 0
    ]

    let paramHelp: [String: String] = [
        "st_density": "Control points per second",
        "st_dist": "Probability distribution",
        "st_interp": "Interpolation mode",
        "st_walk": "Random walk constraint",
        "st_step": "Maximum step size",
        "st_resonance": "Bandpass resonance amount",
        "st_res_freq": "Resonance center frequency (Hz)",
        "st_body_decay": "Amplitude envelope decay",
        "st_chaos": "Distribution mutation rate",
        "st_crush": "Bit reduction amount",
        "st_drive": "Output saturation drive",
        "st_hp": "Highpass filter cutoff (Hz)",
        "st_fold": "Wave-folding amount"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "st_density": 20...12000, "st_dist": 0...3, "st_interp": 0...5,
        "st_walk": 0...1, "st_step": 0.1...2,
        "st_resonance": 0...1, "st_res_freq": 100...8000,
        "st_body_decay": 0.02...1, "st_chaos": 0...1,
        "st_crush": 0...1, "st_drive": 0.5...11, "st_hp": 20...800, "st_fold": 0...1
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "st_density": .hz, "st_dist": .choice, "st_interp": .choice, "st_walk": .percent,
        "st_step": .multiplier, "st_resonance": .percent, "st_res_freq": .hz,
        "st_body_decay": .seconds, "st_chaos": .percent, "st_crush": .percent,
        "st_drive": .multiplier, "st_hp": .hz, "st_fold": .percent
    ]

    let discreteParams: [String: [String]] = [
        "st_dist": ["Uniform", "Gaussian", "Cauchy", "Logistic"],
        "st_interp": ["None", "Linear", "Cubic", "Sinusoidal", "Exponential", "Drunk"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Seeded reference for the streamed port: the control points (chaos,
    /// then the distribution draws, per point) draw from VoiceRng stream 0,
    /// the Drunk wobble from stream 1 (B5 ruling 3).
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let density = Float(params["st_density"] ?? 2000)
        let dist = max(0, min(3, Int(params["st_dist"] ?? 1)))
        let interp = max(0, min(5, Int(params["st_interp"] ?? 1)))
        let walk = Float(params["st_walk"] ?? 0.3)
        let step = Float(params["st_step"] ?? 0.6)
        let resonance = Float(params["st_resonance"] ?? 0)
        let resFreq = Float(params["st_res_freq"] ?? 1000)
        let bodyDecay = Float(max(params["st_body_decay"] ?? 0.15, 0.0001))
        let chaos = Float(params["st_chaos"] ?? 0.3)
        let crush = Float(params["st_crush"] ?? 0)
        let drive = Float(params["st_drive"] ?? 1.5)
        let hpFreq = Float(params["st_hp"] ?? 40)
        let fold = Float(params["st_fold"] ?? 0)
        var pointRng = VoiceRng.stream(seed, 0)
        var wobbleRng = VoiceRng.stream(seed, 1)

        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)

        // Generate control points
        let samplesPerPoint = max(1, Int(sr / max(density, 20)))
        let numPoints = n / samplesPerPoint + 2
        var points = [Float](repeating: 0, count: numPoints)
        var prevValue: Float = 0

        for i in 0..<numPoints {
            // Chaos: mutate step size per point
            let effectiveStep = step * (1 + (chaos > 0.001 ? chaos * pointRng.bipolar() : 0))

            // Generate random value from distribution
            var raw = sampleDistribution(dist, step: effectiveStep, rng: &pointRng)

            // Random walk constraint: blend between free jump and constrained walk
            if walk > 0.001 {
                let target = prevValue + raw * (1 - walk)
                raw = raw * (1 - walk) + (target - raw) * walk
                raw = max(-1, min(1, prevValue + raw * effectiveStep))
            }

            points[i] = max(-1, min(1, raw))
            prevValue = points[i]
        }

        // Interpolate control points into samples
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let pointPos = Float(i) / Float(samplesPerPoint)
            let idx0 = max(0, min(numPoints - 1, Int(pointPos)))
            let idx1 = min(numPoints - 1, idx0 + 1)
            let frac = pointPos - Float(idx0)

            let p0 = points[idx0]
            let p1 = points[idx1]

            switch interp {
            case 0:
                // None: sample-and-hold
                sig[i] = p0
            case 1:
                // Linear
                sig[i] = p0 + (p1 - p0) * frac
            case 2:
                // Cubic (Catmull-Rom spline)
                let idxM1 = max(0, idx0 - 1)
                let idx2 = min(numPoints - 1, idx1 + 1)
                let pM1 = points[idxM1]
                let p2 = points[idx2]
                let t = frac
                let t2 = t * t
                let t3 = t2 * t
                sig[i] = 0.5 * ((2 * p0) +
                    (-pM1 + p1) * t +
                    (2 * pM1 - 5 * p0 + 4 * p1 - p2) * t2 +
                    (-pM1 + 3 * p0 - 3 * p1 + p2) * t3)
            case 3:
                // Sinusoidal: sine-curved transition
                let t = (1 - cos(Float.pi * frac)) * 0.5
                sig[i] = p0 + (p1 - p0) * t
            case 4:
                // Exponential: sharp attack, slow settle
                let t = frac * frac * frac
                sig[i] = p0 + (p1 - p0) * t
            case 5:
                // Drunk: random walk between points
                let target = p0 + (p1 - p0) * frac
                let wobble = 0.15 * wobbleRng.bipolar()
                sig[i] = target + wobble * (1 - frac)
            default:
                sig[i] = p0
            }

            sig[i] *= bodyEnv[i]
        }

        // Bit crush
        if crush > 0.01 {
            let levels = max(2, Int(256 * (1 - crush * 0.97)))  // 256 down to ~8 levels
            let levelF = Float(levels)
            for i in 0..<n {
                sig[i] = (sig[i] * levelF).rounded() / levelF
            }
        }

        // Resonant bandpass
        if resonance > 0.01 {
            var resSig = sig
            let q = 0.5 + resonance * 10  // narrow at high resonance
            var bp = BiquadFilter.bandpass(center: resFreq, bandwidth: resFreq / q, sampleRate: sr)
            resSig = bp.process(resSig)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - resonance) + resSig[i] * resonance * 3
            }
        }

        // Wave fold before normalize, then normalize, then saturate
        if fold > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 1 + fold * 4)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - fold) + folded[i] * fold
            }
        }

        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)

        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        return sig
    }

    /// Generate a random value from the selected probability distribution
    /// (draws from `rng`, B5 ruling 4).
    private func sampleDistribution(_ dist: Int, step: Float, rng: inout VoiceRng) -> Float {
        switch dist {
        case 0:
            // Uniform
            return rng.bipolar() * step
        case 1:
            // Gaussian (Box-Muller)
            let u1 = max(0.0001, rng.unit())
            let u2 = rng.unit()
            return sqrt(-2 * log(u1)) * cos(2 * Float.pi * u2) * step * 0.4
        case 2:
            // Cauchy (heavy tails)
            let u = 0.05 + 0.9 * rng.unit()  // avoid extreme poles
            return tan(Float.pi * (u - 0.5)) * step * 0.2
        case 3:
            // Logistic
            let u = max(0.01, min(0.99, rng.unit()))
            return log(u / (1 - u)) * step * 0.15
        default:
            return rng.bipolar() * step
        }
    }
}
