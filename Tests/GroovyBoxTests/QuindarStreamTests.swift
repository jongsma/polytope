import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Quindar stream")
struct QuindarStreamTests {
    static let engine = QuindarTone()
    static let kind = Int32(GDSP_ENGINE_QUINDAR)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }
    /// Target slots: every slot but the structural tone_duration (ruling 2).
    static let targetSlots = (0..<10).filter { $0 != 1 }

    @Test("engine 15 is appended after Scanned")
    func id() { #expect(GDSP_ENGINE_QUINDAR == 15) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind, structural: ["tone_duration"])
        #expect(Self.key(0) == "tone_freq")
        #expect(Self.key(1) == "tone_duration")
        #expect(gdsp_slot_count(Self.kind) == 10)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(QuindarTone()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("full noise, white or pink, distortion and hum match", arguments: [0.0, 1.0])
    func busyCase(color: Double) {
        var p = Self.engine.defaultParams
        p["noise_level"] = 0.6; p["noise_color"] = color; p["distort"] = 1
        p["hum_level"] = 0.3; p["hum_freq"] = 50; p["tone_duration"] = 0.5
        StreamedFidelity.check(Self.engine, "busy color \(color)", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("percussion setup: one finite calibration")
    func percussionSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "kick")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g[0].isFinite && g[0] > 0)
        #expect(s.engine == Self.kind)
    }

    /// Ruling 3: a noise LFO from mid-hit leaves the samples before it exact.
    @Test("a noise LFO from mid-hit keeps the samples before it exact")
    func noiseCrossing() {
        var p = Self.engine.defaultParams
        p["noise_level"] = 0
        let s = Self.slot("noise_level")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0.5, fromBlock: 4)
        #expect(Array(plain[0..<(4 * 512)]) == Array(mod[0..<(4 * 512)]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
    }

    /// Review Focus 1 / final review Important 1: renaming a track CAPCOM
    /// publishes a Quindar setup into the pool and retags the track's synth
    /// LFO bindings, observed on the published result.
    @Test("renaming a track CAPCOM publishes the Quindar setup")
    func capcomStreams() throws {
        let engine = SequencerEngine()
        let i = 2
        let name = Const.tracks[i]
        engine.patternView.fillMissingDefaultsFromEngines()
        let publisher = engine.attachSetupPublisher()
        publisher.publishAll(tracks: engine.patternView.pending.tracks,
                             userParams: engine.patternView.params)
        #expect(engine.streaming.lastSetups[i].engine != Self.kind, "precondition: old engine")
        engine.lfos[0].bindings = [LFOBinding(
            target: LFOTarget(trackIndex: i, kind: .synth, param: "tone_level"), amount: 0.5)]
        engine.resolveSynthSlots()
        #expect(engine.lfos[0].bindings[0].target.synthEngine != Self.kind, "precondition")

        engine.patternView.setDisplayName(track: name, name: "CAPCOM")
        publisher.waitUntilIdle()

        let idx = try #require(engine.patternView.pending.trackIndex(for: name))
        #expect(engine.patternView.pending.tracks[idx].engine.name == "QuindarTone")
        #expect(engine.streaming.lastSetups[i].engine == Self.kind)
        #expect(engine.lfos[0].bindings[0].target.synthEngine == Self.kind)
        #expect(engine.lfos[0].bindings[0].target.synthSlot == Self.slot("tone_level"))
    }

    /// Final review Minor 3: a saved session with a CAPCOM track reloads
    /// on the QuindarTone engine with its params, not the slot's old engine.
    @Test("a saved CAPCOM track reloads as QuindarTone with its params")
    @MainActor
    func capcomSessionReload() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("capcom-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let name = Const.tracks[2]
        let a = SequencerEngine()
        a.patternView.loadDefaultsFromEngines()
        a.patternView.setDisplayName(track: name, name: "CAPCOM")
        let range = try #require(Self.engine.paramRanges["tone_freq"])
        let custom = range.lowerBound + (range.upperBound - range.lowerBound) * 0.37
        #expect(custom != Self.engine.defaultParams["tone_freq"])
        a.patternView.params[name]?["tone_freq"] = custom
        try SessionPersistence.save(patternView: a.patternView, engine: a, to: dir)

        let b = SequencerEngine()
        b.patternView.loadPreset(try SessionPersistence.loadPreset(from: dir))
        let idx = try #require(b.patternView.pending.trackIndex(for: name))
        #expect(b.patternView.pending.tracks[idx].engine.name == "QuindarTone")
        #expect(b.patternView.pending.tracks[idx].label == "CAPCOM")
        #expect(b.patternView.params[name]?["tone_freq"] == custom)
        #expect(b.patternView.paramRanges[name]?["tone_freq"] == range)
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        let s = StreamedSmoothing.setup(Self.engine, params: Self.engine.defaultParams)
        for slot in Self.targetSlots {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, setup: s)
            #expect(d.before == 0, "\(Self.key(slot))")
            #expect(d.after > 0, "\(Self.key(slot))")
        }
    }

    /// Sweep params: the defaults with the background noise off, so the default
    /// noise_level 0.15 does not set the curvature floor; noise_level keeps its
    /// default so its own sweep acts.
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key != "noise_level" { p["noise_level"] = 0 }
        return p
    }

    /// Filled from measurements by B2 plan ruling 6: m / s >= 2 makes a
    /// slot provable with k = sqrt(s * m); otherwise k = 2.5 * s, not
    /// provable. Measured 2026-10-16 with `params(for:)`, cut 2048 (s =
    /// shipped, m = mutant, StreamedSweep.ratio). "noise 0" is the defaults
    /// with noise_level 0; noise_level sweeps from its default 0.15.
    ///
    /// | slot         | params  | cut  | shipped | mutant  | m / s | provable | k      |
    /// |--------------|---------|------|---------|---------|-------|----------|--------|
    /// | tone_freq    | noise 0 | 2048 |   1.931 |   1.986 |  1.03 | no       |  4.828 |
    /// | tone_level   | noise 0 | 2048 |   4.268 |  66.338 | 15.54 | yes      | 16.827 |
    /// | noise_level  | default | 2048 |   4.070 |   4.070 |  1.00 | no       | 10.175 |
    /// | noise_color  | noise 0 | 2048 |   1.754 |   1.754 |  1.00 | no       |  4.385 |
    /// | bw_lf_cut    | noise 0 | 2048 |   1.874 |   1.910 |  1.02 | no       |  4.686 |
    /// | bw_hf_cut    | noise 0 | 2048 |   1.952 |   3.414 |  1.75 | no       |  4.881 |
    /// | distort      | noise 0 | 2048 |   1.842 |   2.374 |  1.29 | no       |  4.606 |
    /// | hum_level    | noise 0 | 2048 |   1.774 |   1.831 |  1.03 | no       |  4.435 |
    /// | hum_freq     | noise 0 | 2048 |   1.778 |   1.770 |  1.00 | no       |  4.444 |
    ///
    /// At the plain defaults (noise_level 0.15) the shipped ratios were 2.0 to 5.6
    /// and mutant / shipped stayed under 1.3 for every slot (nothing provable):
    /// the noise sets the floor. Most slots are unprovable even so: the tone is
    /// a steady sine, so a smoothed or stepped knob barely moves the curvature.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "tone_freq": (cut: 2048, k: 4.828, provable: false),
        "tone_level": (cut: 2048, k: 16.827, provable: true),
        "noise_level": (cut: 2048, k: 10.175, provable: false),
        "noise_color": (cut: 2048, k: 4.385, provable: false),
        "bw_lf_cut": (cut: 2048, k: 4.686, provable: false),
        "bw_hf_cut": (cut: 2048, k: 4.881, provable: false),
        "distort": (cut: 2048, k: 4.606, provable: false),
        "hum_level": (cut: 2048, k: 4.435, provable: false),
        "hum_freq": (cut: 2048, k: 4.444, provable: false),
    ]

    @Test("every target sweeps without clicks", arguments: QuindarStreamTests.targetSlots)
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.params(for: k)
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
