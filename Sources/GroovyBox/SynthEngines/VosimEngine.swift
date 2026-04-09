import Foundation

struct VosimEngine: SynthEngine {
    let name = "VOSIM"
    let subtitle = "Vocal formant"

    let defaultParams: [String: Double] = [
        "vo_pitch": 120, "vo_formant1": 800, "vo_formant2": 1200,
        "vo_f2_level": 0.4, "vo_pulses": 4, "vo_pulse_decay": 0.7,
        "vo_brightness": 0.5, "vo_body_decay": 0.25, "vo_noise": 0.05,
        "vo_drive": 1.5, "vo_hp": 40, "vo_density": 0.9
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "vo_pitch": 20...1000, "vo_formant1": 200...5000, "vo_formant2": 150...8000,
        "vo_f2_level": 0...1, "vo_pulses": 1...16, "vo_pulse_decay": 0.1...1,
        "vo_brightness": 0...1, "vo_body_decay": 0.05...1, "vo_noise": 0...0.5,
        "vo_drive": 0.5...11, "vo_hp": 20...400, "vo_density": 0...1
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let pitch = Float(params["note_hz"] ?? params["vo_pitch"] ?? 120)
        let formant1 = Float(params["vo_formant1"] ?? 800)
        let formant2 = Float(params["vo_formant2"] ?? 1200)
        let f2Level = Float(params["vo_f2_level"] ?? 0.4)
        let numPulses = max(1, min(16, Int(params["vo_pulses"] ?? 4)))
        let pulseDecay = Float(params["vo_pulse_decay"] ?? 0.7)
        let brightness = Float(params["vo_brightness"] ?? 0.5)
        let bodyDecay = Float(max(params["vo_body_decay"] ?? 0.25, 0.0001))
        let noiseMix = Float(params["vo_noise"] ?? 0.05)
        let drive = Float(params["vo_drive"] ?? 1.5)
        let hpFreq = Float(params["vo_hp"] ?? 40)
        let silenceMix = Float(params["vo_density"] ?? 0.9)

        let pitchPeriod = Int(sr / max(pitch, 20))
        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)

        var sig = [Float](repeating: 0, count: n)
        var sampleIdx = 0

        while sampleIdx < n {
            // Generate one burst of VOSIM pulses
            for formantPass in 0..<2 {
                let formant = formantPass == 0 ? formant1 : formant2
                let level: Float = formantPass == 0 ? 1.0 : f2Level
                if level < 0.001 { continue }

                // Pulse duration based on formant, but total burst clamped to pitch period
                let basePulseSamples = max(1, Int(sr / formant))
                // If all pulses would exceed pitch period, shrink each pulse to fit
                let maxBurst = pitchPeriod
                let pulseSamples = min(basePulseSamples, max(1, maxBurst / max(numPulses, 1)))

                var pulseOffset = 0
                for p in 0..<numPulses {
                    if pulseOffset + pulseSamples > maxBurst { break }

                    let decayFactor = pow(pulseDecay, Float(p) * 2.0)
                    let pulseAmp = decayFactor * level

                    for s in 0..<pulseSamples {
                        let idx = sampleIdx + pulseOffset + s
                        if idx >= n { break }

                        let phase = Float.pi * Float(s) / Float(pulseSamples)
                        var pulse = sin(phase)
                        pulse *= pulse  // sin^2

                        // Brightness: raise to a power for sharper pulses
                        if brightness > 0.01 {
                            let sharpness = 1.0 + brightness * 3.0
                            pulse = pow(pulse, sharpness)
                        }

                        sig[idx] += pulse * pulseAmp * bodyEnv[idx]

                        // Breathy noise during pulses
                        if noiseMix > 0.001 {
                            sig[idx] += Float.random(in: -1...1) * noiseMix * pulseAmp * bodyEnv[idx]
                        }
                    }
                    pulseOffset += pulseSamples
                }
            }

            // Always advance by pitch period to maintain pitch tracking.
            // silenceMix controls the gap character:
            // At mix=1: silence between bursts (classic VOSIM)
            // At mix=0: fill gap with low-level continuation of the formant
            if silenceMix < 0.99 {
                let bps = min(Int(sr / formant1), max(1, pitchPeriod / max(numPulses, 1)))
                let burstLen = bps * numPulses
                let gapStart = sampleIdx + burstLen
                let gapEnd = sampleIdx + pitchPeriod
                let fillLevel = (1 - silenceMix) * 0.3
                for g in gapStart..<max(gapStart, gapEnd) where g < n {
                    let t = Float(g - gapStart) / sr
                    sig[g] += sin(2 * Float.pi * formant1 * t) * fillLevel * bodyEnv[g]
                }
            }
            sampleIdx += max(pitchPeriod, 1)
        }

        // Output chain
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)
        for i in 0..<n { sig[i] *= 0.5 }

        return sig
    }
}
