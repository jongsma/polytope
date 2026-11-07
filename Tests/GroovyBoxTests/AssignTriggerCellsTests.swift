import Testing
@testable import GroovyBox

/// 0.9.1 addendum 3: in envelope assign mode the grid keeps the cells
/// that fire the envelope lit, and a click on one shows its track's
/// SOUND tab while assign mode stays on.
@Suite("Assign-mode trigger cells")
@MainActor
struct AssignTriggerCellsTests {
    static let kick = Const.tracks.firstIndex(of: "kick")!
    static let snare = Const.tracks.firstIndex(of: "snare")!
    static let hihat = Const.tracks.firstIndex(of: "hihat")!

    static func hit(_ t: Int, _ s: Int) -> EnvelopeHit { EnvelopeHit(track: t, step: s) }

    /// Kick hits on 0, 4, 9 with length 8 (9 is past the end); snare on
    /// 2 and 6; hihat on 3.
    static func rig() -> SequencerEngine {
        let engine = SequencerEngine()
        let pv = engine.patternView
        for s in [0, 4, 9] { pv.setStep(track: "kick", step: s, active: true) }
        pv.setLength(8, for: "kick")
        for s in [2, 6] { pv.setStep(track: "snare", step: s, active: true) }
        pv.setStep(track: "hihat", step: 3, active: true)
        return engine
    }

    @Test("FIRES ON a track: every hit of the track within its length")
    func trackTrigger() {
        let engine = Self.rig()
        engine.envelopes[1].trigger = Self.kick
        engine.modAssign.begin(.env(1))
        #expect(engine.modAssign.highlightedTriggerCells(on: engine)
                == [Self.hit(Self.kick, 0), Self.hit(Self.kick, 4)])
    }

    @Test("custom hits: the picked hits that are hits within their track's length")
    func customHits() {
        let engine = Self.rig()
        engine.envelopes[0].selectedHits = [Self.hit(Self.snare, 2), Self.hit(Self.hihat, 3),
                                            Self.hit(Self.snare, 5),  // no hit there
                                            Self.hit(Self.kick, 9)]   // past the kick's end
        engine.envelopes[0].source = .selectedHits
        engine.modAssign.begin(.env(0))
        #expect(engine.modAssign.highlightedTriggerCells(on: engine)
                == [Self.hit(Self.snare, 2), Self.hit(Self.hihat, 3)])
    }

    @Test("None, an LFO, or no assign mode: nothing is highlighted")
    func nothingHighlighted() {
        let engine = Self.rig()
        engine.envelopes[0].trigger = Self.kick
        #expect(engine.modAssign.highlightedTriggerCells(on: engine).isEmpty)
        engine.modAssign.begin(.lfo(0))
        #expect(engine.modAssign.isAssigningEnvelope == false)
        #expect(engine.modAssign.highlightedTriggerCells(on: engine).isEmpty)
        engine.modAssign.begin(.env(2))  // FIRES ON None
        #expect(engine.modAssign.isAssigningEnvelope)
        #expect(engine.modAssign.highlightedTriggerCells(on: engine).isEmpty)
    }

    @Test("a click on a trigger cell selects its track and SOUND, keeps assign mode and the step")
    func clickShowsSound() {
        let engine = Self.rig()
        engine.envelopes[0].selectedHits = [Self.hit(Self.snare, 6)]
        engine.envelopes[0].source = .selectedHits
        engine.modAssign.begin(.env(0))
        let before = engine.patternView.pending
        #expect(engine.modAssign.clickTriggerCell(track: Self.snare, step: 6, on: engine))
        #expect(engine.modAssign.soundTabRequest?.track == "snare")
        #expect(engine.modAssign.assigning == .env(0))
        #expect(engine.patternView.isStepActive(track: "snare", step: 6))
        #expect(engine.patternView.pending.tracks[Self.snare].steps == before.tracks[Self.snare].steps)
        #expect(EditorTab.onTriggerCellClick == .sound)
        // A repeat click is a new request, so the editor reacts again.
        let first = engine.modAssign.soundTabRequest
        engine.modAssign.clickTriggerCell(track: Self.snare, step: 6, on: engine)
        #expect(engine.modAssign.soundTabRequest != first)
    }

    @Test("a click on any other cell, or in LFO assign mode, does nothing")
    func otherClicksIgnored() {
        let engine = Self.rig()
        engine.envelopes[0].trigger = Self.kick
        engine.modAssign.begin(.env(0))
        #expect(!engine.modAssign.clickTriggerCell(track: Self.snare, step: 2, on: engine))
        #expect(!engine.modAssign.clickTriggerCell(track: Self.kick, step: 9, on: engine))
        #expect(!engine.modAssign.clickTriggerCell(track: -1, step: 0, on: engine))
        engine.modAssign.begin(.lfo(0))
        #expect(!engine.modAssign.clickTriggerCell(track: Self.kick, step: 0, on: engine))
        #expect(engine.modAssign.soundTabRequest == nil)
        #expect(engine.modAssign.assigning == .lfo(0))
    }
}
