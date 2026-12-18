import Testing
@testable import GroovyBox

@Suite("Modulation reach")
@MainActor
struct ModulationReachTests {
    static let t = LFOTarget(trackIndex: 0, kind: .filterFreq)

    static func lfo(_ p: LFOPolarity, _ amount: Double, enabled: Bool = true) -> LFO {
        let l = LFO(enabled: enabled)
        l.polarity = p
        l.bindings = [LFOBinding(target: t, amount: amount)]
        return l
    }

    @Test("bipolar reaches both sides by |amount|")
    func bipolar() {
        let r = ModulationLookup.reach(lfos: [Self.lfo(.bipolar, -0.2)]) { $0.target == Self.t }
        #expect(r.down == 0.2 && r.up == 0.2 && r.bound)
    }

    @Test("unipolar reaches one side by the sign of amount")
    func unipolar() {
        let up = ModulationLookup.reach(lfos: [Self.lfo(.unipolar, 0.3)]) { $0.target == Self.t }
        #expect(up.down == 0 && up.up == 0.3)
        let down = ModulationLookup.reach(lfos: [Self.lfo(.unipolar, -0.3)]) { $0.target == Self.t }
        #expect(down.down == 0.3 && down.up == 0)
    }

    @Test("mixed LFOs sum per side; disabled LFOs count as bound but add no reach")
    func mixed() {
        let r = ModulationLookup.reach(lfos: [Self.lfo(.bipolar, 0.1), Self.lfo(.unipolar, 0.3),
                                              Self.lfo(.unipolar, -0.5, enabled: false)]) { $0.target == Self.t }
        #expect(abs(r.down - 0.1) < 1e-12 && abs(r.up - 0.4) < 1e-12 && r.bound)
    }

    @Test("band bounds clamp to the knob range and vanish without reach")
    func band() {
        #expect(KnobView.bandBounds(base: 0.5, reachDown: 0, reachUp: 0) == nil)
        let b = KnobView.bandBounds(base: 0.9, reachDown: 0.2, reachUp: 0.3)!
        #expect(abs(b.lo - 0.7) < 1e-12 && b.hi == 1)
        let u = KnobView.bandBounds(base: 0.4, reachDown: 0, reachUp: 0.2)!
        #expect(u.lo == 0.4 && abs(u.hi - 0.6) < 1e-12)
    }
}
