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
        // CLIP's render is pinned (`clipPin`), so the bars guard the ladder.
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
            // (TODO.md, v0.10 filter items).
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

    /// Lowest 10 ms RMS of `y` from `start`, in dB re `ref` dBFS.
    static func dip(_ y: [Float], from start: Int, below ref: Float) -> Float {
        var d: Float = 0
        var t = start
        while t + 441 <= y.count { d = min(d, rmsDb(Array(y[t..<(t + 441)])) - ref); t += 441 }
        return d
    }

    @Test("VOICE CLIP -> DIODE -> CLIP while self-oscillating, back mid-fade: no spike, no dropout",
          arguments: [(Int32(0), Int32(1)), (Int32(0), Int32(0)), (Int32(1), Int32(1)), (Int32(1), Int32(0))])
    func voiceSwitchWhileOscillating(clipSlope: Int32, diodeSlope: Int32) {
        // Review focus 3: RES 20, 440 Hz, 3 s of CLIP, then DIODE for 3
        // 32-frame blocks (96 samples, half the engine fade), then CLIP.
        let c = Self.scr(Self.clip, slope: clipSlope, cutoff: 440, res: 20)
        let d = Self.scr(Self.diode, slope: diodeSlope, cutoff: 440, res: 20)
        let silence = [Float](repeating: 0, count: 5 * T.sr)
        let steadyC = T.render(silence, params: c), steadyD = T.render(silence, params: d)
        let at = 3 * T.sr / 32
        let y = T.render(silence, params: c, block: 32, schedule: { b in b >= at && b < at + 3 ? d : c })
        #expect(y.allSatisfy { $0.isFinite })
        let bound = max(Self.peak(steadyC.suffix(T.sr)), Self.peak(steadyD.suffix(T.sr))) * pow(10, 1.0 / 20)
        let after = Self.peak(y[(at * 32)...])
        #expect(after <= bound, "CLIP \(clipSlope) / DIODE \(diodeSlope): peak \(after) vs bound \(bound)")
        let quiet = min(rmsDb(Array(steadyC.suffix(T.sr / 2))), rmsDb(Array(steadyD.suffix(T.sr / 2))))
        let dip = Self.dip(y, from: at * 32, below: quiet)
        #expect(dip > -6, "CLIP \(clipSlope) / DIODE \(diodeSlope): 10 ms level dips \(dip) dB")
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
        // after 3 s: the ladder's bars (peak within 1 dB of the larger
        // steady peak, no 10 ms window more than 3 dB below the quieter
        // steady level).
        let configs = [T.params(type: type, cutoff: 440, res: 20, slope: slope),
                       T.params(type: type, cutoff: 440, res: 20, model: Self.ladder, slope: slope),
                       Self.scr(Self.clip, type: type, slope: slope, cutoff: 440, res: 20),
                       Self.scr(Self.diode, type: type, slope: slope, cutoff: 440, res: 20)]
        let n = 3 * T.sr
        let blocks = n / 512
        let silence = [Float](repeating: 0, count: 2 * n)
        let steady = configs.map { T.render(silence, params: $0) }
        for a in configs.indices {
            for b in configs.indices where b != a {
                let y = T.render(silence, params: configs[a], schedule: { k in k < blocks ? configs[a] : configs[b] })
                #expect(y.allSatisfy { $0.isFinite })
                let bound = max(Self.peak(steady[a].suffix(T.sr)), Self.peak(steady[b].suffix(T.sr))) * pow(10, 1.0 / 20)
                let after = Self.peak(y[(blocks * 512)...])
                #expect(after <= bound, "slope \(slope) type \(type) \(a) -> \(b): peak \(after) vs bound \(bound)")
                let quiet = min(rmsDb(Array(steady[a].suffix(T.sr / 2))), rmsDb(Array(steady[b].suffix(T.sr / 2))))
                let dip = Self.dip(y, from: blocks * 512, below: quiet)
                #expect(dip > -3, "slope \(slope) type \(type) \(a) -> \(b): 10 ms level dips \(dip) dB")
            }
        }
    }

    @Test("a handover into or out of a screaming CLIP at FREQ 12 and 19 kHz neither spikes nor drops out",
          arguments: [Float(12000), Float(19000)])
    func clipHighFreqHandover(freq: Float) {
        // A regression guard on spikes and dropouts only, not a test of
        // the seed conversion: CLIP's output attenuation above the
        // oscillation point depends on the tick's g (`clipOutAtt`), and the
        // seeds convert with the same g (`clipG`), but the crossfade absorbs
        // a seed-scale error of that size (the old raw-g seed, up to 2.8 dB
        // off at 19 kHz, passed these bars too). CLIP RES 20 <-> LADDER and
        // <-> DIODE at each slope, the oscillating-handover bars: peak
        // within 1 dB of the larger steady peak, no 10 ms window more than
        // 3 dB under the quieter steady level.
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
                    let bound = max(Self.peak(sa.suffix(T.sr)), Self.peak(sb.suffix(T.sr))) * pow(10, 1.0 / 20)
                    let after = Self.peak(y[(blocks * 512)...])
                    #expect(after <= bound, "\(tag): peak \(after) vs bound \(bound)")
                    let quiet = min(rmsDb(Array(sa.suffix(T.sr / 2))), rmsDb(Array(sb.suffix(T.sr / 2))))
                    let dip = Self.dip(y, from: blocks * 512, below: quiet)
                    #expect(dip > -3, "\(tag): 10 ms level dips \(dip) dB")
                }
            }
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
        let pin = voice == Self.clip ? Self.clipPin : Self.diodePin
        #expect(fingerprint(y) == pin, "voice \(voice) fingerprint \(fingerprint(y))")
    }
    /// Recorded on the first green run (plan Task 1), re-recorded for the
    /// TYPE and RES 12...20 schedule (fix round 1), and for the per-tap
    /// BASS rescale in scream TYPE fades (Task 2 fix round 1), and for the
    /// native RES laws with smootherstep BASS weights (filter character
    /// Task 1), and DIODE for its BASS shelf and floor (filter character
    /// Task 3; CLIP unchanged), and both for the rougher voicings
    /// (filter character Task 4: CLIP's forward saturator, knees and knee
    /// ramp; DIODE's input saturator, stage and loop headrooms, knee ramp
    /// and trim), and CLIP for its FREQ attenuation above the oscillation
    /// point (Task 4 fix round 1), and DIODE for its top-of-RES stage
    /// (ladder fatness Task 2: the schedule steps RES past 17), and DIODE for
    /// its libm-free loop pivot and stage gain math (Task 2 fix round 2);
    /// update only
    /// for an intended scream DSP change, and say so in the commit.
    static let clipPin: UInt64 = 11840324233866048634
    static let diodePin: UInt64 = 16189696343920220047
}
