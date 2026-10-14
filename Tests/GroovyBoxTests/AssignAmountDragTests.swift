import Testing
@testable import GroovyBox

@Suite("Assign-mode amount drag")
struct AssignAmountDragTests {

    @Test("up is positive at knob sensitivity, clamped to -1...1")
    func mapping() {
        #expect(AssignAmountDrag.amount(start: 0, translationY: -100, sensitivity: 1) == 0.5)
        #expect(AssignAmountDrag.amount(start: 0, translationY: 100, sensitivity: 1) == -0.5)
        #expect(abs(AssignAmountDrag.amount(start: 0.2, translationY: -20, sensitivity: 1) - 0.3) < 1e-12)
        #expect(AssignAmountDrag.amount(start: 0.9, translationY: -100, sensitivity: 1) == 1)
        #expect(AssignAmountDrag.amount(start: -0.9, translationY: 100, sensitivity: 1) == -1)
        #expect(AssignAmountDrag.amount(start: 0, translationY: -100, sensitivity: 2) == 0.25)
    }

    @Test("an unbound drag with tiny travel counts as a click: default amount")
    func tinyUnboundIsClick() {
        #expect(AssignAmountDrag.finalAmount(start: 0, translationY: -2, wasUnbound: true, maxTravel: 2, sensitivity: 1)
                == LFOBinding.defaultAmount)
    }

    @Test("an unbound drag of 10 pt up follows the mapping")
    func unboundDragFollowsMapping() {
        #expect(abs(AssignAmountDrag.finalAmount(start: 0, translationY: -10, wasUnbound: true, maxTravel: 10, sensitivity: 1)
                    - 0.05) < 1e-12)
    }

    @Test("a bound drag with tiny travel keeps the mapped value")
    func tinyBoundKeepsMapping() {
        #expect(abs(AssignAmountDrag.finalAmount(start: 0.3, translationY: -2, wasUnbound: false, maxTravel: 2, sensitivity: 1)
                    - 0.31) < 1e-12)
    }

    @Test("a tiny downward travel on an unbound target also gives the default")
    func tinyNegativeUnboundIsClick() {
        #expect(AssignAmountDrag.finalAmount(start: 0, translationY: 3, wasUnbound: true, maxTravel: 3, sensitivity: 1)
                == LFOBinding.defaultAmount)
    }

    @Test("an out-and-back drag on an unbound target is not a click")
    func outAndBackIsNotClick() {
        let a = AssignAmountDrag.finalAmount(start: 0, translationY: -2, wasUnbound: true,
                                             maxTravel: 40, sensitivity: 1)
        #expect(abs(a - 0.01) < 1e-12)
        #expect(a != LFOBinding.defaultAmount)
    }
}
