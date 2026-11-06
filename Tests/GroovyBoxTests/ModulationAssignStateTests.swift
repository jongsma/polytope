import Testing
import Foundation
@testable import GroovyBox

@Suite("ModulationAssignState")
struct ModulationAssignStateTests {

    @Test("begin sets assigning")
    @MainActor
    func beginSets() {
        let state = ModulationAssignState()
        state.begin(.lfo(2))
        #expect(state.assigning == .lfo(2))
    }

    @Test("closing the editor ends assign mode (A15)")
    @MainActor
    func editorCloseEndsAssign() {
        let state = ModulationAssignState()
        state.selected = .lfo(3)
        state.editorClosed()
        #expect(state.assigning == nil)
        #expect(state.selected == .lfo(3), "no-op when not assigning")
        state.begin(.env(1))
        state.editorClosed()
        #expect(!state.isAssigning)
    }

    @Test("cancel clears assigning")
    @MainActor
    func cancelClears() {
        let state = ModulationAssignState()
        state.begin(.lfo(1))
        state.cancel()
        #expect(state.assigning == nil)
    }

    @Test("commit appends binding and clears state")
    @MainActor
    func commitAppendsAndClears() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        state.begin(.lfo(0))
        let target = LFOTarget(trackIndex: 2, kind: .filterFreq)
        state.commit(target: target, on: engine)
        #expect(state.assigning == nil)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].target == target)
        #expect(engine.lfos[0].bindings[0].amount == LFOBinding.defaultAmount)
    }

    @Test("commit no-op when not in assign-mode")
    @MainActor
    func commitNoOpWhenIdle() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        state.commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq), on: engine)
        #expect(engine.lfos[0].bindings.isEmpty)
    }

    @Test("commit hits 4-binding cap silently and exits")
    @MainActor
    func commitRespectsCap() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        for _ in 0..<4 {
            engine.lfos[0].bindings.append(
                LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: 0.5)
            )
        }
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 1, kind: .filterRes), on: engine)
        #expect(engine.lfos[0].bindings.count == 4)
        #expect(state.assigning == nil)
    }

    @Test("SequencerEngine exposes modAssign")
    @MainActor
    func engineHasModAssign() {
        let engine = SequencerEngine()
        #expect(engine.modAssign.assigning == nil)
    }

    // MARK: - Auto-enable the target section on commit

    @Test("commit on filterFreq turns filterOn true when off")
    @MainActor
    func commitEnablesFilter() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        #expect(engine.patternView.trackFX(name).filterOn == false)
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 2, kind: .filterFreq), on: engine)
        #expect(engine.patternView.trackFX(name).filterOn == true)
    }

    @Test("commit on crushBits turns crushOn true when off")
    @MainActor
    func commitEnablesCrush() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[4]
        #expect(engine.patternView.trackFX(name).crushOn == false)
        state.begin(.lfo(1))
        state.commit(target: LFOTarget(trackIndex: 4, kind: .crushBits), on: engine)
        #expect(engine.patternView.trackFX(name).crushOn == true)
    }

    @Test("commit when section already on leaves TrackFX unchanged")
    @MainActor
    func commitLeavesEnabledSectionAlone() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        var fx = engine.patternView.trackFX(name)
        fx.filterOn = true
        fx.filterFreq = 1234
        fx.filterRes = 7
        fx.crushRate = 11
        engine.patternView.setTrackFX(name, fx)
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 1, kind: .filterRes), on: engine)
        #expect(engine.patternView.trackFX(name) == fx)
    }

    @Test("filter commit does not touch crushOn, and vice versa")
    @MainActor
    func commitOnlyEnablesOwnSection() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let a = Const.tracks[0]
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq), on: engine)
        #expect(engine.patternView.trackFX(a).filterOn == true)
        #expect(engine.patternView.trackFX(a).crushOn == false)

        let b = Const.tracks[3]
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 3, kind: .crushRate), on: engine)
        #expect(engine.patternView.trackFX(b).crushOn == true)
        #expect(engine.patternView.trackFX(b).filterOn == false)
    }

    @Test("commit at the binding cap does not enable the section")
    @MainActor
    func commitAtCapDoesNotEnable() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        for _ in 0..<4 {
            engine.lfos[0].bindings.append(
                LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: 0.5)
            )
        }
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 5, kind: .crushRate), on: engine)
        #expect(engine.patternView.trackFX(Const.tracks[5]).crushOn == false)
    }

    @Test("commit on a filter target pushes filterOn to the engine audio state")
    @MainActor
    func commitPushesToEngine() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        #expect(engine.testTrackFXStates[2].filterOn == false)
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 2, kind: .filterFreq), on: engine)
        #expect(engine.testTrackFXStates[2].filterOn == true)
        #expect(engine.testTrackFXStates[2].crushOn == false)
    }

    @Test("isAssigning mirrors assigning")
    @MainActor
    func isAssigningMirrors() {
        let state = ModulationAssignState()
        #expect(state.isAssigning == false)
        state.begin(.lfo(3))
        #expect(state.isAssigning == true)
        state.cancel()
        #expect(state.isAssigning == false)
    }

    @Test("binding a stutter target turns stutter on")
    @MainActor
    func commitEnablesStutter() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[1]
        #expect(!engine.patternView.trackFX(name).stutterOn)
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 1, kind: .stutterLen), on: engine)
        #expect(engine.patternView.trackFX(name).stutterOn)
    }

    @Test("binding a delay target never changes the delay type")
    @MainActor
    func commitKeepsDelayType() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        let before = engine.patternView.trackFX(name)
        state.begin(.lfo(0))
        state.commit(target: LFOTarget(trackIndex: 2, kind: .dlDrive), on: engine)
        #expect(engine.patternView.trackFX(name) == before)
        #expect(engine.lfos[0].bindings.first?.target.kind == .dlDrive)
    }

    @Test("binding a mix target leaves FX untouched")
    @MainActor
    func commitMixLeavesFX() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[0]
        let before = engine.patternView.trackFX(name)
        state.begin(.lfo(1))
        let target = LFOTarget(trackIndex: 0, kind: .pan)
        state.commit(target: target, on: engine)
        #expect(engine.patternView.trackFX(name) == before)
        #expect(engine.lfos[1].bindings.map(\.target) == [target])
    }

    @Test("isBoundToAssigning reflects only the assigning LFO's bindings")
    @MainActor
    func boundToAssigning() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 1, kind: .dlMix)
        engine.lfos[2].bindings = [LFOBinding(target: target, amount: 0.5)]
        #expect(!state.isBoundToAssigning(target, on: engine), "idle: never bound")
        state.begin(.lfo(2))
        #expect(state.isBoundToAssigning(target, on: engine))
        state.cancel()
        state.begin(.lfo(0))
        #expect(!state.isBoundToAssigning(target, on: engine), "bound to LFO 3, not LFO 1")
    }

    @Test("commit on an already-bound target adds no duplicate and exits")
    @MainActor
    func commitNoDuplicate() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0.3)]
        state.begin(.lfo(0))
        state.commit(target: target, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].amount == 0.3, "existing amount untouched")
        #expect(state.assigning == nil)
    }

    @Test("a drag on an unbound target binds it with the dragged amount")
    @MainActor
    func dragBinds() {
        let engine = SequencerEngine()
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.modAssign.begin(.lfo(0))
        #expect(engine.modAssign.setAmount(0.4, target: t, on: engine))
        #expect(engine.lfos[0].bindings.count == 1 && engine.lfos[0].bindings[0].amount == 0.4)
        #expect(engine.modAssign.setAmount(-0.2, target: t, on: engine))
        #expect(engine.lfos[0].bindings.count == 1 && engine.lfos[0].bindings[0].amount == -0.2)
        engine.modAssign.finishDrag()
        #expect(!engine.modAssign.isAssigning)
    }

    @Test("a drag edits an existing binding instead of stacking a second one")
    @MainActor
    func dragEdits() {
        let engine = SequencerEngine()
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.lfos[0].bindings = [LFOBinding(target: t, amount: 0.1)]
        engine.modAssign.begin(.lfo(0))
        #expect(engine.modAssign.amount(for: t, on: engine) == 0.1)
        _ = engine.modAssign.setAmount(0.6, target: t, on: engine)
        #expect(engine.lfos[0].bindings.count == 1 && engine.lfos[0].bindings[0].amount == 0.6)
    }

    @Test("dragging to exactly 0 keeps the binding, inactive but bound")
    @MainActor
    func dragToZero() {
        let engine = SequencerEngine()
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.modAssign.begin(.lfo(0))
        _ = engine.modAssign.setAmount(0, target: t, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        let r = ModulationLookup.reach(lfos: engine.lfos) { $0.target == t }
        #expect(r.bound && r.down == 0 && r.up == 0)
    }

    @Test("a drag on an unbound target at the 4-binding cap binds nothing")
    @MainActor
    func dragAtCap() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = (0..<4).map { LFOBinding(target: LFOTarget(trackIndex: $0, kind: .gain)) }
        engine.modAssign.begin(.lfo(0))
        let t = LFOTarget(trackIndex: 0, kind: .filterFreq)
        #expect(!engine.modAssign.setAmount(0.5, target: t, on: engine))
        #expect(engine.lfos[0].bindings.count == 4)
    }

    @Test("a drag-bind on filterFreq turns filterOn true when off, like a click")
    @MainActor
    func dragBindEnablesFilter() {
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        #expect(engine.patternView.trackFX(name).filterOn == false)
        engine.modAssign.begin(.lfo(0))
        #expect(engine.modAssign.setAmount(0.3, target: LFOTarget(trackIndex: 2, kind: .filterFreq), on: engine))
        #expect(engine.patternView.trackFX(name).filterOn == true)
    }
}
