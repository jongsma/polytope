import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("PhaseDist stream")
struct PhaseDistStreamTests {
    static let engine = PhaseDistEngine()
    static let kind = Int32(GDSP_ENGINE_PHASEDIST)

    /// Line 1 alone, undistorted (a pure cosine), at 55 Hz (no note: C2
    /// tuned down 3 semitones): a clean
    /// spectrum under which pitch and drive steps stand out.
    static let pureLow: [String: Double] = [
        "pd_dist1": 0, "pd_dist2": 0, "pd_line2_level": 0, "pd_ring": 0, "pd_tune": -3,
    ]
    /// Both lines undistorted at 55 Hz, line 2 at full level, 2 s body,
    /// drive 0.5: the lowest curvature floor found for pd_body_decay.
    static let lines55: [String: Double] = [
        "pd_dist1": 0, "pd_dist2": 0, "pd_line2_level": 1, "pd_ring": 0, "pd_tune": -3,
        "pd_body_decay": 2, "pd_drive": 0.5,
    ]

    /// Params for one slot's smoothing and sweep checks: pd_res_freq acts
    /// only in the Resonance waves (5-7); pd_tune, pd_drive and
    /// pd_body_decay use the sets that prove their sweeps (see sweepCases).
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        switch key {
        case "pd_res_freq": p["pd_wave1"] = 5
        case "pd_tune", "pd_drive": p.merge(pureLow) { $1 }
        case "pd_body_decay": p.merge(lines55) { $1 }
        default: break
        }
        return p
    }

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "pd_tune")
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(PhaseDistEngine()).map(\.name))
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

    /// Both lines on one wave at full distortion, ring and line 2 up: the
    /// Fractal and Staircase quantisers (ruling 2) and the dirty path.
    @Test("every wave at full distortion matches", arguments: 0...9)
    func fullDistortion(wave: Int) {
        var p = Self.engine.defaultParams
        p["pd_wave1"] = Double(wave)
        p["pd_wave2"] = Double(wave)
        p["pd_dist1"] = 1
        p["pd_dist2"] = 1
        p["pd_ring"] = 0.5
        p["pd_line2_level"] = 1
        StreamedFidelity.check(Self.engine, "wave \(wave) dist 1", p)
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
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let k = Self.key(slot)
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, params: Self.params(for: k))
            #expect(d.before == 0, "\(k)")
            #expect(d.after > 0, "\(k)")
        }
    }

    /// Filled from measurements by B2 plan ruling 6 (B4 Task 4), cut 2048,
    /// params from params(for:). If mutant / shipped >= 2, k = sqrt(shipped
    /// x mutant) and provable; otherwise k = 2.5 x shipped, not provable.
    ///
    /// | slot           | params    |  shipped |   mutant |  m / s | provable |      k |
    /// |----------------|-----------|----------|----------|--------|----------|--------|
    /// | pd_tune        | pureLow   |    4.067 |   13.608 |   3.35 | yes      |   7.44 |
    /// | pd_dist1       | defaults  |   30.300 |  538.582 |  17.77 | yes      | 127.75 |
    /// | pd_dist_decay  | defaults  |   21.855 |   21.820 |   1.00 | no       |  54.64 |
    /// | pd_dist2       | defaults  |   14.683 |   87.951 |   5.99 | yes      |  35.94 |
    /// | pd_detune      | defaults  |   24.820 |   20.206 |   0.81 | no       |  62.05 |
    /// | pd_line2_level | defaults  |   18.358 |  112.757 |   6.14 | yes      |  45.50 |
    /// | pd_ring        | defaults  |   13.848 |  243.870 |  17.61 | yes      |  58.11 |
    /// | pd_body_decay  | lines55   |    0.478 |    1.074 |   2.25 | yes      |   0.72 |
    /// | pd_brightness  | defaults  |   19.577 |  411.873 |  21.04 | yes      |  89.80 |
    /// | pd_drive       | pureLow   |  135.682 | 4102.251 |  30.23 | yes      | 746.06 |
    /// | pd_hp          | defaults  |   16.574 |   21.280 |   1.28 | no       |  41.44 |
    /// | pd_res_freq    | wave1 = 5 |   18.120 | 1016.792 |  56.11 | yes      | 135.74 |
    ///
    /// pd_body_decay is provable but the margin is thin (m / s 2.25).
    ///
    /// pd_tune re-measured 2026-10-14 (Tune round): a -12...12 semitone knob
    /// around 55 Hz (C2 at Tune -3). The old pd_pitch row (7.457 / 109.610,
    /// k 28.59) swept the 20...4000 Hz knob range.
    ///
    /// At the defaults the old pd_pitch knob measured m / s 2.47 and pd_drive 0.98 (the
    /// drive floor sits near 2000), pd_body_decay 1.00. Not provable under
    /// any set tried (defaults, pure cosine at 55 / 110 / 220 / 440 Hz,
    /// long and short decays, line 2 at full level, full ring, distortion 1
    /// with long and short distortion decay, brightness 0.1, drive 0.5 / 1):
    /// pd_dist_decay (best 1.17), pd_detune (best 1.01), pd_hp (best 1.79).
    /// The distortion decay is continuous in the unsmoothed mutant because
    /// the latched DecayEnv changes rate, not level (as FM2Op and FM4Op);
    /// a detune step changes line 2's frequency without a phase jump; the
    /// high-pass coefficient step leaves no spike above the floor.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "pd_tune": (cut: 2048, k: 7.44, provable: true),
        "pd_dist1": (cut: 2048, k: 127.75, provable: true),
        "pd_dist_decay": (cut: 2048, k: 54.64, provable: false),
        "pd_dist2": (cut: 2048, k: 35.94, provable: true),
        "pd_detune": (cut: 2048, k: 62.05, provable: false),
        "pd_line2_level": (cut: 2048, k: 45.50, provable: true),
        "pd_ring": (cut: 2048, k: 58.11, provable: true),
        "pd_body_decay": (cut: 2048, k: 0.72, provable: true),
        "pd_brightness": (cut: 2048, k: 89.80, provable: true),
        "pd_drive": (cut: 2048, k: 746.06, provable: true),
        "pd_hp": (cut: 2048, k: 41.44, provable: false),
        "pd_res_freq": (cut: 2048, k: 135.74, provable: true),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<12))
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
