import Foundation

struct LayeredTransient: SynthEngine {
    let name = "LayeredTransient"
    let subtitle = "Hand clap"

    let defaultParams: [String: Double] = [
        "n_layers": 5, "spread_ms": 12, "layer_decay": 0.009,
        "body_decay": 0.09, "body_freq": 1100, "drive": 1.8, "fold_amt": 0.15
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "n_layers": 3...8, "spread_ms": 5...25, "layer_decay": 0.003...0.02,
        "body_decay": 0.03...0.2, "body_freq": 500...2000, "drive": 0.5...4, "fold_amt": 0...0.8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let nLayers = max(1, min(Int(params["n_layers"] ?? 5), 8))
        let spreadMs = Float(params["spread_ms"] ?? 12)
        let layerDecay = Float(max(params["layer_decay"] ?? 0.009, 0.0001))
        let bodyDecay = Float(max(params["body_decay"] ?? 0.09, 0.0001))
        let bodyFreq = Float(params["body_freq"] ?? 1100)
        let drive = Float(params["drive"] ?? 1.8)
        let foldAmt = Float(params["fold_amt"] ?? 0.15)

        var sig = [Float](repeating: 0, count: n)

        for layer in 0..<nLayers {
            let offset = Int(sr * spreadMs * Float(layer) / 1000)
            let layerN = min(Int(sr * 0.032), n - offset)
            if layerN <= 0 { break }

            let pink = pinkNoise(sampleCount: layerN)
            let white = whiteNoise(sampleCount: layerN)
            var layerSig = [Float](repeating: 0, count: layerN)
            for i in 0..<layerN {
                let t = Float(i) / sr
                let noise = pink[i] * 0.65 + white[i] * 0.35
                let tone = sin(2 * Float.pi * bodyFreq * (1 + Float(layer) * 0.06) * t) * 0.22
                layerSig[i] = (noise + tone) * exp(-t / layerDecay) / (1 + Float(layer) * 0.38)
            }

            var bp = BiquadFilter.bandpass(center: 6750, bandwidth: 12500, sampleRate: sr)
            layerSig = bp.process(layerSig)

            addInPlace(&sig, layerSig, offset: offset)
        }

        // Body decay envelope
        let env = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)
        for i in 0..<n { sig[i] *= env[i] }

        // Fold
        if foldAmt > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 2.0)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - foldAmt) + folded[i] * foldAmt
            }
        }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.25)
        var hp = BiquadFilter.highpass(cutoff: 180, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
