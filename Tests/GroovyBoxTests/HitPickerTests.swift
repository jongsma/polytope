import Testing
import Foundation
@testable import GroovyBox

/// Hit picking (batch feedback 2, Task 4): the overlay's lifecycle in
/// `ModulationAssignState` and the TRIGGER menu's "Selected hits..." action.
@Suite("Hit picker")
@MainActor
struct HitPickerTests {
    @Test("hit picking and assign mode exclude each other")
    func beginAndAssignExcludeEachOther() {
        let state = ModulationAssignState()
        state.begin(.lfo(2))
        state.beginHitPicking(1)
        #expect(state.pickingHits == 1)
        #expect(state.isPickingHits)
        #expect(state.assigning == nil, "picking cancels assign mode")
        state.begin(.lfo(0))
        #expect(state.pickingHits == nil, "assign mode ends picking")
        #expect(state.assigning == .lfo(0))
        state.beginHitPicking(3)
        state.endHitPicking()
        #expect(!state.isPickingHits)
    }

    @Test("picking ends when its envelope leaves selected hits, on New Pattern and on load")
    func hitPickingEnds() {
        let engine = SequencerEngine()
        func pick() {
            engine.setTriggerSource(envelope: 2, .selectedHits)
            engine.modAssign.beginHitPicking(2)
            #expect(engine.modAssign.pickingHits == 2)
        }
        pick()
        engine.setTriggerSource(envelope: 2, .selectedHits)
        #expect(engine.modAssign.pickingHits == 2, "re-choosing selected hits keeps it")
        engine.setTriggerSource(envelope: 1, .track(0))
        engine.setTriggerSource(envelope: 3, .none)
        #expect(engine.modAssign.pickingHits == 2, "another envelope does not end it")
        engine.setTriggerSource(envelope: 2, .track(0))
        #expect(engine.modAssign.pickingHits == nil, "a track source ends it")
        pick()
        engine.setTriggerSource(envelope: 2, .none)
        #expect(engine.modAssign.pickingHits == nil, "None ends it")
        pick()
        engine.newPattern(preferences: Preferences.makeForTesting(suiteName: "HitPickerTests.new"))
        #expect(engine.modAssign.pickingHits == nil, "New Pattern ends it")
        pick()
        // A preset whose ENV 3 is also on selected hits: loading still ends picking.
        let other = SequencerEngine()
        other.envelopes[2].selectedHits = [EnvelopeHit(track: 0, step: 0)]
        other.envelopes[2].source = .selectedHits
        let preset = GroovyPreset.from(patternView: other.patternView, engine: other)
        engine.openLoaded(preset, fallbackName: "x", limiterCeiling: nil)
        #expect(engine.modAssign.pickingHits == nil, "loading a preset ends it")
    }

    @Test("choosing Selected hits sets the source and begins picking")
    func chooseSelectedHitsBeginsPicking() {
        let engine = SequencerEngine()
        engine.modAssign.begin(.env(0))
        _ = EnvelopeDetailView.chooseSelectedHits(env: 1, engine: engine)
        #expect(engine.envelopes[1].source == .selectedHits)
        #expect(engine.modAssign.pickingHits == 1)
        #expect(engine.modAssign.assigning == nil)
    }
}
