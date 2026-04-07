import Foundation

struct DualOscNoise: SynthEngine {
    let name = "DualOscNoise"
    let subtitle = "Snare wire"

    let defaultParams: [String: Double] = [
        "head_freq": 195, "head_freq2": 312, "coupling": 0.28,
        "head_decay": 0.048, "head_ring": 0.5, "wire_decay": 0.14, "wire_mix": 0.58,
        "wire_tone": 5800, "wire_ring": 0.5, "body_mode": 0.15, "drive": 1.6, "fold_amt": 0.2
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "head_freq": 80...400, "head_freq2": 150...600, "coupling": 0...0.8,
        "head_decay": 0.01...0.2, "head_ring": 0...1, "wire_decay": 0.04...0.5, "wire_mix": 0.1...0.9,
        "wire_tone": 2000...12000, "wire_ring": 0...1, "body_mode": 0...1, "drive": 0.5...5, "fold_amt": 0...0.8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let headFreq = Float(params["head_freq"] ?? 195)
        let headFreq2 = Float(params["head_freq2"] ?? 312)
        let coupling = Float(params["coupling"] ?? 0.28)
        let headDecay = Float(params["head_decay"] ?? 0.048)
        let wireDecay = Float(params["wire_decay"] ?? 0.14)
        let wireMix = Float(params["wire_mix"] ?? 0.58)
        let wireTone = Float(params["wire_tone"] ?? 5800)
        let bodyMode = Float(params["body_mode"] ?? 0.15)
        let drive = Float(params["drive"] ?? 1.6)
        let foldAmt = Float(params["fold_amt"] ?? 0.2)

        let headRing = Float(params["head_ring"] ?? 0.5)
        // Ring scales between tight (0.005s) and full head_decay
        let effectiveHeadDecay = 0.005 + (headDecay - 0.005) * headRing
        let headEnv = expDecayEnvelope(sampleCount: n, decay: effectiveHeadDecay, sampleRate: sampleRate)

        // Coupled head modes
        var head = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let phi1 = 2 * Float.pi * headFreq * t
            let phi2 = 2 * Float.pi * headFreq2 * t
            let mode1 = sin(phi1 + coupling * sin(phi2))
            let mode2 = sin(phi2 + coupling * sin(phi1)) * 0.65
            head[i] = (mode1 + mode2) * headEnv[i] * (1 - wireMix)
        }

        // Shell body -- low thump that gives the snare weight
        let bN = min(n, Int(sr * 0.12))
        var body = [Float](repeating: 0, count: n)
        for i in 0..<bN {
            let t = Float(i) / sr
            // Two harmonics for fuller body resonance
            let fund = sin(2 * Float.pi * 120 * t)
            let harm = sin(2 * Float.pi * 190 * t) * 0.4
            body[i] = (fund + harm) * exp(-t / 0.035) * bodyMode * 2.0
        }

        // Wire noise -- bandpass centered on wireTone with controlled width
        var wireNoise = pinkNoise(sampleCount: n)
        var bp = BiquadFilter.bandpass(center: wireTone, bandwidth: wireTone * 0.8, sampleRate: sr)
        wireNoise = bp.process(wireNoise)

        // Wire ring -- tonal sine that tracks wireTone
        let wireRing = Float(params["wire_ring"] ?? 0.5)
        let wireEnv = expDecayEnvelope(sampleCount: n, decay: wireDecay, sampleRate: sampleRate)
        let ringDecay = wireDecay * 0.4
        let ringEnv = expDecayEnvelope(sampleCount: n, decay: ringDecay, sampleRate: sampleRate)
        var wire = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let ring = sin(2 * Float.pi * wireTone * t) * ringEnv[i] * wireRing
            wire[i] = (wireNoise[i] + ring) * wireEnv[i] * wireMix
        }

        // Fold wire
        if foldAmt > 0.01 {
            var folded = wire
            waveFold(&folded, drive: 1.5)
            for i in 0..<n {
                wire[i] = wire[i] * (1 - foldAmt) + folded[i] * foldAmt
            }
        }

        // Mix + process
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n { sig[i] = head[i] + body[i] + wire[i] }

        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.2)
        var hp = BiquadFilter.highpass(cutoff: 55, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
