import XCTest
@testable import GroovyBox

final class PatternTests: XCTestCase {
    func testPatternInitialization() {
        let pattern = GroovyBox.Pattern()
        XCTAssertEqual(pattern.steps.count, 6)
        XCTAssertEqual(pattern.steps["kick"]?.count, 16)
        XCTAssertEqual(pattern.steps["kick"]?.allSatisfy { !$0 }, true)
        XCTAssertEqual(pattern.bpm, 120.0)
        XCTAssertEqual(pattern.groove, "Swing 65%")
    }

    func testToggleStep() {
        let pattern = GroovyBox.Pattern()
        pattern.toggleStep(track: "kick", step: 0)
        XCTAssertEqual(pattern.steps["kick"]?[0], true)
        pattern.toggleStep(track: "kick", step: 0)
        XCTAssertEqual(pattern.steps["kick"]?[0], false)
    }

    func testSetGroove() {
        let pattern = GroovyBox.Pattern()
        pattern.setGroove("Straight")
        XCTAssertEqual(pattern.groove, "Straight")
        XCTAssertEqual(pattern.grooveOffsets.allSatisfy { $0 == 0.0 }, true)
    }
}
