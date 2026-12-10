import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ send gate (`gdsp_sendgate_*`, FX to C++ item 1, Task 4) against
/// the Swift `FXSendGate` it ports: bit identical. Both build the fade as
/// `start + Float(i) * step` with explicit clamps and the add-back as a
/// plain multiply-add loop (FX to C++ item 2, the portable ramp;
/// `FXSendGatePortableRampTests` pins the values).
@Suite("Send gate fidelity")
struct SendGateFidelityTests {
    typealias F = TrackFXFidelity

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
        var swift: Side
        var cpp: Side
        var ungatedL: [Float]
        var ungatedR: [Float]
        var input: (l: [Float], r: [Float])
        /// Block start offsets.
        var starts: [Int]
    }

    /// Drives a Swift `FXSendGate` and a `gdsp_sendgate` side by side on
    /// `TrackFXFidelity.input`, `target` set before block `atBlock`.
    static func run(targets: [(atBlock: Int, target: Float)], blocks: [Int],
                    sampleRate: Int = 44100, settleAt: Set<Int> = [],
                    capacity: Int = Int(GDSP_MAX_FRAMES)) -> Result {
        let total = blocks.reduce(0, +)
        let input = F.input(frames: total, seed: 0x6A7E)
        let sg = FXSendGate(capacity: capacity, sampleRate: sampleRate)
        let cg = gdsp_sendgate_create(Int32(capacity), Int32(sampleRate))!
        defer { gdsp_sendgate_destroy(cg) }
        var swift = Side(), cpp = Side()
        var es = OnePole(), ec = OnePole(), eu = OnePole()
        var ungL: [Float] = [], ungR: [Float] = []
        var starts: [Int] = []
        var start = 0
        for (b, n) in blocks.enumerated() {
            starts.append(start)
            for t in targets where t.atBlock == b {
                sg.target = t.target
                gdsp_sendgate_set_target(cg, t.target)
            }
            if settleAt.contains(b) {
                sg.settle()
                gdsp_sendgate_settle(cg)
            }
            let xl = Array(input.l[start..<(start + n)])
            let xr = Array(input.r[start..<(start + n)])

            var l = xl, r = xr
            let gs = sg.beginBlock(left: &l, right: &r, frameCount: n)
            es.run(&l, &r, n)
            swift.effectL += l; swift.effectR += r
            if gs { sg.endBlock(left: &l, right: &r, frameCount: n) }
            swift.l += l; swift.r += r
            swift.began.append(gs); swift.current.append(sg.current)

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
        return Result(swift: swift, cpp: cpp, ungatedL: ungL, ungatedR: ungR,
                      input: input, starts: starts)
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

    static func expectMatch(_ res: Result, _ label: String) {
        let d = max(peakDB(res.swift.l, res.cpp.l), peakDB(res.swift.r, res.cpp.r))
        #expect(res.swift.l.map(\.bitPattern) == res.cpp.l.map(\.bitPattern)
                && res.swift.r.map(\.bitPattern) == res.cpp.r.map(\.bitPattern),
                "\(label): not bit identical, peak diff \(d) dB")
        #expect(res.swift.began == res.cpp.began, "\(label): begin results differ")
        for (b, (s, c)) in zip(res.swift.current, res.cpp.current).enumerated() {
            // Bit for bit; two NaNs count as equal whatever their payload.
            #expect((s.isNaN && c.isNaN) || s.bitPattern == c.bitPattern,
                    "\(label): current at block \(b): \(s) vs \(c)")
        }
    }

    static let mixedSizes = [64, 221, 220, 1, 4096]
    static func sizes(_ count: Int, _ pool: [Int] = mixedSizes) -> [Int] {
        (0..<count).map { pool[$0 % pool.count] }
    }

    @Test func openSettledDoesNothing() {
        let res = Self.run(targets: [(0, 1)], blocks: Self.sizes(10))
        #expect(res.swift.began.allSatisfy { !$0 })
        #expect(res.cpp.began.allSatisfy { !$0 })
        // Open and settled: the output is the plain effect, bit for bit.
        #expect(res.cpp.l.map(\.bitPattern) == res.ungatedL.map(\.bitPattern))
        #expect(res.cpp.r.map(\.bitPattern) == res.ungatedR.map(\.bitPattern))
        #expect(res.swift.l.map(\.bitPattern) == res.cpp.l.map(\.bitPattern))
    }

    @Test func closeAndReopen() {
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: Self.sizes(16))
        Self.expectMatch(res, "closeAndReopen")
        #expect(res.cpp.began.contains(true))
    }

    @Test func reverseMidRamp() {
        // 221-sample ramp: 1 -> 0 at block 1, back to 1 at block 3 (110
        // samples in), then 1 -> 0 again at block 4 while still opening.
        let blocks = [64] + Array(repeating: 55, count: 12) + [512, 512]
        let res = Self.run(targets: [(1, 0), (3, 1), (4, 0)], blocks: blocks)
        Self.expectMatch(res, "reverseMidRamp")
        // The ramp really reversed twice before landing.
        #expect(res.cpp.current[2] > 0 && res.cpp.current[2] < 1)
        #expect(res.cpp.current[3] > res.cpp.current[2] && res.cpp.current[3] < 1)
        #expect(res.cpp.current[4] < res.cpp.current[3])
        #expect(res.cpp.current.last == 0)
    }

    @Test func settledClosedPassesDry() {
        let blocks = Self.sizes(12)
        let res = Self.run(targets: [(1, 0)], blocks: blocks)
        Self.expectMatch(res, "settledClosedPassesDry")
        var checked = 0
        for b in 1..<blocks.count where b > 1 && res.cpp.current[b - 1] == 0 {
            // Settled closed before this block: out = E(0) + x on both sides.
            for i in res.starts[b]..<(res.starts[b] + blocks[b]) {
                for side in [res.swift, res.cpp] {
                    #expect(side.l[i] == side.effectL[i] + res.input.l[i])
                    #expect(side.r[i] == side.effectR[i] + res.input.r[i])
                }
            }
            checked += 1
        }
        #expect(checked >= 5)
    }

    @Test func settleSnaps() {
        let sg = FXSendGate()
        let cg = gdsp_sendgate_create(Int32(GDSP_MAX_FRAMES), 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        sg.target = 0
        gdsp_sendgate_set_target(cg, 0)
        sg.settle()
        gdsp_sendgate_settle(cg)
        #expect(sg.current == 0)
        #expect(gdsp_sendgate_current(cg) == 0)
        let x = F.input(frames: 256, seed: 3)
        var l = x.l, r = x.r
        #expect(sg.beginBlock(left: &l, right: &r, frameCount: 256))
        // Settled closed: the effect sees silence at once, no ramp.
        #expect(l.allSatisfy { $0 == 0 } && r.allSatisfy { $0 == 0 })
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
        #expect(FXSendGate(sampleRate: 96000).rampSamples == 480)
        let res = Self.run(targets: [(2, 0), (9, 1)],
                           blocks: Self.sizes(16, [64, 480, 479, 1, 4096]), sampleRate: 96000)
        Self.expectMatch(res, "96 kHz")
        #expect(res.cpp.current.contains { $0 > 0 && $0 < 1 })
    }

    /// A NaN target behaves as in FXSendGate (Swift min / max order).
    @Test func nanTarget() {
        let res = Self.run(targets: [(2, .nan), (5, 0), (8, .nan), (11, 1)], blocks: Self.sizes(16))
        Self.expectMatch(res, "nanTarget")
        #expect(res.cpp.began.contains(true))
        // A NaN target holds the gain where it is: no NaN reaches the output.
        #expect(res.cpp.l.allSatisfy(\.isFinite) && res.swift.l.allSatisfy(\.isFinite))
        #expect(res.cpp.current[3] == 1 && res.cpp.current[7] == 0 && res.cpp.current[10] == 0)
    }

    /// A fractional target ramps to it and holds there, gating every block.
    @Test func fractionalTarget() {
        let res = Self.run(targets: [(1, 0.5), (8, 0.25), (12, 1)], blocks: Self.sizes(16))
        Self.expectMatch(res, "fractionalTarget")
        #expect(res.cpp.current[6] == 0.5)
        #expect(res.cpp.began[2...7].allSatisfy { $0 })
    }

    /// Out-of-range targets clamp to [0, 1].
    @Test func outOfRangeTarget() {
        let res = Self.run(targets: [(1, -3), (6, 2.5), (10, -0.001), (13, 1e9)],
                           blocks: Self.sizes(16))
        Self.expectMatch(res, "outOfRangeTarget")
        #expect(res.cpp.current[5] == 0)
        #expect(res.cpp.current[9] == 1)
        #expect(res.cpp.current.allSatisfy { $0 >= 0 && $0 <= 1 })
    }

    /// A capacity below GDSP_MAX_FRAMES: blocks up to it match the Swift
    /// gate; the C++ gate refuses one past it (the Swift one asserts).
    @Test func capacityBelowMax() {
        let cap = 256
        let res = Self.run(targets: [(2, 0), (9, 1)], blocks: Self.sizes(16, [64, 256, 221, 1, 255]),
                           capacity: cap)
        Self.expectMatch(res, "capacity \(cap)")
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
