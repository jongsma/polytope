import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Ladder drift (filter follow-ups C5): a fixed, seeded per-channel
/// mismatch of the ladder's four stages, slightly different left and right.
@Suite("Ladder drift")
struct LadderDriftTests {
    typealias T = FilterTest
    static let ladder = Int32(GDSP_FILTER_MODEL_LADDER)
    static let s12 = Int32(GDSP_FILTER_SLOPE_12), s24 = Int32(GDSP_FILTER_SLOPE_24)

    // The pre-drift ladder renders are `FilterReference.*Nominal` (C3
    // tolerance references, recorded from the FNV pins the drift-bypassed
    // bank reproduced bit for bit in C5).

    static func lad(type: Int32 = Int32(GDSP_FILTER_LP), slope: Int32 = s24, cutoff: Float = 1000,
                    res: Float = 12) -> GDSPFilterParams {
        T.params(type: type, cutoff: cutoff, res: res, model: ladder, slope: slope)
    }

    static func rms(_ x: [Float]) -> Double {
        (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot()
    }

    static func lrRatio(_ y: (left: [Float], right: [Float])) -> Double {
        rms(zip(y.left, y.right).map { $0 - $1 }) / rms(y.left)
    }

    static func table(_ bank: FilterBank, channel: Int) -> [Double] {
        (0..<2).flatMap { s in (0..<4).map { i in gdsp_debug_filter_drift(bank.handle, Int32(channel), Int32(s), Int32(i)) } }
    }

    /// rms(L - R) / rms(L) per channel: 1.9e-3 (track 0, the smallest) to
    /// 2.4e-2 (track 1); every channel must clear 1e-3 and 10x nominal.
    @Test func driftLeftRightDiffer() {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let bank = FilterBank(sampleRate: T.sr)
        let ratios = (0..<FilterBank.channelCount).map {
            Self.lrRatio(T.renderStereo(x, params: Self.lad(), bank: bank, channel: $0))
        }
        let on = ratios.min() ?? 0
        let nominal = Self.lrRatio(T.renderStereo(x, params: Self.lad(), bank: T.nominalBank()))
        #expect(on > 1e-3, "drift-on L / R ratio, minimum over channels \(on) (all \(ratios))")
        #expect(nominal < 1e-4, "nominal L / R ratio \(nominal) (dither only)")
        #expect(on > 10 * nominal, "drift-on \(on) against nominal \(nominal)")
    }

    @Test func driftDiffersBetweenTracks() {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let bank = FilterBank(sampleRate: T.sr)
        let a = T.renderStereo(x, params: Self.lad(), bank: bank, channel: 0)
        let b = T.renderStereo(x, params: Self.lad(), bank: bank, channel: 1)
        let ratio = Self.rms(zip(a.left, b.left).map { $0 - $1 }) / Self.rms(a.left)
        #expect(ratio > 1e-3, "tracks 0 / 1 differ by \(ratio)")
        let master = Self.table(bank, channel: FilterBank.masterChannel)
        for t in 0..<Int(GDSP_MAX_TRACKS) {
            #expect(Self.table(bank, channel: t) != master, "track \(t) has its own table")
        }
    }

    @Test func driftRepeatsPerSeed() {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let a = T.renderStereo(x, params: Self.lad(), bank: FilterBank(sampleRate: T.sr), channel: 3)
        let b = T.renderStereo(x, params: Self.lad(), bank: FilterBank(sampleRate: T.sr), channel: 3)
        #expect(a.left == b.left)
        #expect(a.right == b.right)
    }

    @Test func driftSurvivesResetAndNewBank() {
        let bank = FilterBank(sampleRate: T.sr)
        let before = (0..<FilterBank.channelCount).map { Self.table(bank, channel: $0) }
        for c in 0..<FilterBank.channelCount {
            bank.reset(channel: c)
            bank.prime(channel: c, params: Self.lad())
        }
        let fresh = FilterBank(sampleRate: T.sr)
        for c in 0..<FilterBank.channelCount {
            #expect(Self.table(bank, channel: c) == before[c], "channel \(c) after reset / prime")
            #expect(Self.table(fresh, channel: c) == before[c], "channel \(c) on a fresh bank")
        }
    }

    @Test func driftRanges() {
        let bank = FilterBank(sampleRate: T.sr)
        for c in 0..<FilterBank.channelCount {
            let m = Self.table(bank, channel: c)
            for v in m { #expect(abs(v - 1) <= 0.0126, "channel \(c) multiplier \(v)") }
            var sideMean = [0.0, 0.0]
            for s in 0..<2 {
                let side = Array(m[(4 * s)..<(4 * s + 4)])
                sideMean[s] = side.reduce(0, +) / 4
                let stageMean = side.map { $0 / sideMean[s] - 1 }.reduce(0, +) / 4
                #expect(abs(stageMean) < 1e-9, "channel \(c) side \(s) stage mean \(stageMean)")
            }
            #expect(abs((sideMean[0] - 1) + (sideMean[1] - 1)) < 1e-9,
                    "channel \(c) side terms \(sideMean[0] - 1) / \(sideMean[1] - 1)")
        }
    }

    @Test func driftBypassReproducesNominal() {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let sched: (Int) -> GDSPFilterParams = { b in
            LadderFilterTests.lad(type: LadderFilterTests.lp, slope: LadderFilterTests.s24,
                                  cutoff: Float(300 + b * 60), res: 12, drive: 0.5, bass: Float(b % 11) / 10)
        }
        let y = T.render(x, params: LadderFilterTests.lad(), bank: T.nominalBank(), schedule: sched)
        FilterReference.check("ladderBitIdentityNominal", FilterReference.summary(y), FilterReference.ladderBitIdentityNominal)
        typealias S = FilterSteadyIdentityTests
        for (name, ref) in [("ladder24", FilterReference.steadyLadder24Nominal),
                            ("ladder12notch", FilterReference.steadyLadder12notchNominal)] {
            let y = T.renderStereo(x, params: S.params(name), bank: T.nominalBank())
            FilterReference.check(name == "ladder24" ? "steadyLadder24Nominal" : "steadyLadder12notchNominal",
                                  FilterReference.summary(stereo: y), ref)
        }
        let x2 = FilterBankTests.seededNoise(seed: 42, count: 2 * T.sr)
        let ys = T.renderStereo(x2, params: S.switchingSchedule(0), bank: T.nominalBank(),
                                schedule: S.switchingSchedule)
        FilterReference.check("switchingNominal", FilterReference.summary(stereo: ys), FilterReference.switchingNominal)
    }

    /// Plan review 10: each channel separately against the nominal bank's
    /// same channel (the sides ring at slightly different pitches).
    @Test func driftRes20Stable() {
        let input = [Float](repeating: 0, count: 3 * T.sr) + FilterBankTests.syntheticKick()
        let types = [GDSP_FILTER_LP, GDSP_FILTER_HP, GDSP_FILTER_BP, GDSP_FILTER_NOTCH].map { Int32($0) }
        for type in types {
            for slope in [Self.s12, Self.s24] {
                let p = Self.lad(type: type, slope: slope, cutoff: 440, res: 20)
                let on = T.renderStereo(input, params: p)
                let nominal = T.renderStereo(input, params: p, bank: T.nominalBank())
                let tag = "type \(type) slope \(slope)"
                #expect(on.left.allSatisfy { $0.isFinite } && on.right.allSatisfy { $0.isFinite }, "\(tag) finite")
                for (side, a, b) in [("L", on.left, nominal.left), ("R", on.right, nominal.right)] {
                    // The free ring before the kick, and the ring after it.
                    for (what, range) in [("ring", (2 * T.sr)..<(3 * T.sr)),
                                          ("after kick", (3 * T.sr + T.sr / 2)..<(4 * T.sr))] {
                        let la = rmsDb(Array(a[range])), lb = rmsDb(Array(b[range]))
                        // NOTCH passes only the ring's residual at its zero
                        // (-26...-29 dBFS against about -12 on LP), and the
                        // per-stage mismatch leaves more of it: measured
                        // 1.0...1.9 dB, so its bar is 2.5 dB.
                        let bar: Float = type == Int32(GDSP_FILTER_NOTCH) ? 2.5 : 1
                        #expect(abs(la - lb) <= bar, "\(tag) \(side) \(what): \(la) dB against nominal \(lb) dB")
                    }
                }
            }
        }
    }
}
