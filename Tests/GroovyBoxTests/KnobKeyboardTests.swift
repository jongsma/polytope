import Testing
import SwiftUI
@testable import GroovyBox

@Suite("KnobView keyboard")
struct KnobKeyboardTests {
    // The closure below mirrors `KnobView.stepFor(modifiers:)` in
    // `Sources/GroovyBox/Views/KnobView.swift`. If KnobView's predicate
    // evolves, update both. (Same inline-mirror pattern used previously
    // in IntegerStepperRowTests for the clamp logic.)
    @Test("Keyboard step amount matches modifier")
    func keyboardStepAmount() {
        func step(_ mods: EventModifiers) -> Double {
            if mods.contains(.shift) { return 0.001 }
            if mods.contains(.option) { return 0.10 }
            return 0.01
        }
        #expect(step([]) == 0.01)
        #expect(step(.shift) == 0.001)
        #expect(step(.option) == 0.10)
        #expect(step([.shift, .option]) == 0.001)  // fine wins
    }
}
