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
        "Sine", "Half Sine", "Abs Sine", "Quarter Sine",
        "Alt Sine", "Sine Sq", "Half Sine Sq", "Abs Sine Sq"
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
        return [Float](repeating: 0, count: sampleCount)
    }
}
