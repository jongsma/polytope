import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

// MARK: - Euclidean delay Rebuild Tests
//
// Red baselines recorded 2026-06-12 (before Task 3 fixes):
//
//   tapCountMatchesKnob  FAIL  -- Bjorklund always places a hit at slot 0;
//                                  Euclidean delay skipped it (guard: `active && i > 0`).
//                                  TAPS=N delivered N-1 echoes (TAPS=2 -> 1 echo).
//                                  Fix: slot 0 maps to a full-grid tap (steps * samplesPerStep)
//                                  so slot-0 echoes at exactly one full grid length.
//
//   wetLevelNormalized   FAIL  -- wet/dry RMS ratio -5.0 dB before trim constant
//                                  (measured 2026-06-13, post-Task-1 state;
//                                  pre-Task-1 red was +12.8 dB (wet hot, ratio 4.38)).
//                                  Target: within +-3 dB at default knob settings.
//                                  Fix: wetNorm *= kWetTrim (calibrated constant, see
//                                  the C++ Euclidean unit for measured basis).
//
//   timeDragNoClick      FAIL  -- TIME knob step from 60->64 ms produces a boundary
//                                  discontinuity.
//                                  Audit anchor (pre-branch, different harness): 0.716 vs 0.005
//                                  (~143x ratio).
//                                  This harness (512-block): 0.2065 vs 0.00168 (~123x ratio).
//                                  Fix: crossfade old and new tap sets over one block
//                                  using two preallocated offset/gain arrays + a ramp
//                                  (allocation-free; set in updateParams, consumed by
//                                  process).
//
//   syncTimesClampToBuffer FAIL -- at dl_time=3000 ms, steps=16, taps=3:
//                                   rawSpp = 132300, max safe spp = 22050 (clamped).
//                                   Old (pre-fix) engine: unclamped rawSpp used directly;
//                                   tap offsets wrapped in the circular buffer, placing
//                                   echoes at aliased positions instead of the clamped
//                                   grid.  The old monotonic test passed because the
//                                   wrapped offsets happened to land in ascending order
//                                   by accident (no explicit position check).
//                                   Fix: clamp samplesPerStep so steps*spp < capacity;
//                                   assert echoes land at i*clampedSpp and NOT at the
//                                   unclamped-wrapped positions.

@Suite("Euclidean delay Rebuild Tests")
struct EuclideanDelayTests {

    // MARK: - tapCountMatchesKnob
    //
    // Feed an impulse, fb=0; count peaks above a floor in the wet output.
    // With fb=0, each tap contributes exactly one echo.  Slot 0 maps to
    // the full-grid offset (steps * samplesPerStep) so it echoes last.
    // All N taps must be distinct and audible.
    //
    // Red value (pre-fix): N-1 echoes (slot 0 skipped; TAPS=2 -> 1 echo).

    @Test("TAPS=N with fb=0 produces exactly N distinct echoes (slot-0 fix)")
    func tapCountMatchesKnob() {
        let sr = 44100
        let stepMs: Float = 10   // small step so echoes land within a 1 s buffer
        let steps = 16

        // E(2,16): 2 taps distributed across 16 slots -> should give 2 echoes
        // E(4,16): 4 taps -> should give 4 echoes
        // E(6,16): 6 taps -> should give 6 echoes
        let cases: [(taps: Int, steps: Int)] = [(2, 16), (4, 16), (6, 16)]

        for (taps, n) in cases {
            let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: sr)
            engine.updateParams([
                "dl_steps":    Double(n),
                "dl_taps":     Double(taps),
                "dl_time":     Double(stepMs),
                "dl_feedback": 0.0,   // no recirculation: each tap = one echo
                "dl_decay":    1.0,   // equal amplitude taps: no rolloff
                "dl_filter":   20000, // wide-open LP: don't filter anything away
                "dl_mix":      1.0
            ])

            // Buffer long enough to capture the full-grid tap (steps * stepMs)
            let bufSamples = Int(Float(n) * stepMs * Float(sr) / 1000) + sr / 4
            var sig = [Float](repeating: 0, count: bufSamples)
            sig[0] = 1.0  // unit impulse

            let out = driveDelayEngine(engine, signal: sig, sampleRate: sr)

            // Count peaks: a peak is a sample > floor that is a local maximum
            // (greater than both neighbours), at least 5 samples apart.
            let floor: Float = 0.05
            var peakCount = 0
            var lastPeakIdx = -100
            for i in 1..<(out.count - 1) {
                if out[i] > floor && out[i] >= out[i-1] && out[i] >= out[i+1]
                    && (i - lastPeakIdx) > 5 {
                    peakCount += 1
                    lastPeakIdx = i
                }
            }

            // Pre-fix red value: peakCount == taps - 1 (slot 0 skipped).
            #expect(peakCount == taps,
                    "E(\(taps),\(n)): expected \(taps) echoes, got \(peakCount) (red: \(taps-1) pre-fix)")
        }
    }

    // MARK: - wetLevelNormalized
    //
    // Feed 2 s of white noise at defaults; compare wet-only RMS to dry RMS.
    // Wet-only = run with mix=1, dry-only = same signal with the delay bypassed.
    //
    // Target: wet/dry within +-3 dB (ratio 0.707..1.414).
    //
    // Red value (pre-Task-1): +12.8 dB (wet hot, ratio 4.38).
    // Red value (post-Task-1, pre-Task-3): -5.0 dB (measured 2026-06-13 in this harness).

    @Test("Default knobs: wet/dry RMS ratio within +-3 dB")
    func wetLevelNormalized() {
        let sr = 44100
        let durationSamples = sr * 2

        // Build white noise with a fixed seed for reproducibility.
        var rng: UInt32 = 0xDEAD_BEEF
        var noise = [Float](repeating: 0, count: durationSamples)
        for i in 0..<durationSamples {
            rng &*= 1664525; rng &+= 1013904223  // LCG
            noise[i] = (Float(rng >> 8) / Float(1 << 24)) * 2 - 1
        }

        // Dry RMS: direct noise energy.
        let dryRms = sqrt(noise.map { $0 * $0 }.reduce(0 as Float, +) / Float(durationSamples))

        // Wet RMS: run through delay at mix=1, measure output RMS.
        // Skip the first 0.3 s (transient while taps fill up).
        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: sr)
        engine.updateParams([
            "dl_steps":    16,
            "dl_taps":     5,
            "dl_time":     60,
            "dl_feedback": 0.4,
            "dl_decay":    0.75,
            "dl_filter":   6000,
            "dl_mix":      1.0    // full wet so we can measure wet RMS directly
        ])

        let wetOut = driveDelayEngine(engine, signal: noise, sampleRate: sr)
        let skipSamples = Int(Float(sr) * 0.3)
        let measureSamples = durationSamples - skipSamples
        let wetSlice = Array(wetOut[skipSamples...])
        let wetRms = sqrt(wetSlice.map { $0 * $0 }.reduce(0 as Float, +) / Float(measureSamples))

        let ratioDb = 20 * log10(max(wetRms / dryRms, 1e-6))

        // Red value (post-Task-1, pre-Task-3): -5.0 dB (measured 2026-06-13, this harness).
        // Red value (pre-Task-1): +12.8 dB (wet hot, ratio 4.38).
        // Post-fix target: within +-3 dB.
        #expect(ratioDb > -3 && ratioDb < 3,
                "Wet/dry RMS ratio must be within +-3 dB (got \(String(format: "%.1f", ratioDb)) dB; red pre-Task-3: -5.0 dB)")
    }

    // MARK: - timeDragNoClick
    //
    // Measure block-boundary amplitude discontinuity before and after a TIME step.
    // A "click" is a sudden large jump at the exact block boundary where new tap
    // offsets take effect.
    //
    // Protocol:
    //   1. Run steady sine at dl_time=60 for N_WARM blocks; record the mean
    //      boundary delta (|last sample of block N - first sample of block N+1|).
    //   2. Between block N_WARM and N_WARM+1, call updateParams with dl_time=64.
    //   3. Measure the boundary delta at that transition.
    //   4. Assert: transition delta < 5x steady-state mean.
    //
    // Red values (pre-fix):
    //   Audit anchor (pre-branch, different harness): transition=0.716, steady=0.005 (~143x).
    //   This harness at 512-sample blocks: transition=0.2065, steady=0.00168 (~123x).
    //   This harness at 128-sample blocks: see small-block variant below.
    //
    // Crossfade fix: crossfadeTotal tracks the original 512-sample ramp length;
    // the per-sample t = (crossfadeTotal - crossfadeRemain + i) / crossfadeTotal
    // so the ramp is continuous across multiple small OS blocks (no per-block t=0
    // restart).

    @Test("TIME step 60->64 ms: boundary delta < 5x steady-state (crossfade fix)")
    func timeDragNoClick() {
        let sr = 44100
        let blockSize = 512
        let freq: Float = 220
        let amp: Float = 0.5

        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: sr)
        engine.updateParams([
            "dl_steps":    8,
            "dl_taps":     3,
            "dl_time":     60,
            "dl_feedback": 0.3,
            "dl_decay":    0.8,
            "dl_filter":   8000,
            "dl_mix":      0.8
        ])

        // Generate enough sine samples.
        let totalSamples = blockSize * 30
        var sine = renderSine(freq: freq, amp: amp, seconds: Float(totalSamples) / Float(sr), sr: Float(sr))

        // Run N_WARM blocks, recording boundary deltas.
        let nWarm = 20
        var prevLast: Float = 0
        var steadyDeltas: [Float] = []

        var pos = 0
        for blockIdx in 0..<nWarm {
            let end = min(pos + blockSize, totalSamples)
            let n = end - pos
            var blockL = Array(sine[pos..<end])
            var blockR = [Float](repeating: 0, count: n)
            engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sr)
            if blockIdx > 3 {  // skip first few blocks (transient)
                steadyDeltas.append(abs(blockL[0] - prevLast))
            }
            prevLast = blockL[n - 1]
            pos = end
        }

        let steadyMean = steadyDeltas.reduce(0 as Float, +) / Float(steadyDeltas.count)

        // Now step dl_time from 60 to 64 ms and measure the first boundary delta.
        engine.updateParams([
            "dl_steps":    8,
            "dl_taps":     3,
            "dl_time":     64,
            "dl_feedback": 0.3,
            "dl_decay":    0.8,
            "dl_filter":   8000,
            "dl_mix":      0.8
        ])

        let end = min(pos + blockSize, totalSamples)
        let n = end - pos
        var transBlockL = Array(sine[pos..<end])
        var transBlockR = [Float](repeating: 0, count: n)
        engine.process(left: &transBlockL, right: &transBlockR, frameCount: n, sampleRate: sr)
        let transitionDelta = abs(transBlockL[0] - prevLast)

        // Ensure we have a valid steady-state baseline.
        guard steadyMean > 1e-5 else {
            // Steady state is essentially silent -- no click possible.
            return
        }

        // Pre-fix red value (this harness, 512-sample blocks): transition=0.2065,
        // steady=0.00168 (~123x).  Audit anchor (different harness): ~143x.
        // Post-fix: < 5x steady-state.
        #expect(transitionDelta < steadyMean * 5,
                "TIME drag click: transition delta \(transitionDelta) must be < 5x steady \(steadyMean) (red 512-block: ~123x pre-fix)")
    }

    // MARK: - timeDragNoClick_smallBlock
    //
    // Same protocol as timeDragNoClick but with 128-sample OS blocks.
    //
    // Pre-fix behaviour (03f404f engine, crossfade-without-total-fix):
    //   crossfadeRemain was used directly as xfadeSamples each block, so t restarted
    //   from 0 at the start of every block.  With four 128-sample blocks spanning the
    //   512-sample crossfade window, the ramp jumped 0->0.248 four times instead of
    //   sweeping 0->1 once, creating an amplitude step at each of the four block
    //   boundaries inside the crossfade.  Measured red (this harness): worst delta
    //   0.107 vs steady-state mean 0.00201 (~53x ratio).
    //
    // Post-fix: t = (crossfadeTotal - crossfadeRemain + i) / crossfadeTotal keeps
    // the ramp continuous across all four blocks; boundary deltas at all four
    // transitions stay within the 5x steady-state threshold.

    @Test("TIME step 60->64 ms with 128-sample blocks: < 5x steady-state (small-block crossfade fix)")
    func timeDragNoClick_smallBlock() {
        let sr = 44100
        let blockSize = 128   // smaller-than-crossfade block
        let freq: Float = 220
        let amp: Float = 0.5

        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: sr)
        engine.updateParams([
            "dl_steps":    8,
            "dl_taps":     3,
            "dl_time":     60,
            "dl_feedback": 0.3,
            "dl_decay":    0.8,
            "dl_filter":   8000,
            "dl_mix":      0.8
        ])

        // Generate enough sine samples.
        let totalSamples = blockSize * 80
        let sine = renderSine(freq: freq, amp: amp, seconds: Float(totalSamples) / Float(sr), sr: Float(sr))

        // Run N_WARM blocks, recording boundary deltas.
        let nWarm = 60
        var prevLast: Float = 0
        var steadyDeltas: [Float] = []

        var pos = 0
        for blockIdx in 0..<nWarm {
            let end = min(pos + blockSize, totalSamples)
            let n = end - pos
            var blockL = Array(sine[pos..<end])
            var blockR = [Float](repeating: 0, count: n)
            engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sr)
            if blockIdx > 10 {  // skip transient
                steadyDeltas.append(abs(blockL[0] - prevLast))
            }
            prevLast = blockL[n - 1]
            pos = end
        }

        let steadyMean = steadyDeltas.reduce(0 as Float, +) / Float(steadyDeltas.count)

        // Step dl_time from 60 to 64 ms; the 512-sample crossfade spans 4 small blocks.
        engine.updateParams([
            "dl_steps":    8,
            "dl_taps":     3,
            "dl_time":     64,
            "dl_feedback": 0.3,
            "dl_decay":    0.8,
            "dl_filter":   8000,
            "dl_mix":      0.8
        ])

        // Measure the worst boundary delta across the 4 blocks that span the crossfade.
        var maxTransitionDelta: Float = 0
        for _ in 0..<4 {
            let end = min(pos + blockSize, totalSamples)
            let n = end - pos
            var blockL = Array(sine[pos..<end])
            var blockR = [Float](repeating: 0, count: n)
            engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sr)
            let delta = abs(blockL[0] - prevLast)
            if delta > maxTransitionDelta { maxTransitionDelta = delta }
            prevLast = blockL[n - 1]
            pos = end
        }

        guard steadyMean > 1e-5 else { return }

        // The < 5x bound holds for both 512-sample and 128-sample block sizes
        // (the ramp is now block-size-independent via the total/done pair).
        // Pre-fix red (this harness, 03f404f): worst delta 0.107, steady 0.00201 (~53x).
        #expect(maxTransitionDelta < steadyMean * 5,
                "128-block TIME drag: worst delta \(maxTransitionDelta) must be < 5x steady \(steadyMean) (red: ~53x pre-fix)")
    }

    // MARK: - syncTimesClampToBuffer
    //
    // Verify that at a long sync setting the tap offsets are clamped so they land
    // at EXACTLY the compressed grid positions and NOT at the aliased (wrapped)
    // positions that the old unclamped code produced.
    //
    // Setup: steps=16, dl_time=3000 ms, taps=3 (E(3,16), active slots [0, 5, 10]).
    //   rawSpp = 3000 * 44100 / 1000 = 132300 samples per step (unclamped).
    //   bufferCapacity = 44100 * 8 + 1 = 352801.
    //   clampedSpp = (352801 - 1) / 16 = 22050 (so steps * clampedSpp = 352800 < capacity).
    //
    // Expected clamped echo positions (post-fix):
    //   slot  5 -> 5  * 22050 = 110250 (2.5 s)
    //   slot 10 -> 10 * 22050 = 220500 (5.0 s)
    //   slot  0 -> 16 * 22050 = 352800 (8.0 s, full-grid tap)
    //
    // Old unclamped-wrapped positions (pre-fix, slot 0 was also skipped by old code):
    //   slot  5 -> (5 * 132300) % 352801 = 661500 % 352801 = 308699 (7.0 s)
    //   slot 10 -> (10 * 132300) % 352801 = 1323000 % 352801 = 264597 (6.0 s)
    //
    // Pre-fix outcome (verified 2026-06-13): the old monotonic-only test PASSED
    // because the two wrapped positions (308699, 264597 -- descending) happened to
    // arrive as 264597 < 308699 in the buffer (the smaller wrap offset reads a
    // more recent buffer entry and thus appears EARLIER in output time), so the
    // monotonic assertion was satisfied by coincidence.  The new explicit-position
    // test is RED pre-fix: no peak at 110250 or 220500, peaks ARE at 264597/308699.
    //
    // Post-fix outcome: peaks at 110250, 220500, 352800; no peaks at 264597 or 308699.

    @Test("Long sync: clamped echoes at exact grid, no aliased-wrap peaks (3000 ms, E(3,16))")
    func syncTimesClampToBuffer() {
        let sr = 44100
        // Euclidean delay allocates Int(Float(sr)*8.0)+1 = 352801 samples.
        let bufferCapacity = sr * 8 + 1  // 352801

        // clampedSpp = (capacity - 1) / steps = 352800 / 16 = 22050
        let steps = 16
        let clampedSpp = (bufferCapacity - 1) / steps  // 22050

        // E(3,16) active slots: [0, 5, 10]
        // Slot 0 -> full-grid tap (steps * clampedSpp = 352800)
        // Slot 5 -> 5 * clampedSpp = 110250
        // Slot 10 -> 10 * clampedSpp = 220500
        let expectedEchoSamples = [5 * clampedSpp, 10 * clampedSpp, steps * clampedSpp]
        //                         = [110250, 220500, 352800]

        // Unclamped wrapped positions the old code produced (slot 0 was skipped):
        // rawSpp = 3000 * 44100 / 1000 = 132300
        // slot 5: (5 * 132300) % 352801 = 661500 % 352801 = 308699
        // slot 10: (10 * 132300) % 352801 = 1323000 % 352801 = 264597
        let rawSpp = 3000 * sr / 1000  // 132300
        let wrappedWrongSamples = [
            (5  * rawSpp) % bufferCapacity,  // 308699
            (10 * rawSpp) % bufferCapacity   // 264597
        ]

        let engine = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: sr)
        engine.updateParams([
            "dl_steps":    Double(steps),
            "dl_taps":     3,              // E(3,16): slots [0, 5, 10]
            "dl_time":     3000,           // 3 s per step -> 48 s unclamped; must clamp
            "dl_feedback": 0.0,            // no recirculation: clean impulse timing
            "dl_decay":    1.0,            // equal-amplitude taps
            "dl_filter":   20000,          // wide-open LP
            "dl_mix":      1.0
        ])

        // 9 s buffer: captures all clamped echoes including the 8 s full-grid tap.
        let bufSamples = sr * 9
        var sig = [Float](repeating: 0, count: bufSamples)
        sig[0] = 1.0  // unit impulse

        let out = driveDelayEngine(engine, signal: sig, sampleRate: sr)

        // Tolerance: allow +/- 5 samples around each expected position.
        // (The LP filter at 20000 Hz and the one-pole DC blocker shift peak position
        // by at most 1-2 samples; 5 is conservative.)
        let tol = 5

        // Assert: each expected clamped position has a peak.
        for expected in expectedEchoSamples {
            let lo = max(0, expected - tol)
            let hi = min(out.count - 1, expected + tol)
            let windowMax = (lo...hi).map { out[$0] }.max() ?? 0
            #expect(windowMax > 0.02,
                    "Expected clamped echo near sample \(expected) (\(String(format: "%.2f", Double(expected)/44100.0)) s), got max \(windowMax) in window -- pre-fix: no peak here (echo aliased to wrap position)")
        }

        // Assert: the old unclamped-wrapped positions have NO audible peak.
        // Pre-fix: echoes landed here; post-fix: these positions are silent.
        let noEchoFloor: Float = 0.02
        for wrong in wrappedWrongSamples {
            let lo = max(0, wrong - tol)
            let hi = min(out.count - 1, wrong + tol)
            // Guard: skip if this window overlaps an expected clamped position
            // (E(3,16) clamped positions are [110250, 220500, 352800]; wrapped positions
            // are [308699, 264597] -- no overlap at tolerance=5).
            let overlapsExpected = expectedEchoSamples.contains { abs($0 - wrong) <= tol * 2 }
            guard !overlapsExpected else { continue }
            let windowMax = (lo...hi).map { out[$0] }.max() ?? 0
            #expect(windowMax < noEchoFloor,
                    "Aliased wrap position sample \(wrong) (\(String(format: "%.2f", Double(wrong)/44100.0)) s) must be silent (got \(windowMax)) -- pre-fix: echo appeared here due to unclamped rawSpp wrapping")
        }
    }
}
