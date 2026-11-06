import Accelerate
import Foundation
import GroovyDSP

struct VosimEngine: SynthEngine {
    let name = "VOSIM"
    let subtitle = "Vocal formant"
    let isTonal = true
    var streamKind: Int32 { Int32(GDSP_ENGINE_VOSIM) }

    let defaultParams: [String: Double] = [
        "vo_tune": 0, "vo_formant1": 800, "vo_formant2": 1200,
        "vo_f2_level": 0.4, "vo_pulses": 4, "vo_pulse_decay": 0.7,
        "vo_brightness": 0.5, "vo_body_decay": 0.25, "vo_noise": 0.05,
        "vo_drive": 1.5, "vo_hp": 40, "vo_density": 0.9
    ]

    let paramHelp: [String: String] = [
        "vo_tune": "Tune in semitones around the step's note",
        "vo_formant1": "First formant frequency (Hz)",
        "vo_formant2": "Second formant frequency (Hz)",
        "vo_f2_level": "Second formant mix",
        "vo_pulses": "Pulses per burst",
        "vo_pulse_decay": "Amplitude decay across pulses",
        "vo_brightness": "Pulse shaping power",
        "vo_body_decay": "Overall amplitude decay",
        "vo_noise": "Breathy noise level",
        "vo_drive": "Output saturation drive",
        "vo_hp": "Highpass filter cutoff (Hz)",
        "vo_density": "Burst/silence ratio"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "vo_tune": -12...12, "vo_formant1": 200...5000, "vo_formant2": 150...8000,
        "vo_f2_level": 0...1, "vo_pulses": 1...16, "vo_pulse_decay": 0.1...1,
        "vo_brightness": 0...1, "vo_body_decay": 0.05...1, "vo_noise": 0...0.5,
        "vo_drive": 0.5...11, "vo_hp": 20...400, "vo_density": 0...1
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "vo_tune": .tune, "vo_formant1": .hz, "vo_formant2": .hz, "vo_f2_level": .percent,
        "vo_pulses": .count, "vo_pulse_decay": .percent, "vo_brightness": .percent,
        "vo_body_decay": .seconds, "vo_noise": .percent, "vo_drive": .multiplier, "vo_hp": .hz,
        "vo_density": .percent
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Seeded reference for the streamed port: formant k's noise draws from
    /// VoiceRng stream k (B5 ruling 3).
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["vo_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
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
        var noiseRng = [VoiceRng.stream(seed, 0), VoiceRng.stream(seed, 1)]

        let pitchPeriod = Int(sr / max(pitch, 20))
        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)

        var sig = [Float](repeating: 0, count: n)
        var sampleIdx = 0

        // Reusable scratch buffers (max pulse size bounded by pitchPeriod)
        let maxPulseSamples = max(1, pitchPeriod)
        var pulseBuf = [Float](repeating: 0, count: maxPulseSamples)
        var envSlice = [Float](repeating: 0, count: maxPulseSamples)
        var noiseBuf = [Float](repeating: 0, count: maxPulseSamples)
        let sharpness = brightness > 0.01 ? (1.0 + brightness * 3.0) : Float(0)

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

                    let idxBase = sampleIdx + pulseOffset
                    let count = min(pulseSamples, n - idxBase)
                    if count <= 0 { break }

                    // --- Vectorized pulse shape generation ---
                    // Build sin^2 pulse in pulseBuf[0..<count]
                    let piOverPs = Float.pi / Float(pulseSamples)
                    for s in 0..<count {
                        let phase = piOverPs * Float(s)
                        var v = sin(phase)
                        pulseBuf[s] = v * v  // sin^2
                    }

                    // Apply brightness sharpening (pow per sample, stays scalar)
                    if brightness > 0.01 {
                        for s in 0..<count {
                            pulseBuf[s] = pow(pulseBuf[s], sharpness)
                        }
                    }

                    // envSlice = bodyEnv[idxBase ..< idxBase+count]
                    envSlice.withUnsafeMutableBufferPointer { ep in
                        bodyEnv.withUnsafeBufferPointer { bp in
                            ep.baseAddress!.initialize(
                                from: bp.baseAddress!.advanced(by: idxBase),
                                count: count
                            )
                        }
                    }

                    // pulseBuf *= pulseAmp  (vDSP_vsmul)
                    pulseBuf.withUnsafeMutableBufferPointer { pb in
                        var amp = pulseAmp
                        vDSP_vsmul(pb.baseAddress!, 1, &amp, pb.baseAddress!, 1, vDSP_Length(count))
                    }

                    // pulseBuf *= envSlice  (vDSP_vmul: shaped pulse * body envelope)
                    pulseBuf.withUnsafeMutableBufferPointer { pb in
                        envSlice.withUnsafeBufferPointer { ep in
                            vDSP_vmul(pb.baseAddress!, 1, ep.baseAddress!, 1, pb.baseAddress!, 1, vDSP_Length(count))
                        }
                    }

                    // Noise: generate, then vsma into pulseBuf
                    // pulseBuf += noise * (noiseMix * pulseAmp * envSlice[i])
                    if noiseMix > 0.001 {
                        for s in 0..<count {
                            noiseBuf[s] = noiseRng[formantPass].bipolar()
                        }
                        // scale noise by noiseMix; then vmul by envSlice for per-sample envelope
                        noiseBuf.withUnsafeMutableBufferPointer { nb in
                            envSlice.withUnsafeBufferPointer { ep in
                                var scale = noiseMix * pulseAmp
                                // nb = nb * scale
                                vDSP_vsmul(nb.baseAddress!, 1, &scale, nb.baseAddress!, 1, vDSP_Length(count))
                                // nb = nb * envSlice
                                vDSP_vmul(nb.baseAddress!, 1, ep.baseAddress!, 1, nb.baseAddress!, 1, vDSP_Length(count))
                            }
                        }
                        // pulseBuf += noiseBuf  (vDSP_vadd)
                        pulseBuf.withUnsafeMutableBufferPointer { pb in
                            noiseBuf.withUnsafeBufferPointer { nb in
                                vDSP_vadd(pb.baseAddress!, 1, nb.baseAddress!, 1, pb.baseAddress!, 1, vDSP_Length(count))
                            }
                        }
                    }

                    // Accumulate into sig[idxBase ..< idxBase+count]  (vDSP_vadd)
                    sig.withUnsafeMutableBufferPointer { sp in
                        pulseBuf.withUnsafeBufferPointer { pb in
                            let dest = sp.baseAddress!.advanced(by: idxBase)
                            vDSP_vadd(dest, 1, pb.baseAddress!, 1, dest, 1, vDSP_Length(count))
                        }
                    }

                    pulseOffset += pulseSamples
                }
            }

            // Gap fill: sin continuation between bursts
            if silenceMix < 0.99 {
                let bps = min(Int(sr / formant1), max(1, pitchPeriod / max(numPulses, 1)))
                let burstLen = bps * numPulses
                let gapStart = sampleIdx + burstLen
                let gapEnd = min(sampleIdx + pitchPeriod, n)
                let gapCount = max(0, gapEnd - gapStart)
                if gapCount > 0 {
                    let fillLevel = (1 - silenceMix) * 0.3
                    // Compute sin samples into pulseBuf
                    for g in 0..<gapCount {
                        let t = Float(g) / sr
                        pulseBuf[g] = sin(2 * Float.pi * formant1 * t)
                    }
                    // envSlice = bodyEnv[gapStart ..< gapStart+gapCount]
                    envSlice.withUnsafeMutableBufferPointer { ep in
                        bodyEnv.withUnsafeBufferPointer { bp in
                            ep.baseAddress!.initialize(
                                from: bp.baseAddress!.advanced(by: gapStart),
                                count: gapCount
                            )
                        }
                    }
                    // pulseBuf *= fillLevel (vDSP_vsmul)
                    pulseBuf.withUnsafeMutableBufferPointer { pb in
                        var fl = fillLevel
                        vDSP_vsmul(pb.baseAddress!, 1, &fl, pb.baseAddress!, 1, vDSP_Length(gapCount))
                    }
                    // pulseBuf *= envSlice (vDSP_vmul)
                    pulseBuf.withUnsafeMutableBufferPointer { pb in
                        envSlice.withUnsafeBufferPointer { ep in
                            vDSP_vmul(pb.baseAddress!, 1, ep.baseAddress!, 1, pb.baseAddress!, 1, vDSP_Length(gapCount))
                        }
                    }
                    // sig[gapStart...] += pulseBuf (vDSP_vadd)
                    sig.withUnsafeMutableBufferPointer { sp in
                        pulseBuf.withUnsafeBufferPointer { pb in
                            let dest = sp.baseAddress!.advanced(by: gapStart)
                            vDSP_vadd(dest, 1, pb.baseAddress!, 1, dest, 1, vDSP_Length(gapCount))
                        }
                    }
                }
            }
            sampleIdx += max(pitchPeriod, 1)
        }

        // Output chain
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        // Scale output by 0.5 (vDSP_vsmul)
        sig.withUnsafeMutableBufferPointer { sp in
            var scale: Float = 0.5
            vDSP_vsmul(sp.baseAddress!, 1, &scale, sp.baseAddress!, 1, vDSP_Length(n))
        }

        return sig
    }
}
