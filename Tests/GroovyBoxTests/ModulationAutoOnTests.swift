import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// 0.9.1 modulation on/off clarity (spec 2026-11-06-modulation-clarity-091):
/// the first binding switches its source on, and the models behind the
/// "doesn't fire" hint, the sidebar text, the halo style and the hit
/// picker cue.
@Suite("Modulation auto-on")
@MainActor
struct ModulationAutoOnTests {
    static let kick = 0
    static let snare = 1
    static let snareFilter = LFOTarget(trackIndex: 1, kind: .filterFreq)
    static let kickFilter = LFOTarget(trackIndex: 0, kind: .filterFreq)

    // MARK: - Auto-on with the first binding

    @Test("a first binding by click switches an off LFO on, and the LFO publishes on")
    func firstClickSwitchesLFOOn() {
        let engine = SequencerEngine()
        #expect(engine.lfos[0].enabled == false, "new LFOs start off")
        engine.modAssign.begin(.lfo(0))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].enabled)
        #expect(engine.lfos[0].runtime.latest.enabled, "the audio side sees the LFO on")
    }

    @Test("a first binding by assign drag switches an off LFO on")
    func firstDragSwitchesLFOOn() {
        let engine = SequencerEngine()
        engine.modAssign.begin(.lfo(2))
        #expect(engine.modAssign.setAmount(-0.4, target: Self.snareFilter, on: engine))
        engine.modAssign.finishDrag()
        #expect(engine.lfos[2].enabled)
        #expect(engine.lfos[0].enabled == false, "other LFOs are untouched")
    }

    @Test("binding and switch-on publish the LFO once")
    func firstBindingPublishesOnce() {
        let engine = SequencerEngine()
        let before = engine.lfos[0].debugPublishCount
        engine.modAssign.begin(.lfo(0))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        #expect(engine.lfos[0].debugPublishCount == before + 1)
    }

    @Test("a second binding leaves an LFO the user switched off off")
    func secondBindingKeepsLFOOff() {
        let engine = SequencerEngine()
        engine.modAssign.begin(.lfo(0))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        #expect(engine.lfos[0].enabled)
        engine.lfos[0].enabled = false
        engine.modAssign.begin(.lfo(0))
        engine.modAssign.commit(target: Self.kickFilter, on: engine)
        #expect(engine.lfos[0].bindings.count == 2)
        #expect(engine.lfos[0].enabled == false)
        // A drag that adds a binding does not switch it on either.
        engine.modAssign.begin(.lfo(0))
        #expect(engine.modAssign.setAmount(0.3, target: LFOTarget(trackIndex: 2, kind: .filterFreq), on: engine))
        engine.modAssign.finishDrag()
        #expect(engine.lfos[0].bindings.count == 3)
        #expect(engine.lfos[0].enabled == false)
    }

    @Test("a refused binding (already bound) does not switch the LFO on")
    func refusedBindingKeepsOff() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = [LFOBinding(target: Self.snareFilter)]
        engine.modAssign.begin(.lfo(0))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        #expect(engine.lfos[0].enabled == false)
    }

    @Test("a first binding sets TRIGGER None to the bound track, and the bank publishes it")
    func firstBindingSetsEnvelopeTrigger() {
        let engine = SequencerEngine()
        #expect(engine.envelopes[1].source == .none, "new envelopes have TRIGGER None")
        engine.modAssign.begin(.env(1))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        #expect(engine.envelopes[1].source == .track(Self.snare))
        #expect(engine.envelopes[1].isActive)
        #expect(engine.streaming.lastEnvelopes[1].trigger == Int32(Self.snare))
        #expect(engine.streaming.lastEnvelopes[1].routeCount == 1)
    }

    @Test("a first binding by drag sets TRIGGER None to the bound track")
    func firstDragSetsEnvelopeTrigger() {
        let engine = SequencerEngine()
        engine.modAssign.begin(.env(0))
        #expect(engine.modAssign.setAmount(0.5, target: Self.kickFilter, on: engine))
        engine.modAssign.finishDrag()
        #expect(engine.envelopes[0].source == .track(Self.kick))
    }

    @Test("a second binding leaves TRIGGER None as it is")
    func secondBindingKeepsNone() {
        let engine = SequencerEngine()
        engine.modAssign.begin(.env(0))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        engine.envelopes[0].source = .none
        engine.modAssign.begin(.env(0))
        engine.modAssign.commit(target: Self.kickFilter, on: engine)
        #expect(engine.envelopes[0].bindings.count == 2)
        #expect(engine.envelopes[0].source == .none)
    }

    @Test("a first binding keeps a chosen TRIGGER track and Selected hits")
    func firstBindingKeepsChosenSource() {
        let engine = SequencerEngine()
        engine.envelopes[0].source = .track(3)
        engine.envelopes[1].source = .selectedHits
        engine.modAssign.begin(.env(0))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        engine.modAssign.begin(.env(1))
        engine.modAssign.commit(target: Self.snareFilter, on: engine)
        #expect(engine.envelopes[0].source == .track(3))
        #expect(engine.envelopes[1].source == .selectedHits)
    }
}
