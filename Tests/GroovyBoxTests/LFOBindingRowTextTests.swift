import Testing
@testable import GroovyBox

/// Text of the LFO window's binding rows (spec 2026-10-17-lfo-binding-mute).
@Suite("LFO binding row text")
struct LFOBindingRowTextTests {
    @Test("the heading shows count over cap")
    func heading() {
        #expect(LFOBindingRowText.cap == 4)
        #expect(LFOBindingRowText.heading(count: 0) == "MODULATES 0/4")
        #expect(LFOBindingRowText.heading(count: 2) == "MODULATES 2/4")
    }

    @Test("the switch tooltip says what a click will do")
    func switchTooltip() {
        #expect(LFOBindingRowText.switchTooltip(enabled: true) == "Turn this binding off without losing it")
        #expect(LFOBindingRowText.switchTooltip(enabled: false) == "Turn this binding back on")
    }

    @Test("remove and accessibility labels are set")
    func labels() {
        #expect(LFOBindingRowText.removeTooltip == "Remove binding")
        #expect(LFOBindingRowText.removeAccessibilityLabel == "Remove binding")
        #expect(LFOBindingRowText.switchAccessibilityLabel == "Binding on")
    }

    @Test("a binding on a target the picker hides keeps its row text (A12)")
    func hiddenTargetKeepsBindingRow() {
        // Single-stem track: the picker no longer offers Pan spread, but an
        // existing binding still names it (and keeps working if the track
        // goes multi-stem again).
        let single = ModTargetMenuModel.sections(for: TrackFXUIState(), multiStem: false)
        #expect(!single.flatMap(\.entries).contains { $0.target == .panSpread })
        let target = LFOTarget(trackIndex: 0, kind: .panSpread)
        #expect(target.rowLabel(fx: TrackFXUIState(), paramTitle: nil) == "Pan spread")
    }
}
