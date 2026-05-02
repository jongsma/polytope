import Accelerate
import Foundation

struct FM4OpEngine: SynthEngine {
    let name = "FM4Op"
    let subtitle = "4-op FM synth"
    let isTonal = true
    let group: String? = "FM"

    // Filled in across subsequent tasks. Empty for now -- engine returns silence.
    let defaultParams: [String: Double] = [:]
    let paramRanges: [String: ClosedRange<Double>] = [:]
    let discreteParams: [String: [String]] = [:]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        return [Float](repeating: 0, count: sampleCount)
    }
}
