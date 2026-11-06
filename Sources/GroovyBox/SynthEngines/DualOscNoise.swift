import Accelerate
import Foundation
import GroovyDSP

struct DualOscNoise: SynthEngine {
    let name = "DualOscNoise"
    let subtitle = "Snare wire"

    let defaultParams: [String: Double] = [
        "head_freq": 177, "head_freq2": 286, "coupling": 0.16,
        "head_decay": 0.016, "head_ring": 0.20, "wire_decay": 0.08, "head_wire": 0.30,
        "wire_tone": 4500, "wire_ring": 0.18,
        "body_level": 0.40, "body_freq": 120, "body_decay": 0.035,
        "drive": 1.4, "fold_amt": 0.16
    ]

    let paramHelp: [String: String] = [
        "head_freq": "Top head frequency (Hz)",
        "head_freq2": "Bottom head frequency (Hz)",
        "coupling": "Phase coupling between heads",
        "head_decay": "Head envelope decay",
        "head_ring": "Head tonal ring (0=tight, 1=full ring)",
        "wire_decay": "Wire noise decay",
        "head_wire": "Wire level in mix",
        "wire_tone": "Wire bandpass center frequency (Hz)",
        "wire_ring": "Wire tonal ring (0=noise, 1=pitched)",
        "body_level": "Shell body level",
        "body_freq": "Shell body resonance frequency (Hz)",
        "body_decay": "Shell body envelope decay",
        "drive": "Saturation drive",
        "fold_amt": "Wave-folding amount"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "head_freq": 80...400, "head_freq2": 150...600, "coupling": 0...0.8,
        "head_decay": 0.01...0.2, "head_ring": 0...1, "wire_decay": 0.04...0.5, "head_wire": 0.1...0.9,
        "wire_tone": 2000...12000, "wire_ring": 0...1,
        "body_level": 0...1, "body_freq": 60...250, "body_decay": 0.01...0.12,
        "drive": 0.5...5, "fold_amt": 0...0.8
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "head_freq": .hz, "head_freq2": .hz, "coupling": .percent, "head_decay": .seconds,
        "head_ring": .percent, "wire_decay": .seconds, "head_wire": .percent, "wire_tone": .hz,
        "wire_ring": .percent, "body_level": .percent, "body_freq": .hz, "body_decay": .seconds,
        "drive": .multiplier, "fold_amt": .percent
    ]

    var streamKind: Int32 { Int32(GDSP_ENGINE_DUALOSC) }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let headFreq = Float(params["head_freq"] ?? 177)
        let headFreq2 = Float(params["head_freq2"] ?? 286)
        let coupling = Float(params["coupling"] ?? 0.16)
        let headDecay = Float(params["head_decay"] ?? 0.016)
        let wireDecay = Float(params["wire_decay"] ?? 0.08)
        let wireMix = Float(params["head_wire"] ?? 0.30)
        let wireTone = Float(params["wire_tone"] ?? 4500)
        let bodyMode = Float(params["body_level"] ?? 0.40)
        let drive = Float(params["drive"] ?? 1.4)
        let foldAmt = Float(params["fold_amt"] ?? 0.16)

        let headRing = Float(params["head_ring"] ?? 0.20)
        // Ring scales between tight (0.005s) and full head_decay
        let effectiveHeadDecay = 0.005 + (headDecay - 0.005) * headRing
        var headEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &headEnv, count: n, decay: effectiveHeadDecay, sampleRate: sampleRate)

        // Coupled head modes -- scalar loop required (non-linear phase coupling)
        var headRaw = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let phi1 = 2 * Float.pi * headFreq * t
            let phi2 = 2 * Float.pi * headFreq2 * t
            let mode1 = sin(phi1 + coupling * sin(phi2))
            let mode2 = sin(phi2 + coupling * sin(phi1)) * 0.65
            headRaw[i] = mode1 + mode2
        }

        // Apply envelope and scale with vDSP
        // headEnv * headRaw -> head, then scale by (1 - wireMix)
        var head = [Float](repeating: 0, count: n)
        vDSP_vmul(headRaw, 1, headEnv, 1, &head, 1, vDSP_Length(n))
        // Equal-power crossfade: cos/sin keeps total energy constant
        // regardless of knob position, so volume doesn't shift as you
        // sweep between head and wire.
        var headScale = cos(wireMix * Float.pi * 0.5)
        vDSP_vsmul(head, 1, &headScale, &head, 1, vDSP_Length(n))

        // Shell body -- tunable low thump with fundamental + harmonic
        let bodyFreqVal = Float(params["body_freq"] ?? 120)
        let bodyDecayVal = Float(max(params["body_decay"] ?? 0.035, 0.005))
        let bN = min(n, Int(sr * bodyDecayVal * 4))  // render ~4x decay length
        var body = [Float](repeating: 0, count: n)
        for i in 0..<bN {
            let t = Float(i) / sr
            let fund = sin(2 * Float.pi * bodyFreqVal * t)
            let harm = sin(2 * Float.pi * bodyFreqVal * 1.58 * t) * 0.4
            body[i] = (fund + harm) * exp(-t / bodyDecayVal) * bodyMode * 2.0
        }

        // Wire noise -- bandpass centered on wireTone with controlled width
        var wireNoise = [Float](repeating: 0, count: n)
        var wireRng = VoiceRng.stream(seed, 0)
        pinkNoise(into: &wireNoise, count: n, rng: &wireRng)
        var bp = BiquadFilter.bandpass(center: wireTone, bandwidth: wireTone * 0.8, sampleRate: sr)
        wireNoise = bp.process(wireNoise)

        // Wire ring -- tonal sine that tracks wireTone; scalar loop for sin
        let wireRing = Float(params["wire_ring"] ?? 0.18)
        var wireEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &wireEnv, count: n, decay: wireDecay, sampleRate: sampleRate)
        let ringDecay = wireDecay * 0.4
        var ringEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &ringEnv, count: n, decay: ringDecay, sampleRate: sampleRate)

        // Build ring sine * ringEnv * wireRing into a temp buffer (scalar sin)
        var ringSig = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            ringSig[i] = sin(2 * Float.pi * wireTone * t)
        }
        // ringSig *= ringEnv  (vDSP)
        var ringScale = wireRing
        var ringSigEnv = [Float](repeating: 0, count: n)
        vDSP_vmul(ringSig, 1, ringEnv, 1, &ringSigEnv, 1, vDSP_Length(n))
        vDSP_vsmul(ringSigEnv, 1, &ringScale, &ringSigEnv, 1, vDSP_Length(n))

        // wire = (wireNoise + ringSig) * wireEnv * wireMix  (vDSP)
        var wireSum = [Float](repeating: 0, count: n)
        vDSP_vadd(wireNoise, 1, ringSigEnv, 1, &wireSum, 1, vDSP_Length(n))
        var wire = [Float](repeating: 0, count: n)
        vDSP_vmul(wireSum, 1, wireEnv, 1, &wire, 1, vDSP_Length(n))
        var wireMixScale = sin(wireMix * Float.pi * 0.5)
        vDSP_vsmul(wire, 1, &wireMixScale, &wire, 1, vDSP_Length(n))

        // Fold wire -- drive scales with foldAmt so the knob goes from
        // subtle harmonic shimmer to gnarly distortion across its range.
        if foldAmt > 0.01 {
            var folded = wire
            waveFold(&folded, drive: 1.5 + foldAmt * 4.0)
            // wire = wire * (1 - foldAmt) + folded * foldAmt
            var blend = 1.0 - foldAmt
            var foldScale = foldAmt
            var wireDry = [Float](repeating: 0, count: n)
            var wireWet = [Float](repeating: 0, count: n)
            vDSP_vsmul(wire, 1, &blend, &wireDry, 1, vDSP_Length(n))
            vDSP_vsmul(folded, 1, &foldScale, &wireWet, 1, vDSP_Length(n))
            vDSP_vadd(wireDry, 1, wireWet, 1, &wire, 1, vDSP_Length(n))
        }

        // Mix head + body + wire with vDSP
        var sig = [Float](repeating: 0, count: n)
        vDSP_vadd(head, 1, body, 1, &sig, 1, vDSP_Length(n))
        vDSP_vadd(sig, 1, wire, 1, &sig, 1, vDSP_Length(n))

        // Normalize first so the saturation always sees a consistent peak.
        // Then saturate for character -- drive adds harmonics and compression
        // without acting as a volume control.
        var hp = BiquadFilter.highpass(cutoff: 55, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0.2)

        // Boost output so the snare penetrates the mix. The head transient
        // dominates the peak, leaving the body/wire quiet after normalize.
        // A 1.4x boost lets the body push through; the master bus limiter
        // catches any overshoot.
        var boost: Float = 1.4
        vDSP_vsmul(sig, 1, &boost, &sig, 1, vDSP_Length(n))

        return sig
    }
}
