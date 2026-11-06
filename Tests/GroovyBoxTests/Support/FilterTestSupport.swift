import Foundation
import GroovyDSP
@testable import GroovyBox

/// Shared helpers for the filter tests: render a mono signal through one
/// filter channel in 512-frame blocks, and the analytic RBJ biquad response.
enum FilterTest {
    static let sr = 44100

    static func params(on: Bool = true, type: Int32 = Int32(GDSP_FILTER_LP), cutoff: Float = 1000,
                       res: Float = 0.707, drive: Float = 0, model: Int32 = 0, slope: Int32 = 0,
                       bass: Float = 1, voice: Int32 = 0) -> GDSPFilterParams {
        GDSPFilterParams(on: on ? 1 : 0, model: model, type: type, cutoffHz: cutoff, res: res, drive: drive,
                         slope: slope, bass: bass, voice: voice)
    }

    /// Mono in, left channel out (right gets the same input). `schedule`
    /// returns the params for block `b`; the default holds `params`.
    static func render(_ input: [Float], params: GDSPFilterParams, block: Int = 512,
                       bank: FilterBank = FilterBank(sampleRate: sr), channel: Int = 0,
                       schedule: ((Int) -> GDSPFilterParams)? = nil) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        var l = [Float](repeating: 0, count: block)
        var r = [Float](repeating: 0, count: block)
        var start = 0, b = 0
        while start < input.count {
            let n = min(block, input.count - start)
            for i in 0..<n { l[i] = input[start + i]; r[i] = input[start + i] }
            bank.process(channel: channel, left: &l, right: &r, count: n, params: schedule?(b) ?? params)
            for i in 0..<n { out[start + i] = l[i] }
            start += n; b += 1
        }
        return out
    }

    /// A bank with the ladder drift bypassed (the nominal circuit, the
    /// pre-drift ladder bit for bit): for characterisation tests that
    /// measure the circuit's law, which drift deviates from per track.
    static func nominalBank() -> FilterBank {
        let bank = FilterBank(sampleRate: sr)
        gdsp_debug_filter_bypass_drift(bank.handle, 1)
        return bank
    }

    /// Mono in on both sides, both channels out (`render`'s blocks and
    /// schedule): the sides differ by their dither.
    static func renderStereo(_ input: [Float], params: GDSPFilterParams, block: Int = 512,
                             bank: FilterBank = FilterBank(sampleRate: sr), channel: Int = 0,
                             schedule: ((Int) -> GDSPFilterParams)? = nil) -> (left: [Float], right: [Float]) {
        var outL = [Float](repeating: 0, count: input.count)
        var outR = [Float](repeating: 0, count: input.count)
        var l = [Float](repeating: 0, count: block)
        var r = [Float](repeating: 0, count: block)
        var start = 0, b = 0
        while start < input.count {
            let n = min(block, input.count - start)
            for i in 0..<n { l[i] = input[start + i]; r[i] = input[start + i] }
            bank.process(channel: channel, left: &l, right: &r, count: n, params: schedule?(b) ?? params)
            for i in 0..<n { outL[start + i] = l[i]; outR[start + i] = r[i] }
            start += n; b += 1
        }
        return (outL, outR)
    }

    /// Peak amplitude of the sine at integer `freq` Hz in the last half
    /// second of `x` (exact DFT bin: window 22050 samples, freq even).
    static func toneAmp(_ x: [Float], freq: Int) -> Float {
        let w = Array(x.suffix(22050))
        return harmonicAmplitude(signal: w, bin: freq * w.count / sr, fundamental: Float(freq), sr: Float(sr))
    }

    /// |H| in dB of the RBJ cookbook biquad (type 0 LP, 1 HP, 2 BP with
    /// constant 0 dB peak) at `f`, designed and evaluated at `rate`.
    static func rbjDb(type: Int, fc: Double, q: Double, f: Double, rate: Double) -> Double {
        let w0 = 2 * Double.pi * fc / rate
        let alpha = sin(w0) / (2 * q), c = cos(w0)
        let b: [Double]
        switch type {
        case 1: b = [(1 + c) / 2, -(1 + c), (1 + c) / 2]
        case 2: b = [alpha, 0, -alpha]
        default: b = [(1 - c) / 2, 1 - c, (1 - c) / 2]
        }
        let a = [1 + alpha, -2 * c, 1 - alpha]
        let w = 2 * Double.pi * f / rate
        func eval(_ k: [Double]) -> (Double, Double) {
            (k[0] + k[1] * cos(-w) + k[2] * cos(-2 * w), k[1] * sin(-w) + k[2] * sin(-2 * w))
        }
        let (nr, ni) = eval(b), (dr, di) = eval(a)
        return 10 * log10((nr * nr + ni * ni) / (dr * dr + di * di))
    }

    /// BASS 0 floors b0 (filter character Task 3, research B3) of the
    /// ladder and DIODE: at BASS 0 their LP loop input is x (1 + b0 k) and
    /// their NOTCH's low-side term 1 + b0 k. Mirrors `LadderState::kBassFloor`
    /// and `DiodeState::kBassFloor` independently; keep them in step.
    static let ladderBassFloor = 0.27
    static let diodeBassFloor = 0.38

    /// The ladder's fixed output gain on every tap (ladder fatness Task 1):
    /// mirrors `LadderState::kOutGain` independently; keep them in step.
    static let ladderOutGain = 1.2
    static var ladderOutGainDb: Double { 20 * log10(ladderOutGain) }

    /// Ladder pole-mix coefficients on (u, y1, y2, y3, y4) at BASS 0 (the
    /// standard tables, research 2.6, except NOTCH), times the C++ per-type
    /// normalisation gain at feedback `k`, the fixed output gain
    /// (`ladderOutGain`), and LP's BASS 0 floor (1 + b0 k).
    /// The tables mirror `ladderSelect` in `Sources/GroovyDSP/Ladder.cpp`
    /// independently; keep the two in step.
    static func ladderMix(type: Int, slope: Int, k: Double) -> [Double] {
        let s24 = slope == 1
        let floor = 1 + ladderBassFloor * k
        let mix: [Double]
        switch type {
        case 1: mix = s24 ? [1, -4, 6, -4, 1] : [1, -2, 1, 0, 0]
        case 2: mix = s24 ? [0, 0, 1, -2, 1] : [0, 1, -1, 0, 0]
        case 3:
            // Numerator (1 + s^2)(s^2 + c s + B), B = 1 + b0 k at BASS 0;
            // c = 2, B = 1 is the standard 1 - 2P + 2P^2.
            let c = Double(gdsp_debug_ladder_notch_c(Int32(slope))), b = floor
            mix = [1, c - 4, 7 - 3 * c + b, 4 * c - 6 - 2 * b, 2 - 2 * c + 2 * b]
        default: mix = (s24 ? [0, 0, 0, 0, 1] : [0, 0, 1, 0, 0]).map { $0 * floor }
        }
        let gain = ladderOutGain * Double(gdsp_debug_ladder_gain(Int32(type), Int32(slope), Float(k)))
        return mix.map { $0 * gain }
    }

    /// Hostile values for the params-robustness tests.
    static let hostileValues: [Float] = [.nan, .infinity, -.infinity, 0, 1e9, -1e9]

    /// Block `block` of the hostile-params schedule: model and type cycle
    /// through out-of-range values, cutoff / res / drive through
    /// `hostileValues`; slope, bass and voice come from the caller.
    static func hostileParams(block b: Int, slope: Int32, bass: Float, voice: Int32 = 0) -> GDSPFilterParams {
        let model = Int32(b % 5) - 1
        let type = Int32(b % 9) - 2
        let cutoff = hostileValues[b % 6]
        let res = hostileValues[(b + 1) % 6]
        let drive = hostileValues[(b + 2) % 6]
        return GDSPFilterParams(on: 1, model: model, type: type, cutoffHz: cutoff, res: res, drive: drive,
                                slope: slope, bass: bass, voice: voice)
    }

    /// Block `block` of the zero-allocation schedule: on / off, every
    /// type, a spread of cutoff, RES and DRIVE (SVF, 12 dB, BASS 1).
    static func cyclingParams(block b: Int) -> GDSPFilterParams {
        let on: Int32 = b % 50 == 49 ? 0 : 1
        let type = Int32(b / 20 % 4)
        let cutoff = Float(100 + (b % 40) * 200)
        let res = Float(0.5 + Double(b % 39) * 0.5)
        let drive = Float(b % 11) / 10
        return GDSPFilterParams(on: on, model: 0, type: type, cutoffHz: cutoff, res: res, drive: drive,
                                slope: 0, bass: 1, voice: 0)
    }

    /// The ladder's RES -> feedback k map (C++ `ladderFeedback`): one native
    /// law for every type and slope (the probe takes them and ignores them;
    /// `LadderFilterTests.kIsPerEngine` pins that).
    static func ladderK(_ res: Float, type: Int = 0, slope: Int = 1) -> Double {
        Double(gdsp_debug_ladder_feedback(res, Int32(type), Int32(slope)))
    }

    /// Q of the resonant stage of the SVF 24 pair at RES `res` (C++
    /// `svf24Damping`): sqrt(2) RES up to RES 10, so the pair's gain at
    /// FREQ equals the SVF 12's (RES) with the other stage at Q 0.707.
    static func svf24Q(_ res: Double) -> Double {
        precondition(res <= 10, "the RES 10...20 segment is not a plain Q")
        return 2.0.squareRoot() * res
    }

    /// |H| in dB of the SVF 24 reference: two cascaded RBJ sections (type
    /// as `rbjDb`), the resonant one at `svf24Q(res)`, the other at Q 0.707.
    static func svf24Db(type: Int, fc: Double, res: Double, f: Double, rate: Double) -> Double {
        rbjDb(type: type, fc: fc, q: svf24Q(res), f: f, rate: rate) +
            rbjDb(type: type, fc: fc, q: 0.5.squareRoot(), f: f, rate: rate)
    }

    /// |H| in dB of the linear TPT ladder (four prewarped trapezoidal
    /// one-poles, global feedback k, BASS 0 with its floor) with `ladderMix`'s pole mix at
    /// `f`, designed and evaluated at `rate` (the filter runs at 2x).
    static func ladderDb(type: Int, slope: Int, fc: Double, k: Double, f: Double, rate: Double) -> Double {
        typealias C = (re: Double, im: Double)
        func mul(_ a: C, _ b: C) -> C { (a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re) }
        func div(_ a: C, _ b: C) -> C {
            let d = b.re * b.re + b.im * b.im
            return ((a.re * b.re + a.im * b.im) / d, (a.im * b.re - a.re * b.im) / d)
        }
        let g = tan(Double.pi * fc / rate)
        let w = 2 * Double.pi * f / rate
        let zi: C = (cos(w), -sin(w))  // z^-1
        // One-pole TPT: g (1 + z^-1) / ((1 + g) + (g - 1) z^-1).
        let p = div((g * (1 + zi.re), g * zi.im), ((1 + g) + (g - 1) * zi.re, (g - 1) * zi.im))
        var pw: [C] = [(1, 0)]
        for _ in 0..<4 { pw.append(mul(pw.last!, p)) }
        var m: C = (0, 0)
        for (i, c) in ladderMix(type: type, slope: slope, k: k).enumerated() {
            m = (m.re + c * pw[i].re, m.im + c * pw[i].im)
        }
        let h = div(m, (1 + k * pw[4].re, k * pw[4].im))
        return 10 * log10(h.re * h.re + h.im * h.im)
    }

    /// The scream's RES -> loop feedback k map (C++ `screamFeedback`) for
    /// one voice (0 CLIP, 1 DIODE): one native law per voicing, the same for
    /// every type and slope (the probe takes them and ignores them).
    static func screamK(_ res: Float, voice: Int, type: Int = 0, slope: Int? = nil) -> Double {
        Double(gdsp_debug_scream_feedback(Int32(voice), res, Int32(type), Int32(slope ?? voice)))
    }

    /// |H| in dB of a scream voicing's linear model at BASS 0 (the C++
    /// `screamSelect` mixes over the loop's denominator, mirrored here
    /// independently; keep the two in step), designed and evaluated at
    /// `rate` (the filter runs at 2x). `slope` nil is the native slope
    /// (CLIP 12, DIODE 24).
    ///
    /// CLIP: D = s^2 + c1 s + w0^2, c1 = 2 - (1 - beta) k, w0^2 = 1 + beta k,
    /// with the resonance at w0. LP 1 / D, HP s^2 / D, BP max(c1, 0.028 w0)
    /// s / D, NOTCH (s^2 + w0^2) / D. CLIP 24 is that Sallen-Key times a
    /// clean Q 0.707 two-pole of the same type at FREQ (unit cutoff): LP
    /// 1 / B, HP p^2 / B, BP sqrt(2) p / B, NOTCH (p^2 + 1) / B, with
    /// B = p^2 + sqrt(2) p + 1.
    /// DIODE: D = s^4 + 7 s^3 + 15 s^2 + 10 s + 1 + k, resonance at
    /// w_r = sqrt(10 / 7), K0 = 901 / 49. DIODE 24: LP 1 / D, HP 1.15
    /// (s^4 + 3 s^3) / D, BP max(K0 - k, 0.0028 K0) / w_r^2 s^2 / D, NOTCH
    /// (s^2 + w_r^2)(s^2 + 5.4 s + B / w_r^2) / D. DIODE 12: LP
    /// (1 + 1.5 s + 0.5 s^2) / D (the mean of stages 2 and 4), HP
    /// s^2 (s^2 + 5 s + 1) / D, BP
    /// max(K0 - k, 0.0028 K0) / |w_r n2(j w_r)| s (s^2 + 3 s + 1) / D,
    /// NOTCH (s^2 + w_r^2)(s^2 + 5.57 s + B / w_r^2) / D (below the
    /// oscillation point, where the oscillation trims are 1). DIODE's BASS 0
    /// floor (Task 3): LP times 1 + b0 k, NOTCH's B = 1 + b0 k.
    static func screamDb(voice: Int, type: Int, slope: Int? = nil, fc: Double, k: Double, f: Double,
                         rate: Double) -> Double {
        typealias C = (re: Double, im: Double)
        func mul(_ a: C, _ b: C) -> C { (a.re * b.re - a.im * b.im, a.re * b.im + a.im * b.re) }
        func add(_ a: C, _ b: C) -> C { (a.re + b.re, a.im + b.im) }
        func scale(_ a: C, _ x: Double) -> C { (a.re * x, a.im * x) }
        func abs2(_ a: C) -> Double { a.re * a.re + a.im * a.im }
        let t = tan(Double.pi * f / rate) / tan(Double.pi * fc / rate)
        let s24 = (slope ?? voice) == 1
        if voice == 0 {
            let beta = 0.25
            let c1 = 2 - (1 - beta) * k, w02 = 1 + beta * k
            let s: C = (0, w02.squareRoot() * t)
            let s2 = mul(s, s)
            let d = add(add(s2, scale(s, c1)), (w02, 0))
            let n: C
            switch type {
            case 1: n = s2
            case 2: n = scale(s, max(c1, 0.028 * w02.squareRoot()))
            case 3: n = add(s2, (w02, 0))
            default: n = (1, 0)
            }
            var db = 10 * log10(abs2(n) / abs2(d))
            if s24 {
                let p: C = (0, t), p2 = mul(p, p)
                let b = add(add(p2, scale(p, 2.0.squareRoot())), (1, 0))
                let m: C
                switch type {
                case 1: m = p2
                case 2: m = scale(p, 2.0.squareRoot())
                case 3: m = add(p2, (1, 0))
                default: m = (1, 0)
                }
                db += 10 * log10(abs2(m) / abs2(b))
            }
            return db
        }
        let wr2 = 10.0 / 7.0, k0 = 901.0 / 49.0
        let s: C = (0, wr2.squareRoot() * t)
        let s2 = mul(s, s), s3 = mul(s2, s), s4 = mul(s3, s)
        let l = add(add(add(add(s4, scale(s3, 7)), scale(s2, 15)), scale(s, 10)), (1, 0))
        let d = add(l, (k, 0))
        let n2 = add(add(s2, scale(s, 3)), (1, 0))  // the second stage's numerator
        let n: C
        switch (type, s24) {
        case (1, true): n = scale(add(s4, scale(s3, 3)), 1.15)
        case (1, false): n = mul(s2, add(add(s2, scale(s, 5)), (1, 0)))
        case (2, true): n = scale(s2, max(k0 - k, 0.0028 * k0) / wr2)
        case (2, false):
            let nAtWr = wr2.squareRoot() * ((1 - wr2) * (1 - wr2) + 9 * wr2).squareRoot()
            n = scale(mul(s, n2), max(k0 - k, 0.0028 * k0) / nAtWr)
        case (3, _):
            n = mul(add(s2, (wr2, 0)), add(add(s2, scale(s, s24 ? 5.4 : 5.57)), ((1 + diodeBassFloor * k) / wr2, 0)))
        default: n = scale(s24 ? (1, 0) : scale(add(n2, (1, 0)), 0.5), 1 + diodeBassFloor * k)
        }
        return 10 * log10(abs2(n) / abs2(d))
    }

    static func cents(_ measured: Double, _ expected: Double) -> Double {
        1200 * log2(measured / expected)
    }
}
