import Foundation
import Accelerate
import GroovyDSP

struct MetallicPartials: SynthEngine {
    let name = "MetallicPartials"
    let subtitle = "Cymbal"

    let defaultParams: [String: Double] = [
        "decay": 0.038, "base_freq": 7000, "tone_partials": 5,
        "inharmonicity": 0.55, "plate_shimmer": 0.08, "noise_color": 0.72, "drive": 1.6
    ]

    let paramHelp: [String: String] = [
        "decay": "Amplitude envelope decay",
        "base_freq": "Fundamental partial frequency (Hz)",
        "tone_partials": "Number of inharmonic partials",
        "inharmonicity": "Partial spacing randomness",
        "plate_shimmer": "Plate resonance amount",
        "noise_color": "Pink noise brightness",
        "drive": "Saturation drive"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "decay": 0.008...1.2, "base_freq": 1500...8000, "tone_partials": 3...10,
        "inharmonicity": 0...0.8, "plate_shimmer": 0...1, "noise_color": 0...1, "drive": 0.5...4
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "decay": .seconds, "base_freq": .hz, "tone_partials": .choice, "inharmonicity": .percent,
        "plate_shimmer": .percent, "noise_color": .percent, "drive": .multiplier
    ]

    let discreteParams: [String: [String]] = [
        "tone_partials": ["3", "4", "5", "6", "7", "8", "9", "10"]
    ]

    // Bessel function zero-crossing ratios for circular plate modes
    private let ratios: [Float] = [1.000, 1.413, 1.732, 2.078, 2.449,
                                    2.887, 3.317, 3.742, 4.123, 4.583]

    var streamKind: Int32 { Int32(GDSP_ENGINE_METALLIC) }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let decay = Float(max(params["decay"] ?? 0.038, 0.001))
        let baseFreq = Float(params["base_freq"] ?? 7000)
        let nPartials = max(1, min(Int(params["tone_partials"] ?? 5), ratios.count))
        let inharmonicity = Float(params["inharmonicity"] ?? 0.55)
        let plateMode = Float(params["plate_shimmer"] ?? 0.08)
        let noiseColor = Float(params["noise_color"] ?? 0.72)
        let drive = Float(params["drive"] ?? 1.6)

        let duration = max(decay * 8, 0.035)
        let n = min(sampleCount, Int(sr * duration))

        // Inharmonic partials — phase accumulation stays scalar, envelope multiply vectorized
        var tonal = [Float](repeating: 0, count: sampleCount)
        var partialBuf = [Float](repeating: 0, count: n)
        for p in 0..<nPartials {
            let ratio = ratios[p]
            // Inharmonicity stretches the ratio spacing via power curve.
            // At 0: Bessel ratios untouched (pure cymbal).
            // At max: ratios raised to ~2.2, dramatically widening the partial
            // spacing -- sounds like detuned bells or warped metal.
            let stretchedRatio = pow(ratio, 1 + inharmonicity * 1.5)
            let f = min(max(baseFreq * stretchedRatio, 20), sr * 0.48)
            let amp: Float = 0.45 / pow(Float(p + 1), 0.4)
            let pd = decay * 0.35 / (1 + Float(p) * 0.12)
            var env = [Float](repeating: 0, count: n)
            expDecayEnvelope(into: &env, count: n, decay: pd, sampleRate: sampleRate)

            // Scalar phase accumulation (cannot be vectorized safely)
            var phase: Float = 0
            let phaseInc = 2 * Float.pi * f / sr
            for i in 0..<n {
                partialBuf[i] = sin(phase)
                phase += phaseInc
            }

            // tonal[:n] += amp * (env * partialBuf)
            var envScaled = [Float](repeating: 0, count: n)
            vDSP_vmul(env, 1, partialBuf, 1, &envScaled, 1, vDSP_Length(n))
            var ampCopy = amp
            var ampScaled = [Float](repeating: 0, count: n)
            vDSP_vsmul(envScaled, 1, &ampCopy, &ampScaled, 1, vDSP_Length(n))
            let tonalSlice = Array(tonal[0..<n])
            var tonalAdded = [Float](repeating: 0, count: n)
            vDSP_vadd(tonalSlice, 1, ampScaled, 1, &tonalAdded, 1, vDSP_Length(n))
            tonal.replaceSubrange(0..<n, with: tonalAdded)
        }

        // Plate FM shimmer — phase accumulation stays scalar, envelope multiply vectorized
        if plateMode > 0.01 {
            var plateEnv = [Float](repeating: 0, count: n)
            expDecayEnvelope(into: &plateEnv, count: n, decay: decay * 1.0, sampleRate: sampleRate)
            let fmFreq = baseFreq * 3.7
            let carrierFreq = baseFreq
            let fmDepth = plateMode * 3.0
            var fmPhase: Float = 0
            var carrierPhase: Float = 0
            let fmInc = 2 * Float.pi * fmFreq / sr
            let carrierInc = 2 * Float.pi * carrierFreq / sr
            var shimmer = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let fm = sin(fmPhase) * fmDepth
                shimmer[i] = sin(carrierPhase + fm)
                fmPhase += fmInc
                carrierPhase += carrierInc
            }
            // shimmer *= plateEnv * 0.12, then add to tonal
            var shimmerEnv = [Float](repeating: 0, count: n)
            vDSP_vmul(shimmer, 1, plateEnv, 1, &shimmerEnv, 1, vDSP_Length(n))
            var shimmerScale: Float = 0.85
            var shimmerScaled = [Float](repeating: 0, count: n)
            vDSP_vsmul(shimmerEnv, 1, &shimmerScale, &shimmerScaled, 1, vDSP_Length(n))
            let tonalSlice2 = Array(tonal[0..<n])
            var tonalAdded2 = [Float](repeating: 0, count: n)
            vDSP_vadd(tonalSlice2, 1, shimmerScaled, 1, &tonalAdded2, 1, vDSP_Length(n))
            tonal.replaceSubrange(0..<n, with: tonalAdded2)
        }

        // Tonal envelope — vectorized multiply via separate output buffer
        var tonalEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &tonalEnv, count: n, decay: decay * 0.28, sampleRate: sampleRate)
        let tonalN = Array(tonal[0..<n])
        var tonalEnved = [Float](repeating: 0, count: n)
        vDSP_vmul(tonalN, 1, tonalEnv, 1, &tonalEnved, 1, vDSP_Length(n))
        tonal.replaceSubrange(0..<n, with: tonalEnved)

        // Noise blending — vectorized
        var white = [Float](repeating: 0, count: n)
        var whiteRng = VoiceRng.stream(seed, 0)
        whiteNoise(into: &white, count: n, rng: &whiteRng)
        var pink = [Float](repeating: 0, count: n)
        var pinkRng = VoiceRng.stream(seed, 1)
        pinkNoise(into: &pink, count: n, rng: &pinkRng)
        var noise = [Float](repeating: 0, count: n)
        // noise = white * (1 - noiseColor) + pink * noiseColor
        var wScale: Float = 1 - noiseColor
        var pScale: Float = noiseColor
        vDSP_vsmul(white, 1, &wScale, &noise, 1, vDSP_Length(n))
        // noise += pScale * pink — write to temp to avoid exclusivity violation
        var pinkScaled = [Float](repeating: 0, count: n)
        vDSP_vsmul(pink, 1, &pScale, &pinkScaled, 1, vDSP_Length(n))
        var noiseMixed = [Float](repeating: 0, count: n)
        vDSP_vadd(noise, 1, pinkScaled, 1, &noiseMixed, 1, vDSP_Length(n))
        noise = noiseMixed

        var hpNoise = BiquadFilter.highpass(cutoff: baseFreq * 0.3, sampleRate: sr)
        hpNoise.processInPlace(&noise, count: n)
        var lpNoise = BiquadFilter.lowpass(cutoff: min(sr * 0.46, baseFreq * 3.5), sampleRate: sr)
        lpNoise.processInPlace(&noise, count: n)

        // Noise envelope multiply — vectorized via separate output buffers
        var noiseEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &noiseEnv, count: n, decay: decay * 1.15, sampleRate: sampleRate)
        var noiseEnved = [Float](repeating: 0, count: n)
        vDSP_vmul(noise, 1, noiseEnv, 1, &noiseEnved, 1, vDSP_Length(n))
        var noiseScale: Float = 0.9
        var noiseOut = [Float](repeating: 0, count: n)
        vDSP_vsmul(noiseEnved, 1, &noiseScale, &noiseOut, 1, vDSP_Length(n))
        noise = noiseOut

        // Mix tonal + noise into output — vectorized
        var sig = [Float](repeating: 0, count: sampleCount)
        vDSP_vadd(tonal, 1, noise, 1, &sig, 1, vDSP_Length(n))

        var hp = BiquadFilter.highpass(cutoff: max(800, baseFreq * 0.22), sampleRate: sr)
        hp.processInPlace(&sig, count: sampleCount)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.12)

        return sig
    }
}
