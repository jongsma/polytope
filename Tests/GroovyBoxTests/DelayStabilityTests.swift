import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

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
//   stabilityHammer_pitchShift PASS -- feedback clamped to 0.95 (2026-11-05: the cap is
//                              1.2, a bounded runaway; see the hammer below)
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

    // MARK: - NaN recovery: Euclidean delay

    @Test("NaN recovery: Euclidean delay clears and stays finite")
    func nanRecovery_euclid() {
        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: 44100)
        engine.updateParams([
            "dl_steps": 8, "dl_taps": 3, "dl_time": 50,
            "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        // Last 0.5 s (22050 samples) must all be finite after recovery
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Euclidean delay must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Per-Band delay

    @Test("NaN recovery: Per-Band delay clears and stays finite")
    func nanRecovery_perBand() {
        let engine = CppDelay(type: Int(GDSP_DELAY_PERBAND), sampleRate: 44100)
        engine.updateParams([
            "dl_bands": 3, "dl_base": 80, "dl_spread": 120,
            "dl_feedback": 0.4, "dl_tilt": 0.85, "dl_filter": 5000, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Per-Band delay must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: BBD chips 0-2

    @Test("NaN recovery: BBD delay MN3005 (chip 0) clears and stays finite")
    func nanRecovery_bbd_mn3005() {
        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100)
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

    @Test("NaN recovery: BBD delay SAD1024 (chip 2) clears and stays finite")
    func nanRecovery_bbd_sad1024() {
        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100)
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

    // MARK: - NaN recovery: Pitch-shift delay

    @Test("NaN recovery: Pitch-shift delay clears and stays finite")
    func nanRecovery_pitchShift() {
        let engine = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100)
        engine.updateParams([
            "dl_time": 200, "dl_shift": 7, "dl_feedback": 0.5,
            "dl_grain": 60, "dl_filter": 12000, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Pitch-shift delay must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Waveguide delay (should pass before and after)

    @Test("NaN recovery: Waveguide delay stays finite (clamp guard)")
    func nanRecovery_waveguide() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 1, "dl_loss": 0.93,
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveDelayEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Waveguide delay must recover from NaN (clamp should guard it)")
    }

    // MARK: - Stability hammer: Euclidean delay

    @Test("Stability hammer: Euclidean delay bounded at max knobs (10 s)")
    func stabilityHammer_euclid() {
        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: 44100)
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
        #expect(!hasNaN, "Euclidean delay must not produce NaN at max knobs over 10 s")
        // audit: Inf at 9 s -- bound to < 4.0 after fix
        #expect(absPeak < 4.0, "Euclidean delay peak must stay < 4.0 at max knobs (was Inf)")
    }

    // MARK: - Stability hammer: Per-Band delay

    @Test("Stability hammer: Per-Band delay bounded at max knobs (10 s)")
    func stabilityHammer_perBand() {
        let engine = CppDelay(type: Int(GDSP_DELAY_PERBAND), sampleRate: 44100)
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
        #expect(!hasNaN, "Per-Band delay must not produce NaN at max knobs over 10 s")
        // audit: 1.26e21 -- bound to < 4.0 after fix
        #expect(absPeak < 4.0, "Per-Band delay peak must stay < 4.0 at max knobs (was 1.26e21)")
    }

    // MARK: - Stability hammer: Waveguide delay (should pass before and after)

    @Test("Stability hammer: Waveguide delay bounded at max knobs (10 s)")
    func stabilityHammer_waveguide() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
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
        #expect(!hasNaN, "Waveguide delay must not produce NaN at max knobs")
        #expect(absPeak < 4.0, "Waveguide delay peak must stay < 4.0")
    }

    // MARK: - Stability hammer: BBD delay

    // Green pin: shift-register gain is bounded by feedback <= 0.98 (clamped in
    // updateParams), so the BBD loop is inherently stable at max knobs.
    // See suite header for red-baseline audit.
    @Test("Stability hammer: BBD delay bounded at max knobs (10 s)")
    func stabilityHammer_bbd() {
        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100)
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
        #expect(!hasNaN, "BBD delay must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "BBD delay peak must stay < 4.0 at max knobs (feedback clamped to 0.98)")
    }

    // MARK: - Stability hammer: Pitch-shift delay

    // Green pin at FDBK 0.85 (no longer the UI max: PITCH runs to 1.2).
    // The shimmer loop decays on each echo and does not diverge to Inf or NaN.
    //
    // Bound derivation (feedback=0.85):
    //   steady-state output amplitude = input / (1 - fb) = 0.8 / 0.15 ~ 5.33
    //   test bound: 8.0 -- ~50% margin above theoretical steady-state.
    //   Engine is stable-but-loud by design; no loop limiter (2026-06-12 audit).
    //
    // See suite header for red-baseline audit.
    @Test("Stability hammer: Pitch-shift delay bounded at FDBK 0.85 (10 s)")
    func stabilityHammer_pitchShift() {
        let engine = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100)
        engine.updateParams([
            "dl_time": 500, "dl_shift": 12,
            "dl_feedback": 0.85, "dl_grain": 200, "dl_filter": 20000, "dl_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "Pitch-shift delay must not produce NaN over 10 s")
        // Bound: 0.8/(1-0.85) ~ 5.33 steady-state; 8.0 gives ~50% headroom.
        #expect(absPeak < 8.0, "Pitch-shift delay peak must stay < 8.0 at feedback=0.85 (steady-state ~5.33)")
    }

    // The 1.2 cap (knob max, load clamp and C++ clamp): above 1 the loop
    // runs away on purpose, and the knee saturator holds the fed-back value
    // under its 0.6 ceiling, so DC 0.8 in gives at most 0.8 + 0.6 out.
    @Test("Stability hammer: Pitch-shift delay bounded at the 1.2 cap (10 s)")
    func stabilityHammer_pitchShift_engineClamp() {
        let engine = CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100)
        engine.updateParams([
            "dl_time": 500, "dl_shift": 12,
            "dl_feedback": 1.2, "dl_grain": 200, "dl_filter": 20000, "dl_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveDelayEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "Pitch-shift delay must stay finite at FDBK 1.2 over 10 s")
        #expect(absPeak < 1.5, "Pitch-shift delay peak \(absPeak) must stay < 1.5 (0.8 + 0.6 ceiling)")
    }

    // MARK: - Stereo separation: Per-Band delay

    @Test("Per-Band delay stereo separation: L impulse does not bleed into R (< -40 dB)")
    func perBandStereoSeparation() {
        let engine = CppDelay(type: Int(GDSP_DELAY_PERBAND), sampleRate: 44100)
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

    // MARK: - NaN recovery: FDN reverb

    @Test("NaN recovery: FDN reverb clears and stays finite")
    func nanRecovery_fdn() {
        // audit: lossStates absorbs NaN; permanent NaN 2 s after one bad sample
        let engine = CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "FDN reverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Diffusion reverb

    @Test("NaN recovery: Diffusion reverb clears and stays finite")
    func nanRecovery_diffusion() {
        // audit: combStates absorbs NaN; permanent via feedback
        let engine = CppReverb(type: Int(GDSP_REVERB_DIFFUSION), sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7,
            "rv_damping": 0.4, "rv_mod": 0.2,
            "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Diffusion reverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Plate reverb

    @Test("NaN recovery: Plate reverb clears and stays finite")
    func nanRecovery_plate() {
        // audit: prevTankL/R absorbs NaN; permanent via tank feedback loop
        let engine = CppReverb(type: Int(GDSP_REVERB_PLATE), sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35,
            "rv_diffusion": 0.75, "rv_mod": 0.25,
            "rv_low_cut": 100, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Plate reverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Spring reverb

    @Test("NaN recovery: Spring reverb clears and stays finite")
    func nanRecovery_spring() {
        // audit: springState/lpState absorbs NaN; permanent via feedback loop
        let engine = CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100)
        engine.updateParams([
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Spring reverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Modal reverb

    @Test("NaN recovery: Modal reverb clears and stays finite")
    func nanRecovery_modal() {
        // audit: biquad x1/x2/y1/y2 states absorb NaN; permanent -- NaN*coeff=NaN
        let engine = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
        engine.updateParams([
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Modal reverb must recover from NaN within 1.5 s")
    }

    // MARK: - NaN recovery: Granular reverb (guarded feedback path)

    @Test("NaN recovery: Granular reverb clears guarded feedback and stays finite")
    func nanRecovery_granular() {
        // Task 7 added a real DECAY feedback loop (fbInject/HP state recirculated
        // through the grain buffer). The per-block NaN guard clears that state plus
        // the buffers and active voices on poison, so the tail recovers.
        let engine = CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100)
        engine.updateParams([
            "rv_size": 1.5, "rv_density": 0.6, "rv_grain": 120,
            "rv_decay": 3.0, "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 0.5
        ])
        let input = nanThenClean()
        let output = driveReverbEngine(engine, signal: input)
        let tail = output.suffix(22050)
        let hasNaN = tail.contains { !$0.isFinite }
        #expect(!hasNaN, "Granular reverb must recover from NaN within 1.5 s (guarded feedback path)")
    }

    // =========================================================================
    // MARK: - Reverb stability hammers (regression pins -- should pass before AND after)
    // =========================================================================

    @Test("Stability hammer: FDN reverb bounded at max knobs (10 s)")
    func stabilityHammer_fdn() {
        let engine = CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100)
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
        #expect(!hasNaN, "FDN reverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "FDN reverb peak must stay < 4.0 at max knobs (lineGains bounded by exp)")
    }

    @Test("Stability hammer: Diffusion reverb bounded at max knobs (10 s)")
    func stabilityHammer_diffusion() {
        let engine = CppReverb(type: Int(GDSP_REVERB_DIFFUSION), sampleRate: 44100)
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
        #expect(!hasNaN, "Diffusion reverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "Diffusion reverb peak must stay < 4.0 at max knobs")
    }

    @Test("Stability hammer: Plate reverb bounded at max knobs (10 s)")
    func stabilityHammer_plate() {
        let engine = CppReverb(type: Int(GDSP_REVERB_PLATE), sampleRate: 44100)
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
        #expect(!hasNaN, "Plate reverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "Plate reverb peak must stay < 4.0 at max knobs")
    }

    @Test("Stability hammer: Spring reverb bounded at max knobs (10 s)")
    func stabilityHammer_spring() {
        let engine = CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100)
        engine.updateParams([
            "rv_tension": 1.0, "rv_decay": 8.0, "rv_bounce": 1.0,
            "rv_tone": 1.0, "rv_damping": 0.0, "rv_drive": 3.0, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "Spring reverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "Spring reverb peak must stay < 4.0 at max knobs")
    }

    @Test("Stability hammer: Modal reverb bounded at max knobs (10 s)")
    func stabilityHammer_modal() {
        let engine = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
        engine.updateParams([
            "rv_decay": 10.0, "rv_damping": 0.0, "rv_tone": 4000,
            "rv_modes": 3, "rv_inharm": 1.0, "rv_drive": 3.0, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "Modal reverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "Modal reverb peak must stay < 4.0 at max knobs (soft clip guards)")
    }

    @Test("Stability hammer: Granular reverb bounded at max knobs (10 s)")
    func stabilityHammer_granular() {
        let engine = CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100)
        engine.updateParams([
            "rv_size": 4.0, "rv_density": 1.0, "rv_grain": 500,
            "rv_decay": 10.0, "rv_pitch": 12, "rv_spread": 1.0, "rv_mix": 1.0
        ])
        let sr = 44100
        let input = [Float](repeating: 0.8, count: sr * 10)
        let output = driveReverbEngine(engine, signal: input, sampleRate: sr)
        let absPeak = output.map { abs($0) }.max() ?? 0
        let hasNaN = output.contains { !$0.isFinite }
        #expect(!hasNaN, "Granular reverb must not produce NaN at max knobs over 10 s")
        #expect(absPeak < 4.0, "Granular reverb peak must stay < 4.0 at max knobs")
    }

    // MARK: - Modal param drag keeps tail (red baseline: removeAll/append kills ring)

    @Test("Modal param drag keeps tail (TONE retune must not zero biquad state)")
    func modalParamDragKeepsTail() {
        // audit: rebuild with removeAll/append inside process() clears biquad states;
        // tail drops from -62.5 dB to -240 dB (ring killed completely).
        // After fix: the coefficient update keeps the state (C++
        // `SwiftBiquad::updateCoefficients`, ReverbModal.cpp) -> tail survives.
        let engine = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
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
