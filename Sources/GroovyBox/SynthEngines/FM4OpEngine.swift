import Accelerate
import Foundation
import GroovyDSP

struct FM4OpEngine: SynthEngine {
    let name = "FM4Op"
    let subtitle = "4-op FM synth"
    let isTonal = true
    let group: String? = "FM"
    var streamKind: Int32 { Int32(GDSP_ENGINE_FM4) }

    let defaultParams: [String: Double] = [
        "fm_algo": 1, "fm_tune": 0, "fm_drive": 2.0, "fm_hp": 30,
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
        "fm_algo": "Algorithm routing",
        "fm_tune": "Tune in semitones around the step's note",
        "fm_drive": "Output saturation drive",
        "fm_hp": "Highpass filter cutoff (Hz)",
        "op1_freq": "Op1 frequency ratio",
        "op1_wave": "Op1 waveform",
        "op1_level": "Op1 output / carrier level",
        "op1_attack": "Op1 attack ramp",
        "op1_decay": "Op1 amplitude decay",
        "op1_feedback": "Op1 self-feedback",
        "op2_freq": "Op2 frequency ratio",
        "op2_wave": "Op2 waveform",
        "op2_level": "Op2 output / mod depth",
        "op2_attack": "Op2 attack ramp",
        "op2_decay": "Op2 amplitude decay",
        "op2_feedback": "Op2 self-feedback",
        "op3_freq": "Op3 frequency ratio",
        "op3_wave": "Op3 waveform",
        "op3_level": "Op3 output / mod depth",
        "op3_attack": "Op3 attack ramp",
        "op3_decay": "Op3 amplitude decay",
        "op3_feedback": "Op3 self-feedback",
        "op4_freq": "Op4 frequency ratio",
        "op4_wave": "Op4 waveform",
        "op4_level": "Op4 output / mod depth",
        "op4_attack": "Op4 attack ramp",
        "op4_decay": "Op4 amplitude decay",
        "op4_feedback": "Op4 self-feedback"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "fm_algo": 1...8, "fm_tune": -12...12, "fm_drive": 0.5...11, "fm_hp": 20...400,
        "op1_freq": 0.5...16, "op1_wave": 0...7, "op1_level": 0...1,
        "op1_attack": 0.001...0.5, "op1_decay": 0.01...2, "op1_feedback": 0...1,
        "op2_freq": 0.5...16, "op2_wave": 0...7, "op2_level": 0...1,
        "op2_attack": 0.001...0.5, "op2_decay": 0.01...2, "op2_feedback": 0...1,
        "op3_freq": 0.5...16, "op3_wave": 0...7, "op3_level": 0...1,
        "op3_attack": 0.001...0.5, "op3_decay": 0.01...2, "op3_feedback": 0...1,
        "op4_freq": 0.5...16, "op4_wave": 0...7, "op4_level": 0...1,
        "op4_attack": 0.001...0.5, "op4_decay": 0.01...2, "op4_feedback": 0...1
    ]
    /// Readout unit per param (`ParamUnit`); must cover every `paramRanges` key.
    let paramUnits: [String: ParamUnit] = [
        "fm_algo": .choice, "fm_tune": .tune, "fm_drive": .multiplier, "fm_hp": .hz,
        "op1_freq": .multiplier, "op1_wave": .choice, "op1_level": .percent,
        "op1_attack": .seconds, "op1_decay": .seconds, "op1_feedback": .percent,
        "op2_freq": .multiplier, "op2_wave": .choice, "op2_level": .percent,
        "op2_attack": .seconds, "op2_decay": .seconds, "op2_feedback": .percent,
        "op3_freq": .multiplier, "op3_wave": .choice, "op3_level": .percent,
        "op3_attack": .seconds, "op3_decay": .seconds, "op3_feedback": .percent,
        "op4_freq": .multiplier, "op4_wave": .choice, "op4_level": .percent,
        "op4_attack": .seconds, "op4_decay": .seconds, "op4_feedback": .percent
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

    /// Deterministic: draws no randomness, so it ignores `seed`.
    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount
        let twoPi = Float.pi * 2

        // Shared params
        let algo = max(1, min(8, Int(params["fm_algo"] ?? 1)))
        let noteHz = Float(params["note_hz"] ?? 65.41)
        let tune = Float(params["fm_tune"] ?? 0)
        let pitch = noteHz * pow(Float(2), tune / 12)   // C++ gdsp::tunedHz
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
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)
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

    /// Build a per-op AD envelope: attack ramp clamped to [0,1] times exp
    /// decay, both scalar so the C++ voice matches bit for bit (B4 rulings 2, 3).
    private func buildEnv(attack: Float, decay: Float, n: Int,
                           sr: Float, sampleRate: Int) -> [Float] {
        var decayEnv = [Float](repeating: 0, count: n)
        expDecayEnvelopeScalar(into: &decayEnv, count: n, decay: decay, sampleRate: sampleRate)
        var attackEnv = [Float](repeating: 0, count: n)
        attackRampScalar(into: &attackEnv, count: n, attack: attack, sampleRate: sr)
        var env = [Float](repeating: 0, count: n)
        for i in 0..<n { env[i] = attackEnv[i] * decayEnv[i] }
        return env
    }
}
