import Testing
import SwiftUI
@testable import GroovyBox

@Suite("KnobView keyboard")
@MainActor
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

    @Test("detents: one arrow press moves exactly one detent; drags snap (ruling P4)")
    func detentNudge() {
        // 8 detents -> positions 0, 1/7, ..., 1.
        let one = 1.0 / 7.0
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: 0.01, detents: 8) - 4 * one) < 1e-12)
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: -0.001, detents: 8) - 2 * one) < 1e-12)
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: 0.10, detents: 8) - 4 * one) < 1e-12)
        #expect(KnobView.nudged(norm: 1, amount: 0.01, detents: 8) == 1)
        #expect(KnobView.nudged(norm: 0, amount: -0.01, detents: 8) == 0)
        // Without detents the nudge is the plain clamped add.
        #expect(KnobView.nudged(norm: 0.5, amount: 0.01, detents: nil) == 0.51)
        #expect(KnobView.nudged(norm: 0.995, amount: 0.01, detents: nil) == 1)
        // Snapping a free position (drag, double-click) to the nearest detent.
        #expect(abs(KnobView.snapped(norm: 0.5, detents: 8) - 4 * one) < 1e-12)
        #expect(KnobView.snapped(norm: 0.5, detents: nil) == 0.5)
    }

    @Test("accessibility step (1/20) moves an 8-detent knob exactly one stop")
    func detentAccessibilityStep() {
        let one = 1.0 / 7.0
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: 0.05, detents: 8) - 4 * one) < 1e-12)
        #expect(abs(KnobView.nudged(norm: 3 * one, amount: -0.05, detents: 8) - 2 * one) < 1e-12)
        #expect(KnobView.nudged(norm: 0.5, amount: 0.05, detents: nil) == 0.55)
    }
}
