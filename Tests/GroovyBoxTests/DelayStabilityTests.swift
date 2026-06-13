import Foundation
import Testing
@testable import GroovyBox

// MARK: - Delay Stability, NaN Recovery, and Stereo-Separation Tests
//
// Red baselines recorded 2026-06-12 (before fixes):
//
//   nanRecovery_euclid    FAIL  -- lpStateL/R absorbs NaN, re-poisons every write; permanent
//   nanRecovery_perBand   FAIL  -- band[*].lpL/R permanently NaN; shared crossover state amplifies
//   nanRecovery_bbd_mn3005 FAIL -- tanhApprox(NaN)=NaN; chips 0,1,2 permanent; chip 3 survives
//   nanRecovery_bbd_sad1024 FAIL -- same root cause as MN3005 (chip 2)
//   nanRecovery_pitchShift FAIL -- lpState absorbs NaN, re-poisons feedback path; permanent
//   nanRecovery_waveguide  PASS  -- clamp +-2 breaks NaN cycle (passes accidentally)
//   stabilityHammer_euclid  FAIL -- fbEff=feedback*tapGainSum; at defaults tapGainSum~2.72 -> Inf at 9 s
//   stabilityHammer_perBand FAIL -- bandGains[i]=feedback*tilt^i; at max knobs gain sum ~2.87 -> 1.26e21
//   stabilityHammer_waveguide PASS -- lineGains < 1 keeps loop stable; clamp guards the rest
//   stabilityHammer_bbd     PASS  -- shift-register gain bounded by feedback <= 0.98
//   stabilityHammer_pitchShift PASS -- feedback clamped to 0.95
//   perBandStereoSeparation  FAIL -- ONE crossover biquad set shared L/R; impulse L leaks -9.4 dB into R
//
// 8 failing tests listed above (all green after fixes in this branch).

@Suite("Delay Stability Tests")
struct DelayStabilityTests {

    // MARK: - Shared helpers
    // driveDelayEngine / driveDelayEngineStereo / driveReverbEngine are module-level
    // functions in DSPProbeHelpers.swift (shared with five upcoming suites).

    /// Build a signal: one NaN sample followed by `seconds` of clean sine at `amp`.
    private func nanThenClean(amp: Float = 0.3, freq: Float = 440,
                               seconds: Float = 2, sr: Int = 44100) -> [Float] {
        let clean = renderSine(freq: freq, amp: amp, seconds: seconds, sr: Float(sr))
        return [Float.nan] + clean
    }

    // MARK: - NaN recovery: EuclideanDelay

    @Test("NaN recovery: EuclideanDelay clears and stays finite")
    func nanRecovery_euclid() {
        let engine = EuclideanDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_steps": 8, "dl_taps": 3, "dl_time": 50,
            "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        // Last 0.5 s (22050 samples) must all be finite after recovery
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "EuclideanDelay must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: PerBandDelay

    @Test("NaN recovery: PerBandDelay clears and stays finite")
    func nanRecovery_perBand() {
        let engine = PerBandDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_bands": 3, "dl_base": 80, "dl_spread": 120,
            "dl_feedback": 0.4, "dl_tilt": 0.85, "dl_filter": 5000, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "PerBandDelay must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: BBD chips 0-2

    @Test("NaN recovery: BBDDelay MN3005 (chip 0) clears and stays finite")
    func nanRecovery_bbd_mn3005() {
        let engine = BBDDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_chip": 0, "dl_time": 200, "dl_feedback": 0.5,
            "dl_drive": 1.0, "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "BBD MN3005 must recover from NaN within 1.5 s")
    }

    @Test("NaN recovery: BBDDelay SAD1024 (chip 2) clears and stays finite")
    func nanRecovery_bbd_sad1024() {
        let engine = BBDDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_chip": 2, "dl_time": 50, "dl_feedback": 0.5,
            "dl_drive": 1.0, "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "BBD SAD1024 must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: PitchShiftDelay

    @Test("NaN recovery: PitchShiftDelay clears and stays finite")
    func nanRecovery_pitchShift() {
        let engine = PitchShiftDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_time": 200, "dl_shift": 7, "dl_feedback": 0.5,
            "dl_grain": 60, "dl_filter": 12000, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "PitchShiftDelay must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: WaveguideDelay (should pass before and after)

    @Test("NaN recovery: WaveguideDelay stays finite (clamp guard)")
    func nanRecovery_waveguide() {
        let engine = WaveguideDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 1, "dl_loss": 0.93,
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "WaveguideDelay must recover from NaN (clamp should guard it)")
    }

    // MARK: - Stability hammer: EuclideanDelay

    @Test("Stability hammer: EuclideanDelay bounded at max knobs (10 s)")
    func stabilityHammer_euclid() {
        let engine = EuclideanDelay(sampleRate: 44100)
        // Max knobs: feedback=0.99, decay=0.99, taps=16 -> tapGainSum ~ 14 -> Inf
        engine.updateParams([
            "dl_steps": 16, "dl_taps": 16, "dl_time": 60,
            "dl_feedback": 0.99, "dl_decay": 0.99, "dl_filter": 8000, "dl_mix": 1.0
        ])
        let sr = 44100
        let durationSamples = sr * 10
        let input = [Float](repeating: 0.8, count: durationSamples)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "EuclideanDelay must not produce NaN at max knobs over 10 s")
        // audit: Inf at 9 s -- bound to < 4.0 after fix
        #expect(absPeak < 4.0, "EuclideanDelay peak must stay < 4.0 at max knobs (was Inf)")
    }

    // MARK: - Stability hammer: PerBandDelay

    @Test("Stability hammer: PerBandDelay bounded at max knobs (10 s)")
    func stabilityHammer_perBand() {
        let engine = PerBandDelay(sampleRate: 44100)
        // Max knobs: feedback=0.99, tilt=0.99 -> bandGains[3] ~ 0.97 but sum ~ 3.8 -> diverges
        engine.updateParams([
            "dl_bands": 4, "dl_base": 80, "dl_spread": 200,
            "dl_feedback": 0.99, "dl_tilt": 0.99, "dl_filter": 5000, "dl_mix": 1.0
        ])
        let sr = 44100
        let durationSamples = sr * 10
        let input = [Float](repeating: 0.8, count: durationSamples)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "PerBandDelay must not produce NaN at max knobs over 10 s")
        // audit: 1.26e21 -- bound to < 4.0 after fix
        #expect(absPeak < 4.0, "PerBandDelay peak must stay < 4.0 at max knobs (was 1.26e21)")
    }

    // MARK: - Stability hammer: WaveguideDelay (should pass before and after)

    @Test("Stability hammer: WaveguideDelay bounded at max knobs (10 s)")
    func stabilityHammer_waveguide() {
        let engine = WaveguideDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_freq": 40, "dl_preset": 2, "dl_loss": 0.9999,
            "dl_impedance": 10, "dl_drive": 3.0, "dl_mix": 1.0
        ])
        let sr = 44100
        let durationSamples = sr * 10
        let input = [Float](repeating: 0.8, count: durationSamples)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "WaveguideDelay must not produce NaN at max knobs")
        #expect(absPeak < 4.0, "WaveguideDelay peak must stay < 4.0")
    }

    // MARK: - Stability hammer: BBDDelay

    // Green pin: shift-register gain is bounded by feedback <= 0.98 (clamped in
    // updateParams), so the BBD loop is inherently stable at max knobs.
    // See suite header for red-baseline audit.
    @Test("Stability hammer: BBDDelay bounded at max knobs (10 s)")
    func stabilityHammer_bbd() {
        let engine = BBDDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_chip": 0, "dl_time": 1,
            "dl_feedback": 0.99, "dl_drive": 3.0, "dl_tone": 1.0,
            "dl_lfo_rate": 10, "dl_lfo_depth": 0.5, "dl_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "BBDDelay must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "BBDDelay peak must stay < 4.0 at max knobs (feedback clamped to 0.98)")
    }

    // MARK: - Stability hammer: PitchShiftDelay

    // Green pin: feedback is clamped to 0.95 in updateParams (UI max is 0.85).
    // The shimmer loop decays on each echo and does not diverge to Inf or NaN.
    //
    // Bound derivation (feedback=0.85, UI max):
    //   steady-state output amplitude = input / (1 - fb) = 0.8 / 0.15 ~ 5.33
    //   test bound: 8.0 -- ~50% margin above theoretical steady-state.
    //   Engine is stable-but-loud by design; no loop limiter (2026-06-12 audit).
    //
    // See suite header for red-baseline audit.
    @Test("Stability hammer: PitchShiftDelay bounded at UI-max feedback (10 s)")
    func stabilityHammer_pitchShift() {
        let engine = PitchShiftDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_time": 500, "dl_shift": 12,
            "dl_feedback": 0.85, "dl_grain": 200, "dl_filter": 20000, "dl_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "PitchShiftDelay must not produce NaN over 10 s")
        // Bound: 0.8/(1-0.85) ~ 5.33 steady-state; 8.0 gives ~50% headroom.
        #expect(absPeak < 8.0, "PitchShiftDelay peak must stay < 8.0 at feedback=0.85 (steady-state ~5.33)")
    }

    // Engine-side clamp test: feedback=0.95 is the hard clamp applied in
    // updateParams (reachable via presets/dict, bypassing the UI max of 0.85).
    // Steady-state = 0.8/(1-0.95) ~ 16 -- loud but finite.
    // This test asserts finite-only (no peak bound) to document the behaviour
    // without implying the output is at a safe listening level.
    @Test("Stability hammer: PitchShiftDelay finite at engine-clamp feedback (10 s)")
    func stabilityHammer_pitchShift_engineClamp() {
        let engine = PitchShiftDelay(sampleRate: 44100)
        engine.updateParams([
            "dl_time": 500, "dl_shift": 12,
            "dl_feedback": 0.95, "dl_grain": 200, "dl_filter": 20000, "dl_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let hasNaN = output.contains { !$0.isFinite }
        // Steady-state ~ 16 at feedback=0.95 -- no peak bound, finite-only assertion.
        #expect(!hasNaN, "PitchShiftDelay must stay finite at engine-clamp feedback=0.95 over 10 s")
    }

    // MARK: - Stereo separation: PerBandDelay

    @Test("PerBandDelay stereo separation: L impulse does not bleed into R (< -40 dB)")
    func perBandStereoSeparation() {
        let engine = PerBandDelay(sampleRate: 44100)
        // feedback=0, mix=1 so we see raw wet band signal without recirculation
        engine.updateParams([
            "dl_bands": 3, "dl_base": 80, "dl_spread": 120,
            "dl_feedback": 0.0, "dl_tilt": 0.85, "dl_filter": 5000, "dl_mix": 1.0
        ])
        // L = impulse; R = silence
        let sr = 44100
        let n = sr  // 1 second
        var signalL = [Float](repeating: 0, count: n)
        let signalR = [Float](repeating: 0, count: n)
        signalL[0] = 1.0

        let (outL, outR) = driveDelayEngineStereo(engine,
                                                   signalL: signalL,
                                                   signalR: signalR,
                                                   sampleRate: sr)

        // Compute energy: skip dry portion (sample 0), look at wet echoes
        let lEnergy = outL[100...].reduce(0) { $0 + $1 * $1 }
        let rEnergy = outR[100...].reduce(0) { $0 + $1 * $1 }

        guard lEnergy > 1e-12 else {
            Issue.record("L energy too low to measure separation -- check engine setup")
            return
        }

        let ratioDb = 10 * log10(max(rEnergy, 1e-20) / lEnergy)
        // audit: -9.4 dB bleed due to shared crossover state; target < -40 dB
        #expect(ratioDb < -40,
                "R wet energy must be < -40 dB rel L (was -9.4 dB before fix); got \(ratioDb) dB")
    }

    // =========================================================================
    // MARK: - Reverb NaN recovery
    //
    // Red baselines recorded 2026-06-12 (before fixes):
    //
    //   nanRecovery_fdn        FAIL  -- lossStates absorbs NaN, re-poisons every line read; permanent
    //   nanRecovery_diffusion  FAIL  -- combStates absorbs NaN, re-poisons comb feedback; permanent
    //   nanRecovery_plate      FAIL  -- prevTankL/R absorbs NaN, re-poisons tank feedback; permanent
    //   nanRecovery_spring     FAIL  -- springState/lpState absorbs NaN, feedback loop; permanent
    //   nanRecovery_modal      FAIL  -- biquad x1/x2/y1/y2 states absorb NaN; permanent
    //   nanRecovery_granular   PASS  -- guarded feedback path: per-block NaN guard clears
    //                                    fbInject/HP state + buffers + voices on poison
    //
    //   stabilityHammer_fdn       PASS  -- lineGains < 1 (exp formula); bounded
    //   stabilityHammer_diffusion PASS  -- combGains < 1; bounded
    //   stabilityHammer_plate     PASS  -- tankFb < 1; bounded
    //   stabilityHammer_spring    PASS  -- feedback < 1 (exp formula); bounded
    //   stabilityHammer_modal     PASS  -- biquad peak response bounded by soft clip
    //   stabilityHammer_granular  PASS  -- read-only grain accumulation, scale < 1
    //
    //   modalParamDragKeepsTail   FAIL  -- rebuild with removeAll/append zeros biquad state;
    //                                       tail drops from -62.5 dB to -240 dB (ring killed)
    // =========================================================================

    // driveReverbEngine is the module-level function in DSPProbeHelpers.swift.

    // MARK: - NaN recovery: FDNReverb

    @Test("NaN recovery: FDNReverb clears and stays finite")
    func nanRecovery_fdn() {
        // audit: lossStates absorbs NaN; permanent NaN 2 s after one bad sample
        let engine = FDNReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "FDNReverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: DiffusionReverb

    @Test("NaN recovery: DiffusionReverb clears and stays finite")
    func nanRecovery_diffusion() {
        // audit: combStates absorbs NaN; permanent via feedback
        let engine = DiffusionReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7,
            "rv_damping": 0.4, "rv_mod": 0.2,
            "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "DiffusionReverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: PlateReverb

    @Test("NaN recovery: PlateReverb clears and stays finite")
    func nanRecovery_plate() {
        // audit: prevTankL/R absorbs NaN; permanent via tank feedback loop
        let engine = PlateReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35,
            "rv_diffusion": 0.75, "rv_mod": 0.25,
            "rv_low_cut": 100, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "PlateReverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: SpringReverb

    @Test("NaN recovery: SpringReverb clears and stays finite")
    func nanRecovery_spring() {
        // audit: springState/lpState absorbs NaN; permanent via feedback loop
        let engine = SpringReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "SpringReverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: ModalReverb

    @Test("NaN recovery: ModalReverb clears and stays finite")
    func nanRecovery_modal() {
        // audit: biquad x1/x2/y1/y2 states absorb NaN; permanent -- NaN*coeff=NaN
        let engine = ModalReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "ModalReverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: GranularReverb (guarded feedback path)

    @Test("NaN recovery: GranularReverb clears guarded feedback and stays finite")
    func nanRecovery_granular() {
        // Task 7 added a real DECAY feedback loop (fbInject/HP state recirculated
        // through the grain buffer). The per-block NaN guard clears that state plus
        // the buffers and active voices on poison, so the tail recovers.
        let engine = GranularReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.5, "rv_density": 0.6, "rv_grain": 120,
            "rv_decay": 3.0, "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "GranularReverb must recover from NaN within 1.5 s (guarded feedback path)")
    }

    // =========================================================================
    // MARK: - Reverb stability hammers (regression pins -- should pass before AND after)
    // =========================================================================

    @Test("Stability hammer: FDNReverb bounded at max knobs (10 s)")
    func stabilityHammer_fdn() {
        let engine = FDNReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 3.0, "rv_predelay": 100, "rv_decay": 20,
            "rv_damping": 0.0, "rv_diffusion": 1.0,
            "rv_low_cut": 20, "rv_high_cut": 20000, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "FDNReverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "FDNReverb peak must stay < 4.0 at max knobs (lineGains bounded by exp)")
    }

    @Test("Stability hammer: DiffusionReverb bounded at max knobs (10 s)")
    func stabilityHammer_diffusion() {
        let engine = DiffusionReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 2.0, "rv_decay": 8.0, "rv_diffusion": 1.0,
            "rv_damping": 0.0, "rv_mod": 1.0,
            "rv_low_cut": 20, "rv_high_cut": 20000, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "DiffusionReverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "DiffusionReverb peak must stay < 4.0 at max knobs")
    }

    @Test("Stability hammer: PlateReverb bounded at max knobs (10 s)")
    func stabilityHammer_plate() {
        let engine = PlateReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 2.0, "rv_decay": 10.0, "rv_damping": 0.0,
            "rv_diffusion": 1.0, "rv_mod": 1.0,
            "rv_low_cut": 20, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "PlateReverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "PlateReverb peak must stay < 4.0 at max knobs")
    }

    @Test("Stability hammer: SpringReverb bounded at max knobs (10 s)")
    func stabilityHammer_spring() {
        let engine = SpringReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_tension": 1.0, "rv_decay": 8.0, "rv_bounce": 1.0,
            "rv_tone": 1.0, "rv_damping": 0.0, "rv_drive": 3.0, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "SpringReverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "SpringReverb peak must stay < 4.0 at max knobs")
    }

    @Test("Stability hammer: ModalReverb bounded at max knobs (10 s)")
    func stabilityHammer_modal() {
        let engine = ModalReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_decay": 10.0, "rv_damping": 0.0, "rv_tone": 4000,
            "rv_modes": 3, "rv_inharm": 1.0, "rv_drive": 3.0, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "ModalReverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "ModalReverb peak must stay < 4.0 at max knobs (soft clip guards)")
    }

    @Test("Stability hammer: GranularReverb bounded at max knobs (10 s)")
    func stabilityHammer_granular() {
        let engine = GranularReverb(sampleRate: 44100)
        engine.updateParams([
            "rv_size": 4.0, "rv_density": 1.0, "rv_grain": 500,
            "rv_decay": 10.0, "rv_pitch": 12, "rv_spread": 1.0, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "GranularReverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "GranularReverb peak must stay < 4.0 at max knobs")
    }

    // MARK: - Modal param drag keeps tail (red baseline: removeAll/append kills ring)

    @Test("Modal param drag keeps tail (TONE retune must not zero biquad state)")
    func modalParamDragKeepsTail() {
        // audit: rebuild with removeAll/append inside process() clears biquad states;
        // tail drops from -62.5 dB to -240 dB (ring killed completely).
        // After fix: updateCoefficients(from:) preserves state -> tail survives.
        let engine = ModalReverb(sampleRate: 44100)
        let blockSize = 512
        let sr = 44100

        // Block 1: prime the resonators with TONE=200, mix=1, decay=3 s
        engine.updateParams([
            "rv_decay": 3.0, "rv_damping": 0.0, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.0, "rv_drive": 1.0, "rv_mix": 1.0
        ])
        var blockL = [Float](repeating: 0, count: blockSize)
        var blockR = [Float](repeating: 0, count: blockSize)
        blockL[0] = 1.0
        engine.process(left: &blockL, right: &blockR, frameCount: blockSize, sampleRate: sr)

        // Measure tail energy at end of block 1 (last 128 samples)
        let energyBefore = blockL.suffix(128).map { $0 * $0 }.reduce(0.0 as Float, +)

        // Block 2: step TONE from 200 to 210 (a live knob drag step)
        engine.updateParams([
            "rv_decay": 3.0, "rv_damping": 0.0, "rv_tone": 210,
            "rv_modes": 0, "rv_inharm": 0.0, "rv_drive": 1.0, "rv_mix": 1.0
        ])
        var block2L = [Float](repeating: 0, count: blockSize)
        var block2R = [Float](repeating: 0, count: blockSize)
        engine.process(left: &block2L, right: &block2R, frameCount: blockSize, sampleRate: sr)

        // Measure energy at start of block 2
        let energyAfter = block2L.prefix(128).map { $0 * $0 }.reduce(0.0 as Float, +)

        // Tail must carry at least 0.25x the energy it had at end of block 1
        // (red baseline: hard zero after state wipe)
        #expect(energyBefore > 1e-10,
                "Block 1 tail must be non-zero before retune (got \(energyBefore))")
        #expect(energyAfter >= energyBefore * 0.25,
                "After TONE retune, next block tail energy (\(energyAfter)) must be >= 0.25x prior (\(energyBefore))")
    }
}
