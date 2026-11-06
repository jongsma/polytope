import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Scanned stream")
struct ScannedStreamTests {
    static let engine = ScannedEngine()
    static let kind = Int32(GDSP_ENGINE_SCANNED)
    /// sc_masses is structural; sc_strike and sc_strike_pos are trigger-time
    /// targets (ruling 9), so they have no in-hit smoothing.
    static let structural: Set<String> = ["sc_masses"]
    static let atTrigger: Set<String> = ["sc_strike", "sc_strike_pos"]

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    @Test("slot table matches the Swift engine; sc_masses is structural")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind, structural: Self.structural)
        #expect(Self.key(0) == "sc_tune")
        #expect(gdsp_slot_count(Self.kind) == 12)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(ScannedEngine()).map(\.name))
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

    @Test("every mass count step matches", arguments: [16, 33, 64, 127, 128])
    func masses(m: Int) {
        var p = Self.engine.defaultParams
        p["sc_masses"] = Double(m)
        StreamedFidelity.check(Self.engine, "masses \(m)", p)
    }

    /// Review Focus 3.
    @Test("the stiffest, fastest, most nonlinear chain stays finite and matches")
    func extremes() {
        var p = Self.engine.defaultParams
        p["sc_masses"] = 128; p["sc_sim_speed"] = 4; p["sc_nonlin"] = 0.5
        p["sc_stiffness"] = 1; p["sc_damping"] = 0.9999; p["sc_strike"] = 1
        for shape in 0...7 {
            p["sc_shape"] = Double(shape)
            #expect(StreamedFidelity.streamed(Self.engine, p).allSatisfy { $0.isFinite })
            StreamedFidelity.check(Self.engine, "extremes shape \(shape)", p)
        }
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

    @Test("strike and strike position take the LFO at trigger, not inside the hit",
          arguments: ["sc_strike", "sc_strike_pos"])
    func triggerTime(key: String) {
        var p = Self.engine.defaultParams
        p["sc_nonlin"] = 0.3     // strike only changes the sound through the nonlinearity
        let s = Self.slot(key)
        let plain = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 0)
        let late = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: -0.5, fromBlock: 4)
        #expect(plain == late, "\(key): an offset after the trigger must not change the hit")
        let early = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: -0.5)
        #expect(early != plain, "\(key): an offset at the trigger must change the hit")
    }

    @Test("smoothing is wired for every in-hit target slot")
    func smoothingWired() {
        let s = StreamedSmoothing.setup(Self.engine, params: Self.engine.defaultParams)
        for slot in 0..<Int(gdsp_slot_count(Self.kind)) {
            let k = Self.key(slot)
            if Self.structural.contains(k) || Self.atTrigger.contains(k) { continue }
            let d = StreamedSmoothing.difference(Self.engine, slot: slot, setup: s)
            #expect(d.before == 0, "\(k)")
            #expect(d.after > 0, "\(k)")
        }
    }

    /// Sweep base: the defaults with the Sine shape (sc_shape 3).
    static let sweepParams = engine.defaultParams.merging(["sc_shape": 3]) { _, n in n }

    /// Filled from measurements by B2 plan ruling 6. Excludes sc_masses,
    /// sc_strike and sc_strike_pos. Measured 2026-10-15 (s = shipped,
    /// m = mutant, StreamedSweep.ratio); "sine" is the defaults with
    /// sc_shape 3 (sweepParams).
    ///
    /// | slot          | params | cut  | shipped  | mutant   | m / s | provable | k       |
    /// |---------------|--------|------|----------|----------|-------|----------|---------|
    /// | sc_tune       | sine   | 2048 |   38.589 |   47.391 |  1.23 | no       |   96.47 |
    /// | sc_stiffness  | sine   | 2048 |   28.034 |   24.718 |  0.88 | no       |   70.08 |
    /// | sc_damping    | sine   | 2048 |   49.886 |   51.784 |  1.04 | no       |  124.72 |
    /// | sc_nonlin     | sine   | 2048 |   16.909 |   44.776 |  2.65 | yes      |   27.52 |
    /// | sc_body_decay | sine   | 2048 |   42.068 |   42.346 |  1.01 | no       |  105.17 |
    /// | sc_brightness | sine   | 2048 |   43.618 |  108.512 |  2.49 | yes      |   68.80 |
    /// | sc_drive      | sine   | 2048 |  187.667 |  533.243 |  2.84 | yes      |  316.34 |
    /// | sc_hp         | sine   | 2048 |   20.210 |   20.453 |  1.01 | no       |   50.53 |
    /// | sc_sim_speed  | sine   | 2048 |   33.217 |   23.040 |  0.69 | no       |   83.04 |
    ///
    /// The floor is the scan itself: the chain is read with linear
    /// interpolation between masses, so the waveform has a kink at every
    /// mass crossing, and the physics steps every few samples. Smoothing
    /// cannot separate a sweep from that in either render. At the plain
    /// defaults (Pluck) only sc_brightness was provable (s 26.897,
    /// m 78.109); sc_nonlin was 1.20 and sc_drive 1.00. Lowering
    /// sc_brightness to 0.1 or 0.3 with Sine left only sc_drive provable
    /// (plus sc_brightness at 0.3).
    ///
    /// sc_stiffness (0.88) and sc_sim_speed (0.69) have m / s < 1 on the
    /// Sine base: the unsmoothed mutant reads lower than the shipped
    /// render, so their floor is the scan, not the smoothing.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "sc_tune": (cut: 2048, k: 96.47, provable: false),
        "sc_stiffness": (cut: 2048, k: 70.08, provable: false),
        "sc_damping": (cut: 2048, k: 124.72, provable: false),
        "sc_nonlin": (cut: 2048, k: 27.52, provable: true),
        "sc_body_decay": (cut: 2048, k: 105.17, provable: false),
        "sc_brightness": (cut: 2048, k: 68.80, provable: true),
        "sc_drive": (cut: 2048, k: 316.34, provable: true),
        "sc_hp": (cut: 2048, k: 50.53, provable: false),
        "sc_sim_speed": (cut: 2048, k: 83.04, provable: false),
    ]

    @Test("every in-hit target sweeps without clicks", arguments: Array(0..<12))
    func sweep(slot: Int) {
        let k = Self.key(slot)
        if Self.structural.contains(k) || Self.atTrigger.contains(k) { return }
        let c = Self.sweepCases[k]!
        let p = Self.sweepParams
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(k): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(k): mutant \(mutant) must fail k \(c.k)")
        }
    }
}
