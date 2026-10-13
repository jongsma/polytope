import Foundation
@testable import GroovyBox

/// Deterministic engine that always stays on the sample-cache path
/// (`streamKind == 0`), so cache-mechanics tests outlive the B2-B5 ports.
struct CachedTestEngine: SynthEngine {
    var tonal = false
    var name: String { tonal ? "CachedTestTonal" : "CachedTest" }
    let subtitle = "Test"
    var isTonal: Bool { tonal }
    let defaultParams: [String: Double] = ["level": 0.8]
    let paramRanges: [String: ClosedRange<Double>] = ["level": 0...1]

    init(tonal: Bool = false) { self.tonal = tonal }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let hz = Float(params["note_hz"] ?? 200)
        let level = Float(params["level"] ?? 0.8)
        let sr = Float(sampleRate)
        return (0..<sampleCount).map { i in
            let t = Float(i) / sr
            return sin(2 * Float.pi * hz * t) * exp(-t / 0.1) * level
        }
    }
}
