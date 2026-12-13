import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The PITCH delay contract (spec 2026-11-04, "Done when"): the first
/// echo of a steady sine is within 5 cents of SHIFT and its per-cycle
/// peaks ripple at most 1.5 dB, over the grid below.
@Suite("PitchShift contract")
struct PitchShiftContractTests {

    /// 220 / 440 / 880 Hz x SHIFT +7 / +12 / -12 x GRAIN 30 / 60 / 120 ms.
    static let contractGrid: [(hz: Float, shift: Double, grain: Double)] = {
        var g: [(hz: Float, shift: Double, grain: Double)] = []
        for hz: Float in [220, 440, 880] {
            for shift in [7.0, 12.0, -12.0] {
                for grain in [30.0, 60.0, 120.0] { g.append((hz, shift, grain)) }
            }
        }
        return g
    }()

    // MARK: - Harness self-tests

    @Test("harness: interpolated FFT reads a pure sine within 0.2 cents")
    func harnessPitch() {
        let x = renderSine(freq: 330.3, amp: 0.5, seconds: 1.2)
        #expect(abs(cents(measuredPitchHz(x, range: 4410..<48510, expectedHz: 330), from: 330.3)) < 0.2)
    }

    @Test("harness: per-cycle peaks read a known AM depth within 0.1 dB")
    func harnessRipple() {
        // 440 Hz carrier, 1 + 0.1 sin(2 pi 7 t): peak to trough 20 log10(1.1 / 0.9) = 1.743 dB
        let x = (0..<44100).map { i -> Float in let t = Float(i) / 44100
            return (1 + 0.1 * sin(2 * .pi * 7 * t)) * 0.5 * sin(2 * .pi * 440 * t) }
        #expect(abs(rippleDb(x, range: 0..<44100, periodSamples: 44100 / 440) - 1.743) < 0.1)
    }

    // MARK: - The contract

    @Test("first echo within 5 cents and 1.5 dB ripple", arguments: PitchShiftContractTests.contractGrid)
    func contract(_ c: (hz: Float, shift: Double, grain: Double)) {
        let p = probeFirstEcho({ CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100) }, sineHz: c.hz, shift: c.shift, grainMs: c.grain)
        print(String(format: "NEW %.0f %+.0f %.0f %.3f %.3f", c.hz, c.shift, c.grain, p.cents, p.rippleDb))
        #expect(abs(p.cents) <= 5, "\(c): \(p.cents) cents")
        #expect(p.rippleDb <= 1.5, "\(c): \(p.rippleDb) dB")
    }

    @Test("spot checks at SHIFT +24 and -24", arguments: [24.0, -24.0])
    func extremes(_ shift: Double) {
        let p = probeFirstEcho({ CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100) }, sineHz: 440, shift: shift, grainMs: 60)
        print(String(format: "NEW 440 %+.0f 60 %.3f %.3f", shift, p.cents, p.rippleDb))
        #expect(abs(p.cents) <= 5, "\(shift): \(p.cents) cents")
        #expect(p.rippleDb <= 1.5, "\(shift): \(p.rippleDb) dB")
    }

    // MARK: - Plain delay, decay, edge cases

    static func stats(_ e: CppDelay) -> GDSPPitchShiftStats {
        var s = GDSPPitchShiftStats()
        gdsp_debug_pitchshift_stats(e.pitchShift, &s)
        return s
    }

    static func make(_ params: [String: Double], sr: Int = 44100, search: Bool = true) -> CppDelay {
        let e = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: sr)
        e.updateParams(params)
        if !search { gdsp_debug_pitchshift_disable_search(e.pitchShift, 1) }
        return e
    }

    /// The grain length and longest read delay the engine uses at TIME
    /// `d` samples (its short-TIME rule and plan review 5), read from the
    /// engine through `gdsp_debug_pitchshift_geometry`.
    static func shortTimeGrain(d: Double, shift: Double, grain: Double, sr: Int = 44100)
        -> (ge: Double, dRead: Double) {
        let e = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: sr)
        var ge = 0.0, dRead = 0.0
        gdsp_debug_pitchshift_geometry(e.pitchShift, Float(d), Float(shift), Float(grain), &ge, &dRead)
        return (ge, dRead)
    }

    @Test("SHIFT 0 is a plain delay", arguments: [30.0, 120.0])
    func shiftZeroIsPlainDelay(_ grain: Double) {
        let x = goldenProbeSignal()
        let e = Self.make(["dl_time": 200, "dl_shift": 0, "dl_feedback": 0, "dl_grain": grain,
                           "dl_filter": 20000, "dl_mix": 1])
        let out = driveDelayModulated(e, signal: x, offsets: { _ in [] })
        var worst: Float = 0
        for n in 8820..<x.count { worst = max(worst, abs(out[n] - x[n - 8820])) }
        #expect(worst <= 1e-6, "GRAIN \(grain): worst \(worst)")
        #expect(Self.stats(e).searches == 0)
    }

    static let decayCases: [(shift: Double, grain: Double)] = [-24.0, -12, 0, 7, 12, 24].flatMap { s in
        [30.0, 120.0].map { (s, $0) }
    }

    /// Asserts the spec bound, 135 x TIME + GRAIN after the burst (controller
    /// ruling); the plan's T = 135 dRead + Ge is printed for reference.
    @Test("feedback 0.95 decays below -60 dB within the spec bound", arguments: decayCases)
    func feedbackDecays(_ c: (shift: Double, grain: Double)) {
        let sr = 44100
        let time = 20.0
        let d = time / 1000 * Double(sr)
        let (ge, dRead) = Self.shortTimeGrain(d: d, shift: c.shift, grain: c.grain / 1000 * Double(sr))
        let bound = Int((135 * dRead + ge).rounded(.up))
        let specBound = Int(135 * d + c.grain / 1000 * Double(sr))
        print("DECAY shift \(c.shift) grain \(c.grain): T \(bound) samples, spec 135 TIME + GRAIN \(specBound)")
        // A 20 ms burst, not the plan's 5 ms: at SHIFT -24 the two heads
        // read only half the input (each grain covers r x GRAIN of input,
        // grains start every GRAIN / 2), so a 5 ms burst can fall in a gap
        // and never echo; the gap is at most GRAIN / 4 (about 10 ms).
        let burstEnd = sr * 20 / 1000
        let window = sr / 100
        var x = [Float](repeating: 0, count: burstEnd + max(bound, specBound) + 50 * window)
        for i in 0..<burstEnd { x[i] = 0.5 * sin(2 * .pi * 220 * Float(i) / Float(sr)) }
        // FDBK 0.95: below 1 the loop decays (above 1 it runs away by design).
        let e = Self.make(["dl_time": time, "dl_shift": c.shift, "dl_feedback": 0.95, "dl_grain": c.grain,
                           "dl_filter": 20000, "dl_mix": 1])
        let out = driveDelayModulated(e, signal: x, offsets: { _ in [] })
        #expect(out.allSatisfy { $0.isFinite })
        func rms(_ r: Range<Int>) -> Float {
            (r.reduce(Float(0)) { $0 + out[$1] * out[$1] } / Float(r.count)).squareRoot()
        }
        // Reference: the loudest 10 ms of the first echo. MIX 1, so the
        // output holds only echoes; the first lands within dRead of the
        // burst. (The plan's [TIME, TIME + 10 ms) misses it at negative
        // SHIFT, where the heads start ahead of TIME.)
        var reference: Float = 0
        var s0 = 0
        while s0 <= Int(dRead) {
            reference = max(reference, rms(s0..<(s0 + window)))
            s0 += sr / 1000
        }
        #expect(reference > 1e-3, "no first echo")
        var worst: Float = 0
        var start = burstEnd + specBound
        while start + window <= out.count {
            worst = max(worst, rms(start..<(start + window)))
            start += window
        }
        let db = 20 * log10(max(worst, 1e-30) / reference)
        // Measured: the first 10 ms window after which every window sits
        // 60 dB below the reference (printed against T and the spec bound).
        var settled = out.count
        var w0 = (out.count / window - 1) * window
        while w0 >= 0 && rms(w0..<(w0 + window)) <= reference * 1e-3 { settled = w0; w0 -= window }
        print("DECAY shift \(c.shift) grain \(c.grain): -60 dB after \(settled - burstEnd) samples (T \(bound), spec \(specBound))")
        #expect(db <= -60, "\(c): \(db) dB after the spec bound")
    }

    /// One period on the steady part: the counters are cleared once the
    /// first echo has settled (at the echo's onset the search may align
    /// the onset itself, up to S away, which is checked separately).
    @Test("echoes on tones stay within one period of the nominal start", arguments: [7.0, 12.0, -12.0])
    func noJitterOnTones(_ shift: Double) {
        let e = Self.make(["dl_time": 250, "dl_shift": shift, "dl_feedback": 0, "dl_grain": 60,
                           "dl_filter": 20000, "dl_mix": 1])
        let x = renderSine(freq: 440, amp: 0.5, seconds: 2)
        _ = driveDelayModulated(e, signal: Array(x[0..<22016]), offsets: { _ in [] })
        // The onset: within the search radius S (10 ms) plus the half
        // sample of sub-sample placement.
        let onset = Self.stats(e)
        #expect(onset.searches > 0)
        #expect(onset.maxAbsOffset <= 441 + 0.5, "\(shift) onset: \(onset.maxAbsOffset)")
        gdsp_debug_pitchshift_clear_stats(e.pitchShift)
        _ = driveDelayModulated(e, signal: Array(x[22016...]), offsets: { _ in [] })
        let s = Self.stats(e)
        #expect(s.searches > 0)
        #expect(s.maxAbsOffset <= 44100.0 / 440, "\(shift): \(s.maxAbsOffset)")
    }

    @Test("TIME 1 ms at the SHIFT extremes is finite and safe", arguments: [24.0, -24.0])
    func tinyTimeIsSafe(_ shift: Double) {
        let out = renderFirstEcho({ CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100) }, sineHz: 220, shift: shift,
                                  grainMs: 60, timeMs: 1, amp: 0.25)
        #expect(out.allSatisfy { $0.isFinite })
        let fOut = 220 * Float(pow(2, shift / 12))
        let limit = 1.5 * 2 * Float.pi * 0.25 * fOut / 44100
        let jump = maxSampleJump(Array(out.dropFirst(22050)))
        print("TINY \(shift): jump \(jump) limit \(limit)")
        if shift < 0 {
            // Controller ruling: at TIME 1 ms the heads have 2...86 samples
            // of room, under half the input's 200-sample period, so no
            // splice can match phase (measured jump 0.0109 against 0.0029).
            // Here the bar is finite output and no gain: peak <= the input.
            let peak = out.map { abs($0) }.max() ?? 0
            #expect(peak <= 0.25, "\(shift): peak \(peak)")
        } else {
            #expect(jump < limit, "\(shift): jump \(jump), limit \(limit)")
        }
    }

    @Test("a hit after silence echoes")
    func hitAfterSilence() {
        var x = [Float](repeating: 0, count: 2 * 44100)
        x[44100] = 1
        let e = Self.make(["dl_time": 250, "dl_shift": 12, "dl_feedback": 0, "dl_grain": 60,
                           "dl_filter": 20000, "dl_mix": 1])
        let out = driveDelayModulated(e, signal: x, offsets: { _ in [] })
        #expect(out.allSatisfy { $0.isFinite })
        let energy = ((44100 + 8820)..<(44100 + 17640)).reduce(Float(0)) { $0 + out[$1] * out[$1] }
        #expect(energy > 1e-4, "echo energy \(energy)")
    }

    @Test("one process call equals 512-frame blocks bit for bit")
    func oneCallEqualsBlocks() {
        let g = goldenProbeSignal()
        let n = 3 * 44100
        let x = (0..<n).map { i in g[i % g.count] + 0.2 * sin(2 * .pi * 330 * Float(i) / 44100) }
        let params: [String: Double] = ["dl_time": 200, "dl_shift": 7, "dl_feedback": 0.5, "dl_grain": 60,
                                        "dl_filter": 12000, "dl_mix": 0.5]
        let a = Self.make(params)
        var l = x, r = x.map { -$0 }
        a.process(left: &l, right: &r, frameCount: n, sampleRate: 44100)
        let b = Self.make(params)
        let (bl, br) = driveDelayEngineStereo(b, signalL: x, signalR: x.map { -$0 })
        #expect(l.map(\.bitPattern) == bl.map(\.bitPattern))
        #expect(r.map(\.bitPattern) == br.map(\.bitPattern))
        #expect(Self.stats(a).searches > 0)
    }

    @Test("SHIFT back at 0 after an LFO is a plain delay again within two grains")
    func shiftReturnsToZeroIsPlain() {
        let x = goldenProbeSignal()
        let e = Self.make(["dl_time": 200, "dl_shift": 0, "dl_feedback": 0, "dl_grain": 60,
                           "dl_filter": 20000, "dl_mix": 1])
        let out = driveDelayModulated(e, signal: x, offsets: { b in b < 86 ? [(.dlShift, 0.5)] : [] })
        #expect(Self.stats(e).searches > 0, "the offset shifted the pitch")
        var worst: Float = 0
        for n in (44100 + 2 * 2646)..<x.count { worst = max(worst, abs(out[n] - x[n - 8820])) }
        #expect(worst <= 1e-6, "worst \(worst)")
    }

    @Test("in tune at 48 kHz", arguments: [12.0, -12.0])
    func pitchAt48k(_ shift: Double) {
        let p = probeFirstEcho({ CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 48000) }, sineHz: 440, shift: shift,
                               grainMs: 60, sr: 48000)
        print(String(format: "48K 440 %+.0f 60 %.3f %.3f", shift, p.cents, p.rippleDb))
        #expect(abs(p.cents) <= 5, "\(shift): \(p.cents) cents")
        #expect(p.rippleDb <= 1.5, "\(shift): \(p.rippleDb) dB")
    }

    static let shortTimeCases: [(shift: Double, grain: Double)] = [12.0, 24, -24].flatMap { s in
        [30.0, 120.0].map { (s, $0) }
    }

    @Test("TIME 10 ms stays in tune, click-free and unclamped", arguments: shortTimeCases)
    func shortTimeStaysInTune(_ c: (shift: Double, grain: Double)) {
        var e: CppDelay?
        let out = renderFirstEcho({ let d = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100); e = d; return d },
                                  sineHz: 440, shift: c.shift, grainMs: c.grain, timeMs: 10)
        #expect(out.allSatisfy { $0.isFinite })
        let fOut = 440 * Float(pow(2, c.shift / 12))
        let hz = measuredPitchHz(out, range: 22050..<66150, expectedHz: fOut)
        let ct = cents(hz, from: fOut)
        let limit = 1.5 * 2 * Float.pi * 0.5 * fOut / 44100
        let jump = maxSampleJump(Array(out.dropFirst(22050)))
        print(String(format: "SHORT %+.0f %.0f cents %.3f jump %.4f limit %.4f", c.shift, c.grain, ct, jump, limit))
        #expect(abs(ct) <= 5, "\(c): \(ct) cents")
        #expect(jump < limit, "\(c): jump \(jump), limit \(limit)")
        #expect(Self.stats(e!).clamps == 0, "\(c): \(Self.stats(e!).clamps) clamps")
    }

    /// A fast upward TIME sweep under LFO (the centre slews 0.5 / sample
    /// behind the target) at SHIFT +24: each grain must fit where it is
    /// placed, so no head clamps. Steady TIME 20 ms and the downward sweep
    /// are the controls.
    @Test("a fast TIME sweep at SHIFT +24 never clamps a head", arguments: [
        (20.0, 300.0), (20.0, 20.0), (300.0, 20.0),
    ])
    func timeSweepNeverClamps(_ c: (from: Double, to: Double)) {
        let sr = 44100
        let p = gdsp_pitchshift_create(Int32(sr))!
        defer { gdsp_pitchshift_destroy(p) }
        gdsp_pitchshift_reset(p, Float(c.from * Double(sr) / 1000))
        var prm = GDSPPitchShiftParams()
        prm.modulated = 1; prm.shiftSemis = 24; prm.grainSamples = Float(0.06 * Double(sr))
        prm.feedback = 0; prm.filterHz = 20000; prm.mixStart = 1; prm.mixEnd = 1
        var l = [Float](repeating: 0, count: 512), r = l
        let blocks = Int(0.25 * Double(sr) / 512)
        for b in 0..<blocks {
            let ms = c.from + (c.to - c.from) * Double(b) / Double(blocks)
            prm.delaySamples = Float(ms * Double(sr) / 1000)
            for i in 0..<512 { l[i] = sin(0.05 * Float(b * 512 + i)); r[i] = l[i] }
            gdsp_pitchshift_process(p, &l, &r, 512, &prm)
        }
        var s = GDSPPitchShiftStats()
        gdsp_debug_pitchshift_stats(p, &s)
        #expect(s.splices > 0)
        #expect(s.clamps == 0, "\(c): \(s.clamps) clamps in \(s.splices) splices")
    }

    @Test("without the splice search the ripple limit fails (the ripple test bites)")
    func searchMutantFails() {
        var worst: Float = 0
        for c in Self.contractGrid {
            let p = probeFirstEcho({ Self.make([:], search: false) }, sineHz: c.hz, shift: c.shift, grainMs: c.grain)
            worst = max(worst, p.rippleDb)
        }
        print("NO-SEARCH worst ripple \(worst) dB")
        #expect(worst > 1.5, "worst ripple without the search: \(worst) dB")
    }

    /// The coarse pass slides each candidate's energy from the previous
    /// one. After a loud window, a float seed left an error larger than a
    /// quiet candidate's energy, the clamp at 0 then inflated near-silent
    /// candidates and drum splices landed in the tail. Loud bursts then
    /// near-silence: every slid energy stays >= 0 and within 1e-5 of a
    /// direct sum.
    @Test("coarse energies stay exact after a loud burst", arguments: [7.0, -12.0, 24.0])
    func slidEnergyIsExact(_ shift: Double) {
        let sr = 44100
        var x = [Float](repeating: 0, count: 2 * sr)
        var rng = SplitMix64(seed: 0xB0057)
        for start in stride(from: 0, to: x.count, by: sr / 2) {
            for i in 0..<2205 where start + i < x.count {
                x[start + i] = 0.9 * sin(2 * .pi * 110 * Float(i) / Float(sr))
                    + Float(Double(rng.next() % 2001) / 1000.0 - 1.0) * 0.5
            }
            for i in 2205..<(sr / 2) where start + i < x.count {
                x[start + i] = Float(Double(rng.next() % 2001) / 1000.0 - 1.0) * 1e-4
            }
        }
        let e = Self.make(["dl_time": 120, "dl_shift": shift, "dl_feedback": 0, "dl_grain": 30,
                           "dl_filter": 20000, "dl_mix": 1])
        gdsp_debug_pitchshift_energy_check(e.pitchShift, 1, nil, nil)
        _ = driveDelayModulated(e, signal: x, offsets: { _ in [] })
        var err = 0.0, minE = 0.0
        gdsp_debug_pitchshift_energy_check(e.pitchShift, 0, &err, &minE)
        #expect(Self.stats(e).searches > 0)
        #expect(minE >= 0, "\(shift): smallest slid energy \(minE)")
        #expect(err <= 1e-5, "\(shift): slid energy off by \(err)")
    }

    // MARK: - Search speed-up (fix batch 0.9.2 (7), Task 5)

    /// The drive the search pins use: `goldenProbeSignal()` looped to 10 s,
    /// TIME 200 ms, SHIFT +7, FDBK 0.5, in 512-frame blocks.
    static func searchDrive(grain: Double, scoreCheck: Bool = false)
        -> (l: [Float], r: [Float], e: CppDelay) {
        let g = goldenProbeSignal()
        let x = (0..<(10 * 44100)).map { g[$0 % g.count] }
        let e = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100)
        e.updateParams(["dl_time": 200, "dl_shift": 7, "dl_grain": grain, "dl_feedback": 0.5,
                        "dl_filter": 12000, "dl_mix": 0.5])
        if scoreCheck { gdsp_debug_pitchshift_score_check(e.pitchShift, 1) }
        let (l, r) = driveDelayEngineStereo(e, signalL: x, signalR: x)
        return (l, r, e)
    }

    /// Recorded before the search speed-up (3e22399 PITCH). Never re-pin:
    /// the speed-up must be bit-exact.
    static let searchPins: [Double: (UInt64, UInt64)] = [
        20: (5327536572993111113, 5327536572993111113),
        60: (6060390003977176981, 6060390003977176981),
    ]

    @Test("the PITCH search output is pinned (the speed-up is bit-exact)", arguments: [20.0, 60.0])
    func searchIsBitExact(grain: Double) {
        let (l, r, e) = Self.searchDrive(grain: grain)
        #expect(Self.stats(e).searches > 100)
        let got = (fingerprint(l), fingerprint(r))
        #expect(got == Self.searchPins[grain] ?? (0, 0), "GRAIN \(grain): \(got.0), \(got.1)")
    }

    @Test("blocked search scores equal the one-candidate ones exactly", arguments: [20.0, 60.0])
    func blockedScoresMatchExactly(grain: Double) {
        let (l, r, e) = Self.searchDrive(grain: grain, scoreCheck: true)
        let st = Self.stats(e)
        #expect(st.searches > 100)
        #expect(st.scoreError == 0, "GRAIN \(grain): score error \(st.scoreError)")
        // The check does not change the output.
        #expect((fingerprint(l), fingerprint(r)) == Self.searchPins[grain] ?? (0, 0))
    }
}
