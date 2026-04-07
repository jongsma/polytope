import Foundation

struct LayeredTransient: SynthEngine {
    let name = "LayeredTransient"
    let subtitle = "Hand clap"

    let defaultParams: [String: Double] = [
        "smack_level": 0.8,
        "body_layers": 4, "body_spread": 8, "body_level": 0.7,
        "tone_freq": 1200, "tone_decay": 0.04, "tone_level": 0.5,
        "air_decay": 0.09, "air_level": 0.3,
        "drive": 2.0, "fold_amt": 0.1
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "smack_level": 0...1,
        "body_layers": 3...8, "body_spread": 1...25, "body_level": 0...1,
        "tone_freq": 800...3000, "tone_decay": 0.01...0.12, "tone_level": 0...1,
        "air_decay": 0.03...0.25, "air_level": 0...1,
        "drive": 0.5...4, "fold_amt": 0...0.8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let smackLevel = Float(params["smack_level"] ?? 0.8)
        let bodyLayers = max(1, min(Int(params["body_layers"] ?? 4), 8))
        let bodySpread = Float(params["body_spread"] ?? 8)
        let bodyLevel = Float(params["body_level"] ?? 0.7)
        let toneFreq = Float(params["tone_freq"] ?? 1200)
        let toneDecay = Float(max(params["tone_decay"] ?? 0.04, 0.0001))
        let toneLevel = Float(params["tone_level"] ?? 0.5)
        let airDecay = Float(max(params["air_decay"] ?? 0.09, 0.0001))
        let airLevel = Float(params["air_level"] ?? 0.3)
        let drive = Float(params["drive"] ?? 2.0)
        let foldAmt = Float(params["fold_amt"] ?? 0.1)

        var sig = [Float](repeating: 0, count: n)

        // -- Stage 1: Smack (0-2ms) --
        if smackLevel > 0.001 {
            let smackN = min(Int(sr * 0.002), n)
            var smack = whiteNoise(sampleCount: smackN)
            var smackBP = BiquadFilter.bandpass(center: 1500, bandwidth: 800, sampleRate: sr)
            smack = smackBP.process(smack)
            let smackEnv = expDecayEnvelope(sampleCount: smackN, decay: 0.0015, sampleRate: sampleRate)
            for i in 0..<smackN {
                sig[i] += smack[i] * smackEnv[i] * smackLevel
            }
        }

        // -- Stage 2: Body (2-15ms) --
        if bodyLevel > 0.001 {
            let layerDuration = min(Int(sr * 0.032), n)
            let layerDecay: Float = 0.008

            for layer in 0..<bodyLayers {
                let offset = Int(sr * bodySpread * Float(layer) / Float(max(bodyLayers - 1, 1)) / 1000)
                let startSample = min(Int(sr * 0.002) + offset, n)
                let layerN = min(layerDuration, n - startSample)
                if layerN <= 0 { break }

                let pink = pinkNoise(sampleCount: layerN)
                let white = whiteNoise(sampleCount: layerN)
                var layerSig = [Float](repeating: 0, count: layerN)
                for i in 0..<layerN {
                    layerSig[i] = pink[i] * 0.65 + white[i] * 0.35
                }

                let bpCenter: Float = 1000 * (1 + Float(layer) * 0.06)
                var bp = BiquadFilter.bandpass(center: bpCenter, bandwidth: 1500, sampleRate: sr)
                layerSig = bp.process(layerSig)

                let env = expDecayEnvelope(sampleCount: layerN, decay: layerDecay, sampleRate: sampleRate)
                for i in 0..<layerN {
                    sig[startSample + i] += layerSig[i] * env[i] * bodyLevel
                }
            }
        }

        // -- Stage 3: Tone (0-60ms) --
        if toneLevel > 0.001 {
            let toneN = min(Int(sr * 0.06), n)
            if toneN > 0 {
                var toneNoise = pinkNoise(sampleCount: toneN)
                let toneBW = toneFreq * 1.2
                var toneBP = BiquadFilter.bandpass(center: toneFreq, bandwidth: toneBW, sampleRate: sr)
                toneNoise = toneBP.process(toneNoise)
                // Run through filter twice for sharper resonance
                toneNoise = toneBP.process(toneNoise)
                let toneEnv = expDecayEnvelope(sampleCount: toneN, decay: toneDecay, sampleRate: sampleRate)
                for i in 0..<toneN {
                    sig[i] += toneNoise[i] * toneEnv[i] * toneLevel * 2.5
                }
            }
        }

        // -- Stage 4: Air (60-200ms) --
        if airLevel > 0.001 {
            let airStart = min(Int(sr * 0.06), n)
            let airN = min(Int(sr * 0.2), n - airStart)
            if airN > 0 {
                var airNoise = whiteNoise(sampleCount: airN)
                var airHP = BiquadFilter.highpass(cutoff: 2000, sampleRate: sr)
                airNoise = airHP.process(airNoise)
                let airEnv = expDecayEnvelope(sampleCount: airN, decay: airDecay, sampleRate: sampleRate)
                for i in 0..<airN {
                    sig[airStart + i] += airNoise[i] * airEnv[i] * airLevel
                }
            }
        }

        // -- Output chain --
        if foldAmt > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 2.0)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - foldAmt) + folded[i] * foldAmt
            }
        }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.25)
        var hp = BiquadFilter.highpass(cutoff: 120, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
