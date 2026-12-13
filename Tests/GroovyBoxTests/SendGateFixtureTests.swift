import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ send gate (`gdsp_sendgate_*`) against its stored `sendgate`
/// fixtures (post-migration clean-up A). The fade is `start + Float(i) *
/// step` with explicit clamps and the add-back a plain multiply-add loop
/// (the portable ramp; `FXSendGatePortableRampTests` pins the values).
@Suite("Send gate fixtures")
struct SendGateFixtureTests {
    typealias F = TrackFXRender

    /// One run of a gated effect: outputs, the effect's own outputs (before
    /// the dry add-back), `begin` results and `current` after every block.
    struct Side {
        var l: [Float] = []
        var r: [Float] = []
        var effectL: [Float] = []
        var effectR: [Float] = []
        var began: [Bool] = []
        var current: [Float] = []
    }

    /// The effect between begin and end: a one-pole low-pass (coefficient
    /// 0.3), own state per side, so `E(0) != 0` after input.
    struct OnePole {
        var yl: Float = 0
        var yr: Float = 0
        mutating func run(_ l: inout [Float], _ r: inout [Float], _ n: Int) {
            for i in 0..<n {
                yl += 0.3 * (l[i] - yl)
                yr += 0.3 * (r[i] - yr)
                l[i] = yl
                r[i] = yr
            }
        }
    }

    struct Result {
        var cpp: Side
        var ungatedL: [Float]
        var ungatedR: [Float]
        var input: (l: [Float], r: [Float])
        /// Block start offsets.
        var starts: [Int]
        /// How the run was made (post-migration clean-up A fixtures).
        var made: FixtureMade
    }

    /// Drives a `gdsp_sendgate` on `TrackFXRender.input`, `target` set
    /// before block `atBlock`, next to the ungated effect.
    static func run(targets: [(atBlock: Int, target: Float)], blocks: [Int],
                    sampleRate: Int = 44100, settleAt: Set<Int> = [],
                    capacity: Int = Int(GDSP_MAX_FRAMES)) -> Result {
        let total = blocks.reduce(0, +)
        let input = F.input(frames: total, seed: 0x6A7E)
        let cg = gdsp_sendgate_create(Int32(capacity), Int32(sampleRate))!
        defer { gdsp_sendgate_destroy(cg) }
        var cpp = Side()
        var ec = OnePole(), eu = OnePole()
        var ungL: [Float] = [], ungR: [Float] = []
        var starts: [Int] = []
        var start = 0
        var schedule = FixtureSchedule()
        for (b, n) in blocks.enumerated() {
            starts.append(start)
            let flags = targets.filter { $0.atBlock == b }.map { "target=\($0.target)" }
                + (settleAt.contains(b) ? ["settle"] : [])
            schedule.block(frames: n, flags: flags.joined(separator: ","))
            for t in targets where t.atBlock == b {
                gdsp_sendgate_set_target(cg, t.target)
            }
            if settleAt.contains(b) {
                gdsp_sendgate_settle(cg)
            }
            let xl = Array(input.l[start..<(start + n)])
            let xr = Array(input.r[start..<(start + n)])

            var cl = xl, cr = xr
            let gc = cl.withUnsafeMutableBufferPointer { lp in
                cr.withUnsafeMutableBufferPointer { rp in
                    gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, Int32(n)) != 0
                }
            }
            ec.run(&cl, &cr, n)
            cpp.effectL += cl; cpp.effectR += cr
            if gc {
                cl.withUnsafeMutableBufferPointer { lp in
                    cr.withUnsafeMutableBufferPointer { rp in
                        gdsp_sendgate_end(cg, lp.baseAddress, rp.baseAddress, Int32(n))
                    }
                }
            }
            cpp.l += cl; cpp.r += cr
            cpp.began.append(gc); cpp.current.append(gdsp_sendgate_current(cg))

            var ul = xl, ur = xr
            eu.run(&ul, &ur, n)
            ungL += ul; ungR += ur
            start += n
        }
        return Result(cpp: cpp, ungatedL: ungL, ungatedR: ungR,
                      input: input, starts: starts,
                      made: schedule.made(unit: "sendgate", type: nil, sampleRate: sampleRate, input: input,
                                          notes: "one-pole effect (0.3) between begin and end, capacity \(capacity)"))
    }

    /// Peak |a - b| over both channels in dB re 1.0 (-inf when identical).
    static func peakDB(_ a: [Float], _ b: [Float]) -> Double {
        precondition(a.count == b.count)
        var peak: Double = 0
        for (x, y) in zip(a, b) {
            if x.isNaN != y.isNaN { return .infinity }
            peak = max(peak, abs(Double(x) - Double(y)))
        }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// The C++ gate's output and per-block gain against the `sendgate`
    /// fixture (post-migration clean-up A).
    static func expectFixture(_ res: Result, _ label: String, function: String = #function,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        Fixture.expect("sendgate", F.fixtureKey(function, label), l: res.cpp.l, r: res.cpp.r, made: res.made,
                       extra: [("current", res.cpp.current)], input: res.input,
                       sourceLocation: sourceLocation)
    }

    static let mixedSizes = [64, 221, 220, 1, 4096]
    static func sizes(_ count: Int, _ pool: [Int] = mixedSizes) -> [Int] {
        (0..<count).map { pool[$0 % pool.count] }
    }

    @Test func openSettledDoesNothing() {
        let res = Self.run(targets: [(0, 1)], blocks: Self.sizes(10))
        Self.expectFixture(res, "openSettled")
        #expect(res.cpp.began.allSatisfy { !$0 })
        // Open and settled: the output is the plain effect, bit for bit.
        #expect(res.cpp.l.map(\.bitPattern) == res.ungatedL.map(\.bitPattern))
        #expect(res.cpp.r.map(\.bitPattern) == res.ungatedR.map(\.bitPattern))
    }

    @Test("sendgate fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func sendgatePerturbationProof() {
        guard !Fixture.recording else { return }
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: Self.sizes(16))
        FixtureProof.perturbation("sendgate", "closeAndReopen/closeAndReopen", l: res.cpp.l, r: res.cpp.r,
                                  made: res.made, extra: [("current", res.cpp.current)])
    }

    @Test("sendgate fixtures: one changed sample outside the capture fails here")
    func sendgateSingleSampleProof() {
        guard !Fixture.recording else { return }
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: Self.sizes(16))
        FixtureProof.singleSample("sendgate", "closeAndReopen/closeAndReopen", l: res.cpp.l, r: res.cpp.r,
                                  made: res.made, extra: [("current", res.cpp.current)])
    }

    @Test func closeAndReopen() {
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: Self.sizes(16))
        Self.expectFixture(res, "closeAndReopen")
        #expect(res.cpp.began.contains(true))
    }

    @Test func reverseMidRamp() {
        // 221-sample ramp: 1 -> 0 at block 1, back to 1 at block 3 (110
        // samples in), then 1 -> 0 again at block 4 while still opening.
        let blocks = [64] + Array(repeating: 55, count: 12) + [512, 512]
        let res = Self.run(targets: [(1, 0), (3, 1), (4, 0)], blocks: blocks)
        Self.expectFixture(res, "reverseMidRamp")
        // The ramp really reversed twice before landing.
        #expect(res.cpp.current[2] > 0 && res.cpp.current[2] < 1)
        #expect(res.cpp.current[3] > res.cpp.current[2] && res.cpp.current[3] < 1)
        #expect(res.cpp.current[4] < res.cpp.current[3])
        #expect(res.cpp.current.last == 0)
    }

    @Test func settledClosedPassesDry() {
        let blocks = Self.sizes(12)
        let res = Self.run(targets: [(1, 0)], blocks: blocks)
        Self.expectFixture(res, "settledClosedPassesDry")
        var checked = 0
        for b in 1..<blocks.count where b > 1 && res.cpp.current[b - 1] == 0 {
            // Settled closed before this block: out = E(0) + x.
            for i in res.starts[b]..<(res.starts[b] + blocks[b]) {
                #expect(res.cpp.l[i] == res.cpp.effectL[i] + res.input.l[i])
                #expect(res.cpp.r[i] == res.cpp.effectR[i] + res.input.r[i])
            }
            checked += 1
        }
        #expect(checked >= 5)
    }

    @Test func settleSnaps() {
        let cg = gdsp_sendgate_create(Int32(GDSP_MAX_FRAMES), 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        gdsp_sendgate_set_target(cg, 0)
        gdsp_sendgate_settle(cg)
        #expect(gdsp_sendgate_current(cg) == 0)
        let x = F.input(frames: 256, seed: 3)
        // Settled closed: the effect sees silence at once, no ramp.
        var cl = x.l, cr = x.r
        let began = cl.withUnsafeMutableBufferPointer { lp in
            cr.withUnsafeMutableBufferPointer { rp in
                gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, 256)
            }
        }
        #expect(began == 1)
        #expect(cl.allSatisfy { $0 == 0 } && cr.allSatisfy { $0 == 0 })
    }

    @Test func oversizeCallIsRefused() {
        let cg = gdsp_sendgate_create(Int32(GDSP_MAX_FRAMES) * 4, 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        gdsp_sendgate_set_target(cg, 0)
        let n = Int(GDSP_MAX_FRAMES) + 1
        let x = F.input(frames: n, seed: 5)
        for frames in [Int32(n), 0, -3] {
            var l = x.l, r = x.r
            let began = l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, frames)
                }
            }
            #expect(began == 0, "frames \(frames)")
            #expect(l.map(\.bitPattern) == x.l.map(\.bitPattern))
            #expect(r.map(\.bitPattern) == x.r.map(\.bitPattern))
        }
        // Capacity is clamped to the fixed scratch: GDSP_MAX_FRAMES still runs.
        var l = Array(x.l.prefix(Int(GDSP_MAX_FRAMES))), r = Array(x.r.prefix(Int(GDSP_MAX_FRAMES)))
        let began = l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, Int32(GDSP_MAX_FRAMES))
            }
        }
        #expect(began == 1)
        #expect(gdsp_sendgate_current(cg) < 1)
    }

    @Test func gateReallyGates() {
        let blocks = Self.sizes(16)
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: blocks)
        // Blocks 4...8: settled closed (the 221-sample ramp ends inside
        // blocks 2-3). The gated output is not the open effect.
        let lo = res.starts[4], hi = res.starts[9]
        let d = Self.peakDB(Array(res.cpp.l[lo..<hi]), Array(res.ungatedL[lo..<hi]))
        #expect(d > -40, "closed gate peak diff to ungated \(d) dB")
        #expect(res.cpp.current[8] == 0)
    }

    @Test func rampLengthFollowsSampleRate() {
        let res = Self.run(targets: [(2, 0), (9, 1)],
                           blocks: Self.sizes(16, [64, 480, 479, 1, 4096]), sampleRate: 96000)
        Self.expectFixture(res, "96 kHz")
        #expect(res.cpp.current.contains { $0 > 0 && $0 < 1 })
    }

    /// A NaN target holds the gain where it is (the clamp's min / max order).
    @Test func nanTarget() {
        let res = Self.run(targets: [(2, .nan), (5, 0), (8, .nan), (11, 1)], blocks: Self.sizes(16))
        Self.expectFixture(res, "nanTarget")
        #expect(res.cpp.began.contains(true))
        // A NaN target holds the gain where it is: no NaN reaches the output.
        #expect(res.cpp.l.allSatisfy { $0.isFinite })
        #expect(res.cpp.current[3] == 1 && res.cpp.current[7] == 0 && res.cpp.current[10] == 0)
    }

    /// A fractional target ramps to it and holds there, gating every block.
    @Test func fractionalTarget() {
        let res = Self.run(targets: [(1, 0.5), (8, 0.25), (12, 1)], blocks: Self.sizes(16))
        Self.expectFixture(res, "fractionalTarget")
        #expect(res.cpp.current[6] == 0.5)
        #expect(res.cpp.began[2...7].allSatisfy { $0 })
    }

    /// Out-of-range targets clamp to [0, 1].
    @Test func outOfRangeTarget() {
        let res = Self.run(targets: [(1, -3), (6, 2.5), (10, -0.001), (13, 1e9)],
                           blocks: Self.sizes(16))
        Self.expectFixture(res, "outOfRangeTarget")
        #expect(res.cpp.current[5] == 0)
        #expect(res.cpp.current[9] == 1)
        #expect(res.cpp.current.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    /// A capacity below GDSP_MAX_FRAMES: blocks up to it run and match
    /// their fixture; the gate refuses one past it.
    @Test func capacityBelowMax() {
        let cap = 256
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: Self.sizes(16, [64, 256, 221, 1, 255]),
                           capacity: cap)
        Self.expectFixture(res, "capacity \(cap)")
        #expect(res.cpp.began.contains(true))
        let cg = gdsp_sendgate_create(Int32(cap), 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        gdsp_sendgate_set_target(cg, 0)
        let x = F.input(frames: cap + 1, seed: 7)
        for frames in [cap + 1, cap] {
            var l = x.l, r = x.r
            let began = l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, Int32(frames))
                }
            }
            #expect(began == (frames <= cap ? 1 : 0), "frames \(frames)")
            if frames > cap { #expect(l.map(\.bitPattern) == x.l.map(\.bitPattern)) }
        }
    }

    /// A zero-capacity gate (as an un-init'ed one, such as the master lane's)
    /// is inert: closed, `begin` refuses every block and `end` leaves the
    /// buffers as they are.
    @Test func zeroCapacityGateIsInert() {
        let cg = gdsp_sendgate_create(0, 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        gdsp_sendgate_set_target(cg, 0)
        let x = F.input(frames: 64, seed: 11)
        for frames in [1, 64] {
            var l = x.l, r = x.r
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    #expect(gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, Int32(frames)) == 0)
                    gdsp_sendgate_end(cg, lp.baseAddress, rp.baseAddress, Int32(frames))
                }
            }
            #expect(l.map(\.bitPattern) == x.l.map(\.bitPattern), "frames \(frames)")
            #expect(r.map(\.bitPattern) == x.r.map(\.bitPattern), "frames \(frames)")
        }
    }

    @Test func gateDoesNotAllocate() {
        let cg = gdsp_sendgate_create(Int32(GDSP_MAX_FRAMES), 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let x = F.input(frames: n, seed: 9)
        for i in 0..<n { l[i] = x.l[i]; r[i] = x.r[i] }
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for b in 0..<200 {
            if b % 7 == 0 { gdsp_sendgate_set_target(cg, (b / 7) % 2 == 0 ? 0 : 1) }
            if gdsp_sendgate_begin(cg, l, r, Int32(n)) != 0 {
                gdsp_sendgate_end(cg, l, r, Int32(n))
            }
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
    }
}
