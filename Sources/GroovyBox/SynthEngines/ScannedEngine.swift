import Accelerate
import Foundation

struct ScannedEngine: SynthEngine {
    let name = "Scanned"
    let subtitle = "Mass-spring network"
    let isTonal = true

    let defaultParams: [String: Double] = [
        "sc_tune": 0, "sc_shape": 0, "sc_masses": 32,
        "sc_stiffness": 0.3, "sc_damping": 0.998, "sc_strike": 0.8,
        "sc_strike_pos": 0.25, "sc_nonlin": 0,
        "sc_body_decay": 0.5, "sc_brightness": 0.7,
        "sc_drive": 1.5, "sc_hp": 30, "sc_sim_speed": 1.0
    ]

    let paramHelp: [String: String] = [
        "sc_tune": "Tune in semitones around the step's note",
        "sc_shape": "Initial chain shape (0-7)",
        "sc_masses": "Number of masses in chain (16-128)",
        "sc_stiffness": "Spring constant (0.01-1)",
        "sc_damping": "Energy retention per step (0.99-0.9999)",
        "sc_strike": "Initial displacement magnitude (0-1)",
        "sc_strike_pos": "Strike position on chain (0.01-0.99)",
        "sc_nonlin": "Spring nonlinearity (0-0.5)",
        "sc_body_decay": "Amplitude decay (s)",
        "sc_brightness": "Post lowpass brightness (0-1)",
        "sc_drive": "Output saturation drive",
        "sc_hp": "Highpass filter cutoff (Hz)",
        "sc_sim_speed": "Physics simulation speed (0.5-4)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "sc_tune": -12...12, "sc_shape": 0...7, "sc_masses": 16...128,
        "sc_stiffness": 0.01...1, "sc_damping": 0.99...0.9999, "sc_strike": 0...1,
        "sc_strike_pos": 0.01...0.99, "sc_nonlin": 0...0.5,
        "sc_body_decay": 0.05...2, "sc_brightness": 0...1,
        "sc_drive": 0.5...11, "sc_hp": 20...400, "sc_sim_speed": 0.5...4
    ]

    let discreteParams: [String: [String]] = [
        "sc_shape": ["Pluck", "Hammer", "Noise", "Sine", "Square", "Sawtooth", "Impulse Train", "Spiral"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["sc_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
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

        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)

        // Initialize mass positions and velocities
        var pos = [Float](repeating: 0, count: numMasses)
        var vel = [Float](repeating: 0, count: numMasses)

        initializeShape(shape: shape, pos: &pos, strike: strike, strikePos: strikePos, numMasses: numMasses)

        // Physics: run sim at a fixed rate, downsample to audio.
        // simSpeed controls how often the sim runs (higher = more steps = faster evolution).
        // dt is a unitless physics timestep, NOT tied to the audio sample rate.
        // Stability requires dt < 1/sqrt(stiffness); scale dt to guarantee CFL condition.
        let simInterval = max(1, Int(8.0 / simSpeed))
        let dt: Float = min(0.8 / sqrt(max(stiffness, 0.01)), 1.0)

        // Scanning: read the mass chain as a wavetable
        var sig = [Float](repeating: 0, count: n)
        var scanPhase: Float = 0
        let scanInc = pitch / sr

        // Attack ramp
        let attackSamples = min(Int(sr * 0.003), n)

        // Pre-allocate force buffer and temp buffer to avoid per-step allocations
        var forces = [Float](repeating: 0, count: numMasses)
        var temp = [Float](repeating: 0, count: numMasses)
        let innerCount = vDSP_Length(numMasses - 2)

        for i in 0..<n {
            // Run physics simulation at reduced rate
            if i % simInterval == 0 {
                pos.withUnsafeMutableBufferPointer { posBuf in
                    vel.withUnsafeMutableBufferPointer { velBuf in
                        forces.withUnsafeMutableBufferPointer { forcesBuf in
                            temp.withUnsafeMutableBufferPointer { tempBuf in
                                let posPtr = posBuf.baseAddress!
                                let velPtr = velBuf.baseAddress!
                                let forcesPtr = forcesBuf.baseAddress!
                                let tempPtr = tempBuf.baseAddress!

                                // Laplacian: forces[1..<n-1] = stiffness * (pos[0..<n-2] + pos[2..<n] - 2*pos[1..<n-1])
                                // tempA (stored in forces+1) = pos[0..] + pos[2..]
                                vDSP_vadd(posPtr, 1, posPtr + 2, 1, forcesPtr + 1, 1, innerCount)
                                // tempB = 2 * pos[1..]
                                var two: Float = 2.0
                                vDSP_vsmul(posPtr + 1, 1, &two, tempPtr, 1, innerCount)
                                // forces = neighbors - 2*center
                                vDSP_vsub(tempPtr, 1, forcesPtr + 1, 1, forcesPtr + 1, 1, innerCount)
                                // forces *= stiffness
                                var stiff = stiffness
                                vDSP_vsmul(forcesPtr + 1, 1, &stiff, forcesPtr + 1, 1, innerCount)

                                // Nonlinear hardening spring: forces += nonlin * (-4) * pos^3.
                                // The cubic term drops as amplitude^3, so it needs a strong
                                // coefficient to stay audible through the decay envelope.
                                if nonlin > 0.001 {
                                    // temp = pos[1..] * pos[1..]
                                    vDSP_vmul(posPtr + 1, 1, posPtr + 1, 1, tempPtr, 1, innerCount)
                                    // temp = temp * pos[1..] (now pos^3)
                                    vDSP_vmul(tempPtr, 1, posPtr + 1, 1, tempPtr, 1, innerCount)
                                    // temp *= nonlin * (-4)
                                    var nlCoeff = nonlin * (-4.0)
                                    vDSP_vsmul(tempPtr, 1, &nlCoeff, tempPtr, 1, innerCount)
                                    // forces += temp
                                    vDSP_vadd(forcesPtr + 1, 1, tempPtr, 1, forcesPtr + 1, 1, innerCount)
                                }

                                // vel = (vel + forces * dt) * damping
                                var dtVal = dt
                                vDSP_vsma(forcesPtr + 1, 1, &dtVal, velPtr + 1, 1, velPtr + 1, 1, innerCount)
                                var damp = damping
                                vDSP_vsmul(velPtr + 1, 1, &damp, velPtr + 1, 1, innerCount)

                                // pos += vel * dt
                                vDSP_vsma(velPtr + 1, 1, &dtVal, posPtr + 1, 1, posPtr + 1, 1, innerCount)

                                // Clamp positions to prevent runaway from nonlinear term
                                var lo: Float = -2
                                var hi: Float = 2
                                vDSP_vclip(posPtr + 1, 1, &lo, &hi, posPtr + 1, 1, innerCount)
                            }
                        }
                    }
                }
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
        lp.processInPlace(&sig, count: n)

        // Output chain
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        var half: Float = 0.5
        vDSP_vsmul(sig, 1, &half, &sig, 1, vDSP_Length(n))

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
