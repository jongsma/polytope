import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

// MARK: - BBD Delay Calibration Tests
//
// Task 4 of the 2026-06-12 delay/reverb overhaul plan.
//
// Red baselines recorded against the Task-1 branch (Task 1 fixes in place,
// deliberate 2x clock formula still retained per plan):
//
//   echoTimeMatchesKnob (MN3005, 100 ms)
//     red: echo lands at ~200 ms (2x knob). Cause: fClockBase=stages/(2*delaySec)
//     + one-advance-per-tick -> delay = stages/fClock = 2*delaySec.
//     THE preset-impacting fix: fClockBase = stagesF/delaySec.
//
//   echoTimeMatchesKnob (PT2399, 100 ms)
//     red: same 2x error (formula applies to all chips).
//
//   shortTimesReachable (MN3005, 30 ms)
//     red: fClock=4096/(2*0.03)=68267 Hz; samplesPerTick=0.646; while-loop
//     advances 1 slot/sample; 4096 samples=92.9 ms (dead zone floor).
//     green: fClock=4096/0.03=136533 Hz; ~3 advances/sample; ~1323 samples=30 ms.
//
//   lfoRateIsReal  PIN (Task 1 fixed; documents green-on-arrival status)
//     Task 1 persisted lfoPhase across blocks. At rate 2 Hz the LFO is real.
//     Adjacent 512-sample blocks must NOT be identical (block-periodic correlation < 0.98).
//
//   driveLevelDiscipline (MN family)
//     red: tanhApprox(x*drive)/drive over-compensates; wet RMS falls -3 dB
//     across drive 0.5..3. Fix: normalize-before-saturate (d8615e5 invariant).
//
//   driveLevelDiscipline (PT2399)
//     red: hard-clip max(-1.2,min(1.0,x*drive)) uncompensated; RMS rises +1.4 dB
//     AND DC leaks (mean -0.057..-0.107 at full mix).
//
//   pt2399NoDC
//     red: mean=-0.107 at drive=3, mix=1 from asymmetric -1.2/+1.0 clip rails.
//     Fix: 5 Hz one-pole HP on the PT2399 wet path.
//
//   bandwidthCouplingPin  GREEN PIN
//     The bandwidth-tracks-clock coupling is correct physical behaviour (praised
//     in the 2026-06-12 audit). After the formula fix, longer delays must still
//     produce darker output. Measured via HF-proxy (first-difference energy ratio).

@Suite("BBD Delay Calibration Tests")
struct BBDDelayTests {

    // MARK: - Helpers

    /// Run an impulse through a BBD engine and return the sample index of the
    /// first-echo peak in the wet output. Searches [searchStart, searchEnd).
    private func echoSampleIndex(
        chip: Int,
        delayMs: Double,
        sampleRate: Int = 44100,
        searchStart: Int = 200,
        searchEnd: Int? = nil
    ) -> Int {
        let nSamples = sampleRate * 2
        var left = [Float](repeating: 0, count: nSamples)
        var right = [Float](repeating: 0, count: nSamples)
        left[0] = 1.0; right[0] = 1.0

        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sampleRate)
        engine.updateParams([
            "dl_chip": Double(chip),
            "dl_time": delayMs,
            "dl_feedback": 0.0,
            "dl_drive": 1.0,
            "dl_tone": 0.5,
            "dl_lfo_rate": 0,
            "dl_lfo_depth": 0,
            "dl_mix": 1.0
        ])
        engine.process(left: &left, right: &right, frameCount: nSamples, sampleRate: sampleRate)

        let end = searchEnd ?? nSamples
        var peakIdx = searchStart
        var peakAbs: Float = 0
        for i in searchStart..<end {
            let a = abs(left[i])
            if a > peakAbs { peakAbs = a; peakIdx = i }
        }
        return peakIdx
    }

    /// RMS of signal[from..<(to ?? count)].
    private func rms(_ signal: [Float], from: Int = 0, to: Int? = nil) -> Float {
        let end = to ?? signal.count
        guard end > from else { return 0 }
        var sum: Float = 0
        for i in from..<end { sum += signal[i] * signal[i] }
        return (sum / Float(end - from)).squareRoot()
    }

    /// Mean (DC) of signal[from..<(to ?? count)].
    private func mean(_ signal: [Float], from: Int = 0, to: Int? = nil) -> Float {
        let end = to ?? signal.count
        guard end > from else { return 0 }
        var sum: Float = 0
        for i in from..<end { sum += signal[i] }
        return sum / Float(end - from)
    }

    // MARK: - echoTimeMatchesKnob

    @Test("Echo time matches knob: MN3005 100 ms -> first echo within +-3 ms")
    func echoTimeMatchesKnob_MN3005() {
        // red: echo at ~200 ms (8820 samples) due to fClockBase=stages/(2*delaySec).
        // green: echo at ~100 ms (4410 +- 132 samples) after fClock=stages/delaySec.
        let sr = 44100
        let delayMs: Double = 100
        let expected = Int(delayMs / 1000 * Double(sr))   // 4410
        let tol = Int(3.0 / 1000 * Double(sr))            // 132

        let peak = echoSampleIndex(chip: 0, delayMs: delayMs, sampleRate: sr)
        let err = abs(peak - expected)
        #expect(err <= tol,
                "MN3005 100 ms: expected echo at \(expected) samples, got \(peak) (err \(err); red=~8820)")
    }

    @Test("Echo time matches knob: PT2399 100 ms -> first echo within +-3 ms")
    func echoTimeMatchesKnob_PT2399() {
        // red: same 2x error -- chip 3 uses the same fClockBase formula.
        let sr = 44100
        let delayMs: Double = 100
        let expected = Int(delayMs / 1000 * Double(sr))   // 4410
        let tol = Int(3.0 / 1000 * Double(sr))            // 132

        let peak = echoSampleIndex(chip: 3, delayMs: delayMs, sampleRate: sr)
        let err = abs(peak - expected)
        #expect(err <= tol,
                "PT2399 100 ms: expected echo at \(expected) samples, got \(peak) (err \(err); red=~8820)")
    }

    // MARK: - shortTimesReachable

    @Test("Short times reachable: MN3005 30 ms knob -> echo within +-3 ms of 30 ms")
    func shortTimesReachable_MN3005() {
        // red (old formula + partial multi-advance):
        //   fClock=4096/(2*0.03)=68267 Hz; samplesPerTick=0.646;
        //   while loop: 1 advance/sample -> 4096 samples = 92.9 ms.
        // green (corrected formula + multi-advance):
        //   fClock=4096/0.03=136533 Hz; samplesPerTick=0.323;
        //   ~3 advances/sample -> 4096/3.09 ~= 1323 samples ~= 30 ms.
        let sr = 44100
        let delayMs: Double = 30
        let expected = Int(delayMs / 1000 * Double(sr))   // 1323
        let tol = Int(3.0 / 1000 * Double(sr))            // 132

        // Search up to 300 ms to catch both the correct position and the red 92.9 ms floor.
        let peak = echoSampleIndex(chip: 0, delayMs: delayMs, sampleRate: sr,
                                   searchStart: 50, searchEnd: Int(0.3 * Double(sr)))
        let err = abs(peak - expected)
        #expect(err <= tol,
                "MN3005 30 ms: expected echo at ~\(expected) samples, got \(peak) (err \(err); red=4096 = 92.9 ms dead zone)")
    }

    // MARK: - lfoRateIsReal (PIN -- green since Task 1)

    @Test("LFO rate is real: 2 Hz modulation does not repeat every block (pin from Task 1)")
    func lfoRateIsReal() {
        // PIN: Task 1 persisted lfoPhase across blocks, ending the ~86 Hz per-block
        // reset. This test documents the fix as a regression pin.
        //
        // Method: process a 440 Hz sine block-by-block at rate=2 Hz, depth=0.1.
        // Compute cross-correlation of block N with block N+1. With a real 2 Hz LFO,
        // adjacent blocks look different (the LFO is mid-cycle across the block).
        // With the old reset bug, every block started at lfoPhase=0 -> output was
        // blockSize-periodic -> adjacent blocks nearly identical (correlation ~1).
        let sr = 44100
        let blockSize = 512
        let nBlocks = sr / blockSize
        let nSamples = nBlocks * blockSize

        let sineSignal = renderSine(freq: 440, amp: 0.5,
                                    seconds: Float(nSamples) / Float(sr),
                                    sr: Float(sr))

        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sr)
        engine.updateParams([
            "dl_chip": 0,
            "dl_time": 50,
            "dl_feedback": 0.0,
            "dl_drive": 1.0,
            "dl_tone": 0.5,
            "dl_lfo_rate": 2.0,
            "dl_lfo_depth": 0.1,
            "dl_mix": 1.0
        ])

        var output = [Float](repeating: 0, count: nSamples)
        var pos = 0
        while pos < nSamples {
            let end = min(pos + blockSize, nSamples)
            let n = end - pos
            var blockL = Array(sineSignal[pos..<end])
            var blockR = [Float](repeating: 0, count: n)
            engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sr)
            output.replaceSubrange(pos..<end, with: blockL)
            pos = end
        }

        // Cross-correlation of adjacent blocks, normalised by self-correlation.
        // Skip the first 50 ms (BBD settling time = delay time).
        let guardSamples = 2205
        let nCheckBlocks = 10
        var crossCorr: Float = 0
        var selfCorr: Float = 0
        for b in 0..<nCheckBlocks {
            let start = guardSamples + b * blockSize
            let next  = start + blockSize
            guard next + blockSize <= nSamples else { break }
            for i in start..<(start + blockSize) {
                crossCorr += output[i] * output[i + blockSize]
                selfCorr  += output[i] * output[i]
            }
        }

        // If lfoPhase was reset every block the output would be blockSize-periodic
        // -> crossCorr/selfCorr ~= 1.0. With a real 2 Hz LFO at 512-sample blocks
        // the LFO covers ~23 degrees per block -> adjacent blocks differ -> ratio < 0.98.
        let correlation = selfCorr > 1e-10 ? crossCorr / selfCorr : 1.0
        #expect(correlation < 0.98,
                "LFO block-correlation \(correlation) must be < 0.98 (red was ~1.0 when phase reset every block)")
    }

    // MARK: - driveLevelDiscipline

    @Test("Drive level discipline: MN3005 wet RMS within +-2 dB across drive 0.5..3")
    func driveLevelDiscipline_MN3005() {
        // red: saturate()=tanhApprox(x*drive)/drive; wet RMS falls ~-3 dB from
        // drive=0.5 to drive=3 (hidden attenuator; measured 0.348->0.245 on 0.5-amp sine).
        // green (normalize-before-saturate): RMS within +-2 dB rel drive=1.0.
        let sr = 44100
        let sine = renderSine(freq: 440, amp: 0.5,
                              seconds: 0.5, sr: Float(sr))
        let drives: [Double] = [0.5, 1.0, 2.0, 3.0]
        var rmsValues: [Float] = []

        for drive in drives {
            var left = sine
            var right = [Float](repeating: 0, count: sine.count)
            let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sr)
            engine.updateParams([
                "dl_chip": 0,
                "dl_time": 100,
                "dl_feedback": 0.0,
                "dl_drive": drive,
                "dl_tone": 0.5,
                "dl_lfo_rate": 0,
                "dl_lfo_depth": 0,
                "dl_mix": 1.0
            ])
            engine.process(left: &left, right: &right,
                           frameCount: left.count, sampleRate: sr)
            // Measure echo region only (skip first 100 ms + 20 ms margin).
            let echoStart = Int(0.12 * Float(sr))
            rmsValues.append(rms(left, from: echoStart))
        }

        let refRMS = rmsValues[1]  // drive=1.0
        guard refRMS > 1e-6 else {
            Issue.record("MN3005 reference RMS too low -- engine not producing output")
            return
        }
        for (i, driveRMS) in rmsValues.enumerated() {
            let dBRel = 20 * log10(driveRMS / refRMS)
            #expect(abs(dBRel) <= 2.0,
                    "MN3005 drive=\(drives[i]): wet RMS \(String(format:"%.2f",dBRel)) dB rel drive=1 (must be +-2 dB; red was -3 dB drift)")
        }
    }

    @Test("Drive level discipline: PT2399 wet RMS within +-2 dB across drive 0.5..3")
    func driveLevelDiscipline_PT2399() {
        // red: hard-clip max(-1.2,min(1.0,x*drive)) uncompensated; at drive=3 on
        // 0.5-amp sine wet RMS rises +1.4 dB AND DC leaks (mean -0.107 at full mix).
        // green: normalize-before-saturate + DC blocker -> +-2 dB, |mean|<1e-3.
        let sr = 44100
        let sine = renderSine(freq: 440, amp: 0.5,
                              seconds: 0.5, sr: Float(sr))
        let drives: [Double] = [0.5, 1.0, 2.0, 3.0]
        var rmsValues: [Float] = []

        for drive in drives {
            var left = sine
            var right = [Float](repeating: 0, count: sine.count)
            let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sr)
            engine.updateParams([
                "dl_chip": 3,
                "dl_time": 100,
                "dl_feedback": 0.0,
                "dl_drive": drive,
                "dl_tone": 0.5,
                "dl_lfo_rate": 0,
                "dl_lfo_depth": 0,
                "dl_mix": 1.0
            ])
            engine.process(left: &left, right: &right,
                           frameCount: left.count, sampleRate: sr)
            let echoStart = Int(0.12 * Float(sr))
            rmsValues.append(rms(left, from: echoStart))
        }

        let refRMS = rmsValues[1]
        guard refRMS > 1e-6 else {
            Issue.record("PT2399 reference RMS too low -- engine not producing output")
            return
        }
        for (i, driveRMS) in rmsValues.enumerated() {
            let dBRel = 20 * log10(driveRMS / refRMS)
            #expect(abs(dBRel) <= 2.0,
                    "PT2399 drive=\(drives[i]): wet RMS \(String(format:"%.2f",dBRel)) dB rel drive=1 (must be +-2 dB; red was +1.4 dB at drive=3)")
        }
    }

    // MARK: - pt2399NoDC

    @Test("PT2399 no DC: |mean| < 1e-3 at drive=3, mix=1")
    func pt2399NoDC() {
        // red: asymmetric clip rails (-1.2/+1.0) at drive=3 on 0.5-amp sine
        // inject net-negative DC; measured mean=-0.107 in the wet tail.
        // green: 5 Hz one-pole HP on the PT2399 wet path removes the DC offset.
        let sr = 44100
        let sine = renderSine(freq: 440, amp: 0.5, seconds: 1.0, sr: Float(sr))
        var left = sine
        var right = [Float](repeating: 0, count: sine.count)

        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sr)
        engine.updateParams([
            "dl_chip": 3,
            "dl_time": 100,
            "dl_feedback": 0.0,
            "dl_drive": 3.0,
            "dl_tone": 0.5,
            "dl_lfo_rate": 0,
            "dl_lfo_depth": 0,
            "dl_mix": 1.0
        ])
        engine.process(left: &left, right: &right, frameCount: left.count, sampleRate: sr)

        // Measure DC after first echo + 20 ms guard.
        let guardSamples = Int(0.12 * Float(sr))
        let dcMean = mean(left, from: guardSamples)
        #expect(abs(dcMean) < 1e-3,
                "PT2399 drive=3 mix=1: |mean|=\(abs(dcMean)) must be < 1e-3 (red=-0.107 from asymmetric clip rails)")
    }

    // MARK: - bbdAliasRejection (Task 2: multi-pole AA/reconstruction)

    @Test("BBD alias rejection: clock image folds well below the wet tone")
    func bbdAliasRejection() {
        // Audit premise (2026-06-12): the BBD sample-and-hold at f_clock creates
        // spectral images of the input at f_clock +- f_in. The reconstruction
        // lowpass is supposed to remove the lowest image (f_clock - f_in); the audit
        // measured a 5 kHz input at the 200 ms knob (image at 10240 - 5000 = 5240 Hz)
        // and found the image at only ~-1 dB rel the wet tone. But the 5240 Hz image
        // sits only 5% away from the 5000 Hz tone -- NO lowpass can separate two
        // tones that close, so that probe is a measurement artifact, not a fixable
        // failure (1-pole -1.5 dB -> 3-pole -2.0 dB: the cascade cannot help there).
        //
        // The real, fixable failure is an image that folds clearly ABOVE the tone so
        // the rolloff slope can act on it. MN3205 (2048 stages) at the 200 ms knob
        // gives f_clock = 10240 Hz; a 3.5 kHz input folds its image to
        // 10240 - 3500 = 6740 Hz, while the 3.5 kHz tone sits at the AA/recon cutoff
        // (f_clock/3 = 3413 Hz) and largely passes.
        //
        // RED  (single one-pole AA + reconstruction at f_clock/3): image at 6740 Hz
        //   measured -9.71 dB rel the wet tone (audible image just below the tone).
        // GREEN (3 cascaded one-poles per stage, 18 dB/oct): image at 6740 Hz
        //   measured -16.19 dB rel the wet tone. Threshold -14 dB with margin.
        let sr = 44100
        let seconds: Float = 0.5
        let fin: Float = 3500
        let fClock: Float = 10240
        let imageFreq = fClock - fin   // 6740 Hz
        let sine = renderSine(freq: fin, amp: 0.5, seconds: seconds, sr: Float(sr))

        var left = sine
        var right = [Float](repeating: 0, count: sine.count)
        let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sr)
        engine.updateParams([
            "dl_chip": 1,        // MN3205, 2048 stages
            "dl_time": 200,      // f_clock = 2048 / 0.2 = 10240 Hz
            "dl_feedback": 0.0,
            "dl_drive": 1.0,
            "dl_tone": 0.5,      // mid tone (AA/recon cutoff blends toward f_clock/3)
            "dl_lfo_rate": 0,
            "dl_lfo_depth": 0,
            "dl_mix": 1.0        // fully wet: only the BBD path is measured
        ])
        engine.process(left: &left, right: &right, frameCount: left.count, sampleRate: sr)

        // Steady-state window: skip the 200 ms echo onset + 20 ms guard.
        let guardSamples = Int(0.22 * Float(sr))
        let window = Array(left[guardSamples...])

        let n = window.count
        let toneBin  = Int((fin       * Float(n) / Float(sr)).rounded())
        let aliasBin = Int((imageFreq * Float(n) / Float(sr)).rounded())

        let toneAmp  = harmonicAmplitude(signal: window, bin: toneBin,  fundamental: fin,       sr: Float(sr))
        let aliasAmp = harmonicAmplitude(signal: window, bin: aliasBin, fundamental: imageFreq, sr: Float(sr))

        let aliasDbRel = 20 * log10(max(aliasAmp, 1e-9) / max(toneAmp, 1e-9))
        #expect(aliasDbRel < -14.0,
                "Clock image at \(imageFreq) Hz = \(String(format:"%.2f",aliasDbRel)) dB rel wet tone; must be < -14 dB (red single-pole was ~-9.7 dB; 3-pole cascade -16.2 dB)")
    }

    // MARK: - bandwidthCouplingPin (GREEN PIN)

    @Test("Bandwidth-clock coupling survives formula fix: 200 ms is darker than 50 ms (pin)")
    func bandwidthCouplingPin() {
        // GREEN PIN: bandwidth-tracks-clock coupling is the correct physical model
        // (praised by the 2026-06-12 audit). This must survive the fClock formula fix.
        //
        // At slower clock (longer delay) the anti-aliasing LP cutoff = fClock/3 drops,
        // rolling off more HF. We measure a HF-proxy (first-difference energy /
        // total energy) on the wet output with tone=0 (fully dark, strongest AA).
        // Longer delay must have strictly lower HF-proxy than shorter delay.
        let sr = 44100
        let nSamples = sr / 2

        let lf = renderSine(freq: 440,  amp: 0.5, seconds: 0.5, sr: Float(sr))
        let hf = renderSine(freq: 8000, amp: 0.5, seconds: 0.5, sr: Float(sr))
        let mixed: [Float] = zip(lf, hf).map { $0 + $1 }

        func runBBD(delayMs: Double) -> [Float] {
            var left = mixed
            var right = [Float](repeating: 0, count: nSamples)
            let engine = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: sr)
            engine.updateParams([
                "dl_chip": 0,
                "dl_time": delayMs,
                "dl_feedback": 0.0,
                "dl_drive": 1.0,
                "dl_tone": 0.0,   // fully dark: strongest anti-aliasing
                "dl_lfo_rate": 0,
                "dl_lfo_depth": 0,
                "dl_mix": 1.0
            ])
            engine.process(left: &left, right: &right,
                           frameCount: nSamples, sampleRate: sr)
            return left
        }

        // HF proxy: first-difference energy / total energy (dimensionless).
        // Higher ratio = more HF content relative to total energy.
        func hfProxy(_ signal: [Float], from: Int) -> Float {
            var fdEnergy: Float = 0
            var totEnergy: Float = 0
            for i in (from + 1)..<signal.count {
                let d = signal[i] - signal[i - 1]
                fdEnergy += d * d
                totEnergy += signal[i] * signal[i]
            }
            return totEnergy > 1e-12 ? fdEnergy / totEnergy : 0
        }

        let out50  = runBBD(delayMs: 50)
        let out200 = runBBD(delayMs: 200)

        // Skip the echo-less guard region in each output.
        let guard50  = Int(0.06 * Float(sr))   // 60 ms guard for 50 ms delay
        let guard200 = Int(0.22 * Float(sr))   // 220 ms guard for 200 ms delay

        let proxy50  = hfProxy(out50,  from: guard50)
        let proxy200 = hfProxy(out200, from: guard200)

        #expect(proxy200 < proxy50,
                "Bandwidth pin: 200 ms delay HF-proxy \(proxy200) must be < 50 ms proxy \(proxy50) (slower clock = darker)")
    }

    // MARK: - feedbackDiesAway

    // The in-loop saturator has slope 1 at every DRIVE, so the loop gain is FDBK
    // and the repeats always fall (CLAUDE.md gotcha: gain above 1 inside a feedback
    // loop self-sustains). Full-scale input on every chip; the loudest sample must
    // lie in the first echo, never in a later repeat.
    // The bar is -90 dB: 120 round trips in 30 s, so -60 dB would admit a
    // loop gain up to 1.05 x FDBK; -90 dB admits at most 1.02 x (a correct
    // loop sits near -110 dB before its losses).
    @Test("FDBK 0.9 at DRIVE 3 dies below -90 dB within 30 s", arguments: [0, 1, 2, 3])
    func feedbackDiesAway(chip: Int) {
        let e = CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100)
        e.updateParams(["dl_chip": Double(chip), "dl_time": 250, "dl_feedback": 0.9,
                        "dl_drive": 3, "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0, "dl_mix": 1])
        var sig = [Float](repeating: 0, count: 44100 * 30)
        let burst = renderSine(freq: 200, amp: 1.0, seconds: 0.1)
        sig.replaceSubrange(0..<burst.count, with: burst)
        let out = driveDelayEngine(e, signal: sig)
        let peak = out.map(abs).max()!
        let lastSecond = out.suffix(44100).map(abs).max()!
        #expect(peak > 0.05)
        // The loudest sample lies in the first echo (250 ms after the 0.1 s burst), never later.
        let peakIndex = out.indices.max { abs(out[$0]) < abs(out[$1]) }!
        #expect(peakIndex < Int(0.40 * 44100), "chip \(chip): peak at \(peakIndex)")
        #expect(lastSecond < peak * 3.2e-5, "chip \(chip): \(20 * log10(lastSecond / peak)) dB")
    }
}
