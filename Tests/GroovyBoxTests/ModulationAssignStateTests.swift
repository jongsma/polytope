import Testing
import Foundation
@testable import GroovyBox

@Suite("ModulationAssignState")
struct ModulationAssignStateTests {

    @Test("begin sets assigningLFO")
    @MainActor
    func beginSets() {
        let state = ModulationAssignState()
        state.begin(forLFOIndex: 2)
        #expect(state.assigningLFO == 2)
    }

    @Test("cancel clears assigningLFO")
    @MainActor
    func cancelClears() {
        let state = ModulationAssignState()
        state.begin(forLFOIndex: 1)
        state.cancel()
        #expect(state.assigningLFO == nil)
    }

    @Test("commit appends binding and clears state")
    @MainActor
    func commitAppendsAndClears() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        state.begin(forLFOIndex: 0)
        let target = LFOTarget(trackIndex: 2, kind: .filterFreq)
        state.commit(target: target, on: engine)
        #expect(state.assigningLFO == nil)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].target == target)
        #expect(engine.lfos[0].bindings[0].depth == 0.5)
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
                LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), depth: 0.5)
            )
        }
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 1, kind: .filterRes), on: engine)
        #expect(engine.lfos[0].bindings.count == 4)
        #expect(state.assigningLFO == nil)
    }

    @Test("SequencerEngine exposes modAssign")
    @MainActor
    func engineHasModAssign() {
        let engine = SequencerEngine()
        #expect(engine.modAssign.assigningLFO == nil)
    }

    // MARK: - Auto-enable the target section on commit

    @Test("commit on filterFreq turns filterOn true when off")
    @MainActor
    func commitEnablesFilter() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let name = Const.tracks[2]
        #expect(engine.patternView.trackFX(name).filterOn == false)
        state.begin(forLFOIndex: 0)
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
        state.begin(forLFOIndex: 1)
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
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 1, kind: .filterRes), on: engine)
        #expect(engine.patternView.trackFX(name) == fx)
    }

    @Test("filter commit does not touch crushOn, and vice versa")
    @MainActor
    func commitOnlyEnablesOwnSection() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let a = Const.tracks[0]
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 0, kind: .filterFreq), on: engine)
        #expect(engine.patternView.trackFX(a).filterOn == true)
        #expect(engine.patternView.trackFX(a).crushOn == false)

        let b = Const.tracks[3]
        state.begin(forLFOIndex: 0)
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
                LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), depth: 0.5)
            )
        }
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 5, kind: .crushRate), on: engine)
        #expect(engine.patternView.trackFX(Const.tracks[5]).crushOn == false)
    }

    @Test("commit on a filter target pushes filterOn to the engine audio state")
    @MainActor
    func commitPushesToEngine() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        #expect(engine.testTrackFXStates[2].filterOn == false)
        state.begin(forLFOIndex: 0)
        state.commit(target: LFOTarget(trackIndex: 2, kind: .filterFreq), on: engine)
        #expect(engine.testTrackFXStates[2].filterOn == true)
        #expect(engine.testTrackFXStates[2].crushOn == false)
    }

    @Test("isAssigning mirrors assigningLFO")
    @MainActor
    func isAssigningMirrors() {
        let state = ModulationAssignState()
        #expect(state.isAssigning == false)
        state.begin(forLFOIndex: 3)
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
        state.begin(forLFOIndex: 0)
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
        state.begin(forLFOIndex: 0)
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
        state.begin(forLFOIndex: 1)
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
        engine.lfos[2].bindings = [LFOBinding(target: target, depth: 0.5)]
        #expect(!state.isBoundToAssigning(target, on: engine), "idle: never bound")
        state.begin(forLFOIndex: 2)
        #expect(state.isBoundToAssigning(target, on: engine))
        state.cancel()
        state.begin(forLFOIndex: 0)
        #expect(!state.isBoundToAssigning(target, on: engine), "bound to LFO 3, not LFO 1")
    }

    @Test("commit on an already-bound target adds no duplicate and exits")
    @MainActor
    func commitNoDuplicate() {
        let state = ModulationAssignState()
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 0, kind: .filterFreq)
        engine.lfos[0].bindings = [LFOBinding(target: target, depth: 0.3)]
        state.begin(forLFOIndex: 0)
        state.commit(target: target, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].depth == 0.3, "existing depth untouched")
        #expect(state.assigningLFO == nil)
    }
}
