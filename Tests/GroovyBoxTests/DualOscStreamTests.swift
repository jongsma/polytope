import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("DualOscNoise stream")
struct DualOscStreamTests {
    static let engine = DualOscNoise()

    @Test("slot table matches the Swift engine")
    func slotTable() {
        StreamedFidelity.checkSlotTable(Self.engine, kind: Int32(GDSP_ENGINE_DUALOSC))
    }

    @Test("streamed hit matches the seeded Swift render",
          arguments: StreamedFidelity.cases(DualOscNoise()).map(\.name))
    func fidelity(name: String) {
        let p = StreamedFidelity.cases(Self.engine).first { $0.name == name }!.params
        StreamedFidelity.check(Self.engine, name, p)
    }

    /// Wire suppressed (head_wire, wire_decay at their minimums, no ring) so
    /// the noise does not mask the head; body off, so its structural cut at
    /// 6174 samples does not land inside the measured window.
    static let headIsolated: [String: Double] = [
        "head_wire": 0.1, "wire_ring": 0, "wire_decay": 0.04,
        "head_ring": 1, "head_decay": 0.2, "body_level": 0,
    ]
    /// Wire suppressed as above. body_decay 0.065 puts the unmodulated body
    /// cut at 11466 samples, 441 after the next trigger and so before the
    /// cut of the next window: the measured windows hold the decaying body
    /// but not Swift's abrupt cut (with 0.12 it lands at 10143 of the next
    /// window and dominates body_freq: shipped 130.2).
    static let bodyIsolated: [String: Double] = [
        "head_wire": 0.1, "wire_ring": 0, "wire_decay": 0.04, "body_decay": 0.065,
    ]

    /// Filled from measurements by the rule in plan ruling 6: mutant / shipped
    /// >= 2 gives k = sqrt(shipped x mutant) and the mutant must fail it;
    /// otherwise k = 2.5 x shipped, a sanity bound only. `params` are
    /// overrides on the defaults. Measured 2026-10-13 (B2 Task 5, fix round 2):
    ///
    /// | slot        | params   | cut  |  shipped |   mutant |  m / s | provable |
    /// |-------------|----------|------|----------|----------|--------|----------|
    /// | head_freq   | head iso | 1024 |   47.794 |   41.531 |   0.87 | no       |
    /// | head_freq2  | head iso | 1024 |   48.037 |   50.729 |   1.06 | no       |
    /// | coupling    | head iso | 1024 |   34.714 |  322.207 |   9.28 | yes      |
    /// | head_decay  | head iso | 1024 |   21.442 |   21.102 |   0.98 | no       |
    /// | head_ring   | head iso | 1024 |   22.298 |   26.579 |   1.19 | no       |
    /// | wire_decay  | defaults |  256 |    6.141 |    6.632 |   1.08 | no       |
    /// | head_wire   | defaults |  256 |    6.622 |   11.874 |   1.79 | no       |
    /// | wire_tone   | defaults |  256 |    6.953 |    9.911 |   1.43 | no       |
    /// | wire_ring   | defaults |  256 |    6.184 |    6.497 |   1.05 | no       |
    /// | body_level  | body iso | 1024 |    9.316 |  413.186 |  44.35 | yes      |
    /// | body_freq   | body iso | 1024 |   10.159 |    8.350 |   0.82 | no       |
    /// | body_decay  | body iso | 1024 |   10.430 |   10.115 |   0.97 | no       |
    /// | drive       | defaults |  256 |    6.025 |   26.357 |   4.37 | yes      |
    /// | fold_amt    | defaults |  256 |    5.901 |    7.242 |   1.23 | no       |
    ///
    /// Head and body values are the same at cuts 256-4096. Unmodulated, the
    /// head-isolated hit already has a spike ratio of 35.6 at every cut up to
    /// 10240: the curvature metric against a local median is large on a
    /// clean two-tone sine. A block step in a frequency or decay rate is a
    /// slope change, not a jump, so it stays under that floor; only coupling
    /// (a phase-offset jump) and body_level (an amplitude jump) prove. With
    /// the defaults (wire on) every head and body slot was at the noise
    /// floor (m / s 0.88-1.08, shipped ~6) except body_level. Wire slots,
    /// drive and fold_amt keep the defaults at cut 256: the wire is present
    /// throughout, and the noise floor of the spike ratio is about 5.7.
    /// body_decay before ruling E was shipped 34.351 / mutant 30.190 at the
    /// defaults: the click at the base cut.
    static let sweepCases: [String: (cut: Int, k: Float, provable: Bool, params: [String: Double])] = [
        "head_freq": (cut: 1024, k: 119.49, provable: false, params: headIsolated),
        "head_freq2": (cut: 1024, k: 120.09, provable: false, params: headIsolated),
        "coupling": (cut: 1024, k: 105.76, provable: true, params: headIsolated),
        "head_decay": (cut: 1024, k: 53.61, provable: false, params: headIsolated),
        "head_ring": (cut: 1024, k: 55.75, provable: false, params: headIsolated),
        "wire_decay": (cut: 256, k: 15.35, provable: false, params: [:]),
        "head_wire": (cut: 256, k: 16.56, provable: false, params: [:]),
        "wire_tone": (cut: 256, k: 17.38, provable: false, params: [:]),
        "wire_ring": (cut: 256, k: 15.46, provable: false, params: [:]),
        "body_level": (cut: 1024, k: 62.04, provable: true, params: bodyIsolated),
        "body_freq": (cut: 1024, k: 25.40, provable: false, params: bodyIsolated),
        "body_decay": (cut: 1024, k: 26.08, provable: false, params: bodyIsolated),
        "drive": (cut: 256, k: 12.60, provable: true, params: [:]),
        "fold_amt": (cut: 256, k: 14.75, provable: false, params: [:]),
    ]

    @Test("every target sweeps without clicks", arguments: Array(0..<14))
    func sweep(slot: Int) {
        let key = String(cString: gdsp_slot_key(Int32(GDSP_ENGINE_DUALOSC), Int32(slot)))
        let c = Self.sweepCases[key]!
        let p = Self.engine.defaultParams.merging(c.params) { $1 }
        let shipped = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: true)
        #expect(shipped < c.k, "\(key): shipped \(shipped), k \(c.k)")
        if c.provable {
            let mutant = StreamedSweep.ratio(Self.engine, params: p, slot: slot, cut: c.cut, smooth: false)
            #expect(mutant >= c.k, "\(key): mutant \(mutant) must fail k \(c.k)")
        }
    }

    @Test("hostile params render finite")
    func hostile() {
        StreamedFidelity.checkHostile(Self.engine, kind: Int32(GDSP_ENGINE_DUALOSC))
    }

    @Test("body cut follows the base body_decay at trigger, not the LFO")
    func bodyCutIsStructural() {
        // A full-depth offset on body_decay changes the envelope, not where
        // the body stops: the tail after the base cut is body-free.
        let e = DualOscNoise()
        var p = e.defaultParams
        p["body_level"] = 1; p["head_wire"] = 0.1; p["wire_ring"] = 0
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: e, params: p, drift: 0, trackName: "snare")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let slot = Int(StreamedEngines.slotKeys(for: e)!.firstIndex(of: "body_decay")!)
        offsets[slot] = 1
        let ev = [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: -1,
                            velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)]
        let tags = gdspRowTags(e.streamKind)
        ev.withUnsafeBufferPointer { evp in
            offsets.withUnsafeMutableBufferPointer {
                gdsp_render(h, evp.baseAddress, 1, $0.baseAddress, Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
            }
        }
        #expect(Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512)).allSatisfy { $0.isFinite })

        // Over the whole hit: after the base cut (4 x the default body_decay;
        // 6174 samples at 0.035 s) plus the 55 Hz high-pass settling, the
        // modulated hit equals the unmodulated one. A live cut (0.12 s ->
        // 21168) would keep the body.
        let mod = Self.hit(p, slot: slot, offset: 1)
        let base = Self.hit(p, slot: slot, offset: 0)
        let cut = Self.baseBodyN
        #expect(mod.allSatisfy { $0.isFinite })
        #expect(StreamedFidelity.relRMSdB(Array(base[0..<cut]), Array(mod[0..<cut])) > -40,
                "the offset must change the body envelope before the cut")
        let tail = (cut + 2048)..<22016
        #expect(StreamedFidelity.relRMSdB(Array(base[tail]), Array(mod[tail])) <= -60)
    }

    /// Body-dominated at the cut: head long gone, wire short and quiet.
    static var fadeParams: [String: Double] {
        var p = engine.defaultParams
        p["body_level"] = 1; p["head_wire"] = 0.1; p["wire_ring"] = 0; p["wire_decay"] = 0.04
        return p
    }

    /// The structural body cut of the default params: Swift's
    /// `Int(sr * max(body_decay, 0.005) * 4)`.
    static var baseBodyN: Int {
        Int(Float(44100) * Float(max(engine.defaultParams["body_decay"]!, 0.005)) * 4)
    }

    /// Largest sample step over [at - 2, at + 2], relative to the peak level
    /// over [bodyN - 512, bodyN - 64).
    static func stepRatio(_ y: [Float], at: Int) -> (step: Float, level: Float) {
        let n = baseBodyN
        let level = y[(n - 512)..<(n - 64)].map { abs($0) }.max()!
        let step = (at - 2...at + 2).map { abs(y[$0] - y[$0 - 1]) }.max()!
        return (step, level)
    }

    @Test("a modulated body_decay fades the body into the cut (ruling E)")
    func bodyCutFades() {
        // With a full-depth offset the live decay is 0.12 s, so the body is
        // still at about 30% of its level at the base cut; without the fade
        // it stops in one sample.
        let slot = Int(StreamedEngines.slotKeys(for: Self.engine)!.firstIndex(of: "body_decay")!)
        let y = Self.hit(Self.fadeParams, slot: slot, offset: 1)
        let r = Self.stepRatio(y, at: Self.baseBodyN)
        #expect(r.level > 0.05, "the body must be audible before the cut")
        #expect(r.step < 0.05 * r.level, "step at the cut \(r.step) vs level \(r.level)")
    }

    @Test("a latch inside the fade window fades from 1 over the samples left (ruling E)")
    func bodyFadeLatchesLate() throws {
        // The offset starts at the first block boundary inside the last 64
        // body samples, so the latch sets mid-window: no step there or at the cut.
        let slot = Int(StreamedEngines.slotKeys(for: Self.engine)!.firstIndex(of: "body_decay")!)
        let n = Self.baseBodyN
        let firstBlock = (n - 64 + 511) / 512
        let latchAt = firstBlock * 512
        try #require(latchAt < n, "no block boundary inside the fade window")
        let y = Self.hit(Self.fadeParams, slot: slot, offset: 1, fromBlock: firstBlock)
        let atLatch = Self.stepRatio(y, at: latchAt), atCut = Self.stepRatio(y, at: n)
        // Unmodulated until the latch, the body is near exp(-4) of its level
        // here, so the output level is low. Measured (B2 Task 5 fix round 2):
        // latch step 0.0010 vs level 0.048; with the latch-time fade start
        // removed (gain jumps 1 -> 30/64) the step is 0.0107.
        #expect(atLatch.level > 0.02, "the output must be audible before the cut")
        #expect(atLatch.step < 0.05 * atLatch.level, "step at the latch \(atLatch.step) vs \(atLatch.level)")
        #expect(atCut.step < 0.05 * atCut.level, "step at the cut \(atCut.step) vs \(atCut.level)")
    }

    /// One hit in 512-frame blocks on the "snare" track (the inputs the
    /// measured numbers in the comments above were taken with), with a
    /// constant offset on `slot` from block `fromBlock` on.
    static func hit(_ p: [String: Double], slot: Int, offset: Double, fromBlock: Int = 0) -> [Float] {
        StreamedFidelity.modulatedHit(engine, params: p, slot: slot, offset: offset, fromBlock: fromBlock,
                                      trackName: "snare")
    }
}
