import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Envelopes triggered by selected hits (batch feedback 2, Task 3): the
/// model, persistence, the C++ step masks and the ENV event's step.
@Suite("Selected-hit triggers")
@MainActor
struct SelectedHitTriggerTests {
    static let snare = EnvelopeTriggerTests.snare
    static let kick = EnvelopeTriggerTests.kick
    static let bass = EnvelopeTriggerTests.bass

    static func hit(_ t: Int, _ s: Int) -> EnvelopeHit { EnvelopeHit(track: t, step: s) }

    /// Indices where `l` rises from 0 (or starts above 0).
    static func rises(_ l: [Float]) -> [Int] {
        l.indices.filter { l[$0] > 0 && ($0 == 0 || l[$0 - 1] == 0) }
    }

    // MARK: - C++ bank

    @Test("the C bank fires on the mask's step only")
    func cBankFiresOnMaskOnly() {
        let core = EnvelopeCoreTests.Core()
        var a = EnvelopeCoreTests.config(trigger: -1, gate: 16)
        a.setStepMask(1 << 2, pattern: 0, track: Self.snare)
        var b = EnvelopeCoreTests.config(trigger: -1, gate: 16)
        b.setStepMask(1 << 2, pattern: 0, track: Self.kick)
        core.publish([a, b])
        func ev(_ track: Int, step: Int32, at: Int32, vel: Float) -> GDSPEvent {
            GDSPEvent(type: Int32(GDSP_EVENT_ENV), track: Int32(track), offset: at, noteIndex: step,
                      velocity: vel, gain: Float(EnvelopeCoreTests.S), pan: 0, panRole: 0, stemB: 0)
        }
        let events = [ev(Self.snare, step: 0, at: 10, vel: 1), ev(Self.snare, step: 2, at: 100, vel: 0.5),
                      ev(Self.kick, step: 2, at: 200, vel: 1)]
        gdsp_env_process(core.h, events, Int32(events.count), 512)
        let l0 = Array(UnsafeBufferPointer(start: gdsp_env_levels(core.h, 0)!, count: 512))
        let l1 = Array(UnsafeBufferPointer(start: gdsp_env_levels(core.h, 1)!, count: 512))
        #expect(l0[0..<100].allSatisfy { $0 == 0 }, "no fire on step 0")
        #expect(l0[100] == 0.5)
        #expect((101..<512).allSatisfy { l0[$0] <= l0[$0 - 1] }, "no restart at 200")
        #expect(Self.rises(l1) == [200], "the kick-masked envelope starts exactly at 200")
        #expect(l1[200] == 1)
    }

    // MARK: - Live renders

    @Test("an envelope fires on exactly its selected hits: sample-exact, velocity, muted, deferred")
    func firesOnExactlySelectedHits() throws {
        let r = EnvelopeRig { pv in
            pv.bpm = 120
            pv.setGroove("Shuffle")
            pv.setLength(6, for: "snare")
            pv.setLength(35, for: "kick")
            for s in [0, 2] { pv.setStep(track: "snare", step: s, active: true) }
            for s in [1, 5] { pv.setStep(track: "kick", step: s, active: true) }
            pv.setVelocity(track: "snare", step: 2, velocity: 0.7)
            pv.setVelocity(track: "kick", step: 5, velocity: 0.4)
            pv.setMuted(track: "kick", muted: true)
        }
        let env = r.engine.envelopes[0]
        TriggerEnvelope.batch([env]) {
            env.selectedHits = [Self.hit(Self.snare, 2), Self.hit(Self.kick, 5)]
            env.source = .selectedHits
            env.attackMs = 0
            env.gateSteps = 1
            env.decayMs = 1
        }
        let p = r.engine.renderedPatternForTesting
        #expect(p.publishedMasterLength == 35)
        #expect(p.tracks[Self.snare].resetAtMaster == false, "keep running")
        let S = r.rig.stepSamples
        let off = p.grooveOffsetSamples
        #expect(off[1] > 128, "the shuffle offset is longer than a block, so odd hits defer")
        let total = 80 * S
        var kickEnergy: Float = 0
        let l = r.renderBlocks((total + 127) / 128, frames: 128, after: { _ in
            let out = r.engine.streaming.output(track: Self.kick, channel: 0)
            for i in 0..<128 { kickEnergy += abs(out[i]) }
        })
        #expect(r.audible)
        #expect(kickEnergy == 0, "the muted kick is silent")
        var expected: [(at: Int, vel: Float)] = []
        for e in 0...81 {
            if e % 6 == 2 { expected.append((e * S + off[e % 64], 0.7)) }
            if e % 35 == 5 { expected.append((e * S + off[e % 64], 0.4)) }
        }
        // The rendered span (blocks round it up past 80 steps).
        expected = expected.filter { $0.at < l[0].count }.sorted { $0.at < $1.at }
        #expect(expected.count >= 16)
        let got = Self.rises(l[0])
        #expect(got == expected.map(\.at))
        for x in expected where x.at < l[0].count {
            #expect(l[0][x.at] == x.vel, "level at \(x.at)")
        }
        #expect(off[5] > 0, "the kick's selected hit (odd step) is grooved")
    }

    @Test("a selection with no hit there, or past the length, fires nothing")
    func selectionWithoutHitDoesNotFire() {
        let r = EnvelopeRig { pv in
            pv.setGroove("Straight")
            pv.setLength(16, for: "snare")
            for s in [0, 2] { pv.setStep(track: "snare", step: s, active: true) }
        }
        let env = r.engine.envelopes[0]
        TriggerEnvelope.batch([env]) {
            env.selectedHits = [Self.hit(Self.snare, 3), Self.hit(Self.snare, 40)]
            env.source = .selectedHits
        }
        let S = r.rig.stepSamples
        let l = r.renderBlocks(32 * S / 512 + 1, frames: 512)
        #expect(r.audible)
        #expect(l[0].allSatisfy { $0 == 0 })
    }

    // MARK: - Publish

    @Test("selected hits publish step masks, trigger -1 and the trigger mask")
    func publishesMasksAndTriggerMask() {
        let engine = SequencerEngine()
        let env = engine.envelopes[0]
        TriggerEnvelope.batch([env]) {
            env.selectedHits = [Self.hit(Self.kick, 0), Self.hit(Self.kick, 63), Self.hit(Self.bass, 4)]
            env.source = .selectedHits
        }
        let c = engine.streaming.lastEnvelopes[0]
        #expect(c.trigger == -1)
        #expect(c.stepMask(pattern: 0, track: Self.kick) == 1 | (UInt64(1) << 63))
        #expect(c.stepMask(pattern: 0, track: Self.bass) == 1 << 4)
        #expect(c.stepMask(pattern: 0, track: Self.snare) == 0)
        #expect(c.hasTrigger)
        let mask = engine.streaming.envelopeTriggerMask
        #expect(mask == (Int32(1) << Int32(Self.kick)) | (Int32(1) << Int32(Self.bass)))
        env.source = .track(Self.snare)
        let t = engine.streaming.lastEnvelopes[0]
        #expect(t.trigger == Int32(Self.snare))
        #expect((0..<Int(GDSP_MAX_TRACKS)).allSatisfy { t.stepMask(pattern: 0, track: $0) == 0 })
        #expect(engine.streaming.envelopeTriggerMask == Int32(1) << Int32(Self.snare))
        #expect(env.selectedHits.count == 3, "the selection stays stored")
    }

    // MARK: - Persistence

    @Test("selections persist through presets and the session")
    func selectionsPersist() throws {
        let src = SequencerEngine()
        let hits: Set<EnvelopeHit> = [Self.hit(Self.kick, 0), Self.hit(Self.snare, 7), Self.hit(Self.bass, 63)]
        src.envelopes[0].selectedHits = hits
        src.envelopes[0].source = .selectedHits
        src.envelopes[2].selectedHits = [Self.hit(Self.snare, 4)]
        src.envelopes[2].source = .track(Self.kick)
        let preset = GroovyPreset.from(patternView: src.patternView, engine: src)
        let back = try GroovyPreset.decode(from: preset.encode())
        let dst = SequencerEngine()
        SessionPersistence.applyLoaded(back, to: dst, limiterCeiling: nil)
        #expect(dst.envelopes[0].source == .selectedHits)
        #expect(dst.envelopes[0].selectedHits == hits)
        #expect(dst.envelopes[2].source == .track(Self.kick))
        #expect(dst.envelopes[2].selectedHits == [Self.hit(Self.snare, 4)])
        #expect(dst.persistedEnvelopeConfigs() == src.persistedEnvelopeConfigs())
        #expect(dst.envelopes[1].source == .none && dst.envelopes[1].selectedHits.isEmpty)
        let object = try TriggerEnvelopeModelTests.json(preset)
        let envs = try #require(object["envelopes"] as? [[String: Any]])
        #expect(envs[0]["triggerHits"] as? Bool == true)
        #expect(envs[0]["trigger"] == nil)
        #expect(envs[1]["triggerHits"] == nil && envs[1]["hits"] == nil, "unused keys are omitted")
        #expect(envs[2]["triggerHits"] == nil && envs[2]["trigger"] as? Int == Self.kick)
    }

    @Test("an old preset round-trips byte for byte, without the new keys")
    func oldPresetRoundTripsUnchanged() throws {
        let data = Data(FactoryPreset.fourOnTheFloor.json.utf8)
        let once = try GroovyPreset.decode(from: data).encode()
        let twice = try GroovyPreset.decode(from: once).encode()
        #expect(once == twice)
        let text = try #require(String(data: once, encoding: .utf8))
        #expect(!text.contains("triggerHits") && !text.contains("\"hits\""))
        // A preset holding a track-triggered envelope (no selections)
        // round-trips byte for byte and writes no new keys.
        let engine = SequencerEngine()
        engine.envelopes[1].trigger = Self.kick
        engine.envelopes[1].bindings = [LFOBinding(target: LFOTarget(trackIndex: Self.bass, kind: .filterFreq),
                                                   amount: 0.4)]
        let fresh = try GroovyPreset.from(patternView: engine.patternView, engine: engine).encode()
        let freshText = try #require(String(data: fresh, encoding: .utf8))
        #expect(!freshText.contains("triggerHits") && !freshText.contains("\"hits\""))
        let freshTwice = try GroovyPreset.decode(from: fresh).encode()
        #expect(freshTwice == fresh)
        let reloaded = try GroovyPreset.decode(from: freshTwice)
        #expect(reloaded.envelopes?[1].trigger == Self.kick)
        #expect(reloaded.envelopes?[1].triggerHits == nil && reloaded.envelopes?[1].hits == nil)
        // A config without the new keys decodes as before.
        let none = try JSONDecoder().decode(EnvelopePersistedConfig.self, from: Data(#"{"attackMs": 5}"#.utf8))
        #expect(none.triggerHits == nil && none.hits == nil)
        let a = TriggerEnvelope()
        a.apply(none)
        #expect(a.source == .none)
        let track = try JSONDecoder().decode(EnvelopePersistedConfig.self, from: Data(#"{"trigger": 1}"#.utf8))
        let b = TriggerEnvelope()
        b.apply(track)
        #expect(b.source == .track(1))
    }

    @Test("one bad hit entry drops only itself")
    func badHitEntryDropsOnlyItself() throws {
        let json = #"{"triggerHits": true, "hits": [{"track": 0, "step": 1}, {"track": "x"}, {"step": 3}, {"track": 1, "step": 2}]}"#
        let c = try JSONDecoder().decode(EnvelopePersistedConfig.self, from: Data(json.utf8))
        #expect(c.hits == [Self.hit(0, 1), Self.hit(1, 2)])
        let env = TriggerEnvelope()
        env.apply(c)
        #expect(env.source == .selectedHits)
        #expect(env.selectedHits == [Self.hit(0, 1), Self.hit(1, 2)])
        let notArray = try JSONDecoder().decode(EnvelopePersistedConfig.self, from: Data(#"{"hits": 5}"#.utf8))
        #expect(notArray.hits == nil)
    }

    @Test("New Session clears every selection")
    func newSessionClearsSelections() {
        let engine = SequencerEngine()
        for env in engine.envelopes {
            env.selectedHits = [Self.hit(Self.kick, 0)]
            env.source = .selectedHits
        }
        engine.newSession(preferences: Preferences.makeForTesting(suiteName: "SelectedHitTriggerTests.new"))
        #expect(engine.envelopes.allSatisfy { $0.selectedHits.isEmpty && $0.source == .none })
        #expect(engine.persistedEnvelopeConfigs() == EnvelopePersistedConfig.defaults())
    }

    // MARK: - Toggling and counts

    @Test("toggling adds only hits within the length and always removes")
    func toggleOnlyOnHits() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        pv.clearAll()
        pv.setLength(16, for: "snare")
        for s in [2, 10] { pv.setStep(track: "snare", step: s, active: true) }
        let env = engine.envelopes[0]
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 3) == false, "off step")
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 20) == false, "past the length")
        #expect(env.selectedHits.isEmpty)
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 2) == true)
        #expect(env.selectedHits == [Self.hit(Self.snare, 2)])
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 2) == true)
        #expect(env.selectedHits.isEmpty)
        // A stored selection whose step was turned off is removed.
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 2) == true)
        pv.setStep(track: "snare", step: 2, active: false)
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 2) == true)
        #expect(env.selectedHits.isEmpty)
        // ...and one past a shortened length.
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 10) == true)
        pv.setLength(8, for: "snare")
        #expect(engine.toggleSelectedHit(envelope: 0, track: Self.snare, step: 10) == true)
        #expect(env.selectedHits.isEmpty)
        #expect(engine.toggleSelectedHit(envelope: 9, track: Self.snare, step: 2) == false, "bad envelope")
    }

    @Test("the hit count uses the dots' predicate")
    func hitCountUsesDotPredicate() {
        let engine = SequencerEngine()
        let pv = engine.patternView
        pv.clearAll()
        pv.setLength(16, for: "snare")
        pv.setStep(track: "snare", step: 2, active: true)
        let env = engine.envelopes[0]
        env.selectedHits = [Self.hit(Self.snare, 2), Self.hit(Self.snare, 3), Self.hit(Self.snare, 40)]
        env.source = .selectedHits
        #expect(env.playableHitCount(in: pv, pattern: 0) == 1)
        #expect(env.playableHitsPerTrack(in: pv.pending, pattern: 0) == [EnvelopeTrackHits(track: Self.snare, count: 1)])
        #expect(EnvelopeTriggerText.customHitsSummary(source: env.source, hits: env.playableHitsPerTrack(in: pv.pending, pattern: 0)) { _ in "X" }
                == "Custom hits: X (1)")
    }

    @Test("trigger status and menu texts")
    func triggerTexts() {
        let name: (Int) -> String = { $0 == Self.snare ? "Snare" : "T\($0)" }
        let picks = [EnvelopeTrackHits(track: Self.snare, count: 1), EnvelopeTrackHits(track: 5, count: 3)]
        #expect(EnvelopeTriggerText.status(source: .none, hits: [], displayName: name) == "no trigger")
        #expect(EnvelopeTriggerText.status(source: .track(Self.snare), hits: [], displayName: name) == "Snare")
        #expect(EnvelopeTriggerText.status(source: .selectedHits, hits: picks, displayName: name) == "Custom: Snare, T5")
        #expect(EnvelopeTriggerText.status(source: .selectedHits, hits: [], displayName: name) == "Custom: none")
        #expect(EnvelopeTriggerText.menuLabel(source: .none, displayName: name) == "None")
        #expect(EnvelopeTriggerText.menuLabel(source: .track(Self.snare), displayName: name) == "Snare")
        #expect(EnvelopeTriggerText.menuLabel(source: .selectedHits, displayName: name) == "Custom hits")
    }

    @Test("the model drops hits off the grid and keeps out-of-range tracks out of source")
    func modelValidation() {
        let env = TriggerEnvelope()
        env.selectedHits = [Self.hit(0, 64), Self.hit(-1, 0), Self.hit(9, 0), Self.hit(0, 63)]
        #expect(env.selectedHits == [Self.hit(0, 63)])
        env.source = .track(9)
        #expect(env.source == .none)
        #expect(!env.isActive)
        env.source = .selectedHits
        #expect(env.isActive)
        env.selectedHits = []
        #expect(!env.isActive)
        env.trigger = 2
        #expect(env.source == .track(2) && env.isActive)
        env.trigger = nil
        #expect(env.source == .none)
    }
}
