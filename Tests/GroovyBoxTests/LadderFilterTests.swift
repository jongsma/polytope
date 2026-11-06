import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ transistor ladder, filter MODEL 1 (spec
/// 2026-10-18-ladder-filter-design, plan Task 1).
@Suite("Ladder filter")
struct LadderFilterTests {
    typealias T = FilterTest
    static let lp = Int32(GDSP_FILTER_LP), hp = Int32(GDSP_FILTER_HP)
    static let bp = Int32(GDSP_FILTER_BP), notch = Int32(GDSP_FILTER_NOTCH)
    static let ladder = Int32(GDSP_FILTER_MODEL_LADDER)
    static let s12 = Int32(GDSP_FILTER_SLOPE_12), s24 = Int32(GDSP_FILTER_SLOPE_24)

    /// Peak bar for a full-scale kick at RES 20 (spec bar (b)): the SVF's 2.0.
    static let kickBar: Float = 2.0

    static func lad(type: Int32 = lp, slope: Int32 = s24, cutoff: Float = 1000, res: Float = 0.707,
                    drive: Float = 0, bass: Float = 1, on: Bool = true) -> GDSPFilterParams {
        T.params(on: on, type: type, cutoff: cutoff, res: res, drive: drive, model: ladder, slope: slope, bass: bass)
    }

    /// `nominal`: on `FilterTest.nominalBank()` (drift bypassed).
    static func gainDb(_ p: GDSPFilterParams, freq: Int, amp: Float, nominal: Bool = false) -> Double {
        let x = renderSine(freq: Float(freq), amp: amp, seconds: 1)
        let bank = nominal ? T.nominalBank() : FilterBank(sampleRate: T.sr)
        return Double(20 * log10(T.toneAmp(T.render(x, params: p, bank: bank), freq: freq) / amp))
    }

    // MARK: - Linear response

    @Test("small-signal response equals the linear TPT ladder at 2x the rate", arguments: [
        (lp, s24, Float(0.707)), (lp, s24, Float(5)), (lp, s12, Float(0.707)), (lp, s12, Float(5)),
        (hp, s24, Float(0.707)), (hp, s24, Float(5)), (bp, s24, Float(0.707)), (bp, s24, Float(5)),
        (hp, s12, Float(0.707)), (hp, s12, Float(5)), (bp, s12, Float(5)),
    ])
    func ladderSmallSignal(type: Int32, slope: Int32, res: Float) {
        // Nominal bank (filter follow-ups C5): the reference is the nominal
        // linear ladder, and drift moves the measured left side's poles.
        let fc = 1000.0, amp: Float = 0.001
        let k = T.ladderK(res, type: Int(type), slope: Int(slope))
        for f in [100, 1000, 2000, 8000] {
            let want = T.ladderDb(type: Int(type), slope: Int(slope), fc: fc, k: k, f: Double(f), rate: 88200)
            guard want > -40 else { continue }
            let got = Self.gainDb(Self.lad(type: type, slope: slope, cutoff: Float(fc), res: res, bass: 0),
                                  freq: f, amp: amp, nominal: true)
            #expect(abs(got - want) < 0.1, "type \(type) slope \(slope) RES \(res) at \(f) Hz: \(got) vs \(want)")
        }
    }

    // MARK: - RES law

    /// Small-signal prominence (dB) of `p` at BASS 0: the gain at FREQ minus
    /// the passband gain at FREQ / 10 (research section 1's method; the full-
    /// band BASS boost scales both alike, so BASS 0 only keeps it out).
    static func prominence(_ p: GDSPFilterParams) -> Double {
        var q = p
        q.bass = 0
        return gainDb(q, freq: Int(q.cutoffHz), amp: 0.001) - gainDb(q, freq: Int(q.cutoffHz) / 10, amp: 0.001)
    }

    /// Research 3.5's prominence table (RES, dB) per engine at its native
    /// slope: the targets the native RES laws are the inverse of.
    static let ladderLaw: [(Float, Double)] = [(5, 7), (10, 12), (15, 23)]
    static let clipLaw: [(Float, Double)] = [(5, 3.0), (10, 7.6), (15, 18)]
    static let diodeLaw: [(Float, Double)] = [(5, 2.7), (10, 6.9), (15, 20)]

    @Test("RES law: LP 24 small-signal prominence at RES 5 / 10 / 15 within 1 dB of research 3.5")
    func ladderResLaw() {
        for (res, want) in Self.ladderLaw {
            let got = Self.prominence(Self.lad(res: res))
            #expect(abs(got - want) <= 1, "RES \(res): prominence \(got) dB vs \(want)")
        }
    }

    @Test("one k per engine: the RES law ignores TYPE and SLOPE")
    func kIsPerEngine() {
        for res in stride(from: Float(0.5), through: 20, by: 0.5) {
            let lad = T.ladderK(res, type: 0, slope: 1)
            let clip = T.screamK(res, voice: 0, type: 0, slope: 0)
            let diode = T.screamK(res, voice: 1, type: 0, slope: 1)
            for type in 0..<4 {
                for slope in 0..<2 {
                    #expect(T.ladderK(res, type: type, slope: slope) == lad, "LADDER RES \(res) type \(type) slope \(slope)")
                    #expect(T.screamK(res, voice: 0, type: type, slope: slope) == clip,
                            "CLIP RES \(res) type \(type) slope \(slope)")
                    #expect(T.screamK(res, voice: 1, type: type, slope: slope) == diode,
                            "DIODE RES \(res) type \(type) slope \(slope)")
                }
            }
        }
    }

    // MARK: - Resonance

    @Test("RES 20 self-oscillates in tune at a stable level, the same at DRIVE 0 and 1",
          arguments: [110.0, 440.0, 1760.0, 7040.0])
    func ladderSelfOscillation(freq: Double) {
        // Level window -16...-5 dBFS (research 4.1). Measured -14.0 dBFS on
        // LP 24 and -13.7 on LP 12 at every FREQ, BASS and DRIVE (spread
        // 0.35 dB), since the make-up no longer adds +3.5 dB (final review:
        // it lifted the passband too); pitch +0.04 cents to 1760 Hz. At 7040
        // `PitchMeasure` reads +4.2, its own bias (+4.6 on a pure sine;
        // zero crossings read -0.43). Ladder fatness Task 1 (output gain
        // 1.2, make-up referenced to H 1.75): -12.43 dBFS LP 24, -12.14
        // LP 12, pitch unchanged. Ladder warmth Task 4 (thermal sag, trim
        // re-fitted): +0.02 / +0.02 / +0.03 / +4.2 cents at 110 / 440 /
        // 1760 / 7040 Hz on the settled tail.
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        for slope in [Self.s24, Self.s12] {
            for bass: Float in [0, 1] {
                for drive: Float in [0, 1] {
                    let y = T.render(silence, params: Self.lad(slope: slope, cutoff: Float(freq), res: 20,
                                                               drive: drive, bass: bass))
                    let tail = Array(y.suffix(T.sr))
                    let f0 = PitchMeasure.fundamental(tail, sampleRate: T.sr, from: 0, count: tail.count,
                                                      minHz: freq / 2, maxHz: min(freq * 2, 20000))
                    let tol = freq <= 2000 ? 5.0 : 15.0
                    let tag = "\(freq) Hz slope \(slope) BASS \(bass) DRIVE \(drive)"
                    #expect(abs(T.cents(f0, freq)) <= tol, "\(tag): measured \(f0)")
                    let last = rmsDb(Array(y.suffix(T.sr / 2)))
                    let before = rmsDb(Array(y.suffix(T.sr).prefix(T.sr / 2)))
                    #expect(abs(last - before) < 1, "\(tag) level drifts: \(before) -> \(last)")
                    #expect(last > -16 && last < -5, "\(tag) level \(last) dBFS")
                }
            }
        }
    }

    @Test("RES 20 does not lift a held passband tone: 0 dBFS 100 Hz at DRIVE 0 / 1 leaves at most +1 dB",
          arguments: [Float(0), Float(1)])
    func ladderRes20HeldTone(drive: Float) {
        // Final review, Important 1: the make-up used to scale the whole
        // output, so a held tone at RES 20 left +2.4 dB (DRIVE 0) / +5.4 dB
        // (DRIVE 1) above its input. Now it divides the input by what it
        // multiplies the outputs by (`ladderMakeup`). Measured (LP 24,
        // FREQ 1000, BASS 1, output RMS of the last second re the input's):
        // -1.08 dB at DRIVE 0, -2.00 dB at DRIVE 1 (the H0 / h factor alone,
        // on the outputs only, read +1.90 at DRIVE 1). Ladder fatness Task 1
        // (output gain 1.2, headroom 1.2, make-up referenced to 1.75):
        // +0.83 / +0.03 dB.
        let x = renderSine(freq: 100, amp: 1, seconds: 3)
        let y = T.render(x, params: Self.char(res: 20, drive: drive))
        let d = rmsDb(Array(y.suffix(T.sr))) - rmsDb(Array(x.suffix(T.sr)))
        #expect(d <= 1, "DRIVE \(drive): output \(d) dB re input")
    }

    /// True when a 6 s render from silence at 440 Hz ends oscillating.
    static func sustains(res: Float) -> Bool {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let y = T.render(silence, params: lad(cutoff: 440, res: res))
        return rmsDb(Array(y.suffix(T.sr / 2))) > -40
    }

    @Test("self-oscillation starts between RES 16 and 17.5")
    func ladderOscillationStart() {
        #expect(Self.sustains(res: 20))
        let grid = stride(from: Float(12), through: 20, by: 0.5)
        let start = grid.first { Self.sustains(res: $0) } ?? 99
        #expect(start >= 16 && start <= 17.5, "smallest sustaining RES \(start)")
        // k reaches 4 at or below the first sustaining grid step.
        #expect(T.ladderK(start) >= 4, "k at RES \(start): \(T.ladderK(start))")
    }

    @Test("the ladder sings from RES 17: the free ring after 3 s at 440 Hz is -24...-17 dBFS, RES 16.5 stays silent")
    func ladderRes17Sings() {
        let silence = [Float](repeating: 0, count: 4 * T.sr)
        let y17 = T.render(silence, params: Self.lad(cutoff: 440, res: 17))
        let ring = rmsDb(Array(y17.suffix(T.sr)))
        #expect(ring >= -24 && ring <= -17, "RES 17 free ring \(ring) dBFS")        // research s_all: -20.5
        let y165 = T.render(silence, params: Self.lad(cutoff: 440, res: 16.5))
        #expect(rmsDb(Array(y165.suffix(T.sr))) < -60)                               // -116
        // 4 + t^0.8: 4.21 / 4.64 / 5 (the spec's 4.20 / 4.57 at 18.5 do not follow from its own formula).
        #expect(abs(T.ladderK(17) - 4.21) < 0.01 && abs(T.ladderK(18.5) - 4.64) < 0.01 && T.ladderK(20) == 5)
    }

    @Test("thermal sag: the RES 20 ring at 440 Hz starts 2...4 cents above the pitch it settles to after 3 s")
    func ladderPitchSag() {
        let y = T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.lad(cutoff: 440, res: 20))
        func pitch(_ from: Double, _ to: Double) -> Double {
            let a = Int(from * Double(T.sr)), n = Int((to - from) * Double(T.sr))
            return PitchMeasure.fundamental(y, sampleRate: T.sr, from: a, count: n, minHz: 220, maxHz: 880)
        }
        #expect(rmsDb(Array(y[(T.sr / 10)..<(T.sr / 5)])) > -40)                     // the ring is up by 100 ms (onset 0.03 s)
        let sag = T.cents(pitch(0.1, 0.2), pitch(3.0, 4.0))
        // Measured +3.74 (0.81 with the sag removed, so the floor is 2, not 1: final review).
        #expect(sag >= 2 && sag <= 4, "early pitch re settled \(sag) cents")        // research: +3.5
    }

    /// The ladder's ring 20 ms before kick 10 on the RES 18.5 kick loop re
    /// SVF 24's, dB. Ladder warmth Task 1 asked for at least 3 dB over the
    /// shipped quadratic top's -22.3 dBFS and within 2 dB of SVF 24 (read
    /// -18.53 against -18.09). User by-ear decision 2026-10-25: a quieter
    /// ring overall (the whistle on the master), make-up reference 1.47:
    /// -20.78 against -18.09, -2.69 dB. The bar stays as a guard.
    static let ring185VsSvfDb: ClosedRange<Float> = -4...1

    @Test("130 BPM kick loop, LP FREQ 150, RES 18.5: the ladder's ring before the next kick within -4...+1 dB of SVF 24's")
    func ladderRing185VsSvf() {
        let x = ScreamFilterTests.loop(hat: false)
        let beat = ScreamFilterTests.beat
        func pre(_ p: GDSPFilterParams) -> Float {                                    // 20 ms before kick 10
            let y = Self.primed(x, p); return rmsDb(Array(y[(10 * beat - 882)..<(10 * beat)]))
        }
        let lad = pre(Self.lad(cutoff: 150, res: 18.5)), svf = pre(T.params(type: Self.lp, cutoff: 150, res: 18.5, slope: Self.s24))
        // Law alone (Task 1): -14.6 vs -18.1. The research's -18.8 includes the breathing
        // resonance (Task 3), which pulls k down after each kick above RES 15.
        #expect(Self.ring185VsSvfDb.contains(lad - svf), "ladder \(lad) dBFS vs SVF 24 \(svf)")
    }

    /// RES steps on the 0.5 grid whose k is below 4 (below self-oscillation).
    static var belowOscillation: [Float] {
        stride(from: Float(0.5), through: 20, by: 0.5).filter { T.ladderK($0) < 4 }
    }

    @Test("BASS 1 holds the passband under resonance, BASS 0 thins it")
    func ladderBassHold() {
        func level(_ res: Float, bass: Float) -> Double {
            Self.gainDb(Self.lad(res: res, bass: bass), freq: 100, amp: 0.01)
        }
        let ref = level(0.5, bass: 1)
        let grid = Array(Set([0.5, 2, 5, 10] + Self.belowOscillation)).sorted()
        for res in grid {
            let l = level(res, bass: 1)
            #expect(abs(l - ref) < 1.5, "BASS 1 RES \(res): \(l) dB vs \(ref) dB at RES 0.5")
        }
        let thin = [Float(0.5), 2, 5, 10].map { level($0, bass: 0) }
        for i in 1..<thin.count {
            #expect(thin[i] < thin[i - 1], "BASS 0 not decreasing: \(thin)")
        }
    }

    // MARK: - BASS shelf and floor (filter character Task 3)

    /// LADDER (24), CLIP (12) and DIODE (24) at their native slopes, LP,
    /// FREQ 1000, RES `res`, BASS `bass`.
    static func nativeLp(_ engine: Int, res: Float, bass: Float) -> GDSPFilterParams {
        switch engine {
        case 0: return lad(res: res, bass: bass)
        case 1: return ScreamFilterTests.scr(ScreamFilterTests.clip, res: res, bass: bass)
        default: return ScreamFilterTests.scr(ScreamFilterTests.diode, res: res, bass: bass)
        }
    }

    @Test("BASS 0 loses at most 8 dB at FREQ / 10 at every RES to 16.5, monotonic (LADDER, CLIP, DIODE)",
          arguments: [0, 1, 2])
    func bassFloor(engine: Int) {
        // Spec Clarification 3 (research B3): the floor b0 holds the BASS 0
        // loss at the oscillation point to about -8 dB on every model, so
        // turning BASS down thins the low end without the old -25 dB DIODE
        // drop. Level re the input, small signal, 100 Hz. The ladder's is
        // re-anchored (ladder fatness Task 1) to its flat passband, the
        // input times its fixed output gain: RES 0.5 is no longer k = 0, so
        // the loss is read against what k = 0 passes.
        var prev = Double.infinity
        for res in stride(from: Float(0.5), through: 16.5, by: 0.5) {
            let l = Self.gainDb(Self.nativeLp(engine, res: res, bass: 0), freq: 100, amp: 0.001) -
                (engine == 0 ? T.ladderOutGainDb : 0)
            #expect(l >= -8, "engine \(engine) RES \(res): BASS 0 level \(l) dB")
            #expect(l <= prev + 0.01, "engine \(engine) RES \(res): \(l) dB rises from \(prev) dB")
            prev = l
        }
    }

    @Test("BASS 1 holds FREQ / 10 within 1 dB of RES 0.5 up to RES 16 (LADDER, DIODE shelf)", arguments: [0, 2])
    func bassHoldShelf(engine: Int) {
        // Research 3.1: the shelf restores the passband below FREQ / 4, so
        // FREQ / 10 keeps its level while the ring is no longer lifted.
        let ref = Self.gainDb(Self.nativeLp(engine, res: 0.5, bass: 1), freq: 100, amp: 0.001)
        for res in stride(from: Float(0.5), through: 16, by: 0.5) {
            let l = Self.gainDb(Self.nativeLp(engine, res: res, bass: 1), freq: 100, amp: 0.001)
            #expect(abs(l - ref) <= 1, "engine \(engine) RES \(res): \(l) dB vs \(ref) dB at RES 0.5")
        }
    }

    /// LADDER BASS 0 level of a 0.001 sine at 100 Hz (FREQ 1000, LP 24) re
    /// 0.001, dB, at and above the oscillation point (filter character Task
    /// 3 fix round 1; Hann-windowed probe, the scream tests' `probeDb`).
    /// Measured: -7.53 / -7.79 / -8.80 dB at RES 16.5 / 18 / 20 (final
    /// review fix; before it -7.53 / -7.03 / -5.28, when the RES 20 make-up
    /// lifted the passband by up to +3.5 dB). The make-up now leaves the
    /// passband alone (`ladderMakeup`), so above the oscillation point the
    /// loss follows the floor's (1 + b0 k) / (1 + k) (-8.1 dB at k = 5) plus
    /// the loop saturator's gain reduction while it oscillates: 0.8 dB past
    /// the spec's -8 dB, which binds at the oscillation point (RES 16.5).
    /// Ladder fatness Task 1: measured re the ladder's flat passband, the
    /// input times the fixed output gain (`FilterTest.ladderOutGain`), the
    /// level RES 0.5 had while it was k = 0 (the raised RES table puts RES
    /// 0.5 at k = 1.07, where BASS 0 now sits about -4.1 dB under flat); re
    /// input the levels read 1.58 dB higher.
    static let ladderBass0: [(Float, Double)] = [(16.5, -7.53), (18, -7.79), (20, -8.80)]

    @Test("LADDER BASS 0 level at RES 16.5, 18, 20 stays within 1 dB of its measured value")
    func ladderBass0Levels() {
        for (res, want) in Self.ladderBass0 {
            let l = ScreamFilterTests.probeDb(Self.lad(res: res, bass: 0), freq: 100) - T.ladderOutGainDb
            #expect(abs(l - want) < 1, "RES \(res): \(l) dB vs \(want)")
        }
    }

    @Test("full-scale kick through RES 20 stays bounded at BASS 0 / 1 and DRIVE 0 / 1")
    func ladderKickBound() {
        // Peaks (final review fix): 0.739 / 0.740 at BASS 0 DRIVE 0 / 1,
        // 0.739 / 0.739 at BASS 1 (before it, with the make-up on the
        // passband: 0.84 / 1.09 and 0.89 / 1.22). Ladder fatness Task 1:
        // 0.739 / 0.739 at BASS 0, 0.768 / 0.893 at BASS 1.
        for bass: Float in [0, 1] {
            for drive: Float in [0, 1] {
                let y = T.render(FilterBankTests.syntheticKick(),
                                 params: Self.lad(cutoff: 100, res: 20, drive: drive, bass: bass))
                #expect(y.allSatisfy { $0.isFinite })
                let peak = y.map { abs($0) }.max() ?? 0
                #expect(peak < Self.kickBar, "BASS \(bass) DRIVE \(drive) peak \(peak)")
            }
        }
    }

    @Test("NOTCH nulls FREQ by at least 30 dB at RES 0.707, 2, 5, 10", arguments: [Int32(0), Int32(1)])
    func ladderNotchDepth(slope: Int32) {
        // Nominal bank (C5): the NOTCH is a pole mix whose zero at FREQ
        // relies on four matched stages; drift's per-stage mismatch (not a
        // cutoff shift) leaves a residual there. This is the nominal law
        // (-58 dB at RES 10); the drift-on depth is `ladderNotchDepthDrift`.
        for res: Float in [0.707, 2, 5, 10] {
            let depth = Self.gainDb(Self.lad(type: Self.notch, slope: slope, res: res), freq: 1000, amp: 0.01,
                                    nominal: true)
            #expect(depth < -30, "slope \(slope) RES \(res) notch depth \(depth) dB")
        }
    }

    @Test("with drift on, NOTCH still nulls FREQ by at least 25 dB at RES 0.707, 2, 5, 10, every channel and side",
          arguments: [Int32(0), Int32(1)])
    func ladderNotchDepthDrift(slope: Int32) {
        // Drift on (filter follow-ups C5, drift and final review): the
        // per-stage mismatch leaves a residual at the notch zero. Over all
        // 7 channels and both sides, 12 / 24 dB, shallowest / deepest:
        // RES 0.707 -39.5...-64.9 / -38.8...-55.7, RES 2 -37.9...-56.3 /
        // -37.2...-48.1, RES 5 -33.2...-39.6 / -31.8...-38.3, RES 10
        // -28.1...-35.8 / -26.2...-34.4 dB (nominal -80...-58). Bar -25 dB.
        for res: Float in [0.707, 2, 5, 10] {
            let p = Self.lad(type: Self.notch, slope: slope, res: res)
            for r in Self.gainDbAllChannels(p, freq: 1000, amp: 0.01) {
                #expect(r.db < -25, "slope \(slope) RES \(res) channel \(r.channel) side \(r.side): notch depth \(r.db) dB")
            }
        }
    }

    /// Floor for the NOTCH's upper skirt at BASS 1. Its numerator's second
    /// zero pair sits at |s| = sqrt(1 + BASS k), so a shallow second dip
    /// shows above FREQ. With the native RES law (smaller k at RES 5 and
    /// 10 than the SVF match had) the pair sits nearer FREQ: measured worst
    /// -5.17 dB at RES 5 (24 dB, 1.5 x FREQ), -4.41 dB at RES 10 (24 dB),
    /// -4.44 / -3.74 dB on 12 dB (was -3.9 / -3.6 with the SVF match; floor
    /// widened from -5 to -6 dB in filter character Task 1).
    static let notchSkirtFloorDb = -6.0

    @Test("NOTCH at BASS 1 has no deep second dip above FREQ", arguments: [Int32(0), Int32(1)])
    func notchUpperSkirt(slope: Int32) {
        for res: Float in [5, 10] {
            for f in stride(from: 1500, through: 3000, by: 100) {
                let db = Self.gainDb(Self.lad(type: Self.notch, slope: slope, res: res), freq: f, amp: 0.01)
                #expect(db > Self.notchSkirtFloorDb, "slope \(slope) RES \(res) at \(f) Hz: \(db) dB")
            }
        }
    }

    @Test("a resonant ladder swept through the bottom of the range stays clean")
    func ladderLowCutoffSweep() {
        // Review focus 1: bass-range noise, then a 220 Hz bassline sine,
        // LP 24 RES 18, FREQ on a 20...200 Hz triangle per block, 4 s.
        let n = 4 * T.sr
        var x = [Float](repeating: 0, count: n)
        let noise = FilterBankTests.seededNoise(seed: 11, count: T.sr)
        var lpf: Float = 0
        for i in 0..<T.sr { lpf += 0.03 * (2 * noise[i] - lpf); x[i] = lpf }
        for i in T.sr..<n { x[i] = 0.5 * Float(sin(2 * Double.pi * 220 * Double(i) / Double(T.sr))) }
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 172) / 86
            let tri = ph <= 1 ? ph : 2 - ph
            return Self.lad(cutoff: 20 + 180 * tri, res: 18)
        }
        let y = T.render(x, params: Self.lad(cutoff: 20, res: 18), schedule: sched)
        #expect(y.allSatisfy { $0.isFinite })
        let tail = y.suffix(T.sr / 2)
        let mean = tail.reduce(0, +) / Float(tail.count)
        #expect(abs(mean) < 0.01, "tail DC \(mean)")
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak < Self.kickBar, "peak \(peak)")
    }

    // MARK: - Character (filter character Task 2, research 3.1)

    /// Gain (dB re the input amplitude) of a sine at even `freq` through
    /// `p`, research section 1's method: a 1.5 s sine, the last 0.5 s.
    static func levelDb(_ p: GDSPFilterParams, freq: Int, amp: Float) -> Double {
        let x = renderSine(freq: Float(freq), amp: amp, seconds: 1.5)
        return Double(20 * log10(T.toneAmp(T.render(x, params: p), freq: freq) / amp))
    }

    /// Harmonics H1...H7 (amplitudes) of a 100 Hz sine at `amp` through `p`.
    static func harmonics100(_ p: GDSPFilterParams, amp: Float = 1) -> [Float] {
        let y = T.render(renderSine(freq: 100, amp: amp, seconds: 1.5), params: p)
        return (1...7).map { T.toneAmp(y, freq: 100 * $0) }
    }

    /// THD (H2...H7 over H1) of `h` (from `harmonics100`).
    static func thd(_ h: [Float]) -> Float { (h.dropFirst().map { $0 * $0 }.reduce(0, +)).squareRoot() / h[0] }

    /// LP 24, FREQ 1000, BASS 1: research 3.1's operating point.
    static func char(res: Float, drive: Float = 0, cutoff: Float = 1000) -> GDSPFilterParams {
        lad(type: lp, slope: s24, cutoff: cutoff, res: res, drive: drive, bass: 1)
    }

    /// Ladder fatness Task 1, widened: user chose the hotter ladder (F2,
    /// stage headroom 1.2 at DRIVE 0). Measured -2.48 / -2.17 dB and
    /// 11.5 / 11.1 % THD at RES 2 / 10 (H 1.75: -1.47 dB, 6.1 %); the bars
    /// were -2.0 dB and 8 %.
    static let passbandFloorDb = -2.6, thdCap: Float = 0.12

    @Test("passband at 0 dBFS compresses -0.7...-2.6 dB with 3...12 % THD, H3-led, H2 -35...-27 dB (asymmetric stages)",
          arguments: [Float(2), Float(10)])
    func ladderPassbandCompression(res: Float) {
        let p = Self.char(res: res)
        let comp = Self.levelDb(p, freq: 100, amp: 1) - Self.levelDb(p, freq: 100, amp: 0.001)
        #expect(comp <= -0.7 && comp >= Self.passbandFloorDb, "RES \(res): passband at 0 dBFS \(comp) dB re small signal")
        let h = Self.harmonics100(p)
        let thd = Self.thd(h)
        #expect(thd >= 0.03 && thd <= Self.thdCap, "RES \(res): THD \(thd * 100) %")
        let h2 = 20 * log10(max(h[1], 1e-12) / h[0]), h3 = 20 * log10(h[2] / h[0])
        #expect(h[2] == h.dropFirst().max(), "RES \(res): H3 \(h3) dB is not the largest harmonic (\(h))")
        // research (s_all biases): -31.0 at RES 2, -30.6 at RES 10; the
        // fallback biases (ladder warmth Task 2): -32.9 / -32.5, THD
        // 11.8 / 11.4 %; stage 3 at +0.10 (by-ear tuning 2026-10-25):
        // -31.45 / -31.04, THD 11.83 / 11.44 %, compression -2.49 / -2.18 dB.
        #expect(h2 >= -35 && h2 <= -27, "RES \(res): passband H2 \(h2) dB")
    }

    @Test("asymmetric stages: the free RES 20 ring at 440 Hz has H2 in -50...-38 dB re H1 and H3 at most -45 dB")
    func ladderRingH2() {
        let y = T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.lad(cutoff: 440, res: 20))
        let t = y.suffix(T.sr)
        let f0 = PitchMeasure.fundamental(Array(t), sampleRate: T.sr, from: 0, count: t.count, minHz: 220, maxHz: 880)
        let h1 = Self.dftAmp(t, f0), h2 = 20 * log10(Self.dftAmp(t, 2 * f0) / h1)
        let h3 = 20 * log10(Self.dftAmp(t, 3 * f0) / h1)
        // research s_all: H2 -44.7, H3 -51.3; the fallback biases (ladder
        // warmth Task 2): -46.6, -51.3; stage 3 at +0.10 (by-ear tuning
        // 2026-10-25): -44.4, -51.3.
        #expect(h2 >= -50 && h2 <= -38, "ring H2 \(h2) dB")
        #expect(h3 <= -45, "ring H3 \(h3) dB")
    }

    @Test("the ladder's output carries no DC: free RES 20 ring on LP 24 and LP 12, |mean| under -60 dBFS")
    func ladderOutputDc() {
        for slope in [Self.s24, Self.s12] {
            let y = T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.lad(slope: slope, cutoff: 440, res: 20))
            let mean = y.suffix(T.sr).reduce(0, +) / Float(T.sr)
            // -38 dBFS before the HP; measured -1.8e-5 / -2.5e-5 (LP 12 / LP 24).
        #expect(abs(mean) < 0.001, "slope \(slope) DC \(mean)")
        }
    }

    @Test("the 8 Hz output HP costs under 0.3 dB at 40 Hz (re 100 Hz, LP 24 FREQ 1000 RES 2, 0 dBFS)")
    func ladderHpLowEnd() {
        let p = Self.char(res: 2)
        let d = Self.levelDb(p, freq: 40, amp: 1) - Self.levelDb(p, freq: 100, amp: 1)
        // design: -0.17 for the HP alone; measured -0.07 (the ladder's own
        // low band reads +0.05 at 40 Hz without it); -0.076 with stage 3
        // at +0.10 (by-ear tuning 2026-10-25).
        #expect(d > -0.3 && d <= 0.05, "40 Hz re 100 Hz \(d) dB")
    }

    /// Peak (dB) after a switch from `from` to `to` after 3 s, over the
    /// larger steady peak of the two on the same input `x` (6 s long):
    /// `ScreamFilterTests.handoverBars` without the peak floor. The NOTCH
    /// cases here have steady peaks of 0.003-0.07, so the 0.1 floor would
    /// read the NOTCH seed-cap regressions these bars caught (+1.02 /
    /// +1.24 dB) 15 dB under the bar. Every caller reads the same value as
    /// the inline peak it replaced (2026-10-30).
    /// `handoverPeakDb` with drift on, for every filter channel (tracks and
    /// master) and both sides: (channel, side 0 L / 1 R, peak dB).
    static func handoverPeakDbAllChannels(_ x: [Float], from: GDSPFilterParams, to: GDSPFilterParams)
        -> [(channel: Int, side: Int, db: Float)] {
        let blocks = 3 * T.sr / 512
        var out: [(channel: Int, side: Int, db: Float)] = []
        for c in 0..<FilterBank.channelCount {
            let sa = T.renderStereo(x, params: from, channel: c), sb = T.renderStereo(x, params: to, channel: c)
            let y = T.renderStereo(x, params: from, channel: c, schedule: { k in k < blocks ? from : to })
            for (side, ys, a, b) in [(0, y.left, sa.left, sb.left), (1, y.right, sa.right, sb.right)] {
                let r = ScreamFilterTests.handoverBars(ys, a: a, b: b, at: blocks * 512, freq: to.cutoffHz,
                                                       peakFloor: 0)
                out.append((c, side, r.peakDb))
            }
        }
        return out
    }

    /// Small-signal gain (dB) at `freq` with drift on, for every filter
    /// channel and both sides.
    static func gainDbAllChannels(_ p: GDSPFilterParams, freq: Int, amp: Float) -> [(channel: Int, side: Int, db: Double)] {
        let x = renderSine(freq: Float(freq), amp: amp, seconds: 1)
        var out: [(channel: Int, side: Int, db: Double)] = []
        for c in 0..<FilterBank.channelCount {
            let y = T.renderStereo(x, params: p, channel: c)
            out.append((c, 0, Double(20 * log10(T.toneAmp(y.left, freq: freq) / amp))))
            out.append((c, 1, Double(20 * log10(T.toneAmp(y.right, freq: freq) / amp))))
        }
        return out
    }

    static func handoverPeakDb(_ x: [Float], from: GDSPFilterParams, to: GDSPFilterParams,
                               nominal: Bool = false) -> Float {
        let blocks = 3 * T.sr / 512
        func bank() -> FilterBank { nominal ? T.nominalBank() : FilterBank(sampleRate: T.sr) }
        let sa = T.render(x, params: from, bank: bank()), sb = T.render(x, params: to, bank: bank())
        let y = T.render(x, params: from, bank: bank(), schedule: { k in k < blocks ? from : to })
        return ScreamFilterTests.handoverBars(y, a: sa, b: sb, at: blocks * 512, freq: to.cutoffHz, peakFloor: 0).peakDb
    }

    @Test("a handover into a self-oscillating LADDER 24 starts its output HP on the ring's DC (HP, NOTCH)",
          arguments: [hp, notch])
    func ladderHpSeededOnHandover(type: Int32) {
        // RES 20, 440 Hz, 3 s of SVF 24, CLIP 24 or DIODE 24, then LADDER 24
        // of the same type (`ladderRingDc`, by-ear tuning 2026-10-25). The
        // HP 24 mix carries 43 % of the ring's RMS as DC. Peak over the
        // larger steady peak, dB, seeded / with the HP zeroed on the
        // handover (make-up 1.47), before the seed cap: HP from SVF / CLIP /
        // DIODE +0.00 / +1.41, +0.00 / +0.18, -0.05 / -0.03; NOTCH +0.00 /
        // +5.68, +3.95 / +6.89, -0.50 / -0.53. The bar is the switching
        // test's +1. CLIP -> LADDER NOTCH 24 was the outlier: the seed
        // carried CLIP 24's ring at 1.85 x the ladder's own, and the NOTCH
        // mix turned the decaying excess into an overshoot. With the seed
        // capped at the free ring (2026-10-28), seeded: HP +0.00 / -0.00 /
        // -0.13, NOTCH +0.00 / +0.00 / -0.42. Tap-phase-matched (2026-10-30):
        // HP +0.00 / +0.00 / -0.09, NOTCH unchanged.
        let x = [Float](repeating: 0, count: 6 * T.sr)
        let lad = Self.lad(type: type, slope: Self.s24, cutoff: 440, res: 20)
        let froms = [T.params(type: type, cutoff: 440, res: 20, slope: Self.s24),
                     ScreamFilterTests.scr(ScreamFilterTests.clip, type: type, slope: Self.s24, cutoff: 440, res: 20),
                     ScreamFilterTests.scr(ScreamFilterTests.diode, type: type, slope: Self.s24, cutoff: 440, res: 20)]
        for from in froms {
            let over = Self.handoverPeakDb(x, from: from, to: lad)
            #expect(over <= 1, "type \(type) model \(from.model) voice \(from.voice) -> LADDER: peak \(over) dB")
        }
    }

    @Test("a screaming CLIP into LADDER NOTCH at 110 Hz below RES 20 peaks within +1 dB (seed cap at the free ring)",
          arguments: [(s24, Float(18.5)), (Int32(0), Float(17.6))])
    func ladderNotchSeedCapBelowTop(slope: Int32, res: Float) {
        // The seed cap follows the measured free ring (`ladderFreeRing`).
        // `kRingAmp`'s sqrt law, 14 / 6 % under the ring at RES 17 / 18.5,
        // let the seed ring up into NOTCH: CLIP 24 at RES 18.5 +1.24 dB,
        // CLIP 12 at RES 17.6 +1.02 dB. Uncapped +0.01 / +0.49, capped at
        // the fit +0.00 / +0.49 (2026-10-28).
        let x = [Float](repeating: 0, count: 6 * T.sr)
        let from = ScreamFilterTests.scr(ScreamFilterTests.clip, type: Self.notch, slope: slope, cutoff: 110, res: res)
        // Nominal bank (C5): the seed cap is fitted to the nominal free ring,
        // and drift's per-stage mismatch moves the NOTCH residual; the
        // drift-on case is `ladderNotchSeedCapDrift`.
        let over = Self.handoverPeakDb(x, from: from, to: Self.lad(type: Self.notch, slope: slope, cutoff: 110, res: res),
                                       nominal: true)
        #expect(over <= 1, "slope \(slope) RES \(res) CLIP -> LADDER NOTCH at 110 Hz: peak \(over) dB")
    }

    @Test("with drift on, a screaming CLIP into LADDER NOTCH at 110 Hz peaks within the accepted bars, every channel and side")
    func ladderNotchSeedCapDrift() {
        // Drift on (drift and final review): these handovers overshoot the
        // +1 dB bar. The seed cap is fitted to the nominal free ring, and a
        // drifted ladder's NOTCH passes more of it. Worst over all 7
        // channels and both sides: CLIP 12 at RES 17.6 +2.11 dB (track 0
        // right; nominal +0.49), CLIP 24 at RES 18.5 +1.48 dB (track 3
        // left; +1.10...+1.48 on four channels; nominal +0.00). Accepted by
        // ruling (final review) at +2.4 / +1.75 dB, so they neither grow nor
        // pass silently.
        let x = [Float](repeating: 0, count: 6 * T.sr)
        for (slope, res, bar) in [(Int32(0), Float(17.6), Float(2.4)), (Self.s24, Float(18.5), Float(1.75))] {
            let from = ScreamFilterTests.scr(ScreamFilterTests.clip, type: Self.notch, slope: slope, cutoff: 110, res: res)
            let to = Self.lad(type: Self.notch, slope: slope, cutoff: 110, res: res)
            let r = Self.handoverPeakDbAllChannels(x, from: from, to: to)
            let worst = r.map(\.db).max() ?? 0
            #expect(worst > 1, "slope \(slope): the known overshoot is gone (worst \(worst) dB): tighten the bar back to +1")
            for c in r {
                #expect(c.db <= bar, "slope \(slope) RES \(res) channel \(c.channel) side \(c.side): peak \(c.db) dB")
            }
        }
    }

    @Test("a 0 dBFS kick at a handover into a self-oscillating LADDER HP 24 / LP 24 peaks within +1 dB")
    func ladderHpSeededHandoverKick() {
        // The calibrated kick scaled to 0 dBFS, landing on the switch (3 s).
        // Seeded / zeroed HP: HP 24 -3.19 / -2.27 dB, LP 24 -2.45 / -2.46
        // (the kick's own peak through the steady filters sets the bound).
        // 2026-10-30, seeded: HP 24 -2.57, LP 24 -2.41; tap-phase-matched
        // HP 24 -1.90 (SVF HP 180 -> LADDER HP 24 0 now rotates), LP 24
        // -2.41 (both 0, not rotated).
        let k = Self.calKick, pk = k.map { abs($0) }.max() ?? 1
        var x = [Float](repeating: 0, count: 6 * T.sr)
        let at = (3 * T.sr / 512) * 512
        for i in 0..<k.count { x[at + i] = k[i] / pk }
        for type in [Self.hp, Self.lp] {
            let from = T.params(type: type, cutoff: 440, res: 20, slope: Self.s24)
            let over = Self.handoverPeakDb(x, from: from, to: Self.lad(type: type, slope: Self.s24, cutoff: 440, res: 20))
            #expect(over <= 1, "type \(type) SVF 24 -> LADDER 24 with a kick: peak +\(over) dB")
        }
    }

    /// Upper -3 dB edge (Hz) of `p` at `amp`: the highest frequency where
    /// the response, re its own level at FREQ / 10 (the passband at that
    /// amplitude), is still at least -3 dB. A 1/6-octave scan from 0.25 to
    /// 16 x FREQ brackets the highest crossing, then 7 bisection steps in
    /// log frequency (1/384 octave; even-Hz probe sines).
    static func edgeHz(_ p: GDSPFilterParams, amp: Float) -> Double {
        func even(_ f: Double) -> Int { 2 * Int((f / 2).rounded()) }
        let fc = Double(p.cutoffHz)
        let pass = levelDb(p, freq: even(fc / 10), amp: amp)
        func rel(_ f: Double) -> Double { levelDb(p, freq: even(f), amp: amp) - pass }
        let grid = (0...24).map { fc * 0.25 * pow(2, Double($0) / 6) }
        let r = grid.map(rel)
        // The scan must bracket a crossing: the bottom at or above -3 dB and
        // the top below it. Otherwise the edge is undefined (fail, NaN).
        guard r[0] >= -3, r[grid.count - 1] < -3,
              let i = (0..<(grid.count - 1)).last(where: { r[$0] >= -3 }) else {
            Issue.record("edgeHz: no -3 dB crossing in 0.25...16 x FREQ (\(r.first ?? .nan) ... \(r.last ?? .nan) dB)")
            return .nan
        }
        var lo = log2(grid[i]), hi = log2(grid[i + 1])
        for _ in 0..<7 {
            let mid = 0.5 * (lo + hi)
            if rel(pow(2, mid)) >= -3 { lo = mid } else { hi = mid }
        }
        return pow(2, 0.5 * (lo + hi))
    }

    /// Research 3.1's level-dependent cutoff, measured as the move of the
    /// upper -3 dB edge (`edgeHz`) at RES 5 from small signal to 0 dBFS,
    /// each re its own passband (filter character Task 3). The research's
    /// metric, the frequency of the response maximum, is ill-conditioned
    /// at 0 dBFS: there the response is a plateau within 1.8 dB from 0.2
    /// to 0.45 x FREQ, so its argmax sat on a grid bin with no margin
    /// (1.25 octave on a 1/12 grid in Task 2, widened to 1.3), and with the
    /// BASS shelf restoring the passband it fell to the grid floor (2.0
    /// octave, 800 -> 200 Hz). The edge is set by the steep 24 dB / octave
    /// skirt, so it is well conditioned. Measured 0.57 octave (1061 Hz small,
    /// 715 Hz at 0 dBFS), inside the research's own 0.3...0.8 window, so the
    /// Task 2 widening to 1.3 is dropped. Ladder fatness Task 1 widened the
    /// top to 0.95: user chose the hotter ladder (F2); measured 0.92 octave
    /// (1135 Hz small, 599 Hz at 0 dBFS; research 0.83-0.96).
    @Test("a 0 dBFS signal closes the cutoff: RES 5 upper -3 dB edge moves down 0.3...0.95 octave")
    func ladderCutoffMovesWithLevel() {
        let p = Self.char(res: 5)
        let small = Self.edgeHz(p, amp: 0.001), loud = Self.edgeHz(p, amp: 1)
        let oct = log2(small / loud)
        #expect(oct >= 0.3 && oct <= 0.95, "-3 dB edge at \(small) Hz small, \(loud) Hz at 0 dBFS: \(oct) octave")
    }

    /// Lower bar of the RES 10 prominence at 0 dBFS, widened from research
    /// 3.1's -6 dB (filter character Task 2): a soft-bar trade-off, the
    /// passband bars prioritised (no hard bar is involved). Measured
    /// -6.82 dB in Task 2, -7.05 dB with the BASS shelf and output-side
    /// weight 0.2 (Task 3). It and the
    /// passband bar pull H apart: prominence -6 needs H 2.0 or more at any
    /// output-side weight, while passband compression of -0.7 dB and 3 %
    /// THD at RES 10 need H 1.8 or less (weight 0.4). The ring sitting
    /// 0.8 dB further inside the body keeps the bar's intent. Ladder
    /// fatness Task 1 widened it to -8.8: user chose the hotter ladder (F2);
    /// measured -8.71 dB (research -8.71).
    static let ringFloorDb = -8.8

    @Test("at 0 dBFS the RES 10 ring sits inside the body: prominence -8.8...0 dB")
    func ladderRingDampedByBody() {
        let p = Self.char(res: 10)
        let prom = Self.levelDb(p, freq: 1000, amp: 1) - Self.levelDb(p, freq: 100, amp: 1)
        #expect(prom >= Self.ringFloorDb && prom <= 0, "prominence at 0 dBFS \(prom) dB")
    }

    @Test("RES 15 small-signal peak at FREQ re input at most +22 dB")
    func ladderRes15Peak() {
        // The BASS shelf (filter character Task 3) no longer lifts the ring
        // by (1 + k) (research 1.4): only the floor's (1 + b0 k) and the
        // shelf's tail at FREQ reach it.
        let peak = Self.levelDb(Self.char(res: 15), freq: 1000, amp: 0.001)
        #expect(peak <= 22, "peak at FREQ \(peak) dB")
    }

    /// RMS (dBFS) of the 700...1400 Hz band of the last 0.5 s of `y`
    /// (2 Hz bins): the RES 20 oscillation at FREQ 1000. Bins within 6 Hz
    /// of an odd harmonic of `skip` Hz (the input tone's own distortion
    /// products, 750 and 1250 Hz for a 250 Hz tone) are left out. Even
    /// harmonics are kept: the DRIVE 0 saturators are symmetric, so
    /// anything at 4 x 250 = FREQ is the oscillation.
    static func bandRmsDb(_ y: [Float], skip: Int = 0) -> Double {
        let w = Array(y.suffix(22050))
        var e = 0.0
        for f in stride(from: 700, through: 1400, by: 2) {
            let h = skip > 0 ? Int((Double(f) / Double(skip)).rounded()) : 0
            if skip > 0 && h % 2 == 1 && abs(f - h * skip) <= 6 { continue }
            let a = Double(harmonicAmplitude(signal: w, bin: f / 2, fundamental: Float(f), sr: Float(T.sr)))
            e += a * a / 2
        }
        return 10 * log10(max(e, 1e-24))
    }

    @Test("input damps the RES 20 oscillation: a 0 dBFS sine at FREQ / 4 lowers it by at least 6 dB")
    func ladderOscillationDampedByInput() {
        let p = Self.char(res: 20)
        let free = Self.bandRmsDb(T.render([Float](repeating: 0, count: 3 * T.sr), params: p), skip: 250)
        let driven = Self.bandRmsDb(T.render(renderSine(freq: 250, amp: 1, seconds: 3), params: p), skip: 250)
        #expect(driven <= free - 6, "oscillation band \(driven) dBFS with input vs \(free) dBFS free")
    }

    @Test("DRIVE deepens the ladder: THD at 0 dBFS rises from DRIVE 0 to 0.5 to 1")
    func ladderDriveDeepens() {
        let t = [Float(0), 0.5, 1].map { Self.thd(Self.harmonics100(Self.char(res: 10, drive: $0))) }
        #expect(t[0] < t[1] && t[1] < t[2], "THD \(t.map { $0 * 100 }) %")
    }

    /// A kick (or `input`) at `scale` through `p`: the ring (RMS of 0.35...0.6 s, after
    /// the 0.3 s hit) in dB re the input scale, and the output peak.
    static func kickRing(_ p: GDSPFilterParams, input: [Float] = FilterBankTests.syntheticKick(),
                         scale: Float) -> (ring: Float, peak: Float) {
        let y = T.render(input.map { $0 * scale }, params: p)
        let ring = rmsDb(Array(y[(35 * T.sr / 100)..<(60 * T.sr / 100)])) - 20 * log10(scale)
        return (ring, y.map { abs($0) }.max() ?? 0)
    }

    @Test("a loud kick through a resonant ladder (RES 12 / 16, BASS 1, DRIVE 1) damps its ring and stays bounded",
          arguments: [Float(12), Float(16)])
    func ladderLoudKickRing(res: Float) {
        // Review Focus 1. The ring after a 0 dBFS hit, re the input, is
        // lower than after a -60 dBFS one: the saturation does not lift it
        // (RES 12 and 16 are below the oscillation point, where the make-up
        // is 1). DRIVE 0 holds within 1 dB: at RES 12 the ring is the decay
        // after the hit's quiet end, which is linear.
        //
        // DRIVE 1 is checked against two references. (a) The linear ladder
        // fed the drive stage's own output for the loud kick (the kick
        // through DRIVE 1 on an open SVF, scaled to -60 dB, through the
        // same ladder at DRIVE 0; filter character Task 3): the drive's
        // harmonics of the kick land on FREQ, so a loud driven kick excites
        // the ring more than a quiet one before the ladder sees it. A
        // linear ladder (H 100, probe) read that drive excess as +6.1 dB at
        // RES 12; the saturating ladder takes 5.4 dB of it back. (b) The
        // quiet kick at DRIVE 1, within 1 dB (Task 3 fix round): with the
        // BASS shelf it reads +0.43 dB at RES 12 (loud -46.2 dB re input,
        // quiet -46.6; Task 2's loud ring was -43.4).
        let p = Self.char(res: res, drive: 1, cutoff: 100)
        let loud = Self.kickRing(p, scale: 1)
        #expect(loud.peak < Self.kickBar, "RES \(res): kick peak \(loud.peak)")
        let open = T.params(cutoff: 0.45 * Float(T.sr), res: 0.707, drive: 1)
        let driven = T.render(FilterBankTests.syntheticKick(), params: open)
        let lin = Self.kickRing(Self.char(res: res, drive: 0, cutoff: 100), input: driven, scale: 0.001)
        #expect(loud.ring < lin.ring, "RES \(res): ring \(loud.ring) dB re input loud vs \(lin.ring) dB linear")
        // (b): a hard hit does not ring more than a soft one, within 1 dB
        // (+0.43 dB at RES 12; RES 16 reads -30.9 dB loud vs +2.3 quiet).
        let small = Self.kickRing(p, scale: 0.001)
        #expect(loud.ring < small.ring + 1, "RES \(res): ring \(loud.ring) dB re input loud vs \(small.ring) dB small")
        let p0 = Self.char(res: res, drive: 0, cutoff: 100)
        let loud0 = Self.kickRing(p0, scale: 1), small0 = Self.kickRing(p0, scale: 0.001)
        #expect(loud0.peak < Self.kickBar, "RES \(res) DRIVE 0: kick peak \(loud0.peak)")
        #expect(loud0.ring < small0.ring + 1, "RES \(res) DRIVE 0: ring \(loud0.ring) dB loud vs \(small0.ring) dB small")
    }

    /// Band-limited 110 Hz saw at 0 dBFS peak, `seconds` long.
    static func saw110(seconds: Double) -> [Float] {
        let n = Int(seconds * Double(T.sr))
        var x = [Double](repeating: 0, count: n)
        for h in 1...180 {
            let w = 2 * Double.pi * 110 * Double(h) / Double(T.sr)
            for i in 0..<n { x[i] += sin(w * Double(i)) / Double(h) }
        }
        let peak = x.map { abs($0) }.max() ?? 1
        return x.map { Float($0 / peak) }
    }

    @Test("a DRIVE triangle 0...1 per block does not click (headroom ramp, make-up)",
          arguments: [Float(12), Float(20)])
    func ladderDriveSweepSmooth(res: Float) {
        // DRIVE moves the stage headroom H and, above the oscillation
        // point, the make-up (H0 / H); both ramp per sample. Reference: the
        // largest steady ratio at DRIVE 0 / 0.5 / 1.
        let x = renderSine(freq: 110, amp: 0.3, seconds: 3)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 40) / 20
            return Self.lad(cutoff: 800, res: res, drive: ph <= 1 ? ph : 2 - ph)
        }
        let swept = maxCurvatureSpikeRatio(Array(T.render(x, params: Self.lad(cutoff: 800, res: res), schedule: sched)
            .dropFirst(T.sr / 4)))
        let base = [Float(0), 0.5, 1].map {
            maxCurvatureSpikeRatio(Array(T.render(x, params: Self.lad(cutoff: 800, res: res, drive: $0)).dropFirst(T.sr / 4)))
        }.max() ?? 0
        #expect(swept <= 3 * base, "RES \(res): swept \(swept) vs steady \(base)")
    }

    @Test("a FREQ triangle 100...2000 Hz on a 0 dBFS saw at RES 15 does not chatter or click")
    func ladderFreqSweepSmooth() {
        // Review Focus 3: the level-dependent cutoff must not click where
        // the sweep crosses the saw's harmonics. FREQ moves per 512-frame
        // block on a 1 s triangle; reference: the largest steady ratio of
        // fixed FREQs across the sweep (the saw's own edges at FREQ 2000
        // set it, about 11). Calibration (helper rule): a click, the state
        // re-primed every 16th block, reads about 7700 (checked below); the
        // sweep without the per-sample FREQ ramp reads 0.92 x steady, so a
        // block-stepped FREQ is not a click on this signal.
        let x = Self.saw110(seconds: 4)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 86) / 43
            let tri = ph <= 1 ? ph : 2 - ph
            return Self.char(res: 15, cutoff: 100 * pow(20, tri))
        }
        let start = Self.char(res: 15, cutoff: 100)
        let swept = maxCurvatureSpikeRatio(Array(T.render(x, params: start, schedule: sched).dropFirst(T.sr / 4)))
        let base = [Float(100), 300, 1000, 2000].map {
            maxCurvatureSpikeRatio(Array(T.render(x, params: Self.char(res: 15, cutoff: $0)).dropFirst(T.sr / 4)))
        }.max() ?? 0
        #expect(swept <= 3 * base, "swept \(swept) vs steady \(base)")
        let bank = FilterBank(sampleRate: T.sr)
        let clicky: (Int) -> GDSPFilterParams = { b in
            if b % 16 == 15 { bank.prime(channel: 0, params: sched(b)) }
            return sched(b)
        }
        let mutant = maxCurvatureSpikeRatio(Array(T.render(x, params: start, bank: bank, schedule: clicky)
            .dropFirst(T.sr / 4)))
        #expect(mutant > 3 * base, "the metric no longer sees a click: \(mutant) vs steady \(base)")
    }

    // MARK: - Weight (ladder fatness Task 1, research 2026-10-21 A.1 / A.3)

    /// The calibrated hits the research measured with (method section 1):
    /// the default PitchSweepDrum kick and a KarplusStrong bass at C2.
    static let calKick = StreamedFidelity.streamed(PitchSweepDrum(), PitchSweepDrum().defaultParams)
    static let calBass = StreamedFidelity.streamed(KarplusStrongEngine(), KarplusStrongEngine().defaultParams,
                                                   hz: 65.406)

    /// `x` through `p` on a channel primed at `p` (no fade-in), as the
    /// research harness renders.
    static func primed(_ x: [Float], _ p: GDSPFilterParams) -> [Float] {
        let bank = FilterBank(sampleRate: T.sr)
        bank.prime(channel: 0, params: p)
        return T.render(x, params: p, bank: bank)
    }

    /// Hann-windowed DFT amplitude of `x` at `f` Hz (any frequency).
    static func dftAmp(_ x: ArraySlice<Float>, _ f: Double) -> Double {
        let n = x.count, w0 = 2 * Double.pi * f / Double(T.sr)
        var re = 0.0, im = 0.0, ws = 0.0
        for (i, v) in x.enumerated() {
            let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n - 1))
            re += Double(v) * w * cos(w0 * Double(i))
            im -= Double(v) * w * sin(w0 * Double(i))
            ws += w
        }
        return 2 * (re * re + im * im).squareRoot() / ws
    }

    /// Energy (dB, arbitrary reference) of `x` in 30...200 Hz: the Hann
    /// DFT over the whole render on a 0.5 Hz grid (research section 1).
    static func lowBandDb(_ x: [Float]) -> Double {
        var e = 0.0
        for f in stride(from: 30.0, through: 200.0, by: 0.5) {
            let a = dftAmp(x[...], f)
            e += a * a
        }
        return 10 * log10(max(e, 1e-30))
    }

    /// Harmonic density of the bass (research A.1.2): energy of harmonics
    /// 2...8 re the fundamental over 0.15...0.65 s, dB. Each harmonic is the
    /// largest DFT amplitude within 1 % of h f0, f0 the strongest 60...71 Hz.
    static func bassHd(_ y: [Float]) -> Double {
        let w = y[(15 * T.sr / 100)..<(65 * T.sr / 100)]
        func peak(_ c: Double, _ span: Double) -> Double {
            stride(from: c * (1 - span), through: c * (1 + span), by: 0.1).map { dftAmp(w, $0) }.max() ?? 0
        }
        let f0 = stride(from: 60.0, through: 71.0, by: 0.1).max { dftAmp(w, $0) < dftAmp(w, $1) } ?? 65.4
        let h1 = dftAmp(w, f0)
        let hs = (2...8).map { peak(Double($0) * f0, 0.01) }
        return 10 * log10(hs.map { $0 * $0 }.reduce(0, +) / (h1 * h1))
    }

    /// LP at FREQ 150, BASS 1, DRIVE 0: the user's kick case. LADDER 24 or
    /// SVF 24 (`svf`).
    static func weightLp(res: Float, svf: Bool = false) -> GDSPFilterParams {
        svf ? T.params(type: lp, cutoff: 150, res: res, slope: s24) : lad(cutoff: 150, res: res)
    }

    /// Ladder fatness Task 1 (F1 + F2 + F3). The shipped ladder read -2.89 /
    /// -3.35 dB (kick) and -3.11 / -3.65 dB (bass) re SVF 24 at RES 2 / 8;
    /// now -0.31 / -0.40 and -0.72 / -1.23. The spec's -1 dB floor was
    /// mis-derived from the research (its F1 + F3 row at gain 1.25 read
    /// -0.8 on the bass at RES 8); controller ruling: -1.5...+2 dB.
    /// Ladder warmth Task 2 (fallback biases, 8 Hz HP): bass at RES 8
    /// -1.494; of that the asymmetry costs 0.145 dB (symmetric stages
    /// -1.349) and the HP 0.122 (HP off -1.372). By-ear tuning 2026-10-25:
    /// stage 3 at +0.10 reads -0.411 / -0.506 (kick), -1.010 / -1.515
    /// (bass) at RES 2 / 8. Controller ruling: the RES 8 bass floor is
    /// -1.6 dB (0.015 dB is far below audibility; an output-gain trim sized
    /// to the threshold was bar-gaming). Kick and RES 2 keep -1.5.
    @Test("LP FREQ 150: LADDER 24 30-200 Hz energy within -1.5...+2 dB of SVF 24 on kick and bass, RES 2 / 8 (bass RES 8: -1.6)")
    func ladderWeightVsSVF() {
        for (name, x) in [("kick", Self.calKick), ("bass", Self.calBass)] {
            for res: Float in [2, 8] {
                let d = Self.lowBandDb(Self.primed(x, Self.weightLp(res: res))) -
                    Self.lowBandDb(Self.primed(x, Self.weightLp(res: res, svf: true)))
                let floor = name == "bass" && res == 8 ? -1.6 : -1.5
                #expect(d >= floor && d <= 2, "\(name) RES \(res): LADDER 24 low band \(d) dB re SVF 24")
            }
        }
    }

    /// RMS (dBFS) of the first 50 ms of the calibrated kick through LADDER
    /// 24, LP FREQ 150, DRIVE 0, measured on the shipped ladder before this
    /// task, and the margin re it each RES must keep (RES, shipped, margin).
    /// Measured after: -12.61 (+1.51) at RES 2, -12.07 (-0.52) at RES 8,
    /// where the raised RES table's higher peak takes back what the shelf
    /// and gain add. The spec's +1.5 at both was mis-derived from the
    /// research; controller ruling: +1.0 at RES 2, no worse than -1.0 at 8.
    static let shippedKickAttack: [(Float, Double, Double)] = [(2, -14.12, 1.0), (8, -11.56, -1.0)]

    @Test("the kick's first 50 ms through LADDER 24: +1 dB over the shipped ladder at RES 2, within 1 dB at RES 8")
    func ladderKickAttack() {
        for (res, shipped, margin) in Self.shippedKickAttack {
            let y = Self.primed(Self.calKick, Self.weightLp(res: res))
            let att = Double(rmsDb(Array(y.prefix(T.sr / 20))))
            #expect(att >= shipped + margin, "RES \(res): attack \(att) dBFS vs shipped \(shipped)")
        }
    }

    /// Harmonic density (`bassHd`) of the C2 bass through LADDER 24, LP
    /// FREQ 150, DRIVE 0: (RES, floor). Shipped before this task: -19.21 dB
    /// at RES 2, -7.48 at RES 8 (SVF 24: -7.68 / -4.10). Measured after:
    /// -18.63 / -10.55. The spec's +4 dB was F3 alone in the research; the
    /// shelf at FREQ / 2 lifts the 65 Hz fundamental under FREQ 150, so
    /// F1 + F3 reads +0.6 / -3.1 (research: -18.6 / -10.6). Controller
    /// ruling: no-regression bars at the measured values; RES 2 at the
    /// shipped value - 1 dB, RES 8 at the measured value - 1 dB (the ruling's
    /// shipped - 1 dB cannot hold there: -10.55 against -8.48).
    static let bassHdFloor: [(Float, Double)] = [(2, -19.21 - 1), (8, -10.55 - 1)]

    @Test("the C2 bass through LADDER 24 keeps its harmonic density (no-regression bars)")
    func ladderBassHarmonics() {
        for (res, floor) in Self.bassHdFloor {
            let hd = Self.bassHd(Self.primed(Self.calBass, Self.weightLp(res: res)))
            #expect(hd >= floor, "RES \(res): HD \(hd) dB vs floor \(floor)")
        }
    }

    /// Fix round 1 (DRIVE 1 headroom 0.8): THD of a 0 dBFS 100 Hz tone at
    /// RES 2 reads 11.5 % at DRIVE 0 and 31.2 % at DRIVE 1, 2.71 x.
    @Test("DRIVE has range on the ladder: THD at 0 dBFS (100 Hz, LP, FREQ 1000, RES 2) at DRIVE 1 vs DRIVE 0")
    func ladderDriveRange() {
        let t0 = Self.thd(Self.harmonics100(Self.char(res: 2, drive: 0)))
        let t1 = Self.thd(Self.harmonics100(Self.char(res: 2, drive: 1)))
        #expect(t1 >= Self.driveRangeRatio * t0, "THD \(t0 * 100) % at DRIVE 0, \(t1 * 100) % at DRIVE 1")
    }
    static let driveRangeRatio: Float = 2.5

    /// Worst fold of a -12 dBFS 12 kHz tone through LADDER 24 at DRIVE 1
    /// (LP 19 kHz, RES 10), dB re the tone, as measured (shipped ladder:
    /// -38.70; with the output gain and RES table: -34.89; fix round 1,
    /// DRIVE 1 headroom 0.8: -29.20); the ceiling is 1 dB over it (Review
    /// Focus 4). Above the DIODE's -35 dB ceiling: recorded, not a bar.
    static let aliasDrive1Db = -29.20

    @Test("LADDER at DRIVE 1 on a 12 kHz tone: aliasing recorded and capped")
    func ladderAliasDrive1() {
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        let y = T.render(x, params: Self.lad(cutoff: 19000, res: 10, drive: 1))
        let worst = Double(worstNonHarmonicFoldDb(y, fundamental: 12000, sr: T.sr))
        #expect(worst < Self.aliasDrive1Db + 1, "worst fold \(worst) dB (recorded \(Self.aliasDrive1Db))")
    }

    // MARK: - SVF 24

    @Test("SVF 24 small-signal response equals two cascaded RBJ sections at 2x the rate", arguments: [
        (lp, Float(0.707), Float(0.1)), (lp, Float(5), Float(0.001)),
        (hp, Float(0.707), Float(0.1)), (hp, Float(5), Float(0.001)),
        (bp, Float(0.707), Float(0.1)), (bp, Float(5), Float(0.001)),
    ])
    func svf24SmallSignal(type: Int32, res: Float, amp: Float) {
        let fc = 1000.0
        for f in [100, 1000, 2000, 8000] {
            let want = T.svf24Db(type: Int(type), fc: fc, res: Double(res), f: Double(f), rate: 88200)
            guard want > -40 else { continue }
            let got = Self.gainDb(T.params(type: type, cutoff: Float(fc), res: res, slope: Self.s24), freq: f, amp: amp)
            #expect(abs(got - want) < 0.1, "type \(type) RES \(res) at \(f) Hz: \(got) vs \(want)")
        }
    }

    @Test("SVF 24 at RES 20 self-oscillates in tune at a stable level")
    func svf24SelfOscillation() {
        let freq = 440.0
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let y = T.render(silence, params: T.params(type: Self.lp, cutoff: Float(freq), res: 20, slope: Self.s24))
        let tail = Array(y.suffix(T.sr))
        let f0 = PitchMeasure.fundamental(tail, sampleRate: T.sr, from: 0, count: tail.count,
                                          minHz: freq / 2, maxHz: freq * 2)
        #expect(abs(T.cents(f0, freq)) <= 5, "measured \(f0)")
        let last = rmsDb(Array(y.suffix(T.sr / 2)))
        let before = rmsDb(Array(y.suffix(T.sr).prefix(T.sr / 2)))
        #expect(abs(last - before) < 1, "level drifts: \(before) -> \(last)")
        #expect(last > -12 && last < -3, "level \(last) dBFS")
    }

    // MARK: - Switching

    /// Config `i` of the switching schedules: model, slope and type cycle
    /// so that consecutive configs change one, two or all three.
    static func switchConfig(_ i: Int, cutoff: Float, res: Float) -> GDSPFilterParams {
        let types = [lp, bp, hp, notch]
        return T.params(type: types[(i / 4) % 4], cutoff: cutoff, res: res, model: Int32(i % 2),
                        slope: Int32((i / 2) % 2))
    }

    @Test("MODEL, SLOPE and TYPE switches on a ringing filter do not click, also inside a fade",
          arguments: [Float(6), Float(14)])
    func modelSlopeSwitchSmooth(res: Float) {
        // RES 14 also covers the partly seeded start of an incoming filter.
        // The reference is the largest steady curvature ratio of the 16
        // configs the schedule visits (the scream tests' `switchCurvature`
        // rule), not the SVF LP 12's alone: since the models have their own
        // RES laws (filter character Task 1), an SVF <-> LADDER crossfade
        // sums two sines of different level and phase, and where that sum
        // runs nearly straight for 30 samples the windowed median curvature
        // falls and a normal waveform peak reads 4.3 x the SVF LP 12's 1.33
        // (no step and no kink: its second difference is the sine's own,
        // 1.0e-3). A click reads 50 and more.
        // Bar (controller ruling, filter character Task 1): 5 x where the
        // incoming engines start cleared (RES below 10, the seed threshold
        // of `startFade`): unmatched models crossfading collapse the windowed
        // median; this schedule read 4.04 x at RES 6 (the old code up to
        // 4.00 x at neighbouring RES and input frequencies), while the same
        // schedule with hard switches reads 2487 x. 3 x elsewhere.
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        // 64-frame blocks: a change every 6 blocks (384 samples), and every
        // other time a second change one block (64 samples) later, inside
        // the first one's fade.
        let sched: (Int) -> GDSPFilterParams = { b in
            Self.switchConfig((b / 6) * 2 + (b % 12 == 0 ? 1 : 0), cutoff: 800, res: res)
        }
        let y = T.render(x, params: T.params(), block: 64, schedule: sched)
        let base = (0..<16).map {
            maxCurvatureSpikeRatio(Array(T.render(x, params: Self.switchConfig($0, cutoff: 800, res: res), block: 64)
                .dropFirst(T.sr / 4)))
        }.max() ?? 0
        let s = maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4)))
        let bar: Float = res < 10 ? 5 : 3
        #expect(s <= bar * base, "RES \(res): switched \(s) vs steady \(base) (bar \(bar) x)")
    }

    @Test("SLOPE-only switches 12 <-> 24 on a ringing filter do not click",
          arguments: [Int32(0), Int32(1)])
    func slopeSwitchSmooth(model: Int32) {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        let still = T.render(x, params: T.params(type: Self.lp, cutoff: 800, res: 6, model: model))
        // 64-frame blocks: the slope flips every 6 blocks (384 samples).
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(type: Self.lp, cutoff: 800, res: 6, model: model, slope: Int32((b / 6) % 2))
        }
        let y = T.render(x, params: T.params(), block: 64, schedule: sched)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "model \(model): switched \(s) vs still \(base)")
    }

    @Test("a second TYPE change inside a TYPE fade does not click (SVF 12, the old TODO)")
    func typeRetargetSmooth() {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        let still = T.render(x, params: T.params(type: Self.lp, cutoff: 800, res: 8))
        let types = [Self.lp, Self.bp, Self.hp, Self.notch]
        // 64-frame blocks: a TYPE change every 6 blocks, then a second one
        // a block later, inside the 192-sample fade of the first.
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(type: types[(b / 6 + (b % 6 == 0 ? 1 : 0) * 2) % 4], cutoff: 800, res: 8)
        }
        let y = T.render(x, params: T.params(), block: 64, schedule: sched)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "switched \(s) vs still \(base)")
    }

    /// Largest sample-to-sample step of `y` from `from` on.
    static func maxStep(_ y: [Float], from: Int) -> Float {
        var m: Float = 0
        for i in max(from, 1)..<y.count { m = max(m, abs(y[i] - y[i - 1])) }
        return m
    }

    @Test("a MODEL switch back during the fade retargets from the current mix without a step",
          arguments: [Int32(0), Int32(1)])
    func midFadeRetarget(slope: Int32) {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 1)
        let svf = T.params(type: Self.lp, cutoff: 800, res: 2, slope: slope)
        var lad = svf
        lad.model = Self.ladder
        let switchAt = T.sr / 2 / 32  // 32-frame blocks: SVF -> LADDER here, back 3 blocks (96 samples) later
        let sched: (Int) -> GDSPFilterParams = { b in b >= switchAt && b < switchAt + 3 ? lad : svf }
        let y = T.render(x, params: svf, block: 32, schedule: sched)
        let still = T.render(x, params: svf, block: 32)
        let steady = Self.maxStep(still, from: T.sr / 4)
        let got = Self.maxStep(y, from: T.sr / 4)
        #expect(got <= 1.5 * steady, "slope \(slope): largest step \(got) vs steady \(steady)")
    }

    @Test("switching MODEL or SLOPE while self-oscillating neither spikes nor drops out")
    func modelSwitchWhileOscillating() {
        // Review focus 2: every ordered pair of SVF 12 / SVF 24 / LADDER 12 /
        // LADDER 24 at RES 20, 440 Hz, switched after 3 s of oscillation.
        let configs = [T.params(type: Self.lp, cutoff: 440, res: 20),
                       T.params(type: Self.lp, cutoff: 440, res: 20, slope: Self.s24),
                       Self.lad(slope: Self.s12, cutoff: 440, res: 20), Self.lad(slope: Self.s24, cutoff: 440, res: 20)]
        let n = 3 * T.sr
        let blocks = n / 512
        let silence = [Float](repeating: 0, count: 2 * n)
        let steady = configs.map { T.render(silence, params: $0) }
        func peak(_ v: ArraySlice<Float>) -> Float { v.map { abs($0) }.max() ?? 0 }
        for a in configs.indices {
            for b in configs.indices where b != a {
                let y = T.render(silence, params: configs[a], schedule: { k in k < blocks ? configs[a] : configs[b] })
                #expect(y.allSatisfy { $0.isFinite })
                // Spike: the peak after the switch stays within 1 dB of the
                // larger steady peak.
                let bound = max(peak(steady[a].suffix(T.sr)), peak(steady[b].suffix(T.sr))) * pow(10, 1.0 / 20)
                let after = peak(y[(blocks * 512)...])
                #expect(after <= bound, "\(a) -> \(b): peak \(after) vs bound \(bound)")
                // Dropout: no 10 ms window falls more than 3 dB below the
                // quieter steady level (the incoming filter starts primed).
                let quiet = min(rmsDb(Array(steady[a].suffix(T.sr / 2))), rmsDb(Array(steady[b].suffix(T.sr / 2))))
                var dip: Float = 0
                var t = blocks * 512
                while t + 441 <= y.count { dip = min(dip, rmsDb(Array(y[t..<(t + 441)])) - quiet); t += 441 }
                #expect(dip > -3, "\(a) -> \(b): 10 ms level dips \(dip) dB")
            }
        }
    }

    /// Bar 2 dB (ladder fatness Task 1, was 1): the +1.6 dB ladder output
    /// gain; the user accepted level changes between models. Measured
    /// +1.66 / +1.31 dB SVF -> LADDER at slope 12 / 24.
    @Test("a MODEL switch at RES 0.707 keeps a passband tone's level within 2 dB", arguments: [Int32(0), Int32(1)])
    func modelSwitchLevel(slope: Int32) {
        let x = renderSine(freq: 100, amp: 0.3, seconds: 2)
        let svf = T.params(type: Self.lp, cutoff: 1000, res: 0.707, slope: slope)
        let lad = Self.lad(slope: slope, cutoff: 1000, res: 0.707, bass: 1)
        let half = T.sr / 512
        let y = T.render(x, params: svf, schedule: { b in b < half ? svf : lad })
        let before = rmsDb(Array(y[(half * 512 - T.sr / 4)..<(half * 512)]))
        let after = rmsDb(Array(y.suffix(T.sr / 4)))
        #expect(abs(after - before) < 2, "slope \(slope): \(before) -> \(after) dB")
    }

    // MARK: - Prime, chunks, robustness

    @Test("a primed ladder starts with no fade-in, and chunking is bit-exact")
    func ladderPrimeAndChunks() {
        let p = Self.lad(cutoff: 300)
        var impulse = [Float](repeating: 0, count: 4096)
        impulse[0] = 1
        let primed = FilterBank(sampleRate: T.sr)
        primed.prime(channel: 0, params: p)
        let got = T.render(impulse, params: p, bank: primed)
        let warm = FilterBank(sampleRate: T.sr)
        _ = T.render([Float](repeating: 0, count: T.sr), params: p, bank: warm)
        let want = T.render(impulse, params: p, bank: warm)
        for i in 0..<512 { #expect(abs(got[i] - want[i]) < 1e-4, "sample \(i): \(got[i]) vs \(want[i])") }

        let x = FilterBankTests.seededNoise(seed: 7, count: T.sr)
        let q = Self.lad(type: Self.bp, slope: Self.s24, cutoff: 1500, res: 12, drive: 0.6, bass: 0.5)
        #expect(T.render(x, params: q) == T.render(x, params: q, block: x.count))
    }

    @Test("hostile model / slope / bass: finite, bounded, no allocation")
    func ladderZeroAllocationAndHostile() {
        let x = renderSine(freq: 200, amp: 0.8, seconds: 10)
        let bad = T.hostileValues + [0.5, 1, -0.5, 2]
        let sched: (Int) -> GDSPFilterParams = { b in
            T.hostileParams(block: b, slope: Int32(b % 4) - 1, bass: bad[b % bad.count])
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        #expect(y.allSatisfy { $0.isFinite })
        #expect((y.map { abs($0) }.max() ?? 0) < 10)

        let bank = FilterBank(sampleRate: T.sr)
        var l = [Float](repeating: 0.1, count: 512), r = l
        gdsp_alloc_counter_begin()
        for b in 0..<2000 {
            var p = T.cyclingParams(block: b)
            p.model = Int32(b / 7 % 5) - 1
            p.slope = Int32(b / 3 % 4) - 1
            p.bass = bad[b % bad.count]
            bank.process(channel: b % FilterBank.channelCount, left: &l, right: &r, count: 512, params: p)
        }
        #expect(gdsp_alloc_counter_end() == 0)
    }

    @Test("a NaN input sample falls back to dry and the next block is finite")
    func ladderNaNInput() {
        var x = renderSine(freq: 300, amp: 0.3, seconds: 0.1)
        let bad = 100
        x[bad] = .nan
        let y = T.render(x, params: Self.lad(cutoff: 800, res: 4, drive: 0.3))
        for i in 0..<1024 where i != bad { #expect(y[i].isFinite, "sample \(i)") }
        #expect(y[bad].isNaN)
        #expect(y[1024...].allSatisfy { $0.isFinite })
    }

    @Test("a fixed ladder render is pinned (catches accidental DSP changes)")
    func ladderBitIdentity() {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        let sched: (Int) -> GDSPFilterParams = { b in
            Self.lad(type: Self.lp, slope: Self.s24, cutoff: Float(300 + b * 60), res: 12, drive: 0.5,
                     bass: Float(b % 11) / 10)
        }
        let y = T.render(x, params: Self.lad(), schedule: sched)
        FilterReference.check("ladderBitIdentity", FilterReference.summary(y), FilterReference.ladderBitIdentity)
    }
    // Tolerance reference `FilterReference.ladderBitIdentity` (C3, drift
    // on; the FNV pin's history is in git); update only for an intended
    // ladder DSP change, and say so in the commit.

    /// One ladder engine, a SLOPE and TYPE change in one step every 6
    /// 64-frame blocks (RES 6, 300 Hz sine, FREQ 800): curvature-spike ratio
    /// of the switched render and the larger of the two configs' steady.
    static func slopeTypeStep(from a: GDSPFilterParams, to b: GDSPFilterParams) -> (got: Float, base: Float) {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        let y = T.render(x, params: a, block: 64, schedule: { k in (k / 6) % 2 == 0 ? a : b })
        let base = [a, b].map { maxCurvatureSpikeRatio(Array(T.render(x, params: $0, block: 64).dropFirst(T.sr / 4))) }
            .max() ?? 0
        return (maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4))), base)
    }

    @Test("a simultaneous SLOPE and TYPE step on one ladder (HP 24 <-> NOTCH 12, HP 24 <-> LP 12) does not click")
    func ladderSlopeTypeStep() {
        // Found by the scream switching tests. The per-type k of the SVF
        // match ramped linearly over one host block on a TYPE or SLOPE
        // change, and the ramp's start was a slope corner (HP 24 carries
        // the loop node u): HP 24 -> LP 12 read 3.99 x steady. With one k
        // per engine a TYPE or SLOPE change moves no k.
        let r = Self.slopeTypeStep(from: Self.lad(type: Self.hp, slope: Self.s24, cutoff: 800, res: 6),
                                   to: Self.lad(type: Self.notch, slope: Self.s12, cutoff: 800, res: 6))
        #expect(r.got <= 3 * r.base, "HP 24 <-> NOTCH 12: \(r.got) vs steady \(r.base)")
        let lp = Self.slopeTypeStep(from: Self.lad(type: Self.hp, slope: Self.s24, cutoff: 800, res: 6),
                                    to: Self.lad(type: Self.lp, slope: Self.s12, cutoff: 800, res: 6))
        #expect(lp.got <= 3 * lp.base, "HP 24 <-> LP 12: \(lp.got) vs steady \(lp.base)")
    }

    @Test("BASS swept per block does not click")
    func bassRampSmooth() {
        let x = renderSine(freq: 110, amp: 0.3, seconds: 4)
        let still = T.render(x, params: Self.lad(cutoff: 400, res: 10, bass: 0.5))
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 40) / 20
            return Self.lad(cutoff: 400, res: 10, bass: ph <= 1 ? ph : 2 - ph)
        }
        let swept = T.render(x, params: Self.lad(cutoff: 400, res: 10), schedule: sched)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(swept.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "swept \(s) vs still \(base)")
    }

    // MARK: - Breathing resonance (ladder warmth Task 3)

    /// LADDER LP 24 at FREQ 150, BASS 1, DRIVE 0 on the kick loop: the
    /// breathing's case (spec part 4).
    static func breath(_ res: Float) -> GDSPFilterParams { lad(cutoff: 150, res: res) }

    /// `x` through `p` on a channel primed at `p`, in 32-frame blocks (as
    /// `ScreamFilterTests.topRender`), with the breathing forced off
    /// (`gdsp_debug_filter_bypass_ladder_breath`) when `bypass`.
    static func breathRender(_ x: [Float], _ p: GDSPFilterParams, bypass: Bool = false,
                             schedule: ((Int) -> GDSPFilterParams)? = nil) -> [Float] {
        let bank = FilterBank(sampleRate: T.sr)
        gdsp_debug_filter_bypass_ladder_breath(bank.handle, bypass ? 1 : 0)
        bank.prime(channel: 0, params: p)
        return T.render(x, params: p, block: 32, bank: bank, schedule: schedule)
    }

    /// 10 ms RMS of `y` ending `ms` milliseconds after the start of beat `b`.
    static func ringAt(_ y: [Float], beat b: Int, ms: Int) -> Float {
        let end = b * ScreamFilterTests.beat + ms * T.sr / 1000
        return rmsDb(Array(y[(end - 441)..<end]))
    }

    /// RMS of `y` over `widthMs` milliseconds centred `ms` milliseconds
    /// after the start of beat `b`, dBFS.
    static func ringAround(_ y: [Float], beat b: Int, ms: Int, widthMs: Int) -> Float {
        let c = b * ScreamFilterTests.beat + ms * T.sr / 1000, h = widthMs * T.sr / 2000
        return rmsDb(Array(y[(c - h)..<(c + h)]))
    }

    // The duck bar is relative only: the ring 300 ms after kick 9 at least
    // 3 dB under the same loop with the breathing forced off (the same beat
    // in both renders). Measured 4.42 dB (-17.02 vs -12.60 dBFS). Task 3's
    // absolute bar (the 300 ms ring at least 2.5 dB under the ring before
    // kick 10; plan 3, research s_all -18 vs -14.0) was dropped in the
    // final fix wave: it read 2.79 on a 10 ms window that sits on the ring
    // x kick-body beat (20 ms-spaced readings 280 / 300 / 320 / 340 ms:
    // -10.6 / -17.0 / -12.5 / -18.1 dBFS), and widening that window to
    // 30 ms centred, to cover the beat, reads 0.24 dB, so the absolute
    // comparison measures the beat, not the breathing (final review,
    // Minor 2).
    @Test("breathing at RES 20: the ring 300 ms after kick 9 is 3 dB under the bypassed breathing's, the ring before kick 10 within 2 dB of the free ring")
    func ladderBreathing() {
        let p = Self.breath(20)
        let y = Self.breathRender(ScreamFilterTests.loop(hat: false), p)
        let mid = Self.ringAt(y, beat: 8, ms: 300)
        let pre = Self.ringAt(y, beat: 8, ms: ScreamFilterTests.beat * 1000 / T.sr - 20)
        let free = rmsDb(Array(T.render([Float](repeating: 0, count: 4 * T.sr), params: p).suffix(T.sr / 2)))
        #expect(abs(pre - free) <= 2, "ring before the next kick \(pre) vs free ring \(free)")   // -14.2 vs -12.4
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak < Self.kickBar, "peak \(peak)")                                               // 0.85 (bypassed 0.99)
        let off = Self.breathRender(ScreamFilterTests.loop(hat: false), p, bypass: true)
        let midOff = Self.ringAt(off, beat: 8, ms: 300)
        #expect(mid <= midOff - 3, "ring at 300 ms \(mid) dBFS vs bypassed \(midOff)")             // -17.02 vs -12.60
    }

    /// The breathing on the 12 dB LP and HP slopes (final review, Important
    /// 1): their type gains (`ladderOscTrim`) read the steady k, so a hit
    /// ducks the ring as on LP 24 instead of swelling it. RES 20, FREQ 150,
    /// kick loop, re the bypassed breathing; 30 ms windows centred 20 / 40
    /// / 60 ms after kick 9 (the hit), 10 ms ending 300 ms after it.
    /// With the type gains on k_eff (before the fix), on - bypassed, dB:
    /// LP 12 +1.16 / +1.30 / +1.49 in the hit, -5.95 at 300 ms; HP 12
    /// +1.41 / +1.36 / +0.57, -1.59. With the steady k: LP 12 -1.26 /
    /// -1.78 / -1.81, -8.12; HP 12 -0.94 / -1.65 / -2.69, -3.74 (LP 24:
    /// -1.27 / -1.68 / -1.68, -4.42).
    @Test("breathing on LP 12 and HP 12 at RES 20: no swell into the hit, the ring 300 ms after it 2 dB under the bypassed breathing's",
          arguments: [Int32(GDSP_FILTER_LP), Int32(GDSP_FILTER_HP)])
    func ladderBreathing12(type: Int32) {
        let p = Self.lad(type: type, slope: Self.s12, cutoff: 150, res: 20)
        let x = ScreamFilterTests.loop(hat: false)
        let on = Self.breathRender(x, p), off = Self.breathRender(x, p, bypass: true)
        for ms in [20, 40, 60] {
            let a = Self.ringAround(on, beat: 8, ms: ms, widthMs: 30), b = Self.ringAround(off, beat: 8, ms: ms, widthMs: 30)
            #expect(a <= b, "type \(type), \(ms) ms after kick 9: \(a) dBFS vs bypassed \(b)")
        }
        let mid = Self.ringAt(on, beat: 8, ms: 300), midOff = Self.ringAt(off, beat: 8, ms: 300)
        #expect(mid <= midOff - 2, "type \(type), ring at 300 ms \(mid) dBFS vs bypassed \(midOff)")
    }

    @Test("breathing contributes exactly nothing below RES 15 (bit-equal to the bypassed breathing at RES 14.9)")
    func ladderBreathOffBelow15() {
        let x = ScreamFilterTests.loop(hat: false, beats: 4, tail: 1)
        for res: Float in [12, 14.9, 15] {
            let on = Self.breathRender(x, Self.breath(res)), off = Self.breathRender(x, Self.breath(res), bypass: true)
            #expect(on == off, "RES \(res)")
        }
        // A RES triangle 12...15 per block: the same.
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 64) / 32
            return Self.breath(12 + 3 * (ph <= 1 ? ph : 2 - ph))
        }
        let on = Self.breathRender(x, Self.breath(12), schedule: sched)
        let off = Self.breathRender(x, Self.breath(12), bypass: true, schedule: sched)
        #expect(on == off)
    }

    @Test("a RES triangle 14...20 per block on the kick loop does not click (curvature within 3x the steady RES 20)")
    func ladderBreathFadeSmooth() {
        // Review Focus 1, mirroring ScreamFilterTests.diodeTopFadeSmooth.
        let x = ScreamFilterTests.loop(hat: false, beats: 12, tail: 0)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 400) / 200  // 32-frame blocks: a 0.58 s triangle
            return Self.breath(14 + 6 * (ph <= 1 ? ph : 2 - ph))
        }
        let swept = maxCurvatureSpikeRatio(Array(Self.breathRender(x, Self.breath(14), schedule: sched)
            .dropFirst(T.sr / 4)))
        let r20 = maxCurvatureSpikeRatio(Array(Self.breathRender(x, Self.breath(20)).dropFirst(T.sr / 4)))
        #expect(swept <= 3 * r20, "swept \(swept) vs steady RES 20 \(r20)")   // 1.28 vs 1.25 (bypassed swept 1.49)
    }

    @Test("SVF 24 and DIODE -> LADDER at RES 20 mid-loop: peak within 1 dB of the steady ladder, no dropout under -3 dB of the steady ring",
          arguments: [Int32(0), 2])
    func ladderBreathHandover(from: Int32) {
        // Review Focus 2, mirroring ScreamFilterTests.diodeTopHandover: SVF
        // 24 (0) or DIODE 24 (2) LP, FREQ 150, RES 20, into LADDER on the
        // kick-only loop, switched on the block of kick 9. The ladder's
        // breathing detector starts cold (the ladder was not playing).
        // Measured: peak 0.8518 / 0.8522 vs the steady ladder's 0.8514; the
        // ring 150 ms after the switch -8.30 / -8.30 dBFS vs -8.30.
        let a = from == 0 ? T.params(type: Self.lp, cutoff: 150, res: 20, slope: Self.s24)
            : ScreamFilterTests.scr(ScreamFilterTests.diode, slope: Self.s24, cutoff: 150, res: 20)
        let b = Self.breath(20)
        let x = ScreamFilterTests.loop(hat: false, beats: 12, tail: 0)
        let at = 8 * ScreamFilterTests.beat / 32
        let start = at * 32
        let y = Self.breathRender(x, a, schedule: { k in k < at ? a : b })
        let sl = Self.breathRender(x, b)
        #expect(y.allSatisfy { $0.isFinite })
        func peak(_ v: ArraySlice<Float>) -> Float { v.map { abs($0) }.max() ?? 0 }
        let bound = peak(sl[start...]) * pow(10, 1.0 / 20)
        let after = peak(y[start...])
        #expect(after <= bound, "from \(from): peak \(after) vs steady ladder bound \(bound)")
        let ring = rmsDb(Array(y[(start + 150 * T.sr / 1000 - 441)..<(start + 150 * T.sr / 1000)]))
        let ringL = rmsDb(Array(sl[(start + 150 * T.sr / 1000 - 441)..<(start + 150 * T.sr / 1000)]))
        #expect(ring - ringL > -3, "from \(from): ring 150 ms after the switch \(ring) dBFS vs steady ladder \(ringL)")
    }

    @Test("ring x body intermodulation at the kick's pitch stays at the shipped ladder's level: +52 Hz sideband at most -22 dB re the ring (RES 20)")
    func ladderRingSideband() {
        let y = Self.breathRender(ScreamFilterTests.loop(hat: false), Self.breath(20))
        let b = ScreamFilterTests.beat, w = y[(8 * b + T.sr / 10)..<(8 * b + 2 * T.sr / 5)]   // 100...400 ms after kick 9
        let f0 = stride(from: 140.0, through: 160.0, by: 0.25).max { Self.dftAmp(w, $0) < Self.dftAmp(w, $1) } ?? 150
        let sb = 20 * log10(Self.dftAmp(w, f0 + 52) / Self.dftAmp(w, f0))
        #expect(sb <= -22, "+52 Hz sideband \(sb) dB re ring at \(f0) Hz")                         // research s_all: -24.4
        // Measured -25.7 at 150.5 Hz (-29.3 before the breathing; research: breathing alone +3.6 dB).
    }

    /// Hann DFT energy of beats 8-9 of `y` over 2000...5000 Hz on a 1 Hz
    /// grid, dB (10 log10 of the summed squared amplitudes).
    static func band2to5kDb(_ y: [Float]) -> Double {
        let b = ScreamFilterTests.beat, w = y[(8 * b)..<(10 * b)]
        var e = 0.0
        for f in stride(from: 2000.0, through: 5000.0, by: 1) {
            let a = dftAmp(w, f)
            e += a * a
        }
        return 10 * log10(max(e, 1e-40))
    }

    /// The plan's absolute bar (under -150 dBFS, research -159) does not
    /// carry over to this measurement: on it the SVF 24 reads -126.3 dBFS
    /// (research -158) and the breathing-bypassed ladder -125.3, so the
    /// floor here is the loop's own, not the breathing's. The bar is
    /// relative instead (reported to the controller, Task 3): the breathing
    /// adds no products, at most 0.5 dB over the bypassed ladder and 1 dB
    /// over the SVF 24. Measured -126.4 (bypassed -125.3, SVF 24 -126.3); a
    /// 1 ms attack with no smoother (the first prototype's) reads -91.2.
    /// By-ear tuning 2026-10-25 (make-up reference 1.47): -124.23
    /// (bypassed -126.86, SVF 24 -126.34), +2.64 / +2.11 dB. The cause is
    /// the oscillation make-up, which follows k_eff (`ladderMakeup`): a
    /// time-varying gain around a filter with memory (input / m(t), output
    /// x m(t)) amplitude-modulates the ring and the kick by the breathing,
    /// and the bypassed render has a constant m. It is the same in every
    /// window of the loop (beats 4-14 within 0.01 dB), so it is a product,
    /// not noise; it sits 1.5-2.5 kHz and is 110 dB under the ring. On the
    /// steady k the make-up reads -127.13 (-0.26 re bypassed) but the duck
    /// in the hit goes (LP 24 at 20 / 40 / 60 ms: -0.89 / -0.95 / -0.97 dB
    /// re bypassed -> +0.05 / -0.04 / -0.04), part of the breathing the
    /// user has heard, so the make-up keeps k_eff. Its excess moves with
    /// the reference (on - bypassed -0.46 / +0.26 / +0.75 / +1.53 / +2.64 dB
    /// at 1.75 / 1.70 / 1.65 / 1.60 / 1.47: the make-up's modulation and
    /// the loop's own partly cancel at 1.75; measured, not derived). Bars
    /// re-anchored: at most 3.5 dB over the bypassed render, 3 over SVF 24,
    /// still 33 dB under the prototype's.
    @Test("the breathing leaves no broadband products: loop 2-5 kHz energy at RES 20 no higher than without it or the SVF 24's")
    func ladderBreathClean() {
        let x = ScreamFilterTests.loop(hat: false)
        let on = Self.band2to5kDb(Self.breathRender(x, Self.breath(20)))
        let off = Self.band2to5kDb(Self.breathRender(x, Self.breath(20), bypass: true))
        let svf = Self.band2to5kDb(Self.primed(x, T.params(type: Self.lp, cutoff: 150, res: 20, slope: Self.s24)))
        #expect(on <= off + 3.5 && on <= svf + 3, "2-5 kHz energy \(on) dB, bypassed \(off), SVF 24 \(svf)")
    }
}
