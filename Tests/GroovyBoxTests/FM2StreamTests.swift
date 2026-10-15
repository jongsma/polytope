import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("FM2Op stream")
struct FM2StreamTests {
    static let engine = FM2OpEngine()
    static let kind = Int32(GDSP_ENGINE_FM2)

    /// Params for one slot's smoothing and sweep checks: op2_feedback acts
    /// only in the feedback algorithms (2 and 4).
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key == "op2_feedback" { p["fm_algo"] = 2 }
        return p
    }

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "fm_tune")
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(FM2OpEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    /// Spec: tonal engines at notes 0, 10 and 20 (note 0 is C1, 32.7 Hz).
    @Test("bass notes match the Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams,
                               hz: Const.bassNotes[name]!)
    }

    @Test("full op2 feedback matches in every algorithm (ruling 2)", arguments: 1...4)
    func feedbackMax(algo: Int) {
        var p = Self.engine.defaultParams
        p["fm_algo"] = Double(algo)
        p["op2_feedback"] = 1
        p["op2_level"] = 1
        StreamedFidelity.check(Self.engine, "algo \(algo) feedback 1", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("out-of-range menu values render as the nearest valid one")
    func hostileDiscrete() { StreamedFidelity.checkHostileDiscrete(Self.engine, kind: Self.kind) }

    @Test("tonal setup: one calibration per note")
    func tonalSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "bass")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count > 1)
    }

    @Test("an attack LFO after the ramp has ended changes nothing (ruling 3)")
    func attackAfterRamp() {
        let slot = 1
        #expect(Self.key(slot) == "fm_attack")
        let p = Self.engine.defaultParams
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        // Block 10 starts at 5120 samples; the longest attack (0.05 s) ends at 2205.
        let late = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1, fromBlock: 10)
        #expect(plain == late)
        let early = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1)
        #expect(early != plain)
    }

    @Test("a decay LFO from mid-hit keeps the samples before it exact, without a jump (ruling 2)")
    func decayLatch() {
        let slot = 6
        #expect(Self.key(slot) == "op1_decay")
        let p = Self.engine.defaultParams
        let from = 8, start = 8 * 512
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0.5, fromBlock: from)
        #expect(Array(plain[0..<start]) == Array(mod[0..<start]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
        let maxStep = zip(plain.dropFirst(), plain).map { abs($0 - $1) }.max() ?? 0
        for i in start..<(start + 64) { #expect(abs(mod[i] - mod[i - 1]) <= 2 * maxStep, "sample \(i)") }
    }

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let k = Self.key(slot)
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.params(for: k))
            #expect(d.before == 0, "\(k)")
            #expect(d.after > 0, "\(k)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (B4 Task 2): cut 2048,
    /// params from `params(for:)` (defaults; algo 2 for op2_feedback). If
    /// mutant / shipped >= 2, k = sqrt(shipped x mutant) and provable;
    /// otherwise k = 2.5 x shipped, not provable.
    ///
    /// | slot         | params  |  cut |  shipped |   mutant | m / s | provable |        k |
    /// |--------------|---------|------|----------|----------|-------|----------|----------|
    /// | fm_tune      | default | 2048 |    3.737 |   11.126 |  2.98 | yes      |     6.45 |
    /// | fm_attack    | default | 2048 |    4.911 |    4.911 |  1.00 | no       |    12.28 |
    /// | fm_drive     | default | 2048 | 6463.320 | 7138.224 |  1.10 | no       | 16158.30 |
    /// | fm_hp        | default | 2048 |    5.677 |    8.408 |  1.48 | no       |    14.19 |
    /// | op1_freq     | default | 2048 |    4.851 |   16.812 |  3.47 | yes      |     9.03 |
    /// | op1_level    | default | 2048 |    4.913 |  440.191 | 89.60 | yes      |    46.50 |
    /// | op1_decay    | default | 2048 |    4.779 |    4.797 |  1.00 | no       |    11.95 |
    /// | op2_freq     | default | 2048 |    4.227 |  128.321 | 30.36 | yes      |    23.29 |
    /// | op2_level    | default | 2048 |    8.183 |  543.508 | 66.42 | yes      |    66.69 |
    /// | op2_decay    | default | 2048 |    6.535 |    7.039 |  1.08 | no       |    16.34 |
    /// | op2_feedback | algo 2  | 2048 |  221.235 |  437.549 |  1.98 | no       |   553.09 |
    ///
    /// fm_tune re-measured 2026-10-14 (Tune round): a -12...12 semitone knob
    /// around the A3 note. The old fm_pitch row (5.160 / 175.412, k 30.09)
    /// swept the 40...2000 Hz knob range.
    ///
    /// fm_attack acts only during the ramp (ends by 2205 samples), so after
    /// cut 2048 it changes nothing. The decays are already continuous in the
    /// unsmoothed mutant (the latched DecayEnv changes rate, not level).
    /// Sweep trigger note: A3, 220 Hz. Before Tune (2026-10-14) the sweeps
    /// triggered no note and played the old fm_pitch default, 220 Hz; a
    /// no-note trigger now plays C2 (ruling R3), so the sweeps play A3.
    static let sweepNote: Int32 = 19

    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "fm_tune": (cut: 2048, k: 6.45, provable: true),
        "fm_attack": (cut: 2048, k: 12.28, provable: false),
        "fm_drive": (cut: 2048, k: 16158.30, provable: false),
        "fm_hp": (cut: 2048, k: 14.19, provable: false),
        "op1_freq": (cut: 2048, k: 9.03, provable: true),
        "op1_level": (cut: 2048, k: 46.50, provable: true),
        "op1_decay": (cut: 2048, k: 11.95, provable: false),
        "op2_freq": (cut: 2048, k: 23.29, provable: true),
        "op2_level": (cut: 2048, k: 66.69, provable: true),
        "op2_decay": (cut: 2048, k: 16.34, provable: false),
        "op2_feedback": (cut: 2048, k: 553.09, provable: false),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<11))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.params(for: k)
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true,
                                          note: Self.sweepNote)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false,
                                             note: Self.sweepNote)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
