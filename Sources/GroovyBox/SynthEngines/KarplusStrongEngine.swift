import Foundation

struct KarplusStrongEngine: SynthEngine {
    let name = "KarplusStrong"
    let subtitle = "Plucked string"

    let defaultParams: [String: Double] = [
        "note_hz": 65.41, "pitch_bend": 1.8, "bend_time": 0.038,
        "ks_feedback": 0.985, "ks_brightness": 0.72, "sub_level": 0.42,
        "sub_decay": 0.45, "body_decay": 0.30, "harmonics": 0.18,
        "drive": 1.9, "asym": 0.35, "lp_cutoff": 1400
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "note_hz": 20...500, "pitch_bend": 1...4, "bend_time": 0.01...0.1,
        "ks_feedback": 0.95...0.999, "ks_brightness": 0.3...1, "sub_level": 0...0.8,
        "sub_decay": 0.1...1, "body_decay": 0.1...0.8, "harmonics": 0...0.5,
        "drive": 0.5...6, "asym": 0...0.8, "lp_cutoff": 200...8000
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(max(params["note_hz"] ?? 65.41, 20))
        let pitchBend = Float(params["pitch_bend"] ?? 1.8)
        let bendTime = Float(max(params["bend_time"] ?? 0.038, 0.0001))
        let ksFeedback = Float(params["ks_feedback"] ?? 0.985)
        let ksBrightness = Float(params["ks_brightness"] ?? 0.72)
        let subLevel = Float(params["sub_level"] ?? 0.42)
        let subDecay = Float(params["sub_decay"] ?? 0.45)
        let bodyDecay = Float(params["body_decay"] ?? 0.30)
        let harmonicsLevel = Float(params["harmonics"] ?? 0.18)
        let drive = Float(params["drive"] ?? 1.9)
        let asym = Float(params["asym"] ?? 0.35)
        let lpCutoff = Float(params["lp_cutoff"] ?? 1400)

        // Pitch bend frequency curve
        var freq = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            let bend = noteHz * pow(2, pitchBend / 12) * exp(-t / bendTime)
            freq[i] = min(max(noteHz + bend, 20), 800)
        }

        // Karplus-Strong body
        var ks = karplusStrong(frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
                               feedback: ksFeedback, brightness: ksBrightness)
        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)
        for i in 0..<n { ks[i] *= bodyEnv[i] }

        // Harmonics
        let harmEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay * 0.65, sampleRate: sampleRate)
        var phase: Float = 0
        var harm = [Float](repeating: 0, count: n)
        for i in 0..<n {
            phase += 2 * Float.pi * freq[i] / sr
            harm[i] = (sin(2 * phase) * 0.5 + sin(3 * phase) * 0.25) * harmonicsLevel * harmEnv[i]
        }

        // Sub oscillator
        var subPhase: Float = 0
        let subEnv = expDecayEnvelope(sampleCount: n, decay: subDecay, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * 0.5 / sr
            sub[i] = sin(subPhase) * subLevel * subEnv[i]
        }

        // Mix
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n { sig[i] = ks[i] + harm[i] + sub[i] }

        // Process
        asymmetricSaturation(&sig, drive: drive, asymmetry: asym)
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        sig = lp.process(sig)
        var hp = BiquadFilter.highpass(cutoff: 22, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
