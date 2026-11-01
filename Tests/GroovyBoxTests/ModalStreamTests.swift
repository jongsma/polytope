import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Modal stream")
struct ModalStreamTests {
    static let engine = ModalEngine()
    static let kind = Int32(GDSP_ENGINE_MODAL)

    @Test("slot table matches the Swift engine; body_modes is structural")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind, structural: ["body_modes"])
        #expect(String(cString: gdsp_slot_key(Self.kind, 0)) == "body_tune")
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(ModalEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("every mode count matches", arguments: Array(2...8))
    func modeCounts(modes: Int) {
        var p = Self.engine.defaultParams
        p["body_modes"] = Double(modes)
        p["body_decay"] = 0.6
        StreamedFidelity.check(Self.engine, "body_modes=\(modes)", p)
    }

    /// Spec: tonal engines at notes 0, 10 and 20 (note 0 is C1, 32.7 Hz).
    @Test("bass notes match the seeded Swift render", arguments: [0, 10, 20])
    func notes(index: Int) {
        let name = Const.bassNoteNames[index]
        let hz = Const.bassNotes[name]!
        StreamedFidelity.check(Self.engine, "note \(name)", Self.engine.defaultParams, hz: hz)
    }

    @Test("strike off at base: no strike, and an LFO can bring one in (ruling 7)")
    func strikeGate() {
        var p = Self.engine.defaultParams
        p["strike_level"] = 0
        StreamedFidelity.check(Self.engine, "strike_level 0", p)
        let slot = 3   // MD_STRIKE_LEVEL
        #expect(String(cString: gdsp_slot_key(Self.kind, Int32(slot))) == "strike_level")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 0)
        let struck = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: slot, offset: 1)
        let n = 1322
        let diff = zip(plain[0..<n], struck[0..<n]).map { abs($0 - $1) }.max() ?? 0
        #expect(diff > 0.01, "strike audible under the LFO, max diff \(diff)")
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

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
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) where gdsp_slot_is_target(Self.kind, Int32(slot)) != 0 {
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, setup: s)
            let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
            #expect(d.before == 0, "\(key)")
            #expect(d.after > 0, "\(key)")
        }
    }

    /// Two low modes at 60 Hz (no note: C2 tuned down 1.5 semitones,
    /// 59.97 Hz), no strike: the sparse, low body where a
    /// decay, spread, inharmonicity or drive step stands out of the
    /// curvature floor. At the defaults a 220 Hz four-mode body hides them
    /// (m / s 0.9-1.9), and drive's hard-clip corners alone read 8114.
    static let lowPair: [String: Double] = ["body_modes": 2, "body_tune": -1.5, "strike_level": 0]
    /// Eight long modes: the hp_freq set (the only one that proved before
    /// ruling R3; see the table).
    static let longModes: [String: Double] = ["body_modes": 8, "body_decay": 0.6]

    /// Filled from measurements by B2 plan ruling 6: mutant / shipped >= 2
    /// gives k = sqrt(shipped x mutant) and the mutant must fail it;
    /// otherwise k = 2.5 x shipped, a sanity bound only. Measured 2026-10-14
    /// (B3 Task 3):
    ///
    /// | slot         | params     |  cut | shipped |   mutant |  m / s | provable | k       |
    /// |--------------|------------|------|---------|----------|--------|----------|---------|
    /// | body_tune    | defaults   | 2048 |   2.658 |   26.634 |  10.02 | yes      |    8.41 |
    /// | strike_freq  | defaults   |   64 |  11.152 |   10.814 |   0.97 | no       |   27.88 |
    /// | strike_decay | defaults   |   64 |   9.326 |    9.326 |   1.00 | no       |   23.32 |
    /// | strike_level | defaults   |   64 |   9.358 |   11.100 |   1.19 | no       |   23.40 |
    /// | body_decay   | low pair   | 2048 |   1.726 |    4.763 |   2.76 | yes      |    2.87 |
    /// | body_spread  | low pair   | 2048 |   3.049 |   22.089 |   7.24 | yes      |    8.21 |
    /// | body_inharm  | low pair   | 2048 |   1.576 |    4.104 |   2.60 | yes      |    2.54 |
    /// | drive        | low pair   | 2048 | 335.412 | 5408.895 |  16.13 | yes      | 1346.93 |
    /// | hp_freq      | long modes | 2048 |   6.979 |    6.171 |   0.88 | no       |   17.45 |
    ///
    /// Re-measured 2026-10-14 (Tune round), where a no-note trigger plays C2
    /// with C2's gain (ruling R3) instead of the old 220 Hz body_freq knob
    /// with C1's gain:
    /// - body_tune: a -12...12 semitone knob around C2. The old body_freq
    ///   row (8.677 / 114.559, k 31.53) swept the 40...2000 Hz knob range.
    /// - hp_freq no longer proves. Its old row (7.407 / 17.953) depended on
    ///   the latent gain mismatch: replaying A3 with C1's gain reproduces
    ///   7.407 / 17.953 exactly, with A3's own gain it reads 7.601 / 9.452
    ///   (m / s 1.24). No set tried proves it now (long modes and low pair
    ///   at drive 0.5 / 1.5 / 3 / 6 / 11, notes C1, A2, C3, A3, B3: best
    ///   m / s 1.39), so it keeps a sanity bound of 2.5 x shipped.
    ///
    /// The strike slots use cut 64: the strike ends at 30 ms (1322 samples),
    /// so after cut 2048 they change nothing (shipped = mutant = 5.873 for
    /// all three). Inside the strike the signal is band-passed noise, where a
    /// level, centre or decay step does not show in the curvature metric (as
    /// B2's air stage), so none of them proves at any cut (64, 256) or with
    /// strike_level 1 and body_decay 0.03, where the body's own end at
    /// 0.15 s reads 108.7 for every slot. Also measured at cut 2048 with
    /// defaults, eight modes, eight long modes, a 60 Hz body, no strike and
    /// body_decay 0.6: body_decay never above m / s 1.18 there, body_spread
    /// 1.48-5.55, body_inharm 0.55-1.33, drive 1.00-3.83 (hard-clip corners
    /// of the body, 1496-13243, Swift's own sound), hp_freq 1.00-2.09.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool, params: [String: Double])] = [
        "body_tune": (cut: 2048, k: 8.41, provable: true, params: [:]),
        "strike_freq": (cut: 64, k: 27.88, provable: false, params: [:]),
        "strike_decay": (cut: 64, k: 23.32, provable: false, params: [:]),
        "strike_level": (cut: 64, k: 23.40, provable: false, params: [:]),
        "body_decay": (cut: 2048, k: 2.87, provable: true, params: lowPair),
        "body_spread": (cut: 2048, k: 8.21, provable: true, params: lowPair),
        "body_inharm": (cut: 2048, k: 2.54, provable: true, params: lowPair),
        "drive": (cut: 2048, k: 1346.93, provable: true, params: lowPair),
        "hp_freq": (cut: 2048, k: 17.45, provable: false, params: longModes),
    ]

    @Test("every target sweeps without clicks", arguments: [0, 1, 2, 3, 4, 6, 7, 8, 9])
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Self.kind, Int32(slot)))
        guard let c = Self.sweepCases[key] else {
            Issue.record("no sweep case for slot \(slot) '\(key)'"); return
        }
        let p = Self.engine.defaultParams.merging(c.params) { $1 }
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
