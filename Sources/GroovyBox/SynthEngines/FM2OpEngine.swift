import Accelerate
import Foundation
import GroovyDSP

struct FM2OpEngine: SynthEngine {
    let name = "FM2Op"
    let subtitle = "2-op FM synth"
    let isTonal = true
    let group: String? = "FM"
    var streamKind: Int32 { Int32(GDSP_ENGINE_FM2) }

    let defaultParams: [String: Double] = [
        "fm_algo": 1, "fm_tune": 0, "fm_attack": 0.003, "fm_drive": 1.5, "fm_hp": 30,
        "op1_freq": 1.0, "op1_wave": 0, "op1_level": 1.0, "op1_decay": 0.3,
        "op2_freq": 2.0, "op2_wave": 0, "op2_level": 0.8, "op2_decay": 0.2, "op2_feedback": 0
    ]

    let paramHelp: [String: String] = [
        "fm_algo": "Algorithm number",
        "fm_tune": "Tune in semitones around the step's note",
        "fm_attack": "Attack ramp time",
        "fm_drive": "Output saturation drive",
        "fm_hp": "Highpass filter cutoff (Hz)",
        "op1_freq": "Op1 frequency ratio",
        "op1_wave": "Op1 waveform",
        "op1_level": "Op1 output level",
        "op1_decay": "Op1 amplitude decay",
        "op2_freq": "Op2 frequency ratio",
        "op2_wave": "Op2 waveform",
        "op2_level": "Op2 output / mod depth",
        "op2_decay": "Op2 amplitude decay",
        "op2_feedback": "Op2 self-feedback"
    ]

    let discreteParams: [String: [String]] = [
        "fm_algo": ["1: Serial", "2: Serial+FB", "3: Parallel", "4: Parallel+FB"],
        "op1_wave": ["Sine", "Half Sine", "Abs Sine", "Squared"],
        "op2_wave": ["Sine", "Half Sine", "Abs Sine", "Squared"]
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "fm_algo": 1...4, "fm_tune": -12...12, "fm_attack": 0.001...0.05, "fm_drive": 0.5...11, "fm_hp": 20...400,
        "op1_freq": 0.5...16, "op1_wave": 0...3, "op1_level": 0...1, "op1_decay": 0.01...2,
        "op2_freq": 0.5...16, "op2_wave": 0...3, "op2_level": 0...1, "op2_decay": 0.01...2, "op2_feedback": 0...1
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "fm_algo": .choice, "fm_tune": .tune, "fm_attack": .seconds, "fm_drive": .multiplier,
        "fm_hp": .hz, "op1_freq": .multiplier, "op1_wave": .choice, "op1_level": .percent,
        "op1_decay": .seconds, "op2_freq": .multiplier, "op2_wave": .choice, "op2_level": .percent,
        "op2_decay": .seconds, "op2_feedback": .percent
    ]

    /// Deterministic: draws no randomness, so it ignores `seed`.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let algo = max(1, min(4, Int(params["fm_algo"] ?? 1)))
        // note_hz is set by the bass track for per-step pitches
        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["fm_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
        let attack = Float(max(params["fm_attack"] ?? 0.003, 0.0001))
        let drive = Float(params["fm_drive"] ?? 1.5)
        let hpFreq = Float(params["fm_hp"] ?? 30)

        let op1Freq = Float(params["op1_freq"] ?? 1.0)
        let op1Wave = max(0, min(3, Int(params["op1_wave"] ?? 0)))
        let op1Level = Float(params["op1_level"] ?? 1.0)
        let op1Decay = Float(max(params["op1_decay"] ?? 0.3, 0.0001))

        let op2Freq = Float(params["op2_freq"] ?? 2.0)
        let op2Wave = max(0, min(3, Int(params["op2_wave"] ?? 0)))
        let op2Level = Float(params["op2_level"] ?? 0.8)
        let op2Decay = Float(max(params["op2_decay"] ?? 0.2, 0.0001))
        let op2Feedback = Float(params["op2_feedback"] ?? 0)

        var op1EnvDecay = [Float](repeating: 0, count: n)
        expDecayEnvelopeScalar(into: &op1EnvDecay, count: n, decay: op1Decay, sampleRate: sampleRate)
        var op2EnvDecay = [Float](repeating: 0, count: n)
        expDecayEnvelopeScalar(into: &op2EnvDecay, count: n, decay: op2Decay, sampleRate: sampleRate)

        // Scalar attack ramp (B4 ruling 3): the C++ AttackRamp matches it bit for bit.
        var attackEnvArray = [Float](repeating: 0, count: n)
        attackRampScalar(into: &attackEnvArray, count: n, attack: attack, sampleRate: sr)

        // env1 = attackEnvArray * op1EnvDecay  (vDSP_vmul)
        var env1Array = [Float](repeating: 0, count: n)
        op1EnvDecay.withUnsafeBufferPointer { p1 in
            attackEnvArray.withUnsafeBufferPointer { pa in
                vDSP_vmul(pa.baseAddress!, 1, p1.baseAddress!, 1, &env1Array, 1, vDSP_Length(n))
            }
        }

        // env2 = attackEnvArray * op2EnvDecay  (vDSP_vmul)
        var env2Array = [Float](repeating: 0, count: n)
        op2EnvDecay.withUnsafeBufferPointer { p2 in
            attackEnvArray.withUnsafeBufferPointer { pa in
                vDSP_vmul(pa.baseAddress!, 1, p2.baseAddress!, 1, &env2Array, 1, vDSP_Length(n))
            }
        }

        let freq1 = pitch * op1Freq
        let freq2 = pitch * op2Freq
        let twoPi = Float.pi * 2

        var sig = [Float](repeating: 0, count: n)
        var op2Phase: Float = 0
        var op1Phase: Float = 0
        var op2Prev: Float = 0

        for i in 0..<n {
            let env1 = env1Array[i]
            let env2 = env2Array[i]

            // Op2 with optional self-feedback
            let fb: Float = (algo == 2 || algo == 4) ? op2Prev * op2Feedback * twoPi : 0
            let op2Out = fmWaveform(op2Phase + fb, op2Wave) * env2
            op2Prev = op2Out

            // Routing
            switch algo {
            case 1, 2:
                // Serial: Op2 modulates Op1
                let mod = op2Out * op2Level * twoPi
                sig[i] = fmWaveform(op1Phase + mod, op1Wave) * env1 * op1Level
            case 3, 4:
                // Parallel: both are carriers
                let out1 = fmWaveform(op1Phase, op1Wave) * env1 * op1Level
                let out2 = op2Out * op2Level
                sig[i] = out1 + out2
            default:
                sig[i] = fmWaveform(op1Phase, op1Wave) * env1 * op1Level
            }

            op1Phase += twoPi * freq1 / sr
            op2Phase += twoPi * freq2 / sr
        }

        // Output chain
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        // Bring output level in line with other engines (vDSP_vsmul)
        var scale: Float = 0.45
        sig.withUnsafeMutableBufferPointer { buf in
            vDSP_vsmul(buf.baseAddress!, 1, &scale, buf.baseAddress!, 1, vDSP_Length(n))
        }

        return sig
    }

    /// TX81Z waveform subset: sine, half sine, abs sine, squared sine
    private func fmWaveform(_ phase: Float, _ wave: Int) -> Float {
        let s = sin(phase)
        switch wave {
        case 1: return max(0, s)
        case 2: return abs(s)
        case 3: return s * s
        default: return s
        }
    }
}
