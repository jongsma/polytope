import Testing
import Foundation
@testable import GroovyBox

// Helper: measure peak instantaneous pitch deviation of a sine through the tape stage.
//
// Pitch deviation is estimated from positive-going zero-crossing intervals.
// Consecutive crossings are grouped into windows of `periodsPerWindow` periods;
// the mean frequency of each window is compared to the nominal frequency. The
// function returns max(|f_window / nominalHz - 1|) over all windows.
//
// A window of 10 periods of a 1 kHz tone spans ~441 samples -- well under the
// 12 Hz flutter half-period of ~1837 samples -- so modulation is resolved.
private func measurePeakPitchDeviation(
    output: [Float],
    skipSamples: Int,
    nominalHz: Float,
    sampleRate: Float,
    periodsPerWindow: Int = 10
) -> Float {
    // Collect fractional-sample zero crossings (positive-going).
    var crossings: [Float] = []
    crossings.reserveCapacity(output.count / Int(sampleRate / nominalHz))
    for i in (skipSamples + 1)..<output.count {
        let prev = output[i - 1]
        let curr = output[i]
        if prev < 0 && curr >= 0 {
            // Linear interpolation for fractional position.
            let frac = (-prev) / (curr - prev)
            crossings.append(Float(i - 1) + frac)
        }
    }
    guard crossings.count >= periodsPerWindow + 1 else { return 0 }

    var peakDev: Float = 0
    let windowStep = periodsPerWindow
    var start = 0
    while start + periodsPerWindow < crossings.count {
        let t0 = crossings[start]
        let t1 = crossings[start + periodsPerWindow]
        let intervalSamples = t1 - t0
        // periodsPerWindow cycles in intervalSamples samples.
        let freq = Float(periodsPerWindow) * sampleRate / intervalSamples
        let dev = abs(freq / nominalHz - 1.0)
        if dev > peakDev { peakDev = dev }
        start += windowStep
    }
    return peakDev
}

@Suite("Tape Wow/Flutter Calibration Tests")
struct TapeWowFlutterTests {

    // Shared input generator: pure sine at nominalHz, amplitude 0.1.
    private func makeSine(nominalHz: Float, sampleRate: Float, durationSecs: Float) -> [Float] {
        let n = Int(sampleRate * durationSecs)
        var buf = [Float](repeating: 0, count: n)
        for i in 0..<n {
            buf[i] = 0.1 * sin(2 * Float.pi * nominalHz * Float(i) / sampleRate)
        }
        return buf
    }

    // MARK: - Flutter calibration

    @Test("Flutter depth 0.001 produces < 1% peak pitch deviation")
    func flutterCalibration() {
        // tape_drive: 0.5 (minimum, nearly linear through Langevin),
        // tape_sat_a: 2.0 (softest Langevin curvature),
        // tape_head_bump: 0.0 (no resonant coloration),
        // tape_wow: 0.0 (isolate flutter),
        // tape_flutter: 0.001 (knob value = 0.1% speed-deviation ratio),
        // tape_noise: 0.0 (deterministic),
        // tape_mix: 1.0 (full wet for clean measurement),
        // tape_speed: 1 (15 IPS, 12 Hz flutter rate).

        let sr: Float = 44100
        let params: [String: Double] = [
            "tape_drive": 0.5,
            "tape_sat_a": 2.0,
            "tape_head_bump": 0.0,
            "tape_wow": 0.0,
            "tape_flutter": 0.001,
            "tape_noise": 0.0,
            "tape_mix": 1.0,
            "tape_speed": 1
        ]

        let tape = CppMasterStage.tape(sampleRate: Int(sr))
        tape.updateParams(params)

        let nominalHz: Float = 1000
        let durationSecs: Float = 2.0
        var left = makeSine(nominalHz: nominalHz, sampleRate: sr, durationSecs: durationSecs)
        var right = left

        tape.process(left: &left, right: &right,
                     frameCount: left.count, sampleRate: Int(sr))

        // Skip first 0.5 s (delay-line fill + LFO settle).
        let skipSamples = Int(sr * 0.5)
        let peakDev = measurePeakPitchDeviation(
            output: left,
            skipSamples: skipSamples,
            nominalHz: nominalHz,
            sampleRate: sr,
            periodsPerWindow: 10
        )

        // Buggy code: depth*sr as delay amplitude -> deviation ~0.075 (7.5%).
        // Fixed code: depth*sr/(2*pi*rate) -> deviation ~0.001 (0.1%).
        // Regression guard: must stay far below 0.075.
        // Upper calibration bound: within ~4x of the 0.001 knob value
        // (loose enough to survive multi-component flutter + transient coupling).
        #expect(peakDev < 0.01,
                "Buggy code produces ~0.075; peakDev=\(peakDev) -- regression guard")
        #expect(peakDev > 0.0002,
                "Flutter should be audible (not zeroed); peakDev=\(peakDev)")
        #expect(peakDev < 0.004,
                "Flutter depth 0.001 should produce <0.4% pitch deviation; peakDev=\(peakDev)")
    }

    // MARK: - Wow calibration

    @Test("Wow depth 0.003 produces < 0.9% peak pitch deviation")
    func wowCalibration() {
        // Wow rate at speed 1 is 0.6 Hz. Use 4 s to observe multiple wow cycles.
        // Buggy code: deviation = 0.003 * 2*pi * 0.6 = ~0.0113 (1.13%).
        // Fixed code: deviation = 0.003 (0.3%).

        let sr: Float = 44100
        let params: [String: Double] = [
            "tape_drive": 0.5,
            "tape_sat_a": 2.0,
            "tape_head_bump": 0.0,
            "tape_wow": 0.003,
            "tape_flutter": 0.0,
            "tape_noise": 0.0,
            "tape_mix": 1.0,
            "tape_speed": 1
        ]

        let tape = CppMasterStage.tape(sampleRate: Int(sr))
        tape.updateParams(params)

        let nominalHz: Float = 1000
        let durationSecs: Float = 4.0
        var left = makeSine(nominalHz: nominalHz, sampleRate: sr, durationSecs: durationSecs)
        var right = left

        tape.process(left: &left, right: &right,
                     frameCount: left.count, sampleRate: Int(sr))

        let skipSamples = Int(sr * 0.5)
        let peakDev = measurePeakPitchDeviation(
            output: left,
            skipSamples: skipSamples,
            nominalHz: nominalHz,
            sampleRate: sr,
            periodsPerWindow: 10
        )

        // Regression guard: buggy code gives ~0.0113; keep well below that.
        // Lower: wow is audible. Upper: calibrated near the 0.003 knob value.
        #expect(peakDev > 0.0006,
                "Wow should be audible (not zeroed); peakDev=\(peakDev)")
        #expect(peakDev < 0.009,
                "Wow depth 0.003 should give <0.9% deviation; got \(peakDev) -- buggy code gives ~0.0113")
    }

    // MARK: - Transient coupling

    @Test("Flutter deviation is larger for loud input than quiet input")
    func transientCoupling() {
        // Envelope follower (on the pre-drive input) boosts flutter on
        // loud material. Quiet sine (amplitude 0.1): env settles near peak
        // ~0.09 via the 120 ms release, boost ~1.19. Loud sine (amplitude
        // 0.8): env ~0.75, boost = 2.0 (clamped).
        // Measured ratio of peak deviations: ~1.4; assert >= 1.2 with margin.
        //
        // Both amplitudes produce measurable output through the Langevin stage
        // (output range ±0.0003 and ±0.002 respectively at these settings) --
        // avoid sub-threshold amplitudes that hit floating-point noise floor.

        let sr: Float = 44100
        let nominalHz: Float = 1000
        let durationSecs: Float = 2.0

        let baseParams: [String: Double] = [
            "tape_drive": 0.5,
            "tape_sat_a": 2.0,
            "tape_head_bump": 0.0,
            "tape_wow": 0.0,
            "tape_flutter": 0.001,
            "tape_noise": 0.0,
            "tape_mix": 1.0,
            "tape_speed": 1
        ]

        let n = Int(sr * durationSecs)
        let skipSamples = Int(sr * 0.5)

        // Quiet input: amplitude 0.1
        let tapeQuiet = CppMasterStage.tape(sampleRate: Int(sr))
        tapeQuiet.updateParams(baseParams)
        var leftQ = [Float](repeating: 0, count: n)
        var rightQ = leftQ
        for i in 0..<n {
            leftQ[i] = 0.1 * sin(2 * Float.pi * nominalHz * Float(i) / sr)
        }
        rightQ = leftQ
        tapeQuiet.process(left: &leftQ, right: &rightQ,
                          frameCount: n, sampleRate: Int(sr))

        // Loud input: amplitude 0.8
        let tapeLoud = CppMasterStage.tape(sampleRate: Int(sr))
        tapeLoud.updateParams(baseParams)
        var leftL = [Float](repeating: 0, count: n)
        var rightL = leftL
        for i in 0..<n {
            leftL[i] = 0.8 * sin(2 * Float.pi * nominalHz * Float(i) / sr)
        }
        rightL = leftL
        tapeLoud.process(left: &leftL, right: &rightL,
                         frameCount: n, sampleRate: Int(sr))

        let devQuiet = measurePeakPitchDeviation(
            output: leftQ, skipSamples: skipSamples,
            nominalHz: nominalHz, sampleRate: sr, periodsPerWindow: 10)
        let devLoud = measurePeakPitchDeviation(
            output: leftL, skipSamples: skipSamples,
            nominalHz: nominalHz, sampleRate: sr, periodsPerWindow: 10)

        let ratio = devQuiet > 0 ? devLoud / devQuiet : 0
        #expect(ratio >= 1.2,
                "Loud input should have >= 1.2x flutter deviation of quiet -- quiet=\(devQuiet) loud=\(devLoud) ratio=\(ratio)")
    }

    // MARK: - Stability ordering

    @Test("Flutter deviation at speed 0 exceeds speed 2 (per-IPS stability scaling)")
    func stabilityOrdering() {
        // stabilityScales = [1.0, 0.7, 0.5]: speed 0 has full depth,
        // speed 2 has half. Same flutter depth knob value; expect measurably
        // more deviation at the slower (more unstable) tape speed.

        let sr: Float = 44100
        let nominalHz: Float = 1000
        let durationSecs: Float = 2.0

        func measure(speed: Int) -> Float {
            let params: [String: Double] = [
                "tape_drive": 0.5,
                "tape_sat_a": 2.0,
                "tape_head_bump": 0.0,
                "tape_wow": 0.0,
                "tape_flutter": 0.001,
                "tape_noise": 0.0,
                "tape_mix": 1.0,
                "tape_speed": Double(speed)
            ]
            let tape = CppMasterStage.tape(sampleRate: Int(sr))
            tape.updateParams(params)
            let n = Int(sr * durationSecs)
            var left = [Float](repeating: 0, count: n)
            var right = left
            for i in 0..<n {
                left[i] = 0.1 * sin(2 * Float.pi * nominalHz * Float(i) / sr)
            }
            right = left
            tape.process(left: &left, right: &right,
                         frameCount: n, sampleRate: Int(sr))
            return measurePeakPitchDeviation(
                output: left, skipSamples: Int(sr * 0.5),
                nominalHz: nominalHz, sampleRate: sr, periodsPerWindow: 10)
        }

        let dev0 = measure(speed: 0)
        let dev2 = measure(speed: 2)
        #expect(dev0 > dev2,
                "Speed 0 (stability 1.0) should have more flutter than speed 2 (stability 0.5) -- dev0=\(dev0) dev2=\(dev2)")
    }

    // MARK: - Cross-speed calibration

    @Test("Flutter stays calibrated across all three tape speeds")
    func flutterCalibratedAcrossSpeeds() {
        // Speeds 0/1/2 -> flutter rates 10/12/15 Hz.
        // After the fix, amplitude = depth*sr/(2*pi*rate), so peak pitch
        // deviation = depth regardless of rate. Verify < 0.004 at each speed.

        let sr: Float = 44100
        let nominalHz: Float = 1000
        let durationSecs: Float = 2.0

        for speed in 0...2 {
            let params: [String: Double] = [
                "tape_drive": 0.5,
                "tape_sat_a": 2.0,
                "tape_head_bump": 0.0,
                "tape_wow": 0.0,
                "tape_flutter": 0.001,
                "tape_noise": 0.0,
                "tape_mix": 1.0,
                "tape_speed": Double(speed)
            ]

            let tape = CppMasterStage.tape(sampleRate: Int(sr))
            tape.updateParams(params)

            var left = makeSine(nominalHz: nominalHz, sampleRate: sr, durationSecs: durationSecs)
            var right = left

            tape.process(left: &left, right: &right,
                         frameCount: left.count, sampleRate: Int(sr))

            let skipSamples = Int(sr * 0.5)
            let peakDev = measurePeakPitchDeviation(
                output: left,
                skipSamples: skipSamples,
                nominalHz: nominalHz,
                sampleRate: sr,
                periodsPerWindow: 10
            )

            #expect(peakDev < 0.004,
                    "Speed \(speed): flutter depth 0.001 should produce <0.4% deviation; got \(peakDev)")
        }
    }

    // MARK: - Pink-noise determinism (Task 3 -- lock-free LCG)

    @Test("Tape pink-noise is deterministic: two fresh instances produce bit-identical output")
    func tapeNoiseIsDeterministic() {
        // Pre-fix: Float.random(in:) routes through arc4random_buf, which may
        // lock (violates the render-callback lock-free invariant) and is
        // nondeterministic. Two fresh instances therefore produce DIFFERENT
        // output. RED baseline: outputs differ.
        //
        // Post-fix: the white-noise source is replaced by the inline LCG
        // (pinkRngState &* 1664525 &+ 1013904223) -- a separate LCG state
        // from the scrape-flutter jitter (rngState) to prevent correlation.
        // Both instances start at the same seed -> bit-identical output.

        let sr = 44100
        let n = 4096
        let params: [String: Double] = [
            "tape_drive": 0.5,
            "tape_sat_a": 2.0,
            "tape_head_bump": 0.0,
            "tape_wow": 0.0,
            "tape_flutter": 0.0,
            "tape_noise": 0.02,  // clearly audible noise level
            "tape_mix": 1.0,
            "tape_speed": 1
        ]

        // Instance A
        let tapeA = CppMasterStage.tape(sampleRate: sr)
        tapeA.updateParams(params)
        var leftA = [Float](repeating: 0, count: n)
        var rightA = [Float](repeating: 0, count: n)
        tapeA.process(left: &leftA, right: &rightA, frameCount: n, sampleRate: sr)

        // Instance B -- same fresh state, same params, same zero input
        let tapeB = CppMasterStage.tape(sampleRate: sr)
        tapeB.updateParams(params)
        var leftB = [Float](repeating: 0, count: n)
        var rightB = [Float](repeating: 0, count: n)
        tapeB.process(left: &leftB, right: &rightB, frameCount: n, sampleRate: sr)

        // 1. Bit-identical: every sample must match exactly after the LCG fix.
        var mismatch = false
        for i in 0..<n {
            if leftA[i] != leftB[i] { mismatch = true; break }
        }
        #expect(!mismatch,
                "Two fresh TapeMachine instances with tape_noise>0 must produce bit-identical output (LCG is deterministic)")

        // 2. Noise is actually present: output must not be zero (pink noise injected).
        var sumSq: Float = 0
        for v in leftA { sumSq += v * v }
        let rms = (sumSq / Float(n)).squareRoot()
        #expect(rms > 1e-5,
                "tape_noise>0 must produce non-zero output; got RMS=\(rms)")

        // 3. Silence at tape_noise=0: noise floor is zero when disabled.
        var paramsNoNoise = params
        paramsNoNoise["tape_noise"] = 0.0

        let tapeC = CppMasterStage.tape(sampleRate: sr)
        tapeC.updateParams(paramsNoNoise)
        var leftC = [Float](repeating: 0, count: n)
        var rightC = [Float](repeating: 0, count: n)
        tapeC.process(left: &leftC, right: &rightC, frameCount: n, sampleRate: sr)

        var sumSqC: Float = 0
        for v in leftC { sumSqC += v * v }
        let rmsC = (sumSqC / Float(n)).squareRoot()
        // At tape_noise=0.0, mix=1.0, wow=0, flutter=0, drive=0.5 (minimal
        // saturation) on zero input: output should be essentially silent.
        #expect(rmsC < 1e-4,
                "tape_noise=0 should produce near-zero output on silent input; got RMS=\(rmsC)")
    }
}
