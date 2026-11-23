import Foundation
import GroovyDSP

struct PhaseDistEngine: SynthEngine {
    let name = "PhaseDist"
    let subtitle = "CZ-style phase dist"
    let isTonal = true
    var streamKind: Int32 { Int32(GDSP_ENGINE_PHASEDIST) }

    let defaultParams: [String: Double] = [
        "pd_tune": 0, "pd_wave1": 0, "pd_dist1": 0.5, "pd_dist_decay": 0.3,
        "pd_wave2": 3, "pd_dist2": 0.3, "pd_detune": 0.005, "pd_line2_level": 0.3,
        "pd_ring": 0, "pd_body_decay": 0.4, "pd_brightness": 0.7,
        "pd_drive": 1.5, "pd_hp": 30, "pd_res_freq": 2.0
    ]

    let paramHelp: [String: String] = [
        "pd_tune": "Tune in semitones around the step's note",
        "pd_wave1": "Line 1 distortion waveform",
        "pd_dist1": "Line 1 distortion amount",
        "pd_dist_decay": "Distortion envelope decay",
        "pd_wave2": "Line 2 distortion waveform",
        "pd_dist2": "Line 2 distortion amount",
        "pd_detune": "Line 2 detune",
        "pd_line2_level": "Line 2 mix level",
        "pd_ring": "Ring modulation amount",
        "pd_body_decay": "Amplitude decay",
        "pd_brightness": "Post lowpass brightness",
        "pd_drive": "Output saturation drive",
        "pd_hp": "Highpass filter cutoff (Hz)",
        "pd_res_freq": "Resonance multiplier for waveforms 5-7"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "pd_tune": -12...12, "pd_wave1": 0...9, "pd_dist1": 0...1, "pd_dist_decay": 0.01...2,
        "pd_wave2": 0...9, "pd_dist2": 0...1, "pd_detune": 0...0.05, "pd_line2_level": 0...1,
        "pd_ring": 0...1, "pd_body_decay": 0.05...2, "pd_brightness": 0...1,
        "pd_drive": 0.5...11, "pd_hp": 20...400, "pd_res_freq": 0.5...8
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "pd_tune": .tune, "pd_wave1": .choice, "pd_dist1": .percent, "pd_dist_decay": .seconds,
        "pd_wave2": .choice, "pd_dist2": .percent, "pd_detune": .percent,
        "pd_line2_level": .percent, "pd_ring": .percent, "pd_body_decay": .seconds,
        "pd_brightness": .percent, "pd_drive": .multiplier, "pd_hp": .hz,
        "pd_res_freq": .multiplier
    ]

    let discreteParams: [String: [String]] = [
        "pd_wave1": ["Sawtooth", "Square", "Pulse", "Double Sine", "Saw-Pulse",
                     "Resonance 1", "Resonance 2", "Resonance 3", "Fractal", "Staircase"],
        "pd_wave2": ["Sawtooth", "Square", "Pulse", "Double Sine", "Saw-Pulse",
                     "Resonance 1", "Resonance 2", "Resonance 3", "Fractal", "Staircase"]
    ]

    /// Deterministic: draws no randomness, so it ignores `seed`.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["pd_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
        let wave1 = max(0, min(9, Int(params["pd_wave1"] ?? 0)))
        let dist1 = Float(params["pd_dist1"] ?? 0.5)
        let distDecay = Float(max(params["pd_dist_decay"] ?? 0.3, 0.0001))
        let wave2 = max(0, min(9, Int(params["pd_wave2"] ?? 3)))
        let dist2 = Float(params["pd_dist2"] ?? 0.3)
        let detune = Float(params["pd_detune"] ?? 0.005)
        let line2Level = Float(params["pd_line2_level"] ?? 0.3)
        let ring = Float(params["pd_ring"] ?? 0)
        let bodyDecay = Float(max(params["pd_body_decay"] ?? 0.4, 0.0001))
        let brightness = Float(params["pd_brightness"] ?? 0.7)
        let drive = Float(params["pd_drive"] ?? 1.5)
        let hpFreq = Float(params["pd_hp"] ?? 30)
        let resFreq = Float(params["pd_res_freq"] ?? 2.0)

        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelopeScalar(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)
        var distEnv = [Float](repeating: 0, count: n)
        expDecayEnvelopeScalar(into: &distEnv, count: n, decay: distDecay, sampleRate: sampleRate)

        let freq1 = pitch
        let freq2 = pitch * (1 + detune)

        var sig = [Float](repeating: 0, count: n)
        var phase1: Float = 0
        var phase2: Float = 0

        // Attack ramp to prevent click from phase distortion onset
        let attackSamples = min(Int(sr * 0.003), n)  // 3ms ramp

        for i in 0..<n {
            let attackRamp: Float = i < attackSamples ? Float(i) / Float(attackSamples) : 1.0
            let d1 = dist1 * distEnv[i]
            let d2 = dist2 * distEnv[i]

            // Line 1
            let warped1 = distortPhase(phase1, waveform: wave1, distortion: d1, resFreq: resFreq)
            let out1 = cos(2 * Float.pi * warped1)

            // Line 2
            let warped2 = distortPhase(phase2, waveform: wave2, distortion: d2, resFreq: resFreq)
            let out2 = cos(2 * Float.pi * warped2)

            // Ring modulation: smooth crossfade, soft-clipped to prevent normalization washout
            let clean = out1 + out2 * line2Level
            // Ring product: out1 * out2 creates sum/difference frequencies
            let ringProduct = out1 * out2
            // Cross-mod: line2 warps line1's shape
            let crossMod = tanh(out1 * (1 + out2 * ring * 3))
            // Blend and soft-clip the dirty path to keep it bounded
            let dirty = tanh(ringProduct * 2 + crossMod * 0.5)
            sig[i] = (clean * (1 - ring) + dirty * ring) * bodyEnv[i] * attackRamp

            // Advance phases (0 to 1 range)
            phase1 += freq1 / sr
            phase1 -= Float(Int(phase1))
            phase2 += freq2 / sr
            phase2 -= Float(Int(phase2))
        }

        // Brightness: lowpass filter
        let lpCutoff = 200 + brightness * sr * 0.4
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        lp.processInPlace(&sig, count: n)

        // Output chain
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)
        for i in 0..<n { sig[i] *= 0.5 }

        return sig
    }

    /// Distort a linear phase (0-1) based on the selected waveform type
    private func distortPhase(_ phase: Float, waveform: Int, distortion: Float, resFreq: Float) -> Float {
        let d = distortion
        let p = phase

        switch waveform {
        case 0:
            // Sawtooth: compress first half, expand second
            if p < 0.5 {
                return p * (1 + d)
            } else {
                return (1 + d) * 0.5 + (p - 0.5) * (1 - d)
            }

        case 1:
            // Square: flatten at top and bottom
            let curved = p + d * 0.5 * sin(2 * Float.pi * p)
            return curved - Float(Int(curved))

        case 2:
            // Pulse: narrow spike
            let stretch = 1 + d * 7
            let stretched = p * stretch
            return stretched - Float(Int(stretched))

        case 3:
            // Double sine: two cycles in one period
            return p + d * 0.5 * sin(4 * Float.pi * p)

        case 4:
            // Saw-pulse hybrid
            if p < 0.5 {
                return p * (1 + d * 2)
            } else {
                let stretch = 1 + d * 5
                let sp = (p - 0.5) * stretch
                return 0.5 + sp - Float(Int(sp))
            }

        case 5:
            // Resonance 1: windowed cosine burst
            let window = sin(Float.pi * p)
            let resPhase = p * resFreq * (1 + d * 3)
            return resPhase * window

        case 6:
            // Resonance 2: narrower window
            let window = pow(sin(Float.pi * p), 2)
            let resPhase = p * resFreq * (1 + d * 4)
            return resPhase * window

        case 7:
            // Resonance 3: narrowest, extreme
            let window = pow(sin(Float.pi * p), 4)
            let resPhase = p * resFreq * (1 + d * 6)
            return resPhase * window

        case 8:
            // Fractal: phase folded back on itself
            var fp = p * (1 + d * 3)
            for _ in 0..<Int(d * 4) + 1 {
                fp = abs(fp * 2 - 1)
            }
            return fp

        case 9:
            // Staircase: phase quantized into steps
            let steps = max(2, Float(3 + Int(d * 30)))
            return (p * steps).rounded(.down) / steps

        default:
            return p
        }
    }
}
