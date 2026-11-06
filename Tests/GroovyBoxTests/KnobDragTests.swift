import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// D3: Option-drag on a bound knob changes the binding amount, not the knob.
@Suite("KnobDrag")
struct KnobDragTests {
    private static let ys: [Double] = [-400, -20, 0, 20, 400]

    private func amount(_ o: KnobDrag.Output) -> Double? {
        if case .amount(let a) = o { return a }
        return nil
    }

    @Test func plainDragMovesKnob() {
        let o = KnobDrag(startNorm: 0.5, option: false, amountStart: 0.2)
            .output(translationY: -20, sensitivity: 1)
        guard case .value(let n) = o else { Issue.record("expected .value"); return }
        #expect(abs(n - 0.6) < 1e-9)
    }

    @Test func optionDragOnBoundKnobNeverOutputsValue() {
        let d = KnobDrag(startNorm: 0.5, option: true, amountStart: 0.2)
        #expect(d.editsAmount)
        for y in Self.ys {
            #expect(amount(d.output(translationY: y, sensitivity: 1)) != nil, "y \(y)")
        }
        let a20 = amount(d.output(translationY: -20, sensitivity: 1)) ?? .nan
        #expect(abs(a20 - 0.3) < 1e-9)
        let a400 = amount(d.output(translationY: -400, sensitivity: 1)) ?? .nan
        #expect(abs(a400 - 1) < 1e-9)
    }

    @Test func optionDragOnUnboundKnobMovesKnob() {
        let d = KnobDrag(startNorm: 0.5, option: true, amountStart: nil)
        #expect(!d.editsAmount)
        guard case .value = d.output(translationY: -20, sensitivity: 1) else {
            Issue.record("expected .value"); return
        }
    }

    @Test @MainActor func lowestLFOWins() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 0, kind: .synth, param: "body_freq")
        engine.lfos[2].bindings.append(LFOBinding(target: target, amount: 0.5))
        engine.lfos[0].bindings.append(LFOBinding(target: target, amount: 0.3))
        let found = ModAmountEdit.binding(for: target, in: engine)
        #expect(found?.source == .lfo(0) && found?.index == 0)
        #expect(ModAmountEdit.setAmount(-0.4, target: target, in: engine))
        #expect(abs(engine.lfos[0].bindings[0].amount - -0.4) < 1e-9)
        #expect(abs(engine.lfos[2].bindings[0].amount - 0.5) < 1e-9)
    }

    @Test @MainActor func amountOnlyNotEnabledOrKnob() {
        let engine = SequencerEngine()
        let track = Const.tracks[2]
        let target = LFOTarget(trackIndex: 2, kind: .filterFreq)
        engine.lfos[1].bindings.append(LFOBinding(target: target, amount: 0.15, enabled: false))
        let fxBefore = engine.patternView.trackFX(track).filterFreq
        let paramsBefore = engine.patternView.params[track]

        let d = KnobDrag(startNorm: 0.5, option: true,
                         amountStart: ModAmountEdit.binding(for: target, in: engine).map {
                             engine.bindings(of: $0.source)[$0.index].amount
                         })
        if case .amount(let a) = d.output(translationY: -40, sensitivity: 1) {
            _ = ModAmountEdit.setAmount(a, target: target, in: engine)
        } else {
            Issue.record("expected .amount")
        }

        #expect(abs(engine.lfos[1].bindings[0].amount - 0.35) < 1e-9)
        #expect(engine.lfos[1].bindings[0].enabled == false)
        #expect(engine.patternView.trackFX(track).filterFreq == fxBefore)
        #expect(engine.patternView.params[track] == paramsBefore)
    }

    @Test func applyNeverSetsValueOnOptionDrag() {
        for option in [true, false] {
            let d = KnobDrag(startNorm: 0.5, option: option, amountStart: 0.2)
            var valueCalls = 0
            var amountCalls = 0
            for y in Self.ys {
                KnobDrag.apply(d.output(translationY: y, sensitivity: 1),
                               setValue: { _ in valueCalls += 1 },
                               setAmount: { _ in amountCalls += 1 })
            }
            if option {
                #expect(valueCalls == 0 && amountCalls == 5)
            } else {
                #expect(amountCalls == 0 && valueCalls == 5)
            }
        }
    }

    @Test @MainActor func sameKeyBindingAfterSwapIsEdited() {
        let engine = SequencerEngine()
        let track = Const.tracks[0]
        engine.patternView.setEngine(track: track, engine: PitchSweepDrum())
        let target = LFOTarget(trackIndex: 0, kind: .synth, param: "body_decay")
        engine.lfos[0].bindings = [LFOBinding(target: target, amount: 0.2)]
        let clickTarget = LFOTarget(trackIndex: 0, kind: .synth, param: "click_decay")
        engine.lfos[1].bindings = [LFOBinding(target: clickTarget, amount: 0.3)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[1].bindings[0].target.synthSlot >= 0)

        engine.patternView.setEngine(track: track, engine: ModalEngine())
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthEngine == ModalEngine().streamKind)

        let found = ModAmountEdit.binding(for: target, in: engine)
        #expect(found?.source == .lfo(0) && found?.index == 0)
        #expect(ModAmountEdit.setAmount(0.5, target: target, in: engine))
        #expect(abs(engine.lfos[0].bindings[0].amount - 0.5) < 1e-9)
        // click_decay: Modal has no such knob, so nothing can Option-drag it;
        // its binding is kept but inactive, and the edit above left it alone.
        #expect(ModalEngine().paramRanges["click_decay"] == nil)
        #expect(engine.lfos[1].bindings[0].target.synthSlot == -1)
        #expect(abs(engine.lfos[1].bindings[0].amount - 0.3) < 1e-9)
    }

    /// The edit reaches the audio side: one publish, and the adopted
    /// config carries the new amount.
    @Test @MainActor func setAmountPublishesConfig() {
        let engine = SequencerEngine()
        let target = LFOTarget(trackIndex: 2, kind: .filterFreq)
        let lfo = engine.lfos[1]
        lfo.bindings = [LFOBinding(target: target, amount: 0.15)]
        lfo.runtime.acquire()
        let publishes = lfo.runtime.publishCountForTesting
        #expect(ModAmountEdit.setAmount(-0.6, target: target, in: engine))
        #expect(lfo.runtime.publishCountForTesting == publishes + 1)
        #expect(lfo.runtime.acquire())
        let routes = lfo.runtime.current.pointee.routes
        #expect(routes.count == 1)
        #expect(abs((routes.first?.amount ?? 0) - -0.6) < 1e-9)
    }

    @Test @MainActor func unboundSetAmountFails() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: 1, kind: .gain), amount: 0.4)]
        let before = engine.lfos.map(\.bindings)
        #expect(!ModAmountEdit.setAmount(0.9, target: LFOTarget(trackIndex: 3, kind: .gain), in: engine))
        #expect(engine.lfos.map(\.bindings) == before)
    }
}
