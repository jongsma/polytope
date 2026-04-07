import Foundation

struct PitchSweepDrum: SynthEngine {
    let name = "PitchSweepDrum"
    let subtitle = "Analog kick"

    let defaultParams: [String: Double] = [
        "body_freq": 52, "pitch_drop": 3.8, "pitch_time": 0.038,
        "body_decay": 0.32, "click_tone": 2800, "click_decay": 0.006,
        "click_level": 0.55, "sub_level": 0.35, "drive": 2.2,
        "asym": 0.4, "tone_fold": 0.0, "hp_freq": 28
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "body_freq": 30...120, "pitch_drop": 1...5, "pitch_time": 0.01...0.15,
        "body_decay": 0.05...0.5, "click_tone": 800...6000, "click_decay": 0.002...0.02,
        "click_level": 0...1, "sub_level": 0...0.8, "drive": 0.5...6,
        "asym": 0...0.8, "tone_fold": 0...1, "hp_freq": 10...80
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let bodyFreq = Float(params["body_freq"] ?? 52)
        let pitchDrop = Float(params["pitch_drop"] ?? 3.8)
        let pitchTime = Float(max(params["pitch_time"] ?? 0.038, 0.0001))
        let bodyDecay = Float(params["body_decay"] ?? 0.32)
        let clickTone = Float(params["click_tone"] ?? 2800)
        let clickDecay = Float(max(params["click_decay"] ?? 0.006, 0.0001))
        let clickLevel = Float(params["click_level"] ?? 0.55)
        let subLevel = Float(params["sub_level"] ?? 0.35)
        let drive = Float(params["drive"] ?? 2.2)
        let asym = Float(params["asym"] ?? 0.4)
        let toneFold = Float(params["tone_fold"] ?? 0.0)
        let hpFreq = Float(params["hp_freq"] ?? 28)

        // Pitch sweep frequency curve
        var freq = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / sr
            freq[i] = min(max(bodyFreq * pow(2, pitchDrop) * exp(-t / pitchTime) + bodyFreq, 10), 1200)
        }

        // Body oscillator with phase accumulation
        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)
        var phase: Float = 0
        var body = [Float](repeating: 0, count: n)
        for i in 0..<n {
            phase += 2 * Float.pi * freq[i] / sr
            body[i] = (sin(phase) + 0.12 * sin(2 * phase + 0.3)) * bodyEnv[i]
        }

        // Sub oscillator
        var subPhase: Float = 0
        let subEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay * 1.4, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * 0.5 / sr
            sub[i] = sin(subPhase) * subLevel * subEnv[i]
        }

        // Membrane texture: short KS burst
        let wgN = min(n, Int(sr * 0.06))
        var wg = karplusStrong(frequency: bodyFreq * 1.7, sampleCount: wgN,
                                sampleRate: sampleRate, feedback: 0.88, brightness: 0.7)
        let wgEnv = expDecayEnvelope(sampleCount: n, decay: 0.035, sampleRate: sampleRate)
        // Pad to full length
        if wg.count < n { wg += [Float](repeating: 0, count: n - wg.count) }
        for i in 0..<n { wg[i] *= wgEnv[i] * 0.16 }

        // Click transient
        let clN = min(n, Int(sr * 0.022))
        var click = [Float](repeating: 0, count: clN)
        for i in 0..<clN {
            let t = Float(i) / sr
            click[i] = sin(2 * Float.pi * clickTone * t) * exp(-t / clickDecay)
        }
        let pink = pinkNoise(sampleCount: clN)
        for i in 0..<clN { click[i] += pink[i] * 0.35 }
        var bpFilter = BiquadFilter.bandpass(center: 3800, bandwidth: 6400, sampleRate: sr)
        click = bpFilter.process(click)
        var clickPadded = [Float](repeating: 0, count: n)
        for i in 0..<clN { clickPadded[i] = click[i] * clickLevel }

        // Mix
        var sig = [Float](repeating: 0, count: n)
        for i in 0..<n {
            sig[i] = body[i] + sub[i] + wg[i] + clickPadded[i]
        }

        // Wave fold
        if toneFold > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 1 + toneFold * 2.5)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - toneFold) + folded[i] * toneFold
            }
        }

        // Asymmetric shaping -- bias waveform before saturation
        // This produces audible harmonic differences unlike post-sat asymmetry
        if asym > 0.01 {
            for i in 0..<n {
                let x = sig[i]
                if x >= 0 {
                    sig[i] = x * (1 + asym * 1.5)
                } else {
                    sig[i] = x * (1 - asym * 0.6)
                }
            }
        }

        // Saturation + highpass
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
