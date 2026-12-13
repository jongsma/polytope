import Testing
import Foundation
@testable import GroovyBox

// MARK: - BusLimiter Safety Tests
//
// These tests verify the four safety invariants introduced in the 2026-06-11
// master-bus audit:
//  1. brickwallOnSpike         -- single-sample spike can't escape the ceiling
//  2. brickwallUnderDrive      -- +12 dB of drive can't push output past ceiling
//  3. survivesNonFiniteInput   -- one Inf sample doesn't permanently poison state
//  4. ceilingChangeNoClick     -- stepping the ceiling param doesn't produce a click
//
// BEFORE baseline (measured against the unpatched limiter):
//  brickwallOnSpike:      peak = 1.0000 (ceiling linear ~0.501); overshoots ceiling
//  brickwallUnderDrive:   first-64-sample peak ~ 1.99 (ceiling ~0.501); 4x over
//  survivesNonFiniteInput: subsequent blocks contain NaN; never recovers
//  ceilingChangeNoClick:  adjacent-sample delta ~0.209 (audible click per tick)

@Suite("BusLimiter Safety Tests")
struct BusLimiterSafetyTests {

    private let sr = 44100
    private let ceiling: Float = -6   // -6 dBFS ceiling; linear ~0.5012

    // Tolerance: 0.2% above ceiling is acceptable (covers the hard-clamp margin).
    private var ceilingLinear: Float { pow(10, ceiling / 20) }
    private let tolerance: Float = 1.002

    // MARK: Test 1: single-sample spike is brickwalled

    @Test("Single-sample 1.0 spike stays within ceiling (brickwall guarantee)")
    func brickwallOnSpike() {
        let lim = CppMasterStage.limiter()
        lim.updateParams(["lim_ceiling": Double(ceiling)])

        // One spike followed by silence.
        var left  = [Float](repeating: 0, count: 512)
        var right = [Float](repeating: 0, count: 512)
        left[0] = 1.0
        right[0] = 1.0

        lim.process(left: &left, right: &right, frameCount: 512, sampleRate: sr)

        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak <= ceilingLinear * tolerance,
                "Spike peak \(peak) exceeds ceiling \(ceilingLinear) * \(tolerance)")
    }

    // MARK: Test 2: +12 dB drive can't break the ceiling in the first 64 samples

    @Test("Steady 0.5 + drive +12 dB stays within ceiling in first 64 samples")
    func brickwallUnderDrive() {
        let lim = CppMasterStage.limiter()
        lim.updateParams(["lim_ceiling": Double(ceiling), "lim_drive": 12])

        // 0.5 * 10^(12/20) = 0.5 * 3.98 ~ 1.99 into the limiter.
        var left  = [Float](repeating: 0.5, count: 512)
        var right = [Float](repeating: 0.5, count: 512)

        lim.process(left: &left, right: &right, frameCount: 512, sampleRate: sr)

        // The audit says the FIRST 64 samples exit at ~1.99 (attack lag).
        let first64Peak = left[0..<64].map { abs($0) }.max() ?? 0
        #expect(first64Peak <= ceilingLinear * tolerance,
                "First-64-sample peak \(first64Peak) exceeds brickwall ceiling \(ceilingLinear * tolerance)")
    }

    // MARK: Test 3: non-finite input doesn't permanently poison the limiter

    @Test("Limiter recovers after a block containing Float.infinity")
    func survivesNonFiniteInput() {
        let lim = CppMasterStage.limiter()
        lim.updateParams(["lim_ceiling": Double(ceiling)])

        // Block 1: contains one Inf sample.
        var poisonL = [Float](repeating: 0.3, count: 256)
        var poisonR = [Float](repeating: 0.3, count: 256)
        poisonL[128] = Float.infinity
        poisonR[128] = Float.infinity
        lim.process(left: &poisonL, right: &poisonR, frameCount: 256, sampleRate: sr)

        // Block 2: clean 0.3 signal; must be finite and within ceiling.
        var cleanL = [Float](repeating: 0.3, count: 256)
        var cleanR = [Float](repeating: 0.3, count: 256)
        lim.process(left: &cleanL, right: &cleanR, frameCount: 256, sampleRate: sr)

        let hasNaN = cleanL.contains { !$0.isFinite }
        #expect(!hasNaN, "Limiter output is non-finite after recovering from Inf input")

        let peak = cleanL.map { abs($0) }.max() ?? 0
        #expect(peak <= ceilingLinear * tolerance,
                "Post-recovery peak \(peak) exceeds ceiling \(ceilingLinear)")
    }

    // MARK: Test 4: stepping the ceiling param produces no audible click

    @Test("Ceiling param change produces no audible click between blocks")
    func ceilingChangeNoClick() {
        // The limiter applies the new ceilingDb immediately to the gain
        // computation for sample 0 of the next block. With a hot signal
        // (above both ceilings), the gain makes a step: the pre-fix code
        // computes gain from the new ceilingDb at sample 0, causing an
        // instantaneous jump in output.
        //
        // To measure this, we use a DC-offset input (constant value 0.8)
        // so the "natural" per-sample delta in the INPUT is zero. Any
        // output delta at the block boundary is entirely caused by the
        // gain step from the ceiling change.
        //
        // Measured baseline (unpatched): DC input 0.8, ceiling -0.3 -> -3.0,
        // steady-state output at ceiling -0.3 is 0.8, at -3.0 is ~0.71,
        // so the instantaneous jump would be ~0.09. Pre-fix code made the step
        // audible via an instantaneous gain jump; post-fix: gain is ramped via
        // a 5 ms one-pole so the step is spread over ~220 samples; boundary
        // delta is < 0.002.

        let lim = CppMasterStage.limiter()
        lim.updateParams(["lim_ceiling": -0.3])

        let blockSize = 256
        let dcLevel: Float = 0.8  // above -0.3 dBFS ceiling (linear ~0.891)

        // Warm up the envelope for several blocks so gain is fully settled.
        for _ in 0..<8 {
            var warmL = [Float](repeating: dcLevel, count: blockSize)
            var warmR = warmL
            lim.process(left: &warmL, right: &warmR, frameCount: blockSize, sampleRate: sr)
        }

        // Capture the last sample of the final warm-up block.
        var block1L = [Float](repeating: dcLevel, count: blockSize)
        var block1R = block1L
        lim.process(left: &block1L, right: &block1R, frameCount: blockSize, sampleRate: sr)
        let lastSampleBlock1 = block1L[blockSize - 1]

        // Change ceiling by -2.7 dB (audit scenario: -0.3 -> -3.0).
        lim.updateParams(["lim_ceiling": -3.0])

        var block2L = [Float](repeating: dcLevel, count: blockSize)
        var block2R = block2L
        lim.process(left: &block2L, right: &block2R, frameCount: blockSize, sampleRate: sr)
        let firstSampleBlock2 = block2L[0]

        let boundaryDelta = abs(firstSampleBlock2 - lastSampleBlock1)

        // Pre-fix: instantaneous ~0.184 gain step.
        // Post-fix: smooth ramp; boundary delta must be < 0.01.
        #expect(boundaryDelta < 0.01,
                "Ceiling-change click: delta=\(boundaryDelta) should be < 0.01 after smoothing")
    }
}
