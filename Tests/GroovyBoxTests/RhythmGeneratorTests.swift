import Testing
@testable import GroovyBox

@Suite("Rhythm Generator Tests")
struct RhythmGeneratorTests {

    @Test("Manual mode returns empty array")
    func manualModeReturnsEmpty() {
        let result = RhythmMode.manual.generate()
        #expect(result.isEmpty)
    }

    @Test("RhythmMode enum has manual case")
    func enumHasManual() {
        let mode: RhythmMode = .manual
        #expect(mode.name == "Manual")
    }
}
