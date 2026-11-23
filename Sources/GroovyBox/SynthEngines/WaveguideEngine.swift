import Accelerate
import Foundation
import GroovyDSP

struct WaveguideEngine: SynthEngine {
    let name = "Waveguide"
    let subtitle = "Bidirectional delay"
    let isTonal = true
    /// Plays live through the GroovyDSP voice pool (see `StreamedEngines`).
    var streamKind: Int32 { Int32(GDSP_ENGINE_WAVEGUIDE) }

    let defaultParams: [String: Double] = [
        "wg_tune": 0, "wg_excite": 0, "wg_excite_time": 0.005,
        "wg_brightness": 0.7, "wg_damping": 0.98, "wg_scatter": 0.1,
        "wg_nonlin": 0, "wg_detune": 0, "wg_position": 0.5,
        "wg_body": 0.2, "wg_drive": 1.5, "wg_hp": 30, "wg_mix": 0.8
    ]

    let paramHelp: [String: String] = [
        "wg_tune": "Tune in semitones around the step's note",
        "wg_excite": "Exciter type (noise/impulse/filtered noise/sine)",
        "wg_excite_time": "Exciter duration",
        "wg_brightness": "Junction lowpass brightness",
        "wg_damping": "Loop feedback / sustain",
        "wg_scatter": "Junction A scattering",
        "wg_nonlin": "Feedback nonlinearity",
        "wg_detune": "Forward/backward length asymmetry",
        "wg_position": "Exciter injection point",
        "wg_body": "Body resonance mix",
        "wg_drive": "Output saturation drive",
        "wg_hp": "Highpass filter cutoff (Hz)",
        "wg_mix": "Wet/dry mix"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "wg_tune": -12...12, "wg_excite": 0...3, "wg_excite_time": 0.0005...0.1,
        "wg_brightness": 0.05...1, "wg_damping": 0.8...0.9999, "wg_scatter": 0...1,
        "wg_nonlin": 0...1, "wg_detune": 0...0.1, "wg_position": 0.01...0.99,
        "wg_body": 0...1, "wg_drive": 0.5...11, "wg_hp": 10...800, "wg_mix": 0...1
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "wg_tune": .tune, "wg_excite": .choice, "wg_excite_time": .seconds,
        "wg_brightness": .percent, "wg_damping": .percentFine, "wg_scatter": .percent,
        "wg_nonlin": .percent, "wg_detune": .percent, "wg_position": .percent, "wg_body": .percent,
        "wg_drive": .multiplier, "wg_hp": .hz, "wg_mix": .percent
    ]

    let discreteParams: [String: [String]] = [
        "wg_excite": ["Noise Burst", "Impulse", "Filtered Noise", "Sine Burst"]
    ]

    /// Seeded render. The noise burst and impulse tail draw from
    /// `VoiceRng.stream(seed, 0)`, the Filtered Noise exciter's pink noise
    /// from stream 1. It does not mirror the C++ voice's noise streams (the
    /// fidelity tests' tolerance absorbs the difference); it only makes
    /// the Swift reference reproducible from its seed.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["wg_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
        let exciteType = max(0, min(3, Int(params["wg_excite"] ?? 0)))
        let attack = Float(max(params["wg_excite_time"] ?? 0.005, 0.0001))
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
        // Tape degradation lowpass state (applied after nonlinearity)
        var tapeState: Float = 0

        // Generate exciter signal
        let exciterN = min(Int(sr * attack), n)
        let exciter = generateExciter(type: exciteType, length: exciterN, pitch: pitch, sampleRate: sr,
                                      seed: seed)

        // Inject exciter into forward line at position (scalar: modular index wraparound)
        let injectPoint = max(0, min(fwdLen - 1, Int(Float(fwdLen) * position)))
        for i in 0..<exciterN {
            let idx = (injectPoint + i) % fwdLen
            fwdLine[idx] += exciter[i]
        }

        // Process
        var sig = [Float](repeating: 0, count: n)

        // drySig: copy exciter slice into output-sized buffer via vDSP
        var drySig = [Float](repeating: 0, count: n)
        if exciterN > 0 {
            let copyCount = min(exciterN, n)
            vDSP_mmov(exciter, &drySig, vDSP_Length(copyCount), 1,
                      vDSP_Length(copyCount), vDSP_Length(copyCount))
        }

        // Delay line feedback loop — must stay scalar (sequential state)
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
            // Cubic curve: most of the knob range is subtle, only the top gets lossy
            let scatterAmount = scatter * scatter * scatter * 0.3  // max 30% loss per loop
            let kept = bwdOut * (1 - scatterAmount)
            var feedback = kept
            if nonlin > 0.001 {
                // Wet/dry blend: mostly clean, just a hint of shaped signal
                let shaped = tanh(feedback * 1.5)
                let wetAmount = nonlin * 0.30  // max 30% wet at full nonlin
                feedback = feedback * (1 - wetAmount) + shaped * wetAmount

                // Tape degradation: lowpass eats harmonics generated by nonlinearity
                // More nonlin = more filtering, like each pass through a worn tape loop
                let tapeCutoff = 1.0 - nonlin * 0.6  // nonlin=0: no filter, nonlin=1: heavy filter
                tapeState = tapeCutoff * feedback + (1 - tapeCutoff) * tapeState
                feedback = tapeState
            }
            // Limiter in the loop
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
            // sig[i] = sig[i] * (1 - bodyMix) + bodySig[i] * bodyMix
            // vDSP: sig = sig * (1-bodyMix) + bodySig * bodyMix
            var oneMinusBody = 1 - bodyMix
            var bodyMixScalar = bodyMix
            vDSP_vsmul(sig, 1, &oneMinusBody, &sig, 1, vDSP_Length(n))
            bodySig.withUnsafeBufferPointer { bodyPtr in
                var temp = [Float](repeating: 0, count: n)
                vDSP_vsmul(bodyPtr.baseAddress!, 1, &bodyMixScalar, &temp, 1, vDSP_Length(n))
                vDSP_vadd(sig, 1, temp, 1, &sig, 1, vDSP_Length(n))
            }
        }

        // Wet/dry mix: sig = sig * wetDry + drySig * (1 - wetDry)
        var wetScalar = wetDry
        var dryScalar = 1 - wetDry
        var wetSig = [Float](repeating: 0, count: n)
        var drySigScaled = [Float](repeating: 0, count: n)
        vDSP_vsmul(sig, 1, &wetScalar, &wetSig, 1, vDSP_Length(n))
        vDSP_vsmul(drySig, 1, &dryScalar, &drySigScaled, 1, vDSP_Length(n))
        vDSP_vadd(wetSig, 1, drySigScaled, 1, &sig, 1, vDSP_Length(n))

        // Output chain
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        // Match output level with other engines — vDSP scalar multiply
        var half: Float = 0.5
        vDSP_vsmul(sig, 1, &half, &sig, 1, vDSP_Length(n))

        return sig
    }

    private func generateExciter(type: Int, length: Int, pitch: Float, sampleRate: Float,
                                 seed: UInt32) -> [Float] {
        guard length > 0 else { return [] }
        var burstRng = VoiceRng.stream(seed, 0)
        var exciter = [Float](repeating: 0, count: length)

        // Linear ramp for envelope: env[i] = 1 - i/length
        // vDSP_vgen generates values from start to end inclusive over `length` elements
        var envStart: Float = 1.0
        var envEnd: Float = 0.0
        var envelope = [Float](repeating: 0, count: length)
        vDSP_vgen(&envStart, &envEnd, &envelope, 1, vDSP_Length(length))

        switch type {
        case 0:
            // Noise burst: noise * envelope
            for i in 0..<length {
                exciter[i] = burstRng.bipolar()
            }
            vDSP_vmul(exciter, 1, envelope, 1, &exciter, 1, vDSP_Length(length))

        case 1:
            // Impulse + noise tail filling the full exciter length.
            // The sharp spike gives a bright transient; the noise tail
            // injects enough broadband energy for the waveguide to
            // resonate at levels comparable to other exciter types.
            exciter[0] = 1.0
            if length > 1 {
                for i in 1..<length {
                    exciter[i] = burstRng.bipolar()
                }
                // Apply shared envelope to tail (indices 1..<length)
                exciter.withUnsafeMutableBufferPointer { excPtr in
                    envelope.withUnsafeBufferPointer { envPtr in
                        vDSP_vmul(excPtr.baseAddress! + 1, 1, envPtr.baseAddress! + 1, 1,
                                  excPtr.baseAddress! + 1, 1, vDSP_Length(length - 1))
                    }
                }
            }

        case 2:
            // Filtered noise (breathy): bandpass-filtered pink noise * envelope
            var noise = [Float](repeating: 0, count: length)
            var pinkRng = VoiceRng.stream(seed, 1)
            pinkNoise(into: &noise, count: length, rng: &pinkRng)
            var bp = BiquadFilter.bandpass(center: pitch, bandwidth: pitch * 1.5, sampleRate: sampleRate)
            noise = bp.process(noise)
            vDSP_vmul(noise, 1, envelope, 1, &exciter, 1, vDSP_Length(length))

        case 3:
            // Sine burst: sin(2π * pitch * t) * envelope
            // Build phase ramp: t[i] = 2π * pitch * i / sampleRate
            var phaseStep = 2 * Float.pi * pitch / sampleRate
            var phaseStart: Float = 0
            var phaseRamp = [Float](repeating: 0, count: length)
            // vDSP_vramp: phaseRamp[i] = phaseStart + i * phaseStep
            vDSP_vramp(&phaseStart, &phaseStep, &phaseRamp, 1, vDSP_Length(length))
            // Compute sin of each element
            var len = Int32(length)
            vvsinf(&exciter, phaseRamp, &len)
            // Apply envelope
            vDSP_vmul(exciter, 1, envelope, 1, &exciter, 1, vDSP_Length(length))

        default:
            break
        }

        return exciter
    }
}
