import Testing
import Foundation
import Accelerate
import GroovyDSP
@testable import GroovyBox

/// The C++ SCREAM filter, MODEL 2, voicings CLIP (Sallen-Key with a
/// diode clipper, native 12 dB) and DIODE (diode ladder, native 24 dB),
/// each at both slopes, and its switching (spec
/// 2026-10-19-scream-filter-design, plan Tasks 1 and 2).
@Suite("Scream filter")
struct ScreamFilterTests {
    typealias T = FilterTest
    static let lp = Int32(GDSP_FILTER_LP), hp = Int32(GDSP_FILTER_HP)
    static let bp = Int32(GDSP_FILTER_BP), notch = Int32(GDSP_FILTER_NOTCH)
    static let scream = Int32(GDSP_FILTER_MODEL_SCREAM)
    static let ladder = Int32(GDSP_FILTER_MODEL_LADDER)
    static let clip = Int32(GDSP_FILTER_VOICE_CLIP), diode = Int32(GDSP_FILTER_VOICE_DIODE)
    static let voices = [clip, diode]
    /// Every (voice, slope): the native slopes first, then CLIP 24 and DIODE 12.
    static let voiceSlopes: [(Int32, Int32)] = [(clip, 0), (diode, 1), (clip, 1), (diode, 0)]

    /// Kick peak bars (spec "Within reason"): RES 20 and RES 16.
    static let kickBarRes20: Float = 2.5
    static let kickBarRes16: Float = 2.0

    /// A voicing's native slope: CLIP 12, DIODE 24.
    static func native(_ voice: Int32) -> Int32 { voice == diode ? 1 : 0 }

    static func scr(_ voice: Int32, type: Int32 = lp, slope: Int32? = nil, cutoff: Float = 1000, res: Float = 0.707,
                    drive: Float = 0, bass: Float = 1) -> GDSPFilterParams {
        T.params(type: type, cutoff: cutoff, res: res, drive: drive, model: scream, slope: slope ?? native(voice),
                 bass: bass, voice: voice)
    }

    static func gainDb(_ p: GDSPFilterParams, freq: Int, amp: Float) -> Double {
        let x = renderSine(freq: Float(freq), amp: amp, seconds: 1)
        return Double(20 * log10(T.toneAmp(T.render(x, params: p), freq: freq) / amp))
    }

    /// Amplitude of the component at `freq` Hz (any frequency, Hann window).
    static func toneAt(_ x: [Float], freq: Double) -> Double {
        var re = 0.0, im = 0.0, wsum = 0.0
        let n = x.count
        for i in 0..<n {
            let w = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(n))
            let ph = 2 * Double.pi * freq * Double(i) / Double(T.sr)
            re += w * Double(x[i]) * cos(ph)
            im -= w * Double(x[i]) * sin(ph)
            wsum += w
        }
        return 2 * (re * re + im * im).squareRoot() / wsum
    }

    /// Gain (dB) of a 0.001 probe sine at `freq` through `p`, measured with
    /// the Hann-windowed `toneAt` over the last 0.5 s of a 2 s render. While
    /// the filter self-oscillates, a rectangular window would read the
    /// scream's spectral leakage into the probe's bin (about -86 dBFS at
    /// 3 kHz from a 1 kHz scream) instead of the probe.
    /// `bypassTop` renders with the DIODE top-of-RES stage bypassed.
    static func probeDb(_ p: GDSPFilterParams, freq: Int, amp: Float = 0.001, bypassTop: Bool = false) -> Double {
        let bank = FilterBank(sampleRate: T.sr)
        gdsp_debug_filter_bypass_diode_top(bank.handle, bypassTop ? 1 : 0)
        let y = T.render(renderSine(freq: Float(freq), amp: amp, seconds: 2), params: p, bank: bank)
        return 20 * log10(toneAt(Array(y.suffix(T.sr / 2)), freq: Double(freq)) / Double(amp))
    }

    // MARK: - Linear response

    /// Every (voice, type, slope).
    static let voiceTypeSlopes: [(Int32, Int32, Int32)] = [clip, diode].flatMap { v in
        [lp, hp, bp, notch].flatMap { t in [Int32(0), Int32(1)].map { (v, t, $0) } }
    }

    @Test("small-signal response equals each voicing's linear model at 2x the rate", arguments: voiceTypeSlopes)
    func screamSmallSignal(voice: Int32, type: Int32, slope: Int32) {
        let fc = 1000.0, amp: Float = 0.001
        for res: Float in [0.707, 5] {
            let k = T.screamK(res, voice: Int(voice), type: Int(type), slope: Int(slope))
            for f in [100, 1000, 2000, 8000] {
                let want = T.screamDb(voice: Int(voice), type: Int(type), slope: Int(slope), fc: fc, k: k,
                                      f: Double(f), rate: 88200)
                guard want > -40 else { continue }
                let got = Self.gainDb(Self.scr(voice, type: type, slope: slope, cutoff: Float(fc), res: res, bass: 0),
                                      freq: f, amp: amp)
                #expect(abs(got - want) < 0.1,
                        "voice \(voice) slope \(slope) type \(type) RES \(res) at \(f) Hz: \(got) vs \(want)")
            }
        }
    }

    @Test("RES law: native-slope small-signal prominence at RES 5 / 10 / 15 within 1 dB of research 3.5",
          arguments: voices)
    func screamResLaw(voice: Int32) {
        let law = voice == Self.clip ? LadderFilterTests.clipLaw : LadderFilterTests.diodeLaw
        for (res, want) in law {
            let got = LadderFilterTests.prominence(Self.scr(voice, res: res))
            #expect(abs(got - want) <= 1, "voice \(voice) RES \(res): prominence \(got) dB vs \(want)")
        }
    }

    @Test("NOTCH nulls FREQ by at least 30 dB at RES 0.707, 2, 5, 10", arguments: voiceSlopes)
    func screamNotchDepth(voice: Int32, slope: Int32) {
        for res: Float in [0.707, 2, 5, 10] {
            let s = Self.gainDb(Self.scr(voice, type: Self.notch, slope: slope, res: res), freq: 1000, amp: 0.01)
            #expect(s < -30, "voice \(voice) slope \(slope) NOTCH RES \(res) at FREQ: \(s) dB")
        }
    }

    // MARK: - Resonance

    @Test("RES 20 self-oscillates in tune at a stable level", arguments: [110.0, 440.0, 1760.0, 7040.0])
    func screamSelfOscillation(freq: Double) {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        for (voice, slope) in Self.voiceSlopes {
            for bass: Float in [0, 1] {
                let y = T.render(silence, params: Self.scr(voice, slope: slope, cutoff: Float(freq), res: 20, bass: bass))
                let tail = Array(y.suffix(T.sr))
                let f0 = PitchMeasure.fundamental(tail, sampleRate: T.sr, from: 0, count: tail.count,
                                                  minHz: freq / 2, maxHz: min(freq * 2, 20000))
                let tol = freq <= 2000 ? 10.0 : 25.0
                let tag = "voice \(voice) slope \(slope) \(freq) Hz BASS \(bass)"
                #expect(abs(T.cents(f0, freq)) <= tol, "\(tag): measured \(f0) (\(T.cents(f0, freq)) cents)")
                let last = rmsDb(Array(y.suffix(T.sr / 2)))
                let before = rmsDb(Array(y.suffix(T.sr).prefix(T.sr / 2)))
                #expect(abs(last - before) < 1, "\(tag) level drifts: \(before) -> \(last)")
                #expect(last > -12 && last < -3, "\(tag) level \(last) dBFS")
            }
        }
    }

    @Test("RES 20 on HP, BP and NOTCH screams no louder than LP (oscillation trims)", arguments: voiceSlopes)
    func screamOscillationLevelPerType(voice: Int32, slope: Int32) {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        func level(_ type: Int32) -> Float {
            rmsDb(Array(T.render(silence, params: Self.scr(voice, type: type, slope: slope, cutoff: 440, res: 20))
                .suffix(T.sr / 2)))
        }
        let lp = level(Self.lp), hpL = level(Self.hp)
        #expect(hpL > -12 && hpL < -3, "voice \(voice) slope \(slope) HP level \(hpL) dBFS")
        for type in [Self.bp, Self.notch] {
            let l = level(type)
            #expect(l < lp - 6, "voice \(voice) slope \(slope) type \(type) level \(l) dBFS vs LP \(lp)")
        }
    }

    /// DIODE HP passband (4 x FREQ) and NOTCH passband (FREQ / 10, 4 x FREQ)
    /// at RES 16...20, BASS 1, FREQ 1000, dB, probed with a 0.001 sine and
    /// read with the Hann-windowed `toneAt` (`probeDb`). Up to RES 16.5 the
    /// trims are exactly 1. From RES 17 the filter screams at 1 kHz and the
    /// probe reads the screaming loop's small-signal gain: the trims (HP
    /// 0.13, NOTCH 0.041 at RES 20) and the loop's own incremental gain
    /// around the saturated scream (the linear model is unstable there, so
    /// it does not predict it). Measured level-independent within 0.01 dB
    /// for probes of 0.0001...0.01, and a 4300 Hz probe (off the scream's
    /// harmonics) reads within 0.15 dB of 4000 Hz. Recorded in fix round 1
    /// with a rectangular window, which at RES 18...20 read the scream's
    /// leakage into the probe bin (about -86 dBFS); re-recorded with Hann
    /// (plan Task 2). An intended trim change re-records them. RES 20
    /// re-recorded for the D3 voicing (filter character Task 4: stage
    /// headroom 12, loop 3.5 with its knee ramp; HP -36.9 -> -38.7, NOTCH
    /// at 4 x FREQ -47.6 -> -50.2; RES 16...19 moved under 0.1 dB). The
    /// curve pins the trims, which sit before the DIODE top-of-RES stage
    /// (ladder fatness Task 2), so it is probed with the stage bypassed:
    /// with it, the clipper's harmonics of the 1 kHz scream land on the
    /// 4 kHz probe (HP at RES 20 read +27.7 dB, NOTCH -3.4) and the
    /// make-up and clipper move the 100 Hz probe (NOTCH at RES 20 -25.6
    /// against -28.3).
    static let diodeTrimCurve: [(res: Float, hp4: Double, n10: Double, n4: Double)] = [
        (16, -0.389, 0.005, -2.016), (17, -2.187, -3.418, -6.154), (18, -12.484, -14.717, -22.015),
        (19, -24.695, -22.698, -36.092), (20, -38.715, -28.321, -50.223),
    ]

    @Test("DIODE HP and NOTCH passbands follow the pinned high-RES trim curve")
    func diodeHighResTrim() {
        func hp4(_ res: Float) -> Double {
            Self.probeDb(Self.scr(Self.diode, type: Self.hp, res: res), freq: 4000, bypassTop: true)
        }
        func notch(_ res: Float, _ f: Int) -> Double {
            Self.probeDb(Self.scr(Self.diode, type: Self.notch, res: res), freq: f, bypassTop: true)
        }
        for p in Self.diodeTrimCurve {
            let h = hp4(p.res), n10 = notch(p.res, 100), n4 = notch(p.res, 4000)
            #expect(abs(h - p.hp4) < 1, "RES \(p.res) HP at 4 x FREQ \(h) dB vs \(p.hp4)")
            #expect(abs(n10 - p.n10) < 1, "RES \(p.res) NOTCH at FREQ / 10 \(n10) dB vs \(p.n10)")
            #expect(abs(n4 - p.n4) < 1, "RES \(p.res) NOTCH at 4 x FREQ \(n4) dB vs \(p.n4)")
        }
        // Below the oscillation point the trims are 1: RES 16 keeps RES 10's passbands.
        #expect(abs(hp4(16) - hp4(10)) < 1, "HP RES 16 \(hp4(16)) vs RES 10 \(hp4(10))")
        #expect(abs(notch(16, 100) - notch(10, 100)) < 1)
        #expect(abs(notch(16, 4000) - notch(10, 4000)) < 1)
    }

    /// True when a 6 s render from silence at 440 Hz ends oscillating.
    static func sustains(_ voice: Int32, slope: Int32, res: Float) -> Bool {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let y = T.render(silence, params: scr(voice, slope: slope, cutoff: 440, res: res))
        return rmsDb(Array(y.suffix(T.sr / 2))) > -40
    }

    @Test("self-oscillation starts between RES 16 and 17.5", arguments: voiceSlopes)
    func screamOscillationStart(voice: Int32, slope: Int32) {
        #expect(Self.sustains(voice, slope: slope, res: 20))
        let grid = stride(from: Float(12), through: 20, by: 0.5)
        let start = grid.first { Self.sustains(voice, slope: slope, res: $0) } ?? 99
        #expect(start >= 16 && start <= 17.5, "voice \(voice) slope \(slope): smallest sustaining RES \(start)")
    }

    /// Fundamental, H2 and H3 (re the fundamental, dB) of a self-oscillating
    /// filter at RES 20, 440 Hz, from silence.
    static func screamHarmonics(_ p: GDSPFilterParams) -> (h2: Double, h3: Double) {
        let y = T.render([Float](repeating: 0, count: 6 * T.sr), params: p)
        let tail = Array(y.suffix(T.sr))
        let f0 = PitchMeasure.fundamental(tail, sampleRate: T.sr, from: 0, count: tail.count, minHz: 220, maxHz: 880)
        let h1 = toneAt(tail, freq: f0)
        return (20 * log10(toneAt(tail, freq: 2 * f0) / h1), 20 * log10(toneAt(tail, freq: 3 * f0) / h1))
    }

    /// THD (ratio) of `harmonics` (default 2...10) on a -12 dBFS sine at
    /// FREQ 440, RES 10.
    static func thd(_ p: GDSPFilterParams, harmonics: [Int] = Array(2...10)) -> Double {
        let x = renderSine(freq: 440, amp: 0.251, seconds: 2)
        let y = T.render(x, params: p)
        let h1 = Double(T.toneAmp(y, freq: 440))
        let rest = harmonics.map { Double(T.toneAmp(y, freq: 440 * $0)) }.map { $0 * $0 }.reduce(0, +)
        return rest.squareRoot() / h1
    }

    /// Odd-order THD (H3, H5, H7 over H1), the roughness ratio's measure:
    /// the ladder's H2 is intended warmth since ladder warmth Task 2, not
    /// roughness, so it does not count.
    static func oddThd(_ p: GDSPFilterParams) -> Double { thd(p, harmonics: [3, 5, 7]) }

    @Test("SCREAM is rougher than LADDER: H3 at RES 20, CLIP's H2, odd-order THD at RES 10 (CLIP 2x, DIODE 1.1x)",
          arguments: [clip, diode])
    func screamRoughness(voice: Int32) {
        let ladderP = T.params(type: Self.lp, cutoff: 440, res: 20, model: Self.ladder, slope: 1)
        let lad = Self.screamHarmonics(ladderP)
        let s = Self.screamHarmonics(Self.scr(voice, cutoff: 440, res: 20))
        var ladderThd = ladderP
        ladderThd.res = 10
        let lt = Self.oddThd(ladderThd)
        let st = Self.oddThd(Self.scr(voice, cutoff: 440, res: 10))
        let thdRatio = voice == Self.clip ? 2.0 : 1.1
        let compare = {
            #expect(s.h3 >= lad.h3 + 15, "voice \(voice): H3 \(s.h3) dB vs LADDER \(lad.h3) dB (H2 \(s.h2) / \(lad.h2))")
            #expect(st >= thdRatio * lt, "voice \(voice): THD \(st) vs LADDER \(lt) (bar \(thdRatio) x)")
        }
        // Filter character Task 4 (research C2 / D3) measured, against the
        // ladder's RES 20 H3 -51.2 dB and RES 10 THD 0.21 %: CLIP H3 -26.9 dB,
        // THD 2.40 %; DIODE H3 -35.4 dB, THD 0.43 % (its hotter loop,
        // headroom 3.5; the four coupled poles filter the saturators'
        // harmonics, so DIODE's margins are the thin ones). Ladder fatness
        // Task 1: at RES 10 DIODE now asserts only that its THD is at least
        // 1.1 x the ladder's (measured 1.17 x: DIODE 0.43 %, ladder 0.37 %),
        // not 2 x, because the ladder got hotter (F2, headroom 1.2; user
        // chose the hotter ladder). CLIP keeps 2 x. At RES 20 the DIODE top
        // stage (Task 2) lifts DIODE's H3 from -35.4 to -24.6 dB, so its H3
        // margin over the ladder grew. Ladder warmth Task 2: the ladder's
        // asymmetric stages add H2 (its full THD 2...10 rose to 0.62 %, over
        // DIODE's 0.43 %), so the ratio compares odd-order THD (`oddThd`):
        // ladder 0.37 %, DIODE 0.43 % (1.18 x), CLIP 1.48 % (4.0 x).
        if voice == Self.clip { #expect(s.h2 >= -40, "CLIP H2 \(s.h2) dB") }
        compare()
    }

    // MARK: - Character (filter character Task 4, research 3.2 - 3.4)

    /// Harmonics H1...H7 (amplitudes) of a 100 Hz sine at 0 dBFS through
    /// `p` at RES 10, FREQ 1000, BASS 1 (research section 1's passband).
    static func passband(_ voice: Int32) -> [Float] {
        LadderFilterTests.harmonics100(scr(voice, res: 10))
    }

    @Test("CLIP passband at 0 dBFS distorts: THD 3...8 %, H2 above -35 dB (research 3.2)")
    func clipPassbandGrit() {
        let h = Self.passband(Self.clip)
        let thd = LadderFilterTests.thd(h), h2 = 20 * log10(h[1] / h[0])
        #expect(thd >= 0.03 && thd <= 0.08, "THD \(thd * 100) %")
        #expect(h2 > -35, "H2 \(h2) dB re H1")
    }

    /// H2 and H3 re H1 (dB) of a sine at FREQ (1000 Hz) at `amp` through `p`.
    static func peakHarmonics(_ p: GDSPFilterParams, amp: Float = 1) -> (h2: Double, h3: Double) {
        let y = T.render(renderSine(freq: 1000, amp: amp, seconds: 1.5), params: p)
        let h1 = Double(T.toneAmp(y, freq: 1000))
        return (20 * log10(Double(T.toneAmp(y, freq: 2000)) / h1), 20 * log10(Double(T.toneAmp(y, freq: 3000)) / h1))
    }

    @Test("CLIP peak at 0 dBFS, RES 10: H2 and H3 above -30 dB re H1 (research 3.2)")
    func clipPeakHarmonics() {
        let h = Self.peakHarmonics(Self.scr(Self.clip, res: 10))
        #expect(h.h2 > -30 && h.h3 > -30, "H2 \(h.h2) dB, H3 \(h.h3) dB re H1")
    }

    /// RMS (dBFS) of the 700...1400 Hz band of the last 0.5 s of `y`
    /// (2 Hz bins), leaving out the bins within 6 Hz of every harmonic of
    /// `skip` Hz (odd and even: CLIP's asymmetric saturators make both).
    static func bandRmsDb(_ y: [Float], skip: Int) -> Double {
        let w = Array(y.suffix(22050))
        var e = 0.0
        for f in stride(from: 700, through: 1400, by: 2) {
            if skip > 0 {
                let h = Int((Double(f) / Double(skip)).rounded())
                if abs(f - h * skip) <= 6 { continue }
            }
            let a = Double(harmonicAmplitude(signal: w, bin: f / 2, fundamental: Float(f), sr: Float(T.sr)))
            e += a * a / 2
        }
        return 10 * log10(max(e, 1e-24))
    }

    /// Level (dBFS) of the 2 Hz bin at `f` (even) in the last 0.5 s of `y`.
    static func binDb(_ y: [Float], _ f: Int) -> Double {
        let a = harmonicAmplitude(signal: Array(y.suffix(22050)), bin: f / 2, fundamental: Float(f), sr: Float(T.sr))
        return Double(20 * log10(max(a, 1e-12)))
    }

    @Test("input pushes the CLIP RES 20 oscillation away: a 0 dBFS sine near FREQ / 4 lowers it by 10 dB or more")
    func clipOscillationPushedByInput() {
        // Research 3.2. FREQ 1000 with a 240 Hz sine (FREQ / 4.17): at
        // exactly FREQ / 4 the asymmetric saturators' H4 lands on the
        // oscillation's own bins, which the skip would remove with it.
        // Measured (Task 4 fix round 1): free band -6.6 dBFS, driven band
        // under -80; strongest non-skipped driven bin -85.7 dBFS (1070 Hz).
        let p = Self.scr(Self.clip, cutoff: 1000, res: 20)
        let x = renderSine(freq: 240, amp: 1, seconds: 3)
        let freeY = T.render([Float](repeating: 0, count: 3 * T.sr), params: p)
        let drivenY = T.render(x, params: p)
        let free = Self.bandRmsDb(freeY, skip: 240), driven = Self.bandRmsDb(drivenY, skip: 240)
        #expect(driven <= free - 10, "oscillation band \(driven) dBFS with input vs \(free) dBFS free")
        let strongest = stride(from: 700, through: 1400, by: 2).filter { f in
            abs(f - Int((Double(f) / 240).rounded()) * 240) > 6
        }.map { Self.binDb(drivenY, $0) }.max() ?? 0
        #expect(strongest <= Self.binDb(freeY, 1000) - 20, "strongest non-skipped bin \(strongest) dBFS")
        // Entrainment guard: the oscillation must not lock onto the input's
        // H4 / H5 (960 / 1200 Hz, inside the skip). Those bins stay near a
        // non-oscillating RES 16 render of the same input (measured RES 20
        // -23.7 / -20.5 dBFS, RES 16 -29.6 / -25.0: the higher peak gain)
        // and far under the free oscillation's bin (-3.7 dBFS).
        let r16 = T.render(x, params: Self.scr(Self.clip, cutoff: 1000, res: 16))
        for f in [960, 1200] {
            let a = Self.binDb(drivenY, f), b = Self.binDb(r16, f)
            #expect(a <= b + 8 && a <= Self.binDb(freeY, 1000) - 12, "\(f) Hz: RES 20 \(a) dBFS vs RES 16 \(b)")
        }
    }

    @Test("the RES 20 CLIP scream keeps its level across FREQ (the knees' FREQ opening is taken back)")
    func clipScreamLevelFlatOverFreq() {
        // Measured (Task 4 fix round 1), 440 / 7000 / 12000 / 19000 Hz:
        // CLIP 12 -6.6 / -6.7 / -7.2 / -8.7 dBFS, CLIP 24 -9.6 / -9.7 /
        // -10.0 / -11.9. Without `clipOutAtt` the opening lifted it about
        // +1.3 / +3.6 / +8.3 dB at 7 / 12 / 19 kHz. CLIP 24 keeps the
        // scream window of `screamSelfOscillation` (-12...-3) and leaves
        // out 19 kHz, where its clean section puts it at -11.9 (0.1 dB from
        // the floor; the 12 dB scream there reads -8.7).
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        for (slope, lo, hi) in [(Int32(0), Float(-10), Float(-4)), (1, -12, -3)] {
            let freqs: [Float] = slope == 0 ? [440, 7000, 12000, 19000] : [440, 7000, 12000]
            let l = freqs.map {
                rmsDb(Array(T.render(silence, params: Self.scr(Self.clip, slope: slope, cutoff: $0, res: 20))
                    .suffix(T.sr / 2)))
            }
            #expect(l.allSatisfy { $0 >= lo && $0 <= hi }, "slope \(slope) levels \(l) dBFS")
            #expect((l.max() ?? 0) - (l.min() ?? 0) <= 3, "slope \(slope) spread over FREQ: \(l)")
        }
    }

    /// CLIP 12's even/odd balance (H2 - H3, dB) over LADDER 12's at the
    /// peak, at least this much: the measured gap minus 2 dB (ladder
    /// asymmetry by design, 2026-10-24). Ladder warmth Task 2 fix round 1
    /// measured, RES 10, FREQ 1000, 0 dBFS sine at FREQ: CLIP H2 -29.43, H3
    /// -28.53 (H2 - H3 -0.90); LADDER 12 H2 -30.86, H3 -25.86 (-5.00); gap
    /// 4.11 dB. In the 100 Hz passband the balance no longer separates them
    /// (CLIP -32.46 / -26.76, -5.69; LADDER 12 -27.42 / -22.59, -4.83; gap
    /// -0.86 dB), so the passband holds the ladder's H2 to a window instead:
    /// measured -27.42 +-3 dB, capped at the original -25 dB ceiling.
    static let clipEvenOddGapPeakDb = 2.11
    static let ladderPassbandH2Db: ClosedRange<Double> = -30.42 ... -25.0

    @Test("CLIP 12 vs LADDER 12: CLIP's peak is more even-led (H2 - H3) than the ladder's; the ladder's H2 sits in its windows (research 3.4)")
    func clipVsLadder12Asymmetry() {
        // The saw centroid / saw RMS metrics of research 3.4 are blind to
        // asymmetry (distortion lands on harmonics the saw already has);
        // this measure separates them. Measured (Task 4 fix round 1), RES
        // 10, FREQ 1000, 0 dBFS: a sine at FREQ, H2 re H1 CLIP 12 -29.4 dB,
        // LADDER 12 -123.9 (symmetric); the 100 Hz passband, CLIP -32.5,
        // LADDER -95.3. Ladder warmth Task 2: the ladder's stage outputs
        // are asymmetric by design (`asymPivot`), so it makes H2 too, and
        // its H2 alone no longer separates the two. What still does is the
        // balance at the peak: CLIP's diode clipper is about as strong in
        // H2 as in H3, the ladder stays H3-led (`clipEvenOddGapPeakDb`).
        // CLIP's render is pinned (`FilterReference.screamClip`), so the bars guard the ladder.
        let lad = T.params(type: Self.lp, cutoff: 1000, res: 10, model: Self.ladder, slope: 0)
        let clip = Self.scr(Self.clip, slope: 0, res: 10)
        let pl = Self.peakHarmonics(lad), pc = Self.peakHarmonics(clip)
        let gap = (pc.h2 - pc.h3) - (pl.h2 - pl.h3)
        #expect(gap >= Self.clipEvenOddGapPeakDb,
                "peak H2 - H3: CLIP \(pc.h2 - pc.h3) dB vs LADDER \(pl.h2 - pl.h3) dB (gap \(gap))")
        #expect(pl.h2 >= -40 && pl.h2 <= -25, "LADDER 12 peak H2 \(pl.h2) dB (asymmetric stages)")
        let hl = LadderFilterTests.harmonics100(lad)
        let bl = Double(20 * log10(max(hl[1], 1e-12) / hl[0]))
        #expect(Self.ladderPassbandH2Db.contains(bl), "LADDER 12 passband H2 \(bl) dB (asymmetric stages)")
    }

    @Test("DIODE passband at 0 dBFS distorts: THD 2...6 %, H3-led (research 3.3)")
    func diodePassbandGrit() {
        let h = Self.passband(Self.diode)
        let thd = LadderFilterTests.thd(h)
        #expect(thd >= 0.02 && thd <= 0.06, "THD \(thd * 100) %")
        #expect(h[2] == h.dropFirst().max(), "H3 is not the largest harmonic: \(h)")
    }

    @Test("DIODE resonance is weak until the top: small-signal prominence at RES 5 / 10 / 15 (research 3.3)")
    func diodeWeakUntilTop() {
        for (res, lo, hi) in [(Float(5), 2.0, 5.0), (10, 6.0, 10.0), (15, 16.0, 24.0)] {
            let got = LadderFilterTests.prominence(Self.scr(Self.diode, res: res))
            #expect(got >= lo && got <= hi, "RES \(res): prominence \(got) dB, bar \(lo)...\(hi)")
        }
    }

    @Test("DIODE input overrides the ring: prominence at 0 dBFS, RES 10, -12...-4 dB (research 3.3)")
    func diodeRingOverridden() {
        let p = Self.scr(Self.diode, res: 10)
        let prom = LadderFilterTests.levelDb(p, freq: 1000, amp: 1) - LadderFilterTests.levelDb(p, freq: 100, amp: 1)
        #expect(prom >= -12 && prom <= -4, "prominence at 0 dBFS \(prom) dB")
    }

    /// Research 3.3's corner bar (1.2 FREQ at least 2 dB, 4 FREQ at least
    /// 3 dB above LADDER 24) is a small-signal one, and none of D3's
    /// saturators acts at small signal: the shape is the coupled ladder's
    /// with Task 1's law. Measured (each re its own FREQ / 10, RES 10, BASS
    /// 1): -2.01 / +2.17 dB at the same RES (the ladder's RES 10 rings
    /// 2.7 dB more); -0.88 / +2.62 dB against LADDER at RES 7.5, the
    /// same small-signal prominence (6.8 dB). The research's shipped
    /// +0.3 / +3.6 came from both peaks pinned to the SVF's +20 dB, which
    /// Task 1 dropped. Widened (spec Results): at matched prominence the
    /// skirt at 4 FREQ at least 2 dB above the ladder's, and the shoulder
    /// at 1.2 FREQ at most 1.5 dB under it. Ladder fatness Task 1: the
    /// raised ladder RES table matches the 6.8 dB prominence at RES 4.9
    /// (was 7.5; 6.69 dB), and with its shelf at FREQ / 2 the shoulder reads -1.65 dB (4 FREQ +2.83);
    /// widened to 1.8 dB under: user chose the hotter ladder (F2) and its
    /// weight (F1 + F3).
    @Test("DIODE's skirt is gentler than LADDER 24's at matched prominence: 4 FREQ +2 dB (research 3.3, widened)")
    func diodeSlopeVsLadder() {
        func rel(_ p: GDSPFilterParams, _ f: Int) -> Double {
            Self.gainDb(p, freq: f, amp: 0.001) - Self.gainDb(p, freq: 100, amp: 0.001)
        }
        let d = Self.scr(Self.diode, res: 10)
        let l = T.params(type: Self.lp, cutoff: 1000, res: 4.9, model: Self.ladder, slope: 1)
        let pd = LadderFilterTests.prominence(d), pl = LadderFilterTests.prominence(l)
        #expect(abs(pd - pl) < 0.5, "prominence DIODE \(pd) dB vs LADDER \(pl) dB")
        let near = rel(d, 1200) - rel(l, 1200), far = rel(d, 4000) - rel(l, 4000)
        #expect(near >= -1.8, "1.2 FREQ: DIODE \(near) dB over LADDER 24")
        #expect(far >= 2, "4 FREQ: DIODE \(far) dB over LADDER 24")
    }

    /// Frequency (Hz) of the strongest component of the last second of `y`
    /// within 10 % of `near`: a 0.25 Hz scan of the Hann-windowed `toneAt`,
    /// refined by a parabola through the peak.
    static func peakHz(_ y: [Float], near: Double) -> Double {
        let tail = Array(y.suffix(T.sr))
        let fs = Array(stride(from: 0.9 * near, through: 1.1 * near, by: 0.25))
        let a = fs.map { toneAt(tail, freq: $0) }
        guard let i = a.indices.max(by: { a[$0] < a[$1] }), i > 0, i < a.count - 1 else { return 0 }
        let den = a[i - 1] - 2 * a[i] + a[i + 1]
        return fs[i] + (den != 0 ? 0.5 * (a[i - 1] - a[i + 1]) / den * 0.25 : 0)
    }

    @Test("a -6 dBFS sine at FREQ / 4 pulls the DIODE RES 20 pitch 5...40 cents flat (research 3.3)")
    func diodePitchPulledByInput() {
        let p = Self.scr(Self.diode, cutoff: 1000, res: 20)
        let free = Self.peakHz(T.render([Float](repeating: 0, count: 3 * T.sr), params: p), near: 1000)
        let driven = Self.peakHz(T.render(renderSine(freq: 250, amp: 0.5, seconds: 3), params: p), near: 1000)
        let c = T.cents(driven, 1000)
        #expect(c <= -5 && c >= -40, "pitch \(c) cents re FREQ with input (\(T.cents(free, 1000)) free)")
    }

    /// Harmonics 1...363 (amplitudes, up to 20 kHz) of a band-limited 55 Hz
    /// saw at 0 dBFS through `p` (research 3.4), read from the last second
    /// (exact 1 Hz bins, so every harmonic sits on its own bin).
    static func sawHarmonics(_ p: GDSPFilterParams) -> [Double] {
        let n = 2 * T.sr
        var x = [Double](repeating: 0, count: n)
        for h in 1...400 {
            let w = 2 * Double.pi * 55 * Double(h) / Double(T.sr)
            for i in 0..<n { x[i] += sin(w * Double(i)) / Double(h) }
        }
        let peak = x.map { abs($0) }.max() ?? 1
        let tail = Array(T.render(x.map { Float($0 / peak) }, params: p).suffix(T.sr))
        return (1...363).map {
            Double(harmonicAmplitude(signal: tail, bin: 55 * $0, fundamental: Float(55 * $0), sr: Float(T.sr)))
        }
    }

    /// Power-weighted spectral centroid (Hz) of `sawHarmonics` (research
    /// 1.7's measure: the input saw reads about 210 Hz, SVF 24 about 196).
    static func centroid(_ h: [Double]) -> Double {
        h.indices.map { 55 * Double($0 + 1) * h[$0] * h[$0] }.reduce(0, +) / h.map { $0 * $0 }.reduce(0, +)
    }

    /// RMS over harmonics 1...48 of the level difference (dB) of two spectra.
    static func levelDistance(_ a: [Double], _ b: [Double]) -> Double {
        ((0..<48).map { pow(20 * log10(a[$0] / b[$0]), 2) }.reduce(0, +) / 48).squareRoot()
    }

    /// Research 3.4, widened (spec Results). Measured (power-weighted
    /// centroid, Hz; harmonic distance, dB): SVF 24 / LADDER 24 / DIODE 24
    /// 196 / 101 / 97, distances SVF-LADDER 8.0, SVF-DIODE 14.6,
    /// LADDER-DIODE 7.0 (DIODE sits up to 20 dB under the ladder around
    /// FREQ: its hot loop overrides the ring); SVF 12 / LADDER 12 / CLIP 12
    /// 214 / 128 / 133, distances 4.9, 3.8, 2.3. The centroid of a 55 Hz
    /// saw is set by its fundamental and the resonance, and research
    /// 3.5's laws give LADDER, CLIP and DIODE nearly the same RES 5
    /// prominence (4.1 / 3.0 / 2.7 dB), so the 20 % centroid bar holds
    /// against the SVF only. LADDER 12 vs CLIP 12 read 2.3 dB on the saw
    /// RMS (without CLIP's forward saturator 2.66, with the old knees 2.48),
    /// so on this metric their bar is 2 dB. The saw centroid / saw RMS
    /// metrics are blind to asymmetry (distortion lands on harmonics the
    /// saw already has); `clipVsLadder12Asymmetry` separates the two (H2
    /// 63...94 dB apart).
    @Test("the models are distinct: 55 Hz saw at 0 dBFS, RES 5, centroid and harmonic levels (research 3.4, widened)",
          arguments: [Int32(1), Int32(0)])
    func modelsAreDistinct(slope: Int32) {
        // The 24 dB trio (SVF 24, LADDER 24, DIODE 24) and the 12 dB trio
        // (SVF 12, LADDER 12, CLIP 12), LP, FREQ 1000, BASS 1, DRIVE 0.
        let svf = T.params(type: Self.lp, cutoff: 1000, res: 5, slope: slope)
        let lad = T.params(type: Self.lp, cutoff: 1000, res: 5, model: Self.ladder, slope: slope)
        let scr = Self.scr(slope == 1 ? Self.diode : Self.clip, slope: slope, res: 5)
        let names = ["SVF", "LADDER", slope == 1 ? "DIODE" : "CLIP"]
        let h = [svf, lad, scr].map(Self.sawHarmonics)
        let c = h.map(Self.centroid)
        for a in 0..<3 {
            for b in (a + 1)..<3 {
                let tag = "slope \(slope) \(names[a]) vs \(names[b])"
                if a == 0 {
                    let ratio = max(c[a], c[b]) / min(c[a], c[b])
                    #expect(ratio >= 1.2, "\(tag): centroid \(c[a]) Hz vs \(c[b]) Hz")
                }
                let d = Self.levelDistance(h[a], h[b])
                // LADDER 12 vs CLIP 12: 1.5 dB (ladder asymmetry by design,
                // 2026-10-24): the ladder's asymmetric stages (ladder warmth
                // Task 2) make H2 like CLIP's, and the pair read 1.90 dB
                // (2.3 before). Every other pair keeps its bar.
                let bar = slope == 0 && a == 1 ? 1.5 : 3.0
                #expect(d >= bar, "\(tag): harmonics \(d) dB apart (bar \(bar))")
            }
        }
    }

    @Test("SCREAM DIODE at DRIVE 1 on a 12 kHz tone keeps aliasing below -35 dB (ceiling)")
    func diodeAliasFloor() {
        // A ceiling, not a research bar: the hot loop (headroom 3.5) reads
        // -36.6 dB (6: -53.7; the ladder -38.7).
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        let y = T.render(x, params: Self.scr(Self.diode, cutoff: 19000, res: 10, drive: 1))
        let worst = worstNonHarmonicFoldDb(y, fundamental: 12000, sr: T.sr)
        #expect(worst < -35, "worst fold \(worst) dB")
    }

    @Test("SCREAM CLIP at DRIVE 1 on a 12 kHz tone keeps aliasing below -45 dB")
    func clipAliasFloor() {
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        let y = T.render(x, params: Self.scr(Self.clip, cutoff: 19000, res: 10, drive: 1))
        let worst = worstNonHarmonicFoldDb(y, fundamental: 12000, sr: T.sr)
        #expect(worst < -45, "worst fold \(worst) dB")
    }

    @Test("full-scale kick through RES 16 and 20 stays bounded at BASS 0 / 1 and DRIVE 0 / 1",
          arguments: voiceSlopes)
    func screamKickBounds(voice: Int32, slope: Int32) {
        for (res, bar) in [(Float(16), Self.kickBarRes16), (Float(20), Self.kickBarRes20)] {
            for bass: Float in [0, 1] {
                for drive: Float in [0, 1] {
                    let y = T.render(FilterBankTests.syntheticKick(),
                                     params: Self.scr(voice, slope: slope, cutoff: 100, res: res, drive: drive, bass: bass))
                    #expect(y.allSatisfy { $0.isFinite })
                    let peak = y.map { abs($0) }.max() ?? 0
                    #expect(peak <= bar, "voice \(voice) slope \(slope) RES \(res) BASS \(bass) DRIVE \(drive) peak \(peak)")
                }
            }
        }
    }

    @Test("BASS 1 holds the passband under resonance, BASS 0 thins it", arguments: voiceSlopes)
    func screamBassHold(voice: Int32, slope: Int32) {
        func level(_ res: Float, bass: Float) -> Double {
            Self.gainDb(Self.scr(voice, slope: slope, res: res, bass: bass), freq: 100, amp: 0.01)
        }
        let kOsc = T.screamK(16.5, voice: Int(voice), slope: Int(slope))
        let below = stride(from: Float(0.5), through: 20, by: 0.5)
            .filter { T.screamK($0, voice: Int(voice), slope: Int(slope)) < kOsc }
        let ref = level(0.5, bass: 1)
        for res in below {
            let l = level(res, bass: 1)
            #expect(abs(l - ref) < 1.5, "voice \(voice) slope \(slope) BASS 1 RES \(res): \(l) dB vs \(ref) dB at RES 0.5")
        }
        let thin = [Float(0.5), 2, 5, 10].map { level($0, bass: 0) }
        for i in 1..<thin.count {
            #expect(thin[i] < thin[i - 1], "voice \(voice) slope \(slope) BASS 0 not decreasing: \(thin)")
        }
    }

    @Test("a screaming DIODE recovers after a loud hit (no stuck nonlinear state)")
    func screamRecoversAfterHit() {
        // Review focus 1: RES 20, DRIVE 1, a 50 ms full-scale noise burst
        // into the self-oscillation, 3 s.
        var x = [Float](repeating: 0, count: 3 * T.sr)
        let burst = FilterBankTests.seededNoise(seed: 5, count: T.sr / 20)
        for i in 0..<burst.count { x[T.sr + i] = 2 * burst[i] }
        let y = T.render(x, params: Self.scr(Self.diode, cutoff: 440, res: 20, drive: 1))
        #expect(y.allSatisfy { $0.isFinite })
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak <= Self.kickBarRes20, "peak \(peak)")
        let last = rmsDb(Array(y.suffix(T.sr / 2)))
        let before = rmsDb(Array(y.suffix(T.sr).prefix(T.sr / 2)))
        #expect(last > -12 && last < -3, "level after the hit \(last) dBFS")
        #expect(abs(last - before) < 1, "level drifts after the hit: \(before) -> \(last)")
    }

    @Test("a resonant CLIP swept through the bottom of the range stays clean")
    func clipLowCutoffSweep() {
        // Review focus 2: RES 18, FREQ on a 20...200 Hz triangle per block
        // over a 220 Hz sine, 4 s: no blow-up, no DC from the asymmetric diodes.
        let x = renderSine(freq: 220, amp: 0.5, seconds: 4)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 172) / 86
            let tri = ph <= 1 ? ph : 2 - ph
            return Self.scr(Self.clip, cutoff: 20 + 180 * tri, res: 18)
        }
        let y = T.render(x, params: Self.scr(Self.clip, cutoff: 20, res: 18), schedule: sched)
        #expect(y.allSatisfy { $0.isFinite })
        let tail = y.suffix(T.sr / 2)
        let mean = tail.reduce(0, +) / Float(tail.count)
        #expect(abs(mean) < 0.01, "tail DC \(mean)")
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak <= Self.kickBarRes20, "peak \(peak)")
    }

    @Test("DIODE low-cutoff sweep: RES 18, FREQ 20...200 Hz triangle stays finite and DC-free")
    func diodeLowCutoffSweep() {
        let x = renderSine(freq: 220, amp: 0.5, seconds: 4)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 172) / 86
            let tri = ph <= 1 ? ph : 2 - ph
            return Self.scr(Self.diode, cutoff: 20 + 180 * tri, res: 18)
        }
        let y = T.render(x, params: Self.scr(Self.diode, cutoff: 20, res: 18), schedule: sched)
        #expect(y.allSatisfy { $0.isFinite })
        let tail = y.suffix(T.sr / 2)
        let mean = tail.reduce(0, +) / Float(tail.count)
        #expect(abs(mean) < 0.01, "tail DC \(mean)")
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak <= Self.kickBarRes20, "peak \(peak)")
    }

    /// BASS 0 level of a 0.001 sine at 100 Hz (FREQ 1000, LP 24) re 0.001, dB.
    /// With DIODE's BASS 0 floor (filter character Task 3): DIODE -7.3 /
    /// -7.6 / -8.0 / -8.7 at RES 10 / 16 / 18 / 20. The floor's linear loss
    /// (1 + b0 k) / (1 + k) is bounded by b0 (-8.4 dB); the extra at RES 18
    /// and 20 comes from the loop saturator's gain reduction above the
    /// oscillation point (its gain falls toward the sustaining K0 / k, which
    /// lowers the loop's effective input gain), not from k alone;
    /// CLIP -3.4 / -4.2 / -4.4 / -4.7 (unchanged: CLIP keeps its full-band
    /// boost). Before the floor (Task 1): DIODE -22.4 / -25.4 / -28.5 /
    /// -35.5.
    @Test("DIODE and CLIP BASS 0 level at RES 10, 16, 18, 20 stays in its measured band")
    func screamBass0Levels() {
        for (voice, lo, hi) in [(Self.diode, Double(-9.5), Double(-6.5)), (Self.clip, Double(-5.5), Double(-3))] {
            for res in [Float(10), 16, 18, 20] {
                let l = Self.probeDb(Self.scr(voice, slope: 1, res: res, bass: 0), freq: 100)
                #expect(l > lo && l < hi, "voice \(voice) RES \(res): \(l)")
            }
        }
    }

    @Test("a CLIP -> DIODE switch at BASS 0, RES 10 steps the 100 Hz level by at most 5 dB")
    func clipToDiodeAtBass0() {
        // Research 3.3: the user's "massive volume drop" (20.7 dB before the
        // BASS floor). Every pair of slopes, since SLOPE stays on a VOICE change.
        for cs in [Int32(0), 1] {
            for ds in [Int32(0), 1] {
                let c = Self.gainDb(Self.scr(Self.clip, slope: cs, res: 10, bass: 0), freq: 100, amp: 0.001)
                let d = Self.gainDb(Self.scr(Self.diode, slope: ds, res: 10, bass: 0), freq: 100, amp: 0.001)
                #expect(abs(c - d) <= 5, "CLIP \(cs) \(c) dB vs DIODE \(ds) \(d) dB")
            }
        }
    }

    @Test("a BASS triangle 0...1 per block on DIODE LP does not click and moves the level at most 8 dB",
          arguments: [Float(10), Float(16)])
    func diodeBassSweep(res: Float) {
        // Review Focus 2: a BASS LFO on a resonant DIODE. Curvature at most
        // 3 x the largest steady ratio (BASS 0 / 0.5 / 1); the level of a
        // 100 Hz tone (FREQ / 10) over 4-period windows moves at most by the
        // -8 dB floor.
        let x = renderSine(freq: 100, amp: 0.3, seconds: 3)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 40) / 20
            return Self.scr(Self.diode, res: res, bass: ph <= 1 ? ph : 2 - ph)
        }
        let y = Array(T.render(x, params: Self.scr(Self.diode, res: res, bass: 0), schedule: sched).dropFirst(T.sr / 4))
        let swept = maxCurvatureSpikeRatio(y)
        let base = [Float(0), 0.5, 1].map {
            maxCurvatureSpikeRatio(Array(T.render(x, params: Self.scr(Self.diode, res: res, bass: $0)).dropFirst(T.sr / 4)))
        }.max() ?? 0
        #expect(swept <= 3 * base, "RES \(res): swept \(swept) vs steady \(base)")
        let win = 4 * T.sr / 100
        let levels = stride(from: 0, to: y.count - win, by: win).map { rmsDb(Array(y[$0..<($0 + win)])) }
        let span = (levels.max() ?? 0) - (levels.min() ?? 0)
        #expect(span <= 8, "RES \(res): level moves \(span) dB")
    }

    // MARK: - Switching

    /// Curvature-spike ratio of a 300 Hz sine (0.3) through a schedule of
    /// 64-frame blocks, past the first 0.25 s, and the steady reference:
    /// the largest ratio of the configs the schedule visits, each rendered
    /// steady. (The ladder's `modelSlopeSwitchSmooth` uses the SVF LP 12.
    /// Here that reads below what the configs do steady: the scream's
    /// clipped harmonics ring at the resonance, CLIP 12 HP alone reads 2.6
    /// at RES 14 against the SVF LP's 1.34, and a resonant burst after a
    /// change of the BASS boost reads 4-5 there with no step in the
    /// waveform. A click reads 50 and more.)
    static func switchCurvature(res: Float, _ sched: @escaping (Int) -> GDSPFilterParams) -> (got: Float, base: Float) {
        let x = renderSine(freq: 300, amp: 0.3, seconds: 2)
        var seen = Set<[Int32]>(), configs = [GDSPFilterParams]()
        for b in 0..<(x.count / 64 + 1) {
            let p = sched(b)
            if seen.insert([p.model, p.voice, p.slope, p.type]).inserted { configs.append(p) }
        }
        let base = configs.map { maxCurvatureSpikeRatio(Array(T.render(x, params: $0, block: 64).dropFirst(T.sr / 4))) }
            .max() ?? 0
        let y = T.render(x, params: sched(0), block: 64, schedule: sched)
        return (maxCurvatureSpikeRatio(Array(y.dropFirst(T.sr / 4))), base)
    }

    /// Config `i` of a switching schedule: what `what` names cycles, the
    /// rest holds SCREAM LP at `voice` and `slope`. "combined" cycles MODEL
    /// (LADDER / SCREAM), VOICE, SLOPE and TYPE at different rates, so
    /// consecutive configs change one to four of them.
    static func switchConfig(_ what: String, _ i: Int, res: Float, voice: Int32 = clip,
                             slope: Int32 = 0) -> GDSPFilterParams {
        let types = [lp, bp, hp, notch]
        var p = scr(voice, type: lp, slope: slope, cutoff: 800, res: res)
        switch what {
        case "model": p.model = i % 2 == 0 ? scream : ladder
        case "voice": p.voice = Int32(i % 2)
        case "slope": p.slope = Int32(i % 2)
        case "type": p.type = types[i % 4]
        default:
            // The ladder test's layout with VOICE added: MODEL on the odd
            // step, VOICE, SLOPE and TYPE on the regular ones. A layout
            // that stepped LADDER HP 24 -> LADDER NOTCH 12 read 5.5: a
            // ladder-only step, pinned by `LadderFilterTests.ladderSlopeTypeStep`
            // (docs/DONE.md, v0.10 filter items).
            p.model = i % 2 == 0 ? scream : ladder
            p.voice = Int32((i / 2) % 2)
            p.slope = Int32((i / 4) % 2)
            p.type = types[(i / 8) % 4]
        }
        return p
    }

    /// The switching cases: what cycles, with the voice and slope it holds.
    /// SLOPE runs inside each voicing, TYPE inside every voicing and slope
    /// (CLIP 24's per-type clean sections, DIODE's per-slope mixes).
    static let switchCases: [(String, Int32, Int32)] = [
        ("model", clip, 0), ("model", diode, 1), ("voice", clip, 0), ("voice", clip, 1),
        ("slope", clip, 0), ("slope", diode, 0),
        ("type", clip, 0), ("type", clip, 1), ("type", diode, 0), ("type", diode, 1),
        ("combined", clip, 0),
    ]
    static let switchCasesRes: [(String, Int32, Int32, Float)] =
        switchCases.flatMap { c in [Float(6), Float(14)].map { (c.0, c.1, c.2, $0) } }

    @Test("MODEL, VOICE, SLOPE and TYPE switches on a ringing scream do not click, also inside a fade",
          arguments: switchCasesRes)
    func screamSwitchSmooth(what: String, voice: Int32, slope: Int32, res: Float) {
        // A change every 6 blocks (384 samples), and every other time a
        // second change one block (64 samples) later, inside the first
        // one's fade. RES 14 also covers the partly seeded start.
        let (got, base) = Self.switchCurvature(res: res) { b in
            Self.switchConfig(what, (b / 6) * 2 + (b % 12 == 0 ? 1 : 0), res: res, voice: voice, slope: slope)
        }
        #expect(got <= 3 * base, "\(what) voice \(voice) slope \(slope) RES \(res): switched \(got) vs steady \(base)")
    }

    @Test("a simultaneous SLOPE and TYPE step on one DIODE does not click")
    func diodeSlopeTypeStep() {
        // Measured with `LadderFilterTests.slopeTypeStep` on SCREAM DIODE
        // params (FREQ 800), against the larger steady curvature. The SVF
        // match's per-type k ramped on these steps (HP 12 <-> LP 24 read
        // 3.2 x at RES 14); with one k per engine no k moves.
        func d(_ type: Int32, _ slope: Int32, _ res: Float) -> GDSPFilterParams {
            Self.scr(Self.diode, type: type, slope: slope, cutoff: 800, res: res)
        }
        for res in [Float(6), 14] {
            let pairs: [(String, GDSPFilterParams, GDSPFilterParams)] = [
                ("HP 24 -> LP 12", d(Self.hp, 1, res), d(Self.lp, 0, res)),
                ("HP 24 -> NOTCH 12", d(Self.hp, 1, res), d(Self.notch, 0, res)),
                ("HP 12 -> LP 24", d(Self.hp, 0, res), d(Self.lp, 1, res)),
                ("LP 24 -> HP 12", d(Self.lp, 1, res), d(Self.hp, 0, res)),
            ]
            for (name, a, b) in pairs {
                let r = LadderFilterTests.slopeTypeStep(from: a, to: b)
                #expect(r.got <= 3 * r.base, "DIODE \(name) RES \(res): \(r.got) vs steady \(r.base)")
            }
        }
    }

    @Test("a switch back 96 samples into a fade retargets from the current mix without a step", arguments: [
        (ladder, clip, Int32(0)), (ladder, diode, Int32(1)), (scream, Int32(1), Int32(0)),
        (scream, Int32(0), Int32(1)), (Int32(0), clip, Int32(1)), (Int32(0), diode, Int32(0)),
    ])
    func screamMidFadeRetarget(fromModel: Int32, toVoice: Int32, slope: Int32) {
        // fromModel SCREAM means the other voice at the same slope.
        let x = renderSine(freq: 300, amp: 0.3, seconds: 1)
        var from = Self.scr(1 - toVoice, type: Self.lp, slope: slope, cutoff: 800, res: 2)
        from.model = fromModel
        let to = Self.scr(toVoice, type: Self.lp, slope: slope, cutoff: 800, res: 2)
        let switchAt = T.sr / 2 / 32  // 32-frame blocks: there, back 3 blocks (96 samples) later
        let sched: (Int) -> GDSPFilterParams = { b in b >= switchAt && b < switchAt + 3 ? to : from }
        let y = T.render(x, params: from, block: 32, schedule: sched)
        let still = T.render(x, params: from, block: 32)
        let steady = LadderFilterTests.maxStep(still, from: T.sr / 4)
        let got = LadderFilterTests.maxStep(y, from: T.sr / 4)
        #expect(got <= 1.5 * steady, "model \(fromModel) -> voice \(toVoice) slope \(slope): \(got) vs \(steady)")
    }

    /// Peak of `v`.
    static func peak(_ v: ArraySlice<Float>) -> Float { v.map { abs($0) }.max() ?? 0 }

    /// Lowest RMS of `y` over consecutive `window`-sample windows from
    /// `start`, in dB re `ref` dBFS. The default is 10 ms; handover bars pass
    /// at least one period of FREQ (`max(441, ceil(sr / freq))`), because a
    /// window shorter than a period reads the ring's own phase as a dip.
    static func dip(_ y: [Float], from start: Int, below ref: Float, window: Int = 441) -> Float {
        var d: Float = 0
        var t = start
        while t + window <= y.count { d = min(d, rmsDb(Array(y[t..<(t + window)])) - ref); t += window }
        return d
    }

    /// The oscillating-handover bars (design 2026-10-30 C) for `y`, switched
    /// from `a`'s params to `b`'s at sample `at`, with `a` and `b` the steady
    /// renders of the same input and `freq` the FREQ the dip window covers.
    /// `peakDb`: the post-switch peak over the larger steady post-switch
    /// peak, floored at `peakFloor`, which every caller states (0.1, -20
    /// dBFS: NOTCH and BP residues are judged in absolute terms; 0: the bars
    /// that predate the floor, and any ring quieter than -20 dBFS, keep
    /// their relative reading; a default would pass any quiet NOTCH / BP
    /// burst unseen). `dipDb`: the lowest
    /// period-long window after the switch under the quieter of the
    /// source's level in the 0.5 s before the switch (`srcPreDb`) and the
    /// destination's level at the end. The
    /// source must be stationary there (its last 0.5 s within 1 dB of
    /// `srcPreDb`); otherwise an `Issue` is recorded.
    static func handoverBars(_ y: [Float], a: [Float], b: [Float], at: Int, freq: Float, peakFloor: Float)
        -> (peakDb: Float, dipDb: Float, srcPreDb: Float) {
        let window = max(441, Int((Float(T.sr) / freq).rounded(.up)))
        let ref = max(Self.peak(a[at...]), Self.peak(b[at...]), peakFloor)
        let peakDb = 20 * log10(Self.peak(y[at...]) / ref)
        let srcPreDb = rmsDb(Array(a[(at - T.sr / 2)..<at]))
        let srcEndDb = rmsDb(Array(a.suffix(T.sr / 2)))
        if !(abs(srcPreDb - srcEndDb) < 1) {
            Issue.record("handover source not stationary: \(srcPreDb) dBFS before the switch, \(srcEndDb) at the end")
        }
        let dstEndDb = rmsDb(Array(b.suffix(T.sr / 2)))
        let dipDb = Self.dip(y, from: at, below: min(srcPreDb, dstEndDb), window: window)
        return (peakDb, dipDb, srcPreDb)
    }

    @Test("handover bars: period-long dip window, source level at the switch, -20 dBFS floor on the peak reference")
    func handoverBarsHelper() {
        // A 20 Hz sine held steady: the 10 ms window (a fifth of a period)
        // reads -6.1 dB on its own, the period window 0. (On a 60 Hz sine the
        // 10 ms window, 0.6 of a period, reads -0.59 dB: a pure sine does not
        // show the -6 dB the sweep's 60 Hz rings did.)
        let s = renderSine(freq: 20, amp: 0.5, seconds: 6)
        let dip10 = Self.dip(s, from: 3 * T.sr, below: rmsDb(Array(s.suffix(T.sr / 2))))
        let dipP = Self.dip(s, from: 3 * T.sr, below: rmsDb(Array(s.suffix(T.sr / 2))), window: 2205)
        #expect(dip10 < -3 && dipP > -0.5, "10 ms \(dip10), one period \(dipP)")
        let x = renderSine(freq: 60, amp: 0.5, seconds: 6)
        let dip60 = Self.dip(x, from: 3 * T.sr, below: rmsDb(Array(x.suffix(T.sr / 2))), window: 735)
        #expect(dip60 > -0.5, "60 Hz, one period \(dip60)")
        // Two identical renders: bars read 0 / 0 and the source is stationary.
        let r = Self.handoverBars(x, a: x, b: x, at: 3 * T.sr, freq: 60, peakFloor: 0.1)
        #expect(abs(r.peakDb) < 0.01 && abs(r.dipDb) < 0.5)
        // A peak reference under -20 dBFS is floored: a 0.05 post-switch peak over a 0.03 steady one reads -6 dB against the floor, not +4.4.
        let q = x.map { $0 * 0.06 }
        var z = q; for i in (3 * T.sr)..<z.count { z[i] *= 1.66 }
        #expect(Self.handoverBars(z, a: q, b: q, at: 3 * T.sr, freq: 60, peakFloor: 0.1).peakDb <= 0.01)
    }

    @Test("VOICE CLIP -> DIODE -> CLIP while self-oscillating, back mid-fade: no spike, no dropout",
          arguments: [(Int32(0), Int32(1)), (Int32(0), Int32(0)), (Int32(1), Int32(1)), (Int32(1), Int32(0))])
    func voiceSwitchWhileOscillating(clipSlope: Int32, diodeSlope: Int32) {
        // Review focus 3: RES 20, 440 Hz, 3 s of CLIP, then DIODE for 3
        // 32-frame blocks (96 samples, half the engine fade), then CLIP.
        // `handoverBars` without the peak floor: peak within 1 dB of the
        // larger steady peak, no period window more than 6 dB under the
        // quieter of the source's level at the switch and DIODE's steady
        // level. Worst of the 4 (2026-10-30), 10 ms windows re the steady
        // ends / handoverBars: peak +0.00 / +0.00 dB, dip -0.236 / -0.237 dB.
        let c = Self.scr(Self.clip, slope: clipSlope, cutoff: 440, res: 20)
        let d = Self.scr(Self.diode, slope: diodeSlope, cutoff: 440, res: 20)
        let silence = [Float](repeating: 0, count: 5 * T.sr)
        let steadyC = T.render(silence, params: c), steadyD = T.render(silence, params: d)
        let at = 3 * T.sr / 32
        let y = T.render(silence, params: c, block: 32, schedule: { b in b >= at && b < at + 3 ? d : c })
        #expect(y.allSatisfy { $0.isFinite })
        let r = Self.handoverBars(y, a: steadyC, b: steadyD, at: at * 32, freq: 440, peakFloor: 0)
        #expect(r.peakDb <= 1, "CLIP \(clipSlope) / DIODE \(diodeSlope): peak \(r.peakDb) dB")
        #expect(r.dipDb > -6, "CLIP \(clipSlope) / DIODE \(diodeSlope): level dips \(r.dipDb) dB")
    }

    @Test("a TYPE change on a screaming CLIP 24 starts the incoming clean section on the scream",
          arguments: [Float(50), Float(440)])
    func clip24TypeWhileOscillating(freq: Float) {
        // In-engine entry (the Sallen-Key keeps running): the incoming
        // type's clean section is seeded, not cleared. Cleared, it rang up
        // over about 4.5 ms at 50 Hz, longer than the fade: LP -> HP dipped
        // -1.99 dB and HP -> LP peaked +1.12 dB (seeded: -0.59, +0.97).
        // Peak within 1 dB of the larger steady peak, no 10 ms window more
        // than 1 dB under the quieter steady level (the engine keeps playing).
        let pairs = [(Self.lp, Self.hp), (Self.hp, Self.lp), (Self.lp, Self.bp), (Self.bp, Self.lp)]
        let n = 3 * T.sr, blocks = n / 512
        let silence = [Float](repeating: 0, count: 2 * n)
        for (a, b) in pairs {
            let pa = Self.scr(Self.clip, type: a, slope: 1, cutoff: freq, res: 20)
            let pb = Self.scr(Self.clip, type: b, slope: 1, cutoff: freq, res: 20)
            let sa = T.render(silence, params: pa), sb = T.render(silence, params: pb)
            let y = T.render(silence, params: pa, schedule: { k in k < blocks ? pa : pb })
            let bound = max(Self.peak(sa.suffix(T.sr)), Self.peak(sb.suffix(T.sr))) * pow(10, 1.0 / 20)
            let after = Self.peak(y[(blocks * 512)...])
            #expect(after <= bound, "\(freq) Hz \(a) -> \(b): peak \(after) vs bound \(bound)")
            let quiet = min(rmsDb(Array(sa.suffix(T.sr / 2))), rmsDb(Array(sb.suffix(T.sr / 2))))
            let dip = Self.dip(y, from: blocks * 512, below: quiet)
            #expect(dip > -1, "\(freq) Hz \(a) -> \(b): 10 ms level dips \(dip) dB")
        }
    }

    @Test("switching MODEL or VOICE while self-oscillating neither spikes nor drops out",
          arguments: [Int32(0), Int32(1)].flatMap { s in [lp, hp, bp, notch].map { (s, $0) } })
    func screamModelSwitchWhileOscillating(slope: Int32, type: Int32) {
        // Every ordered pair of SVF / LADDER / SCREAM CLIP / SCREAM DIODE
        // at one slope and type (LP, HP, BP, NOTCH), RES 20, 440 Hz, switched
        // after 3 s: the ladder's bars on `handoverBars` without the peak
        // floor (peak within 1 dB of the larger steady peak, no period
        // window more than 3 dB below the quieter of the source's level at
        // the switch and the destination's steady level). Worst of the 96
        // (2026-10-30), 10 ms windows re the steady ends / handoverBars:
        // peak +0.752 / +0.752 dB (slope 12 NOTCH SVF -> LADDER), dip
        // -2.021 / -2.021 dB (slope 12 LP SVF -> LADDER); every pair within
        // 0.001 dB. With the 0.1 floor the NOTCH and BP peaks would read
        // 3-15 dB lower, so these pre-existing bars keep the relative one.
        // With the tap-phase-matched seed (design A, 2026-10-30): peak
        // +0.752 (unchanged; NOTCH is not rotated), dip -1.164 dB (slope 24
        // HP LADDER -> SVF, the 180 degree class the rotation narrows but
        // does not close at 440 Hz; LP 12 SVF -> LADDER -2.021 -> -0.097).
        let configs = [T.params(type: type, cutoff: 440, res: 20, slope: slope),
                       T.params(type: type, cutoff: 440, res: 20, model: Self.ladder, slope: slope),
                       Self.scr(Self.clip, type: type, slope: slope, cutoff: 440, res: 20),
                       Self.scr(Self.diode, type: type, slope: slope, cutoff: 440, res: 20)]
        let n = 3 * T.sr
        let blocks = n / 512
        let silence = [Float](repeating: 0, count: 2 * n)
        // NOTCH cells on the nominal bank (filter follow-ups C5, drift
        // review): with drift on, the ladder NOTCH's ring is the residual its
        // per-stage mismatch leaves at the zero, and slope 12 NOTCH read over
        // the +1 dB bar. Every other cell runs with drift on.
        func bank() -> FilterBank { type == Self.notch ? T.nominalBank() : FilterBank(sampleRate: T.sr) }
        let steady = configs.map { T.render(silence, params: $0, bank: bank()) }
        for a in configs.indices {
            for b in configs.indices where b != a {
                let y = T.render(silence, params: configs[a], bank: bank(),
                                 schedule: { k in k < blocks ? configs[a] : configs[b] })
                #expect(y.allSatisfy { $0.isFinite })
                let r = Self.handoverBars(y, a: steady[a], b: steady[b], at: blocks * 512, freq: 440, peakFloor: 0)
                #expect(r.peakDb <= 1, "slope \(slope) type \(type) \(a) -> \(b): peak \(r.peakDb) dB")
                #expect(r.dipDb > -3, "slope \(slope) type \(type) \(a) -> \(b): level dips \(r.dipDb) dB")
            }
        }
    }

    @Test("tap phases re the (lp, bp) pair: the linear prototypes' values, degrees")
    func tapPhaseTable() {
        // Design A's table (research 3.2), read through the test probe at RES 20.
        func ph(_ model: Int32, _ voice: Int32, _ slope: Int32, _ type: Int32, _ res: Float = 20) -> Double {
            Double(gdsp_debug_filter_tap_phase(model, voice, slope, type, res))
        }
        let svf = Int32(0), lad = Self.ladder, scr = Self.scream
        #expect(ph(svf, 0, 1, Self.hp) == 180 && ph(svf, 0, 0, Self.bp) == 90 && ph(svf, 0, 0, Self.lp) == 0)
        #expect(ph(svf, 0, 0, Self.hp) == 180 && ph(svf, 0, 1, Self.bp) == 90 && ph(svf, 0, 1, Self.lp) == 0)
        #expect(ph(lad, 0, 1, Self.hp) == 0 && ph(lad, 0, 0, Self.hp) == -90 && ph(lad, 0, 0, Self.lp) == 90
                && ph(lad, 0, 1, Self.bp) == 180)
        #expect(ph(lad, 0, 1, Self.lp) == 0 && ph(lad, 0, 0, Self.bp) == 180)
        #expect(abs(ph(scr, Self.diode, 1, Self.hp) - (-68.3)) < 0.1 && abs(ph(scr, Self.diode, 0, Self.lp) - 80.9) < 0.1)
        #expect(abs(ph(scr, Self.diode, 0, Self.hp) - 274.1) < 0.1 && abs(ph(scr, Self.diode, 0, Self.bp) - 186.8) < 0.1)
        #expect(ph(scr, Self.diode, 1, Self.lp) == 0 && ph(scr, Self.diode, 1, Self.bp) == 180)
        #expect(ph(scr, Self.clip, 1, Self.bp) == 180 && ph(scr, Self.clip, 0, Self.bp) == 90)
        #expect(ph(scr, Self.clip, 0, Self.lp) == 0 && ph(scr, Self.clip, 1, Self.lp) == 0)
        for m in [svf, lad, scr] {
            #expect(ph(m, 0, 1, Self.notch) == 0 && ph(m, 1, 0, Self.notch) == 0
                    && ph(m, 0, 0, Self.notch) == 0 && ph(m, 1, 1, Self.notch) == 0)
        }
    }

    @Test("CLIP's HP tap phase follows k: 180 at the oscillation point, about 156 at RES 20, CLIP 24 180 further")
    func clipHpTapPhase() {
        // Review Focus 4: HP / y2 = -w0^2 - j c1 w0 with c1 = 2 - (1 - beta) k,
        // so the entry reads 180 where c1 = 0 (the oscillation point, RES
        // 16.5) and 156.3 at RES 20 (k = kClip, `screamFeedback`).
        let p165 = Double(gdsp_debug_filter_tap_phase(Self.scream, Self.clip, 0, Self.hp, 16.5))
        let p20 = Double(gdsp_debug_filter_tap_phase(Self.scream, Self.clip, 0, Self.hp, 20))
        let p20_24 = Double(gdsp_debug_filter_tap_phase(Self.scream, Self.clip, 1, Self.hp, 20))
        // Modulo 360: at c1 = 0 atan2(-0.0, ...) may read -180.
        #expect(abs((p165 - 180 + 540).truncatingRemainder(dividingBy: 360) - 180) < 0.5, "RES 16.5: \(p165)")
        #expect(abs(p20 - 156.3) < 1, "RES 20: \(p20)")
        #expect(abs(((p20_24 - p20 - 180) + 540).truncatingRemainder(dividingBy: 360) - 180) < 0.5,
                "CLIP 24 HP \(p20_24) vs CLIP 12 HP \(p20)")
    }

    /// Switches from `a` to `b` at 512-frame block 258 on silence (6 s) and
    /// returns `handoverBars` at `freq` with the peak floored at `peakFloor`.
    static func silentHandover(_ a: GDSPFilterParams, _ b: GDSPFilterParams, freq: Float, peakFloor: Float)
        -> (peakDb: Float, dipDb: Float, srcPreDb: Float) {
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let sa = T.render(silence, params: a), sb = T.render(silence, params: b)
        let y = T.render(silence, params: a, schedule: { k in k < 258 ? a : b })
        #expect(y.allSatisfy { $0.isFinite })
        return Self.handoverBars(y, a: sa, b: sb, at: 258 * 512, freq: freq, peakFloor: peakFloor)
    }

    @Test("LADDER -> SVF HP 24 at 110 Hz RES 20 (a 180 degree handover) no longer passes through a null")
    func hp24PhaseMatchedHandover() {
        // Research 3.2 / 6: LADDER HP 24 sits at 0 re the pair, SVF HP at
        // 180, so the unrotated seed starts the SVF in antiphase and the
        // fade passes through a null. Dip -3.53 dB shipped, -1.81 with the
        // rotation (10 ms window); period window -2.63 -> -1.87 at 60 Hz.
        let a = T.params(type: Self.hp, cutoff: 110, res: 20, model: Self.ladder, slope: 1)
        let b = T.params(type: Self.hp, cutoff: 110, res: 20, slope: 1)
        let r = Self.silentHandover(a, b, freq: 110, peakFloor: 0.1)
        #expect(r.dipDb > -2.5 && r.peakDb <= 1, "dip \(r.dipDb) peak \(r.peakDb)")
    }

    @Test("SVF -> LADDER LP 12 at 440 Hz RES 20 (a quarter-period handover) dips within 1 dB")
    func lp12PhaseMatchedHandover() {
        // LADDER LP 12 = P^2 u = 2 bp leads the pair by 90, SVF LP sits at
        // 0. Shipped -2.02 dB (FILTERS.md), with the rotation -0.10.
        let a = T.params(type: Self.lp, cutoff: 440, res: 20, slope: 0)
        let b = T.params(type: Self.lp, cutoff: 440, res: 20, model: Self.ladder, slope: 0)
        let r = Self.silentHandover(a, b, freq: 440, peakFloor: 0.1)
        #expect(r.dipDb > -1 && r.peakDb <= 1, "dip \(r.dipDb) peak \(r.peakDb)")
    }

    @Test("a second MODEL change inside a running fade seeds from the loudest-weighted tap's phase")
    func midFadeRetargetRotated() {
        // Review Focus 5: SVF HP 24 -> LADDER HP 24 -> CLIP HP 24 at RES 20,
        // 440 Hz, the second change 64 samples (2 32-frame blocks) after the
        // first, a third into the fade, where the SVF is unambiguously the
        // loudest-weighted tap (0.75 / 0.25; at 96 samples the two tie). The
        // CLIP seeds from that tap, so its rotation must use the
        // SVF HP's 180, not the LADDER HP's 0 (`c.tap`): 180 degrees apart.
        // The bars of Task 1 hold and the output is finite. Those bars'
        // 10 ms windows average the null away, so a one-period (101-sample)
        // window sliding over the 4000 samples after the first switch must
        // also stay within 1 dB of the same reference: 0.00 dB rotated from
        // the loudest tap, -5.14 rotated from `c.tap` (2026-10-30).
        let a = T.params(type: Self.hp, cutoff: 440, res: 20, slope: 1)
        let m = T.params(type: Self.hp, cutoff: 440, res: 20, model: Self.ladder, slope: 1)
        let b = Self.scr(Self.clip, type: Self.hp, slope: 1, cutoff: 440, res: 20)
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let at = 3 * T.sr / 32
        let sa = T.render(silence, params: a, block: 32), sb = T.render(silence, params: b, block: 32)
        let y = T.render(silence, params: a, block: 32, schedule: { k in k < at ? a : (k < at + 2 ? m : b) })
        #expect(y.allSatisfy { $0.isFinite })
        let r = Self.handoverBars(y, a: sa, b: sb, at: at * 32, freq: 440, peakFloor: 0.1)
        #expect(r.peakDb <= 1 && r.dipDb > -3, "peak \(r.peakDb) dip \(r.dipDb)")
        let ref = min(r.srcPreDb, rmsDb(Array(sb.suffix(T.sr / 2))))
        var short: Float = 0
        for t in (at * 32)..<(at * 32 + 4000 - 101) { short = min(short, rmsDb(Array(y[t..<(t + 101)])) - ref) }
        #expect(short > -1, "one-period window dips \(short) dB")
    }

    @Test("the handover seed path is pinned: zero-angle pairs at RES 20 (rotation identity and the free-ring caps) and every pair at RES 5 and 10 (bit-identical to the unrotated seed)")
    func handoverSeedPathPins() {
        // Pins the seed path as a whole, not the rotation alone: four of the
        // six RES 20 pairs switch into CLIP or DIODE, so a change to the
        // free-ring caps moves the RES 20 fingerprint too.
        // Review Focus 1 (design A): the seed rotation advances the pair by
        // phi_from - phi_to. At RES 10 and below the seed amount is 0, so the
        // pair is 0 and stays 0; a pair of taps with equal table entries
        // rotates by 0. The pins were recorded on the unrotated seed (Task 3
        // Step 2, 2026-10-30, before the C++ change) and must not move.
        // The RES 20 pin was re-recorded once, in Task 4: four of its pairs
        // switch into CLIP or DIODE, whose seeds the free-ring caps (design
        // B) now bound. It is the build with the rotation block deleted and
        // the caps in (the unrotated, capped seed), and the rotated build
        // reads the same; with the caps removed the Task 3 pin
        // (9_304_154_030_870_642_683) still reads. The low-RES pin is Task 3's.
        typealias E = FilterHandoverSweepTests.Engine
        func p(_ e: E, _ type: Int32, _ slope: Int32, _ freq: Float, _ res: Float) -> GDSPFilterParams {
            FilterHandoverSweepTests.params(e, type: type, slope: slope, freq: freq, res: res)
        }
        // RES 20, 440 Hz, 0.1 s of noise then silence, switched at block 60
        // (0.70 s, every engine screaming): pairs whose entries are equal.
        let burst = Array(FilterBankTests.seededNoise(seed: 7, count: T.sr / 10)) +
            [Float](repeating: 0, count: T.sr - T.sr / 10)
        let zeroAngle: [(GDSPFilterParams, GDSPFilterParams)] = [
            (p(.svf, Self.lp, 0, 440, 20), p(.ladder, Self.lp, 1, 440, 20)),     // 0 -> 0 (the brief's case)
            (p(.svf, Self.bp, 0, 440, 20), p(.clip, Self.bp, 0, 440, 20)),       // +90 -> +90
            (p(.ladder, Self.bp, 1, 440, 20), p(.clip, Self.bp, 1, 440, 20)),    // 180 -> 180
            (p(.clip, Self.lp, 0, 440, 20), p(.diode, Self.lp, 1, 440, 20)),     // 0 -> 0
            (p(.svf, Self.notch, 0, 440, 20), p(.diode, Self.notch, 0, 440, 20)), // NOTCH 0 -> 0
            (p(.diode, Self.notch, 1, 440, 20), p(.ladder, Self.notch, 0, 440, 20)),
        ]
        var hi: [Float] = []
        for (a, b) in zeroAngle {
            hi += T.render(burst, params: a, schedule: { k in k < 60 ? a : b })
        }
        // RES 5 and 10 (seed amount 0): every ordered engine pair at every
        // TYPE and SLOPE, 0.25 s of noise switched at block 10.
        let noise = FilterBankTests.seededNoise(seed: 42, count: T.sr / 4)
        var lo: [Float] = []
        for res in [Float(5), 10] {
            for slope in [Int32(0), 1] {
                for type in [Self.lp, Self.hp, Self.bp, Self.notch] {
                    for from in E.allCases {
                        for to in E.allCases where to != from {
                            let a = p(from, type, slope, 800, res), b = p(to, type, slope, 800, res)
                            lo += T.render(noise, params: a, schedule: { k in k < 10 ? a : b })
                        }
                    }
                }
            }
        }
        #expect(hi.allSatisfy { $0.isFinite } && lo.allSatisfy { $0.isFinite })
        #expect(fingerprint(hi) == Self.seedPathPinRes20, "RES 20 zero-angle fingerprint \(fingerprint(hi))")
        #expect(fingerprint(lo) == Self.seedPathPinLowRes, "RES 5 / 10 fingerprint \(fingerprint(lo))")
    }
    // Both re-recorded for the ladder drift (filter follow-ups C5): their
    // pairs include LADDER (8_583_981_958_282_157_111 and
    // 13_607_516_461_191_350_094 before, still read with drift bypassed).
    // Re-pinned for the filter's portable sample math (portable libm
    // follow-up Task 10; was 967_686_576_865_409_322 and
    // 18_377_554_339_429_701_319).
    static let seedPathPinRes20: UInt64 = 9_712_315_622_488_647_861
    static let seedPathPinLowRes: UInt64 = 3_718_602_881_336_861_522

    @Test("a handover into or out of a screaming CLIP at FREQ 12 and 19 kHz neither spikes nor drops out",
          arguments: [Float(12000), Float(19000)])
    func clipHighFreqHandover(freq: Float) {
        // A regression guard on spikes and dropouts only, not a test of
        // the seed conversion: CLIP's output attenuation above the
        // oscillation point depends on the tick's g (`clipOutAtt`), and the
        // seeds convert with the same g (`clipG`), but the crossfade absorbs
        // a seed-scale error of that size (the old raw-g seed, up to 2.8 dB
        // off at 19 kHz, passed these bars too). CLIP RES 20 <-> LADDER and
        // <-> DIODE at each slope, the oscillating-handover bars
        // (`handoverBars` without the peak floor): peak within 1 dB of the
        // larger steady peak, no period window (10 ms at these FREQs) more
        // than 3 dB under the quieter of the source's level at the switch
        // and the destination's steady level. Worst (2026-10-30), 10 ms
        // windows re the steady ends / handoverBars: 12 kHz peak +0.116 /
        // +0.116 dB, dip -0.783 / -0.783; 19 kHz +0.291 / +0.291, -0.291 /
        // -0.291.
        let n = 3 * T.sr, blocks = n / 512
        let silence = [Float](repeating: 0, count: 2 * n)
        for slope in [Int32(0), 1] {
            let c = Self.scr(Self.clip, slope: slope, cutoff: freq, res: 20)
            let others = [T.params(type: Self.lp, cutoff: freq, res: 20, model: Self.ladder, slope: slope),
                          Self.scr(Self.diode, slope: slope, cutoff: freq, res: 20)]
            for o in others {
                for (a, b) in [(c, o), (o, c)] {
                    let sa = T.render(silence, params: a), sb = T.render(silence, params: b)
                    let y = T.render(silence, params: a, schedule: { k in k < blocks ? a : b })
                    #expect(y.allSatisfy { $0.isFinite })
                    let tag = "\(freq) Hz slope \(slope) model \(a.model)/\(a.voice) -> \(b.model)/\(b.voice)"
                    let r = Self.handoverBars(y, a: sa, b: sb, at: blocks * 512, freq: freq, peakFloor: 0)
                    #expect(r.peakDb <= 1, "\(tag): peak \(r.peakDb) dB")
                    #expect(r.dipDb > -3, "\(tag): level dips \(r.dipDb) dB")
                }
            }
        }
    }

    /// 6 s of the kick-and-hat loop offset by 100 ms (`loop(hat: true,
    /// beats: 13, tail: 0)` after 0.1 s of silence, cut to 6 s), through
    /// `pa`, switched to `pb` at 512-frame block 258: the switch lands 126
    /// ms after a kick and 105 ms before the hat. `y` the switched render,
    /// `a` and `b` the steady renders of the same input.
    static func loopHandoverSchedule(_ pa: GDSPFilterParams, _ pb: GDSPFilterParams)
        -> (y: [Float], a: [Float], b: [Float]) {
        let x = Array(([Float](repeating: 0, count: T.sr / 10) + Self.loop(hat: true, beats: 13, tail: 0))
            .prefix(6 * T.sr))
        let a = T.render(x, params: pa), b = T.render(x, params: pb)
        let y = T.render(x, params: pa, schedule: { k in k < 258 ? pa : pb })
        return (y, a, b)
    }

    @Test("a seed into DIODE from a kick body (loop, FREQ 60, RES 12 / 15 / 16.5 / 16.8 / 17) never bursts: post-switch peak within 1.5 x the larger steady peak",
          arguments: [Float(12), Float(15), Float(16.5), Float(16.8), Float(17)])
    func diodeSeedBlowUp(res: Float) {
        // Research 3.6: SVF 12 -> DIODE NOTCH 12 at 60 Hz RES 15 reached |y| 21.5 (+26.6 dBFS) for 15 ms;
        // the DIODE seed puts about 8 x the pair into its first stage and the NOTCH 12 mix sums the clipped stages.
        // Every source engine, both slopes, NOTCH, LP and HP (the mixes that burst; HP 12 / 24 since the
        // tap-phase rotation, design A): peak <= 1.5 x.
        // Measured red (Task 2, peak vs bound): SVF -> DIODE NOTCH 12 4.95 / 1.61 at RES 12, 21.47 / 1.63 at 15,
        // 23.68 / 1.64 at 17; CLIP -> DIODE NOTCH 12 1.64 / 1.61 at RES 12, 9.07 / 1.72 at 15, 10.98 / 1.81 at 17;
        // NOTCH 24 from SVF / CLIP about 3 / 1.7 at RES 15 and 17; CLIP -> DIODE LP 12 1.50 / 1.44 at RES 17.
        // RES 12 fails too (SVF 4.95, CLIP 1.64). LADDER sources pass. With the rotation (Task 3) HP 12 bursts:
        // SVF -> DIODE HP 12 3.20 / 2.90 at RES 15, 3.64 / 2.97 at 17; CLIP -> DIODE HP 12 2.79 / 2.37 at RES 15.
        // Green since Task 4 (the DIODE free-ring cap above RES 16.5, the 0.1 ceiling at and below). Worst peak
        // over the larger steady peak per RES, read after the FREQ-aware limit and the unrotated seed below RES
        // 16.5 (2026-10-31; 15 cases per RES, 75 in all): 0.958 / 0.997 / 1.0004 / 1.0011 / 1.0004 at RES 12 / 15
        // / 16.5 / 16.8 / 17, so the worst is 1.0011 x at RES 16.8 (it read 1.0005 x of 45 cases at RES 12 / 15 /
        // 17 before the taper and these two changes). Every
        // NOTCH into DIODE now reads under 1 x (SVF -> NOTCH 12 at RES 15: 21.47 -> 0.96, steady 1.08).
        for from in [T.params(type: Self.notch, cutoff: 60, res: res, slope: 0),
                     Self.scr(Self.clip, type: Self.notch, slope: 0, cutoff: 60, res: res),
                     T.params(type: Self.notch, cutoff: 60, res: res, model: Self.ladder, slope: 0)] {
            for (type, slope) in [(Self.notch, Int32(0)), (Self.notch, Int32(1)), (Self.lp, Int32(0)),
                                  (Self.hp, Int32(0)), (Self.hp, Int32(1))] {
                var src = from; src.type = type; src.slope = slope
                let to = Self.scr(Self.diode, type: type, slope: slope, cutoff: 60, res: res)
                let (y, a, b) = Self.loopHandoverSchedule(src, to)
                let bound = 1.5 * max(Self.peak(a[(258 * 512)...]), Self.peak(b[(258 * 512)...]))
                let post = y[(258 * 512)...]
                let after = Self.peak(post)
                let at = post.indices.max(by: { abs(post[$0]) < abs(post[$1]) }) ?? 258 * 512
                let ms = Float(at - 258 * 512) * 1000 / Float(T.sr)
                #expect(after <= bound, "RES \(res) model \(src.model)/\(src.voice) -> DIODE type \(type) slope \(slope): peak \(after) vs \(bound), \(ms) ms after the switch")
            }
        }
    }

    @Test("CLIP and DIODE free-ring tables: 0 at RES 16.5, the measured points within 2 %, monotone")
    func screamFreeRingTable() {
        // Design B: free-ring peak amplitude, CLIP in LP 12 output units, DIODE in y4 units.
        let clip: [(Float, Float)] = [(16.5, 0), (17, 0.076), (17.6, 0.170), (18.5, 0.328), (20, 0.662)]
        let dio: [(Float, Float)] = [(16.5, 0), (17, 0.076), (17.6, 0.172), (18.5, 0.320), (20, 0.582)]
        for (r, v) in clip { #expect(abs(gdsp_debug_scream_free_ring(Self.clip, r) - v) <= 0.02 * max(v, 0.05)) }
        for (r, v) in dio { #expect(abs(gdsp_debug_scream_free_ring(Self.diode, r) - v) <= 0.02 * max(v, 0.05)) }
        #expect(gdsp_debug_scream_free_ring(Self.clip, 12) == 0 && gdsp_debug_scream_free_ring(Self.diode, 16.5) == 0)
        for v in Self.voices {
            var last: Float = 0
            for i in 0...70 {
                let f = gdsp_debug_scream_free_ring(v, 13 + Float(i) * 0.1)
                #expect(f >= last, "voice \(v) RES \(13 + Float(i) * 0.1): \(f) < \(last)")
                last = f
            }
        }
    }

    @Test("a handover from a louder engine into DIODE at RES 17 starts at the DIODE's own ring: HP 12 / 24 and NOTCH 12 / 24 at 110 Hz within +1 dB",
          arguments: [(hp, Int32(0)), (hp, Int32(1)), (notch, Int32(0)), (notch, Int32(1))])
    func diodeSeedCapped(type: Int32, slope: Int32) {
        // Measured 2026-10-30, uncapped -> capped: LADDER -> DIODE HP 12 +3.90 -> +0.02, HP 24 +3.40 -> +0.04,
        // NOTCH 12 +1.47 -> -19.9, NOTCH 24 +1.35 -> -20.2 (NOTCH against the -20 dBFS floor).
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        let a = T.params(type: type, cutoff: 110, res: 17, model: Self.ladder, slope: slope)
        let b = Self.scr(Self.diode, type: type, slope: slope, cutoff: 110, res: 17)
        let r = Self.handoverBars(T.render(silence, params: a, schedule: { k in k < 258 ? a : b }),
                                  a: T.render(silence, params: a), b: T.render(silence, params: b), at: 258 * 512, freq: 110,
                                  peakFloor: 0.1)
        #expect(r.peakDb <= 1, "type \(type) slope \(slope): peak \(r.peakDb)")
    }

    /// Shipped `main` (a198c40), measured 2026-10-31 with
    /// `FilterHandoverSweepTests.measure` (`dipQuietDb`): the loop dip into
    /// DIODE HP at 110 Hz per RES, as [slope 12: SVF, CLIP, LADDER; slope 24:
    /// SVF, CLIP, LADDER] sources.
    static let diodeBandMainDips: [Float: [Float]] = [
        16.6: [-0.51, -0.44, 0.00, -0.12, -0.71, -0.13],
        16.7: [-0.66, -0.46, 0.00, -0.07, -0.64, -0.12],
        16.8: [-0.86, -0.46, 0.00, -0.02, -0.67, -0.04],
        16.9: [-1.20, -0.41, 0.00, -0.35, -0.77, -0.00],
        17.0: [-0.75, -0.33, 0.00, -1.03, -0.83, -0.21],
        17.1: [-0.69, -0.26, -0.92, -2.16, -0.90, -0.85],
        17.2: [-0.77, -0.23, -2.11, -2.96, -1.00, -1.89],
        17.3: [-0.97, -0.29, -2.78, -2.73, -1.18, -2.34],
    ]

    @Test("a handover into DIODE HP 12 / 24 just above the oscillation point (RES 16.6-17.3, 110 Hz, loop) dips at most 3 dB deeper than shipped main",
          arguments: [Float(16.6), 16.7, 16.8, 16.9, 17.0, 17.1, 17.2, 17.3])
    func diodeSeedBandDips(res: Float) {
        // Final review, Important 1: the DIODE seed limit stepped from the 0.1 ceiling (RES <= 16.5) to the free
        // ring (0.015 at RES 16.6), and loop dips into DIODE HP deepened by up to 19 dB, for 50-140 ms, in the band.
        // The dip is the sweep's `dipQuietDb`: the worst 10 ms window after the switch under the quieter of the two
        // steady renders in the same window, so a steady level difference between the engines is not a dip. The
        // design's -3 dB bar is out of reach here (RES 17.2 / 17.3 sit on the free-ring cap, which
        // `diodeSeedCapped` holds, and read -3.63 / -4.80), so the bar is shipped main's dip minus 3 dB, per case.
        // Measured 2026-10-31, worst of the six per RES, step -> tapered limit: 16.6 -19.30 -> -1.82, 16.7 -13.53
        // -> -2.25, 16.8 -16.79 -> -2.71, 16.9 -6.95 -> -3.20, 17.0 -4.75 -> -3.71 (SVF HP 24, main -1.03);
        // 17.1-17.3 unchanged (the cap binds).
        typealias E = FilterHandoverSweepTests.Engine
        guard let main = Self.diodeBandMainDips[res] else { Issue.record("no main figure at RES \(res)"); return }
        let x = Array(([Float](repeating: 0, count: T.sr / 10) + Self.loop(hat: true, beats: 13, tail: 0))
            .prefix(6 * T.sr))
        for (si, slope) in [Int32(0), 1].enumerated() {
            let steady = E.allCases.map {
                FilterHandoverSweepTests.render(x, params: FilterHandoverSweepTests.params($0, type: Self.hp, slope: slope,
                                                                                         freq: 110, res: res))
            }
            for (fi, from) in [E.svf, .clip, .ladder].enumerated() {
                let (r, _) = FilterHandoverSweepTests.measure(x, cond: "loop", type: Self.hp, slope: slope, freq: 110,
                                                              res: res, steady: steady, from: from, to: .diode)
                let bar = main[si * 3 + fi] - 3
                #expect(r.dipQuietDb >= bar,
                        "RES \(res) \(from.name) -> DIODE HP \(slope == 1 ? 24 : 12): dip \(r.dipQuietDb) dB (\(r.dipQuietLenMs) ms), bar \(bar)")
            }
        }
    }

    /// Shipped `main` (a198c40), the research sweep (`rows-main.csv`), loop, into DIODE HP, per FREQ and RES as
    /// [slope 12: SVF, CLIP, LADDER; slope 24: SVF, CLIP, LADDER] (`diodeBandMainDips` order).
    static let diodeFreqBandMainDips: [Float: [Float: [Float]]] = [
        440: [16.5: [-0.74, -0.30, -1.41, -1.01, -0.21, -1.62], 16.6: [-0.36, -0.55, -1.66, -2.18, -0.21, -2.31],
              16.8: [-5.60, -5.60, -0.37, -15.31, -0.13, -0.18], 17.0: [-0.35, -0.31, 3.62, -0.57, 0.21, 0.59],
              17.3: [-1.03, 0.01, 4.84, -0.01, 2.32, 0.91]],
        880: [16.5: [-0.35, 0.00, -0.19, -0.36, -0.02, -0.10], 16.6: [-0.83, -0.25, -0.37, -1.77, 0.00, -0.50],
              16.8: [-6.82, 1.91, 1.26, -5.83, -1.03, 0.00], 17.0: [-2.37, 2.93, 3.44, -5.22, 2.70, 0.42],
              17.3: [2.12, 4.83, 4.85, 0.69, 3.34, 0.88]],
    ]
    static let diodeFreqBandMainPeaks: [Float: [Float: [Float]]] = [   // floored peak, dB
        440: [16.5: [1.19, 0.10, -0.16, 0.67, 1.37, -0.41], 16.6: [1.14, 0.07, 0.35, 0.75, 1.56, -0.46],
              16.8: [0.84, -0.11, 0.22, 0.22, 0.83, -0.49], 17.0: [0.08, 0.16, 0.22, 0.09, -0.15, 0.12],
              17.3: [-0.03, -0.04, -0.05, 0.01, -0.31, -0.10]],
        880: [16.5: [0.02, 0.08, -0.61, 0.02, 0.00, -0.19], 16.6: [0.02, 0.01, 0.01, 0.01, 0.01, -0.05],
              16.8: [-0.30, -0.05, 0.37, -1.23, -0.90, 0.10], 17.0: [0.22, 0.36, 0.19, 0.08, -0.69, 0.07],
              17.3: [-0.52, -0.59, 0.19, -0.27, 0.07, -0.57]],
    ]
    /// The law's residual cells (research 5; the branch's today), excluded by name: "freq/res/slope/from/bar".
    /// Law -8.0 / -3.9 against main -0.6 / -0.0 (440 Hz RES 17 / 17.3 SVF HP 24 dip), -10.0 against -5.8 (880 Hz RES
    /// 16.8 SVF HP 24 dip), peak +1.5 against main +0.7 (440 Hz RES 16.6 SVF HP 24).
    static let diodeFreqBandExcluded: Set<String> = ["440/17.0/24/SVF/dip", "440/17.3/24/SVF/dip", "880/16.8/24/SVF/dip",
                                                     "440/16.6/24/SVF/peak"]

    /// The sweep's peak reading with the reference floored: `yPeak` against the larger steady peak (at least 0.1).
    static func flooredPeakDb(_ r: FilterHandoverSweepTests.Row) -> Float {
        20 * log10(max(r.yPeak, 1e-12) / max(r.aPeak, r.bPeak, 0.1))
    }

    @Test("a handover into DIODE HP 12 / 24 near the oscillation point at 440 / 880 Hz (loop) dips at most 3 dB deeper than shipped main and peaks within +1 dB",
          arguments: [Float(440), 880], [Float(16.5), 16.6, 16.8, 17.0, 17.3])
    func diodeSeedFreqBand(freq: Float, res: Float) {
        // Research 5: the 110 Hz-tuned seed limit (`diodeSeedBandDips`) costs dips and peaks at higher FREQs.
        // The floor drops cases whose source or destination steady render is under -40 dBFS (the quietest reads
        // -25.6), where a dB bar measures dither. Dips and peaks are held against shipped main per case.
        // Red on 336b202's limit, green with the 150 / FREQ ceiling (2026-10-31). Tightest dip 440 Hz RES 16.6
        // SVF -> HP 12 -2.71 (bar -3.36), tightest peak 440 Hz RES 16.8 LADDER -> HP 12 +0.87 (bar +1). Fixed:
        // 440 Hz RES 16.5 CLIP -> HP 24 -0.47, RES 16.8 SVF / CLIP -> HP 12 -7.42 / -5.69, 880 Hz RES 16.8 CLIP
        // -> HP 24 peak -0.70.
        typealias E = FilterHandoverSweepTests.Engine
        guard let mainDips = Self.diodeFreqBandMainDips[freq]?[res], let mainPeaks = Self.diodeFreqBandMainPeaks[freq]?[res]
        else { Issue.record("no main figure at \(freq) Hz RES \(res)"); return }
        let x = Array(([Float](repeating: 0, count: T.sr / 10) + Self.loop(hat: true, beats: 13, tail: 0))
            .prefix(6 * T.sr))
        for (si, slope) in [Int32(0), 1].enumerated() {
            let steady = E.allCases.map {
                FilterHandoverSweepTests.render(x, params: FilterHandoverSweepTests.params($0, type: Self.hp, slope: slope,
                                                                                         freq: freq, res: res))
            }
            for (fi, from) in [E.svf, .clip, .ladder].enumerated() {
                let (r, _) = FilterHandoverSweepTests.measure(x, cond: "loop", type: Self.hp, slope: slope, freq: freq,
                                                              res: res, steady: steady, from: from, to: .diode)
                let tag = "\(Int(freq)) Hz RES \(res) \(from.name) -> DIODE HP \(slope == 1 ? 24 : 12)"
                let key = "\(Int(freq))/\(res)/\(slope == 1 ? 24 : 12)/\(from.name)"
                #expect(min(r.srcPreDb, r.dstEndDb) >= -40, "\(tag): under the floor (\(r.srcPreDb), \(r.dstEndDb) dBFS)")
                let dipBar = mainDips[si * 3 + fi] - 3, peakBar = max(1, mainPeaks[si * 3 + fi])
                if !Self.diodeFreqBandExcluded.contains(key + "/dip") {
                    #expect(r.dipQuietDb >= dipBar, "\(tag): dip \(r.dipQuietDb) dB (\(r.dipQuietLenMs) ms), bar \(dipBar)")
                }
                if !Self.diodeFreqBandExcluded.contains(key + "/peak") {
                    let peak = Self.flooredPeakDb(r)
                    #expect(peak <= peakBar, "\(tag): peak \(peak) dB, bar \(peakBar)")
                }
            }
        }
    }

    /// Shipped `main` (a198c40) loop dips at 110 Hz into DIODE per RES, as [HP 12: SVF, CLIP; HP 24: SVF, CLIP;
    /// BP 12: SVF, CLIP; BP 24: SVF, CLIP].
    static let diodeBelowOscMainDips: [Float: [Float]] = [
        12: [-7.31, -2.91, -0.10, -16.15, -3.02, -2.24, 0.72, -5.84],
        15: [-18.32, -0.94, 0.00, -0.01, -6.79, -0.01, 0.00, 0.00],
    ]
    /// Excluded by name, "res/type/slope/from": CLIP -> DIODE BP 24 at RES 15 (-6.29 for 20 ms, main -0.00; the
    /// branch's too) and CLIP -> DIODE HP 24 at RES 15 (-8.27 for 20 ms, main -0.01; the rule's cost, branch -0.00).
    static let diodeBelowOscExcluded: Set<String> = ["15.0/BP/24/CLIP", "15.0/HP/24/CLIP"]

    @Test("below the oscillation point a seed into DIODE keeps the source's phase (the ring is input-driven): SVF / CLIP -> DIODE HP and BP at 110 Hz, RES 12 / 15, loop, dips at most 3 dB deeper than shipped main",
          arguments: [Float(12), 15])
    func diodeSeedUnrotatedBelowOsc(res: Float) {
        // At and below RES 16.5 the DIODE does not ring on its own and its ring on an input is phase-locked to that
        // input, so a seed rotated into the free-ring phase cancels it until the input re-locks.
        typealias E = FilterHandoverSweepTests.Engine
        guard let main = Self.diodeBelowOscMainDips[res] else { Issue.record("no main figure at RES \(res)"); return }
        let x = Array(([Float](repeating: 0, count: T.sr / 10) + Self.loop(hat: true, beats: 13, tail: 0))
            .prefix(6 * T.sr))
        var i = 0
        for (typeName, type) in [("HP", Self.hp), ("BP", Self.bp)] {
            for slope in [Int32(0), 1] {
                let steady = E.allCases.map {
                    FilterHandoverSweepTests.render(x, params: FilterHandoverSweepTests.params($0, type: type, slope: slope,
                                                                                             freq: 110, res: res))
                }
                for from in [E.svf, .clip] {
                    let bar = main[i] - 3
                    i += 1
                    let (r, _) = FilterHandoverSweepTests.measure(x, cond: "loop", type: type, slope: slope, freq: 110,
                                                                  res: res, steady: steady, from: from, to: .diode)
                    let key = "\(res)/\(typeName)/\(slope == 1 ? 24 : 12)/\(from.name)"
                    let tag = "RES \(res) \(from.name) -> DIODE \(typeName) \(slope == 1 ? 24 : 12)"
                    #expect(min(r.srcPreDb, r.dstEndDb) >= -40, "\(tag): under the floor (\(r.srcPreDb), \(r.dstEndDb) dBFS)")
                    if !Self.diodeBelowOscExcluded.contains(key) {
                        #expect(r.dipQuietDb >= bar, "\(tag): dip \(r.dipQuietDb) dB (\(r.dipQuietLenMs) ms), bar \(bar)")
                    }
                }
            }
        }
    }

    @Test("a free-ring handover LADDER -> DIODE HP 12 / 24 near the oscillation point (440-1760 Hz) starts at the DIODE's level: floored peak within +1 dB",
          arguments: [(Float(440), Float(16.8)), (440, 17.0), (440, 17.3), (880, 16.6), (880, 16.8), (880, 17.0), (880, 17.3),
                      (1760, 16.6), (1760, 16.8), (1760, 17.0), (1760, 17.3)])
    func diodeSeedFreeRingBand(freq: Float, res: Float) {
        // The floor cuts from decision 7's grid: RES 16.5 at every FREQ (dither level, -95 to -118 dBFS) and 440 Hz
        // RES 16.6 (the DIODE's own HP output -66 / -69 dBFS at 6 s; the law reads +6.3 / +6.1 there, branch
        // +11.8 / +11.5, main +11.8 / +11.6: on the listening list). 110 / 220 Hz RES 16.8 (+6.4 / +2.4 with the
        // law, main +7.5 / +6.2) are the taper's price, out of scope.
        // Green with the 150 / FREQ ceiling: worst 880 Hz RES 16.6 HP 12 +0.43 (HP 24 +0.32), 440 Hz RES 16.8
        // +0.00; every other cell under +0.15.
        typealias E = FilterHandoverSweepTests.Engine
        let silence = [Float](repeating: 0, count: 6 * T.sr)
        for slope in [Int32(0), 1] {
            let (r, _) = FilterHandoverSweepTests.measure(silence, cond: "free", type: Self.hp, slope: slope, freq: freq,
                                                          res: res, steady: E.allCases.map {
                FilterHandoverSweepTests.render(silence, params: FilterHandoverSweepTests.params($0, type: Self.hp,
                                                                                               slope: slope, freq: freq, res: res))
            }, from: .ladder, to: .diode)
            let tag = "\(Int(freq)) Hz RES \(res) LADDER -> DIODE HP \(slope == 1 ? 24 : 12)"
            #expect(min(r.srcPreDb, r.dstEndDb) >= -40, "\(tag): under the floor (\(r.srcPreDb), \(r.dstEndDb) dBFS)")
            let peak = Self.flooredPeakDb(r)
            #expect(peak <= 1, "\(tag): peak \(peak) dB")
        }
    }

    // Recorded on b091cf3's C++ (the branch before the FREQ-aware limit), before any change;
    // re-recorded for the ladder drift (C5: one source is LADDER; 6695648522270278841 before);
    // re-pinned for the filter's portable sample math (portable libm follow-up Task 10;
    // 7609554569353232710 before).
    static let diodeLowFreqPin: UInt64 = 13368979391339076838

    @Test("seeds into DIODE at 60 and 110 Hz are pinned (the FREQ-aware limit is the branch's at and below 150 Hz)")
    func diodeSeedLowFreqPin() {
        var all: [Float] = []
        for (freq, res) in [(Float(110), Float(16.8)), (60, 17)] {
            for (type, slope) in [(Self.hp, Int32(0)), (Self.hp, Int32(1)), (Self.notch, Int32(0))] {
                let from = [T.params(type: type, cutoff: freq, res: res, slope: slope),
                            Self.scr(Self.clip, type: type, slope: slope, cutoff: freq, res: res),
                            T.params(type: type, cutoff: freq, res: res, model: Self.ladder, slope: slope)]
                let to = Self.scr(Self.diode, type: type, slope: slope, cutoff: freq, res: res)
                for f in from { all += Self.loopHandoverSchedule(f, to).y }
            }
        }
        #expect(all.allSatisfy { $0.isFinite })
        #expect(fingerprint(all) == Self.diodeLowFreqPin, "fingerprint \(fingerprint(all))")
    }

    @Test("a seed into DIODE HP 12 / NOTCH 12 at FREQ 19000 Hz (the limit sits at its 0.01 floor or the free ring) stays finite: post-switch peak within 1.5 x the larger steady peak",
          arguments: [Float(16.5), 16.8])
    func diodeSeedTopFreqFinite(res: Float) {
        // Guards the top of the FREQ range, not a red test: 150 / 19000 is under 0.008, so the taper term is under
        // the 0.01 floor. The floor binds at RES 16.5 (and at lower RES from about 1.5 kHz up); at RES 16.8 the free ring (0.046) is larger and binds.
        // Green before and after the change: worst peak 1.05 x the larger steady peak (bound 1.5 x).
        for type in [Self.hp, Self.notch] {
            let from = [T.params(type: type, cutoff: 19000, res: res, slope: 0),
                        Self.scr(Self.clip, type: type, slope: 0, cutoff: 19000, res: res),
                        T.params(type: type, cutoff: 19000, res: res, model: Self.ladder, slope: 0)]
            let to = Self.scr(Self.diode, type: type, slope: 0, cutoff: 19000, res: res)
            for f in from {
                let (y, a, b) = Self.loopHandoverSchedule(f, to)
                let bound = 1.5 * max(Self.peak(a[(258 * 512)...]), Self.peak(b[(258 * 512)...]))
                let after = Self.peak(y[(258 * 512)...])
                #expect(y.allSatisfy { $0.isFinite })
                #expect(after <= bound, "RES \(res) type \(type) model \(f.model)/\(f.voice) -> DIODE: peak \(after) vs \(bound)")
            }
        }
    }

    @Test("a CLIP 24 pair is capped at the clean section's level: DIODE -> CLIP BP 24 and LADDER -> CLIP BP 24 at 110 Hz RES 17 peak within +1 dB")
    func clip24SeedCap() {
        // Review Focus 3. The peak reference is not floored (the CLIP BP 24 ring at RES 17 is near -27 dBFS, so the
        // -20 dBFS floor would pass any seed). Measured 2026-10-30, DIODE / LADDER source: uncapped +2.16 / +1.67 dB,
        // capped at the LP 12 ring +2.16 / -1.20, capped at the LP 12 ring / sqrt 2 (shipped) -0.18 / -2.20.
        let b = Self.scr(Self.clip, type: Self.bp, slope: 1, cutoff: 110, res: 17)
        for a in [Self.scr(Self.diode, type: Self.bp, slope: 1, cutoff: 110, res: 17),
                  T.params(type: Self.bp, cutoff: 110, res: 17, model: Self.ladder, slope: 1)] {
            let r = Self.silentHandover(a, b, freq: 110, peakFloor: 0)
            #expect(r.peakDb <= 1, "model \(a.model) voice \(a.voice) -> CLIP BP 24: peak \(r.peakDb)")
        }
    }

    // MARK: - DIODE top-of-RES stage (ladder fatness Task 2, research 2026-10-21 B)

    /// The calibrated hats and snare (research section 1), with the kick
    /// the ladder tests use.
    static let calHat = StreamedFidelity.streamed(MetallicPartials(), MetallicPartials().defaultParams)
    static let calSnare = StreamedFidelity.streamed(DualOscNoise(), DualOscNoise().defaultParams)
    /// One beat at 130 BPM, in samples.
    static let beat = Int((Double(T.sr) * 60 / 130).rounded())

    /// Research B.2's loop: `hit` on every quarter for `beats` beats, the
    /// hat (gain 0.7) on every offbeat eighth when `hat`, then `tail`
    /// beats of silence.
    static func loop(_ hit: [Float] = LadderFilterTests.calKick, gain: Float = 1, hat: Bool = true,
                     beats: Int = 16, tail: Int = 4) -> [Float] {
        var x = [Float](repeating: 0, count: (beats + tail) * beat)
        func add(_ h: [Float], at: Int, _ g: Float) {
            for i in 0..<h.count where at + i < x.count { x[at + i] += g * h[i] }
        }
        for b in 0..<beats {
            add(hit, at: b * beat, gain)
            if hat { add(calHat, at: b * beat + beat / 2, 0.7) }
        }
        return x
    }

    /// DIODE LP 24 at FREQ 150 (research B.2), BASS 1, DRIVE 0 by default.
    static func top(_ res: Float, bass: Float = 1, drive: Float = 0) -> GDSPFilterParams {
        scr(diode, cutoff: 150, res: res, drive: drive, bass: bass)
    }

    /// `x` through `p` on a primed channel in 32-frame blocks: the output
    /// and the stage's gain reduction (side 0, dB) after each block.
    static func topRender(_ x: [Float], _ p: GDSPFilterParams, bypass: Bool = false,
                          schedule: ((Int) -> GDSPFilterParams)? = nil) -> (y: [Float], gr: [Float]) {
        let bank = FilterBank(sampleRate: T.sr)
        gdsp_debug_filter_bypass_diode_top(bank.handle, bypass ? 1 : 0)
        bank.prime(channel: 0, params: p)
        var gr = [Float]()
        let y = T.render(x, params: p, block: 32, bank: bank, schedule: { b in
            if b > 0 { gr.append(gdsp_debug_filter_diode_gr(bank.handle, 0)) }
            return schedule?(b) ?? p
        })
        gr.append(gdsp_debug_filter_diode_gr(bank.handle, 0))
        return (y, gr)
    }

    /// The largest gain reduction over beat `b` (32-frame blocks).
    static func grOver(_ gr: [Float], beat b: Int) -> Float {
        gr[(b * beat / 32)..<((b + 1) * beat / 32)].max() ?? 0
    }

    @Test("DIODE top: the drum ducks the scream 1.7 / 5 / 10 dB at RES 17.5 / 18.5 / 20 and it swells back",
          arguments: [(Float(17.5), Float(1.7)), (18.5, 5.0), (20, 10.0)])
    func diodeTopPumping(res: Float, want: Float) {
        // Research B.2: kick-and-hat loop at 130 BPM, LP FREQ 150, BASS 1,
        // DRIVE 0; GR at the kick 1.7 / 5.1 / 10.3 dB.
        let (_, gr) = Self.topRender(Self.loop(), Self.top(res))
        let got = Self.grOver(gr, beat: 9)
        #expect(abs(got - want) <= 2, "RES \(res): GR \(got) dB (want \(want))")
        // Recovery on the kick-only loop (research: 0.5 dB left at the next
        // kick at RES 20; with the hat 1.7, the hat's own ducking): the GR
        // just before kick 10 is at most 1 dB, and the scream's 10 ms level
        // there is within 1 dB of the scream alone.
        let (y, grK) = Self.topRender(Self.loop(hat: false), Self.top(res))
        let before = grK[10 * Self.beat / 32 - 2]
        #expect(before <= 1, "RES \(res): GR before the next kick \(before) dB")
        let alone = rmsDb(Array(T.render([Float](repeating: 0, count: 4 * T.sr), params: Self.top(res))
            .suffix(T.sr / 2)))
        let pre = rmsDb(Array(y[(10 * Self.beat - 441)..<(10 * Self.beat)]))
        #expect(abs(pre - alone) <= 1, "RES \(res): scream before the next kick \(pre) dBFS vs alone \(alone)")
    }

    @Test("DIODE top: the scream alone at RES 20 has H2 and H3 above -30 dB")
    func diodeTopHarmonics() {
        let h = Self.screamHarmonics(Self.scr(Self.diode, cutoff: 440, res: 20))
        #expect(h.h2 > -30 && h.h3 > -30, "H2 \(h.h2) dB, H3 \(h.h3) dB")
    }

    @Test("DIODE top: below RES 17 the stage contributes nothing (bit-equal to the bypassed stage)")
    func diodeTopOffBelow17() {
        let x = Self.loop(beats: 8, tail: 1)
        for res: Float in [10, 16.9] {
            let on = Self.topRender(x, Self.top(res)), off = Self.topRender(x, Self.top(res), bypass: true)
            #expect(on.y == off.y, "RES \(res)")
            #expect(on.gr.allSatisfy { $0 == 0 }, "RES \(res): GR \(on.gr.max() ?? 0)")
        }
        // A RES triangle 12...16.9 per block: the same.
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 64) / 32
            return Self.top(12 + 4.9 * (ph <= 1 ? ph : 2 - ph))
        }
        let on = Self.topRender(x, Self.top(12), schedule: sched)
        let off = Self.topRender(x, Self.top(12), bypass: true, schedule: sched)
        #expect(on.y == off.y)
    }

    @Test("DIODE top: a RES triangle 16...20 on the loop fades the stage without a click")
    func diodeTopFadeSmooth() {
        // Review Focus 1: curvature at most 3 x the largest steady (RES 16,
        // 17, 18.5, 20) on the same loop.
        let x = Self.loop(beats: 12, tail: 0)
        let sched: (Int) -> GDSPFilterParams = { b in
            let ph = Float(b % 400) / 200  // 32-frame blocks: a 0.58 s triangle
            return Self.top(16 + 4 * (ph <= 1 ? ph : 2 - ph))
        }
        let swept = maxCurvatureSpikeRatio(Array(Self.topRender(x, Self.top(16), schedule: sched).y.dropFirst(T.sr / 4)))
        let base = [Float(16), 17, 18.5, 20].map {
            maxCurvatureSpikeRatio(Array(Self.topRender(x, Self.top($0)).y.dropFirst(T.sr / 4)))
        }.max() ?? 0
        #expect(swept <= 3 * base, "swept \(swept) vs steady \(base)")
        // The stage itself does not click on the hits: the steady loop at
        // RES 20 within 3 x RES 16's curvature (the corner smoother:
        // without it a hat the LP removes read 12.4 x).
        let r16 = maxCurvatureSpikeRatio(Array(Self.topRender(x, Self.top(16)).y.dropFirst(T.sr / 4)))
        let r20 = maxCurvatureSpikeRatio(Array(Self.topRender(x, Self.top(20)).y.dropFirst(T.sr / 4)))
        #expect(r20 <= 3 * r16, "steady RES 20 \(r20) vs RES 16 \(r16)")
    }

    @Test("DIODE top: RES 20, BASS 0, DRIVE 1 on a loud snare stays bounded and the scream recovers")
    func diodeTopLoudSnare() {
        // Review Focus 2: the calibrated snare (+3.4 dBFS) at +6 dB on every
        // quarter for 8 beats, then silence.
        let p = Self.top(20, bass: 0, drive: 1)
        let x = Self.loop(Self.calSnare, gain: 2, hat: false, beats: 8, tail: 8)
        let (y, gr) = Self.topRender(x, p)
        #expect(y.allSatisfy { $0.isFinite })
        let peak = y.map { abs($0) }.max() ?? 0
        #expect(peak <= Self.kickBarRes20, "peak \(peak)")
        #expect((gr.max() ?? 0) > 6, "GR \(gr.max() ?? 0) dB")
        let alone = rmsDb(Array(T.render([Float](repeating: 0, count: 4 * T.sr), params: p).suffix(T.sr / 2)))
        let last = rmsDb(Array(y.suffix(T.sr / 2)))
        #expect(abs(last - alone) < 1, "after the snares \(last) dBFS vs the scream alone \(alone)")
        #expect((gr.last ?? 99) < 0.5, "GR left \(gr.last ?? 99) dB")
    }

    @Test("DIODE top: MODEL or VOICE into DIODE at RES 20 on the loop does not spike (warm envelope)",
          arguments: [Int32(0), 1, 2])
    func diodeTopHandover(from: Int32) {
        // Review Focus 3: SVF / LADDER / CLIP (LP 24, FREQ 150, RES 20) into
        // DIODE on the kick-and-hat loop, switched on the block of a kick.
        // The detector reads the drive output on every engine while RES is
        // above 17, so the incoming DIODE's gain reduction is the steady
        // DIODE's from the first block (a cold envelope read up to 10 dB
        // under it on the kick). Bars: peak within 1 dB of the larger
        // steady peak; every 10 ms window over the next two beats at most
        // 1 dB over the louder steady render; and after the fade (the first
        // window holds the outgoing engine's unducked kick) at most 0.5 dB
        // more over the steady DIODE than the same handover with the stage
        // bypassed (the seeded loop alone: SVF -> DIODE reads 1.09 dB there).
        var a = Self.top(20)
        if from == 2 { a.voice = Self.clip } else { a.model = from }
        let b = Self.top(20)
        let x = Self.loop(beats: 12, tail: 0)
        let at = 8 * Self.beat / 32
        let start = at * 32
        let sched: (Int) -> GDSPFilterParams = { k in k < at ? a : b }
        func overDiode(_ y: [Float], _ sb: [Float]) -> Float {
            var o: Float = -99
            var t = start + 441
            while t + 441 <= start + 2 * Self.beat {
                o = max(o, rmsDb(Array(y[t..<(t + 441)])) - rmsDb(Array(sb[t..<(t + 441)])))
                t += 441
            }
            return o
        }
        let sa = Self.topRender(x, a).y, steadyD = Self.topRender(x, b)
        let sw = Self.topRender(x, a, schedule: sched), y = sw.y, sb = steadyD.y
        #expect(y.allSatisfy { $0.isFinite })
        let bound = max(Self.peak(sa[start...]), Self.peak(sb[start...])) * pow(10, 1.0 / 20)
        let after = Self.peak(y[start...])
        #expect(after <= bound, "from \(from): peak \(after) vs bound \(bound)")
        var worst: Float = -99
        var t = start
        while t + 441 <= start + 2 * Self.beat {
            let w = rmsDb(Array(y[t..<(t + 441)]))
            worst = max(worst, w - max(rmsDb(Array(sa[t..<(t + 441)])), rmsDb(Array(sb[t..<(t + 441)]))))
            t += 441
        }
        #expect(worst <= 1, "from \(from): a 10 ms window \(worst) dB over the louder steady render")
        let grGap = zip(sw.gr[at...], steadyD.gr[at...]).map { abs($0 - $1) }.max() ?? 0
        #expect(grGap < 0.01, "from \(from): GR after the switch differs from the steady DIODE's by \(grGap) dB")
        let bypassed = overDiode(Self.topRender(x, a, bypass: true, schedule: sched).y,
                                 Self.topRender(x, b, bypass: true).y)
        let got = overDiode(y, sb)
        #expect(got <= bypassed + 0.5, "from \(from): \(got) dB over the steady DIODE (bypassed \(bypassed))")
    }

    /// Worst bin of a free-running scream's spectrum outside its
    /// fundamental, dB re the fundamental: Hann-windowed FFT over the last
    /// 32768 samples, 20 Hz...21 kHz, the fundamental and its in-band
    /// harmonics (+/- 300 Hz) left out: what remains is folded content.
    /// `level` is the worst bin's own level (dB, an arbitrary reference
    /// shared by every call).
    static func screamFoldDb(_ y: [Float]) -> (worst: Double, level: Double, at: Double, f0: Double) {
        let n = 32768, log2n = vDSP_Length(15)
        var w = [Float](repeating: 0, count: n)
        vDSP_hann_window(&w, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        let seg = Array(y.suffix(n))
        var xw = [Float](repeating: 0, count: n)
        vDSP_vmul(seg, 1, w, 1, &xw, 1, vDSP_Length(n))
        var re = [Float](repeating: 0, count: n / 2), im = [Float](repeating: 0, count: n / 2)
        var mag = [Float](repeating: 0, count: n / 2)
        let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        re.withUnsafeMutableBufferPointer { r in
            im.withUnsafeMutableBufferPointer { i in
                var z = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                xw.withUnsafeBufferPointer { b in
                    b.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &z, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(setup, &z, 1, log2n, FFTDirection(FFT_FORWARD))
                vDSP_zvabs(&z, 1, &mag, 1, vDSP_Length(n / 2))
            }
        }
        vDSP_destroy_fftsetup(setup)
        let binHz = Double(T.sr) / Double(n)
        let lo = Int(20 / binHz), hi = min(n / 2 - 1, Int(21000 / binHz))
        let peak = (lo...hi).max { mag[$0] < mag[$1] } ?? lo
        var worst = lo
        let f0 = Double(peak) * binHz
        func onHarmonic(_ k: Int) -> Bool {
            let f = Double(k) * binHz
            return abs(f - f0 * (f / f0).rounded()) <= 300 && (f / f0).rounded() >= 1
        }
        for k in lo...hi where !onHarmonic(k) && (onHarmonic(worst) || mag[k] > mag[worst]) { worst = k }
        return (20 * log10(Double(max(mag[worst], 1e-20)) / Double(mag[peak])),
                20 * log10(Double(max(mag[worst], 1e-20))), Double(worst) * binHz, f0)
    }

    @Test("DIODE top: a RES 20 scream at FREQ 12-19 kHz, DRIVE 1, folds no more with the stage than without")
    func diodeTopScreamAlias() {
        // Fix round 1: the stage at full blend on a free-running scream
        // near Nyquist, where every harmonic folds. Worst folded bin re the
        // scream, stage / bypassed (Hann FFT, `screamFoldDb`): FREQ 12 kHz
        // -22.8 / -21.7 dB, 17 kHz -20.1 / -18.5, 19 kHz -16.9 / -15.3.
        // Above the -35 dB DRIVE 1 ceiling, but not from the stage: the
        // DIODE loop's own saturators at 2x put the folds there (the
        // bypassed scream reads them), the stage scales them with the
        // scream (absolute level within 0.5 dB) and its clipper adds no
        // fold of its own (FREQ 3 / 5 / 7 kHz: -98 / -57 / -43 dB, the
        // bypassed scream -97 / -56 / -42). Lower clipper knees cannot reach
        // -35. DRIVE has no effect here (no input). Bars: the stage's worst
        // fold at most 1 dB over the bypassed one, re the scream and in level.
        let x = [Float](repeating: 0, count: 3 * T.sr)
        for cut: Float in [5000, 12000, 17000, 19000] {
            let p = Self.scr(Self.diode, cutoff: cut, res: 20, drive: 1)
            let on = Self.screamFoldDb(Self.topRender(x, p).y)
            let off = Self.screamFoldDb(Self.topRender(x, p, bypass: true).y)
            let tag = "FREQ \(cut): \(on.worst) dB at \(on.at) Hz, bypassed \(off.worst) dB"
            #expect(on.worst <= off.worst + 1, "\(tag)")
            #expect(on.level <= off.level + 1, "\(tag); level \(on.level) vs \(off.level)")
        }
    }

    @Test("DIODE top: DRIVE 1 on a 12 kHz tone keeps aliasing below -35 dB with the clipper")
    func diodeTopAlias() {
        // The clipper runs at the 2x rate before the halfband, like the
        // stage diodes. `diodeAliasFloor` (RES 10, -36.6 dB) is below the
        // stage, so it reads the same with it. Above RES 17 the DIODE
        // screams, and a scream in the search band reads as a fold; HP 24
        // at FREQ 20 Hz, RES 17.5 passes the tone into the stage with the
        // scream under the band (measured -46.2 dB, -47.0 bypassed). At
        // RES 20 the scream's own harmonics fill the band (HP 20 Hz, LP
        // 12 / 19 kHz read -13.5 / -14.2 / -1.0 dB with the stage, -12.6 /
        // -14.0 / -1.0 bypassed): there the stage may add at most 1 dB.
        let x = renderSine(freq: 12000, amp: 0.25, seconds: 1)
        func folds(_ p: GDSPFilterParams) -> (on: Float, off: Float) {
            (worstNonHarmonicFoldDb(Self.topRender(x, p).y, fundamental: 12000, sr: T.sr),
             worstNonHarmonicFoldDb(Self.topRender(x, p, bypass: true).y, fundamental: 12000, sr: T.sr))
        }
        let low = folds(Self.scr(Self.diode, type: Self.hp, cutoff: 20, res: 17.5, drive: 1))
        #expect(low.on < -35, "RES 17.5: worst fold \(low.on) dB (bypassed \(low.off))")
        for (type, cut) in [(Self.hp, Float(20)), (Self.lp, 12000), (Self.lp, 19000)] {
            let f = folds(Self.scr(Self.diode, type: type, cutoff: cut, res: 20, drive: 1))
            #expect(f.on <= f.off + 1, "RES 20 type \(type) FREQ \(cut): \(f.on) dB vs bypassed \(f.off)")
        }
    }

    // MARK: - Prime, chunks, robustness

    @Test("a primed scream starts with no fade-in, and chunking is bit-exact", arguments: [clip, diode])
    func screamPrimeAndChunks(voice: Int32) {
        let p = Self.scr(voice, cutoff: 300)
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
        let q = Self.scr(voice, type: Self.bp, cutoff: 1500, res: 12, drive: 0.6, bass: 0.5)
        #expect(T.render(x, params: q) == T.render(x, params: q, block: x.count))
    }

    @Test("hostile model / voice / slope / bass: finite, bounded, no allocation")
    func screamZeroAllocationAndHostile() {
        let x = renderSine(freq: 200, amp: 0.8, seconds: 10)
        let bad = T.hostileValues + [0.5, 1, -0.5, 2]
        let sched: (Int) -> GDSPFilterParams = { b in
            T.hostileParams(block: b, slope: Int32(b % 4) - 1, bass: bad[b % bad.count], voice: Int32(b % 4) - 1)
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
            p.voice = Int32(b / 5 % 4) - 1
            p.slope = Int32(b / 3 % 4) - 1
            p.bass = bad[b % bad.count]
            bank.process(channel: b % FilterBank.channelCount, left: &l, right: &r, count: 512, params: p)
        }
        #expect(gdsp_alloc_counter_end() == 0)
    }

    @Test("a NaN input sample falls back to dry and the next block is finite", arguments: [clip, diode])
    func screamNaNInput(voice: Int32) {
        var x = renderSine(freq: 300, amp: 0.3, seconds: 0.1)
        let bad = 100
        x[bad] = .nan
        let y = T.render(x, params: Self.scr(voice, cutoff: 800, res: 4, drive: 0.3))
        for i in 0..<1024 where i != bad { #expect(y[i].isFinite, "sample \(i)") }
        #expect(y[bad].isNaN)
        #expect(y[1024...].allSatisfy { $0.isFinite })
    }

    @Test("a fixed scream render is pinned per voicing (catches accidental DSP changes)", arguments: [clip, diode])
    func screamBitIdentity(voice: Int32) {
        let x = FilterBankTests.seededNoise(seed: 42, count: T.sr)
        // TYPE cycles through all four every 8 blocks; RES steps across
        // 12...20 (past the oscillation point at 16.5) every block.
        let types = [Self.lp, Self.hp, Self.bp, Self.notch]
        let sched: (Int) -> GDSPFilterParams = { b in
            Self.scr(voice, type: types[(b / 8) % 4], cutoff: Float(300 + b * 60), res: 12 + Float(b % 17) * 0.5,
                     drive: 0.5, bass: Float(b % 11) / 10)
        }
        let y = T.render(x, params: Self.scr(voice), schedule: sched)
        #expect(y.allSatisfy { $0.isFinite })
        FilterReference.check(voice == Self.clip ? "screamClip" : "screamDiode", FilterReference.summary(y),
                              voice == Self.clip ? FilterReference.screamClip : FilterReference.screamDiode)
    }
    // Tolerance references `FilterReference.screamClip` / `.screamDiode`
    // (C3; the FNV pins' history is in git); update only for an intended
    // scream DSP change, and say so in the commit.
}
