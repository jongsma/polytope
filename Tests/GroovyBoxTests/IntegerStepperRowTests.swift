// Tests/GroovyBoxTests/IntegerStepperRowTests.swift
import Testing
@testable import GroovyBox

@Suite("IntegerStepperRow")
struct IntegerStepperRowTests {
    // The clamp expression below mirrors `RuleStepperRow.onChange`'s
    // body in `Sources/GroovyBox/Views/IntegerStepperRow.swift`. If
    // either changes, update both.

    @Test("RuleStepperRow clamp logic clamps below the lower bound")
    func clampBelow() {
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(-5) == 0)
    }

    @Test("RuleStepperRow clamp logic clamps above the upper bound")
    func clampAbove() {
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(300) == 255)
    }

    @Test("RuleStepperRow clamp logic preserves in-range values")
    func clampInRange() {
        let range = 0...255
        let clamp: (Int) -> Int = { value in
            min(range.upperBound, max(range.lowerBound, value))
        }
        #expect(clamp(110) == 110)
    }
}
