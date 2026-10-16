import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Pulsar stream")
struct PulsarStreamTests {
    static let engine = PulsarEngine()
    static let kind = Int32(GDSP_ENGINE_PULSAR)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    /// Params for one slot's smoothing and sweep checks: the defaults with
    /// the pulsaret noise off, so the default noise does not set the
    /// curvature floor (pu_noise keeps its default 0.03 so its own sweep
    /// acts); the masking rate acts only with masking on.
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key != "pu_noise" { p["pu_noise"] = 0 }
        if key == "pu_mask_rate" { p["pu_masking"] = 0.5 }
        return p
    }

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(Self.key(0) == "pu_tune")
        #expect(gdsp_slot_count(Self.kind) == 12)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(PulsarEngine()).map(\.name))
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

    @Test("masking, full noise and every shape match", arguments: 0...3)
    func busyCase(shape: Int) {
        var p = Self.engine.defaultParams
        p["pu_shape"] = Double(shape); p["pu_masking"] = 1; p["pu_mask_rate"] = 7
        p["pu_noise"] = 0.5; p["pu_width"] = 2
        StreamedFidelity.check(Self.engine, "busy shape \(shape)", p)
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

    /// Review Focus 1: full-depth Tune LFO at the lowest and highest notes.
    @Test("a full-depth Tune LFO keeps every period sounding", arguments: [Float(32.70), Float(246.94)])
    func tuneExtremes(hz: Float) {
        for offset in [-1.0, 1.0] {
            let x = StreamedFidelity.modulatedHit(Self.engine, params: Self.engine.defaultParams,
                                                  slot: 0, offset: offset, hz: hz)
            #expect(x.allSatisfy { $0.isFinite })
            // Every 0.1 s window in the first 0.5 s has signal.
            for w in 0..<5 {
                let win = x[(w * 4410)..<((w + 1) * 4410)]
                #expect(win.map { abs($0) }.max()! > 1e-4, "offset \(offset) window \(w)")
            }
        }
    }

    /// Review Focus 4: a noise LFO crossing 0.001 mid-hit.
    @Test("a noise LFO from mid-hit keeps the samples before it exact")
    func noiseCrossing() {
        var p = Self.engine.defaultParams
        p["pu_noise"] = 0
        let s = Self.slot("pu_noise")
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let mod = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0.5, fromBlock: 8)
        #expect(Array(plain[0..<(8 * 512)]) == Array(mod[0..<(8 * 512)]))
        #expect(plain != mod)
        #expect(mod.allSatisfy { $0.isFinite })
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

    /// Filled from measurements by B2 plan ruling 6: m / s >= 2 makes a
    /// slot provable with k = sqrt(s * m); otherwise k = 2.5 * s, not
    /// provable. Measured 2026-10-15 with `params(for:)`, cut 2048 (s =
    /// shipped, m = mutant, StreamedSweep.ratio). "noise 0" is the defaults
    /// with pu_noise 0; pu_noise sweeps from its default 0.03; pu_mask_rate
    /// sweeps with pu_masking 0.5.
    ///
    /// | slot           | params               | cut  | shipped  | mutant   | m / s | provable | k       |
    /// |----------------|----------------------|------|----------|----------|-------|----------|---------|
    /// | pu_tune        | noise 0              | 2048 |   22.920 |   19.520 |  0.85 | no       |   57.30 |
    /// | pu_duty        | noise 0              | 2048 |   27.525 |   28.273 |  1.03 | no       |   68.81 |
    /// | pu_formant     | noise 0              | 2048 |   32.282 |   33.936 |  1.05 | no       |   80.70 |
    /// | pu_formant_mix | noise 0              | 2048 |   15.928 |   32.724 |  2.05 | yes      |   22.83 |
    /// | pu_masking     | noise 0              | 2048 |  705.859 |  742.762 |  1.05 | no       | 1764.65 |
    /// | pu_mask_rate   | noise 0, masking 0.5 | 2048 |   26.672 |   30.238 |  1.13 | no       |   66.68 |
    /// | pu_body_decay  | noise 0              | 2048 |   24.387 |   23.030 |  0.94 | no       |   60.97 |
    /// | pu_brightness  | noise 0              | 2048 |   19.143 |  108.788 |  5.68 | yes      |   45.63 |
    /// | pu_noise       | defaults             | 2048 |   24.125 |   31.779 |  1.32 | no       |   60.31 |
    /// | pu_drive       | noise 0              | 2048 | 2162.592 | 2472.548 |  1.14 | no       | 5406.48 |
    /// | pu_hp          | noise 0              | 2048 |   22.347 |   22.347 |  1.00 | no       |   55.87 |
    /// | pu_width       | noise 0              | 2048 |   31.611 |   26.795 |  0.85 | no       |   79.03 |
    ///
    /// The period-latched slots (pu_tune, pu_duty, pu_formant, pu_masking,
    /// pu_mask_rate, pu_width) move in whole-sample steps at the period
    /// rate in both renders (B5 ruling 1), so smoothing cannot separate
    /// them; that is expected. pu_formant_mix is latched too but still
    /// provable: unsmoothed, the latched oscillator frequency jumps by a
    /// whole block step. For the other unprovable slots the floor is the
    /// signal itself: each pulsaret starts out of silence once per period.
    /// pu_masking and pu_drive have a high floor in both renders: full
    /// masking shrinks the pulsaret to a few samples, and drive 11 clips
    /// the pulses. At the plain defaults (pu_noise 0.03) only pu_brightness
    /// was provable (s 22.156, m 105.768); pu_formant_mix was not (0.86).
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "pu_tune": (cut: 2048, k: 57.30, provable: false),
        "pu_duty": (cut: 2048, k: 68.81, provable: false),
        "pu_formant": (cut: 2048, k: 80.70, provable: false),
        "pu_formant_mix": (cut: 2048, k: 22.83, provable: true),
        "pu_masking": (cut: 2048, k: 1764.65, provable: false),
        "pu_mask_rate": (cut: 2048, k: 66.68, provable: false),
        "pu_body_decay": (cut: 2048, k: 60.97, provable: false),
        "pu_brightness": (cut: 2048, k: 45.63, provable: true),
        "pu_noise": (cut: 2048, k: 60.31, provable: false),
        "pu_drive": (cut: 2048, k: 5406.48, provable: false),
        "pu_hp": (cut: 2048, k: 55.87, provable: false),
        "pu_width": (cut: 2048, k: 79.03, provable: false),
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
