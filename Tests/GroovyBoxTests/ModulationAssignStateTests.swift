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
}
