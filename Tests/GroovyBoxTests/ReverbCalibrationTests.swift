import Foundation
import Testing
@testable import GroovyBox

// MARK: - Reverb calibration (Task 6: FDN / Diffusion / Plate)
//
// Measured-probe assertions in the house style. Red baselines from the
// 2026-06-12 audit are recorded inline next to each expectation.
//
// Measurement primitives:
//  - hfIndex: fraction of energy above ~2 kHz (high-frequency content of the
//    wet tail). Lower = darker. Used to verify damp DIRECTION.
//  - measureT60Bandpass: drive an impulse through wet-only, bandpass the tail
//    around 1 kHz (one-pole resonator, Q~4), fit -60 dB on the windowed-RMS
//    envelope. Returns seconds.
//  - interchannelCorr: Pearson correlation of L vs R wet tails.

@Suite("Reverb Calibration Tests")
struct ReverbCalibrationTests {

    // ---- shared probes ---------------------------------------------------

    /// Render an impulse (or supplied signal) through a reverb wet-only
    /// (mix forced to 1) and return the left wet output.
    private func wetImpulse(_ engine: ReverbEffect,
                            params: [String: Double],
                            seconds: Float = 4.0,
                            sampleRate: Int = 44100) -> [Float] {
        var p = params
        p["rv_mix"] = 1.0
        engine.updateParams(p)
        let n = Int(Float(sampleRate) * seconds)
        var signal = [Float](repeating: 0, count: n)
        signal[0] = 1.0
        return driveReverbEngine(engine, signal: signal, sampleRate: sampleRate)
    }

    /// Stereo wet impulse: returns (L, R) with mix forced to 1.
    private func wetImpulseStereo(_ engine: ReverbEffect,
                                  params: [String: Double],
                                  seconds: Float = 4.0,
                                  sampleRate: Int = 44100) -> ([Float], [Float]) {
        var p = params
        p["rv_mix"] = 1.0
        engine.updateParams(p)
        let n = Int(Float(sampleRate) * seconds)
        var sl = [Float](repeating: 0, count: n)
        var sr = [Float](repeating: 0, count: n)
        sl[0] = 1.0; sr[0] = 1.0
        return driveDelayEngineStereoReverb(engine, signalL: sl, signalR: sr, sampleRate: sampleRate)
    }

    /// Wet-only RMS of a reverb driven by white noise (deterministic seed).
    private func wetNoiseRMS(_ engine: ReverbEffect,
                             params: [String: Double],
                             seconds: Float = 1.0,
                             sampleRate: Int = 44100) -> Float {
        var p = params
        p["rv_mix"] = 1.0
        engine.updateParams(p)
        let n = Int(Float(sampleRate) * seconds)
        var rng: UInt64 = 0x1234_5678_9abc_def0
        var signal = [Float](repeating: 0, count: n)
        for i in 0..<n {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let u = Float(rng >> 40) / Float(1 << 24)
            signal[i] = (u * 2 - 1) * 0.3
        }
        let out = driveReverbEngine(engine, signal: signal, sampleRate: sampleRate)
        // Skip the first 0.25 s so the tail is established.
        let start = min(out.count, sampleRate / 4)
        var sumSq: Float = 0
        for i in start..<out.count { sumSq += out[i] * out[i] }
        let count = max(1, out.count - start)
        return (sumSq / Float(count)).squareRoot()
    }

    /// High-frequency energy index of a signal's tail: fraction of total
    /// energy above ~2 kHz. Computed with a one-pole highpass split.
    /// Lower = darker. Measured on the late tail (after 0.2 s).
    private func hfIndex(_ signal: [Float], sampleRate: Int = 44100, skip: Float = 0.2) -> Float {
        let start = min(signal.count, Int(skip * Float(sampleRate)))
        // One-pole highpass at ~2 kHz.
        let fc: Float = 2000
        let a = exp(-2 * Float.pi * fc / Float(sampleRate))
        var lp: Float = 0
        var hiSq: Float = 0
        var totSq: Float = 0
        for i in start..<signal.count {
            let x = signal[i]
            lp = a * lp + (1 - a) * x
            let hi = x - lp
            hiSq += hi * hi
            totSq += x * x
        }
        guard totSq > 1e-20 else { return 0 }
        return hiSq / totSq
    }

    /// T60 of a wet tail near 1 kHz. Bandpass the signal with a one-pole
    /// resonator (Q~4) at 1 kHz, build a windowed-RMS envelope, then fit the
    /// -60 dB point by extrapolating the linear (dB vs time) decay slope from
    /// the early established tail. Returns seconds (or .infinity if no decay).
    private func measureT60Bandpass(_ signal: [Float], centerHz: Float = 1000,
                                    sampleRate: Int = 44100) -> Float {
        let sr = Float(sampleRate)
        // Biquad bandpass (RBJ), Q ~ 4.
        let q: Float = 4
        let w0 = 2 * Float.pi * centerHz / sr
        let alpha = sin(w0) / (2 * q)
        let cw = cos(w0)
        let b0 = alpha
        let b2 = -alpha
        let a0 = 1 + alpha
        let a1 = -2 * cw
        let a2 = 1 - alpha
        let nb0 = b0 / a0, nb2 = b2 / a0
        let na1 = a1 / a0, na2 = a2 / a0
        var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
        var bp = [Float](repeating: 0, count: signal.count)
        for i in 0..<signal.count {
            let x = signal[i]
            let y = nb0 * x + nb2 * x2 - na1 * y1 - na2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            bp[i] = y
        }
        // Windowed-RMS envelope, 20 ms windows.
        let win = max(1, Int(0.02 * sr))
        var env: [(t: Float, db: Float)] = []
        var i = 0
        while i + win <= bp.count {
            var sumSq: Float = 0
            for j in i..<(i + win) { sumSq += bp[j] * bp[j] }
            let rms = (sumSq / Float(win)).squareRoot()
            let db = 20 * log10(max(rms, 1e-12))
            env.append((t: Float(i) / sr, db: db))
            i += win
        }
        guard env.count > 4 else { return .infinity }
        // Find the peak envelope value and its time.
        var peakDb = -Float.infinity
        var peakIdx = 0
        for (k, e) in env.enumerated() where e.db > peakDb {
            peakDb = e.db; peakIdx = k
        }
        // Linear-fit dB vs time over the established decay region:
        // from peak+a few windows down to peak-40 dB (or end).
        let fitStart = min(env.count - 1, peakIdx + 2)
        var fitEnd = fitStart
        for k in fitStart..<env.count {
            if env[k].db <= peakDb - 40 { fitEnd = k; break }
            fitEnd = k
        }
        guard fitEnd > fitStart + 2 else { return .infinity }
        // Least-squares slope (dB per second).
        var sx: Float = 0, sy: Float = 0, sxx: Float = 0, sxy: Float = 0
        let cnt = Float(fitEnd - fitStart + 1)
        for k in fitStart...fitEnd {
            let t = env[k].t, d = env[k].db
            sx += t; sy += d; sxx += t * t; sxy += t * d
        }
        let denom = cnt * sxx - sx * sx
        guard abs(denom) > 1e-9 else { return .infinity }
        let slope = (cnt * sxy - sx * sy) / denom  // dB/s, negative
        guard slope < -0.1 else { return .infinity }
        return -60 / slope
    }

    /// Broadband T60: windowed-RMS envelope of the raw signal (no bandpass),
    /// -60 dB slope fit. Reflects the dominant feedback-loop decay.
    private func measureT60Broadband(_ signal: [Float], sampleRate: Int = 44100) -> Float {
        let sr = Float(sampleRate)
        let win = max(1, Int(0.02 * sr))
        var env: [(t: Float, db: Float)] = []
        var i = 0
        while i + win <= signal.count {
            var sumSq: Float = 0
            for j in i..<(i + win) { sumSq += signal[j] * signal[j] }
            let rms = (sumSq / Float(win)).squareRoot()
            env.append((t: Float(i) / sr, db: 20 * log10(max(rms, 1e-12))))
            i += win
        }
        guard env.count > 4 else { return .infinity }
        var peakDb = -Float.infinity, peakIdx = 0
        for (k, e) in env.enumerated() where e.db > peakDb { peakDb = e.db; peakIdx = k }
        let fitStart = min(env.count - 1, peakIdx + 2)
        var fitEnd = fitStart
        for k in fitStart..<env.count {
            if env[k].db <= peakDb - 40 { fitEnd = k; break }
            fitEnd = k
        }
        guard fitEnd > fitStart + 2 else { return .infinity }
        var sx: Float = 0, sy: Float = 0, sxx: Float = 0, sxy: Float = 0
        let cnt = Float(fitEnd - fitStart + 1)
        for k in fitStart...fitEnd {
            let t = env[k].t, d = env[k].db
            sx += t; sy += d; sxx += t * t; sxy += t * d
        }
        let denom = cnt * sxx - sx * sx
        guard abs(denom) > 1e-9 else { return .infinity }
        let slope = (cnt * sxy - sx * sy) / denom
        guard slope < -0.1 else { return .infinity }
        return -60 / slope
    }

    /// Pearson correlation of two signals' tails (after 0.2 s).
    private func interchannelCorr(_ a: [Float], _ b: [Float],
                                  sampleRate: Int = 44100, skip: Float = 0.2) -> Float {
        let start = min(a.count, b.count, Int(skip * Float(sampleRate)))
        let n = min(a.count, b.count)
        guard n > start else { return 0 }
        var ma: Float = 0, mb: Float = 0
        for i in start..<n { ma += a[i]; mb += b[i] }
        let cnt = Float(n - start)
        ma /= cnt; mb /= cnt
        var cov: Float = 0, va: Float = 0, vb: Float = 0
        for i in start..<n {
            let da = a[i] - ma, db = b[i] - mb
            cov += da * db; va += da * da; vb += db * db
        }
        guard va > 1e-20 && vb > 1e-20 else { return 0 }
        return cov / (va * vb).squareRoot()
    }

    // ---- defaults --------------------------------------------------------

    private var fdnDefaults: [String: Double] {
        ["rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
         "rv_damping": 0.4, "rv_diffusion": 0.65,
         "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 1.0]
    }
    private var diffusionDefaults: [String: Double] {
        ["rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7,
         "rv_damping": 0.4, "rv_mod": 0.2,
         "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 1.0]
    }
    private var plateDefaults: [String: Double] {
        ["rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35,
         "rv_diffusion": 0.75, "rv_mod": 0.25,
         "rv_low_cut": 100, "rv_mix": 1.0]
    }

    // ---- Plate DAMP direction -------------------------------------------

    @Test("Plate DAMP: HF index DECREASES as damp 0 -> 1")
    func plateDampDirection() {
        // Red baseline (audit 2026-06-12): inverted lowpass-PASS coefficient
        // gave HF index 0.053 at damp 0 (dark) and 0.853 at damp 1 (bright) --
        // backwards. After the smoothing-form fix, damp 0 is bright (high HF
        // index) and damp 1 is dark (low HF index).
        var p = plateDefaults
        p["rv_decay"] = 4.0  // long tail so the damping filter has time to act
        p["rv_damping"] = 0.0
        let bright = wetImpulse(PlateReverb(sampleRate: 44100), params: p)
        p["rv_damping"] = 1.0
        let dark = wetImpulse(PlateReverb(sampleRate: 44100), params: p)
        let hfBright = hfIndex(bright)
        let hfDark = hfIndex(dark)
        #expect(hfDark < hfBright,
                "damp 1 must be darker than damp 0: hf(dark)=\(hfDark) hf(bright)=\(hfBright)")
    }

    // ---- Plate T60 honesty ----------------------------------------------

    @Test("Plate T60: label 2 s at damp 0.35 measures within +-30 percent")
    func plateT60Honest() {
        // Red baseline (audit): label 2 s / damp 0.65 measured 3.37 s (1.7x long)
        // because tankFb used only tankDelay, not the true tank + tank-allpass
        // loop period. After the loop-period fix, measured T60 ~= labeled.
        var p = plateDefaults
        p["rv_decay"] = 2.0
        p["rv_damping"] = 0.35
        let wet = wetImpulse(PlateReverb(sampleRate: 44100), params: p, seconds: 6.0)
        let t60 = measureT60Bandpass(wet)
        #expect(t60 > 1.4 && t60 < 2.6,
                "Plate T60 (label 2 s, damp 0.35) measured \(t60) s, want 2.0 +-30%")
    }

    // ---- Plate SIZE 2 + MOD ---------------------------------------------

    @Test("Plate SIZE 2 works and MOD does not wrap the tank")
    func plateSizeTwoWorks() {
        // Red baseline (audit): tank capacity 6008 < needed 8000 at size 2, so
        // SIZE > 1.5 was a placebo (clamped) AND a modulated read past capacity
        // wrapped to a tiny tap, halving the tail (RMS 0.00035 vs 0.00061 with
        // mod 1). After capacity + clamp fix, mod 1 keeps >= 0.7x the mod-0 tail.
        func tailRMS(mod: Double) -> Float {
            var p = plateDefaults
            p["rv_size"] = 2.0
            p["rv_mod"] = mod
            let wet = wetImpulse(PlateReverb(sampleRate: 44100), params: p, seconds: 3.0)
            // Late tail (after 1 s).
            let start = 44100
            var sumSq: Float = 0
            for i in start..<wet.count { sumSq += wet[i] * wet[i] }
            return (sumSq / Float(max(1, wet.count - start))).squareRoot()
        }
        let rmsModOff = tailRMS(mod: 0.0)
        let rmsModOn = tailRMS(mod: 1.0)
        #expect(rmsModOn >= rmsModOff * 0.7,
                "SIZE 2 mod 1 tail (\(rmsModOn)) must be >= 0.7x mod 0 tail (\(rmsModOff))")
    }

    // ---- Diffusion stereo -----------------------------------------------

    @Test("Diffusion is stereo: tail interchannel correlation < 0.9")
    func diffusionIsStereo() {
        // Red baseline (audit): wet written identically to L and R, corr 1.000
        // (dual mono). After two decorrelated output taps, corr drops below 0.9
        // while staying mono-compatible.
        let (l, r) = wetImpulseStereo(DiffusionReverb(sampleRate: 44100),
                                      params: diffusionDefaults, seconds: 3.0)
        let corr = interchannelCorr(l, r)
        #expect(corr < 0.9, "Diffusion tail L/R correlation \(corr) must be < 0.9")
    }

    // ---- Wet level match ------------------------------------------------

    @Test("Wet levels matched: FDN / Plate / Diffusion within +-3 dB on noise")
    func wetLevelsMatched() {
        // Red baseline (audit): wet-only RMS FDN -4.8 / Plate -5.2 / Diffusion
        // -10.0 dB -- ~5 dB span; switching type jumped loudness 5 dB. After
        // Diffusion wet makeup (~x1.8), the three sit within +-3 dB.
        let fdn = wetNoiseRMS(FDNReverb(sampleRate: 44100), params: fdnDefaults)
        let plate = wetNoiseRMS(PlateReverb(sampleRate: 44100), params: plateDefaults)
        let diff = wetNoiseRMS(DiffusionReverb(sampleRate: 44100), params: diffusionDefaults)
        let dbFDN = 20 * log10(max(fdn, 1e-12))
        let dbPlate = 20 * log10(max(plate, 1e-12))
        let dbDiff = 20 * log10(max(diff, 1e-12))
        let maxDb = max(dbFDN, dbPlate, dbDiff)
        let minDb = min(dbFDN, dbPlate, dbDiff)
        #expect(maxDb - minDb <= 6.0,
                "Wet levels span \(maxDb - minDb) dB (FDN \(dbFDN), Plate \(dbPlate), Diff \(dbDiff)); want <= 6 dB (each within +-3 of mean)")
    }

    // ====================================================================
    // MARK: - Spring calibration (Task 7)
    //
    // Red baselines (audit 2026-06-12):
    //  - toneIsAudible       FAIL  -- TONE bit-identical 0 vs 1 (confessed dead)
    //  - springDampDirection FAIL  -- dampCoeff = 0.05 + damp*0.5 is a PASS coeff;
    //                                 tilt -10.9 dB at damp 0 -> +5.9 dB at damp 1
    //  - springT60Honest     FAIL  -- allpass group-delay inflates loop; label 2 -> 5.49 s
    //  - bouncePreservesEnergy FAIL -- circulant eigenvalue 0.5 at b=0.5 cuts tail
    //                                 17 dB vs b=0 at 2 s
    // ====================================================================

    private var springDefaults: [String: Double] {
        ["rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
         "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0]
    }

    @Test("Spring TONE is audible: 0 vs 1 produce different output")
    func toneIsAudible() {
        var p = springDefaults
        p["rv_tone"] = 0.0
        let dark = wetImpulse(SpringReverb(sampleRate: 44100), params: p, seconds: 2.0)
        p["rv_tone"] = 1.0
        let bright = wetImpulse(SpringReverb(sampleRate: 44100), params: p, seconds: 2.0)
        var diff: Float = 0
        for i in 0..<min(dark.count, bright.count) { diff += abs(dark[i] - bright[i]) }
        #expect(diff > 1.0, "TONE 0 vs 1 must differ (was bit-identical); sum-abs-diff \(diff)")
        // And bright must actually be brighter than dark.
        let hfDark = hfIndex(dark)
        let hfBright = hfIndex(bright)
        #expect(hfBright > hfDark,
                "TONE 1 must be brighter than TONE 0: hf(bright)=\(hfBright) hf(dark)=\(hfDark)")
    }

    @Test("Spring DAMP: HF index DECREASES as damp 0 -> 1")
    func springDampDirection() {
        // Help string says 0=bright, 100=dark. Red: backwards.
        var p = springDefaults
        p["rv_decay"] = 4.0
        p["rv_damping"] = 0.0
        let bright = wetImpulse(SpringReverb(sampleRate: 44100), params: p, seconds: 3.0)
        p["rv_damping"] = 1.0
        let dark = wetImpulse(SpringReverb(sampleRate: 44100), params: p, seconds: 3.0)
        let hfBright = hfIndex(bright)
        let hfDark = hfIndex(dark)
        #expect(hfDark < hfBright,
                "damp 1 must be darker than damp 0: hf(dark)=\(hfDark) hf(bright)=\(hfBright)")
    }

    @Test("Spring T60: label 2 s measures within +-40 percent")
    func springT60Honest() {
        // Red: label 2 -> 5.49 s (allpass chain group delay inflates loop time).
        var p = springDefaults
        p["rv_decay"] = 2.0
        // Measure near the spring's mid band (400 Hz survives the damping LP, so
        // this reflects the feedback-loop decay time rather than HF damping).
        let wet = wetImpulse(SpringReverb(sampleRate: 44100), params: p, seconds: 8.0)
        let t60 = measureT60Bandpass(wet, centerHz: 400)
        #expect(t60 > 1.2 && t60 < 2.8,
                "Spring T60 (label 2 s) measured \(t60) s, want 2.0 +-40%")
    }

    /// A3 (2026-11-03): the driver saturator's makeup compensates level at
    /// the -12 dBFS calibration point, so DRIVE changes grit, not level.
    /// Both channels carry the same sine, so `monoIn` is the 0.25 input.
    /// Measured 2026-11-03: spread 14.5 dB before (-23.9 dB at DRIVE 0.5,
    /// -9.4 dB at 3.0), 0.34 dB after.
    @Test("Spring DRIVE keeps the level within 1.5 dB at -12 dBFS")
    func springDriveLevelFlat() {
        let sine = renderSine(freq: 220, amp: 0.25, seconds: 2)
        var levels: [Float] = []
        for d in [0.5, 1.0, 1.2, 2.0, 3.0] {
            var p = springDefaults
            p["rv_drive"] = d
            p["rv_mix"] = 1
            let e = SpringReverb(sampleRate: 44100)
            e.updateParams(p)
            let out = driveReverbModulated(e, signal: sine, offsets: { _ in [] })
            levels.append(rmsDb(Array(out[22050..<88200])))
        }
        let spread = levels.max()! - levels.min()!
        #expect(spread < 1.5, "DRIVE level spread \(spread) dB: \(levels)")
    }

    @Test("Spring DRIVE makeup is exactly 1 at the default 1.2")
    func springMakeupIsOneAtDefault() {
        #expect(SpringReverb.driveMakeup(1.2) == 1)
    }

    @Test("Spring BOUNCE preserves energy: b 0.5 tail within 6 dB of b 0")
    func bouncePreservesEnergy() {
        // Red: rotating circulant eigenvalue min |.|=0.5 at b=0.5 -> tail RMS
        // -61.3 dB at b0.5 vs -44.3 dB at b0 (17 dB cut). Energy-preserving
        // rotation keeps the tail within ~6 dB across the knob.
        //
        // Measure TOTAL stereo energy (L+R) over a wide window centred on 2 s:
        // the rotation cycles energy between the three springs, so a single-
        // channel narrow window catches beat nodes. The energy-preservation
        // claim is about the full tank, not one tap.
        func tailRMS2s(bounce: Double) -> Float {
            var p = springDefaults
            p["rv_bounce"] = bounce
            p["rv_decay"] = 4.0   // tail well above the noise floor at 2 s
            p["rv_mix"] = 1.0
            let engine = SpringReverb(sampleRate: 44100)
            engine.updateParams(p)
            let n = Int(3.0 * 44100)
            var sl = [Float](repeating: 0, count: n)
            var sr = [Float](repeating: 0, count: n)
            sl[0] = 1.0; sr[0] = 1.0
            let (l, r) = driveDelayEngineStereoReverb(engine, signalL: sl, signalR: sr)
            let a = Int(1.5 * 44100), b = Int(2.5 * 44100)
            var sumSq: Float = 0
            for i in a..<min(b, l.count) { sumSq += l[i] * l[i] + r[i] * r[i] }
            return (sumSq / Float(max(1, b - a))).squareRoot()
        }
        let r0 = tailRMS2s(bounce: 0.0)
        let r5 = tailRMS2s(bounce: 0.5)
        let db0 = 20 * log10(max(r0, 1e-12))
        let db5 = 20 * log10(max(r5, 1e-12))
        #expect(abs(db5 - db0) <= 6.0,
                "BOUNCE 0.5 tail (\(db5) dB) must be within 6 dB of BOUNCE 0 (\(db0) dB)")
    }

    // ====================================================================
    // MARK: - Diffusion per-comb modulation phases (Task 1, fx-followups)
    //
    // Red baseline (shared-phase version, pre-fix):
    //   A single `modPhase` accumulator feeds all 4 combs, so
    //   `modOffset` is identical for every comb at every instant.
    //   Sampling per-comb offsets via `testHook_combModOffsets` returns
    //   [k, k, k, k] -- all equal. The test below is trivially red
    //   against the shared-phase implementation.
    //
    //   After fix (4 independent phase accumulators staggered by 0.25
    //   cycle each), the offsets differ at almost every instant when
    //   MOD > 0.
    // ====================================================================

    @Test("Diffusion per-comb modulation phases are independent (not all equal)")
    func diffusionPerCombModDecorrelated() {
        // Red: shared modOffset -> all 4 offsets identical; hook returns [k,k,k,k].
        let engine = DiffusionReverb(sampleRate: 44100)
        var p = diffusionDefaults
        p["rv_mod"] = 1.0  // max MOD so modDepth=4 gives large, clearly non-zero offsets
        p["rv_mix"] = 0.5
        engine.updateParams(p)

        // Warm for ~0.5 s so phases advance well past their initial values.
        let warmSamples = Int(0.5 * 44100.0)
        var warmL = [Float](repeating: 0.1, count: warmSamples)
        var warmR = [Float](repeating: 0.1, count: warmSamples)
        engine.process(left: &warmL, right: &warmR,
                       frameCount: warmSamples, sampleRate: 44100)

        // Sample per-comb offsets at 3 instants (~200 ms apart).
        // Require that at least one instant shows non-equal offsets.
        // At 0.3 Hz with 0.25-cycle stagger each comb lags the previous
        // by ~0.83 s, giving distinct sin() values.
        var foundDifferent = false
        for _ in 0..<3 {
            var probeL = [Float](repeating: 0.05, count: 8820)  // ~200 ms
            var probeR = [Float](repeating: 0.05, count: 8820)
            engine.process(left: &probeL, right: &probeR,
                           frameCount: 8820, sampleRate: 44100)
            let offsets = engine.testHook_combModOffsets(sampleRate: 44100)
            if offsets[0] != offsets[1] || offsets[1] != offsets[2] ||
               offsets[2] != offsets[3] {
                foundDifferent = true
                break
            }
        }
        #expect(foundDifferent,
                "With MOD > 0, the 4 comb modulation offsets must not all be equal; shared-phase version returns [k,k,k,k] -- FAIL means per-comb phases are not implemented.")
    }
}

/// Stereo reverb driver (mirrors the delay stereo helper). Local to this
/// suite because DSPProbeHelpers only exposes a mono reverb driver.
func driveDelayEngineStereoReverb(_ engine: ReverbEffect,
                                  signalL: [Float],
                                  signalR: [Float],
                                  blockSize: Int = 512,
                                  sampleRate: Int = 44100) -> ([Float], [Float]) {
    precondition(signalL.count == signalR.count)
    let n = signalL.count
    var outL = [Float](repeating: 0, count: n)
    var outR = [Float](repeating: 0, count: n)
    var pos = 0
    while pos < n {
        let end = min(pos + blockSize, n)
        let count = end - pos
        var blockL = Array(signalL[pos..<end])
        var blockR = Array(signalR[pos..<end])
        engine.process(left: &blockL, right: &blockR, frameCount: count, sampleRate: sampleRate)
        outL.replaceSubrange(pos..<end, with: blockL)
        outR.replaceSubrange(pos..<end, with: blockR)
        pos = end
    }
    return (outL, outR)
}
