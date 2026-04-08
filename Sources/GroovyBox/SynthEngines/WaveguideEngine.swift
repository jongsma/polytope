import Foundation

struct WaveguideEngine: SynthEngine {
    let name = "Waveguide"
    let subtitle = "Bidirectional delay"

    let defaultParams: [String: Double] = [
        "wg_pitch": 220, "wg_excite": 0, "wg_attack": 0.005,
        "wg_brightness": 0.7, "wg_damping": 0.98, "wg_scatter": 0.1,
        "wg_nonlin": 0, "wg_detune": 0, "wg_position": 0.5,
        "wg_body": 0.2, "wg_drive": 1.5, "wg_hp": 30, "wg_mix": 0.8
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "wg_pitch": 20...4000, "wg_excite": 0...3, "wg_attack": 0.0005...0.1,
        "wg_brightness": 0.05...1, "wg_damping": 0.8...0.9999, "wg_scatter": 0...1,
        "wg_nonlin": 0...1, "wg_detune": 0...0.1, "wg_position": 0.01...0.99,
        "wg_body": 0...1, "wg_drive": 0.5...11, "wg_hp": 10...800, "wg_mix": 0...1
    ]

    let discreteParams: [String: [String]] = [
        "wg_excite": ["Noise Burst", "Impulse", "Filtered Noise", "Sine Burst"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let pitch = Float(params["note_hz"] ?? params["wg_pitch"] ?? 220)
        let exciteType = max(0, min(3, Int(params["wg_excite"] ?? 0)))
        let attack = Float(max(params["wg_attack"] ?? 0.005, 0.0001))
        let brightness = Float(params["wg_brightness"] ?? 0.7)
        let damping = Float(params["wg_damping"] ?? 0.98)
        let scatter = Float(params["wg_scatter"] ?? 0.1)
        let nonlin = Float(params["wg_nonlin"] ?? 0)
        let detune = Float(params["wg_detune"] ?? 0)
        let position = Float(params["wg_position"] ?? 0.5)
        let bodyMix = Float(params["wg_body"] ?? 0.2)
        let drive = Float(params["wg_drive"] ?? 1.5)
        let hpFreq = Float(params["wg_hp"] ?? 30)
        let wetDry = Float(params["wg_mix"] ?? 0.8)

        // Delay line lengths
        let baseLength = sr / max(pitch, 20)
        let fwdLen = max(2, Int(baseLength * (1 + detune / 2)))
        let bwdLen = max(2, Int(baseLength * (1 - detune / 2)))

        // Circular buffers
        var fwdLine = [Float](repeating: 0, count: fwdLen)
        var bwdLine = [Float](repeating: 0, count: bwdLen)
        var fwdIdx = 0
        var bwdIdx = 0

        // Junction B lowpass state
        var lpState: Float = 0

        // Generate exciter signal
        let exciterN = min(Int(sr * attack), n)
        let exciter = generateExciter(type: exciteType, length: exciterN, pitch: pitch, sampleRate: sr)

        // Inject exciter into forward line at position
        let injectPoint = max(0, min(fwdLen - 1, Int(Float(fwdLen) * position)))
        for i in 0..<exciterN {
            let idx = (injectPoint + i) % fwdLen
            fwdLine[idx] += exciter[i]
        }

        // Process
        var sig = [Float](repeating: 0, count: n)
        var drySig = [Float](repeating: 0, count: n)

        // Store dry exciter for mix
        for i in 0..<exciterN where i < n {
            drySig[i] = exciter[i]
        }

        for i in 0..<n {
            // Read from forward delay line (output tap)
            let fwdOut = fwdLine[fwdIdx]

            // Junction B: lowpass filter + reflection into backward line
            lpState = brightness * fwdOut + (1 - brightness) * lpState
            let reflected = lpState * damping
            bwdLine[bwdIdx] = reflected

            // Read from backward delay line
            let bwdOut = bwdLine[(bwdIdx + bwdLen - 1) % bwdLen]

            // Junction A: scatter + nonlinearity, re-inject into forward line
            let kept = bwdOut * (1 - scatter)
            var feedback = kept
            if nonlin > 0.001 {
                // Wet/dry blend: clean signal mixed with shaped signal
                // prevents the compounding distortion of full feedback nonlinearity
                let shaped = tanh(feedback * 2)
                feedback = feedback * (1 - nonlin) + shaped * nonlin
            }
            // Limiter in the loop -- prevents runaway amplitude
            feedback = max(-0.95, min(0.95, feedback))
            fwdLine[fwdIdx] = feedback

            // Output
            sig[i] = fwdOut

            // Advance indices
            fwdIdx = (fwdIdx + 1) % fwdLen
            bwdIdx = (bwdIdx + 1) % bwdLen
        }

        // Body resonance: bandpass at pitch frequency
        if bodyMix > 0.001 {
            var bodySig = sig
            var bp = BiquadFilter.bandpass(center: pitch, bandwidth: pitch * 0.5, sampleRate: sr)
            bodySig = bp.process(bodySig)
            for i in 0..<n {
                sig[i] = sig[i] * (1 - bodyMix) + bodySig[i] * bodyMix
            }
        }

        // Wet/dry mix
        for i in 0..<n {
            sig[i] = sig[i] * wetDry + drySig[i] * (1 - wetDry)
        }

        // Output chain
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        sig = hp.process(sig)
        normalize(&sig)

        // Match output level with other engines
        for i in 0..<n { sig[i] *= 0.5 }

        return sig
    }

    private func generateExciter(type: Int, length: Int, pitch: Float, sampleRate: Float) -> [Float] {
        var exciter = [Float](repeating: 0, count: length)

        switch type {
        case 0:
            // Noise burst
            for i in 0..<length {
                exciter[i] = Float.random(in: -1...1)
                    * (1 - Float(i) / Float(length))
            }

        case 1:
            // Impulse + short noise tail
            if length > 0 { exciter[0] = 1.0 }
            let tailLen = min(length, Int(sampleRate * 0.001))
            for i in 1..<tailLen {
                exciter[i] = Float.random(in: -0.3...0.3)
                    * (1 - Float(i) / Float(tailLen))
            }

        case 2:
            // Filtered noise (breathy)
            var noise = pinkNoise(sampleCount: length)
            var bp = BiquadFilter.bandpass(center: pitch, bandwidth: pitch * 1.5, sampleRate: sampleRate)
            noise = bp.process(noise)
            for i in 0..<length {
                exciter[i] = noise[i] * (1 - Float(i) / Float(length))
            }

        case 3:
            // Sine burst
            for i in 0..<length {
                let t = Float(i) / sampleRate
                exciter[i] = sin(2 * Float.pi * pitch * t)
                    * (1 - Float(i) / Float(length))
            }

        default:
            break
        }

        return exciter
    }
}
