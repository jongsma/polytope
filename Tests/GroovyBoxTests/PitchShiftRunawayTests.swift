import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// PITCH FDBK above 1 (batch feedback 2, Task 1): the loop runs away into a
/// sustained wash, bounded by the knee saturator, finite at every corner;
/// the cap is 1.2 everywhere, and the other delay types keep their own
/// FDBK maximum on the shared `dl_feedback`.
@Suite("PitchShift runaway")
struct PitchShiftRunawayTests {

    static let sr = 44100

    /// 250 ms of white noise at peak 0.25, then silence, `seconds` long.
    static func burst(seconds: Double) -> [Float] {
        var rng = SplitMix64(seed: 7)
        var x = [Float](repeating: 0, count: Int(seconds * Double(sr)))
        for i in 0..<(sr / 4) { x[i] = Float(Double(rng.next() % 2001) / 1000 - 1) * 0.25 }
        return x
    }

    static func make(time: Double, shift: Double, grain: Double, feedback: Double) -> CppDelay {
        let e = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: sr)
        e.updateParams(["dl_time": time, "dl_shift": shift, "dl_grain": grain, "dl_feedback": feedback,
                        "dl_filter": 20000, "dl_mix": 1])
        return e
    }

    static func rmsDb(_ x: [Float], _ r: Range<Int>) -> Double {
        let ms = r.reduce(0.0) { $0 + Double(x[$1]) * Double(x[$1]) } / Double(r.count)
        return 10 * log10(max(ms, 1e-30))
    }

    @Test("FDBK 1.2 sustains a burst from 5 s to 30 s", arguments: [0.0, 7.0])
    func sustainsAtTop(shift: Double) {
        let e = Self.make(time: 250, shift: shift, grain: 60, feedback: 1.2)
        let out = driveDelayModulated(e, signal: Self.burst(seconds: 31), offsets: { _ in [] })
        let db5 = Self.rmsDb(out, 5 * Self.sr..<6 * Self.sr)
        let db30 = Self.rmsDb(out, 29 * Self.sr..<30 * Self.sr)
        let peak = out.map { abs($0) }.max() ?? 0
        print(String(format: "SUSTAIN shift %+.0f: 5 s %.2f dB, 30 s %.2f dB, change %+.2f dB, peak %.4f",
                     shift, db5, db30, db30 - db5, peak))
        #expect(abs(db30 - db5) <= 6, "shift \(shift): \(db5) -> \(db30) dB")
        #expect(db30 > -30, "shift \(shift): \(db30) dB at 30 s")
    }

    static let corners: [(shift: Double, grain: Double, time: Double)] = [-24.0, 0, 24].flatMap { s in
        [20.0, 120].flatMap { g in [10.0, 2000].map { (s, g, $0) } }
    }

    @Test("FDBK 1.2 is finite and wet peak <= 1.0 at every corner", arguments: corners)
    func boundedAtEveryCorner(_ c: (shift: Double, grain: Double, time: Double)) {
        let e = Self.make(time: c.time, shift: c.shift, grain: c.grain, feedback: 1.2)
        let out = driveDelayModulated(e, signal: Self.burst(seconds: 8), offsets: { _ in [] })
        let peak = out.map { abs($0) }.max() ?? 0
        print(String(format: "CORNER shift %+.0f grain %.0f time %.0f: peak %.4f", c.shift, c.grain, c.time, peak))
        #expect(out.allSatisfy { $0.isFinite }, "\(c): non-finite output")
        #expect(peak <= 1.0, "\(c): peak \(peak)")
    }

    @Test("the C++ cap is 1.2: FDBK 5.0 renders as 1.2")
    func capIsOnePointTwo() {
        var lo = 0.0, hi = 0.0, curve = 0.0
        var stepped: Int32 = 0
        #expect(gdsp_fx_knob_typed(Int32(GDSP_MODTARGET_DL_FEEDBACK), Int32(GDSP_DELAY_PITCH), 0,
                                   &lo, &hi, &curve, &stepped) == 1)
        #expect(hi == 1.2)
        #expect(ModTarget.pitchMaxFeedback == hi, "the Swift knob cap is the C++ cap")
        let x = Self.burst(seconds: 3)
        func render(_ fb: Float) -> [Float] {
            let p = gdsp_pitchshift_create(Int32(Self.sr))!
            defer { gdsp_pitchshift_destroy(p) }
            var prm = GDSPPitchShiftParams(delaySamples: 0.25 * Float(Self.sr), modulated: 0, shiftSemis: 7,
                                           grainSamples: 0.06 * Float(Self.sr), feedback: fb, filterHz: 20000,
                                           mixStart: 1, mixEnd: 1)
            var out = [Float](repeating: 0, count: x.count)
            var pos = 0
            while pos < x.count {
                let n = min(512, x.count - pos)
                var l = Array(x[pos..<(pos + n)]), r = l
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in
                        gdsp_pitchshift_process(p, lp.baseAddress, rp.baseAddress, Int32(n), &prm)
                    }
                }
                out.replaceSubrange(pos..<(pos + n), with: l)
                pos += n
            }
            return out
        }
        let a = render(5.0), b = render(1.2)
        #expect(a.map(\.bitPattern) == b.map(\.bitPattern))
        #expect(b.contains { $0 != 0 })
    }

    @Test("FDBK 1.0 has no makeup: the echoes still decay")
    func noMakeupAtOne() {
        var x = [Float](repeating: 0, count: 3 * Self.sr)
        for i in 0..<(Self.sr / 50) { x[i] = 0.2 * sin(2 * .pi * 220 * Float(i) / Float(Self.sr)) }
        let e = Self.make(time: 200, shift: 7, grain: 60, feedback: 1.0)
        let out = driveDelayModulated(e, signal: x, offsets: { _ in [] })
        let window = Self.sr / 100
        // The first echo lands around TIME (200 ms); the loudest 10 ms
        // window in the first 400 ms.
        var reference = -Double.infinity
        var s0 = 0
        while s0 + window <= Self.sr * 4 / 10 {
            reference = max(reference, Self.rmsDb(out, s0..<(s0 + window)))
            s0 += Self.sr / 1000
        }
        let tail = Self.rmsDb(out, 2 * Self.sr..<3 * Self.sr)
        print(String(format: "NOMAKEUP first echo %.2f dB, second [2, 3) %.2f dB", reference, tail))
        #expect(reference > -40, "no first echo: \(reference) dB")
        #expect(tail <= reference - 20, "tail \(tail) dB vs first echo \(reference) dB")
    }

    @Test("Euclidean, Per-Band and BBD clamp the shared FDBK to their own maximum")
    func otherTypesClampSharedFeedback() {
        let cases: [(name: String, make: () -> CppDelay, cap: Double)] = [
            ("Euclidean", { CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: 44100) }, 0.9),
            ("PerBand", { CppDelay(type: Int(GDSP_DELAY_PERBAND), sampleRate: 44100) }, 0.85),
            ("BBD", { CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100) }, 0.9),
        ]
        for c in cases {
            func render(_ fb: Double) -> [Float] {
                let e = c.make()
                e.updateParams(["dl_feedback": fb, "dl_mix": 1])
                return driveDelayModulated(e, signal: goldenProbeSignal(), offsets: { _ in [] })
            }
            let high = render(1.2), capped = render(c.cap)
            #expect(high.map(\.bitPattern) == capped.map(\.bitPattern), "\(c.name)")
            #expect(high.allSatisfy { $0.isFinite }, "\(c.name)")
        }
    }

    /// Renders a 50 Hz sine at 0.2 for 4 s, FDBK per 512-sample block
    /// (`hard`: the hard-blend mutant).
    static func crossingRender(hard: Bool = false, _ feedback: (Int) -> Double) -> [Float] {
        let e = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: sr)
        if hard { gdsp_debug_pitchshift_hard_blends(e.pitchShift, 1) }
        let x = renderSine(freq: 50, amp: 0.2, seconds: 4)
        var out = [Float](repeating: 0, count: x.count)
        var pos = 0, block = 0
        while pos < x.count {
            let n = min(512, x.count - pos)
            e.updateParams(["dl_time": 200, "dl_shift": 0, "dl_grain": 60, "dl_feedback": feedback(block),
                            "dl_filter": 20000, "dl_mix": 1])
            var l = Array(x[pos..<(pos + n)]), r = l
            e.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            out.replaceSubrange(pos..<(pos + n), with: l)
            pos += n; block += 1
        }
        return out
    }

    @Test("FDBK crossing 1 every block steps no harder than FDBK fixed above 1")
    func crossingOneIsSmooth() {
        let alternating = Self.crossingRender { $0 % 2 == 0 ? 0.98 : 1.02 }
        let fixed = Self.crossingRender { _ in 1.02 }
        let below = Self.crossingRender { _ in 0.98 }
        let jA = maxSampleJump(alternating), jF = maxSampleJump(fixed), jB = maxSampleJump(below)
        let cA = maxCurvatureSpikeRatio(alternating), cF = maxCurvatureSpikeRatio(fixed)
        let cB = maxCurvatureSpikeRatio(below)
        print(String(format: "CROSSING jump: alternating %.5f, fixed 1.02 %.5f, fixed 0.98 %.5f; "
                     + "curvature ratio: %.1f, %.1f, %.1f", jA, jF, jB, cA, cF, cB))
        #expect(alternating.allSatisfy { $0.isFinite })
        // No click: the level-independent curvature spike of the alternating
        // render stays within the fixed renders' (measured 2026-11-05 with the
        // soft runaway law: 14.2 against 14.5 at 1.02 and 45.3 at 0.98). The
        // hard-blend mutant (blends switch in one sample, no gain ramp) must
        // go red. The raw jump is not asserted: it also measures level.
        #expect(cA <= max(cF, cB), "curvature \(cA) vs fixed \(cF) / \(cB)")
        let cM = maxCurvatureSpikeRatio(Self.crossingRender(hard: true) { $0 % 2 == 0 ? 0.98 : 1.02 })
        print(String(format: "CROSSING mutant curvature %.1f", cM))
        #expect(cM > 10 * max(cF, cB), "the hard-blend mutant must go red: \(cM)")
    }

    static func lfo(_ lo: Double, _ hi: Double) -> @Sendable (Int) -> Double {
        { b in (lo + hi) / 2 + (hi - lo) / 2 * sin(2 * .pi * 2 * Double(b * 512) / 44100) }
    }

    /// Schedules that enter and leave the plain path (loop gain <= 0.95,
    /// blends 0), each with reference schedules that stay on one side:
    /// an LFO over 0.90...1.00 against the same LFO over 0.90...0.95 (all
    /// plain, so the pre-runaway engine bit for bit: FDBK steps per block
    /// as it always has) and over 0.96...1.00; 0.90 / 1.05 toggles against
    /// FDBK fixed at 0.90 and 1.05.
    static let plainSchedules: [(name: String, fb: @Sendable (Int) -> Double, refs: [@Sendable (Int) -> Double])] = [
        ("LFO 0.90...1.00", lfo(0.90, 1.00), [lfo(0.90, 0.95), lfo(0.96, 1.00)]),
        ("toggle 0.90 / 1.05", { b in b % 2 == 0 ? 0.90 : 1.05 }, [{ _ in 0.90 }, { _ in 1.05 }]),
    ]

    @Test("entering and leaving the plain path is click-free (and the hard-blend mutant is not)")
    func plainPathTransitionsAreSmooth() {
        // Measured 2026-11-05: LFO 68.2 (refs 70.4 / 45.4, mutant 2626);
        // toggles 14.2 (refs 14.2 / 17.8, mutant 3599).
        for s in Self.plainSchedules {
            let out = Self.crossingRender(s.fb)
            let mutant = Self.crossingRender(hard: true, s.fb)
            let refs = s.refs.map { r in maxCurvatureSpikeRatio(Self.crossingRender(r)) }
            let c = maxCurvatureSpikeRatio(out), cm = maxCurvatureSpikeRatio(mutant)
            print(String(format: "PLAIN %@: curvature %.1f, mutant %.1f, refs %@", s.name, c, cm,
                         refs.map { String(format: "%.1f", $0) }.joined(separator: " / ")))
            #expect(out.allSatisfy { $0.isFinite }, "\(s.name)")
            #expect(c <= refs.max()!, "\(s.name): \(c) vs refs \(refs)")
            #expect(cm > 10 * refs.max()!, "\(s.name): the mutant must go red (\(cm) vs \(refs))")
        }
    }

    @Test("the steady wash level rises with FDBK above 1", arguments: [0.0, 7.0])
    func washLevelFollowsFeedback(shift: Double) {
        var levels: [Double] = []
        for fb in [1.02, 1.1, 1.2] {
            let e = Self.make(time: 250, shift: shift, grain: 60, feedback: fb)
            let out = driveDelayModulated(e, signal: Self.burst(seconds: 11), offsets: { _ in [] })
            levels.append(Self.rmsDb(out, 9 * Self.sr..<10 * Self.sr))
            #expect(out.allSatisfy { $0.isFinite })
        }
        print(String(format: "WASH shift %+.0f: FDBK 1.02 %.2f dB, 1.1 %.2f dB, 1.2 %.2f dB",
                     shift, levels[0], levels[1], levels[2]))
        #expect(levels[0] < levels[1] && levels[1] < levels[2], "shift \(shift): \(levels)")
    }

    @Test("FDBK, SHIFT, GRAIN and TIME modulated together stay finite and bounded")
    func modulatedRunawayBounded() {
        // Base FDBK 1.1 swept over the whole knob (through 1 and the 0.95
        // saturator threshold), with SHIFT, GRAIN and TIME swept at other rates.
        let e = Self.make(time: 300, shift: 0, grain: 60, feedback: 1.1)
        var x = Self.burst(seconds: 12)
        var rng = SplitMix64(seed: 11)
        for i in (6 * Self.sr)..<(6 * Self.sr + Self.sr / 4) {
            x[i] = Float(Double(rng.next() % 2001) / 1000 - 1) * 0.25
        }
        let offsets: (Int) -> [(ModTarget, Double)] = { block in
            let t = Double(block * 512) / Double(Self.sr)
            return [(.dlFeedback, sin(2 * .pi * 0.7 * t)), (.dlShift, sin(2 * .pi * 0.31 * t + 1)),
                    (.dlGrain, sin(2 * .pi * 1.3 * t + 2)), (.dlTime, sin(2 * .pi * 0.5 * t + 3))]
        }
        let out = driveDelayModulated(e, signal: x, offsets: offsets)
        let peak = out.map { abs($0) }.max() ?? 0
        print(String(format: "MODULATED peak %.4f", peak))
        #expect(out.allSatisfy { $0.isFinite })
        #expect(peak <= 1.0, "peak \(peak)")
        #expect(peak > 0.05, "the render is audible")
    }

    @Test("a saved PITCH FDBK 1.2 loads as 1.2; 1.5 loads as 1.2")
    func loadKeepsPitchFeedback() throws {
        func roundTrip(_ fb: Double) throws -> Double {
            var s = TrackFXUIState()
            s.delayType = 4
            s.dlFeedback = fb
            let data = try JSONEncoder().encode(s)
            return try JSONDecoder().decode(TrackFXUIState.self, from: data).dlFeedback
        }
        #expect(try roundTrip(1.2) == 1.2)
        #expect(try roundTrip(1.5) == 1.2)
    }

    @Test("FDBK readout tint above 1; PITCH knob range 0...1.2")
    func feedbackTint() {
        #expect(DelayKnobs.feedbackRunsAway(1.0) == false)
        #expect(DelayKnobs.feedbackRunsAway(1.01) == true)
        #expect(ModTarget.dlFeedback.knob(delayType: 4) == ModKnob(0...1.2))
        #expect(ModTarget.dlFeedback.knob(delayType: 3) == ModKnob(0...0.85))
    }
}
