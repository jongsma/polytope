import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The trigger envelope model: defaults, clamping, presets and the unsaved
/// check (trigger envelopes plan, Task 1).
@Suite("Trigger envelope model")
@MainActor
struct TriggerEnvelopeModelTests {
    static let kick = Const.tracks.firstIndex(of: "kick")!
    static let bass = Const.tracks.firstIndex(of: "bass")!

    /// The bass engine's Tune key (a `.synth` LFO target).
    static func bassTuneKey(_ engine: SequencerEngine) throws -> String {
        let synth = engine.patternView.pending.tracks[bass].engine
        let keys = try #require(StreamedEngines.targetKeys(for: synth))
        return try #require(keys.first { $0.hasSuffix("_tune") })
    }

    @Test("a new envelope matches the spec defaults")
    func defaultsMatchSpec() {
        let e = TriggerEnvelope()
        #expect(e.trigger == nil)
        #expect(e.attackMs == 0)
        #expect(e.decayMs == 200)
        #expect(e.sustain == 0)
        #expect(e.releaseMs == 100)
        #expect(e.gateSteps == 1)
        #expect(e.curve == 0)
        #expect(e.bindings.isEmpty)
    }

    @Test("every field clamps to its range")
    func fieldsClamp() {
        let e = TriggerEnvelope()
        e.attackMs = 5000
        #expect(e.attackMs == 2000)
        e.decayMs = 0
        #expect(e.decayMs == 1)
        e.releaseMs = 9000
        #expect(e.releaseMs == 4000)
        e.sustain = 1.5
        #expect(e.sustain == 1)
        e.gateSteps = 0
        #expect(e.gateSteps == 1)
        e.gateSteps = 40
        #expect(e.gateSteps == 16)
        e.curve = -3
        #expect(e.curve == -1)
        e.trigger = 17
        #expect(e.trigger == nil)
    }

    /// ENV 2 triggered by the kick, with a bass filter FREQ binding and a
    /// bass Tune binding.
    static func configure(_ engine: SequencerEngine) throws {
        let tune = try bassTuneKey(engine)
        let env = engine.envelopes[1]
        env.trigger = kick
        env.attackMs = 12
        env.decayMs = 340
        env.sustain = 0.4
        env.releaseMs = 80
        env.gateSteps = 3
        env.curve = 0.5
        env.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: bass, kind: .filterFreq), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: bass, kind: .synth, param: tune), amount: -0.25),
        ]
        engine.resolveSynthSlots()
    }

    @Test("envelopes survive a save and load")
    func roundTrip() throws {
        let src = SequencerEngine()
        try Self.configure(src)
        let preset = GroovyPreset.from(patternView: src.patternView, engine: src)
        let back = try GroovyPreset.decode(from: preset.encode())
        let dst = SequencerEngine()
        SessionPersistence.applyLoaded(back, to: dst, limiterCeiling: nil)
        #expect(dst.persistedEnvelopeConfigs() == src.persistedEnvelopeConfigs())
        #expect(dst.envelopes[1].bindings.map(\.id) == src.envelopes[1].bindings.map(\.id))
        #expect(dst.envelopes[1].trigger == Self.kick)
        #expect(dst.envelopes[1].gateSteps == 3)
    }

    /// The preset's JSON object, for hand edits.
    static func json(_ preset: GroovyPreset) throws -> [String: Any] {
        let data = try preset.encode()
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func decode(_ object: [String: Any]) throws -> GroovyPreset {
        try GroovyPreset.decode(from: JSONSerialization.data(withJSONObject: object))
    }

    @Test("a file without envelopes loads all four off, not the previous ones")
    func oldFileResetsEnvelopes() throws {
        let engine = SequencerEngine()
        engine.envelopes[0].trigger = Self.kick
        engine.envelopes[0].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .gain))]
        var object = try Self.json(GroovyPreset.from(patternView: SequencerEngine().patternView,
                                                     engine: SequencerEngine()))
        object.removeValue(forKey: "envelopes")
        let old = try Self.decode(object)
        #expect(old.envelopes == nil)
        SessionPersistence.applyLoaded(old, to: engine, limiterCeiling: nil)
        #expect(engine.persistedEnvelopeConfigs() == EnvelopePersistedConfig.defaults())
    }

    @Test("a binding with an unknown target is dropped, the rest load")
    func unknownBindingDropped() throws {
        let src = SequencerEngine()
        try Self.configure(src)
        var object = try Self.json(GroovyPreset.from(patternView: src.patternView, engine: src))
        var envs = try #require(object["envelopes"] as? [[String: Any]])
        var bindings = try #require(envs[1]["bindings"] as? [[String: Any]])
        var bad = bindings[0]
        var target = try #require(bad["target"] as? [String: Any])
        target["kind"] = "nonsense"
        bad["target"] = target
        bad["id"] = UUID().uuidString
        bindings.insert(bad, at: 1)
        envs[1]["bindings"] = bindings
        // A missing field takes the default.
        envs[2].removeValue(forKey: "decayMs")
        object["envelopes"] = envs
        let preset = try Self.decode(object)
        let loaded = try #require(preset.envelopes)
        #expect(loaded[1].bindings.count == 2)
        #expect(loaded[1].bindings.map(\.id) == src.envelopes[1].bindings.map(\.id))
        #expect(loaded[1].attackMs == 12)
        #expect(loaded[2].decayMs == 200)
    }

    @Test("a loaded Sound binding resolves its slot on the bass engine")
    func synthBindingResolves() throws {
        let src = SequencerEngine()
        try Self.configure(src)
        let back = try GroovyPreset.decode(from: GroovyPreset.from(patternView: src.patternView,
                                                                   engine: src).encode())
        let dst = SequencerEngine()
        SessionPersistence.applyLoaded(back, to: dst, limiterCeiling: nil)
        let b = try #require(dst.envelopes[1].bindings.first { $0.target.kind == .synth })
        #expect(b.target.synthSlot >= 0)
        #expect(b.target.synthEngine == dst.patternView.pending.tracks[Self.bass].engine.streamKind)
    }

    @Test("an envelope edit marks the session unsaved")
    func envelopeEditMarksUnsaved() {
        let engine = SequencerEngine()
        engine.markPresetBaseline()
        #expect(!engine.hasUnsavedChanges)
        engine.envelopes[0].decayMs = 300
        #expect(engine.hasUnsavedChanges)
    }

    @Test("a batch of writes across envelopes publishes once")
    func batchPublishesOnce() {
        let envs = (0..<4).map { _ in TriggerEnvelope() }
        var count = 0
        for e in envs { e.onChange = { count += 1 } }
        envs[0].decayMs = 10
        #expect(count == 1)
        count = 0
        TriggerEnvelope.batch(envs) {
            envs[0].attackMs = 5
            envs[0].sustain = 0.2
            envs[1].trigger = 2
            envs[1].gateSteps = 4
            envs[3].curve = 0.5
            envs[3].releaseMs = 50
        }
        #expect(count == 1)
        count = 0
        TriggerEnvelope.batch(envs) {}
        #expect(count == 0, "a batch that writes nothing does not publish")
    }
}
