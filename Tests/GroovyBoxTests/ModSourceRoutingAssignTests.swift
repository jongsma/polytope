import Testing
import Foundation
import SwiftUI
@testable import GroovyBox
import GroovyDSP

/// Assign mode and the Option-drag amount edit by source (LFO or ENV,
/// plan ruling 17).
@Suite("Routing: assign by modulation source")
@MainActor
struct ModSourceRoutingAssignTests {
    static let bass = Const.tracks.firstIndex(of: "bass")!
    static let snare = Const.tracks.firstIndex(of: "snare")!

    @Test("begin(.env) binds the clicked knob on that envelope")
    func beginEnvAssignsToEnvelope() {
        let engine = SequencerEngine()
        #expect(!engine.patternView.trackFX("bass").filterOn)
        engine.modAssign.begin(.env(1))
        #expect(engine.modAssign.isAssigning)
        let target = LFOTarget(trackIndex: Self.bass, kind: .filterFreq)
        engine.modAssign.commit(target: target, on: engine)
        #expect(engine.envelopes[1].bindings.map(\.target) == [target])
        #expect(engine.envelopes[1].bindings[0].amount == LFOBinding.defaultAmount)
        #expect(engine.lfos.allSatisfy { $0.bindings.isEmpty })
        #expect([0, 2, 3].allSatisfy { engine.envelopes[$0].bindings.isEmpty })
        #expect(engine.patternView.trackFX("bass").filterOn, "the bound filter is switched on")
        #expect(engine.modAssign.assigning == nil)
        // It reached the audio side.
        #expect(engine.streaming.lastEnvelopes[1].routeCount == 1)
    }

    @Test("an envelope takes at most four bindings")
    func envCapIsFour() {
        let engine = SequencerEngine()
        let kinds: [ModTarget] = [.filterFreq, .filterRes, .gain, .pan, .dlMix]
        for k in kinds {
            engine.modAssign.begin(.env(0))
            engine.modAssign.commit(target: LFOTarget(trackIndex: Self.bass, kind: k), on: engine)
        }
        #expect(engine.envelopes[0].bindings.count == TriggerEnvelope.maxBindings)
        #expect(TriggerEnvelope.maxBindings == 4)
        #expect(!engine.envelopes[0].bindings.contains { $0.target.kind == .dlMix })
        engine.modAssign.begin(.env(0))
        #expect(!engine.modAssign.setAmount(0.3, target: LFOTarget(trackIndex: Self.bass, kind: .dlMix), on: engine))
    }

    @Test("an assign drag switches a muted envelope binding back on")
    func setAmountRebindsMutedEnvBinding() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: Self.bass, kind: .gain)
        engine.envelopes[2].bindings = [LFOBinding(target: target, amount: 0.1, enabled: false)]
        engine.modAssign.begin(.env(2))
        #expect(engine.modAssign.amount(for: target, on: engine) == 0.1)
        #expect(engine.modAssign.setAmount(-0.5, target: target, on: engine))
        #expect(engine.envelopes[2].bindings.count == 1)
        #expect(engine.envelopes[2].bindings[0].enabled)
        #expect(engine.envelopes[2].bindings[0].amount == -0.5)
        engine.modAssign.finishDrag()
        #expect(engine.modAssign.assigning == nil)
    }

    @Test("bound-to-assigning is per source")
    func isBoundToAssigningPerSource() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: Self.bass, kind: .filterFreq)
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0.2)]
        engine.modAssign.begin(.env(0))
        #expect(!engine.modAssign.isBoundToAssigning(target, on: engine))
        engine.modAssign.begin(.lfo(0))
        #expect(engine.modAssign.isBoundToAssigning(target, on: engine))
        engine.envelopes[0].bindings = [LFOBinding(target: target, amount: 0.2)]
        engine.modAssign.begin(.env(0))
        #expect(engine.modAssign.isBoundToAssigning(target, on: engine))
        engine.modAssign.begin(.env(1))
        #expect(!engine.modAssign.isBoundToAssigning(target, on: engine))
    }

    @Test("Option-drag edits the lowest LFO first, then the lowest envelope")
    func optionDragPrefersLowestLFOThenEnv() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: Self.bass, kind: .filterFreq)
        engine.envelopes[1].bindings = [LFOBinding(target: target, amount: 0.4)]
        engine.lfos[2].bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain), amount: 0.1),
                                   LFOBinding(target: target, amount: 0.3)]
        let found = ModAmountEdit.binding(for: target, in: engine)
        #expect(found?.source == .lfo(2) && found?.index == 1)

        let engine2 = SequencerEngine()
        engine2.envelopes[1].bindings = [LFOBinding(target: target, amount: 0.4)]
        engine2.envelopes[0].bindings = [LFOBinding(target: target, amount: 0.2)]
        let found2 = ModAmountEdit.binding(for: target, in: engine2)
        #expect(found2?.source == .env(0) && found2?.index == 0)
        #expect(ModAmountEdit.setAmount(-0.7, target: target, in: engine2))
        #expect(engine2.envelopes[0].bindings[0].amount == -0.7)
        #expect(engine2.envelopes[1].bindings[0].amount == 0.4)
        #expect(engine2.streaming.lastEnvelopes[0].routes.0.amount == -0.7)
    }

    @Test("assigning a Sound knob to an envelope resolves its slot")
    func bindingResolvesSynthSlotForEnv() throws {
        let engine = SequencerEngine()
        let synth = engine.patternView.pending.tracks[Self.bass].engine
        let key = try #require(StreamedEngines.targetKeys(for: synth)?.first { $0.hasSuffix("_tune") })
        engine.modAssign.begin(.env(3))
        engine.modAssign.commit(target: LFOTarget(trackIndex: Self.bass, kind: .synth, param: key), on: engine)
        let b = try #require(engine.envelopes[3].bindings.first)
        #expect(b.target.synthSlot >= 0)
        #expect(b.target.synthEngine == synth.streamKind)
        let c = engine.streaming.lastEnvelopes[3]
        #expect(c.routeCount == 1)
        #expect(c.routes.0.dest == Int32(GDSP_ENV_DEST_SYNTH))
        #expect(Int(c.routes.0.slot) == b.target.synthSlot)
    }

    /// A binding row edit (kind, track) writes the target and then
    /// resolves the synth slot: one publish, made with the slot resolved.
    @Test("a binding row edit publishes once, with the slot resolved")
    func bindingRowEditPublishesOnce() throws {
        let engine = SequencerEngine()
        let lfo = engine.lfos[0]
        let synth = engine.patternView.pending.tracks[Self.bass].engine
        let key = try #require(StreamedEngines.targetKeys(for: synth)?.first { $0.hasSuffix("_tune") })
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq), amount: 0.5)]
        let bindings = Binding(get: { lfo.bindings }, set: { lfo.bindings = $0 })

        var before = lfo.debugPublishCount
        ModBindingList.setKind(.synth, param: key, at: 0, bindings: bindings, engine: engine)
        #expect(lfo.debugPublishCount - before == 1)
        #expect(lfo.bindings[0].target.synthSlot >= 0)
        #expect(lfo.config.routes.first?.synthSlot == lfo.bindings[0].target.synthSlot)

        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq), amount: 0.5)]
        before = lfo.debugPublishCount
        ModBindingList.setTrack(Self.snare, at: 0, bindings: bindings, engine: engine)
        #expect(lfo.debugPublishCount - before == 1)
        #expect(lfo.bindings[0].target.trackIndex == Self.snare)
    }

    @Test("source titles and order")
    func titles() {
        #expect(ModSource.env(2).title == "ENV 3")
        #expect(ModSource.lfo(0).title == "LFO 1")
        #expect(ModSource.all == [.lfo(0), .lfo(1), .lfo(2), .lfo(3), .env(0), .env(1), .env(2), .env(3)])
    }
}
