import Testing
@testable import GroovyBox

@Suite("KnobView live halo gate")
@MainActor
struct KnobHaloTests {
    @Test("No lookup result: knob stays static")
    func nilLookupIsStatic() {
        #expect(!KnobView.needsLiveHalo(nil))
    }

    @Test("Unbound target: knob stays static even with a stale offset")
    func unboundIsStatic() {
        #expect(!KnobView.needsLiveHalo(ModulationLookup(offset: 0, bound: false)))
        #expect(!KnobView.needsLiveHalo(ModulationLookup(offset: 0.3, bound: false, reachDown: 0, reachUp: 0)))
    }

    @Test("Bound target animates, including the bound-but-inactive case")
    func boundAnimates() {
        #expect(KnobView.needsLiveHalo(ModulationLookup(offset: 0, bound: true, reachDown: 0, reachUp: 0)))
        #expect(KnobView.needsLiveHalo(ModulationLookup(offset: 0.1, bound: true, reachDown: 0.5, reachUp: 0.5)))
    }

    @Test("Halo opacity follows reach, not the live offset")
    func haloOpacityFollowsReach() {
        #expect(KnobView.haloOpacity(ModulationLookup(offset: 0, bound: true, reachDown: 0, reachUp: 0)) == 0.40)
        #expect(KnobView.haloOpacity(ModulationLookup(offset: 0, bound: true, reachDown: 0, reachUp: 0.3)) == 0.85)
        #expect(KnobView.haloOpacity(ModulationLookup(offset: 0.2, bound: true, reachDown: 0.1, reachUp: 0.1)) == 0.85)
    }

    @Test("Engine lookup on an unbound target does not animate; a binding on a running LFO flips it")
    @MainActor
    func engineLookupFollowsBindings() {
        let engine = SequencerEngine()
        let lookup = engine.modulationLookup(trackIndex: 0, kind: .gain)
        #expect(!KnobView.needsLiveHalo(lookup()))
        engine.lfos[0].bindings.append(
            LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain), amount: 0.5))
        // Bound to an LFO that is off: the static quiet ring (0.9.1).
        #expect(!KnobView.needsLiveHalo(lookup()))
        #expect(lookup()?.haloStyle == .inactive)
        engine.lfos[0].enabled = true
        #expect(KnobView.needsLiveHalo(lookup()))
    }

    // MARK: halo arc anchor, start dot, focus ring

    @Test("Halo trim spans base to modulated value")
    func haloTrim() {
        let up = KnobView.haloArcTrim(base: 0.5, offset: 0.2)
        #expect(abs(up.from - (0.15 + 0.5 * 0.7)) < 1e-9)
        #expect(abs(up.to - (0.15 + 0.7 * 0.7)) < 1e-9)
        let down = KnobView.haloArcTrim(base: 0.5, offset: -0.2)
        #expect(abs(down.from - (0.15 + 0.3 * 0.7)) < 1e-9)
        #expect(abs(down.to - (0.15 + 0.5 * 0.7)) < 1e-9)
        let zero = KnobView.haloArcTrim(base: 0.5, offset: 0)
        #expect(zero.from == zero.to)
        let hi = KnobView.haloArcTrim(base: 0.9, offset: 0.5)
        #expect(abs(hi.to - 0.85) < 1e-9)
        let lo = KnobView.haloArcTrim(base: 0.1, offset: -0.5)
        #expect(abs(lo.from - 0.15) < 1e-9)
    }

    @Test("Halo point lands where the value arc does")
    func haloPoint() {
        let mid = KnobView.haloPoint(fraction: 0.5, radius: 36)
        #expect(abs(mid.x) < 1e-6)
        #expect(abs(mid.y + 36) < 1e-6)
        let minP = KnobView.haloPoint(fraction: 0.15, radius: 36)
        #expect(minP.x < 0 && minP.y > 0)
        let maxP = KnobView.haloPoint(fraction: 0.85, radius: 36)
        #expect(maxP.x > 0 && maxP.y > 0)
    }

    @Test("Focus ring grows to enclose the halo when bound")
    func focusRingSide() {
        #expect(KnobView.focusRingSide(bound: false) < KnobView.focusRingSide(bound: true))
        #expect(KnobView.focusRingSide(bound: true) >= 72 + 2 * 5)
    }
}
