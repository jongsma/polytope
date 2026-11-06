import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("KarplusStrong rework")
struct KarplusRedesignTests {
    let e = KarplusStrongEngine()

    func render(_ over: [String: Double], hz: Double) -> [Float] {
        var p = e.defaultParams
        for (k, v) in over { p[k] = v }
        p["note_hz"] = hz
        return e.render(sampleCount: 44100, sampleRate: 44100, params: p, seed: 0x5EED)
    }
    /// `maxHz` must stay below about 14x the measured pitch: on a near-sine
    /// the autocorrelation at the shortest lag already reaches 0.9 of the
    /// peak, and PitchMeasure would return maxHz.
    func pitch(_ x: [Float], at ms: Double, len: Int = 1323, maxHz: Double = 2000) -> Double {
        PitchMeasure.fundamental(x, sampleRate: 44100, from: Int(ms * 44.1), count: len, minHz: 20, maxHz: maxHz)
    }

    @Test("Bend 24 starts two octaves up and lands on the note, on both voices")
    func bend() {
        for hz in [55.0, 110.0] {   // additive voice, string loop
            // bend_time 0.1 s: over the first 10 ms the pitch is still about
            // 2^(2 * 0.95) = 3.7x the note; after 7 bend times it is within 0.2%.
            let x = render(["ks_bend": 24, "bend_time": 0.1, "harmonics": 0, "sub_level": 0,
                            "body_decay": 0.8], hz: hz)
            let start = pitch(x, at: 0.5, len: 441)
            let end = pitch(x, at: 700, len: 4410, maxHz: 4 * hz)
            #expect(start / hz > 3.2, "\(hz): start \(start)")
            #expect(abs(end / hz - 1) < 0.01, "\(hz): end \(end)")
        }
    }

    @Test("Bend 0: no drop")
    func noBend() {
        let x = render(["ks_bend": 0, "harmonics": 0, "sub_level": 0], hz: 110)
        #expect(abs(pitch(x, at: 2, len: 2205) / 110 - 1) < 0.01)
    }

    func tailRMS(ring: Double, hz: Double, loopDrive: Double) -> Double {
        let x = render(["ks_ring": ring, "body_decay": 0.8, "ks_bend": 0, "harmonics": 0, "sub_level": 0,
                        "ks_loop_drive": loopDrive], hz: hz)
        let seg = x[22050..<26460]
        return sqrt(seg.map { Double($0 * $0) }.reduce(0, +) / Double(seg.count))
    }

    @Test("Ring changes the decay on both voices (body decay at max so it does not mask)")
    func ring() {
        for hz in [55.0, 110.0] {
            #expect(tailRMS(ring: 4, hz: hz, loopDrive: 0.15) > tailRMS(ring: 0.2, hz: hz, loopDrive: 0.15) * 3, "\(hz)")
        }
        // Drive 0 string case (no in-loop drive at all).
        #expect(tailRMS(ring: 4, hz: 110, loopDrive: 0) > tailRMS(ring: 0.2, hz: 110, loopDrive: 0) * 3)
    }

    /// The in-loop drive is slope-bounded (peak slope 1, no DC), so it never
    /// sustains the string by itself: Ring sets the decay at any drive.
    /// Measured tail RMS at 0.5 s, A2, Ring 0.2 / 1 / 4 / 8:
    /// drive 0.15: 0.0000 / 0.0025 / 0.0333 / 0.0494;
    /// drive 1: 0.0000 / 0.0001 / 0.0038 / 0.0074.
    /// Before the fix, drive 0.15 read 0.161 / 0.294 / 0.316 / 0.319.
    @Test("Ring sets the string decay at any Loop Drive")
    func ringAnyDrive() {
        for ld in [0.15, 0.5, 1.0] {
            let short = tailRMS(ring: 0.2, hz: 110, loopDrive: ld)
            let long = tailRMS(ring: 8, hz: 110, loopDrive: ld)
            #expect(long > short * 10 && long > 0.003, "drive \(ld): ring 8 \(long), ring 0.2 \(short)")
            // Ring 0.2 is 60 dB down in 0.2 s: silent by 0.5 s at any drive.
            #expect(short < 1e-3, "drive \(ld): ring 0.2 \(short)")
        }
    }

    @Test("Sub Octave: the sub sits an octave down at 0 and at the note at 1")
    func subOctave() {
        for (oct, ratio) in [(0.0, 0.5), (1.0, 1.0)] {
            let x = render(["sub_octave": oct, "sub_level": 0.8, "harmonics": 0, "ks_bend": 0,
                            "lp_cutoff": 200], hz: 220)
            // lp 200 Hz leaves the sub (110 or 220) dominant.
            let f = pitch(x, at: 50, len: 8820, maxHz: 1000)
            #expect(abs(f / (220 * ratio) - 1) < 0.03, "oct \(oct): \(f)")
        }
    }

    @Test("Brightness and Loop Drive change the additive voice")
    func additiveKnobs() {
        let base = render(["ks_bend": 0], hz: 55)
        #expect(render(["ks_bend": 0, "ks_brightness": 0.3], hz: 55) != base)
        #expect(render(["ks_bend": 0, "ks_loop_drive": 1], hz: 55) != base)
    }

    @Test("extremes stay finite and bounded (Review Focus 5)")
    func extremes() {
        let highest = Const.bassNotes[Const.bassNoteNames.last!]!
        for hz in [Const.bassNotes["C1"]!, 65.41, highest] {   // lowest, fallback, highest note
            let extreme: [String: Double] = ["ks_bend": 24, "ks_ring": 8, "ks_loop_drive": 1, "ks_tune": 12]
            let x = render(extreme, hz: hz)
            #expect(x.allSatisfy { $0.isFinite && abs($0) <= 2 }, "\(hz)")
            // Runaway check on the bare string: a long body envelope (0.8 s),
            // no sub and no harmonics, so the default envelopes cannot mask
            // a loop that holds its level. The envelope alone gives late/early
            // exp(-0.5/0.8) = 0.54. The late window ends before maxRender
            // (0.8 s), where a forced fade would hide the loop.
            let y = render(extreme.merging(["body_decay": 0.8, "sub_level": 0, "harmonics": 0]) { $1 }, hz: hz)
            #expect(y.allSatisfy { $0.isFinite && abs($0) <= 2 }, "bare \(hz)")
            func rms(_ a: Double, _ b: Double) -> Double {
                let s = y[Int(a * 44100)..<Int(b * 44100)]
                return (s.reduce(0.0) { $0 + Double($1 * $1) } / Double(s.count)).squareRoot()
            }
            let ratio = rms(0.55, 0.75) / rms(0.05, 0.25)
            // Measured ratios: 0.028 (65.41 Hz) and 3.5e-10 (B3), against 0.54
            // for a constant loop, so the loop branch must land under 0.45.
            // C1 (+12 Tune = 65 Hz, below 80 Hz) runs the additive voice, not
            // the loop: its Ring-8 decay (0.65 over 0.5 s) is squeezed by the
            // Loop Drive 1 tanh (gain 5), measured 0.62, so only require it
            // to stay clearly below 1 (no growth).
            let additive = hz * 2 < 80
            #expect(ratio < (additive ? 0.7 : 0.45), "\(hz): late/early \(ratio)")
        }
    }

    @Test("streamed matches the reference: defaults, bend and ring extremes, sub at the note")
    func fidelity() {
        let cases: [(String, [String: Double])] = [
            ("defaults", [:]), ("bend 24", ["ks_bend": 24]), ("bend 0", ["ks_bend": 0]),
            ("ring min", ["ks_ring": 0.05]), ("ring max", ["ks_ring": 8]),
            ("dark driven low", ["ks_brightness": 0.3, "ks_loop_drive": 1]),
            ("sub at note", ["sub_octave": 1]), ("tune +12", ["ks_tune": 12]),
        ]
        for (name, over) in cases {
            var p = e.defaultParams
            for (k, v) in over { p[k] = v }
            for note in [0, 7, 10, 20] {
                StreamedFidelity.check(e, "\(name) note \(note)", p, hz: TuneTests.noteHz(index: note))
            }
        }
    }

    @Test("hostile sub_octave clamps")
    func hostile() {
        StreamedFidelity.checkHostileDiscrete(e, kind: Int32(GDSP_ENGINE_KARPLUS))
    }

    @Test("harmonics help names the 2nd and 3rd harmonic")
    func harmonicsHelpMatchesCode() {
        #expect(KarplusStrongEngine().paramHelp["harmonics"]?.contains("2nd and 3rd") == true)
    }
}
