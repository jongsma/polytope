import Accelerate
import Foundation

struct FM4OpEngine: SynthEngine {
    let name = "FM4Op"
    let subtitle = "4-op FM synth"
    let isTonal = true
    let group: String? = "FM"

    let defaultParams: [String: Double] = [
        "fm_algo": 1, "fm_pitch": 110, "fm_drive": 2.0, "fm_hp": 30,
        "op1_freq": 1.0, "op1_wave": 0, "op1_level": 1.0,
        "op1_attack": 0.002, "op1_decay": 0.5, "op1_feedback": 0,
        "op2_freq": 1.0, "op2_wave": 0, "op2_level": 0.85,
        "op2_attack": 0.001, "op2_decay": 0.18, "op2_feedback": 0,
        "op3_freq": 3.0, "op3_wave": 0, "op3_level": 0.6,
        "op3_attack": 0.001, "op3_decay": 0.08, "op3_feedback": 0,
        "op4_freq": 7.0, "op4_wave": 0, "op4_level": 0.4,
        "op4_attack": 0.001, "op4_decay": 0.04, "op4_feedback": 0.5
    ]

    let paramHelp: [String: String] = [
        "fm_algo": "Algorithm routing (1-8)",
        "fm_pitch": "Base pitch (Hz, overridden by note_hz)",
        "fm_drive": "Output saturation drive",
        "fm_hp": "Highpass filter cutoff (Hz)",
        "op1_freq": "Op1 frequency ratio (0.5-16)",
        "op1_wave": "Op1 waveform (0-7)",
        "op1_level": "Op1 output / carrier level (0-1)",
        "op1_attack": "Op1 attack ramp (s)",
        "op1_decay": "Op1 amplitude decay (s)",
        "op1_feedback": "Op1 self-feedback (0-1)",
        "op2_freq": "Op2 frequency ratio (0.5-16)",
        "op2_wave": "Op2 waveform (0-7)",
        "op2_level": "Op2 output / mod depth (0-1)",
        "op2_attack": "Op2 attack ramp (s)",
        "op2_decay": "Op2 amplitude decay (s)",
        "op2_feedback": "Op2 self-feedback (0-1)",
        "op3_freq": "Op3 frequency ratio (0.5-16)",
        "op3_wave": "Op3 waveform (0-7)",
        "op3_level": "Op3 output / mod depth (0-1)",
        "op3_attack": "Op3 attack ramp (s)",
        "op3_decay": "Op3 amplitude decay (s)",
        "op3_feedback": "Op3 self-feedback (0-1)",
        "op4_freq": "Op4 frequency ratio (0.5-16)",
        "op4_wave": "Op4 waveform (0-7)",
        "op4_level": "Op4 output / mod depth (0-1)",
        "op4_attack": "Op4 attack ramp (s)",
        "op4_decay": "Op4 amplitude decay (s)",
        "op4_feedback": "Op4 self-feedback (0-1)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "fm_algo": 1...8, "fm_pitch": 40...2000, "fm_drive": 0.5...11, "fm_hp": 20...400,
        "op1_freq": 0.5...16, "op1_wave": 0...7, "op1_level": 0...1,
        "op1_attack": 0.001...0.5, "op1_decay": 0.01...2, "op1_feedback": 0...1,
        "op2_freq": 0.5...16, "op2_wave": 0...7, "op2_level": 0...1,
        "op2_attack": 0.001...0.5, "op2_decay": 0.01...2, "op2_feedback": 0...1,
        "op3_freq": 0.5...16, "op3_wave": 0...7, "op3_level": 0...1,
        "op3_attack": 0.001...0.5, "op3_decay": 0.01...2, "op3_feedback": 0...1,
        "op4_freq": 0.5...16, "op4_wave": 0...7, "op4_level": 0...1,
        "op4_attack": 0.001...0.5, "op4_decay": 0.01...2, "op4_feedback": 0...1
    ]

    let discreteParams: [String: [String]] = [
        "fm_algo": [
            "1: 4->3->2->1",
            "2: (4,3)->2->1",
            "3: 4->3->1, 2->1",
            "4: 4->3, 2->1",
            "5: 4->1, 3->1, 2->1",
            "6: 4->3, +1+2+3",
            "7: 3->2, +1+2+4",
            "8: 1+2+3+4"
        ],
        "op1_wave": Self.waveformLabels,
        "op2_wave": Self.waveformLabels,
        "op3_wave": Self.waveformLabels,
        "op4_wave": Self.waveformLabels
    ]

    private static let waveformLabels: [String] = [
        "Sine", "Half Sine", "Abs Sine", "Squared",
        "Quarter Sine", "Alt Sine", "Half Sine Sq", "Abs Sine Sq"
    ]

    // MARK: - Algorithm routing tables
    //
    // algoEdges[algo - 1] = list of (src, tgt) op-index pairs (1-based).
    // Empty list = pure additive (algo 8).
    // Invariant: every edge has src > tgt so topological iteration 4->1 is correct.
    static let algoEdges: [[(src: Int, tgt: Int)]] = [
        [(4, 3), (3, 2), (2, 1)],   // 1: linear chain
        [(4, 2), (3, 2), (2, 1)],   // 2: stacked mods
        [(4, 3), (3, 1), (2, 1)],   // 3: dual mod path
        [(4, 3), (2, 1)],           // 4: two pairs
        [(4, 1), (3, 1), (2, 1)],   // 5: triple mod, one carrier
        [(4, 3)],                   // 6: one mod, three carriers
        [(3, 2)],                   // 7: mid mod
        []                          // 8: full additive
    ]

    // algoCarriers[algo - 1] = list of op indices whose output sums into the mix.
    static let algoCarriers: [[Int]] = [
        [1],          // 1
        [1],          // 2
        [1],          // 3
        [1, 3],       // 4
        [1],          // 5
        [1, 2, 3],    // 6
        [1, 2, 4],    // 7
        [1, 2, 3, 4]  // 8
    ]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount
        let twoPi = Float.pi * 2

        // Shared params
        let algo = max(1, min(8, Int(params["fm_algo"] ?? 1)))
        let pitch = Float(params["note_hz"] ?? params["fm_pitch"] ?? 110)
        let drive = Float(params["fm_drive"] ?? 2.0)
        let hpFreq = Float(params["fm_hp"] ?? 30)

        // Per-op params, indexed 0..3 (op1..op4)
        var opFreq = [Float](repeating: 1, count: 4)
        var opWave = [Int](repeating: 0, count: 4)
        var opLevel = [Float](repeating: 1, count: 4)
        var opAttack = [Float](repeating: 0.002, count: 4)
        var opDecay = [Float](repeating: 0.3, count: 4)
        var opFb = [Float](repeating: 0, count: 4)

        for k in 0..<4 {
            let op = k + 1
            opFreq[k] = Float(params["op\(op)_freq"] ?? 1.0)
            opWave[k] = max(0, min(7, Int(params["op\(op)_wave"] ?? 0)))
            opLevel[k] = Float(params["op\(op)_level"] ?? 1.0)
            opAttack[k] = Float(max(params["op\(op)_attack"] ?? 0.002, 0.0001))
            opDecay[k] = Float(max(params["op\(op)_decay"] ?? 0.3, 0.0001))
            opFb[k] = Float(params["op\(op)_feedback"] ?? 0)
        }

        // Per-op envelopes (attack ramp * exp decay), built once before the sample loop
        let env: [[Float]] = (0..<4).map { k in
            buildEnv(attack: opAttack[k], decay: opDecay[k],
                     n: n, sr: sr, sampleRate: sampleRate)
        }

        // Per-op phase increments per sample
        let dPhase: [Float] = (0..<4).map { k in twoPi * pitch * opFreq[k] / sr }

        // State
        var phase = [Float](repeating: 0, count: 4)
        var out = [Float](repeating: 0, count: 4)
        var prev = [Float](repeating: 0, count: 4)
        var sig = [Float](repeating: 0, count: n)

        let edges = Self.algoEdges[algo - 1]
        let carriers = Self.algoCarriers[algo - 1]

        for i in 0..<n {
            out[0] = 0; out[1] = 0; out[2] = 0; out[3] = 0

            // Compute ops in topological order 4 -> 3 -> 2 -> 1
            for opIdx in stride(from: 4, through: 1, by: -1) {
                var phaseIn = phase[opIdx - 1]

                // Self-feedback: previous-sample output feeds back into phase
                phaseIn += prev[opIdx - 1] * opFb[opIdx - 1] * twoPi

                // Incoming modulation from any edges that target this op
                for e in edges where e.tgt == opIdx {
                    phaseIn += out[e.src - 1] * opLevel[e.src - 1] * twoPi
                }

                let s = fmWaveform(phaseIn, opWave[opIdx - 1])
                out[opIdx - 1] = s * env[opIdx - 1][i]
            }

            prev[0] = out[0]; prev[1] = out[1]; prev[2] = out[2]; prev[3] = out[3]

            // Sum carriers
            var sample: Float = 0
            for c in carriers { sample += out[c - 1] * opLevel[c - 1] }
            sig[i] = sample

            // Advance phases
            for k in 0..<4 { phase[k] += dPhase[k] }
        }

        // Output stage (CLAUDE.md invariant: normalise before saturation)
        var hp = BiquadFilter.highpass(cutoff: hpFreq, sampleRate: sr)
        hp.processInPlace(&sig, count: n)
        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        var scale: Float = 0.45
        sig.withUnsafeMutableBufferPointer { buf in
            vDSP_vsmul(buf.baseAddress!, 1, &scale, buf.baseAddress!, 1, vDSP_Length(n))
        }

        return sig
    }

    /// 8 sine-derived waveforms (TX81Z-inspired). Indices 0..3 match FM2Op
    /// (Sine / Half Sine / Abs Sine / Squared) so a hypothetical preset
    /// migration FM2Op -> FM4Op preserves character on those slots.
    private func fmWaveform(_ phase: Float, _ wave: Int) -> Float {
        let s = sin(phase)
        switch wave {
        case 1: return max(0, s)                                        // half sine
        case 2: return abs(s)                                           // abs sine
        case 3: return s * s                                             // squared
        case 4: return max(0, sin(phase * 2))                           // quarter sine
        case 5:                                                          // alt sine
            let two = sin(phase * 2)
            let p = phase.truncatingRemainder(dividingBy: 2 * .pi)
            let pp = p < 0 ? p + 2 * .pi : p
            return pp < .pi ? two : 0
        case 6:
            let h = max(Float(0), s)
            return h * h                                                 // half sine squared
        case 7:
            let a = abs(s)
            return a * a                                                 // abs sine squared
        default: return s                                                // sine
        }
    }

    /// Build a per-op AD envelope: attack ramp clamped to [0,1] times exp decay.
    /// Same vDSP pattern FM2Op uses, just per-op.
    private func buildEnv(attack: Float, decay: Float, n: Int,
                           sr: Float, sampleRate: Int) -> [Float] {
        var decayEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &decayEnv, count: n, decay: decay, sampleRate: sampleRate)

        var attackRamp = [Float](repeating: 0, count: n)
        var rampStart: Float = 0
        var rampStep: Float = 1.0 / (sr * attack)
        vDSP_vramp(&rampStart, &rampStep, &attackRamp, 1, vDSP_Length(n))

        var clipLo: Float = 0, clipHi: Float = 1
        var attackEnv = [Float](repeating: 0, count: n)
        vDSP_vclip(&attackRamp, 1, &clipLo, &clipHi, &attackEnv, 1, vDSP_Length(n))

        var env = [Float](repeating: 0, count: n)
        decayEnv.withUnsafeBufferPointer { pd in
            attackEnv.withUnsafeBufferPointer { pa in
                vDSP_vmul(pa.baseAddress!, 1, pd.baseAddress!, 1, &env, 1, vDSP_Length(n))
            }
        }
        return env
    }
}
