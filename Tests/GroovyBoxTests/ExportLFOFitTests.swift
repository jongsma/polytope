import Testing
@testable import GroovyBox

@Suite("ExportLFOFit")
struct ExportLFOFitTests {
    private func lfo(_ division: LFODivision, enabled: Bool = true, mode: LFORateMode = .sync,
                     amount: Double = 0.5, bindingEnabled: Bool = true, bound: Bool = true) -> LFO {
        let l = LFO(enabled: enabled)
        l.rateMode = mode
        l.division = division
        if bound {
            l.bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                                     amount: amount, enabled: bindingEnabled)]
        }
        return l
    }

    @Test func twoBarsOnSixteenSteps() {
        let notes = ExportLFOFit.notes(lfos: [lfo(.bars2)], exportSteps: 16)
        #expect(notes == ["LFO 1 runs 2 bars: export a multiple of 32 steps to loop seamlessly"])
    }

    @Test func numbersFollowLFOOrder() {
        let notes = ExportLFOFit.notes(lfos: [lfo(.quarter), lfo(.bars2)], exportSteps: 16)
        #expect(notes == ["LFO 2 runs 2 bars: export a multiple of 32 steps to loop seamlessly"])
    }

    @Test func quarterFits() {
        #expect(ExportLFOFit.notes(lfos: [lfo(.quarter)], exportSteps: 16).isEmpty)
    }

    @Test func fourBarsFitsSixtyFour() {
        #expect(ExportLFOFit.notes(lfos: [lfo(.bars4)], exportSteps: 64).isEmpty)
    }

    @Test func thirtySecondAlwaysFits() {
        #expect(ExportLFOFit.notes(lfos: [lfo(.thirtySecond)], exportSteps: 7).isEmpty)
    }

    @Test func disabledOrUnboundIgnored() {
        #expect(ExportLFOFit.notes(lfos: [lfo(.bars4, enabled: false)], exportSteps: 16).isEmpty)
        #expect(ExportLFOFit.notes(lfos: [lfo(.bars4, bound: false)], exportSteps: 16).isEmpty)
        #expect(ExportLFOFit.notes(lfos: [lfo(.bars4, amount: 0)], exportSteps: 16).isEmpty)
        #expect(ExportLFOFit.notes(lfos: [lfo(.bars4, bindingEnabled: false)], exportSteps: 16).isEmpty)
    }

    @Test func freeIgnored() {
        #expect(ExportLFOFit.notes(lfos: [lfo(.bars4, mode: .free)], exportSteps: 16).isEmpty)
    }

    @Test func twoFailingLFOsGiveTwoLines() {
        let notes = ExportLFOFit.notes(lfos: [lfo(.bars4), lfo(.bars2)], exportSteps: 16)
        #expect(notes == [
            "LFO 1 runs 4 bars: export a multiple of 64 steps to loop seamlessly",
            "LFO 2 runs 2 bars: export a multiple of 32 steps to loop seamlessly",
        ])
    }
}
