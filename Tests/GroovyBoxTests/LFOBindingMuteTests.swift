import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// A binding switched off keeps its target and amount but adds no
/// modulation, live or in export; it still counts as bound for the
/// halo and toward the 4-binding cap (spec 2026-10-17-lfo-binding-mute).
@Suite("LFO binding mute")
@MainActor
struct LFOBindingMuteTests {
    static let fx = LFOTarget(trackIndex: 0, kind: .filterFreq)

    private func tempDir() -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Model and persistence

    @Test("a new binding is on")
    func defaultOn() {
        #expect(LFOBinding(target: Self.fx).enabled)
    }

    @Test("enabled round-trips through Codable")
    func codable() throws {
        let b = LFOBinding(target: Self.fx, amount: 0.4, enabled: false)
        let back = try JSONDecoder().decode(LFOBinding.self, from: JSONEncoder().encode(b))
        #expect(back.enabled == false)
        #expect(back.amount == 0.4)
        #expect(back == b)
    }

    @Test("a binding saved without the flag loads as on")
    func legacyDecode() throws {
        let data = try JSONEncoder().encode(LFOBinding(target: Self.fx, amount: 0.3, enabled: false))
        var json = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["enabled"] as? Bool == false, "the flag is always encoded")
        json.removeValue(forKey: "enabled")
        let legacy = try JSONSerialization.data(withJSONObject: json)
        let back = try JSONDecoder().decode(LFOBinding.self, from: legacy)
        #expect(back.enabled == true)
        #expect(back.amount == 0.3)
    }

    @Test("last-session save and restore keeps a muted binding muted")
    func sessionRoundTrip() throws {
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = SequencerEngine()
        source.lfos[0].bindings = [
            LFOBinding(target: Self.fx, amount: 0.6, enabled: false),
            LFOBinding(target: LFOTarget(trackIndex: 1, kind: .filterRes), amount: 0.2),
        ]
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = SequencerEngine()
        let preset = try SessionPersistence.loadPreset(from: dir)
        target.patternView.loadPreset(preset)
        SessionPersistence.applyLFOs(from: preset, to: target)

        #expect(target.lfos[0].bindings.map(\.enabled) == [false, true])
        #expect(target.lfos[0].bindings[0].amount == 0.6)
    }

    @Test("muting keeps the amount")
    func muteKeepsAmount() {
        var b = LFOBinding(target: Self.fx, amount: -0.7)
        b.enabled = false
        b.enabled = true
        #expect(b.amount == -0.7)
    }

    // MARK: - Audio

    @Test("a muted FX binding adds nothing; an on binding on the same LFO still does")
    func accumulateSkipsMutedFX() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        let other = LFOTarget(trackIndex: 1, kind: .filterFreq)
        lfo.bindings = [LFOBinding(target: Self.fx, amount: 0.5, enabled: false),
                        LFOBinding(target: other, amount: 0.5)]
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        accumulateLFOs(lfos: [lfo], table: table, frameCount: 512, bpm: 120)
        #expect(table.offset(track: 0, target: .filterFreq) == 0)
        #expect(table.offset(track: 1, target: .filterFreq) != 0)

        lfo.bindings[0].enabled = true
        accumulateLFOs(lfos: [lfo], table: table, frameCount: 512, bpm: 120)
        #expect(table.offset(track: 0, target: .filterFreq) != 0, "switching back on restores it")
    }

    @Test("a muted synth binding writes no synth offset")
    func accumulateSkipsMutedSynth() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .square)
        var target = LFOTarget(trackIndex: 1, kind: .synth, param: "wg_damping")
        target.synthSlot = 3
        target.synthEngine = Int32(GDSP_ENGINE_WAVEGUIDE)
        lfo.bindings = [LFOBinding(target: target, amount: 0.5, enabled: false)]
        let table = ModOffsetTable(trackCount: Const.tracks.count)
        accumulateLFOs(lfos: [lfo], table: table, frameCount: 512, bpm: 120)
        #expect(table.synthOffset(track: 1, slot: 3) == 0)
        #expect(!table.modulation(track: 1).hasAnyOffset)
    }

    @Test("export ignores a muted binding")
    func exportSkipsMuted() {
        let kick = "kick"
        // nil: no binding; otherwise a filter FREQ binding, on or muted.
        func export(_ enabled: Bool?) -> StereoBuffer {
            let rig = OfflineRenderTests.makeRig(hits: [kick: [0, 4, 8, 12]]) { e in
                OfflineRenderTests.editFX(e, kick) { $0.filterOn = true; $0.filterFreq = 800 }
                guard let enabled else { return }
                let lfo = e.lfos[0]
                lfo.enabled = true
                lfo.rateMode = .sync
                lfo.division = .bars1
                lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: OfflineRenderTests.index(kick),
                                                             kind: .filterFreq),
                                           amount: 0.5, enabled: enabled)]
            }
            return OfflineRenderTests.export(rig, tail: .loop)[0]
        }
        let none = export(nil), muted = export(false), on = export(true)
        #expect(muted.left == none.left && muted.right == none.right)
        #expect(OfflineRenderTests.maxDiff(on, none) > 1e-3, "the binding itself moves the export")
    }

    // MARK: - Halo

    @Test("a muted binding counts as bound but has no reach")
    func reachMuted() {
        let lfo = LFO(enabled: true)
        lfo.bindings = [LFOBinding(target: Self.fx, amount: 0.4, enabled: false)]
        let r = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.fx }
        #expect(r.bound)
        #expect(r.down == 0 && r.up == 0)

        lfo.bindings[0].enabled = true
        let on = ModulationLookup.reach(lfos: [lfo]) { $0.target == Self.fx }
        #expect(on.down == 0.4 && on.up == 0.4, "bipolar reach when on")
    }

    // MARK: - Assign mode

    @Test("an assign drag on a muted binding sets the amount and switches it on")
    func dragUnmutes() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = [LFOBinding(target: Self.fx, amount: 0.1, enabled: false)]
        engine.modAssign.begin(forLFOIndex: 0)
        #expect(engine.modAssign.setAmount(0.5, target: Self.fx, on: engine))
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].amount == 0.5)
        #expect(engine.lfos[0].bindings[0].enabled)
    }

    @Test("an assign drag leaves another LFO's muted binding muted")
    func dragLeavesOtherLFOMuted() {
        let engine = SequencerEngine()
        engine.lfos[1].bindings = [LFOBinding(target: Self.fx, amount: 0.1, enabled: false)]
        engine.modAssign.begin(forLFOIndex: 0)
        #expect(engine.modAssign.setAmount(0.5, target: Self.fx, on: engine))
        #expect(engine.lfos[1].bindings[0].enabled == false)
        #expect(engine.lfos[1].bindings[0].amount == 0.1)
    }

    @Test("an assign click on a muted bound knob adds nothing and leaves it muted")
    func clickLeavesMuted() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = [LFOBinding(target: Self.fx, amount: 0.1, enabled: false)]
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: Self.fx, on: engine)
        #expect(engine.lfos[0].bindings.count == 1)
        #expect(engine.lfos[0].bindings[0].enabled == false)
    }

    @Test("muted bindings count toward the 4-binding cap")
    func mutedCountsTowardCap() {
        let engine = SequencerEngine()
        engine.lfos[0].bindings = (0..<4).map {
            LFOBinding(target: LFOTarget(trackIndex: $0, kind: .filterFreq), amount: 0.2, enabled: false)
        }
        engine.modAssign.begin(forLFOIndex: 0)
        engine.modAssign.commit(target: LFOTarget(trackIndex: 5, kind: .filterRes), on: engine)
        #expect(engine.lfos[0].bindings.count == 4)
    }

    // MARK: - Rebuilt bindings keep the flag

    /// The `Const.tracks` index of the first track running KarplusStrong
    /// (the default bass). `pending.tracks` order may differ from
    /// `Const.tracks`, so map through `trackIndex(for:)`.
    private func karplusTrack(_ engine: SequencerEngine) throws -> Int {
        let pending = engine.patternView.pending
        return try #require(Const.tracks.indices.first { t in
            pending.trackIndex(for: Const.tracks[t])
                .map { pending.tracks[$0].engine.name == "KarplusStrong" } ?? false
        })
    }

    @Test("re-resolving synth slots keeps a muted binding muted")
    func resolveKeepsMute() throws {
        let engine = SequencerEngine()
        let t = try karplusTrack(engine)
        let pending = engine.patternView.pending
        let idx = try #require(pending.trackIndex(for: Const.tracks[t]))
        let key = try #require(StreamedEngines.targetKeys(for: pending.tracks[idx].engine)?.first)
        engine.lfos[0].bindings = [LFOBinding(
            target: LFOTarget(trackIndex: t, kind: .synth, param: key), amount: 0.3, enabled: false)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthSlot >= 0, "the slot did resolve")
        #expect(engine.lfos[0].bindings[0].enabled == false)
    }

    @Test("the param-key migration keeps a muted binding muted")
    func migrationKeepsMute() throws {
        let engine = SequencerEngine()
        let t = try karplusTrack(engine)
        let old = LFOBinding(target: LFOTarget(trackIndex: t, kind: .synth, param: "ks_feedback"),
                             amount: 0.3, enabled: false)
        let out = ParamMigration.migrateBindings([old], in: engine.patternView.pending)
        #expect(out[0].target.param == "ks_ring", "the key was renamed")
        #expect(out[0].enabled == false)
    }
}
