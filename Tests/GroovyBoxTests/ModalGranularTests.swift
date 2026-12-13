import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

// MARK: - Modal + Granular calibration (Task 7)
//
// Measured-probe assertions in the house style. Red baselines from the
// 2026-06-12 audit recorded inline.
//
// Measurement primitives reused from DSPProbeHelpers: driveReverbEngine,
// harmonicAmplitude, rmsDb, renderSine. T60 / hfIndex helpers are duplicated
// locally (small, self-contained) to keep this suite independent.

@Suite("Modal + Granular Tests")
struct ModalGranularTests {

    // ---- shared probes ---------------------------------------------------

    private func wetImpulse(_ engine: CppReverb,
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

    /// Run a sustained sine through wet-only and return left output.
    private func wetSine(_ engine: CppReverb,
                         params: [String: Double],
                         freq: Float, amp: Float, seconds: Float,
                         sampleRate: Int = 44100) -> [Float] {
        var p = params
        p["rv_mix"] = 1.0
        engine.updateParams(p)
        let signal = renderSine(freq: freq, amp: amp, seconds: seconds, sr: Float(sampleRate))
        return driveReverbEngine(engine, signal: signal, sampleRate: sampleRate)
    }

    /// HF energy index above ~2 kHz (after a skip). Lower = darker.
    private func hfIndex(_ signal: [Float], sampleRate: Int = 44100, skip: Float = 0.2) -> Float {
        let start = min(signal.count, Int(skip * Float(sampleRate)))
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

    /// T60 near `centerHz` via a one-pole-Q bandpass + windowed-RMS slope fit.
    private func measureT60Bandpass(_ signal: [Float], centerHz: Float = 1000,
                                    sampleRate: Int = 44100) -> Float {
        let sr = Float(sampleRate)
        let q: Float = 4
        let w0 = 2 * Float.pi * centerHz / sr
        let alpha = sin(w0) / (2 * q)
        let cw = cos(w0)
        let b0 = alpha, b2 = -alpha
        let a0 = 1 + alpha, a1 = -2 * cw, a2 = 1 - alpha
        let nb0 = b0 / a0, nb2 = b2 / a0, na1 = a1 / a0, na2 = a2 / a0
        var x1: Float = 0, x2: Float = 0, y1: Float = 0, y2: Float = 0
        var bp = [Float](repeating: 0, count: signal.count)
        for i in 0..<signal.count {
            let x = signal[i]
            let y = nb0 * x + nb2 * x2 - na1 * y1 - na2 * y2
            x2 = x1; x1 = x
            y2 = y1; y1 = y
            bp[i] = y
        }
        let win = max(1, Int(0.02 * sr))
        var env: [(t: Float, db: Float)] = []
        var i = 0
        while i + win <= bp.count {
            var sumSq: Float = 0
            for j in i..<(i + win) { sumSq += bp[j] * bp[j] }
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

    /// Energy in a band [lo, hi] Hz via Goertzel sum over integer bins.
    private func bandEnergy(_ signal: [Float], lo: Float, hi: Float, sampleRate: Int = 44100) -> Float {
        let n = signal.count
        guard n > 0 else { return 0 }
        let sr = Float(sampleRate)
        let binLo = max(1, Int(lo * Float(n) / sr))
        let binHi = min(n / 2 - 1, Int(hi * Float(n) / sr))
        guard binHi > binLo else { return 0 }
        var sum: Float = 0
        var bin = binLo
        // Sample a handful of bins across the band to keep it cheap.
        let step = max(1, (binHi - binLo) / 24)
        while bin <= binHi {
            let a = harmonicAmplitude(signal: signal, bin: bin, fundamental: 0, sr: sr)
            sum += a * a
            bin += step
        }
        return sum
    }

    /// Dominant spectral frequency (peak bin -> Hz) over a candidate set.
    private func dominantFreq(_ signal: [Float], candidates: [Float], sampleRate: Int = 44100) -> Float {
        let n = signal.count
        let sr = Float(sampleRate)
        var bestF: Float = 0
        var bestA: Float = -1
        for f in candidates {
            let bin = Int((f * Float(n) / sr).rounded())
            guard bin > 0 && bin < n / 2 else { continue }
            let a = harmonicAmplitude(signal: signal, bin: bin, fundamental: 0, sr: sr)
            if a > bestA { bestA = a; bestF = f }
        }
        return bestF
    }

    /// Pearson correlation of two channels (after a skip).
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

    private func driveStereo(_ engine: CppReverb,
                             signalL: [Float], signalR: [Float],
                             blockSize: Int = 512, sampleRate: Int = 44100) -> ([Float], [Float]) {
        let n = min(signalL.count, signalR.count)
        var outL = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        var pos = 0
        while pos < n {
            let end = min(pos + blockSize, n)
            let count = end - pos
            var bl = Array(signalL[pos..<end])
            var br = Array(signalR[pos..<end])
            engine.process(left: &bl, right: &br, frameCount: count, sampleRate: sampleRate)
            outL.replaceSubrange(pos..<end, with: bl)
            outR.replaceSubrange(pos..<end, with: br)
            pos = end
        }
        return (outL, outR)
    }

    // ---- defaults --------------------------------------------------------

    private var modalDefaults: [String: Double] {
        ["rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
         "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 1.0]
    }
    private var granularDefaults: [String: Double] {
        ["rv_size": 1.5, "rv_density": 0.6, "rv_grain": 120,
         "rv_decay": 3.0, "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 1.0]
    }

    // ====================================================================
    // MARK: - Modal
    // ====================================================================

    @Test("Modal T60: label 2 s measures within +-30 percent")
    func modalT60Honest() {
        // Red: Q = pi*f*T60 makes T60 6.9x too long (label 2 -> 13.08 s).
        // Fix: Q = pi*f*T60 / ln(1000). Measure at the fundamental (tone 200,
        // Bell preset -> mode 0 at 200 Hz).
        var p = modalDefaults
        p["rv_decay"] = 2.0
        p["rv_tone"] = 200
        p["rv_damping"] = 0.0
        p["rv_inharm"] = 0.0
        let wet = wetImpulse(CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100), params: p, seconds: 12.0)
        let t60 = measureT60Bandpass(wet, centerHz: 200)
        #expect(t60 > 1.4 && t60 < 2.6,
                "Modal T60 (label 2 s) measured \(t60) s, want 2.0 +-30%")
    }

    @Test("Modal DAMP tilts spectrum: top-mode band falls more than fundamental")
    func dampTiltsSpectrum() {
        // Red: dampScale = 1 - damp*0.6 is a flat output trim (-7.96 dB at both
        // 200 Hz and 3.7 kHz; zero tilt). Fix: per-mode gain pow(1-damp*k, idx).
        // Use Bell at tone 200: mode 0 at 200 Hz, top mode 18.64*200 ~ 3728 Hz.
        var p = modalDefaults
        p["rv_inharm"] = 0.0
        p["rv_damping"] = 0.0
        let bright = wetImpulse(CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100), params: p, seconds: 3.0)
        p["rv_damping"] = 1.0
        let dark = wetImpulse(CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100), params: p, seconds: 3.0)

        let fundBright = bandEnergy(bright, lo: 150, hi: 260)
        let fundDark = bandEnergy(dark, lo: 150, hi: 260)
        let topBright = bandEnergy(bright, lo: 3300, hi: 4100)
        let topDark = bandEnergy(dark, lo: 3300, hi: 4100)

        let fundDropDb = 10 * log10(max(fundDark, 1e-20) / max(fundBright, 1e-20))
        let topDropDb = 10 * log10(max(topDark, 1e-20) / max(topBright, 1e-20))
        // Top-mode band must drop at least 6 dB MORE than the fundamental band.
        #expect(topDropDb <= fundDropDb - 6.0,
                "Top-mode band drop (\(topDropDb) dB) must exceed fundamental drop (\(fundDropDb) dB) by >= 6 dB")
    }

    @Test("Modal audible on impulse: default decay wet tail peak > -30 dBFS")
    func audibleOnImpulse() {
        // Red: per-mode impulse gain ~1/(sr*T60) with fixed *30 makeup -> impulse
        // wet -43.2 dB (inaudible on percussion). Fix: per-mode normalization so
        // ring-out is decay-invariant and percussion-audible.
        let wet = wetImpulse(CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100), params: modalDefaults, seconds: 4.0)
        // Peak of the tail (skip the first 5 ms transient).
        let start = Int(0.005 * 44100)
        var peak: Float = 0
        for i in start..<wet.count { peak = max(peak, abs(wet[i])) }
        let peakDb = 20 * log10(max(peak, 1e-12))
        #expect(peakDb > -30,
                "Modal impulse wet tail peak \(peakDb) dBFS must exceed -30 (was -43.2)")
    }

    @Test("Modal DRIVE is character not volume: wet RMS flat across drive")
    func driveIsCharacterNotVolume() {
        // Red: tanh(x*drive)/drive at INPUT attenuates -1.77 dB across drive 0.5-3.
        // Fix: drop the /drive, move saturation to OUTPUT. Level stays ~flat.
        func wetRMS(drive: Double) -> Float {
            var p = modalDefaults
            p["rv_drive"] = drive
            let wet = wetSine(CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100), params: p,
                              freq: 200, amp: 0.3, seconds: 1.5)
            let start = 44100 / 2
            var sumSq: Float = 0
            for i in start..<wet.count { sumSq += wet[i] * wet[i] }
            return (sumSq / Float(max(1, wet.count - start))).squareRoot()
        }
        let lo = 20 * log10(max(wetRMS(drive: 0.5), 1e-12))
        let hi = 20 * log10(max(wetRMS(drive: 3.0), 1e-12))
        #expect(abs(hi - lo) <= 4.0,
                "Modal wet RMS across drive 0.5-3 spans \(abs(hi - lo)) dB; want <= 4 dB")
    }

    @Test("Modal sustained sine does not clip the output rail")
    func sustainedDoesNotClip() {
        // The big voicing change must not make a sustained tone at a resonance
        // pin the soft-clip rail. -9 dBFS sine (amp 0.355) at the fundamental.
        let p = modalDefaults
        let wet = wetSine(CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100), params: p,
                          freq: 200, amp: 0.355, seconds: 2.0)
        var peak: Float = 0
        for v in wet { peak = max(peak, abs(v)) }
        #expect(peak < 0.98,
                "Modal sustained sine wet peak \(peak) must stay below the rail (< 0.98)")
        _ = p
    }

    // ====================================================================
    // MARK: - Granular
    // ====================================================================

    @Test("Granular PITCH 0 is unison: 440 in -> dominant 440 not 880")
    func pitchZeroIsUnison() {
        // Red: readPos -= pitchRatio with a write head moving at 1 makes the
        // absolute read rate 1+pitchRatio; PITCH 0 -> octave up (880). Fix:
        // readPos -= (pitchRatio - 1).
        var p = granularDefaults
        p["rv_pitch"] = 0
        p["rv_spread"] = 0.0  // mono, deterministic
        let wet = wetSine(CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100), params: p,
                          freq: 440, amp: 0.4, seconds: 2.0)
        // Compare 440 vs 880 dominance in the tail.
        let dom = dominantFreq(wet, candidates: [220, 440, 880])
        #expect(dom == 440,
                "PITCH 0 dominant must be 440 (unison), got \(dom)")
    }

    @Test("Granular PITCH -12 works: dominant in the 220 region")
    func pitchDownWorks() {
        // Red: pitch-down impossible (-12 -> +7 st). Fix makes -12 a true octave down.
        var p = granularDefaults
        p["rv_pitch"] = -12
        p["rv_spread"] = 0.0
        let wet = wetSine(CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100), params: p,
                          freq: 440, amp: 0.4, seconds: 2.0)
        let dom = dominantFreq(wet, candidates: [220, 440, 880])
        #expect(dom == 220,
                "PITCH -12 dominant must be 220 (octave down), got \(dom)")
    }

    @Test("Granular DECAY extends tail: DECAY 10 tail >> DECAY 0.5")
    func decayExtendsTail() {
        // Red: decay writes no feedback; tail shape identical (5.4 dB trim only),
        // tail length set solely by SIZE. Fix: write wet*fb back into the buffers.
        func tailRMS(decay: Double) -> Float {
            var p = granularDefaults
            p["rv_decay"] = decay
            // Short burst then silence; measure the late tail.
            var pp = p
            pp["rv_mix"] = 1.0
            let engine = CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100)
            engine.updateParams(pp)
            let n = Int(2.5 * 44100)
            var sig = [Float](repeating: 0, count: n)
            for i in 0..<2048 { sig[i] = 0.5 }
            let wet = driveReverbEngine(engine, signal: sig, sampleRate: 44100)
            let a = Int(1.4 * 44100), b = Int(1.6 * 44100)
            var sumSq: Float = 0
            for i in a..<min(b, wet.count) { sumSq += wet[i] * wet[i] }
            return (sumSq / Float(max(1, b - a))).squareRoot()
        }
        let r05 = tailRMS(decay: 0.5)
        let r10 = tailRMS(decay: 10.0)
        let db05 = 20 * log10(max(r05, 1e-12))
        let db10 = 20 * log10(max(r10, 1e-12))
        #expect(db10 > db05 + 6.0,
                "DECAY 10 tail (\(db10) dB) must exceed DECAY 0.5 (\(db05) dB) by >= 6 dB")
    }

    @Test("Granular SPRD is continuous: corr at 0.25 between corr at 0 and 1")
    func spreadIsContinuous() {
        // Red: offsetR binary (full decorrelation at knob 0.02). Fix: continuous
        // offset scatter so intermediate spread gives intermediate correlation.
        func corr(spread: Double) -> Float {
            var p = granularDefaults
            p["rv_spread"] = spread
            p["rv_mix"] = 1.0
            let engine = CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100)
            engine.updateParams(p)
            let n = Int(2.0 * 44100)
            var sig = [Float](repeating: 0, count: n)
            for i in 0..<n { sig[i] = 0.3 * sin(2 * Float.pi * 440 * Float(i) / 44100) }
            let (l, r) = driveStereo(engine, signalL: sig, signalR: sig)
            return interchannelCorr(l, r)
        }
        let c0 = corr(spread: 0.0)
        let c25 = corr(spread: 0.25)
        let c1 = corr(spread: 1.0)
        // Intermediate spread gives intermediate correlation (continuity).
        #expect(c25 < c0 + 0.05 && c25 > c1 - 0.05,
                "SPRD 0.25 corr (\(c25)) must lie between SPRD 0 (\(c0)) and SPRD 1 (\(c1))")
        #expect(c0 > c1,
                "SPRD 0 corr (\(c0)) must exceed SPRD 1 corr (\(c1))")
    }

    @Test("Granular DENS level normalized: wet RMS flat across density")
    func densityLevelNormalized() {
        // Red: scheduler spawns 1+7*density grains with no 1/sqrt(density) norm;
        // DENS doubles as a +8.7 dB loudness control. Fix: scale wet by
        // 1/sqrt(1+7*density).
        func wetRMS(density: Double) -> Float {
            var p = granularDefaults
            p["rv_density"] = density
            p["rv_spread"] = 0.0
            let wet = wetSine(CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100), params: p,
                              freq: 440, amp: 0.4, seconds: 2.0)
            let start = 44100 / 2
            var sumSq: Float = 0
            for i in start..<wet.count { sumSq += wet[i] * wet[i] }
            return (sumSq / Float(max(1, wet.count - start))).squareRoot()
        }
        let lo = 20 * log10(max(wetRMS(density: 0.0), 1e-12))
        let hi = 20 * log10(max(wetRMS(density: 1.0), 1e-12))
        #expect(abs(hi - lo) <= 3.0,
                "Granular wet RMS across DENS spans \(abs(hi - lo)) dB; want <= 3 dB")
    }
}
