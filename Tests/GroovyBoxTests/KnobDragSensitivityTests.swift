// Tests/GroovyBoxTests/KnobDragSensitivityTests.swift
import Testing
@testable import GroovyBox

@Suite("KnobDragSensitivity")
struct KnobDragSensitivityTests {
    @Test("Raw values round-trip via init?(rawValue:)")
    func rawValuesRoundTrip() {
        for sensitivity in KnobDragSensitivity.allCases {
            #expect(KnobDragSensitivity(rawValue: sensitivity.rawValue) == sensitivity)
        }
    }

    @Test("Multiplier values match the spec")
    func multiplierValues() {
        #expect(KnobDragSensitivity.slow.multiplier == 2.0)
        #expect(KnobDragSensitivity.medium.multiplier == 1.0)
        #expect(KnobDragSensitivity.fast.multiplier == 0.5)
    }

    @Test("displayName matches the picker labels")
    func displayNames() {
        #expect(KnobDragSensitivity.slow.displayName == "Slow")
        #expect(KnobDragSensitivity.medium.displayName == "Medium")
        #expect(KnobDragSensitivity.fast.displayName == "Fast")
    }
}
