import Foundation
import Accelerate
import GroovyDSP

struct KarplusStrongEngine: SynthEngine {
    let name = "KarplusStrong"
    let subtitle = "Plucked string"
    let isTonal = true
    var streamKind: Int32 { Int32(GDSP_ENGINE_KARPLUS) }

    let defaultParams: [String: Double] = [
        "ks_tune": 0, "ks_bend": 13, "bend_time": 0.038,
        "ks_ring": 4.0, "ks_brightness": 0.72, "ks_loop_drive": 0.15,
        "sub_level": 0.42, "sub_decay": 0.45, "sub_octave": 0, "body_decay": 0.30,
        "harmonics": 0.18, "drive": 1.9, "asym": 0.35, "lp_cutoff": 1400
    ]

    let paramHelp: [String: String] = [
        "ks_tune": "Tune in semitones around the step's note",
        "ks_bend": "Pitch drop at the attack, semitones above the note",
        "bend_time": "Bend duration",
        "ks_ring": "How long the string rings, 60 dB decay time",
        "ks_brightness": "KS lowpass filter brightness",
        "ks_loop_drive": "In-loop saturation drive",
        "sub_level": "Sub oscillator level",
        "sub_decay": "Sub envelope decay",
        "sub_octave": "Sub oscillator an octave down or at the note",
        "body_decay": "Body envelope decay",
        "harmonics": "2nd and 3rd harmonic level",
        "drive": "Output saturation drive",
        "asym": "Asymmetric distortion",
        "lp_cutoff": "Lowpass filter cutoff (Hz)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "ks_tune": -12...12, "ks_bend": 0...24, "bend_time": 0.01...0.1,
        "ks_ring": 0.05...8, "ks_brightness": 0.3...1, "ks_loop_drive": 0...1,
        "sub_level": 0...0.8, "sub_decay": 0.1...1, "sub_octave": 0...1, "body_decay": 0.1...0.8,
        "harmonics": 0...0.5, "drive": 0.5...6, "asym": 0...0.8, "lp_cutoff": 200...8000
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "ks_tune": .tune, "ks_bend": .semitones, "bend_time": .seconds, "ks_ring": .seconds,
        "ks_brightness": .percent, "ks_loop_drive": .percent, "sub_level": .percent,
        "sub_decay": .seconds, "sub_octave": .choice, "body_decay": .seconds,
        "harmonics": .percent, "drive": .multiplier, "asym": .percent, "lp_cutoff": .hz
    ]

    var discreteParams: [String: [String]] { ["sub_octave": ["-1 OCT", "NOTE"]] }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    /// Additive partial base levels, k = 1...4 (C++ kPartialLevel).
    private static let partialLevel: [Float] = [1, 0.35, 0.18, 0.08]

    /// p(t), C++ KarplusVoice::bentPitch verbatim.
    static func bentPitch(note: Float, bend: Float, bendTime: Float, t: Float) -> Float {
        let p = note * pow(Float(2), (bend / 12) * exp(-t / max(bendTime, 0.0001)))
        return min(max(p, 20), 4000)
    }

    /// C++ KarplusVoice::targetLength verbatim.
    static func targetLength(sr: Float, pitch: Float) -> Float {
        let len = sr / max(pitch, 10)
        return max(2, min(len, Float(lineCap - 4)))
    }

    static let lineCap = 4096

    /// The seeded reference: a sample-by-sample port of the C++ KarplusVoice
    /// (ruling R6), in Float with the same expression order.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        // The step's note (injected note_hz, else C2) shifted by Tune, then
        // floored at 20 Hz: C++ fmax(c[KS_TUNE], 20) on gdsp::tunedHz.
        let note = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["ks_tune"] ?? 0)
        let noteHz = max(note * pow(Float(2), tune / 12), 20)
        let bend = Float(params["ks_bend"] ?? 13)
        let bendTime = Float(params["bend_time"] ?? 0.038)
        let ring = Float(params["ks_ring"] ?? 4.0)
        let b = Float(params["ks_brightness"] ?? 0.72)
        let ld = Float(params["ks_loop_drive"] ?? 0.15)
        let subLevel = Float(params["sub_level"] ?? 0.42)
        let subDecay = Float(params["sub_decay"] ?? 0.45)
        let subOctave = min(max(Int(params["sub_octave"] ?? 0), 0), 1)
        let bodyDecay = Float(params["body_decay"] ?? 0.30)
        let harmonicsLevel = Float(params["harmonics"] ?? 0.18)
        let drive = Float(params["drive"] ?? 1.9)
        let asym = Float(params["asym"] ?? 0.35)
        let lpCutoff = Float(params["lp_cutoff"] ?? 1400)

        // p(t) per sample, shared by the string, the additive voice, the
        // harmonics and the sub.
        let step = 1.0 / sr
        var freq = [Float](repeating: 0, count: n)
        for i in 0..<n {
            freq[i] = Self.bentPitch(note: noteHz, bend: bend, bendTime: bendTime, t: Float(i) * step)
        }

        // String loop or additive voice, chosen from the trigger note.
        var rng = VoiceRng.stream(seed, 0)
        var ks = [Float](repeating: 0, count: n)
        if noteHz < 80 {
            let noise = pinkNoise(sampleCount: n, rng: &rng)
            var addPhase: Double = 0
            for i in 0..<n {
                let t = Float(i) * step
                let ph = Float(addPhase)
                var x: Float = 0
                for k in 1...4 {
                    let kf = Float(k)
                    x += sin(kf * ph) * Self.partialLevel[k - 1] * pow(b, kf - 1)
                        * exp(-(t * 6.91) / (ring / kf.squareRoot()))
                }
                if ld > 0 {
                    let bias = 0.25 * ld
                    x = tanh((x + bias) * (1 + 4 * ld)) - tanh(bias)
                }
                addPhase += 2.0 * Double(Float.pi) * Double(freq[i]) / Double(sr)
                ks[i] = x + noise[i] * 0.04
            }
        } else {
            let mask = Self.lineCap - 1
            var line = [Float](repeating: 0, count: Self.lineCap)
            var length = Self.targetLength(sr: sr, pitch: freq.first ?? noteHz)
            let delay = Int(length)
            let maxRender = min(n, Int(sr * Const.karplusMaxRenderRatio))
            let burstLen = min(delay, maxRender, Const.karplusBurstMaxLen)
            for k in 0..<burstLen {
                line[(k - delay) & mask] = rng.bipolar()
                    * exp(-Float(k) / Float(burstLen) * Const.karplusBurstDecayRate)
            }
            var loopLp = BiquadFilter.lowpass(cutoff: b * sr * Const.karplusBrightnessCutoff,
                                              sampleRate: sr, q: 0.5)
            var prev: Float = 0
            var tailStart: Float = 0
            for i in 0..<maxRender {
                let p = freq[i]
                let d = Self.targetLength(sr: sr, pitch: p) - length
                length += d > 0.5 ? 0.5 : (d < -0.5 ? -0.5 : d)
                let tr = Float(i) - length
                let i0 = Int(tr.rounded(.down))
                let frac = tr - Float(i0)
                let s0 = line[i0 & mask]
                let s1 = line[(i0 + 1) & mask]
                let current = s0 + (s1 - s0) * frac
                let averaged = b * current + (1 - b) * prev
                prev = averaged
                // Ring: 60 dB after `ring` seconds at the current pitch (R7).
                let g = pow(Float(10), -3 / (ring * p))
                var fed = loopLp.processSample(averaged) * g
                if ld > 0 {
                    // Slope-bounded in-loop drive (C++ verbatim): no added
                    // loop gain, no DC.
                    let gd = 1 + 4 * ld
                    let bias = 0.25 * ld
                    fed = (tanh(fed * gd + bias) - tanh(bias)) / gd
                }
                line[i & mask] = fed
                ks[i] = current
                if i == maxRender - 1 { tailStart = current }
            }
            let tailLen = n - maxRender
            for k in 0..<max(tailLen, 0) {
                ks[maxRender + k] = tailStart * exp(-Float(k) / Float(tailLen) * 5)
            }
        }
        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)
        vDSP_vmul(ks, 1, bodyEnv, 1, &ks, 1, vDSP_Length(n))

        // Harmonics -- phase accumulation is sequential; scale envelope with vDSP after
        var harmEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &harmEnv, count: n, decay: bodyDecay * 0.65, sampleRate: sampleRate)
        var phase: Float = 0
        var harm = [Float](repeating: 0, count: n)
        for i in 0..<n {
            phase += 2 * Float.pi * freq[i] / sr
            harm[i] = sin(2 * phase) * 0.5 + sin(3 * phase) * 0.25
        }
        var harmScale = harmonicsLevel
        vDSP_vmul(harm, 1, harmEnv, 1, &harm, 1, vDSP_Length(n))
        vDSP_vsmul(harm, 1, &harmScale, &harm, 1, vDSP_Length(n))

        // Sub oscillator: an octave down (sub_octave 0) or at the note (1).
        let subMul: Float = subOctave == 0 ? 0.5 : 1
        var subPhase: Float = 0
        var subEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &subEnv, count: n, decay: subDecay, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * subMul / sr
            sub[i] = sin(subPhase)
        }
        var subLevelScalar = subLevel
        vDSP_vmul(sub, 1, subEnv, 1, &sub, 1, vDSP_Length(n))
        vDSP_vsmul(sub, 1, &subLevelScalar, &sub, 1, vDSP_Length(n))

        // Mix: sig = ks + harm + sub
        var sig = [Float](repeating: 0, count: n)
        vDSP_vadd(ks, 1, harm, 1, &sig, 1, vDSP_Length(n))
        vDSP_vadd(sig, 1, sub, 1, &sig, 1, vDSP_Length(n))

        // Process
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        lp.processInPlace(&sig, count: n)
        highpassDouble(&sig, count: n, cutoff: 22, sampleRate: sr)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: asym)

        return sig
    }
}
