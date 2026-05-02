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
}
