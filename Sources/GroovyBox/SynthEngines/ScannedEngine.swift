import Foundation

struct ScannedEngine: SynthEngine {
    let name = "Scanned"
    let subtitle = "Mass-spring network"

    let defaultParams: [String: Double] = [
        "sc_pitch": 150, "sc_shape": 0, "sc_masses": 64,
        "sc_stiffness": 0.3, "sc_damping": 0.998, "sc_strike": 0.8,
        "sc_strike_pos": 0.25, "sc_nonlin": 0,
        "sc_body_decay": 0.5, "sc_brightness": 0.7,
        "sc_drive": 1.5, "sc_hp": 30, "sc_sim_speed": 1.0
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "sc_pitch": 20...2000, "sc_shape": 0...7, "sc_masses": 16...128,
        "sc_stiffness": 0.01...1, "sc_damping": 0.99...0.9999, "sc_strike": 0...1,
        "sc_strike_pos": 0.01...0.99, "sc_nonlin": 0...1,
        "sc_body_decay": 0.05...2, "sc_brightness": 0...1,
        "sc_drive": 0.5...11, "sc_hp": 20...400, "sc_sim_speed": 0.5...4
    ]

    let discreteParams: [String: [String]] = [
        "sc_shape": ["Pluck", "Hammer", "Noise", "Sine", "Square", "Sawtooth", "Impulse Train", "Spiral"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let pitch = Float(params["note_hz"] ?? params["sc_pitch"] ?? 150)
        let shape = max(0, min(7, Int(params["sc_shape"] ?? 0)))
        let numMasses = max(16, min(128, Int(params["sc_masses"] ?? 64)))
        let stiffness = Float(params["sc_stiffness"] ?? 0.3)
        let damping = Float(params["sc_damping"] ?? 0.998)
        let strike = Float(params["sc_strike"] ?? 0.8)
        let strikePos = Float(params["sc_strike_pos"] ?? 0.25)
        let nonlin = Float(params["sc_nonlin"] ?? 0)
        let bodyDecay = Float(max(params["sc_body_decay"] ?? 0.5, 0.0001))
        let brightness = Float(params["sc_brightness"] ?? 0.7)
        let drive = Float(params["sc_drive"] ?? 1.5)
        let hpFreq = Float(params["sc_hp"] ?? 30)
        let simSpeed = Float(params["sc_sim_speed"] ?? 1.0)

        let bodyEnv = expDecayEnvelope(sampleCount: n, decay: bodyDecay, sampleRate: sampleRate)

        // Initialize mass positions and velocities
        var pos = [Float](repeating: 0, count: numMasses)
        var vel = [Float](repeating: 0, count: numMasses)

        initializeShape(shape: shape, pos: &pos, strike: strike, strikePos: strikePos, numMasses: numMasses)

        // Physics simulation rate: run multiple sim steps per audio sample for stability
        let simStepsPerSample = max(1, Int(simSpeed * 2))
        let dt: Float = 1.0 / (sr * Float(simStepsPerSample))

        // Scanning: read the mass chain as a wavetable
        var sig = [Float](repeating: 0, count: n)
        var scanPhase: Float = 0
        let scanInc = pitch / sr

        // Attack ramp
        let attackSamples = min(Int(sr * 0.003), n)

        for i in 0..<n {
            // Run physics simulation
            for _ in 0..<simStepsPerSample {
                var newPos = pos
                for m in 0..<numMasses {
                    let left = m > 0 ? pos[m - 1] : 0
                    let right = m < numMasses - 1 ? pos[m + 1] : 0

                    // Spring force: F = -k * (displacement from neighbors)
                    var force = stiffness * (left + right - 2 * pos[m])

                    // Nonlinear springs: cubic term adds harmonics
                    if nonlin > 0.001 {
                        let displacement = pos[m]
                        force += nonlin * displacement * displacement * displacement * (-0.5)
                    }

                    vel[m] = (vel[m] + force * dt) * damping
                    newPos[m] = pos[m] + vel[m] * dt
                }
                // Fixed endpoints
                newPos[0] = 0
                newPos[numMasses - 1] = 0
                pos = newPos
            }

            // Scan the chain as wavetable: interpolate between masses
            let tablePos = scanPhase * Float(numMasses - 1)
            let idx0 = max(0, min(numMasses - 2, Int(tablePos)))
            let idx1 = idx0 + 1
            let frac = tablePos - Float(idx0)
            let sample = pos[idx0] * (1 - frac) + pos[idx1] * frac

            let attackRamp: Float = i < attackSamples ? Float(i) / Float(attackSamples) : 1.0
            sig[i] = sample * bodyEnv[i] * attackRamp

            // Advance scan phase
            scanPhase += scanInc
            scanPhase -= Float(Int(scanPhase))
        }

        // Brightness: lowpass
        let lpCutoff = 200 + brightness * sr * 0.4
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

    private func initializeShape(shape: Int, pos: inout [Float], strike: Float, strikePos: Float, numMasses: Int) {
        let center = max(1, min(numMasses - 2, Int(strikePos * Float(numMasses))))

        switch shape {
        case 0:
            // Pluck: single mass displaced
            pos[center] = strike

        case 1:
            // Hammer: group of masses displaced (gaussian shape)
            let width = max(1, numMasses / 8)
            for m in 0..<numMasses {
                let dist = Float(m - center) / Float(width)
                pos[m] = strike * exp(-dist * dist * 2)
            }

        case 2:
            // Noise: random displacement
            for m in 1..<numMasses - 1 {
                pos[m] = Float.random(in: -strike...strike)
            }

        case 3:
            // Sine: smooth wave
            for m in 0..<numMasses {
                pos[m] = strike * sin(Float.pi * Float(m) / Float(numMasses - 1))
            }

        case 4:
            // Square: half up, half down
            for m in 0..<numMasses {
                pos[m] = m < numMasses / 2 ? strike : -strike
            }

        case 5:
            // Sawtooth: linear ramp
            for m in 0..<numMasses {
                pos[m] = strike * (2 * Float(m) / Float(numMasses - 1) - 1)
            }

        case 6:
            // Impulse train: multiple spikes
            let spacing = max(1, numMasses / 6)
            for spike in stride(from: spacing, to: numMasses - 1, by: spacing) {
                pos[spike] = strike * (spike % 2 == 0 ? 1 : -1)
            }

        case 7:
            // Spiral: sine with increasing amplitude
            for m in 0..<numMasses {
                let t = Float(m) / Float(numMasses - 1)
                pos[m] = strike * t * sin(Float.pi * 4 * t)
            }

        default:
            pos[center] = strike
        }

        // Ensure fixed endpoints
        pos[0] = 0
        pos[numMasses - 1] = 0
    }
}
