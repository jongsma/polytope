import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("FM4Op stream")
struct FM4StreamTests {
    static let engine = FM4OpEngine()
    static let kind = Int32(GDSP_ENGINE_FM4)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "fm_tune")
        #expect(gdsp_slot_count(Self.kind) == 23)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(FM4OpEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("bass notes match the Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams,
                               hz: Const.bassNotes[name]!)
    }

    @Test("every op at full feedback matches in every algorithm (ruling 2)", arguments: 1...8)
    func feedbackMax(algo: Int) {
        var p = Self.engine.defaultParams
        p["fm_algo"] = Double(algo)
        for op in 1...4 { p["op\(op)_feedback"] = 1 }
        StreamedFidelity.check(Self.engine, "algo \(algo) feedback 1", p)
    }

    @Test("every waveform on all four ops matches", arguments: 0...7)
    func allOpsWave(wave: Int) {
        var p = Self.engine.defaultParams
        for op in 1...4 { p["op\(op)_wave"] = Double(wave) }
        StreamedFidelity.check(Self.engine, "all ops wave \(wave)", p)
    }

    /// op4_wave is disc[4], past the old 4-entry array (ruling 4).
    @Test("the fifth menu param (op4_wave) reaches the voice")
    func op4WaveReaches() {
        var a = Self.engine.defaultParams, b = a
        a["op4_wave"] = 0
        b["op4_wave"] = 3
        #expect(StreamedFidelity.streamed(Self.engine, a) != StreamedFidelity.streamed(Self.engine, b))
        StreamedFidelity.check(Self.engine, "op4_wave 3", b)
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

    @Test("smoothing is wired for every target slot")
    func smoothingWired() {
        let s = StreamedSmoothing.setup(Self.engine)
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, setup: s)
            #expect(d.before == 0, "\(Self.key(slot))")
            #expect(d.after > 0, "\(Self.key(slot))")
        }
    }

    // Sweep parameter sets. The shipped defaults are a spiky patch (op4
    // feedback 0.5, ratios 1/1/3/7, drive 2): the curvature floor sits near
    // 1000 and hides most steps, so each set simplifies one thing. Every
    // sweep triggers note A1 (55 Hz, `sweepNote`).
    static let base: [String: Double] = [
        "op4_feedback": 0, "fm_drive": 1,
        "op1_decay": 1.5, "op2_decay": 1.5, "op3_decay": 1.5, "op4_decay": 1.5,
    ]
    /// Low harmonic ratios 1:1:2:3.
    static let spread = base.merging(["op2_freq": 1, "op3_freq": 2, "op4_freq": 3]) { $1 }
    /// Algorithm 8 (all four ops summed, no modulation): a clean spectrum.
    static let additive = spread.merging(["fm_algo": 8]) { $1 }
    /// Attacks of 0.4 s, so the ramp is still running at the 2048 cut.
    static let longAttack = spread.merging(["op1_attack": 0.4, "op2_attack": 0.4,
                                            "op3_attack": 0.4, "op4_attack": 0.4]) { $1 }
    static let attackAdd = additive.merging(["op1_attack": 0.4, "op2_attack": 0.4,
                                             "op3_attack": 0.4, "op4_attack": 0.4]) { $1 }
    /// Every op at feedback 0.3.
    static let fb3 = spread.merging(["op1_feedback": 0.3, "op2_feedback": 0.3,
                                     "op3_feedback": 0.3, "op4_feedback": 0.3]) { $1 }
    /// Additive with op4 dominant (levels 0.1, 0.1, 0.1, 1).
    static let op4Only = additive.merging(["op1_level": 0.1, "op2_level": 0.1,
                                           "op3_level": 0.1, "op4_level": 1]) { $1 }
    /// Additive with op1 dominant and fed back.
    static let op1Fb = additive.merging(["op1_level": 1, "op2_level": 0.05, "op3_level": 0.05,
                                         "op4_level": 0.05, "op1_feedback": 0.3]) { $1 }

    /// Filled from measurements by B2 plan ruling 6 (B4 Task 3), cut 2048
    /// for every slot (256 proved nothing more). If mutant / shipped >= 2,
    /// k = sqrt(shipped x mutant) and provable; otherwise k = 2.5 x shipped,
    /// not provable. At the defaults most slots measured m / s below 2
    /// (curvature floor 100 to 12000), so each slot names the set that proved it.
    ///
    /// | slot         | params     |   shipped |    mutant |  m / s | provable |        k |
    /// |--------------|------------|-----------|-----------|--------|----------|----------|
    /// | fm_tune      | additive   |     8.461 |    20.571 |   2.43 | yes      |    13.19 |
    /// | fm_drive     | additive   |   157.900 |  5482.000 |  34.72 | yes      |   930.38 |
    /// | fm_hp        | spread     |    31.890 |   102.300 |   3.21 | yes      |    57.12 |
    /// | op1_freq     | additive   |    15.380 |   118.300 |   7.69 | yes      |    42.66 |
    /// | op1_level    | additive   |     3.080 |   640.800 | 208.05 | yes      |    44.43 |
    /// | op1_attack   | longAttack |    16.370 |    62.460 |   3.82 | yes      |    31.98 |
    /// | op1_decay    | additive   |     2.444 |     3.285 |   1.34 | no       |     6.11 |
    /// | op1_feedback | op1Fb      |   153.310 |  4065.120 |  26.52 | yes      |   789.45 |
    /// | op2_freq     | additive   |    12.040 |   101.000 |   8.39 | yes      |    34.87 |
    /// | op2_level    | additive   |     3.078 |   733.400 | 238.27 | yes      |    47.51 |
    /// | op2_attack   | longAttack |    31.260 |   140.400 |   4.49 | yes      |    66.25 |
    /// | op2_decay    | additive   |     1.185 |     2.830 |   2.39 | yes      |     1.83 |
    /// | op2_feedback | base       |    76.660 |   459.900 |   6.00 | yes      |   187.77 |
    /// | op3_freq     | additive   |    18.910 |   110.700 |   5.85 | yes      |    45.75 |
    /// | op3_level    | additive   |     8.636 |   712.800 |  82.54 | yes      |    78.46 |
    /// | op3_attack   | longAttack |    18.140 |    49.350 |   2.72 | yes      |    29.92 |
    /// | op3_decay    | fb3        |     8.632 |    27.480 |   3.18 | yes      |    15.40 |
    /// | op3_feedback | additive   |   266.500 |  1704.000 |   6.39 | yes      |   673.88 |
    /// | op4_freq     | op4Only    |    28.170 |    76.770 |   2.73 | yes      |    46.50 |
    /// | op4_level    | additive   |    13.220 |   745.500 |  56.39 | yes      |    99.27 |
    /// | op4_attack   | attackAdd  |    16.470 |    25.850 |   1.57 | no       |    41.17 |
    /// | op4_decay    | op4Only    |     2.810 |     4.670 |   1.66 | no       |     7.03 |
    /// | op4_feedback | additive   |   337.100 |  1328.000 |   3.94 | yes      |   669.08 |
    ///
    /// op2_decay is provable but the margin is thin (m / s 2.39).
    ///
    /// fm_tune re-measured 2026-10-14 (Tune round): a -12...12 semitone knob
    /// around the A1 note. The old fm_pitch row (46.41 / 233.20, k 104.03)
    /// swept the 40...2000 Hz knob range.
    ///
    /// Not provable under any set tried (the sets above, plus attack 0.4
    /// with default ratios and fb 0.3 on all ops): op1_decay (m / s 1.34),
    /// op4_decay (1.66), op4_attack (1.57). The decays are continuous in
    /// the unsmoothed mutant because the latched DecayEnv changes rate, not
    /// level (as FM2Op); op4's attack ramp is masked by the other ops.
    /// Sweep trigger note: A1, 55 Hz exactly. Before Tune (2026-10-14) the
    /// sweeps triggered no note and played the old fm_pitch knob at 55 Hz;
    /// C2 tuned down 3 semitones lands on 55.002 Hz, which the chaotic
    /// feedback sweeps (op1_feedback) do not reproduce, so the sets play
    /// the A1 note at Tune 0 instead.
    static let sweepNote: Int32 = 5

    static let sweepCases: [String: (k: Float, provable: Bool, params: [String: Double])] = [
        "fm_tune": (k: 13.19, provable: true, params: additive),
        "fm_drive": (k: 930.38, provable: true, params: additive),
        "fm_hp": (k: 57.12, provable: true, params: spread),
        "op1_freq": (k: 42.66, provable: true, params: additive),
        "op1_level": (k: 44.43, provable: true, params: additive),
        "op1_attack": (k: 31.98, provable: true, params: longAttack),
        "op1_decay": (k: 6.11, provable: false, params: additive),
        "op1_feedback": (k: 789.45, provable: true, params: op1Fb),
        "op2_freq": (k: 34.87, provable: true, params: additive),
        "op2_level": (k: 47.51, provable: true, params: additive),
        "op2_attack": (k: 66.25, provable: true, params: longAttack),
        "op2_decay": (k: 1.83, provable: true, params: additive),
        "op2_feedback": (k: 187.77, provable: true, params: base),
        "op3_freq": (k: 45.75, provable: true, params: additive),
        "op3_level": (k: 78.46, provable: true, params: additive),
        "op3_attack": (k: 29.92, provable: true, params: longAttack),
        "op3_decay": (k: 15.40, provable: true, params: fb3),
        "op3_feedback": (k: 673.88, provable: true, params: additive),
        "op4_freq": (k: 46.50, provable: true, params: op4Only),
        "op4_level": (k: 99.27, provable: true, params: additive),
        "op4_attack": (k: 41.17, provable: false, params: attackAdd),
        "op4_decay": (k: 7.03, provable: false, params: op4Only),
        "op4_feedback": (k: 669.08, provable: true, params: additive),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<23))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        let c = Self.sweepCases[k]!
        let p = Self.engine.defaultParams.merging(c.params) { $1 }
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: 2048, smooth: true,
                                          note: Self.sweepNote)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: 2048, smooth: false,
                                             note: Self.sweepNote)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
