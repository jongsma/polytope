import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO amount and polarity")
struct LFOAmountPolarityTests {

    @Test("bipolar swings both ways around the knob")
    func bipolar() {
        let p = LFOPolarity.bipolar
        #expect(p.contribution(output: 1, amount: 0.3) == 0.3)
        #expect(p.contribution(output: -1, amount: 0.3) == -0.3)
        #expect(p.contribution(output: 0, amount: 0.3) == 0)
    }

    @Test("unipolar goes from the knob to knob + amount, either sign")
    func unipolar() {
        let p = LFOPolarity.unipolar
        #expect(p.contribution(output: -1, amount: 0.3) == 0)
        #expect(p.contribution(output: 1, amount: 0.3) == 0.3)
        #expect(p.contribution(output: 0, amount: 0.3) == 0.15)
        #expect(p.contribution(output: 1, amount: -0.3) == -0.3)
        #expect(p.contribution(output: -1, amount: -0.3) == 0)
    }

    @Test("unipolar stays on one side of the knob for every shape", arguments: LFOShape.allCases)
    func unipolarEveryShape(shape: LFOShape) {
        for amount in [0.4, -0.4] {
            let lfo = LFO(enabled: true, rateHz: 7, shape: shape)
            lfo.polarity = .unipolar
            lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .filterFreq), amount: amount)]
            let table = ModOffsetTable(trackCount: Const.tracks.count)
            for _ in 0..<2_000 {
                accumulateLFOs(lfos: [lfo], table: table, frameCount: 64, bpm: 120)
                let o = table.offset(track: 0, target: .filterFreq)
                if amount > 0 { #expect(o >= 0 && o <= amount + 1e-12, "\(shape) \(o)") }
                else { #expect(o <= 0 && o >= amount - 1e-12, "\(shape) \(o)") }
            }
        }
    }

    @Test("a new binding defaults to +0.15")
    func defaultAmount() {
        #expect(LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain)).amount == 0.15)
        #expect(LFOBinding.defaultAmount == 0.15)
    }

    @Test("amount and polarity round-trip; the old depth key still decodes")
    func persistence() throws {
        let b = LFOBinding(target: LFOTarget(trackIndex: 2, kind: .filterRes), amount: -0.4)
        let back = try JSONDecoder().decode(LFOBinding.self, from: JSONEncoder().encode(b))
        #expect(back.amount == -0.4 && back.target == b.target)
        let json = String(data: try JSONEncoder().encode(b), encoding: .utf8)!
        #expect(json.contains("\"amount\"") && !json.contains("\"depth\""))

        let legacy = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","target":{"trackIndex":1,"kind":"filterFreq"},"depth":0.8}"#
        #expect(try JSONDecoder().decode(LFOBinding.self, from: Data(legacy.utf8)).amount == 0.8)
        let bare = #"{"target":{"trackIndex":1,"kind":"filterFreq"}}"#
        #expect(try JSONDecoder().decode(LFOBinding.self, from: Data(bare.utf8)).amount == 0.15)

        let cfg = #"{"enabled":true,"rateHz":1,"shape":"sine","bindings":[]}"#
        #expect(try JSONDecoder().decode(LFOPersistedConfig.self, from: Data(cfg.utf8)).polarity == nil)
    }

    @Test("polarity survives a preset round trip into a fresh engine")
    @MainActor
    func presetRoundTrip() throws {
        let engine = SequencerEngine()
        engine.lfos[1].polarity = .unipolar
        engine.lfos[1].bindings = [LFOBinding(target: LFOTarget(trackIndex: 0, kind: .gain), amount: 0.25)]
        let preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
        let back = try GroovyPreset.decode(from: preset.encode())
        let other = SequencerEngine()
        SessionPersistence.applyLFOs(from: back, to: other)
        #expect(other.lfos[1].polarity == .unipolar)
        #expect(other.lfos[0].polarity == .bipolar)
        #expect(other.lfos[1].bindings.first?.amount == 0.25)
    }
}
