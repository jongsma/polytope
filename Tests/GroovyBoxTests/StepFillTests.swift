import Testing
@testable import GroovyBox

@Suite("StepFill")
struct StepFillTests {
    /// 0-based indices that are on.
    private func hits(_ pattern: [Bool]) -> [Int] {
        pattern.indices.filter { pattern[$0] }
    }

    @Test("Each fill on 16 steps")
    func sixteen() {
        #expect(hits(StepFill.fourOnFloor.pattern(count: 16)) == [0, 4, 8, 12])
        #expect(hits(StepFill.eighths.pattern(count: 16)) == [0, 2, 4, 6, 8, 10, 12, 14])
        #expect(hits(StepFill.sixteenths.pattern(count: 16)) == Array(0..<16))
        #expect(hits(StepFill.offbeat.pattern(count: 16)) == [2, 6, 10, 14])
        #expect(hits(StepFill.backbeat.pattern(count: 16)) == [4, 12])
        #expect(hits(StepFill.clear.pattern(count: 16)).isEmpty)
    }

    @Test("Fills scale with pattern length")
    func otherLengths() {
        #expect(hits(StepFill.fourOnFloor.pattern(count: 12)) == [0, 4, 8])
        #expect(hits(StepFill.backbeat.pattern(count: 12)) == [4])
        #expect(hits(StepFill.offbeat.pattern(count: 32)) == [2, 6, 10, 14, 18, 22, 26, 30])
        #expect(StepFill.fourOnFloor.pattern(count: 32).count == 32)
    }

    @Test("Degenerate lengths")
    func degenerate() {
        #expect(StepFill.fourOnFloor.pattern(count: 1) == [true])
        #expect(StepFill.offbeat.pattern(count: 1) == [false])
        #expect(StepFill.clear.pattern(count: 1) == [false])
        #expect(StepFill.sixteenths.pattern(count: 0).isEmpty)
    }

    @Test("Every fill has a label and help text")
    func labels() {
        #expect(StepFill.allCases.map(\.label) == ["4/4", "8ths", "16ths", "Offbeat", "Backbeat", "Clear"])
        for fill in StepFill.allCases {
            #expect(!fill.help.isEmpty)
        }
    }
}
