import Foundation
@testable import GroovyBox

/// Fixture for engines that do not stream (`streamKind == 0`): the
/// publisher clears such a track's setup and it plays nothing (ruling 8).
struct UnstreamedTestEngine: SynthEngine {
    var tonal = false
    var name: String { tonal ? "UnstreamedTestTonal" : "UnstreamedTest" }
    let subtitle = "Test"
    var isTonal: Bool { tonal }
    let defaultParams: [String: Double] = ["level": 0.8]
    let paramRanges: [String: ClosedRange<Double>] = ["level": 0...1]
    let paramUnits: [String: ParamUnit] = ["level": .percent]

    init(tonal: Bool = false) { self.tonal = tonal }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let hz = Float(params["note_hz"] ?? 200)
        let level = Float(params["level"] ?? 0.8)
        let sr = Float(sampleRate)
        return (0..<sampleCount).map { i in
            let t = Float(i) / sr
            return sin(2 * Float.pi * hz * t) * exp(-t / 0.1) * level
        }
    }
}
