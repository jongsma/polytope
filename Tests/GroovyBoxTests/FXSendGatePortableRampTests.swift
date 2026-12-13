import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The send gate's portable ramp (FX to C++ item 2, Task 7; design
/// "Apple routines the C++ cannot match", user decision 2026-12-10).
///
/// The gate builds its fade with the plain loop `start + Float(i) * step`
/// with explicit clamps (`Sources/GroovyDSP/SendGate.cpp`), not
/// `vDSP_vramp` + `vDSP_vclip`, whose internal arithmetic portable C++
/// cannot reproduce. This suite pins the ramp with golden bit patterns on
/// the C++ gate through the C API, so a later non-Apple build of GroovyDSP
/// can be checked against them. The measured sound change of the swap is
/// in docs/plans/2026-12-10-fx-to-cpp-2-plan.md, "As built: portable send
/// gate".
@Suite("Send gate portable ramp")
struct FXSendGatePortableRampTests {
    /// Golden gains: a sample rate and blocks (a target set before each,
    /// nil keeps it) -> bit patterns of the last block's gain at chosen
    /// indices and the gate's `current` after it, checked on the C++ gate.
    /// The values were cross-checked against an independent IEEE float32
    /// model of `start + Float(i) * step` with the explicit clamp (numpy,
    /// 2026-12-10).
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

    /// Runs a golden through `gdsp_sendgate_*`; returns the last block's
    /// gains and current.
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
        let gate = CppSendGate(sampleRate: 44100)
        gate.setTarget(0)
        var cl = dry, cr = dry
        #expect(gate.begin(left: &cl, right: &cr, frames: n))
        cl = wet; cr = wet
        gate.end(left: &cl, right: &cr, frames: n)
        #expect(gate.current > 0 && gate.current < 1, "the block is mid-ramp")
        for (i, bits) in Self.addBackGolden.sorted(by: { $0.key < $1.key }) {
            #expect(cl[i].bitPattern == bits && cr[i].bitPattern == bits,
                    "C++ add-back[\(i)]: \(String(cl[i].bitPattern, radix: 16)) want \(String(bits, radix: 16))")
        }
    }

    @Test("golden ramp values, C++", arguments: 0..<4)
    func goldenRamp(index: Int) {
        let g = Self.goldens[index]
        let (gains, current) = Self.cppGolden(g)
        for (i, bits) in g.gains.sorted(by: { $0.key < $1.key }) {
            #expect(gains.count > i && gains[i].bitPattern == bits,
                    "C++ golden \(index) gain[\(i)]: \(gains.count > i ? String(gains[i].bitPattern, radix: 16) : "missing") want \(String(bits, radix: 16))")
        }
        #expect(current.bitPattern == g.current,
                "C++ golden \(index) current \(String(current.bitPattern, radix: 16))")
    }
}
