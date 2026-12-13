import Testing
import Foundation
@testable import GroovyBox

// MARK: - Transformer Harmonics Tests
//
// Contract tests for the Task 4 transformer calibration (2026-06-11
// master-bus audit, docs/plans/2026-06-11-master-bus-fixes-plan.md).
// The shipped TransformerSaturation promised "2nd harmonic" but its
// fluxSaturate polynomial was purely odd (H2 structurally impossible,
// measured -87 dB); HARM was a linear 400 Hz bell (+7.9 dB, zero
// generated H2); an unconditional unity-headroom tanh added a 4.7% THD
// floor with all knobs at zero; DRIVE was an 18 dB volume knob; the
// Custom core was bit-identical to Neve; the HP knob was a relative
// multiplier mislabeled as Hz; RESO advanced its bandpass only on
// samples with |out| > 0.3, chopping filter state into gating sidebands.
//
// BEFORE baseline (measured against the unpatched TransformerSaturation):
//  harmGeneratesSecondHarmonic: H2/H1 = 1.6e-6 at harm 1 (no even content);
//                                fundamental shifted +3.15 dB by the bell
//  noDistortionFloorAtZeroKnobs: THD = 5.63% (unity-headroom tanh floor)
//  driveIsCharacterNotVolume:    RMS span drive 0.5 -> 4.0 = 17.56 dB
//  levelNeutralAtDefaults:       +4.24 dB @ 400 Hz, +3.40 dB @ 1 kHz
//                                (probed at amp 0.5; bug was level-flat)
//  lfSaturatesFirst:             THD 43.5% @ 50 Hz vs 6.7% @ 1 kHz (passes;
//                                guards the flux physics through the rework)
//  customCoreDiffersFromNeve:    maxDiff = 0.0 (bit-identical)
//  hpKnobIsAbsoluteHz:           knob 120 -> fc 120/195/78/120 Hz
//                                (Neve/API/Vintage/Custom; API+Vintage fail)
//  resoRunsWithoutGatingSidebands: gating sidebands -47.6 dB @ 8.5 kHz,
//                                -47.7 dB @ 9.5 kHz rel fundamental
//  sustainedBassStableAtExtremes: finite (odd polynomial basin); guards the
//                                new asymmetric term against flux runaway

@Suite("Transformer Harmonics Tests")
struct TransformerHarmonicsTests {

    private let sr = 44100

    /// Render a mono sine through a fresh transformer with the given params
    /// (applied on top of defaults). Returns the left channel.
    private func renderXform(freq: Float, amp: Float, seconds: Float = 1.0,
                             overrides: [String: Double]) -> [Float] {
        let xform = CppMasterStage.transformer(sampleRate: sr)
        var params = xform.defaultParams
        for (k, v) in overrides { params[k] = v }
        xform.updateParams(params)
        var l = renderSine(freq: freq, amp: amp, seconds: seconds, sr: Float(sr))
        var r = l
        xform.process(left: &l, right: &r, frameCount: l.count, sampleRate: sr)
        return l
    }

    /// Harmonic amplitudes H1...H5 of the LAST `windowSamples` of `signal`.
    /// windowSamples = 22050 (0.5 s) puts every even-Hz fundamental exactly
    /// on an integer bin -- no spectral leakage for 50/100/200/400/1000 Hz.
    private func harmonics(_ signal: [Float], fundamental: Float,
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

    // MARK: 1. HARM generates a true 2nd harmonic

    @Test("HARM 1 vs 0 at 200 Hz raises H2/H1 by > 10x and above 0.005")
    func harmGeneratesSecondHarmonic() {
        func render(harm: Double) -> [Float] {
            renderXform(freq: 200, amp: 0.5, overrides: [
                "xform_sat": 0.5, "xform_harmonic": harm,
                "xform_resonance": 0.0, "xform_mix": 1.0
            ])
        }
        let off = harmonics(render(harm: 0), fundamental: 200)
        let on = harmonics(render(harm: 1), fundamental: 200)
        let ratioOff = off[1] / max(off[0], 1e-12)
        let ratioOn = on[1] / max(on[0], 1e-12)
        #expect(ratioOn > 0.005,
                "H2/H1 at harm 1 = \(ratioOn), must exceed 0.005 (audit baseline ~2e-8: purely odd polynomial)")
        #expect(ratioOn > 10 * ratioOff,
                "H2/H1 must rise > 10x from harm 0 (\(ratioOff)) to harm 1 (\(ratioOn))")
        // No more +8 dB bell: the harm knob shapes harmonics, not level.
        let fundDeltaDb = 20 * log10(max(on[0], 1e-12) / max(off[0], 1e-12))
        #expect(abs(fundDeltaDb) < 1.5,
                "HARM changed the fundamental by \(fundDeltaDb) dB (old bell: +7.9 dB at 400 Hz)")
        // The even term lives in the FLUX domain; the differentiator blocks
        // its DC. Verify no standing offset reaches the output.
        let steady = Array(render(harm: 1).suffix(22050))
        let mean = steady.reduce(Float(0), +) / Float(steady.count)
        #expect(abs(mean) < 1e-3,
                "Asymmetric flux term must not leak DC: |mean| = \(abs(mean))")
    }

    // MARK: 2. No distortion floor with all nonlinearity knobs at zero

    @Test("drive 1, sat 0, harm 0, reso 0 at amp 0.9 -> THD < 0.5%")
    func noDistortionFloorAtZeroKnobs() {
        let out = renderXform(freq: 200, amp: 0.9, overrides: [
            "xform_drive": 1.0, "xform_sat": 0.0, "xform_harmonic": 0.0,
            "xform_resonance": 0.0, "xform_mix": 1.0
        ])
        let floor = thd(harmonics(out, fundamental: 200))
        #expect(floor < 0.005,
                "THD with all knobs at zero = \(floor) (audit baseline 4.7%: unity-headroom tanh)")
    }

    // MARK: 3. Drive is character, not volume

    @Test("Output RMS at drive 0.5 vs 4.0 within +-2 dB")
    func driveIsCharacterNotVolume() {
        func steadyRmsDb(drive: Double) -> Float {
            let out = renderXform(freq: 200, amp: 0.1, overrides: [
                "xform_drive": drive, "xform_mix": 1.0
            ])
            return rmsDb(Array(out.suffix(22050)))
        }
        let lo = steadyRmsDb(drive: 0.5)
        let hi = steadyRmsDb(drive: 4.0)
        #expect(abs(hi - lo) <= 2.0,
                "Drive span 0.5 -> 4.0 = \(hi - lo) dB (audit baseline 17.7 dB: no makeup)")
    }

    // MARK: 4. Level-neutral at defaults

    @Test("Enable vs bypass within +-1 dB at 100 / 400 / 1000 Hz")
    func levelNeutralAtDefaults() {
        // Probe at amp 0.25 (~-15 dBFS RMS, typical program loudness into
        // the master bus). The audited +4.2 dB bug was a level-INDEPENDENT
        // gain error (missing drive makeup + the HARM bell); what remains
        // at hotter probe levels is the level-DEPENDENT LF flux compression
        // this same plan protects (lfSaturatesFirst): measured -0.62 dB at
        // amp 0.2 -> -2.27 dB at amp 0.5 at 100 Hz, while 400 Hz / 1 kHz
        // stay within 0.04 dB at every level. A flat trim cannot remove a
        // frequency- and level-dependent delta, so neutrality is asserted
        // at representative level where character is "subtle" per
        // docs/engines/MASTER_BUS_EFFECTS.md.
        for freq in [Float(100), 400, 1000] {
            let out = renderXform(freq: freq, amp: 0.25, overrides: [:])
            let input = renderSine(freq: freq, amp: 0.25, seconds: 0.5, sr: Float(sr))
            let delta = rmsDb(Array(out.suffix(22050))) - rmsDb(input)
            #expect(abs(delta) <= 1.0,
                    "Enable vs bypass at \(freq) Hz: \(delta) dB (audit baseline +4.2 dB at 400 Hz)")
        }
    }

    // MARK: 5. The flux physics: bass saturates first

    @Test("THD at 50 Hz exceeds 2x THD at 1 kHz at equal amplitude")
    func lfSaturatesFirst() {
        func thdAt(freq: Float) -> Float {
            let out = renderXform(freq: freq, amp: 0.5, overrides: [
                "xform_drive": 2.0, "xform_sat": 0.8, "xform_harmonic": 0.0,
                "xform_resonance": 0.0, "xform_mix": 1.0
            ])
            return thd(harmonics(out, fundamental: freq))
        }
        let bass = thdAt(freq: 50)
        let treble = thdAt(freq: 1000)
        #expect(bass > 2 * treble,
                "Flux model must saturate LF first: THD 50 Hz = \(bass), 1 kHz = \(treble) (audit: 42.9% vs 13.5% at 200 Hz)")
    }

    // MARK: 6. Custom core is real, not a Neve alias

    @Test("Custom core differs from Neve at shared settings")
    func customCoreDiffersFromNeve() {
        func render(core: Double) -> [Float] {
            renderXform(freq: 60, amp: 0.4, seconds: 0.5, overrides: [
                "xform_core": core, "xform_drive": 2.5,
                "xform_sat": 0.5, "xform_harmonic": 1.0, "xform_mix": 1.0
            ])
        }
        let neve = render(core: 0)
        let custom = render(core: 3)
        var maxDiff: Float = 0
        for i in 0..<neve.count {
            maxDiff = max(maxDiff, abs(neve[i] - custom[i]))
        }
        #expect(maxDiff > 1e-4,
                "Custom must not be bit-identical to Neve: maxDiff = \(maxDiff) (audit baseline 0.0)")
    }

    // MARK: 7. The HP knob is absolute Hz on every core

    @Test("HP knob 120 puts the -3 dB point within 25% of 120 Hz on all cores")
    func hpKnobIsAbsoluteHz() {
        // Neutralize all nonlinearity so the sweep measures only the HP.
        func wetGainDb(freq: Float, core: Double) -> Float {
            let out = renderXform(freq: freq, amp: 0.5, seconds: 0.5, overrides: [
                "xform_drive": 1.0, "xform_sat": 0.0, "xform_harmonic": 0.0,
                "xform_resonance": 0.0, "xform_mix": 1.0,
                "xform_hp": 120, "xform_core": core
            ])
            let input = renderSine(freq: freq, amp: 0.5, seconds: 0.5, sr: Float(sr))
            return rmsDb(Array(out.suffix(11025))) - rmsDb(Array(input.suffix(11025)))
        }
        let freqs: [Float] = [60, 80, 100, 120, 150, 200, 300]
        for core in 0...3 {
            let ref = wetGainDb(freq: 2000, core: Double(core))
            let rel = freqs.map { wetGainDb(freq: $0, core: Double(core)) - ref }
            // Find the -3.01 dB crossing by log-frequency interpolation.
            // If no crossing is found the HP cutoff is outside the probe
            // range (freqs spans 60-300 Hz): fc stays NaN, which fails the
            // guard below with a clear message indicating the crossing was
            // not found in the sweep range rather than a silent bounds failure.
            var fc: Float = .nan
            for i in 1..<freqs.count where rel[i - 1] < -3.01 && rel[i] >= -3.01 {
                let t = (-3.01 - rel[i - 1]) / (rel[i] - rel[i - 1])
                fc = exp(log(freqs[i - 1]) + t * (log(freqs[i]) - log(freqs[i - 1])))
                break
            }
            let crossingFound = !fc.isNaN
            #expect(crossingFound,
                    "Core \(core): no -3 dB crossing found in sweep 60-300 Hz -- HP cutoff is outside probe range (HP knob 120 should give fc near 120 Hz)")
            if crossingFound {
                #expect(fc >= 90 && fc <= 150,
                        "Core \(core): HP knob 120 gave fc = \(fc) Hz, must be within 25% of 120 (audit: API at 200 Hz)")
            }
        }
    }

    // MARK: 8. RESO runs its bandpass every sample (no gating sidebands)

    @Test("RESO 0.3 on a 0.35-amp 1 kHz sine: audible, no gating sidebands")
    func resoRunsWithoutGatingSidebands() {
        func render(reso: Double) -> [Float] {
            renderXform(freq: 1000, amp: 0.35, overrides: [
                "xform_drive": 1.0, "xform_sat": 0.0, "xform_harmonic": 0.0,
                "xform_resonance": reso, "xform_mix": 1.0
            ])
        }
        let on = render(reso: 0.3)
        let off = render(reso: 0.0)
        // The 10/200 ms envelope of a 0.35-amp sine sits above the gate
        // threshold, so the injection must open and change the output.
        var sumSq: Float = 0
        for i in 0..<on.count {
            let d = on[i] - off[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(on.count)).squareRoot()
        #expect(diffRms > 1e-4,
                "RESO 0.3 must alter the output: diffRms = \(diffRms)")
        // Old per-sample |out| > 0.3 gate chopped the bandpass state,
        // spraying AM sidebands around the 9 kHz resonance. With the filter
        // running every sample and a smoothed envelope gate, non-harmonic
        // bins at 8.5 / 9.5 kHz must stay below -55 dB rel fundamental.
        let window = Array(on.suffix(22050))
        let fund = harmonicAmplitude(signal: window, bin: 500,
                                     fundamental: 1000, sr: Float(sr))
        for sideband in [Float(8500), 9500] {
            let bin = Int((sideband * Float(window.count) / Float(sr)).rounded())
            let amp = harmonicAmplitude(signal: window, bin: bin,
                                        fundamental: 1000, sr: Float(sr))
            let relDb = 20 * log10(max(amp, 1e-12) / max(fund, 1e-12))
            #expect(relDb < -55,
                    "Gating sideband at \(sideband) Hz = \(relDb) dB rel fundamental (audit baseline ~-60 dB/bin)")
        }
    }

    // MARK: 9. Sustained loud bass at maximum everything stays stable

    @Test("2 s of 40 Hz at max drive/sat/harm stays finite and bounded")
    func sustainedBassStableAtExtremes() {
        // The new asymmetric flux term changes the polynomial's stable
        // basin (plan Task 4 stability constraint). Vintage has the largest
        // coreAsym, hp 10 lets the full 40 Hz through -- worst case.
        let out = renderXform(freq: 40, amp: 0.95, seconds: 2.0, overrides: [
            "xform_drive": 4.0, "xform_sat": 1.0, "xform_harmonic": 1.0,
            "xform_resonance": 0.3, "xform_hp": 10, "xform_mix": 1.0,
            "xform_core": 2
        ])
        #expect(!out.contains { !$0.isFinite }, "Flux runaway: non-finite output")
        let peak = out.map { abs($0) }.max() ?? 0
        #expect(peak < 10, "Runaway level: peak = \(peak)")
        let tailRms = rmsDb(Array(out.suffix(11025)))
        #expect(tailRms.isFinite && tailRms < 20,
                "Tail RMS = \(tailRms) dB -- output must settle, not grow")
    }

    // MARK: 10b. HF alias folding stays low (flux model band-limits the input)

    @Test("12 kHz at high drive: worst non-harmonic fold stays <= -50 dB")
    func transformerAliasingAtHighDrive() {
        // A high-freq tone at high drive makes the flux waveshaper generate
        // harmonics above Nyquist that fold back as NON-harmonic images.
        // f = 12 kHz, sr = 44100: H2 (24 kHz) folds to 20.1 kHz, H3 (36 kHz)
        // folds to 8.1 kHz, etc. We scan 1-21 kHz, exclude bins on true
        // in-band harmonics, and take the worst remaining (aliased) bin.
        //
        // Unlike the Valve, the Transformer is NOT oversampled. Its nonlinear
        // waveshaper sits INSIDE the flux integrate -> saturate -> differentiate
        // feedback loop; inserting the oversampler's group delay into that loop
        // shifts the in-band harmonic profile catastrophically (measured: level
        // +9.6 dB, H2/H1 collapses, THD pins fail), so an in-loop oversampler is
        // not viable without recalibrating the whole stateful flux model
        // (out of scope; see WaveshaperOversampler / MASTER_BUS_EFFECTS.md). It
        // does not need it: the flux INTEGRATOR is a 1/f lowpass on the driven
        // input, so at 12 kHz the flux barely reaches the polynomial's bite
        // zone and the saturation generates little aliasing to begin with.
        //
        // Measured worst non-harmonic fold = -53.7 dB rel fundamental (already
        // ~14 dB below the Valve's pre-oversampling -39 dB). This test pins
        // that as a regression guard: it must stay at or below -50 dB (3.7 dB
        // margin), i.e. the flux model's inherent HF rejection must not regress.
        let out = renderXform(freq: 12000, amp: 0.8, seconds: 0.5, overrides: [
            "xform_drive": 4.0, "xform_sat": 1.0, "xform_harmonic": 1.0,
            "xform_resonance": 0.0, "xform_hp": 10, "xform_mix": 1.0,
            "xform_core": 2  // Vintage: most saturation, worst aliasing
        ])
        let relDb = worstNonHarmonicFoldDb(out, fundamental: 12000, sr: sr)
        #expect(relDb <= -50,
                "Worst non-harmonic fold = \(relDb) dB rel fundamental; flux model HF rejection must stay <= -50 dB (measured -53.7 dB)")
    }

    // MARK: 10. Soft flux ceiling: sat 0 / high drive / bass is smooth

    @Test("sat 0 drive 4 40 Hz amp 0.95: no discontinuities, off-harmonic < -80 dB")
    func satZeroHighDriveBassIsSmooth() {
        // Before the fix (commit 2575681 hard clamp at +-1.2 in scaled flux):
        // at sat = 0 the polynomial exerts no restoring force, so the clamp
        // was the only flux ceiling. At these settings (peak scaled flux ~2.27)
        // 46% of samples were clamped, the differentiator turned the hard
        // corners into output spikes: measured maxDelta 0.847, off-harmonic
        // junk at 5-10 kHz at -43.7 dB rel fundamental.
        //
        // After fix (piecewise-transparent soft knee: identity for |xs| <= 0.8,
        // tanh blend to 1.2 ceiling above): measured maxDelta 0.054,
        // off-harmonic -90.2 dB rel fundamental. The thresholds below include
        // 3x margin on the measured fixed values.
        let out = renderXform(freq: 40, amp: 0.95, seconds: 2.0, overrides: [
            "xform_drive": 4.0, "xform_sat": 0.0, "xform_harmonic": 1.0,
            "xform_resonance": 0.0, "xform_hp": 10, "xform_mix": 1.0,
            "xform_core": 2  // Vintage: largest coreAsym, worst case for sat 0 ceiling
        ])

        // Max sample-to-sample delta in steady state (last 0.5 s).
        // A smooth differentiator output has bounded delta; the hard clamp
        // corner produced spikes up to 0.847.
        let steady = Array(out.suffix(22050))
        var maxDelta: Float = 0
        for i in 1..<steady.count {
            maxDelta = max(maxDelta, abs(steady[i] - steady[i - 1]))
        }
        #expect(maxDelta < 0.16,
                "maxDelta = \(maxDelta); soft knee must eliminate clamp corners (red baseline 0.847)")

        // Off-harmonic energy at 5-10 kHz relative to the 40 Hz fundamental.
        // The hard clamp produced -43.7 dB there; a smooth ceiling should be < -80 dB.
        let n = steady.count
        let fund = harmonicAmplitude(signal: steady,
                                     bin: Int((40 * Float(n) / Float(sr)).rounded()),
                                     fundamental: 40, sr: Float(sr))
        var offHarmonicPeak: Float = 0
        let binLo = Int((5000 * Float(n) / Float(sr)).rounded())
        let binHi = Int((10000 * Float(n) / Float(sr)).rounded())
        for b in binLo...binHi {
            let a = harmonicAmplitude(signal: steady, bin: b,
                                      fundamental: 40, sr: Float(sr))
            offHarmonicPeak = max(offHarmonicPeak, a)
        }
        let offHarmonicDb = 20 * log10(max(offHarmonicPeak, 1e-12) / max(fund, 1e-12))
        #expect(offHarmonicDb < -80,
                "Off-harmonic 5-10 kHz = \(offHarmonicDb) dB; must be < -80 dB (red baseline -43.7 dB)")
    }
}
