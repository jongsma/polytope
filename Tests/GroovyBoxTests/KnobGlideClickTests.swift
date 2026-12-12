import Testing
import Foundation
@testable import GroovyBox

/// Knob length glide (plan 2026-12-11): a hand turn of a delay or reverb
/// length knob, with no LFO, glides the read positions instead of snapping
/// them. Each case steps a knob on a steady 1 kHz sine and compares the
/// largest second difference after the change with the same window of the
/// renders without it (`KnobStepClick`, ruling 1); a glide reads under
/// `KnobStepClick.margin` (8), a snap at least twice that (ruling 2).
///
/// Measured 2026-12-11 (ratio; snap = the pre-glide code, glide = now):
///   Per-Band BASE 80 -> 250.5 / back       snap 70.1 / 30.3  glide 2.47 / 2.58
///   Per-Band SPREAD 120 -> 300.5 / back    snap 27.7 / 20.5  glide 3.22 / 3.81
///   Per-Band BASE reversal / drag          snap 91.3 / 99.4  glide 4.89 / 2.47
///   Per-Band BASE 10 -> 999.5              snap 65.2         glide 2.36
///   Waveguide FREQ 440 -> 330 / back       snap 50.3 / 29.0  glide 1.81 / 3.60
///   Waveguide IMPED 2 -> 3.5 / back @120   snap 57.5 / 30.4  glide 3.80 / 1.98
///   Waveguide preset 1 -> 2 / back @120    snap 58.5 / 25.1  glide 3.72 / 1.94
///   Waveguide FREQ drag 120 -> 80 (5)      snap 100.5        glide 3.72
///   FDN SIZE 1.0 -> 2.2 / back             snap 66.6 / 25.3  glide 2.22 / 6.12
///   FDN SIZE reversal / drag               snap 70.1 / 154.5 glide 6.61 / 4.26
///   Diffusion SIZE 1.0 -> 1.8 / back       snap 34.5 / 20.6  glide 2.58 / 5.09
///   Diffusion SIZE reversal / drag         snap 34.5 / 60.3  glide 4.95 / 2.84
///   Plate SIZE 1.0 -> 1.8 / back           snap 53.0 / 55.9  glide 2.05 / 9.55 (ruling 16)
///   Plate SIZE reversal / drag             snap 53.0 / 84.9  glide 6.39 / 4.35
///   Spring TENSION 0.5 -> 0.95 / back      snap 38.7 / 28.5  glide 1.83 / 3.72
///   Spring TENSION reversal / drag         snap 41.4 / 46.4  glide 4.68 / 3.55
///   FDN PREDELAY 12 -> 60.5 / back @0.3 s  snap 21.8 / 21.8  glide 2.13 / 7.67 (ruling 16)
///   FDN PREDELAY reversal / drag           snap 39.4 / 55.9  glide 7.18 / 3.24 (ruling 16)
///   BBD / Euclidean / Pitch TIME (out of scope, unchanged)   0.64-1.00
@Suite("Knob length glide")
struct KnobGlideClickTests {
    typealias Case = KnobStepClick.Case

    // MARK: - Out of scope (ruling 6): these already do not click

    static func outOfScope(_ which: String, down: Bool) -> Case {
        let (type, lo, hi): (Int, Double, Double) = switch which {
        case "bbd": (2, 200, 350.5)
        case "euclid": (1, 60, 110.5)
        default: (4, 200, 350.5)
        }
        let (from, to) = down ? (hi, lo) : (lo, hi)
        return Case(family: .delay, type: type, params: ["dl_time": from, "dl_mix": 1],
                    steps: [(172, "dl_time", to)])
    }

    @Test("out-of-scope TIME steps do not click today", arguments: ["bbd", "euclid", "pitch"])
    func outOfScopeTimeSteps(which: String) {
        for down in [false, true] {
            let r = KnobStepClick.measure(Self.outOfScope(which, down: down))
            KnobStepClick.log("\(which) time \(down ? "down" : "up")", r)
            #expect(r.peak > 0.01, "\(which): audible")
            #expect(r.ratio < KnobStepClick.margin, "\(which) \(down ? "down" : "up"): ratio \(r.ratio)")
        }
    }

    // MARK: - Delays (Task 2)

    static let perBand: [String: Double] = ["dl_mix": 1]
    static let waveguide: [String: Double] = ["dl_mix": 1]

    /// `count` equal steps from `from` to `to`, one per block from 172.
    static func drag(_ key: String, _ from: Double, _ to: Double, count: Int = 20) -> [KnobStepClick.Step] {
        (1...count).map { k in (171 + k, key, from + (to - from) * Double(k) / Double(count)) }
    }

    static func delayCase(_ name: String) -> Case {
        func pb(_ key: String, _ from: Double, _ steps: [KnobStepClick.Step]) -> Case {
            var p = perBand
            p[key] = from
            return Case(family: .delay, type: 3, params: p, steps: steps)
        }
        func wg(_ key: String, _ from: Double, _ steps: [KnobStepClick.Step],
                freq: Double = 440) -> Case {
            var p = waveguide
            p["dl_freq"] = freq
            p[key] = from
            return Case(family: .delay, type: 5, params: p, steps: steps, amp: 0.1)
        }
        // Waveguide lines are short (28-111 samples at 440 Hz): an IMPED or
        // preset step there moves each by at most 0.15 of a 1 kHz period,
        // which hides a snap (ruling 2). At FREQ 120 the longest line moves
        // 0.45 (IMPED 2 -> 3.5) and 0.55 (preset 1 -> 2) periods. The loop
        // is a resonator, so the snap's size depends on where 1 kHz falls
        // among its modes: FREQ 110 (9th mode at 990 Hz) drives it into its
        // clamps and the no-change baseline has corners; at 150 IMPED up
        // snaps at only 5.4 x. 120 separates both ways (snap 23-58 x).
        switch name {
        case "perband base up": return pb("dl_base", 80, [(172, "dl_base", 250.5)])
        case "perband base down": return pb("dl_base", 250.5, [(172, "dl_base", 80)])
        case "perband spread up": return pb("dl_spread", 120, [(172, "dl_spread", 300.5)])
        case "perband spread down": return pb("dl_spread", 300.5, [(172, "dl_spread", 120)])
        case "perband base drag": return pb("dl_base", 80, drag("dl_base", 80, 250.5))
        case "perband base reversal":
            return pb("dl_base", 80, [(172, "dl_base", 250.5), (176, "dl_base", 80)])
        case "waveguide freq up": return wg("dl_freq", 440, [(172, "dl_freq", 330)])
        case "waveguide freq down": return wg("dl_freq", 330, [(172, "dl_freq", 440)])
        case "waveguide imped up": return wg("dl_impedance", 2, [(172, "dl_impedance", 3.5)], freq: 120)
        case "waveguide imped down": return wg("dl_impedance", 3.5, [(172, "dl_impedance", 2)], freq: 120)
        case "waveguide preset up": return wg("dl_preset", 1, [(172, "dl_preset", 2)], freq: 120)
        case "waveguide preset down": return wg("dl_preset", 2, [(172, "dl_preset", 1)], freq: 120)
        // Five large steps at FREQ 120 (line 0 moves 50-80 samples per
        // step): snapped 100.5 x, glided 3.7 x. (440 -> 550 read 1.4 x
        // snapped too: it could not fail. The 440 -> 330 drag sweeps a loop
        // mode across the input: `waveguideFreqDragMatchesLfoSweep`.)
        case "waveguide freq drag": return wg("dl_freq", 120, drag("dl_freq", 120, 80, count: 5))
        default: fatalError(name)
        }
    }

    /// Single steps and reversals: these snap on the pre-glide code.
    static let delaySnapCases = [
        "perband base up", "perband base down", "perband spread up", "perband spread down",
        "perband base reversal",
        "waveguide freq up", "waveguide freq down", "waveguide imped up", "waveguide imped down",
        "waveguide preset up", "waveguide preset down",
    ]
    static let delayCases = delaySnapCases + ["perband base drag", "waveguide freq drag"]

    @Test("delay length knob steps glide", arguments: delayCases)
    func delayKnobStepGlides(name: String) {
        let r = KnobStepClick.measure(Self.delayCase(name))
        KnobStepClick.log(name, r)
        #expect(r.peak > 0.01, "\(name): audible")
        #expect(r.ratio < KnobStepClick.margin, "\(name): ratio \(r.ratio)")
    }

    /// Ruling 3: BASE from the UI minimum (10 ms) to just under the maximum
    /// (999.5 ms: 10 -> 1000 moves every band 990 whole 1 kHz periods, which
    /// hides a snap, ruling 2), a 43636-sample move of every band, glides at
    /// 0.5 samples per sample for 87272 samples; the window runs to the
    /// glide end plus a block.
    @Test("Per-Band BASE across its whole range glides and settles")
    func perBandLongestGlide() {
        let delta = 43636
        let glide = 2 * delta
        let blocks = 172 + Int((Double(glide + 512) / 512).rounded(.up)) + 2
        var p = Self.perBand
        p["dl_base"] = 10
        let c = Case(family: .delay, type: 3, params: p, steps: [(172, "dl_base", 999.5)],
                     window: glide + 512, blocks: blocks)
        let r = KnobStepClick.measure(c)
        KnobStepClick.log("perband base full range", r)
        #expect(r.peak > 0.01, "audible")
        #expect(r.ratio < KnobStepClick.margin, "ratio \(r.ratio)")

        let sched = KnobStepClick.schedule(c)
        let x = KnobStepClick.sine(c)
        let out = DelayFidelity.renderCpp(type: 3, (0..<blocks).map { i in
            var b = DelayFidelity.Block(frames: 512)
            if let s = sched[i] { b.params = .some(s) }
            return b
        }, input: (x, x))
        #expect(DelayFidelity.finite(out.render))
        let end = 172 + Int((Double(glide) / 512).rounded(.up))
        #expect(out.probes[172].gliding != 0, "glides")
        #expect(out.probes[end].gliding == 0, "settled by the glide end")
        // The integer lengths at BASE 999.5, SPREAD 120, 3 bands (as process
        // computes them).
        let sr: Float = 44100
        let lengths = (0..<3).map { i in
            Float(Int((Float(999.5) + Float(120) * Float(i) / Float(2)) * sr / 1000))
        }
        #expect(lengths[0] - Float(Int(Float(10) * sr / 1000)) == Float(delta))
        let last = out.probes[blocks - 1]
        #expect([last.slew.0, last.slew.1, last.slew.2] == lengths)
        #expect(last.gliding == 0)
    }

    /// Ruling 16 (coordinator, 2026-12-11): a length glide inside a feedback
    /// loop (Waveguide FREQ across a resonance, reverb SIZE down) raises
    /// loop level like the LFO glide; judged against the LFO path by the
    /// spike metric and an onset check, not by the absolute second
    /// difference alone. Measured: glide spike 14.58 / d2 0.1492, LFO
    /// spike 14.58 / d2 0.1492; the snap (pre-glide code) read spike
    /// 21.58 / d2 0.2745, so the 1.1 x bounds below go red on it.
    /// FREQ 440 -> 330 puts the Fifth+Oct preset's 3x line on 1 kHz at about
    /// 333 Hz, and the swept loop rings up (peak 1.0 against 0.25-0.52 steady
    /// at any FREQ on the way): the absolute metric reads 33 x while the
    /// curvature stays shaped like the shipped LFO glide's. Both renders here
    /// make the same movement in the same time: the knob drag (20 steps, one
    /// per block from 172, no LFO) and an LFO offset on FREQ holding the same
    /// per-block values (then held at 330's offset), which the shipped glide
    /// path carries.
    @Test("Waveguide FREQ drag across a resonance curves like the LFO sweep")
    func waveguideFreqDragMatchesLfoSweep() {
        var params = Self.waveguide
        params["dl_freq"] = 440
        let c = Case(family: .delay, type: 5, params: params, steps: Self.drag("dl_freq", 440, 330), amp: 0.1)
        let x = KnobStepClick.sine(c)
        let drag = KnobStepClick.render(c, schedule: KnobStepClick.schedule(c), input: x)

        let knob = ModTarget.dlFreq.knob(delayType: 5)!
        func norm(_ v: Double) -> Double { ParamCurve.normalise(v, range: knob.range, curve: knob.curve) }
        let blocks = (0..<c.blocks).map { i -> DelayFidelity.Block in
            var b = DelayFidelity.Block(frames: KnobStepClick.blockSize)
            if i == 0 { b.params = .some(params) }
            if i >= 172 {
                let k = min(20, i - 171)
                b.mod = [.dlFreq: norm(440 - 110 * Double(k) / 20) - norm(440)]
            }
            return b
        }
        let lfo = DelayFidelity.renderCpp(type: 5, blocks, input: (x, x))
        #expect(lfo.probes[172].gliding != 0, "the LFO path glides")
        let lastHz = ModTarget.dlFreq.modulated(440, by: norm(330) - norm(440), delayType: 5)
        #expect(abs(lastHz - 330) < 1e-6, "the LFO ends on 330 Hz: \(lastHz)")

        let w = KnobStepClick.window(c)
        func spike(_ l: [Float], _ r: [Float]) -> Float {
            max(maxCurvatureSpikeRatio(Array(l[w])), maxCurvatureSpikeRatio(Array(r[w])))
        }
        let dragSpike = spike(drag.l, drag.r)
        let lfoSpike = spike(lfo.render.l, lfo.render.r)
        let dragD2 = KnobStepClick.secondDifference(drag, w)
        let lfoD2 = KnobStepClick.secondDifference((lfo.render.l, lfo.render.r), w)
        print("KNOBCLICK waveguide freq drag 440->330 spike \(dragSpike) lfo spike \(lfoSpike)"
              + " d2 \(dragD2) lfo d2 \(lfoD2)")
        #expect(DelayFidelity.finite(lfo.render))
        #expect(drag.l[w].contains { abs($0) > 0.01 }, "audible")
        #expect(dragSpike <= 1.1 * lfoSpike, "drag spike \(dragSpike) vs LFO \(lfoSpike)")
        #expect(dragD2 <= 1.1 * lfoD2, "drag d2 \(dragD2) vs LFO \(lfoD2)")
    }

    // MARK: - Reverb SIZE (Task 3)

    /// The UI defaults of reverb `type` at MIX 1; Diffusion and Plate with
    /// MOD 0 so their internal LFO does not set the curvature floor.
    static func reverbParams(_ type: Int) -> [String: Double] {
        var p = ReverbFidelity.defaults(type: type)
        p["rv_mix"] = 1
        if type == 3 || type == 5 { p["rv_mod"] = 0 }
        return p
    }

    static func reverbCase(type: Int, key: String, from: Double, _ steps: [KnobStepClick.Step]) -> Case {
        var p = reverbParams(type)
        p[key] = from
        return Case(family: .reverb, type: type, params: p, steps: steps)
    }

    /// SIZE cases per type: (type, small, large).
    static let sizeTypes: [String: (Int, Double, Double)] = [
        "fdn": (1, 1.0, 2.2), "diffusion": (3, 1.0, 1.8), "plate": (5, 1.0, 1.8),
    ]

    static func sizeCase(_ name: String) -> Case {
        let parts = name.split(separator: " ")
        let (type, lo, hi) = sizeTypes[String(parts[0])]!
        switch parts[2] {
        case "up": return reverbCase(type: type, key: "rv_size", from: lo, [(172, "rv_size", hi)])
        case "down": return reverbCase(type: type, key: "rv_size", from: hi, [(172, "rv_size", lo)])
        case "drag": return reverbCase(type: type, key: "rv_size", from: lo, drag("rv_size", lo, hi))
        default: return reverbCase(type: type, key: "rv_size", from: lo, [(172, "rv_size", hi), (176, "rv_size", lo)])
        }
    }

    static let sizeSnapCases = ["fdn", "diffusion", "plate"].flatMap { t in
        ["up", "down", "reversal"].map { "\(t) size \($0)" }
    }
    /// Plate size down is judged against the LFO path alone
    /// (`plateSizeDownMatchesLfoSweep`, ruling 16).
    static let sizeCases = sizeSnapCases.filter { $0 != "plate size down" }
        + ["fdn size drag", "diffusion size drag", "plate size drag"]

    @Test("reverb SIZE steps glide", arguments: sizeCases)
    func reverbSizeStepGlides(name: String) {
        let r = KnobStepClick.measure(Self.sizeCase(name))
        KnobStepClick.log(name, r)
        #expect(r.peak > 0.01, "\(name): audible")
        #expect(r.ratio < KnobStepClick.margin, "\(name): ratio \(r.ratio)")
    }

    // MARK: - Ruling 16: glides inside a feedback loop against the LFO path

    /// The knob render and the same `rv_size` movement driven by an LFO
    /// offset on SIZE (each block's offset puts the effective size where the
    /// knob schedule has it; 0 where it is back at the base), with the
    /// spike ratio and the max second difference of both over the window.
    static func sizeAgainstLfo(_ c: Case, key: String = "rv_size", target: ModTarget = .rvSize) -> (knobSpike: Float, lfoSpike: Float, knobD2: Float, lfoD2: Float,
                                              knob: (l: [Float], r: [Float])) {
        let x = KnobStepClick.sine(c)
        let sched = KnobStepClick.schedule(c)
        let knobOut = KnobStepClick.render(c, schedule: sched, input: x)
        let knob = target.knob(reverbType: c.type)!
        func norm(_ v: Double) -> Double { ParamCurve.normalise(v, range: knob.range, curve: knob.curve) }
        let base = c.params[key]!
        var size = base
        let blocks = (0..<c.blocks).map { i -> ReverbFidelity.Block in
            var b = ReverbFidelity.Block(frames: KnobStepClick.blockSize)
            if i == 0 { b.params = .some(c.params) }
            if i > 0, let p = sched[i] { size = p[key]! }
            if size != base { b.mod = [target: norm(size) - norm(base)] }
            return b
        }
        let lfo = ReverbFidelity.renderCpp(type: c.type, blocks, input: (x, x)).render
        let w = KnobStepClick.window(c)
        func spike(_ o: (l: [Float], r: [Float])) -> Float {
            max(maxCurvatureSpikeRatio(Array(o.l[w])), maxCurvatureSpikeRatio(Array(o.r[w])))
        }
        return (spike(knobOut), spike((lfo.l, lfo.r)), KnobStepClick.secondDifference(knobOut, w),
                KnobStepClick.secondDifference((lfo.l, lfo.r), w), knobOut)
    }

    /// Max second difference over block peak of block `blk` (both channels).
    static func curvaturePerPeak(_ o: (l: [Float], r: [Float]), block blk: Int) -> Float {
        let r = (blk * KnobStepClick.blockSize - 2)..<((blk + 1) * KnobStepClick.blockSize)
        let d = max(maxSecondDifference(Array(o.l[r])), maxSecondDifference(Array(o.r[r])))
        let pk = max(o.l[r].map { abs($0) }.max() ?? 0, o.r[r].map { abs($0) }.max() ?? 0)
        return pk > 0 ? d / pk : 0
    }

    /// Ruling 16: a length glide inside a feedback loop (Waveguide FREQ
    /// across a resonance, reverb SIZE down) raises loop level like the LFO
    /// glide; judged against the LFO path by the spike metric and an onset
    /// check, not by the absolute second difference alone. Plate SIZE
    /// 1.8 -> 1.0 reads 9.55 x on the absolute metric: the shortened tank
    /// re-reads content the glide has pitched up, and the level rises from
    /// 0.35 to about 1.0 over about 0.2 s (measured knob = LFO: d2 0.1191,
    /// spike 7.12; steady renders spike 1.41). The onset carries no click:
    /// the first glide block's curvature per peak is 0.068 against 0.020
    /// before the change. Bounds 1.1 x the LFO path (equality expected); the
    /// snap (pre-glide code) read spike 140.3, d2 0.697, onset 1.025: red on
    /// all three.
    @Test("Plate SIZE down curves like the LFO glide, no click at the onset")
    func plateSizeDownMatchesLfoSweep() {
        let c = Self.sizeCase("plate size down")
        let r = Self.sizeAgainstLfo(c)
        let before = Self.curvaturePerPeak(r.knob, block: 171)
        let onset = Self.curvaturePerPeak(r.knob, block: 172)
        print("KNOBCLICK plate size down spike \(r.knobSpike) lfo \(r.lfoSpike) d2 \(r.knobD2) lfo \(r.lfoD2)"
              + " onset \(onset) before \(before)")
        #expect(r.knob.l[KnobStepClick.window(c)].contains { abs($0) > 0.01 }, "audible")
        #expect(r.knobSpike <= 1.1 * r.lfoSpike, "spike \(r.knobSpike) vs LFO \(r.lfoSpike)")
        #expect(r.knobD2 <= 1.1 * r.lfoD2, "d2 \(r.knobD2) vs LFO \(r.lfoD2)")
        #expect(onset < 4 * before, "onset \(onset) vs before \(before)")
    }

    /// Ruling 16, for the FDN SIZE cases closest to M (down 6.1, reversal
    /// 6.6): they also match the LFO path (bounds 1.1 x; measured equal:
    /// down spike 6.47 / d2 0.0745, reversal 15.85 / 0.0804). The snap
    /// (pre-glide code) read down 24.98 / 0.308, reversal 133.3 / 0.852.
    /// Their M = 8 checks stay.
    @Test("FDN SIZE down and reversal curve like the LFO glide", arguments: ["fdn size down", "fdn size reversal"])
    func fdnSizeMatchesLfoSweep(name: String) {
        let r = Self.sizeAgainstLfo(Self.sizeCase(name))
        print("KNOBCLICK \(name) spike \(r.knobSpike) lfo \(r.lfoSpike) d2 \(r.knobD2) lfo \(r.lfoD2)")
        #expect(r.knobSpike <= 1.1 * r.lfoSpike, "\(name): spike \(r.knobSpike) vs LFO \(r.lfoSpike)")
        #expect(r.knobD2 <= 1.1 * r.lfoD2, "\(name): d2 \(r.knobD2) vs LFO \(r.lfoD2)")
    }

    /// Ruling 16, full-range downward turns (Tasks 3-4 review): the
    /// absolute metric reads high while the curvature equals the LFO
    /// path's; bounds 1.1 x. Measured (ratio; knob = LFO spike / d2; the
    /// snap on the pre-glide code, spike / d2):
    ///   Plate SIZE 2.0 -> 0.3        26.0 x; 6.41 / 1.045;  snap 52.4 / 0.569
    ///   Diffusion SIZE 2.0 -> 0.2    40.6 x; 6.14 / 0.568;  snap 60.7 / 0.985
    ///   Spring TENSION 1.0 -> 0.1    12.0 x; 6.19 / 0.0630; snap 29.2 / 0.176
    ///   Spring TENSION reversal      10.9 x; 4.95 / 0.0574; snap 57.1 / 0.176
    /// (Plate's snap reads a lower d2 than its glide; the spike bound fails it.)
    static func fullDownCase(_ name: String) -> (Case, String, ModTarget) {
        switch name {
        case "plate size full down":
            return (reverbCase(type: 5, key: "rv_size", from: 2.0, [(172, "rv_size", 0.3)]), "rv_size", .rvSize)
        case "diffusion size full down":
            return (reverbCase(type: 3, key: "rv_size", from: 2.0, [(172, "rv_size", 0.2)]), "rv_size", .rvSize)
        case "spring tension full down":
            return (reverbCase(type: 2, key: "rv_tension", from: 1.0, [(172, "rv_tension", 0.1)]),
                    "rv_tension", .rvTension)
        default:
            return (reverbCase(type: 2, key: "rv_tension", from: 1.0,
                               [(172, "rv_tension", 0.1), (176, "rv_tension", 1.0)]), "rv_tension", .rvTension)
        }
    }

    @Test("full-range downward turns curve like the LFO glide",
          arguments: ["plate size full down", "diffusion size full down", "spring tension full down",
                      "spring tension full reversal"])
    func fullDownMatchesLfoSweep(name: String) {
        let (c, key, target) = Self.fullDownCase(name)
        let m = KnobStepClick.measure(c)
        let r = Self.sizeAgainstLfo(c, key: key, target: target)
        print("KNOBCLICK \(name) ratio \(m.ratio) spike \(r.knobSpike) lfo \(r.lfoSpike) d2 \(r.knobD2) lfo \(r.lfoD2)")
        #expect(m.peak > 0.01, "\(name): audible")
        #expect(r.knobSpike <= 1.1 * r.lfoSpike, "\(name): spike \(r.knobSpike) vs LFO \(r.lfoSpike)")
        #expect(r.knobD2 <= 1.1 * r.lfoD2, "\(name): d2 \(r.knobD2) vs LFO \(r.lfoD2)")
    }

    // MARK: - Spring TENSION and FDN PREDELAY (Task 4)

    /// (type, key, low, high). Ruling 2 nudges: TENSION 0.5 -> 0.9 snaps at
    /// only 8.3 x up (the stage deltas land near whole 1 kHz periods); 0.95
    /// separates both ways. PREDELAY 12 -> 60 ms moves 2117 samples, 48.0
    /// whole periods, which hides a snap: 60.5 moves 2139 (48.5 periods).
    static let tpTypes: [String: (Int, String, Double, Double)] = [
        "spring tension": (2, "rv_tension", 0.5, 0.95), "fdn predelay": (1, "rv_predelay", 12, 60.5),
    ]

    static func tpCase(_ name: String) -> Case {
        let parts = name.split(separator: " ")
        let (type, key, lo, hi) = tpTypes[parts[0...1].joined(separator: " ")]!
        var c: Case = switch parts[2] {
        case "up": reverbCase(type: type, key: key, from: lo, [(172, key, hi)])
        case "down": reverbCase(type: type, key: key, from: hi, [(172, key, lo)])
        case "drag": reverbCase(type: type, key: key, from: lo, drag(key, lo, hi))
        default: reverbCase(type: type, key: key, from: lo, [(172, key, hi), (176, key, lo)])
        }
        // The pre-delay feeds the FDN tank, whose long default tail (DECAY
        // 2.5 s) buries a snapped input under the steady ring: 7.5 x at best
        // over every step tried. At DECAY 0.3 s the snap reads 21.8 x.
        if type == 1 { c.params["rv_decay"] = 0.3 }
        return c
    }

    static let tpSnapCases = ["spring tension", "fdn predelay"].flatMap { t in
        ["up", "down", "reversal"].map { "\(t) \($0)" }
    }
    static let tensionPredelayCases = tpSnapCases + ["spring tension drag", "fdn predelay drag"]

    @Test("Spring TENSION and FDN PREDELAY steps glide", arguments: tensionPredelayCases)
    func tensionAndPredelayStepGlides(name: String) {
        let r = KnobStepClick.measure(Self.tpCase(name))
        KnobStepClick.log(name, r)
        #expect(r.peak > 0.01, "\(name): audible")
        #expect(r.ratio < KnobStepClick.margin, "\(name): ratio \(r.ratio)")
    }

    /// Ruling 16, for the FDN PREDELAY cases closest to M (down 7.7,
    /// reversal 7.2): shortening the pre-delay pitches the input up for the
    /// glide and the tank rings on it; they match the LFO path (bounds
    /// 1.1 x; measured equal: down spike 4.47 / d2 0.0292, reversal 9.82 /
    /// 0.0274). The snap (pre-glide code) read down 65.6 / 0.0830, reversal
    /// 68.7 / 0.150. Their M = 8 checks stay.
    @Test("FDN PREDELAY down and reversal curve like the LFO glide",
          arguments: ["fdn predelay down", "fdn predelay reversal"])
    func fdnPredelayMatchesLfoSweep(name: String) {
        let r = Self.sizeAgainstLfo(Self.tpCase(name), key: "rv_predelay", target: .rvPredelay)
        print("KNOBCLICK \(name) spike \(r.knobSpike) lfo \(r.lfoSpike) d2 \(r.knobD2) lfo \(r.lfoD2)")
        #expect(r.knobSpike <= 1.1 * r.lfoSpike, "\(name): spike \(r.knobSpike) vs LFO \(r.lfoSpike)")
        #expect(r.knobD2 <= 1.1 * r.lfoD2, "\(name): d2 \(r.knobD2) vs LFO \(r.lfoD2)")
    }
}

/// Knob length glide, ruling 14: a length glides only when its knob moves
/// while the unit renders. Play, a load and an export start on the set
/// lengths (`snapEpoch`).
@Suite("Knob length glide: Play, loads and exports")
@MainActor
struct KnobGlideEngineTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    typealias O = OfflineRenderTests

    static let kick = "kick"
    static var kickIndex: Int { O.index(kick) }

    /// The FX setup per case: (before, after) edits of the kick's UI state.
    static func edits(_ which: String) -> (before: (inout TrackFXUIState) -> Void,
                                           after: (inout TrackFXUIState) -> Void) {
        switch which {
        case "perband":
            return ({ $0.delayType = 3; $0.dlMix = 1; $0.dlBase = 80 }, { $0.dlBase = 250 })
        case "waveguide":
            return ({ $0.delayType = 5; $0.dlMix = 1; $0.dlFreq = 80 }, { $0.dlFreq = 45 })
        case "fdn":
            return ({ $0.reverbType = 1; $0.rvMix = 1; $0.rvSize = 1.0; $0.rvPredelay = 12 },
                    { $0.rvSize = 2.2; $0.rvPredelay = 60 })
        default:
            return ({ $0.reverbType = 2; $0.rvMix = 1; $0.rvTension = 0.5 }, { $0.rvTension = 0.95 })
        }
    }

    static func isDelay(_ which: String) -> Bool { which == "perband" || which == "waveguide" }

    /// The kick lane's FX stage starts on its set lengths: a delay does not
    /// glide; a reverb's slews sit on their targets.
    static func expectOnSetLengths(_ engine: SequencerEngine, _ which: String,
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        if isDelay(which) {
            let p = engine.fxChain.delayProbe(lane: kickIndex)
            #expect(p.processedFrames > 0, "\(which): the delay ran", sourceLocation: sourceLocation)
            #expect(p.gliding == 0, "\(which): the first block glides", sourceLocation: sourceLocation)
        } else {
            let p = engine.fxChain.reverbProbe(lane: kickIndex)
            #expect(p.processedFrames > 0, "\(which): the reverb ran", sourceLocation: sourceLocation)
            let s = ReverbFidelity.slews(p)
            #expect(!s.currents.isEmpty && s.currents == s.targets,
                    "\(which): slews \(s.currents) targets \(s.targets)", sourceLocation: sourceLocation)
        }
    }

    /// A rig with the kick FX of `which` (`before`) and no hits, rendered
    /// for 2 s (the unit runs on silence), then stopped and the knob turned
    /// (`after`) through the UI state and `applyTrackFX`.
    static func stoppedChangeRig(_ which: String, hits: [Int] = [0, 4, 8, 12]) -> EngineRig {
        let (before, after) = edits(which)
        let rig = O.makeRig(hits: [:]) { e in O.editFX(e, kick, before) }
        _ = O.live(rig, samples: 172 * 512)
        O.editFX(rig.engine, kick, after)
        rig.engine.applyTrackFX(index: kickIndex)
        for s in hits { rig.engine.patternView.setStep(track: kick, step: s, active: true) }
        return rig
    }

    @Test("Play starts on lengths set while stopped", arguments: ["perband", "waveguide", "fdn", "spring"])
    func playStartsOnSetLengths(which: String) {
        let rig = Self.stoppedChangeRig(which)
        rig.engine.prepareTransport(limiterCeiling: nil)
        rig.render(frames: 512)
        Self.expectOnSetLengths(rig.engine, which)
    }

    @Test("a load while playing starts on the loaded lengths")
    func loadWhilePlayingSnaps() {
        let rig = O.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            O.editFX(e, Self.kick) {
                $0.delayType = 3; $0.dlMix = 1; $0.dlBase = 80
                $0.reverbType = 1; $0.rvMix = 1; $0.rvSize = 1.0
            }
        }
        _ = O.live(rig, samples: 40 * 512)
        // A load sets the UI state and pushes every track (no
        // prepareTransport: playback runs on).
        var ui = rig.engine.patternView.trackFX(Self.kick)
        ui.dlBase = 250
        ui.rvSize = 2.2
        rig.engine.patternView.setTrackFX(Self.kick, ui)
        rig.engine.applyAllTrackFX()
        rig.render(frames: 512)
        Self.expectOnSetLengths(rig.engine, "perband")
        Self.expectOnSetLengths(rig.engine, "fdn")
    }

    /// Ruling 22: a sound preset load (`applySound`) bumps only its own
    /// track's lanes. The kick starts on the loaded lengths; the snare's
    /// running hand glide carries on.
    @Test("a sound preset load while playing starts on its lengths and leaves other tracks gliding")
    func soundLoadWhilePlayingSnaps() {
        let rig = O.makeRig(hits: [Self.kick: [0, 4, 8, 12], "snare": [2, 6, 10, 14]]) { e in
            O.editFX(e, Self.kick) {
                $0.delayType = 3; $0.dlMix = 1; $0.dlBase = 80
                $0.reverbType = 1; $0.rvMix = 1; $0.rvSize = 1.0
            }
            O.editFX(e, "snare") { $0.delayType = 3; $0.dlMix = 1; $0.dlBase = 80 }
        }
        let engine = rig.engine
        let snare = Const.tracks.firstIndex(of: "snare")!
        _ = O.live(rig, samples: 40 * 512)
        // A hand turn on the snare, still gliding at the load.
        O.editFX(engine, "snare") { $0.dlBase = 900 }
        engine.applyTrackFX(index: snare)
        rig.render(frames: 512)
        var fx = engine.patternView.trackFX(Self.kick)
        fx.dlBase = 900
        fx.rvSize = 2.2
        let sound = SoundPreset(name: "t", engineName: engine.patternView.pending.tracks[Self.kickIndex].engine.name,
                                synthParams: engine.patternView.params[Self.kick] ?? [:], fx: fx)
        #expect(engine.applySound(sound, to: Self.kick))
        rig.render(frames: 512)
        Self.expectOnSetLengths(engine, "perband")
        Self.expectOnSetLengths(engine, "fdn")
        #expect(engine.fxChain.delayProbe(lane: snare).gliding != 0, "the snare's glide is not snapped")
    }

    @Test("an export after a stopped knob change equals playback", arguments: ["perband", "waveguide", "fdn", "spring"])
    func exportEqualsPlaybackAfterStoppedChange(which: String) {
        let rig = Self.stoppedChangeRig(which)
        rig.engine.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
        O.primeLiveFilters(rig.engine)
        let N = 16 * O.stepSamples(rig)
        // RING OUT: its first N samples are playback from Play (a LOOP
        // export folds the tail into its start).
        let file = O.export(rig, tail: .ringOut)[0]
        let play = O.playback(rig, samples: N)
        #expect(file.left.count >= N)
        #expect(O.peak(play.l[...]) > 0.01, "\(which): audible")
        #expect(O.maxDiff(Array(file.left[0..<N]), play.l) == 0, "\(which): left differs")
        #expect(O.maxDiff(Array(file.right[0..<N]), play.r) == 0, "\(which): right differs")
    }
}
