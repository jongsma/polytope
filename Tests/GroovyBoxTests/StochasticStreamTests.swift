import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Stochastic stream")
struct StochasticStreamTests {
    static let engine = StochasticEngine()
    static let kind = Int32(GDSP_ENGINE_STOCHASTIC)

    static func key(_ slot: Int) -> String { String(cString: gdsp_slot_key(kind, Int32(slot))) }
    static func slot(_ key: String) -> Int {
        (0..<Int(gdsp_slot_count(kind))).first { Self.key($0) == key }!
    }

    /// Params for one slot's smoothing and sweep checks: the resonance
    /// frequency acts only with resonance on.
    static func params(for key: String) -> [String: Double] {
        var p = engine.defaultParams
        if key == "st_res_freq" { p["st_resonance"] = 0.5 }
        return p
    }

    @Test("slot table matches the Swift engine (percussion)")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Self.kind)
        #expect(gdsp_slot_count(Self.kind) == 11)
        #expect(gdsp_engine_is_tonal(Self.kind) == 0)
    }

    @Test("streamed hit matches the Swift render",
          arguments: StreamedFidelity.cases(StochasticEngine()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    @Test("every distribution with every interpolation matches", arguments: 0...23)
    func distInterp(combo: Int) {
        var p = Self.engine.defaultParams
        p["st_dist"] = Double(combo / 6); p["st_interp"] = Double(combo % 6)
        p["st_chaos"] = 0.8; p["st_walk"] = 0.5
        StreamedFidelity.check(Self.engine, "dist \(combo / 6) interp \(combo % 6)", p)
    }

    @Test("crush, resonance and fold together match")
    func postChain() {
        var p = Self.engine.defaultParams
        p["st_crush"] = 0.7; p["st_resonance"] = 0.8; p["st_res_freq"] = 2500; p["st_fold"] = 0.9
        StreamedFidelity.check(Self.engine, "post chain", p)
    }

    @Test("hostile params render finite")
    func hostile() { StreamedFidelity.checkHostile(Self.engine, kind: Self.kind) }

    @Test("out-of-range menu values render as the nearest valid one")
    func hostileDiscrete() { StreamedFidelity.checkHostileDiscrete(Self.engine, kind: Self.kind) }

    @Test("percussion setup: one calibration for every note slot")
    func percussionSetup() {
        let s = StreamedEngines.setup(engine: Self.engine, params: Self.engine.defaultParams,
                                      drift: 0, trackName: "perc")
        let g = withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
        #expect(g.allSatisfy { $0.isFinite && $0 > 0 })
        #expect(Set(g).count == 1)
    }

    /// Review Focus 2: a faster density past the trigger-time point count.
    /// Sample and hold with the post chain off and free jumps (walk 0, so
    /// the points do not sit on the +-1 rail): each new control point is a
    /// step in the output. A voice stuck on the last point (cap not lifted,
    /// ruling 6) leaves only the envelope through the high-pass. Measured
    /// 2026-10-15: shipped 718 tail steps above 0.01; with the cap lift
    /// disabled 0 (largest step 0.0).
    @Test("a density LFO past the trigger point count keeps the hit moving to its end")
    func densityPastCap() {
        var p = Self.engine.defaultParams
        p["st_body_decay"] = 1   // keep the tail audible
        p["st_interp"] = 0; p["st_crush"] = 0; p["st_resonance"] = 0; p["st_fold"] = 0; p["st_walk"] = 0
        let s = Self.slot("st_density")
        let x = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: 1, fromBlock: 2)
        #expect(x.allSatisfy { $0.isFinite })
        let n = StreamedFidelity.hitLength(Self.engine)   // modulatedHit pads to whole blocks
        let tail = Array(x[(n - 2205)..<n])
        let jumps = zip(tail.dropFirst(), tail).filter { abs($0 - $1) > Self.jumpThreshold }.count
        #expect(jumps > Self.minJumps, "tail jumps \(jumps)")
        let slow = StreamedFidelity.modulatedHit(Self.engine, params: p, slot: s, offset: -1, fromBlock: 2)
        #expect(slow.allSatisfy { $0.isFinite })
    }
    static let jumpThreshold: Float = 0.01
    static let minJumps = 500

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
    /// shipped, m = mutant, StreamedSweep.ratio). st_res_freq sweeps with
    /// st_resonance 0.5; every other slot from the defaults.
    ///
    /// | slot          | params        | cut  | shipped  | mutant   | m / s | provable | k        |
    /// |---------------|---------------|------|----------|----------|-------|----------|----------|
    /// | st_density    | defaults      | 2048 | 2111.452 | 2110.979 |  1.00 | no       |  5278.63 |
    /// | st_walk       | defaults      | 2048 |  605.544 |  690.851 |  1.14 | no       |  1513.86 |
    /// | st_step       | defaults      | 2048 | 1938.363 | 1623.101 |  0.84 | no       |  4845.91 |
    /// | st_resonance  | defaults      | 2048 |  188.696 | 5542.411 | 29.37 | yes      |  1022.66 |
    /// | st_res_freq   | resonance 0.5 | 2048 |  448.870 |  448.870 |  1.00 | no       |  1122.17 |
    /// | st_body_decay | defaults      | 2048 |  301.752 |  307.658 |  1.02 | no       |   754.38 |
    /// | st_chaos      | defaults      | 2048 | 1099.432 | 1099.421 |  1.00 | no       |  2748.58 |
    /// | st_crush      | defaults      | 2048 | 4087.039 | 5172.129 |  1.27 | no       | 10217.60 |
    /// | st_drive      | defaults      | 2048 | 2671.608 | 2671.343 |  1.00 | no       |  6679.02 |
    /// | st_hp         | defaults      | 2048 |  374.747 |  374.088 |  1.00 | no       |   936.87 |
    /// | st_fold       | defaults      | 2048 |  157.333 | 8947.979 | 56.87 | yes      |  1186.51 |
    ///
    /// The signal is a random walk of control points 22 samples apart at
    /// the default density, so its own curvature sets a high floor in both
    /// renders and only the two mix slots that jump the waveform (resonance
    /// and fold) separate. st_density, st_walk, st_step and st_chaos act
    /// per control point (B5 ruling 6) and st_crush moves in quantiser
    /// steps (ruling 10), so smoothing cannot separate them; that is
    /// expected. A calmer base (st_interp 1 linear, st_chaos 0) made no
    /// further slot provable: its best m / s was 1.76 (st_step), so the
    /// table keeps the defaults.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool)] = [
        "st_density": (cut: 2048, k: 5278.63, provable: false),
        "st_walk": (cut: 2048, k: 1513.86, provable: false),
        "st_step": (cut: 2048, k: 4845.91, provable: false),
        "st_resonance": (cut: 2048, k: 1022.66, provable: true),
        "st_res_freq": (cut: 2048, k: 1122.17, provable: false),
        "st_body_decay": (cut: 2048, k: 754.38, provable: false),
        "st_chaos": (cut: 2048, k: 2748.58, provable: false),
        "st_crush": (cut: 2048, k: 10217.60, provable: false),
        "st_drive": (cut: 2048, k: 6679.02, provable: false),
        "st_hp": (cut: 2048, k: 936.87, provable: false),
        "st_fold": (cut: 2048, k: 1186.51, provable: true),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<11))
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
