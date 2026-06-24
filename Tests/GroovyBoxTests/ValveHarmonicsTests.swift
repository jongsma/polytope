import Testing
import Foundation
@testable import GroovyBox

// MARK: - Valve Harmonics Tests
//
// Contract tests for the Task 3 valve rebuild (2026-06-11 master-bus audit,
// docs/plans/2026-06-11-master-bus-fixes-plan.md). The shipped triodeCurve
// collapsed to sign(u)*|u|^1.5 -- an odd, zero-quiescent class-B EXPANDER:
// no 2nd harmonic, 16 dB upward expansion, inverted BIAS semantics, standing
// DC pre-charging the sag detector, EVEN injecting DC after the output HP,
// and a dead `mu` (all 5 tube presets bit-identical).
//
// BEFORE baseline (measured against the unpatched ValveAmplifier):
//  secondHarmonicDominantAtDefaultBias: H2/H1 ~ 4e-5 (no even content)
//  curveCompressesNotExpands:           +16 dB gain rise from amp 0.05 -> 0.6
//  biasLowerMeansMoreSaturation:        green against parent code (incidentally passed
//                                       because parent THD at 0.35 > 0.5 was already true
//                                       for the wrong reasons; the curve was an expander,
//                                       not a class-A stage, but bias still shifted level)
//  sagBloomsOnAttack:                   first cycles already crushed (no bloom)
//  evenKnobAddsNoDC:                    |mean| ~ 0.09 (DC injected post-HP)
//  tubePresetsDiffer:                   pairwise diff == 0 (mu unused)
//  levelNeutralAtDefaults:              -11.7 dB at amp 0.01 .. +4.9 dB at 0.6

@Suite("Valve Harmonics Tests")
struct ValveHarmonicsTests {

    private let sr = 44100

    /// Render a mono sine through a fresh valve with the given params
    /// (applied on top of defaults). Returns the left channel.
    private func renderValve(freq: Float = 200, amp: Float, seconds: Float = 1.0,
                             overrides: [String: Double]) -> [Float] {
        let valve = ValveAmplifier(sampleRate: sr)
        var params = valve.defaultParams
        for (k, v) in overrides { params[k] = v }
        valve.updateParams(params)
        var l = renderSine(freq: freq, amp: amp, seconds: seconds, sr: Float(sr))
        var r = l
        valve.process(left: &l, right: &r, frameCount: l.count, sampleRate: sr)
        return l
    }

    /// Harmonic amplitudes H1...H5 of the LAST `windowSamples` of `signal`
    /// for a 200 Hz fundamental (windowSamples = 22050 puts 200 Hz exactly
    /// on bin 100 -- no spectral leakage).
    private func harmonics(_ signal: [Float], fundamental: Float = 200,
                           windowSamples: Int = 22050) -> [Float] {
        let window = Array(signal.suffix(windowSamples))
        let n = Float(window.count)
        return (1...5).map { h in
            let bin = Int((Float(h) * fundamental * n / Float(sr)).rounded())
            return harmonicAmplitude(signal: window, bin: bin,
                                     fundamental: fundamental, sr: Float(sr))
        }
    }

    private func thd(_ h: [Float]) -> Float {
        let overtones = h[1...].reduce(Float(0)) { $0 + $1 * $1 }
        return overtones.squareRoot() / max(h[0], 1e-12)
    }

    // MARK: 1. Second harmonic dominates at default bias

    @Test("200 Hz at default bias produces dominant 2nd harmonic")
    func secondHarmonicDominantAtDefaultBias() {
        // Moderate drive: amp 0.3 into the default drive of 2.0.
        // Full wet, sag off so the harmonic measurement is clean.
        let out = renderValve(amp: 0.3, overrides: [
            "valve_mix": 1.0, "valve_out_gain": 1.0,
            "valve_sag_amt": 0.0, "valve_even": 0.0
        ])
        let h = harmonics(out)
        let h2OverH1 = h[1] / max(h[0], 1e-12)
        #expect(h[1] > h[2],
                "H2 (\(h[1])) should dominate H3 (\(h[2])) at default bias")
        #expect(h2OverH1 > 0.01,
                "H2/H1 = \(h2OverH1) should exceed 0.01 (audit baseline 4e-5)")
    }

    // MARK: 2. The curve compresses with level, never expands

    @Test("Wet gain at amp 0.6 does not exceed wet gain at amp 0.05 + 1 dB")
    func curveCompressesNotExpands() {
        func wetGainDb(amp: Float) -> Float {
            let out = renderValve(amp: amp, overrides: [
                "valve_mix": 1.0, "valve_out_gain": 1.0,
                "valve_sag_amt": 0.0, "valve_even": 0.0
            ])
            let steady = Array(out.suffix(22050))
            let input = renderSine(freq: 200, amp: amp, seconds: 0.5, sr: Float(sr))
            return rmsDb(steady) - rmsDb(input)
        }
        let gainQuiet = wetGainDb(amp: 0.05)
        let gainLoud = wetGainDb(amp: 0.6)
        #expect(gainLoud <= gainQuiet + 1.0,
                "Gain at 0.6 (\(gainLoud) dB) vs 0.05 (\(gainQuiet) dB): must compress, not expand (audit baseline +16.6 dB)")
    }

    // MARK: 3. Lower bias means more saturation (tooltip semantics)

    @Test("THD at bias 0.35 exceeds THD at bias 0.5")
    func biasLowerMeansMoreSaturation() {
        func thdAt(bias: Double) -> Float {
            let out = renderValve(amp: 0.3, overrides: [
                "valve_bias": bias, "valve_mix": 1.0, "valve_out_gain": 1.0,
                "valve_sag_amt": 0.0, "valve_even": 0.0
            ])
            return thd(harmonics(out))
        }
        let cold = thdAt(bias: 0.35)
        let classA = thdAt(bias: 0.5)
        #expect(cold > classA,
                "THD at bias 0.35 (\(cold)) should exceed bias 0.5 (\(classA)) -- 'lower = more saturation' (audit: inverted)")
    }

    // MARK: 4. Sag blooms on attack (no standing DC pre-charge)

    @Test("After 1 s silence, a burst's first 5 ms is >= 1.5x its settled tail")
    func sagBloomsOnAttack() {
        // 30 ms sag attack: the first 5 ms of the burst should pass nearly
        // un-sagged, then the gain blooms down over the sustained tail.
        func renderBurst(sagAmt: Double) -> [Float] {
            let valve = ValveAmplifier(sampleRate: sr)
            var params = valve.defaultParams
            params["valve_bias"] = 0.7        // off-center: the old curve's
            params["valve_sag_amt"] = sagAmt  // standing DC pre-charged here
            params["valve_sag_atk"] = 30
            params["valve_mix"] = 1.0
            params["valve_out_gain"] = 1.0
            params["valve_even"] = 0.0
            valve.updateParams(params)
            let silence = Int(Float(sr) * 1.0)
            let burst = renderSine(freq: 200, amp: 0.6, seconds: 0.5, sr: Float(sr))
            var l = [Float](repeating: 0, count: silence) + burst
            var r = l
            valve.process(left: &l, right: &r, frameCount: l.count, sampleRate: sr)
            return l
        }
        func meanAbs(_ s: ArraySlice<Float>) -> Float {
            s.reduce(Float(0)) { $0 + abs($1) } / Float(s.count)
        }
        let silence = Int(Float(sr) * 1.0)
        let burstLen = Int(Float(sr) * 0.5)
        let sagged = renderBurst(sagAmt: 1.0)
        let unsagged = renderBurst(sagAmt: 0.0)

        let headMean = meanAbs(sagged[silence..<(silence + Int(0.005 * Float(sr)))])
        let tailMean = meanAbs(sagged[(silence + burstLen - Int(0.05 * Float(sr)))...])
        #expect(headMean >= 1.5 * tailMean,
                "Burst head mean |out| (\(headMean)) should be >= 1.5x settled tail (\(tailMean)) -- sag must bloom")

        // The direct no-pre-charge contract: after 1 s of silence the sag
        // detector must be empty, so the first 5 ms with sag 1 matches the
        // sag-0 render closely. Old code: standing DC at bias 0.7 pre-charges
        // the detector during silence and the head arrives already crushed.
        let headNoSag = meanAbs(unsagged[silence..<(silence + Int(0.005 * Float(sr)))])
        #expect(headMean >= 0.7 * headNoSag,
                "Burst head with sag 1 (\(headMean)) should be >= 0.7x the sag-0 head (\(headNoSag)) -- detector must not pre-charge during silence")
    }

    // MARK: 5. EVEN knob adds no DC

    @Test("EVEN at max leaves |mean(output)| below 1e-3")
    func evenKnobAddsNoDC() {
        let out = renderValve(amp: 0.3, overrides: [
            "valve_even": 1.0, "valve_mix": 1.0, "valve_out_gain": 1.0,
            "valve_sag_amt": 0.0
        ])
        let steady = Array(out.suffix(22050))
        let mean = steady.reduce(Float(0), +) / Float(steady.count)
        #expect(abs(mean) < 1e-3,
                "EVEN stage must not inject DC: |mean| = \(abs(mean)) (audit baseline 0.092)")
    }

    // MARK: 6. The five tube presets all sound different

    @Test("All 5 tube presets differ pairwise")
    func tubePresetsDiffer() {
        func renderTube(_ idx: Double) -> [Float] {
            renderValve(amp: 0.3, seconds: 0.3, overrides: [
                "valve_tube": idx, "valve_mix": 1.0, "valve_out_gain": 1.0,
                "valve_sag_amt": 0.0, "valve_even": 0.0
            ])
        }
        let renders = (0...4).map { renderTube(Double($0)) }
        for a in 0..<4 {
            for b in (a + 1)...4 {
                var maxDiff: Float = 0
                for i in 0..<renders[a].count {
                    maxDiff = max(maxDiff, abs(renders[a][i] - renders[b][i]))
                }
                #expect(maxDiff > 1e-4,
                        "Tube presets \(a) and \(b) bit-identical (maxDiff \(maxDiff)) -- mu must shape the curve")
            }
        }
    }

    // MARK: 6b. Oversampling reduces HF alias folding at high drive

    @Test("12 kHz at high drive (class A): worst non-harmonic fold < -50 dB")
    func valveAliasingAtHighDrive() {
        // High-freq tone into the triode curve at high drive: harmonics above
        // Nyquist fold back as inharmonic images (see helper). f = 12 kHz:
        // H2 (24 kHz) -> 20.1 kHz, H3 (36 kHz) -> 8.1 kHz, etc. The dominant
        // fold lands at 8.1 kHz (H3).
        //
        // Drive 4 / BIAS 0.5 (class A) is the demanding-but-fair worst case:
        // the push-pull curve is driven hard but stays in its SMOOTH region.
        // The deeper-bias cutoff (BIAS 0.3) hits the hard `max(.,0)` corner,
        // an effectively infinite-bandwidth discontinuity that plain
        // oversampling cannot fix (it needs antiderivative AA) -- there even 4x
        // is marginally worse, a known limitation documented in
        // WaveshaperOversampler / MASTER_BUS_EFFECTS.md, not a regression in
        // the realistic operating range.
        //
        // RED baseline (pre-oversampling, measured): worst non-harmonic fold
        // = -39.2 dB rel fundamental. After 4x oversampling of the triode curve
        // + makeup + headroom tanh: -55.2 dB. Threshold -50 dB sits ~5 dB
        // inside the achieved value and ~11 dB below the red baseline. (4x, not
        // 2x: at 12 kHz the curve's harmonics exceed the 2x clean band -- 2x
        // alone gave only ~-23 dB; see WaveshaperOversampler4x.)
        let out = renderValve(freq: 12000, amp: 0.8, seconds: 0.5, overrides: [
            "valve_drive": 4.0, "valve_bias": 0.5, "valve_even": 0.0,
            "valve_sag_amt": 0.0, "valve_out_gain": 1.0, "valve_mix": 1.0,
            "valve_tube": 2  // EF86: highest mu, saturates first
        ])
        let relDb = worstNonHarmonicFoldDb(out, fundamental: 12000, sr: sr)
        #expect(relDb < -50,
                "Worst non-harmonic fold = \(relDb) dB rel fundamental; oversampling must reject below -50 dB (red baseline -39.2 dB)")
    }

    // MARK: 7. Level-neutral at defaults, independent of input level + frequency

    @Test("Enable vs bypass within +-1.5 dB at amp 0.1 and amp 0.4")
    func levelNeutralAtDefaults() {
        func deltaDb(amp: Float) -> Float {
            let out = renderValve(amp: amp, overrides: [:])  // pure defaults
            let steady = Array(out.suffix(22050))
            let input = renderSine(freq: 200, amp: amp, seconds: 0.5, sr: Float(sr))
            return rmsDb(steady) - rmsDb(input)
        }
        let quiet = deltaDb(amp: 0.1)
        let loud = deltaDb(amp: 0.4)
        #expect(abs(quiet) <= 1.5,
                "Enable vs bypass at amp 0.1: \(quiet) dB (audit: -11.7 dB at 0.01)")
        #expect(abs(loud) <= 1.5,
                "Enable vs bypass at amp 0.4: \(loud) dB (audit: +4.9 dB at 0.6)")

        // HF probe at the DEFAULT mix (0.6): the original test only probed
        // 200 Hz, where the oversampler-latency comb is just -0.15 dB -- the
        // blind spot that let the dry/wet misalignment ship. At amp 0.05 the
        // valve is essentially linear unity gain (curve normalized to unity
        // small-signal, headroom tanh transparent below |x| ~ 0.37), so the
        // mix-0.6 output must stay within +-1.5 dB of bypass at 5 kHz too.
        // RED (undelayed dry): -16 dB notch near 5 kHz from the comb.
        func deltaDbAt(freq: Float, amp: Float) -> Float {
            let out = renderValve(freq: freq, amp: amp, overrides: [:])
            let steady = Array(out.suffix(22050))
            let bin = Int((freq * Float(steady.count) / Float(sr)).rounded())
            let outAmp = harmonicAmplitude(signal: steady, bin: bin,
                                           fundamental: freq, sr: Float(sr))
            return 20 * log10(max(outAmp, 1e-12) / amp)
        }
        let hf = deltaDbAt(freq: 5000, amp: 0.05)
        #expect(abs(hf) <= 1.5,
                "Enable vs bypass at 5 kHz, mix 0.6: \(hf) dB (red: -16 dB comb notch from oversampler latency)")
    }

    // MARK: 8. Dry path is delay-compensated for the oversampler latency

    /// Guard test: assert that the hard-coded dry-delay ring buffer length in
    /// ValveAmplifier exactly matches WaveshaperOversampler4x.groupDelaySamples.
    ///
    /// ValveAmplifier stores `dryLineL/R` as `[Float]` arrays of length
    /// `WaveshaperOversampler4x.groupDelaySamples` (referenced via the static
    /// constant `dryDelay`).  If the FIR tap count in WaveshaperOversampler.swift
    /// changes (e.g. a longer halfband), `groupDelaySamples` updates automatically.
    /// This test ensures the dry-delay buffer stays in sync rather than drifting
    /// to a stale hard-coded literal.
    ///
    /// Implementation: ValveAmplifier exposes `dryDelayLength` as an internal
    /// `@testable` property so we can check the buffer size headlessly.
    @Test("Valve dry-delay length matches oversampler group delay constant")
    func valveGroupDelayMatchesHardcode() {
        let valve = ValveAmplifier(sampleRate: 44100)
        let actual = valve.dryDelayLength
        let expected = WaveshaperOversampler4x.groupDelaySamples
        #expect(actual == expected,
                "dryDelayLength \(actual) must equal groupDelaySamples \(expected)")
    }

    @Test("Default-mix response is comb-free at 1 kHz AND 5 kHz")
    func valveDelayCompensatedAtDefaultMix() {
        // The 4x oversampler adds 31 base samples of group delay to the WET
        // (nonlinear) path. At the DEFAULT mix (0.6) the blend dry*(1-mix) +
        // wet*mix sums an undelayed dry against a delayed wet -- a comb filter
        // with a deep HF notch (measured red: -4.95 dB @ 1 kHz, -16 dB @ 5 kHz).
        // The dry delay line re-aligns the two paths so the mix is flat.
        //
        // Reference: at a small input (amp 0.05) the wet path is near-unity
        // linear at all in-band frequencies, so a correctly time-aligned mix
        // measures ~0 dB everywhere. We assert < 1 dB deviation at both probes.
        func toneGainDb(freq: Float) -> Float {
            let amp: Float = 0.05
            let out = renderValve(freq: freq, amp: amp, seconds: 1.0, overrides: [:])
            let steady = Array(out.suffix(22050))
            let bin = Int((freq * Float(steady.count) / Float(sr)).rounded())
            let a = harmonicAmplitude(signal: steady, bin: bin,
                                      fundamental: freq, sr: Float(sr))
            return 20 * log10(max(a, 1e-12) / amp)
        }
        let g1k = toneGainDb(freq: 1000)
        let g5k = toneGainDb(freq: 5000)
        #expect(abs(g1k) < 1.0,
                "1 kHz at mix 0.6: \(g1k) dB (red comb: -4.95 dB)")
        #expect(abs(g5k) < 1.0,
                "5 kHz at mix 0.6: \(g5k) dB (red comb: -16 dB)")
    }
}
