import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ filter bank (spec 2026-10-17-track-filter-design, stage 1 SVF).
@Suite("Filter bank")
struct FilterBankTests {
    typealias T = FilterTest
    static let lp = Int32(GDSP_FILTER_LP), hp = Int32(GDSP_FILTER_HP)
    static let bp = Int32(GDSP_FILTER_BP), notch = Int32(GDSP_FILTER_NOTCH)

    // MARK: - Halfband

    @Test("the 2x halfband round trip is flat to 16 kHz")
    func halfbandPassband() {
        for f in [100, 1000, 10000, 16000] {
            let x = renderSine(freq: Float(f), amp: 0.5, seconds: 1)
            var up = [Float](repeating: 0, count: x.count * 2)
            var down = [Float](repeating: 0, count: x.count)
            gdsp_debug_halfband_up(x, &up, Int32(x.count))
            gdsp_debug_halfband_down(up, &down, Int32(x.count))
            let db = 20 * log10(T.toneAmp(down, freq: f) / 0.5)
            #expect(abs(db) < 0.1, "\(f) Hz: \(db) dB")
        }
    }

    @Test("the decimator rejects 2x-rate content that would alias")
    func halfbandStopband() {
        let n = 44100
        for f in [28000.0, 33000.0, 40000.0] {
            var x2 = [Float](repeating: 0, count: 2 * n)
            for i in 0..<(2 * n) { x2[i] = 0.5 * Float(sin(2 * Double.pi * f * Double(i) / 88200)) }
            var down = [Float](repeating: 0, count: n)
            gdsp_debug_halfband_down(x2, &down, Int32(n))
            // A tone above 22.05 kHz at the 2x rate folds to 44.1 kHz - f
            // after decimation (16.1, 11.1 and 4.1 kHz: even, exact bins).
            let aliasHz = Int((44100 - f).rounded())
            let db = 20 * log10(max(T.toneAmp(down, freq: aliasHz), 1e-9) / 0.5)
            #expect(db < -60, "\(f) Hz at 2x: alias \(db) dB")
        }
    }

    // MARK: - Linear response

    @Test("small-signal response equals the RBJ biquad at 2x the rate", arguments: [
        (Int32(GDSP_FILTER_LP), 0.707, Float(0.1)), (Int32(GDSP_FILTER_LP), 2.0, Float(0.1)),
        (Int32(GDSP_FILTER_LP), 10.0, Float(0.001)),
        (Int32(GDSP_FILTER_HP), 0.707, Float(0.1)), (Int32(GDSP_FILTER_HP), 2.0, Float(0.1)),
        (Int32(GDSP_FILTER_HP), 10.0, Float(0.001)),
        (Int32(GDSP_FILTER_BP), 0.707, Float(0.1)), (Int32(GDSP_FILTER_BP), 2.0, Float(0.1)),
        (Int32(GDSP_FILTER_BP), 10.0, Float(0.001)),
    ])
    func smallSignal(type: Int32, q: Double, amp: Float) {
        let fc = 1000.0
        for f in [100, 1000, 2000, 8000] {
            let x = renderSine(freq: Float(f), amp: amp, seconds: 1)
            let y = T.render(x, params: T.params(type: type, cutoff: Float(fc), res: Float(q)))
            let got = Double(20 * log10(T.toneAmp(y, freq: f) / amp))
            let want = T.rbjDb(type: Int(type), fc: fc, q: q, f: Double(f), rate: 88200)
            guard want > -40 else { continue }
            #expect(abs(got - want) < 0.1, "type \(type) Q \(q) at \(f) Hz: \(got) vs \(want)")
        }
    }

    @Test("NOTCH removes the cutoff frequency")
    func notchDepth() {
        let x = renderSine(freq: 1000, amp: 0.1, seconds: 1)
        let y = T.render(x, params: T.params(type: Self.notch, cutoff: 1000, res: 2))
        #expect(20 * log10(T.toneAmp(y, freq: 1000) / 0.1) < -40)
    }

    // MARK: - Resonance

    @Test("RES 20 self-oscillates in tune at a stable level", arguments: [110.0, 440.0, 1760.0, 7040.0])
    func selfOscillation(freq: Double) {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let y = T.render(silence, params: T.params(type: Self.lp, cutoff: Float(freq), res: 20))
        let tail = Array(y.suffix(T.sr))
        let f0 = PitchMeasure.fundamental(tail, sampleRate: T.sr, from: 0, count: tail.count,
                                          minHz: freq / 2, maxHz: min(freq * 2, 20000))
        let tol = freq <= 2000 ? 5.0 : 15.0
        #expect(abs(T.cents(f0, freq)) <= tol, "\(freq) Hz: measured \(f0)")
        let last = rmsDb(Array(y.suffix(T.sr / 2)))
        let before = rmsDb(Array(y.suffix(T.sr).prefix(T.sr / 2)))
        #expect(abs(last - before) < 1, "\(freq) Hz level drifts: \(before) -> \(last)")
        #expect(last > -12 && last < -3, "\(freq) Hz level \(last) dBFS")
    }

    /// Synthetic full-scale kick: a 150 -> 50 Hz sweep, 0.3 s, in 1 s.
    static func syntheticKick() -> [Float] {
        var kick = [Float](repeating: 0, count: T.sr)
        var phase = 0.0
        for i in 0..<Int(0.3 * Double(T.sr)) {
            let t = Double(i) / Double(T.sr)
            phase += 2 * Double.pi * (50 + 100 * exp(-t * 20)) / Double(T.sr)
            kick[i] = Float(sin(phase) * exp(-t * 8))
        }
        return kick
    }

    @Test("full-scale kick through RES 20 stays bounded")
    func resonanceBound() {
        let y = T.render(Self.syntheticKick(), params: T.params(type: Self.lp, cutoff: 100, res: 20))
        #expect(y.allSatisfy { $0.isFinite })
        #expect((y.map { abs($0) }.max() ?? 0) < 2.0)
    }

    @Test("RES 20 keeps its level at DRIVE 1")
    func selfOscillationDriven() {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let driven = T.render(silence, params: T.params(type: Self.lp, cutoff: 440, res: 20, drive: 1))
        let clean = T.render(silence, params: T.params(type: Self.lp, cutoff: 440, res: 20))
        let last = rmsDb(Array(driven.suffix(T.sr / 2)))
        let ref = rmsDb(Array(clean.suffix(T.sr / 2)))
        #expect(last > -12 && last < -3, "driven level \(last) dBFS")
        #expect(abs(last - ref) < 1, "driven \(last) vs clean \(ref) dBFS")
    }

    @Test("full-scale kick through RES 20 at DRIVE 1 stays bounded")
    func resonanceBoundDriven() {
        let y = T.render(Self.syntheticKick(), params: T.params(type: Self.lp, cutoff: 100, res: 20, drive: 1))
        #expect(y.allSatisfy { $0.isFinite })
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak < 2.1, "peak \(peak)")
    }

    @Test("a 20 Hz cutoff at RES 10 decays to the dither floor")
    func lowCutoffDecays() {
        var x = [Float](repeating: 0, count: 3 * T.sr)
        var g = SplitMix(seed: 3)
        for i in 0..<T.sr / 2 { x[i] = Float(g.next() % 2001) / 2000 - 0.5 }
        let y = T.render(x, params: T.params(type: Self.lp, cutoff: 20, res: 10))
        #expect(y.allSatisfy { $0.isFinite })
        #expect(rmsDb(Array(y.suffix(T.sr / 4))) < -90)
    }

    // MARK: - Drive

    /// Uniform test noise in -0.5...0.5 from SplitMix.
    static func seededNoise(seed: UInt64, count: Int) -> [Float] {
        var g = SplitMix(seed: seed)
        return (0..<count).map { _ in Float(g.next() % 2001) / 2000 - 0.5 }
    }

    @Test("DRIVE 0 renders are pinned (DRIVE 0 stays bit-identical)")
    func driveZeroPinned() {
        let x = Self.seededNoise(seed: 42, count: T.sr)
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(type: Self.bp, cutoff: Float(300 + b * 60), res: 12, drive: 0)
        }
        let noise = fingerprint(T.render(x, params: T.params(), schedule: sched))
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let osc = fingerprint(T.render(silence, params: T.params(type: Self.lp, cutoff: 440, res: 20)))
        let kick = fingerprint(T.render(Self.syntheticKick(), params: T.params(type: Self.lp, cutoff: 100, res: 20)))
        #expect(noise == Self.driveZeroNoisePin, "noise fingerprint \(noise)")
        #expect(osc == Self.driveZeroOscPin, "self-oscillation fingerprint \(osc)")
        #expect(kick == Self.driveZeroKickPin, "kick fingerprint \(kick)")
    }
    /// Recorded on the pre-redesign drive stage (2026-10-18). Re-pinned once,
    /// for the portable tanh of the drive stage and the SVF pivot (portable
    /// libm follow-up Task 10: libm's tanh cannot be kept; was
    /// 12560040523278041364, 2747931704028495727, 15428883427178877890).
    /// Never re-pin otherwise: a mismatch means DRIVE 0 moved.
    static let driveZeroNoisePin: UInt64 = 1114584481733995753
    static let driveZeroOscPin: UInt64 = 3458056101076228556
    static let driveZeroKickPin: UInt64 = 5077579309788417501

    /// THD (H2...H7 over H1) of a 100 Hz tone in the last half second.
    static func thd100(_ y: [Float]) -> (thd: Float, h2: Float) {
        let h1 = T.toneAmp(y, freq: 100)
        let hs = (2...7).map { T.toneAmp(y, freq: 100 * $0) }
        return ((hs.map { $0 * $0 }.reduce(0, +)).squareRoot() / h1, hs[0] / h1)
    }

    @Test("DRIVE keeps full-scale peaks and adds asymmetry")
    func driveLevel() {
        let x = renderSine(freq: 100, amp: 1.0, seconds: 1)
        var lastThd: Float = -1
        // The RMS reference is the DRIVE-0 render, independent of loop order.
        let ref = rmsDb(Array(T.render(x, params: T.params(cutoff: 19000, drive: 0)).suffix(T.sr / 2)))
        for d in [Float(0), 0.25, 0.5, 0.75, 1] {
            let full = T.render(x, params: T.params(cutoff: 19000, drive: d))
            let y = Array(full.suffix(T.sr / 2))
            // Peak over the whole render: the trim holds the hit's peak.
            let peakDb = 20 * log10(full.map { abs($0) }.max() ?? 0)
            #expect(peakDb > -1 && peakDb < 1, "drive \(d) peak \(peakDb) dB")
            // A sustained tone settles about 1.2 dB lower once the DC
            // blocker removes the asymmetry's DC.
            let settledDb = 20 * log10(y.map { abs($0) }.max() ?? 0)
            #expect(settledDb > -1.5 && settledDb < 1, "drive \(d) settled peak \(settledDb) dB")
            let rel = rmsDb(y) - ref
            #expect(rel > -2 && rel < 1, "drive \(d) rms \(rel) dB")
            let (thd, h2) = Self.thd100(y)
            #expect(thd > lastThd, "drive \(d) THD \(thd) after \(lastThd)")
            lastThd = thd
            if d == 0.5 { #expect(h2 > 0.02, "drive 0.5 H2/H1 \(h2)") }
        }
    }

    @Test("quiet material rises at most 13 dB at DRIVE 1")
    func driveSmallSignal() {
        let x = renderSine(freq: 100, amp: 0.0316, seconds: 1)
        let a0 = T.toneAmp(T.render(x, params: T.params(cutoff: 19000, drive: 0)), freq: 100)
        let a1 = T.toneAmp(T.render(x, params: T.params(cutoff: 19000, drive: 1)), freq: 100)
        let rise = 20 * log10(a1 / a0)
        #expect(rise <= 13 && rise > 6, "small-signal rise \(rise) dB")
    }

    @Test("the asymmetry leaves no DC")
    func driveDC() {
        let x = renderSine(freq: 100, amp: 1.0, seconds: 1)
        let tail = Array(T.render(x, params: T.params(cutoff: 19000, drive: 1)).suffix(T.sr / 2))
        let mean = tail.reduce(0, +) / Float(tail.count)
        #expect(abs(mean) < 0.005, "sine DC \(mean)")

        let kick = StreamedFidelity.streamed(PitchSweepDrum(), PitchSweepDrum().defaultParams)
        func head(_ d: Float) -> Float {
            let y = T.render(kick, params: T.params(cutoff: 19000, drive: d)).prefix(2205)
            return y.reduce(0, +) / Float(y.count)
        }
        let m0 = head(0), m1 = head(1)
        #expect(abs(m1 - m0) < 0.03, "kick head mean \(m0) -> \(m1)")
    }

    @Test("DRIVE 1 on a 12 kHz tone keeps aliasing below -45 dB (ADAA)")
    func aliasFloor() {
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        let y = T.render(x, params: T.params(type: Self.lp, cutoff: 19000, res: 10, drive: 1))
        let worst = worstNonHarmonicFoldDb(y, fundamental: 12000, sr: T.sr)
        #expect(worst < -45, "worst fold \(worst) dB")
    }

    @Test("a DRIVE sweep through 0 does not click")
    func driveSweepSmooth() {
        let x = renderSine(freq: 220, amp: 0.5, seconds: 4)
        func p(_ d: Float) -> GDSPFilterParams { T.params(cutoff: 2000, res: 2, drive: d) }
        // 8 blocks at 0, a triangle 0 -> 1 -> 0 over 80 blocks, 8 at 0.
        let glide: (Int) -> GDSPFilterParams = { b in
            let k = b % 96
            guard k >= 8 && k < 88 else { return p(0) }
            let t = Float(k - 8) / 40
            return p(t <= 1 ? t : 2 - t)
        }
        // Hard steps: 8 blocks at 0, then straight to 1 for 8 blocks and back.
        let step: (Int) -> GDSPFilterParams = { b in p((b / 8) % 2 == 0 ? 0 : 1) }
        func ratio(_ y: [Float]) -> Float { maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4))) }
        let base = max(ratio(T.render(x, params: p(0))), ratio(T.render(x, params: p(1))))
        let swept = ratio(T.render(x, params: p(0), schedule: glide))
        let stepped = ratio(T.render(x, params: p(0), schedule: step))
        #expect(swept <= 3 * base, "swept \(swept) vs unswept \(base)")
        #expect(stepped <= 3 * base, "stepped \(stepped) vs unswept \(base)")
    }

    @Test("switching ADAA on just above DRIVE 0 does not step the treble")
    func adaaSwitchSmooth() {
        // First-order ADAA is a 2-tap mean at 2x (quarter-sample delay,
        // treble droop), so a hard on / off switch at DRIVE 0 stepped a
        // 12 kHz tone by -7.3 dB re the tone. The blend over the blocker
        // weight w keeps the switch below -40 dB.
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        let switchBlock = 40
        let p0 = T.params(cutoff: 19000, drive: 0)
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(cutoff: 19000, drive: b < switchBlock ? 0 : 0.001)
        }
        let still = T.render(x, params: p0)
        let switched = T.render(x, params: p0, schedule: sched)
        var worst: Float = 0
        for i in (switchBlock * 512)..<x.count { worst = max(worst, abs(switched[i] - still[i])) }
        let db = 20 * log10(max(worst, 1e-12) / 0.25)
        #expect(db < -40, "post-switch max diff \(db) dB re tone")
    }

    @Test("a hard DRIVE step on silence leaves no DC offset")
    func driveStepSilence() {
        // The bias offset must track the ramped bias: a separately ramped
        // offset left 2.9e-2 of DC across the ramping block (now 9.5e-7,
        // the dither floor).
        let silence = [Float](repeating: 0, count: 2 * T.sr)
        let step: (Int) -> GDSPFilterParams = { b in
            T.params(cutoff: 2000, res: 2, drive: (b / 8) % 2 == 0 ? 0 : 1)
        }
        let y = T.render(silence, params: T.params(cutoff: 2000, res: 2), schedule: step)
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak < 1e-4, "silence peak \(peak)")
    }

    @Test("ADAA stays smooth on a slow full-scale tone (double F)")
    func adaaPrecision() {
        // F = ln cosh in float cancels near the |u - u1| threshold and
        // leaves error spikes on slow, saturated input. Measured 1.9 with
        // double F, 16.5 with float F; the bar sits between.
        let x = renderSine(freq: 30, amp: 1.0, seconds: 1)
        let y = T.render(x, params: T.params(cutoff: 19000, drive: 1))
        let s = maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4)))
        #expect(s < 5, "curvature spike ratio \(s)")
    }

    @Test("huge drive input stays finite")
    func adaaLargeInput() {
        let sine = renderSine(freq: 50, amp: 100, seconds: 1)
        var stepIn = [Float](repeating: 0, count: T.sr)
        for i in (T.sr / 2)..<T.sr { stepIn[i] = 100 }
        for x in [sine, stepIn] {
            // Primed: an unprimed channel fades in from the dry signal,
            // whose 100x peak would mask the saturator's.
            let p = T.params(cutoff: 1000, drive: 1)
            let bank = FilterBank(sampleRate: T.sr)
            bank.prime(channel: 0, params: p)
            let y = T.render(x, params: p, bank: bank)
            #expect(y.allSatisfy { $0.isFinite })
            let peak = y.map { abs($0) }.max() ?? 0
            #expect(peak < 10, "peak \(peak)")
        }
    }

    // MARK: - Modulation and switching

    @Test("cutoff steps every block glide instead of clicking")
    func modulationSmooth() {
        let x = renderSine(freq: 220, amp: 0.3, seconds: 2)
        let still = T.render(x, params: T.params(cutoff: 400, res: 4))
        let step: (Int) -> GDSPFilterParams = { b in T.params(cutoff: b % 2 == 0 ? 400 : 4000, res: 4) }
        let shipped = T.render(x, params: T.params(), schedule: step)
        let mutantBank = FilterBank(sampleRate: T.sr)
        gdsp_debug_filter_disable_ramps(mutantBank.handle, 1)
        let mutant = T.render(x, params: T.params(), bank: mutantBank, schedule: step)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(shipped.dropFirst(T.sr / 4)))
        let m = maxCurvatureSpikeRatio(Array(mutant.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "shipped \(s) vs unmodulated \(base)")
        #expect(s <= m, "ramps must not be worse than steps: \(s) vs \(m)")
    }

    @Test("TYPE and on / off switches on a ringing filter do not click")
    func switchesSmooth() {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        let still = T.render(x, params: T.params(type: Self.lp, cutoff: 800, res: 8))
        let types = [Self.lp, Self.bp, Self.hp, Self.notch]
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(on: (b / 7) % 3 != 2, type: types[(b / 3) % 4], cutoff: 800, res: 8)
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        let base = maxCurvatureSpikeRatio(Array(still.dropFirst(T.sr / 4)))
        let s = maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4)))
        #expect(s <= 3 * base, "switched \(s) vs still \(base)")
    }

    @Test("turning a self-oscillating filter off and on starts clean")
    func offOnStartsClean() {
        let bank = FilterBank(sampleRate: T.sr)
        let silence = [Float](repeating: 0, count: 3 * T.sr)
        _ = T.render(silence, params: T.params(cutoff: 440, res: 20), bank: bank)
        _ = T.render([Float](repeating: 0, count: 2048), params: T.params(on: false, cutoff: 440, res: 20), bank: bank)
        let back = T.render([Float](repeating: 0, count: 512), params: T.params(cutoff: 440, res: 20), bank: bank)
        #expect(rmsDb(back) < -90, "old oscillation leaked back: \(rmsDb(back)) dB")
    }

    @Test("off is bit-transparent")
    func offIsTransparent() {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 0.5)
        let y = T.render(x, params: T.params(on: false, cutoff: 200, res: 15, drive: 1))
        #expect(y == x)
    }

    // MARK: - Robustness

    @Test("one long call and odd block sizes equal 512-frame blocks bit for bit")
    func chunkInvariance() {
        var x = [Float](repeating: 0, count: T.sr)
        var g = SplitMix(seed: 7)
        for i in x.indices { x[i] = Float(g.next() % 2001) / 2000 - 0.5 }
        let p = T.params(type: Self.bp, cutoff: 1500, res: 12, drive: 0.6)
        let blocks = T.render(x, params: p)
        let whole = T.render(x, params: p, block: x.count)
        #expect(blocks == whole)
        // Block sizes that cut the ADAA drive chunk (32 frames) anywhere.
        for size in [1, 31, 33, 100] {
            let y = T.render(x, params: p, block: size)
            #expect(y.map(\.bitPattern) == blocks.map(\.bitPattern), "block \(size)")
        }
    }

    @Test("hostile params keep the output finite and bounded")
    func hostileParams() {
        let x = renderSine(freq: 200, amp: 0.8, seconds: 10)
        let sched: (Int) -> GDSPFilterParams = { b in T.hostileParams(block: b, slope: 0, bass: 1) }
        let y = T.render(x, params: T.params(), schedule: sched)
        #expect(y.allSatisfy { $0.isFinite })
        #expect((y.map { abs($0) }.max() ?? 0) < 10)
    }

    @Test("a NaN input sample falls back to dry and the next block is finite")
    func nanFallsBackToDry() {
        var x = renderSine(freq: 300, amp: 0.3, seconds: 0.1)
        let bad = 100
        x[bad] = .nan
        let y = T.render(x, params: T.params(cutoff: 800, res: 4, drive: 0.3))
        for i in 0..<1024 where i != bad { #expect(y[i].isFinite, "sample \(i)") }
        #expect(y[bad].isNaN)
        #expect(y[1024...].allSatisfy { $0.isFinite })
    }

    @Test("the render path never allocates")
    func zeroAllocation() {
        let bank = FilterBank(sampleRate: T.sr)
        var l = [Float](repeating: 0.1, count: 512), r = l
        gdsp_alloc_counter_begin()
        for b in 0..<2000 {
            let p = T.cyclingParams(block: b)
            bank.process(channel: b % FilterBank.channelCount, left: &l, right: &r, count: 512, params: p)
        }
        #expect(gdsp_alloc_counter_end() == 0)
    }

    @Test("a fixed render is pinned (catches accidental DSP changes)")
    func bitIdentity() {
        let x = Self.seededNoise(seed: 42, count: T.sr)
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(type: Self.bp, cutoff: Float(300 + b * 60), res: 12, drive: 0.5)
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        FilterReference.check("svfBitIdentity", FilterReference.summary(y), FilterReference.svfBitIdentity)
    }
    // Tolerance reference `FilterReference.svfBitIdentity` (C3); update only
    // for an intended DSP change, and say so in the commit.

    /// The reference catches a one-sample click of +-0.05 wherever it lands
    /// (drift review): at the start, middle and end of a summary window and
    /// of a mean block, across both kinds of boundary, at both ends of the
    /// render, and every 97 samples. (Every sample was checked once: 0 of
    /// 88 200 clicks slipped through.)
    @Test("a one-sample click fails the reference wherever it lands")
    func referenceCatchesClick() {
        let x = Self.seededNoise(seed: 42, count: T.sr)
        let sched: (Int) -> GDSPFilterParams = { b in
            T.params(type: Self.bp, cutoff: Float(300 + b * 60), res: 12, drive: 0.5)
        }
        let y = T.render(x, params: T.params(), schedule: sched)
        #expect(FilterReference.matches(FilterReference.summary(y), FilterReference.svfBitIdentity))
        let n = y.count, w = n / FilterReference.windows, m = FilterReference.meanBlock
        var at = [0, 1, n / 2, n - 2, n - 1]
        for k in [1, 17, 32, 63] { at += [k * w - 1, k * w, k * w + w / 2] }
        for k in [1, 100, 344, 688] { at += [k * m - 1, k * m, k * m + m / 2] }
        at += Array(stride(from: 5, to: n, by: 97))
        for i in at {
            for c: Float in [0.05, -0.05] {
                var z = y
                z[i] += c
                #expect(!FilterReference.matches(FilterReference.summary(z), FilterReference.svfBitIdentity),
                        "a click of \(c) at \(i) passes")
            }
        }
    }

    // MARK: - Filter follow-ups C3: off fade, RES 20 grid

    /// The five engines at 24 dB (SVF also at 12): SVF 12, SVF 24, LADDER 24,
    /// CLIP 24, DIODE 24.
    static let engineNames = ["SVF 12", "SVF 24", "LADDER 24", "CLIP 24", "DIODE 24"]
    static func engine(_ name: String, type: Int32 = Int32(GDSP_FILTER_LP), cutoff: Float, res: Float,
                       drive: Float, on: Bool = true) -> GDSPFilterParams {
        let model: Int32 = name.hasPrefix("LADDER") ? Int32(GDSP_FILTER_MODEL_LADDER)
            : (name.hasPrefix("CLIP") || name.hasPrefix("DIODE")) ? Int32(GDSP_FILTER_MODEL_SCREAM)
            : Int32(GDSP_FILTER_MODEL_SVF)
        let slope: Int32 = name.hasSuffix("24") ? Int32(GDSP_FILTER_SLOPE_24) : Int32(GDSP_FILTER_SLOPE_12)
        let voice: Int32 = name.hasPrefix("DIODE") ? Int32(GDSP_FILTER_VOICE_DIODE) : Int32(GDSP_FILTER_VOICE_CLIP)
        return T.params(on: on, type: type, cutoff: cutoff, res: res, drive: drive, model: model, slope: slope,
                        voice: voice)
    }

    /// Plan review 7: on for blocks 0...19, off from block 20; the 192-sample
    /// off fade ends inside block 20, and from sample 20 * 512 + 191 on both
    /// channels are the input bit for bit.
    @Test("off after the fade is transparent: the input bit for bit", arguments: engineNames)
    func offAfterFadeIsTransparent(model: String) {
        let x = Self.seededNoise(seed: 42, count: T.sr)
        let on = Self.engine(model, cutoff: 400, res: 15, drive: 1)
        let off = Self.engine(model, cutoff: 400, res: 15, drive: 1, on: false)
        let y = T.renderStereo(x, params: on, schedule: { b in b < 20 ? on : off })
        // The on-gain reaches 0 on the fade's 192nd frame (index 191), so the
        // output is dry from 20 * 512 + 191 on (measured on every engine;
        // the plan's "about 193" is an upper bound).
        let start = 20 * 512 + 191
        #expect(Array(y.left[start...]) == Array(x[start...]), "\(model) left")
        #expect(Array(y.right[start...]) == Array(x[start...]), "\(model) right")
        #expect(y.left[20 * 512 - 1] != x[20 * 512 - 1], "\(model) filters before the off switch")
    }

    /// RES 20 bound over FREQ: a full-scale kick through every engine at RES
    /// 20, LP, finite and peak under 2.0 (the kick bar) at DRIVE 0 and under
    /// 2.1 at DRIVE 1.
    static let gridCutoffs: [Float] = [20, 60, 100, 440, 1000, 5000, 12000, 19845]

    @Test("RES 20 stays bounded on a kick at every FREQ", arguments: engineNames, gridCutoffs)
    func resonanceBoundGrid(model: String, cutoff: Float) {
        let y = T.render(Self.syntheticKick(), params: Self.engine(model, cutoff: cutoff, res: 20, drive: 0))
        #expect(y.allSatisfy { $0.isFinite }, "\(model) \(cutoff) Hz finite")
        let peak = y.map { abs($0) }.max() ?? 0
        // An upper bound alone holds for silence.
        #expect(peak > 0.01, "\(model) \(cutoff) Hz is audible")
        #expect(peak < 2.0, "\(model) \(cutoff) Hz peak \(peak)")
    }

    @Test("RES 20 at DRIVE 1 stays bounded on a kick at every FREQ", arguments: engineNames, gridCutoffs)
    func resonanceBoundGridDriven(model: String, cutoff: Float) {
        let y = T.render(Self.syntheticKick(), params: Self.engine(model, cutoff: cutoff, res: 20, drive: 1))
        #expect(y.allSatisfy { $0.isFinite }, "\(model) \(cutoff) Hz finite")
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "\(model) \(cutoff) Hz is audible")
        // SVF 12 at 440 Hz peaked 2.114 before its RES 19-20 DRIVE trim
        // (fix batch 0.9.2 (7), `svf12Trim`): 2.0898 since.
        #expect(peak < 2.1, "\(model) \(cutoff) Hz peak \(peak)")
    }

    /// The cases the SVF 12 RES trim (fix batch 0.9.2 (7), Task 4) must
    /// not move: SVF 12 below the knee (RES 19) at DRIVE 0 and 1, SVF 12 at
    /// any RES at DRIVE 0 (the trim scales with DRIVE), the knee itself,
    /// and SVF 24 (never trimmed). Name, model, RES, DRIVE.
    static let svfTrimPinCases: [(String, String, Float, Float)] = [
        ("SVF 12 RES 10 D0", "SVF 12", 10, 0), ("SVF 12 RES 10 D1", "SVF 12", 10, 1),
        ("SVF 12 RES 15 D0", "SVF 12", 15, 0), ("SVF 12 RES 15 D1", "SVF 12", 15, 1),
        ("SVF 12 RES 18 D0", "SVF 12", 18, 0), ("SVF 12 RES 18 D1", "SVF 12", 18, 1),
        ("SVF 12 RES 18.5 D0", "SVF 12", 18.5, 0), ("SVF 12 RES 18.5 D1", "SVF 12", 18.5, 1),
        ("SVF 12 RES 19 D0", "SVF 12", 19, 0), ("SVF 12 RES 19 D1", "SVF 12", 19, 1),
        ("SVF 12 RES 19.5 D0", "SVF 12", 19.5, 0), ("SVF 12 RES 20 D0", "SVF 12", 20, 0),
        ("SVF 24 RES 20 D0", "SVF 24", 20, 0), ("SVF 24 RES 20 D1", "SVF 24", 20, 1),
    ]
    /// Recorded on the code before the trim (3e22399 filter). Re-pinned once,
    /// for the portable tanh of the drive stage and the SVF pivot (portable
    /// libm follow-up Task 10; the old values are in that commit). Never
    /// re-pin otherwise.
    static let svfTrimPins: [String: UInt64] = [
        "SVF 12 RES 10 D0": 8633579178863191832, "SVF 12 RES 10 D1": 15382623140034290396,
        "SVF 12 RES 15 D0": 3861103941888297018, "SVF 12 RES 15 D1": 11811031400185202710,
        "SVF 12 RES 18 D0": 2879167995869991822, "SVF 12 RES 18 D1": 5786643745573176641,
        "SVF 12 RES 18.5 D0": 11566966987491066723, "SVF 12 RES 18.5 D1": 489361859494281964,
        "SVF 12 RES 19 D0": 17078538255192300386, "SVF 12 RES 19 D1": 4071812406043278347,
        "SVF 12 RES 19.5 D0": 9829783676370856621, "SVF 12 RES 20 D0": 13394279890918106396,
        "SVF 24 RES 20 D0": 16497272157493343000, "SVF 24 RES 20 D1": 4207298329277161509,
    ]

    @Test("the SVF 12 RES trim is confined to RES above 19 with DRIVE")
    func svfTrimConfinedToTop() {
        for (name, model, res, drive) in Self.svfTrimPinCases {
            let y = T.render(Self.syntheticKick(), params: Self.engine(model, cutoff: 440, res: res, drive: drive))
            let hash = fingerprint(y)
            #expect(Self.peakAbs(y) > 0.01, "\(name) is audible")
            #expect(hash == Self.svfTrimPins[name], "\(name): \(hash)")
        }
    }

    static func peakAbs(_ y: [Float]) -> Float { y.map { abs($0) }.max() ?? 0 }

    @Test("a primed channel starts with no fade-in")
    func primeStartsWithoutFade() {
        let p = T.params(cutoff: 300)
        var impulse = [Float](repeating: 0, count: 4096)
        impulse[0] = 1
        let primed = FilterBank(sampleRate: T.sr)
        primed.prime(channel: 0, params: p)
        let got = T.render(impulse, params: p, bank: primed)
        let warm = FilterBank(sampleRate: T.sr)
        _ = T.render([Float](repeating: 0, count: T.sr), params: p, bank: warm)
        let want = T.render(impulse, params: p, bank: warm)
        for i in 0..<512 { #expect(abs(got[i] - want[i]) < 1e-4, "sample \(i): \(got[i]) vs \(want[i])") }

        let off = FilterBank(sampleRate: T.sr)
        off.prime(channel: 0, params: T.params(on: false, cutoff: 300))
        let x = renderSine(freq: 1000, amp: 0.3, seconds: 0.1)
        #expect(T.render(x, params: T.params(on: false, cutoff: 300), bank: off) == x)
    }
}

/// Deterministic test noise.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
