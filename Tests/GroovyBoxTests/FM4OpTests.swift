import Testing
@testable import GroovyBox

@Suite("FM 4-Op Engine Tests")
struct FM4OpTests {

    let engine = FM4OpEngine()

    @Test("FM4Op has 28 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 28)
        #expect(engine.paramRanges.count == 28)
    }

    @Test("FM4Op has correct parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("fm_algo"))
        #expect(keys.contains("fm_pitch"))
        #expect(keys.contains("fm_drive"))
        #expect(keys.contains("fm_hp"))
        for op in 1...4 {
            for suffix in ["_freq", "_wave", "_level", "_attack", "_decay", "_feedback"] {
                #expect(keys.contains("op\(op)\(suffix)"),
                        "missing op\(op)\(suffix)")
            }
        }
    }

    @Test("Algorithm edges are topological (src > tgt)")
    func algoEdgesAreTopological() {
        for (algoIdx, edges) in FM4OpEngine.algoEdges.enumerated() {
            for edge in edges {
                #expect(edge.src > edge.tgt,
                        "Algo \(algoIdx + 1): edge \(edge.src)->\(edge.tgt) violates topological order")
            }
        }
        #expect(FM4OpEngine.algoEdges.count == 8)
        #expect(FM4OpEngine.algoCarriers.count == 8)
    }

    @Test("FM4Op renders non-silent output with default params")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100,
                                   params: engine.defaultParams)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Default patch should be audible")
        let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Output must not contain NaN or Inf")
    }
}
