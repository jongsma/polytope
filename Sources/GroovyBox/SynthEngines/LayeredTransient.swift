import Foundation

struct LayeredTransient: SynthEngine {
    let name = "LayeredTransient"
    let subtitle = "Hand clap"

    let defaultParams: [String: Double] = [
        "smack_level": 0.8,
        "body_layers": 4, "body_spread": 8, "body_level": 0.7,
        "tone_freq": 1200, "tone_decay": 0.04, "tone_level": 0.5,
        "air_start": 30, "air_decay": 0.09, "air_color": 0.6, "air_level": 0.3,
        "drive": 2.0, "fold_amt": 0.1
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "smack_level": 0...1,
        "body_layers": 3...8, "body_spread": 1...40, "body_level": 0...1,
        "tone_freq": 800...3000, "tone_decay": 0.01...0.12, "tone_level": 0...1,
        "air_start": 5...80, "air_decay": 0.03...0.35, "air_color": 0...1, "air_level": 0...1,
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
        let airStartMs = Float(params["air_start"] ?? 30)
        let airDecay = Float(max(params["air_decay"] ?? 0.09, 0.0001))
        let airColor = Float(params["air_color"] ?? 0.6)
        let airLevel = Float(params["air_level"] ?? 0.3)
        let drive = Float(params["drive"] ?? 2.0)
        let foldAmt = Float(params["fold_amt"] ?? 0.1)

        var sig = [Float](repeating: 0, count: n)

        // -- Stage 1: Smack (0-5ms) --
        // Strong initial transient: white noise burst + click sine
        if smackLevel > 0.001 {
            let smackN = min(Int(sr * 0.005), n)
            var smack = whiteNoise(sampleCount: smackN)
            // Wide bandpass to let energy through
            var smackBP = BiquadFilter.bandpass(center: 2000, bandwidth: 3000, sampleRate: sr)
            smack = smackBP.process(smack)
            let smackEnv = expDecayEnvelope(sampleCount: smackN, decay: 0.003, sampleRate: sampleRate)
            // Add a click sine for attack definition
            for i in 0..<smackN {
                let t = Float(i) / sr
                let click = sin(2 * Float.pi * 1800 * t) * exp(-t / 0.001) * 0.6
                sig[i] += (smack[i] + click) * smackEnv[i] * smackLevel * 1.8
            }
        }

        // -- Stage 2: Body (after smack, spread over body_spread ms) --
        // Staggered noise bursts -- the multi-hit clap character
        if bodyLevel > 0.001 {
            let layerDuration = min(Int(sr * 0.035), n)
            let layerDecay: Float = 0.012

            for layer in 0..<bodyLayers {
                let offset = Int(sr * bodySpread * Float(layer) / Float(max(bodyLayers - 1, 1)) / 1000)
                let startSample = min(Int(sr * 0.004) + offset, n)
                let layerN = min(layerDuration, n - startSample)
                if layerN <= 0 { break }

                let pink = pinkNoise(sampleCount: layerN)
                let white = whiteNoise(sampleCount: layerN)
                var layerSig = [Float](repeating: 0, count: layerN)
                for i in 0..<layerN {
                    layerSig[i] = pink[i] * 0.65 + white[i] * 0.35
                }

                // Each layer varies more in bandpass center (15% per layer)
                let bpCenter: Float = 1000 * (1 + Float(layer) * 0.15)
                var bp = BiquadFilter.bandpass(center: bpCenter, bandwidth: 2000, sampleRate: sr)
                layerSig = bp.process(layerSig)

                let env = expDecayEnvelope(sampleCount: layerN, decay: layerDecay, sampleRate: sampleRate)
                // Later layers slightly louder for building energy
                let layerGain: Float = 1.0 + Float(layer) * 0.08
                for i in 0..<layerN {
                    sig[startSample + i] += layerSig[i] * env[i] * bodyLevel * layerGain
                }
            }
        }

        // -- Stage 3: Tone (0-60ms) --
        // Resonant color that defines brightness/darkness
        if toneLevel > 0.001 {
            let toneN = min(Int(sr * 0.06), n)
            if toneN > 0 {
                var toneNoise = pinkNoise(sampleCount: toneN)
                let toneBW = toneFreq * 1.2
                var toneBP = BiquadFilter.bandpass(center: toneFreq, bandwidth: toneBW, sampleRate: sr)
                toneNoise = toneBP.process(toneNoise)
                toneNoise = toneBP.process(toneNoise)
                let toneEnv = expDecayEnvelope(sampleCount: toneN, decay: toneDecay, sampleRate: sampleRate)
                for i in 0..<toneN {
                    sig[i] += toneNoise[i] * toneEnv[i] * toneLevel * 2.5
                }
            }
        }

        // -- Stage 4: Air (air_start ms onwards) --
        // Room tail with controllable color and resonant ring
        if airLevel > 0.001 {
            let airStart = min(Int(sr * airStartMs / 1000), n)
            // Extend air buffer to 5x decay time so envelope reaches near-zero naturally
            let airDuration = max(0.3, airDecay * 5)
            let airN = min(Int(sr * airDuration), n - airStart)
            if airN > 0 {
                // Blend white and pink noise based on air_color
                // 0 = dark (all pink), 1 = bright (all white)
                let white = whiteNoise(sampleCount: airN)
                let pink = pinkNoise(sampleCount: airN)
                var airNoise = [Float](repeating: 0, count: airN)
                for i in 0..<airN {
                    airNoise[i] = white[i] * airColor + pink[i] * (1 - airColor)
                }
                var airHP = BiquadFilter.highpass(cutoff: 1200, sampleRate: sr)
                airNoise = airHP.process(airNoise)

                // Resonant ring -- gives the tail a pitched shimmer
                var ring = [Float](repeating: 0, count: airN)
                let ringFreq: Float = 3200
                let ringDecay: Float = airDecay * 0.7
                let ringEnv = expDecayEnvelope(sampleCount: airN, decay: ringDecay, sampleRate: sampleRate)
                for i in 0..<airN {
                    let t = Float(i) / sr
                    ring[i] = sin(2 * Float.pi * ringFreq * t) * ringEnv[i] * 0.15
                }

                let airEnv = expDecayEnvelope(sampleCount: airN, decay: airDecay, sampleRate: sampleRate)
                // Crossfade in over ~3ms to avoid abrupt start
                let fadeIn = min(Int(sr * 0.003), airN)
                for i in 0..<airN {
                    let fade: Float = i < fadeIn ? Float(i) / Float(fadeIn) : 1.0
                    sig[airStart + i] += (airNoise[i] + ring[i]) * airEnv[i] * airLevel * fade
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
