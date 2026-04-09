import Foundation

struct PulsarEngine: SynthEngine {
    let name = "Pulsar"
    let subtitle = "Periodic burst"

    let defaultParams: [String: Double] = [
        "pu_pitch": 150, "pu_duty": 0.4, "pu_shape": 0,
        "pu_formant": 1000, "pu_formant_mix": 0.5,
        "pu_masking": 0, "pu_mask_rate": 3,
        "pu_body_decay": 0.3, "pu_brightness": 0.6,
        "pu_noise": 0.03, "pu_drive": 1.5, "pu_hp": 30, "pu_width": 1.0
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "pu_pitch": 20...2000, "pu_duty": 0.05...1, "pu_shape": 0...3,
        "pu_formant": 200...8000, "pu_formant_mix": 0...1,
        "pu_masking": 0...1, "pu_mask_rate": 0.5...20,
        "pu_body_decay": 0.05...1, "pu_brightness": 0...1,
        "pu_noise": 0...0.5, "pu_drive": 0.5...11, "pu_hp": 20...400, "pu_width": 0.5...2
    ]

    let discreteParams: [String: [String]] = [
        "pu_shape": ["Windowed Sine", "Gaussian", "Triangle", "Square"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let pitch = Float(params["note_hz"] ?? params["pu_pitch"] ?? 150)
        let duty = Float(params["pu_duty"] ?? 0.4)
        let shape = max(0, min(3, Int(params["pu_shape"] ?? 0)))
        let formant = Float(params["pu_formant"] ?? 1000)
        let formantMix = Float(params["pu_formant_mix"] ?? 0.5)
        let masking = Float(params["pu_masking"] ?? 0)
        let maskRate = Float(params["pu_mask_rate"] ?? 3)
        let bodyDecay = Float(max(params["pu_body_decay"] ?? 0.3, 0.0001))
        let brightness = Float(params["pu_brightness"] ?? 0.6)
        let noiseMix = Float(params["pu_noise"] ?? 0.03)
        let drive = Float(params["pu_drive"] ?? 1.5)
        let hpFreq = Float(params["pu_hp"] ?? 30)
        let width = Float(params["pu_width"] ?? 1.0)

        let pitchPeriod = max(2, Int(sr / max(pitch, 20)))
        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)

        var sig = [Float](repeating: 0, count: n)
        var sampleIdx = 0

        while sampleIdx < n {
            // Masking: modulate duty cycle with an LFO
            let t = Float(sampleIdx) / sr
            let maskMod = masking > 0.001 ? (1 - masking * 0.5 * (1 + sin(2 * Float.pi * maskRate * t))) : 1.0
            let effectiveDuty = max(0.02, min(1.0, duty * maskMod))

            // Pulsaret length
            let pulsaretLen = max(1, Int(Float(pitchPeriod) * effectiveDuty * width))
            let actualLen = min(pulsaretLen, pitchPeriod, n - sampleIdx)

            // Internal oscillator frequency: blend between pitch-locked and formant
            let oscFreq = pitch * (1 - formantMix) + formant * formantMix

            // Render pulsaret
            for s in 0..<actualLen {
                let phase = Float(s) / Float(actualLen)  // 0 to 1 across pulsaret

                // Window shape
                let window: Float
                switch shape {
                case 1:  // Gaussian
                    let x = (phase - 0.5) * 2  // -1 to 1
                    window = exp(-x * x * 4)
                case 2:  // Triangle
                    window = phase < 0.5 ? phase * 2 : (1 - phase) * 2
                case 3:  // Square
                    window = 1.0
                default:  // Windowed sine (Hann window)
                    window = sin(Float.pi * phase)
                }

                // Oscillator inside the window
                let oscPhase = 2 * Float.pi * oscFreq * Float(s) / sr
                var sample = sin(oscPhase) * window

                // Noise
                if noiseMix > 0.001 {
                    sample += Float.random(in: -1...1) * noiseMix * window
                }

                let idx = sampleIdx + s
                sig[idx] += sample * bodyEnv[idx]
            }

            sampleIdx += pitchPeriod
        }

        // Brightness: lowpass filter
        let lpCutoff = 500 + brightness * sr * 0.4
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        sig = lp.process(sig)

        // Output chain
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)
        for i in 0..<n { sig[i] *= 0.5 }

        return sig
    }
}
