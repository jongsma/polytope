import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Bit-identity guard for CPU-only refactors of the FM voices (FM.h /
/// FM.cpp): fmWave and the FM4Op phase-increment cache. Each case hashes
/// the raw Float bit patterns of the streamed C++ output (FNV-1a 64) and
/// compares against constants recorded from the build before the refactor.
/// A deliberate sound change to FM2Op or FM4Op must re-record these
/// constants (run the suite, copy the printed hashes). The hashes also
/// depend on the platform libm (sinf, expf), so an OS or toolchain update
/// can change them with no code change: re-check fidelity, then re-record.
@Suite("FM bit identity")
struct FMBitIdentityTests {
    static let fm4 = FM4OpEngine()
    static let fm2 = FM2OpEngine()

    static func fnv(_ x: [Float]) -> UInt64 {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for v in x {
            var b = v.bitPattern
            for _ in 0..<4 {
                h ^= UInt64(b & 0xff)
                h = h &* 0x0000_0100_0000_01b3
                b >>= 8
            }
        }
        return h
    }

    static func check(_ name: String, _ x: [Float], _ expected: UInt64) {
        let h = fnv(x)
        #expect(h == expected, "\(name): got 0x\(String(h, radix: 16))")
    }

    // Waves 3 (s * s) and 7 (|s| * |s|) are exactly equal, so they share a hash.
    static let fm4Waves: [UInt64] = [
        0x8cc2_623b_6229_b99d, 0x51fb_71e8_a109_5c4e, 0x2b81_49d9_c3aa_1377, 0x5b26_70d9_57af_0ff7,
        0x1fef_5b86_c4b4_9265, 0x5911_61da_0af3_0fee, 0x3b85_6924_0cd6_97a9, 0x5b26_70d9_57af_0ff7,
    ]

    @Test("FM4Op: every wave on all four ops", arguments: 0...7)
    func fm4Wave(wave: Int) {
        var p = Self.fm4.defaultParams
        for op in 1...4 { p["op\(op)_wave"] = Double(wave) }
        Self.check("fm4 wave \(wave)", StreamedFidelity.streamed(Self.fm4, p), Self.fm4Waves[wave])
    }

    @Test("FM4Op: defaults and full feedback")
    func fm4Static() {
        Self.check("fm4 defaults", StreamedFidelity.streamed(Self.fm4, Self.fm4.defaultParams), 0x8cc2_623b_6229_b99d)
        for (algo, expected) in [(1, UInt64(0xc6e2_c263_788e_faff)), (5, UInt64(0x223c_4c40_1aef_c9f2))] {
            var p = Self.fm4.defaultParams
            p["fm_algo"] = Double(algo)
            for op in 1...4 { p["op\(op)_feedback"] = 1 }
            Self.check("fm4 algo \(algo) feedback 1", StreamedFidelity.streamed(Self.fm4, p), expected)
        }
    }

    /// Live modulation of fm_tune (slot 0) and op1/op4_freq (slots 3, 18):
    /// a ramp at every 32-frame block (StreamedSmoothing, smoothing on and
    /// off), and a single step held for the rest of the hit (modulatedHit),
    /// so the phase-increment cache both recomputes and holds.
    @Test("FM4Op: tune and op freq modulated live", arguments: [0, 3, 18])
    func fm4Live(slot: Int) {
        let expected: [Int: [UInt64]] = [
            0: [0xaf19_f081_65fb_5bda, 0x1090_a2dc_e22c_61c7, 0x29c7_a858_5c83_de26],
            3: [0x3de9_5b51_f1e1_a612, 0xc7cc_376b_f20d_17a1, 0x0b83_6773_7792_affe],
            18: [0x8bee_2e76_cbd8_8c40, 0xc421_447a_eb4c_194a, 0xc9b4_2a2d_c6b8_7a08],
        ]
        let e = expected[slot]!
        Self.check("fm4 slot \(slot) ramp", StreamedSmoothing.render(Self.fm4, slot: slot, note: 5, smooth: true), e[0])
        Self.check("fm4 slot \(slot) step", StreamedSmoothing.render(Self.fm4, slot: slot, note: 5, smooth: false), e[1])
        Self.check("fm4 slot \(slot) held",
                   StreamedFidelity.modulatedHit(Self.fm4, params: Self.fm4.defaultParams, slot: slot,
                                                 offset: 0.4, fromBlock: 3), e[2])
    }

    static let fm2Waves: [UInt64] = [
        0x176c_15f2_5b8e_ee96, 0x01af_5aa2_7fb6_bc5e, 0x3763_f8a8_e6c8_dff0, 0x6869_7ed5_2a10_6236,
    ]

    @Test("FM2Op: every wave on both ops", arguments: 0...3)
    func fm2Wave(wave: Int) {
        var p = Self.fm2.defaultParams
        p["op1_wave"] = Double(wave)
        p["op2_wave"] = Double(wave)
        Self.check("fm2 wave \(wave)", StreamedFidelity.streamed(Self.fm2, p), Self.fm2Waves[wave])
    }

    /// Wave 5's half-cycle test without fmodf must agree with the fmodf
    /// path for every phase: a float sweep over [-2^20, 2^20] (all exact
    /// multiples of 2 pi near zero included) plus every 977th float bit
    /// pattern (negatives, huge values, infinities, NaN).
    /// Eight disjoint slices that together cover the whole sweep, so they
    /// run in parallel.
    @Test("FM4Op wave 5: fast half-cycle test equals the fmodf path", arguments: 0..<8)
    func lowerHalfCycleExact(part: Int) {
        #expect(gdsp_debug_fm_half_cycle_mismatches(977, Int32(part), 8) == 0)
    }
}
