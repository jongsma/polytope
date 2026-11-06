import Foundation
import Accelerate
import GroovyDSP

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

    let paramHelp: [String: String] = [
        "smack_level": "Initial transient crack level",
        "body_layers": "Number of staggered hits",
        "body_spread": "Time spread between layers (ms)",
        "body_level": "Body hits level",
        "tone_freq": "Tonal color frequency (Hz)",
        "tone_decay": "Tone decay time",
        "tone_level": "Tonal color level",
        "air_start": "Room tail onset delay (ms)",
        "air_decay": "Room tail decay",
        "air_color": "Noise color (0=dark pink, 1=bright white)",
        "air_level": "Room tail level",
        "drive": "Saturation drive",
        "fold_amt": "Wave-folding amount"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "smack_level": 0...1,
        "body_layers": 3...8, "body_spread": 1...80, "body_level": 0...1,
        "tone_freq": 800...3000, "tone_decay": 0.01...0.12, "tone_level": 0...1,
        "air_start": 5...80, "air_decay": 0.03...0.35, "air_color": 0...1, "air_level": 0...1,
        "drive": 0.5...6, "fold_amt": 0...0.8
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "smack_level": .percent, "body_layers": .count, "body_spread": .ms, "body_level": .percent,
        "tone_freq": .hz, "tone_decay": .seconds, "tone_level": .percent, "air_start": .ms,
        "air_decay": .seconds, "air_color": .percent, "air_level": .percent, "drive": .multiplier,
        "fold_amt": .percent
    ]

    var streamKind: Int32 { Int32(GDSP_ENGINE_LAYERED) }

    /// Production render: a random voice seed (plan ruling 9). Once the clap
    /// streams, this no longer feeds playback.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Test-only seeded entry point, kept for its signature (plan ruling 8):
    /// routes to the `VoiceRng`-seeded render with the low 32 bits of `seed`,
    /// so the output is bit-exact reproducible from the seed.
    func renderForTesting(
        sampleCount: Int, sampleRate: Int,
        params: [String: Double], seed: UInt64
    ) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32(truncatingIfNeeded: seed))
    }

    /// Seeded render: the fidelity reference for the streamed C++ voice.
    /// Noise streams: 0 smack white; 1 + 2L / 2 + 2L layer L pink / white;
    /// 17 tone pink; 18 air white; 19 air pink.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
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
            var smackRng = VoiceRng.stream(seed, 0)
            var smack = whiteNoise(sampleCount: smackN, rng: &smackRng)
            // Wide bandpass to let energy through
            var smackBP = BiquadFilter.bandpass(center: 2000, bandwidth: 3000, sampleRate: sr)
            smackBP.processInPlace(&smack, count: smackN)
            var smackEnv = [Float](repeating: 0, count: smackN)
            expDecayEnvelope(into: &smackEnv, count: smackN, decay: 0.003, sampleRate: sampleRate)

            // Build click sine array (scalar — phase accumulation)
            var click = [Float](repeating: 0, count: smackN)
            for i in 0..<smackN {
                let t = Float(i) / sr
                click[i] = sin(2 * Float.pi * 1800 * t) * exp(-t / 0.001) * 0.6
            }

            // combined[i] = smack[i] + click[i]
            var combined = [Float](repeating: 0, count: smackN)
            vDSP_vadd(smack, 1, click, 1, &combined, 1, vDSP_Length(smackN))

            // envScaled[i] = combined[i] * smackEnv[i]
            var envScaled = [Float](repeating: 0, count: smackN)
            vDSP_vmul(combined, 1, smackEnv, 1, &envScaled, 1, vDSP_Length(smackN))

            // sig[i] += envScaled[i] * (smackLevel * 1.8)
            var gain = smackLevel * 1.8
            sig.withUnsafeMutableBufferPointer { sigBuf in
                let p = sigBuf.baseAddress!
                vDSP_vsma(envScaled, 1, &gain, p, 1, p, 1, vDSP_Length(smackN))
            }
        }

        // -- Stage 2: Body (after smack, spread over body_spread ms) --
        // Staggered noise bursts -- the multi-hit clap character
        if bodyLevel > 0.001 {
            let layerDuration = min(Int(sr * 0.05), n)
            let layerDecay: Float = 0.018

            for layer in 0..<bodyLayers {
                let offset = Int(sr * bodySpread * Float(layer) / Float(max(bodyLayers - 1, 1)) / 1000)
                let startSample = min(Int(sr * 0.004) + offset, n)
                let layerN = min(layerDuration, n - startSample)
                if layerN <= 0 { break }

                var pinkBuf = [Float](repeating: 0, count: layerN)
                var lp = VoiceRng.stream(seed, 1 + 2 * layer)
                var lw = VoiceRng.stream(seed, 2 + 2 * layer)
                pinkNoise(into: &pinkBuf, count: layerN, rng: &lp)
                var whiteBuf = [Float](repeating: 0, count: layerN)
                whiteNoise(into: &whiteBuf, count: layerN, rng: &lw)

                // layerSig[i] = pink[i] * 0.7 + white[i] * 0.3
                // Use vsma: layerSig = pink * 0.7 + 0.0 first, then vsma white * 0.3
                var layerSig = [Float](repeating: 0, count: layerN)
                var pinkGain: Float = 0.7
                vDSP_vsmul(pinkBuf, 1, &pinkGain, &layerSig, 1, vDSP_Length(layerN))
                var whiteGain: Float = 0.3
                vDSP_vsma(whiteBuf, 1, &whiteGain, layerSig, 1, &layerSig, 1, vDSP_Length(layerN))

                // Start lower for warmth, each layer shifts up for spread
                let bpCenter: Float = 600 + Float(layer) * 120
                var bp = BiquadFilter.bandpass(center: bpCenter, bandwidth: 2500, sampleRate: sr)
                bp.processInPlace(&layerSig, count: layerN)

                var env = [Float](repeating: 0, count: layerN)
                expDecayEnvelope(into: &env, count: layerN, decay: layerDecay, sampleRate: sampleRate)
                // The layer fades out over its last 10 ms (raised cosine, 0
                // on its last sample) instead of a hard cut, inside its
                // length (same float operations as the C++ voice).
                let fadeN = min(Int(sr * 0.01), layerN)
                for k in 0..<fadeN {
                    env[layerN - fadeN + k] = env[layerN - fadeN + k]
                        * (0.5 * (1 + cos(Float.pi * Float(k + 1) / Float(fadeN))))
                }

                // envScaled[i] = layerSig[i] * env[i]
                var envScaled = [Float](repeating: 0, count: layerN)
                vDSP_vmul(layerSig, 1, env, 1, &envScaled, 1, vDSP_Length(layerN))

                // Later layers build in energy
                // sig[startSample + i] += envScaled[i] * (bodyLevel * layerGain * 2.0)
                var mixGain = bodyLevel * (1.0 + Float(layer) * 0.12) * 2.0
                sig.withUnsafeMutableBufferPointer { sigBuf in
                    let dest = sigBuf.baseAddress! + startSample
                    vDSP_vsma(envScaled, 1, &mixGain, dest, 1, dest, 1, vDSP_Length(layerN))
                }
            }
        }

        // -- Stage 3: Tone (0-60ms) --
        // Resonant color that defines brightness/darkness
        if toneLevel > 0.001 {
            let toneN = min(Int(sr * 0.06), n)
            if toneN > 0 {
                var toneNoise = [Float](repeating: 0, count: toneN)
                var tr = VoiceRng.stream(seed, 17)
                pinkNoise(into: &toneNoise, count: toneN, rng: &tr)
                let toneBW = toneFreq * 1.2
                var toneBP = BiquadFilter.bandpass(center: toneFreq, bandwidth: toneBW, sampleRate: sr)
                toneBP.processInPlace(&toneNoise, count: toneN)
                toneBP.processInPlace(&toneNoise, count: toneN)
                var toneEnv = [Float](repeating: 0, count: toneN)
                expDecayEnvelope(into: &toneEnv, count: toneN, decay: toneDecay, sampleRate: sampleRate)

                // envScaled[i] = toneNoise[i] * toneEnv[i]
                var envScaled = [Float](repeating: 0, count: toneN)
                vDSP_vmul(toneNoise, 1, toneEnv, 1, &envScaled, 1, vDSP_Length(toneN))

                // sig[i] += envScaled[i] * (toneLevel * 2.5)
                var mixGain = toneLevel * 2.5
                sig.withUnsafeMutableBufferPointer { sigBuf in
                    let p = sigBuf.baseAddress!
                    vDSP_vsma(envScaled, 1, &mixGain, p, 1, p, 1, vDSP_Length(toneN))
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
                var whiteBuf = [Float](repeating: 0, count: airN)
                var aw = VoiceRng.stream(seed, 18)
                var ap = VoiceRng.stream(seed, 19)
                whiteNoise(into: &whiteBuf, count: airN, rng: &aw)
                var pinkBuf = [Float](repeating: 0, count: airN)
                pinkNoise(into: &pinkBuf, count: airN, rng: &ap)

                // airNoise[i] = white[i] * airColor + pink[i] * (1 - airColor)
                var airNoise = [Float](repeating: 0, count: airN)
                var wGain = airColor
                vDSP_vsmul(whiteBuf, 1, &wGain, &airNoise, 1, vDSP_Length(airN))
                var pGain = 1 - airColor
                vDSP_vsma(pinkBuf, 1, &pGain, airNoise, 1, &airNoise, 1, vDSP_Length(airN))

                var airHP = BiquadFilter.highpass(cutoff: 1200, sampleRate: sr)
                airHP.processInPlace(&airNoise, count: airN)

                // Resonant ring -- gives the tail a pitched shimmer (scalar: phase-dependent)
                var ring = [Float](repeating: 0, count: airN)
                let ringFreq: Float = 3200
                let ringDecay: Float = airDecay * 0.7
                var ringEnv = [Float](repeating: 0, count: airN)
                expDecayEnvelope(into: &ringEnv, count: airN, decay: ringDecay, sampleRate: sampleRate)
                for i in 0..<airN {
                    let t = Float(i) / sr
                    ring[i] = sin(2 * Float.pi * ringFreq * t) * ringEnv[i] * 0.15
                }

                var airEnv = [Float](repeating: 0, count: airN)
                expDecayEnvelope(into: &airEnv, count: airN, decay: airDecay, sampleRate: sampleRate)

                // combined[i] = (airNoise[i] + ring[i]) * airEnv[i]
                var combined = [Float](repeating: 0, count: airN)
                vDSP_vadd(airNoise, 1, ring, 1, &combined, 1, vDSP_Length(airN))
                vDSP_vmul(combined, 1, airEnv, 1, &combined, 1, vDSP_Length(airN))

                // Crossfade in over ~3ms to avoid abrupt start (scalar: conditional per sample)
                let fadeIn = min(Int(sr * 0.003), airN)
                sig.withUnsafeMutableBufferPointer { sigBuf in
                    let dest = sigBuf.baseAddress! + airStart
                    // Fade-in region (scalar)
                    for i in 0..<fadeIn {
                        let fade = Float(i) / Float(fadeIn)
                        dest[i] += combined[i] * airLevel * fade
                    }
                    // Post-fade region: sig[airStart+i] += combined[i] * airLevel
                    if fadeIn < airN {
                        combined.withUnsafeBufferPointer { combBuf in
                            var lvl = airLevel
                            let src = combBuf.baseAddress! + fadeIn
                            let dst = dest + fadeIn
                            let postN = vDSP_Length(airN - fadeIn)
                            vDSP_vsma(src, 1, &lvl, dst, 1, dst, 1, postN)
                        }
                    }
                }
            }
        }

        // -- Output chain --
        if foldAmt > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 2.0)
            // sig[i] = sig[i] * (1 - foldAmt) + folded[i] * foldAmt
            var dryGain = 1 - foldAmt
            vDSP_vsmul(sig, 1, &dryGain, &sig, 1, vDSP_Length(n))
            var wetGain = foldAmt
            sig.withUnsafeMutableBufferPointer { sigBuf in
                let p = sigBuf.baseAddress!
                vDSP_vsma(folded, 1, &wetGain, p, 1, p, 1, vDSP_Length(n))
            }
        }

        // Normalize first so saturation always sees consistent peak.
        // Drive adds character (harmonics, compression) without acting
        // as a volume control.
        var hp = BiquadFilter.highpass(cutoff: 120, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.25)

        return sig
    }
}
