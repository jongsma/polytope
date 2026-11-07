import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// 0.9.1 modulation on/off clarity (spec 2026-11-06-modulation-clarity-091):
/// the first binding switches its source on, and the models behind the
/// "doesn't fire" hint, the sidebar text, the halo style and the hit
/// picker cue.
@Suite("Modulation halo style")
@MainActor
struct ModulationHaloStyleTests {
    static let kick = 0
    static let snare = 1
    static let snareFilter = LFOTarget(trackIndex: 1, kind: .filterFreq)
    static let kickFilter = LFOTarget(trackIndex: 0, kind: .filterFreq)

    // MARK: - Halo

    @Test("the halo is inactive for bindings only on off sources, live once one can fire")
    func haloStyle() {
        let engine = SequencerEngine()
        let lookup = engine.modulationLookup(trackIndex: Self.snare, kind: .filterFreq)
        #expect(lookup()?.haloStyle == ModulationLookup.HaloStyle.none)

        engine.lfos[0].bindings = [LFOBinding(target: Self.snareFilter, amount: 0.3)]
        engine.envelopes[0].bindings = [LFOBinding(target: Self.snareFilter, amount: 0.3)]
        #expect(lookup()?.haloStyle == .inactive, "LFO off, envelope with TRIGGER None")
        #expect(KnobView.needsLiveHalo(lookup()) == false)

        engine.envelopes[0].source = .track(Self.kick)
        #expect(lookup()?.haloStyle == .live)
        #expect(KnobView.needsLiveHalo(lookup()))

        engine.envelopes[0].source = .none
        engine.lfos[0].enabled = true
        #expect(lookup()?.haloStyle == .live)

        // A muted binding on a live source keeps the live style (its faint look).
        engine.lfos[0].bindings[0].enabled = false
        #expect(lookup()?.haloStyle == .live)
        #expect(lookup().map(KnobView.haloOpacity) == 0.40)
    }

    @Test("the synth-knob halo also tells inactive from live")
    func haloStyleSynth() {
        let engine = SequencerEngine()
        let key = "body_freq"
        let target = LFOTarget(trackIndex: Self.kick, kind: .synth, param: key)
        let lookup = engine.modulationLookup(trackIndex: Self.kick, synthParam: key)
        engine.lfos[1].bindings = [LFOBinding(target: target, amount: 0.2)]
        #expect(lookup()?.haloStyle == .inactive)
        engine.lfos[1].enabled = true
        #expect(lookup()?.haloStyle == .live)
    }

    @Test("reach reports whether a matching binding sits on a source that can fire")
    func reachLive() {
        let lfo = LFO(enabled: false)
        lfo.bindings = [LFOBinding(target: Self.snareFilter, amount: 0.3)]
        let off = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.snareFilter }
        #expect(off.bound && !off.live)
        lfo.enabled = true
        let on = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.snareFilter }
        #expect(on.bound && on.live)
        let other = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.kickFilter }
        #expect(!other.bound && !other.live)
    }
}
