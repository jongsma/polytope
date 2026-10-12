import Testing
@testable import GroovyBox

@Suite("KnobView live halo gate")
struct KnobHaloTests {
    @Test("No lookup result: knob stays static")
    func nilLookupIsStatic() {
        #expect(!KnobView.needsLiveHalo(nil))
    }

    @Test("Unbound target: knob stays static even with a stale offset")
    func unboundIsStatic() {
        #expect(!KnobView.needsLiveHalo(ModulationLookup(offset: 0, bound: false)))
        #expect(!KnobView.needsLiveHalo(ModulationLookup(offset: 0.3, bound: false, range: 0)))
    }

    @Test("Bound target animates, including the bound-but-inactive case")
    func boundAnimates() {
        #expect(KnobView.needsLiveHalo(ModulationLookup(offset: 0, bound: true, range: 0)))
        #expect(KnobView.needsLiveHalo(ModulationLookup(offset: 0.1, bound: true, range: 0.5)))
    }

    @Test("Engine lookup on an unbound target does not animate; binding flips it")
    @MainActor
    func engineLookupFollowsBindings() {
        let engine = SequencerEngine()
        let lookup = engine.modulationLookup(trackIndex: 0, kind: .gain)
        #expect(!KnobView.needsLiveHalo(lookup()))
        engine.lfos[0].bindings.append(
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain), depth: 0.5))
        #expect(KnobView.needsLiveHalo(lookup()))
    }
}
