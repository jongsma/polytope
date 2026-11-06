import Foundation
import Accelerate
import GroovyDSP

struct PulsarEngine: SynthEngine {
    let name = "Pulsar"
    let subtitle = "Periodic burst"
    let isTonal = true
    var streamKind: Int32 { Int32(GDSP_ENGINE_PULSAR) }

    let defaultParams: [String: Double] = [
        "pu_tune": 0, "pu_duty": 0.4, "pu_shape": 0,
        "pu_formant": 1000, "pu_formant_mix": 0.5,
        "pu_masking": 0, "pu_mask_rate": 3,
        "pu_body_decay": 0.3, "pu_brightness": 0.6,
        "pu_noise": 0.03, "pu_drive": 1.5, "pu_hp": 30, "pu_width": 1.0
    ]

    let paramHelp: [String: String] = [
        "pu_tune": "Tune in semitones around the step's note",
        "pu_duty": "Duty cycle",
        "pu_shape": "Pulsaret window shape",
        "pu_formant": "Internal oscillator frequency (Hz)",
        "pu_formant_mix": "Pitch-locked vs formant blend",
        "pu_masking": "Duty cycle LFO modulation depth",
        "pu_mask_rate": "Masking LFO rate (Hz)",
        "pu_body_decay": "Overall amplitude decay",
        "pu_brightness": "Post-filter brightness",
        "pu_noise": "Noise in pulsaret",
        "pu_drive": "Output saturation drive",
        "pu_hp": "Highpass filter cutoff (Hz)",
        "pu_width": "Pulsaret window width multiplier"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "pu_tune": -12...12, "pu_duty": 0.05...1, "pu_shape": 0...3,
        "pu_formant": 200...8000, "pu_formant_mix": 0...1,
        "pu_masking": 0...1, "pu_mask_rate": 0.5...20,
        "pu_body_decay": 0.05...1, "pu_brightness": 0...1,
        "pu_noise": 0...0.5, "pu_drive": 0.5...11, "pu_hp": 20...400, "pu_width": 0.5...2
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "pu_tune": .tune, "pu_duty": .percent, "pu_shape": .choice, "pu_formant": .hz,
        "pu_formant_mix": .percent, "pu_masking": .percent, "pu_mask_rate": .hz,
        "pu_body_decay": .seconds, "pu_brightness": .percent, "pu_noise": .percent,
        "pu_drive": .multiplier, "pu_hp": .hz, "pu_width": .multiplier
    ]

    let discreteParams: [String: [String]] = [
        "pu_shape": ["Windowed Sine", "Gaussian", "Triangle", "Square"]
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Seeded reference for the streamed port: the pulsaret noise draws from
    /// VoiceRng stream 0 (B5 ruling 3).
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["pu_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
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
        var noiseRng = VoiceRng.stream(seed, 0)

        let pitchPeriod = max(2, Int(sr / max(pitch, 20)))
        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)

        var sig = [Float](repeating: 0, count: n)

        // Pre-allocate temp buffers sized to the maximum pulsaret length
        let maxPulsaretLen = pitchPeriod
        var windowBuf = [Float](repeating: 0, count: maxPulsaretLen)
        var oscBuf    = [Float](repeating: 0, count: maxPulsaretLen)
        var mixBuf    = [Float](repeating: 0, count: maxPulsaretLen)

        var sampleIdx = 0

        while sampleIdx < n {
            // Masking: modulate duty cycle with an LFO
            let t = Float(sampleIdx) / sr
            let maskMod = masking > 0.001 ? (1 - masking * 0.5 * (1 + sin(2 * Float.pi * maskRate * t))) : 1.0
            let effectiveDuty = max(0.02, min(1.0, duty * maskMod))

            // Pulsaret length
            let pulsaretLen = max(1, Int(Float(pitchPeriod) * effectiveDuty * width))
            let actualLen = min(pulsaretLen, pitchPeriod, n - sampleIdx)
            let lenF = Float(actualLen)

            // Internal oscillator frequency: blend between pitch-locked and formant
            let oscFreq = pitch * (1 - formantMix) + formant * formantMix

            // --- Vectorized pulsaret rendering ---

            // 1. Build window buffer
            switch shape {
            case 1:  // Gaussian
                for s in 0..<actualLen {
                    let phase = Float(s) / lenF
                    let x = (phase - 0.5) * 2  // -1 to 1
                    windowBuf[s] = exp(-x * x * 4)
                }
            case 2:  // Triangle
                for s in 0..<actualLen {
                    let phase = Float(s) / lenF
                    windowBuf[s] = phase < 0.5 ? phase * 2 : (1 - phase) * 2
                }
            case 3:  // Square
                // vDSP_vfill: fill entire slice with 1.0
                var one: Float = 1.0
                vDSP_vfill(&one, &windowBuf, 1, vDSP_Length(actualLen))
            default:  // Windowed sine (Hann window)
                // Use vvsinf for batch sin on phase array
                // phase[s] = pi * s / lenF
                let piOverLen = Float.pi / lenF
                for s in 0..<actualLen {
                    oscBuf[s] = Float(s) * piOverLen  // reuse oscBuf as scratch
                }
                // vvsinf: sin of each element
                var count = Int32(actualLen)
                oscBuf.withUnsafeMutableBufferPointer { oscPtr in
                    windowBuf.withUnsafeMutableBufferPointer { winPtr in
                        vvsinf(winPtr.baseAddress!, oscPtr.baseAddress!, &count)
                    }
                }
            }

            // 2. Build oscillator buffer: sin(2*pi*oscFreq*s/sr)
            let twopiFreqOverSr = 2 * Float.pi * oscFreq / sr
            for s in 0..<actualLen {
                oscBuf[s] = Float(s) * twopiFreqOverSr
            }
            var count = Int32(actualLen)
            oscBuf.withUnsafeMutableBufferPointer { ptr in
                vvsinf(ptr.baseAddress!, ptr.baseAddress!, &count)
            }

            // 3. Multiply oscillator by window: mixBuf = oscBuf * windowBuf
            oscBuf.withUnsafeMutableBufferPointer { oscPtr in
                windowBuf.withUnsafeMutableBufferPointer { winPtr in
                    mixBuf.withUnsafeMutableBufferPointer { mixPtr in
                        vDSP_vmul(oscPtr.baseAddress!, 1,
                                  winPtr.baseAddress!, 1,
                                  mixPtr.baseAddress!, 1,
                                  vDSP_Length(actualLen))
                    }
                }
            }

            // 4. Add noise: noise contribution is random * noiseMix * window
            if noiseMix > 0.001 {
                for s in 0..<actualLen {
                    mixBuf[s] += noiseRng.bipolar() * noiseMix * windowBuf[s]
                }
            }

            // 5. Multiply by bodyEnv slice using vDSP_vmul, then accumulate into sig
            let envSlice = bodyEnv[sampleIdx..<(sampleIdx + actualLen)]
            var envArray = Array(envSlice)  // contiguous copy for vDSP
            envArray.withUnsafeMutableBufferPointer { envPtr in
                mixBuf.withUnsafeMutableBufferPointer { mixPtr in
                    // Multiply mixBuf by env in place (result back into mixBuf)
                    vDSP_vmul(mixPtr.baseAddress!, 1,
                              envPtr.baseAddress!, 1,
                              mixPtr.baseAddress!, 1,
                              vDSP_Length(actualLen))
                }
            }

            // 6. Accumulate into sig: sig[sampleIdx...] += mixBuf[0..<actualLen]
            sig.withUnsafeMutableBufferPointer { sigPtr in
                mixBuf.withUnsafeMutableBufferPointer { mixPtr in
                    vDSP_vadd(sigPtr.baseAddress!.advanced(by: sampleIdx), 1,
                              mixPtr.baseAddress!, 1,
                              sigPtr.baseAddress!.advanced(by: sampleIdx), 1,
                              vDSP_Length(actualLen))
                }
            }

            sampleIdx += pitchPeriod
        }

        // Brightness: lowpass filter
        let lpCutoff = 500 + brightness * sr * 0.4
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        lp.processInPlace(&sig, count: n)

        // Output chain
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        // Scale by 0.5 using vDSP_vsmul
        var scale: Float = 0.5
        sig.withUnsafeMutableBufferPointer { ptr in
            vDSP_vsmul(ptr.baseAddress!, 1, &scale, ptr.baseAddress!, 1, vDSP_Length(n))
        }

        return sig
    }
}
