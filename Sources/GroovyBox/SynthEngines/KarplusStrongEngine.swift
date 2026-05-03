import Foundation
import Accelerate

struct KarplusStrongEngine: SynthEngine {
    let name = "KarplusStrong"
    let subtitle = "Plucked string"
    let isTonal = true

    let defaultParams: [String: Double] = [
        "note_hz": 65.41, "pitch_bend": 1.8, "bend_time": 0.038,
        "ks_feedback": 0.985, "ks_brightness": 0.72, "ks_loop_drive": 0.15,
        "sub_level": 0.42, "sub_decay": 0.45, "body_decay": 0.30,
        "harmonics": 0.18, "drive": 1.9, "asym": 0.35, "lp_cutoff": 1400
    ]

    let paramHelp: [String: String] = [
        "note_hz": "Note pitch frequency (Hz)",
        "pitch_bend": "Pitch bend ratio on attack (1-4)",
        "bend_time": "Bend duration (s)",
        "ks_feedback": "KS loop feedback / sustain (0.95-1.01)",
        "ks_brightness": "KS lowpass filter brightness (0.3-1)",
        "ks_loop_drive": "In-loop saturation drive (0-1)",
        "sub_level": "Sub oscillator level (0-0.8)",
        "sub_decay": "Sub envelope decay (s)",
        "body_decay": "Body envelope decay (s)",
        "harmonics": "Odd harmonic level (0-0.5)",
        "drive": "Output saturation drive (0.5-6)",
        "asym": "Asymmetric distortion (0-0.8)",
        "lp_cutoff": "Lowpass filter cutoff (Hz)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "note_hz": 20...500, "pitch_bend": 1...4, "bend_time": 0.01...0.1,
        "ks_feedback": 0.95...1.01, "ks_brightness": 0.3...1, "ks_loop_drive": 0...1,
        "sub_level": 0...0.8, "sub_decay": 0.1...1, "body_decay": 0.1...0.8,
        "harmonics": 0...0.5, "drive": 0.5...6, "asym": 0...0.8, "lp_cutoff": 200...8000
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let noteHz = Float(max(params["note_hz"] ?? 65.41, 20))
        let pitchBend = Float(params["pitch_bend"] ?? 1.8)
        let bendTime = Float(max(params["bend_time"] ?? 0.038, 0.0001))
        let ksFeedback = Float(params["ks_feedback"] ?? 0.985)
        let ksBrightness = Float(params["ks_brightness"] ?? 0.72)
        let ksLoopDrive = Float(params["ks_loop_drive"] ?? 0.15)
        let subLevel = Float(params["sub_level"] ?? 0.42)
        let subDecay = Float(params["sub_decay"] ?? 0.45)
        let bodyDecay = Float(params["body_decay"] ?? 0.30)
        let harmonicsLevel = Float(params["harmonics"] ?? 0.18)
        let drive = Float(params["drive"] ?? 1.9)
        let asym = Float(params["asym"] ?? 0.35)
        let lpCutoff = Float(params["lp_cutoff"] ?? 1400)

        // Pitch bend frequency curve (vectorized)
        // freq[i] = clamp(noteHz + noteHz*2^(pitchBend/12) * exp(-i/(sr*bendTime)), 20, 800)
        var freq = [Float](repeating: 0, count: n)
        // Build time array: freq[i] = i / sr
        var tStart: Float = 0
        var tStep: Float = 1.0 / sr
        vDSP_vramp(&tStart, &tStep, &freq, 1, vDSP_Length(n))
        // exponent arg: -t / bendTime
        var negInvBendTime = -1.0 / bendTime
        vDSP_vsmul(freq, 1, &negInvBendTime, &freq, 1, vDSP_Length(n))
        // exp in-place via vvexpf
        var nInt = Int32(n)
        vvexpf(&freq, freq, &nInt)
        // scale by bendBase = noteHz * 2^(pitchBend/12)
        var bendBase = noteHz * pow(2.0, pitchBend / 12.0)
        vDSP_vsmul(freq, 1, &bendBase, &freq, 1, vDSP_Length(n))
        // add noteHz offset
        var noteHzScalar = noteHz
        vDSP_vsadd(freq, 1, &noteHzScalar, &freq, 1, vDSP_Length(n))
        // clamp to [20, 800]
        var lo: Float = 20, hi: Float = 800
        vDSP_vclip(freq, 1, &lo, &hi, &freq, 1, vDSP_Length(n))

        // Karplus-Strong body
        var ks = karplusStrong(frequency: noteHz, sampleCount: n, sampleRate: sampleRate,
                               feedback: ksFeedback, brightness: ksBrightness,
                               loopDrive: ksLoopDrive)
        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)
        // ks[i] *= bodyEnv[i]  (separate arrays -- no aliasing)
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
        // harm[i] *= harmonicsLevel * harmEnv[i]
        var harmScale = harmonicsLevel
        vDSP_vmul(harm, 1, harmEnv, 1, &harm, 1, vDSP_Length(n))
        vDSP_vsmul(harm, 1, &harmScale, &harm, 1, vDSP_Length(n))

        // Sub oscillator -- phase accumulation is sequential; scale envelope with vDSP after
        var subPhase: Float = 0
        var subEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &subEnv, count: n, decay: subDecay, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * 0.5 / sr
            sub[i] = sin(subPhase)
        }
        // sub[i] *= subLevel * subEnv[i]
        var subLevelScalar = subLevel
        vDSP_vmul(sub, 1, subEnv, 1, &sub, 1, vDSP_Length(n))
        vDSP_vsmul(sub, 1, &subLevelScalar, &sub, 1, vDSP_Length(n))

        // Mix: sig = ks + harm + sub  (vDSP_vadd for each pair)
        var sig = [Float](repeating: 0, count: n)
        vDSP_vadd(ks, 1, harm, 1, &sig, 1, vDSP_Length(n))
        vDSP_vadd(sig, 1, sub, 1, &sig, 1, vDSP_Length(n))

        // Process
        var lp = BiquadFilter.lowpass(cutoff: lpCutoff, sampleRate: sr)
        lp.processInPlace(&sig, count: n)
        var hp = BiquadFilter.highpass(cutoff: 22, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: asym)

        return sig
    }
}
