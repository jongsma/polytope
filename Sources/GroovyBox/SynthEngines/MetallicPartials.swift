import Foundation

struct MetallicPartials: SynthEngine {
    let name = "MetallicPartials"
    let subtitle = "Cymbal"

    let defaultParams: [String: Double] = [
        "decay": 0.038, "base_freq": 7000, "n_partials": 5,
        "inharmonicity": 0.55, "plate_mode": 0.08, "noise_color": 0.72, "drive": 1.6
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "decay": 0.008...1.2, "base_freq": 1500...8000, "n_partials": 3...10,
        "inharmonicity": 0...0.8, "plate_mode": 0...1, "noise_color": 0...1, "drive": 0.5...4
    ]

    // Bessel function zero-crossing ratios for circular plate modes
    private let ratios: [Float] = [1.000, 1.413, 1.732, 2.078, 2.449,
                                    2.887, 3.317, 3.742, 4.123, 4.583]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let decay = Float(max(params["decay"] ?? 0.038, 0.001))
        let baseFreq = Float(params["base_freq"] ?? 7000)
        let nPartials = max(1, min(Int(params["n_partials"] ?? 5), ratios.count))
        let inharmonicity = Float(params["inharmonicity"] ?? 0.55)
        let plateMode = Float(params["plate_mode"] ?? 0.08)
        let noiseColor = Float(params["noise_color"] ?? 0.72)
        let drive = Float(params["drive"] ?? 1.6)

        let duration = max(decay * 8, 0.035)
        let n = min(sampleCount, Int(sr * duration))

        // Inharmonic partials
        var tonal = [Float](repeating: 0, count: sampleCount)
        for p in 0..<nPartials {
            let ratio = ratios[p]
            let f = min(max(baseFreq * ratio * (1 + inharmonicity * (ratio - 1) * 0.18), 20), sr * 0.48)
            let amp: Float = 0.45 / pow(Float(p + 1), 1.3)
            let pd = decay * 0.35 / (1 + Float(p) * 0.55)
            let env = expDecayEnvelope(sampleCount: n, decay: pd, sampleRate: sampleRate)
            for i in 0..<n {
                let t = Float(i) / sr
                tonal[i] += amp * sin(2 * Float.pi * f * t) * env[i]
            }
        }

        // Plate FM shimmer
        if plateMode > 0.01 {
            let plateEnv = expDecayEnvelope(sampleCount: n, decay: decay * 0.25, sampleRate: sampleRate)
            for i in 0..<n {
                let t = Float(i) / sr
                let fm = sin(2 * Float.pi * baseFreq * 3.7 * t) * plateMode * 0.4
                tonal[i] += sin(2 * Float.pi * baseFreq * t + fm) * plateEnv[i] * 0.12
            }
        }

        // Tonal envelope
        let tonalEnv = expDecayEnvelope(sampleCount: n, decay: decay * 0.28, sampleRate: sampleRate)
        for i in 0..<n { tonal[i] *= tonalEnv[i] }

        // Noise
        let white = whiteNoise(sampleCount: n)
        let pink = pinkNoise(sampleCount: n)
        var noise = [Float](repeating: 0, count: n)
        for i in 0..<n {
            noise[i] = white[i] * (1 - noiseColor) + pink[i] * noiseColor
        }
        var hpNoise = BiquadFilter.highpass(cutoff: baseFreq * 0.3, sampleRate: sr)
        noise = hpNoise.process(noise)
        var lpNoise = BiquadFilter.lowpass(cutoff: min(sr * 0.46, baseFreq * 3.5), sampleRate: sr)
        noise = lpNoise.process(noise)
        let noiseEnv = expDecayEnvelope(sampleCount: n, decay: decay * 1.15, sampleRate: sampleRate)
        for i in 0..<n { noise[i] *= noiseEnv[i] * 0.9 }

        // Mix
        var sig = [Float](repeating: 0, count: sampleCount)
        for i in 0..<n { sig[i] = tonal[i] + noise[i] }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.12)
        var hp = BiquadFilter.highpass(cutoff: max(800, baseFreq * 0.22), sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
