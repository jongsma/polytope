import Foundation

struct ModalEngine: SynthEngine {
    let name = "Modal"
    let subtitle = "Struck resonance"

    let defaultParams: [String: Double] = [
        "strike_freq": 440, "strike_decay": 0.008, "strike_level": 0.7,
        "body_freq": 220, "body_decay": 0.15, "body_modes": 4,
        "body_spread": 1.4, "body_inharm": 0.02,
        "drive": 1.5, "hp_freq": 40
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "strike_freq": 100...12000, "strike_decay": 0.001...0.2, "strike_level": 0...1,
        "body_freq": 40...2000, "body_decay": 0.03...1.0, "body_modes": 2...8,
        "body_spread": 1.0...3.0, "body_inharm": 0...0.1,
        "drive": 0.5...11, "hp_freq": 20...800
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let strikeFreq = Float(params["strike_freq"] ?? 440)
        let strikeDecay = Float(max(params["strike_decay"] ?? 0.008, 0.0001))
        let strikeLevel = Float(params["strike_level"] ?? 0.7)
        // note_hz is set by the bass track for per-step pitches
        let bodyFreq = Float(params["note_hz"] ?? params["body_freq"] ?? 220)
        let bodyDecay = Float(max(params["body_decay"] ?? 0.15, 0.0001))
        let bodyModes = max(2, min(Int(params["body_modes"] ?? 4), 8))
        let bodySpread = Float(params["body_spread"] ?? 1.4)
        let bodyInharm = Float(params["body_inharm"] ?? 0.02)
        let drive = Float(params["drive"] ?? 1.5)
        let hpFreq = Float(params["hp_freq"] ?? 40)

        var sig = [Float](repeating: 0, count: n)

        // Strike -- short noise burst filtered at strike frequency
        let strikeN = min(Int(sr * 0.03), n)
        if strikeLevel > 0.001 {
            var strike = whiteNoise(sampleCount: strikeN)
            var bp = BiquadFilter.bandpass(center: strikeFreq, bandwidth: strikeFreq * 0.8, sampleRate: sr)
            strike = bp.process(strike)
            let strikeEnv = expDecayEnvelope(sampleCount: strikeN, decay: strikeDecay, sampleRate: sampleRate)
            for i in 0..<strikeN {
                sig[i] += strike[i] * strikeEnv[i] * strikeLevel
            }
        }

        // Body -- sum of decaying sinusoidal modes
        // Frequencies follow: f_n = bodyFreq * n^bodySpread + bodyInharm * n^2
        // This produces tuned (spread=1, inharm=0) to metallic (spread>1, inharm>0) tones
        let bodyEnvLength = min(Int(sr * bodyDecay * 5), n)
        for mode in 1...bodyModes {
            let modeF = Float(mode)
            let freq = bodyFreq * pow(modeF, bodySpread) + bodyInharm * modeF * modeF * bodyFreq
            let clampedFreq = min(freq, sr * 0.45)
            // Higher modes decay faster
            let modeDecay = bodyDecay / (1 + (modeF - 1) * 0.3)
            let env = expDecayEnvelope(sampleCount: bodyEnvLength, decay: modeDecay, sampleRate: sampleRate)
            // Higher modes are quieter
            let modeLevel = 1.0 / modeF

            for i in 0..<bodyEnvLength {
                let t = Float(i) / sr
                sig[i] += sin(2 * Float.pi * clampedFreq * t) * env[i] * modeLevel
            }
        }

        // Output chain
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        return sig
    }
}
