import Testing
import Foundation
import Accelerate
import GroovyDSP
@testable import GroovyBox

/// The send gate's portable ramp (FX to C++ item 2, Task 7; design
/// "Apple routines the C++ cannot match", user decision 2026-12-10).
///
/// `FXSendGate` used to build its fade with `vDSP_vramp` + `vDSP_vclip`,
/// whose internal arithmetic portable C++ cannot reproduce. It now uses
/// the plain loop `start + Float(i) * step` with explicit clamps, written
/// identically in `Sources/GroovyDSP/SendGate.cpp`. This suite:
/// - measures what the swap does to the sound of every delay and reverb
///   behind a gate (the figures go on the batch hand-check list), against
///   the old vDSP gate: an `FXSendGate` created under the debug-only
///   `FXSendGate.legacyVDSPForTesting`, which runs the same vDSP calls,
///   operands and order as the gate before FX to C++ item 2 (the
///   portable ramp); measured figures in
///   docs/plans/2026-12-10-fx-to-cpp-2-plan.md, "As built: portable send gate";
/// - pins the new ramp with golden bit patterns on both sides (Swift gate
///   and the C++ gate through the C API), so a later non-Apple build of
///   GroovyDSP can be checked against them.
@Suite("Send gate portable ramp")
struct FXSendGatePortableRampTests {
    typealias F = TrackFXFidelity

    // MARK: driving one effect behind either gate

    /// begin / end / target / settle of one gate, so both gates drive the
    /// same render code.
    struct Gate {
        var setTarget: (Float) -> Void
        var begin: (inout [Float], inout [Float], Int) -> Bool
        var end: (inout [Float], inout [Float], Int) -> Void
        var current: () -> Float

        static func portable() -> Gate {
            let g = FXSendGate()
            return Gate(setTarget: { g.target = $0 },
                        begin: { g.beginBlock(left: &$0, right: &$1, frameCount: $2) },
                        end: { g.endBlock(left: &$0, right: &$1, frameCount: $2) },
                        current: { g.current })
        }

        /// The gate before FX to C++ item 2 (the portable ramp) (debug seam, see `FXSendGate`).
        static func legacy() -> Gate {
            let g = FXSendGate.$legacyVDSPForTesting.withValue(true) { FXSendGate() }
            return Gate(setTarget: { g.target = $0 },
                        begin: { g.beginBlock(left: &$0, right: &$1, frameCount: $2) },
                        end: { g.endBlock(left: &$0, right: &$1, frameCount: $2) },
                        current: { g.current })
        }
    }

    enum Kind: CustomStringConvertible {
        case delay(Int)
        case reverb(Int)
        var description: String {
            switch self {
            case .delay(let t): return "delay \(t)"
            case .reverb(let t): return "reverb \(t)"
            }
        }
    }

    /// One sequence of block sizes and send targets set before a block.
    struct Sequence {
        var name: String
        var blocks: [Int]
        var targets: [Int: Float]
    }

    /// Bypass close then open over mixed block sizes (the lane's
    /// `bypassOpenClose`), and a send close / open at 512 frames with a
    /// reversal mid-ramp.
    static let sequences: [Sequence] = [
        Sequence(name: "bypass close/open, mixed blocks",
                 blocks: (0..<40).map { [64, 221, 1, 4096][$0 % 4] },
                 targets: [3: 0, 20: 1]),
        Sequence(name: "send close/open, 512 blocks, reversal",
                 blocks: Array(repeating: 512, count: 60) + Array(repeating: 64, count: 20),
                 targets: [10: 0, 30: 1, 60: 0, 61: 1]),
    ]

    /// The effect of `kind` at its UI defaults (feedback raised on delays
    /// so the tail rings), rendered behind `gate` over `seq`.
    static func render(_ kind: Kind, _ seq: Sequence, gate: Gate) -> (l: [Float], r: [Float]) {
        let total = seq.blocks.reduce(0, +)
        let input = F.input(frames: total, seed: 0x6A7E)
        var process: (inout [Float], inout [Float], Int) -> Void
        switch kind {
        case .delay(let type):
            var fx = TrackFXUIState()
            fx.delayType = Double(type)
            var p = fx.delayParams(bpm: 120)
            p["dl_feedback"] = type == 4 ? 0.8 : 0.7
            let e = DelayProcessor.makeEffect(type: type, sampleRate: Const.sampleRate)!
            let prepared = Swift.type(of: e).prepare(p, previous: nil, sampleRate: Const.sampleRate)
            e.updateParams(p, prepared: prepared)
            process = { e.process(left: &$0, right: &$1, frameCount: $2, sampleRate: Const.sampleRate) }
        case .reverb(let type):
            var fx = TrackFXUIState()
            fx.reverbType = Double(type)
            let p = fx.reverbParams
            let e = ReverbProcessor.makeEffect(type: type, sampleRate: Const.sampleRate)!
            e.updateParams(p)
            process = { e.process(left: &$0, right: &$1, frameCount: $2, sampleRate: Const.sampleRate) }
        }
        var outL: [Float] = [], outR: [Float] = []
        var start = 0
        for (b, n) in seq.blocks.enumerated() {
            if let t = seq.targets[b] { gate.setTarget(t) }
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let gated = gate.begin(&l, &r, n)
            process(&l, &r, n)
            if gated { gate.end(&l, &r, n) }
            outL += l
            outR += r
            start += n
        }
        return (outL, outR)
    }

    static func peakDB(_ a: (l: [Float], r: [Float]), _ b: (l: [Float], r: [Float])) -> Double {
        var peak: Double = 0
        for i in 0..<a.l.count {
            if a.l[i].isNaN != b.l[i].isNaN || a.r[i].isNaN != b.r[i].isNaN { return .infinity }
            peak = max(peak, abs(Double(a.l[i]) - Double(b.l[i])), abs(Double(a.r[i]) - Double(b.r[i])))
        }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    static let kinds: [Kind] = (1...5).map { .delay($0) } + (1...6).map { .reverb($0) }

    /// The sound change of the ramp swap, per effect and sequence: the
    /// old vDSP gate against the portable gate around the same effect.
    /// Recorded (design: a case above -120 dB goes on the batch
    /// hand-check list), with a loose ceiling of -90 dB per case (the
    /// worst measured is Modal reverb, -96.3 dB), so a later gate change
    /// that makes the swap worse is caught. The check is that both renders are finite
    /// and the gate really gated (the closed tail differs from the open
    /// effect), so the figures are not measured on a no-op.
    @Test("sound change of the ramp swap per delay and reverb", arguments: kinds)
    func soundChange(kind: Kind) {
        for seq in Self.sequences {
            let old = Self.render(kind, seq, gate: .legacy())
            let new = Self.render(kind, seq, gate: .portable())
            let d = Self.peakDB(old, new)
            print("RAMPSWAP \(kind) | \(seq.name) | peak diff \(d) dB")
            #expect(d.isFinite || d == -.infinity, "\(kind) \(seq.name): NaN mismatch")
            #expect(d < -90, "\(kind) \(seq.name): the ramp swap moved the sound by \(d) dB")
            #expect(new.l.allSatisfy(\.isFinite) && new.r.allSatisfy(\.isFinite))
            let open = Self.render(kind, Sequence(name: "open", blocks: seq.blocks, targets: [:]),
                                   gate: .portable())
            #expect(Self.peakDB(open, new) > -60, "\(kind) \(seq.name): the gate never gated")
        }
    }

    // MARK: the ramp itself

    /// The gain the gate applies in one block, read by gating an input of
    /// ones (x * g with x = 1 is exact).
    static func gains(_ gate: Gate, target: Float, blocks: [Int]) -> [[Float]] {
        gate.setTarget(target)
        return blocks.map { n in
            var l = [Float](repeating: 1, count: n), r = l
            return gate.begin(&l, &r, n) ? l : []
        }
    }

    /// The portable gains are within a few ulp of the old vDSP gains (the
    /// swap is a last-bit change, not a different fade).
    @Test func portableRampIsALastBitChange() {
        var worst: Float = 0
        for target: Float in [0, 1] {
            for blocks in [[64, 221, 1, 4096], [512, 512], [1, 1, 1, 300], [220, 2]] {
                let oldGate = Gate.legacy(), newGate = Gate.portable()
                if target == 1 {
                    _ = Self.gains(oldGate, target: 0, blocks: [4096])
                    _ = Self.gains(newGate, target: 0, blocks: [4096])
                    _ = Self.gains(oldGate, target: 0, blocks: [1])
                    _ = Self.gains(newGate, target: 0, blocks: [1])
                }
                let o = Self.gains(oldGate, target: target, blocks: blocks)
                let n = Self.gains(newGate, target: target, blocks: blocks)
                #expect(o.map(\.count) == n.map(\.count))
                for (a, b) in zip(o, n) {
                    for (x, y) in zip(a, b) { worst = max(worst, abs(x - y)) }
                }
                #expect(oldGate.current() == newGate.current())
            }
        }
        print("RAMPSWAP worst gain difference old vs portable: \(worst)")
        #expect(worst <= 4 * Float.ulpOfOne, "worst gain difference \(worst)")
    }

    /// Golden gains: a sample rate and blocks (a target set before each,
    /// nil keeps it) -> bit patterns of the last block's gain at chosen
    /// indices and the gate's `current` after it. Checked on the Swift
    /// gate and the C++ gate. The values were cross-checked against an
    /// independent IEEE float32 model of `start + Float(i) * step` with the
    /// explicit clamp (numpy, 2026-12-10).
    struct Golden {
        var sampleRate: Int
        /// Targets set before each block (nil keeps the target).
        var blocks: [(target: Float?, frames: Int)]
        /// For the last block: index -> gain bit pattern.
        var gains: [Int: UInt32]
        var current: UInt32
    }

    static let goldens: [Golden] = [
        // 44.1 kHz, 221-sample ramp, closing from 1 in one block.
        Golden(sampleRate: 44100, blocks: [(0, 256)],
               gains: [0: 0x3F7ED775, 1: 0x3F7DAEEA, 100: 0x3F0B0128, 219: 0x3B944500, 220: 0x00000000, 255: 0x00000000],
               current: 0x00000000),
        // 44.1 kHz, opening from 0 over 64-sample blocks: third block.
        Golden(sampleRate: 44100, blocks: [(0, 4096), (1, 64), (nil, 64), (nil, 64)],
               gains: [0: 0x3F156E0C, 1: 0x3F169697, 63: 0x3F5E6842],
               current: 0x3F5E6842),
        // 96 kHz, 480-sample ramp, reversed mid-ramp (1 -> 0 for 100, then up).
        Golden(sampleRate: 96000, blocks: [(0, 100), (1, 50)],
               gains: [0: 0x3F4B3333, 49: 0x3F655555],
               current: 0x3F655555),
        // 48 kHz, 240-sample ramp, a fractional target 0.25 from 1.
        Golden(sampleRate: 48000, blocks: [(0.25, 300)],
               gains: [0: 0x3F7EEEEF, 178: 0x3E822220, 179: 0x3E800000, 299: 0x3E800000],
               current: 0x3E800000),
    ]

    /// Runs a golden on the Swift gate; returns the last block's gains and current.
    static func swiftGolden(_ g: Golden) -> ([Float], Float) {
        let gate = FXSendGate(sampleRate: g.sampleRate)
        var last: [Float] = []
        for b in g.blocks {
            if let t = b.target { gate.target = t }
            var l = [Float](repeating: 1, count: b.frames), r = l
            last = gate.beginBlock(left: &l, right: &r, frameCount: b.frames) ? l : []
        }
        return (last, gate.current)
    }

    /// The same through `gdsp_sendgate_*`.
    static func cppGolden(_ g: Golden) -> ([Float], Float) {
        let gate = gdsp_sendgate_create(Int32(GDSP_MAX_FRAMES), Int32(g.sampleRate))!
        defer { gdsp_sendgate_destroy(gate) }
        var last: [Float] = []
        for b in g.blocks {
            if let t = b.target { gdsp_sendgate_set_target(gate, t) }
            var l = [Float](repeating: 1, count: b.frames), r = l
            let began = l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_sendgate_begin(gate, lp.baseAddress, rp.baseAddress, Int32(b.frames))
                }
            }
            last = began != 0 ? l : []
        }
        return (last, gdsp_sendgate_current(gate))
    }

    /// Golden add-back: one 64-frame block closing from open at 44.1 kHz
    /// (221-sample ramp, so the whole block is mid-ramp), fixed dry input
    /// `Float(i + 1) / 7` and a fixed effect output `0.25 - Float(i) / 300`
    /// written over the gated buffer between begin and end. Output bit
    /// patterns of `dry * (g * -1 + 1) + wet` at chosen indices, cross-checked
    /// against an independent IEEE float32 model (numpy, 2026-12-10).
    static let addBackGolden: [Int: UInt32] = [0: 0x3E80_54BA, 1: 0x3E7F_3C00, 31: 0x3F4E_FFF2, 63: 0x402C_035C]

    static func addBackInput(_ n: Int) -> (dry: [Float], wet: [Float]) {
        ((0..<n).map { Float($0 + 1) / 7 }, (0..<n).map { 0.25 - Float($0) / 300 })
    }

    @Test func goldenAddBack() {
        let n = 64
        let (dry, wet) = Self.addBackInput(n)
        // Swift.
        let gate = FXSendGate(sampleRate: 44100)
        gate.target = 0
        var sl = dry, sr = dry
        #expect(gate.beginBlock(left: &sl, right: &sr, frameCount: n))
        sl = wet; sr = wet
        gate.endBlock(left: &sl, right: &sr, frameCount: n)
        // C++.
        let cg = gdsp_sendgate_create(Int32(GDSP_MAX_FRAMES), 44100)!
        defer { gdsp_sendgate_destroy(cg) }
        gdsp_sendgate_set_target(cg, 0)
        var cl = dry, cr = dry
        let began = cl.withUnsafeMutableBufferPointer { lp in
            cr.withUnsafeMutableBufferPointer { rp in
                gdsp_sendgate_begin(cg, lp.baseAddress, rp.baseAddress, Int32(n))
            }
        }
        #expect(began == 1)
        cl = wet; cr = wet
        cl.withUnsafeMutableBufferPointer { lp in
            cr.withUnsafeMutableBufferPointer { rp in
                gdsp_sendgate_end(cg, lp.baseAddress, rp.baseAddress, Int32(n))
            }
        }
        #expect(gate.current > 0 && gate.current < 1, "the block is mid-ramp")
        for (side, l, r) in [("Swift", sl, sr), ("C++", cl, cr)] {
            for (i, bits) in Self.addBackGolden.sorted(by: { $0.key < $1.key }) {
                #expect(l[i].bitPattern == bits && r[i].bitPattern == bits,
                        "\(side) add-back[\(i)]: \(String(l[i].bitPattern, radix: 16)) want \(String(bits, radix: 16))")
            }
        }
        #expect(sl.map(\.bitPattern) == cl.map(\.bitPattern), "Swift and C++ add-backs differ")
    }

    @Test("golden ramp values, Swift and C++", arguments: 0..<4)
    func goldenRamp(index: Int) {
        let g = Self.goldens[index]
        for (side, (gains, current)) in [("Swift", Self.swiftGolden(g)), ("C++", Self.cppGolden(g))] {
            for (i, bits) in g.gains.sorted(by: { $0.key < $1.key }) {
                #expect(gains.count > i && gains[i].bitPattern == bits,
                        "\(side) golden \(index) gain[\(i)]: \(gains.count > i ? String(gains[i].bitPattern, radix: 16) : "missing") want \(String(bits, radix: 16))")
            }
            #expect(current.bitPattern == g.current,
                    "\(side) golden \(index) current \(String(current.bitPattern, radix: 16))")
        }
        let s = Self.swiftGolden(g), c = Self.cppGolden(g)
        #expect(s.0.map(\.bitPattern) == c.0.map(\.bitPattern), "golden \(index): Swift and C++ ramps differ")
    }
}
