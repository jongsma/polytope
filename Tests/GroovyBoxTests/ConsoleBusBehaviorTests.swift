import Testing
import Foundation
@testable import GroovyBox

// MARK: - Console Bus Behavior Tests
//
// Contract tests for the Task 5 console bus rebuild (2026-06-11 master-bus
// audit, docs/plans/2026-06-11-master-bus-fixes-plan.md). The shipped
// ConsoleBusAccumulation had: an unconditional unity-headroom tanh (6.7% THD
// at the drive knob MINIMUM -- no clean setting), sign-switched asymmetry
// (half-rectified DC, +0.108 at max, no blocker; level-INDEPENDENT H2),
// a slew limiter whose clamp (0.70-1.0 FS/sample) never engaged on program
// material at any knob setting, a density "lowpass feedback" that omitted
// the lowpass (+0.043 dB broadband at every frequency), AIR coefficient
// changes that rebuilt the biquads and zeroed state (44x natural boundary
// delta per knob tick), and a hard +-0.99 output clamp.
//
// BEFORE baseline (measured against the unpatched ConsoleBusAccumulation):
//  cleanAtMinimumDrive:        THD 6.7% at drive 1.0 (target < 1.5%)
//  driveRangeHasSpan:          THD 1.3/1.0 ratio ~1.7x (target >= 3x)
//  asymAddsNoDC:               |mean| ~0.108 at asym 0.3 FS (target < 1e-3)
//  asymVanishesAtLowLevel:     H2/H1 level-independent ~3.4% (target ratio < 0.2)
//  slewEngagesOnBrightMaterial: diff RMS -inf dB (zero engagements; target > -40 dB)
//  slewTransparentAtMax:       green before (slew 1.0 was already a no-op clamp)
//  densityLiftsLowEnd:         60 Hz vs 1 kHz delta 0.0004 dB (target > 0.5 dB)
//  airKnobChangeNoClick:       boundary delta 44x natural (target < 5x)
//  levelNeutralAtDefaults:     +0.28 dB (hard gate, green before AND after)

@Suite("Console Bus Behavior Tests")
struct ConsoleBusBehaviorTests {

    private let sr = 44100

    /// Params that make every stage except the one under test as neutral as
    /// the knob ranges allow: slew 1.0 (no clamp), drive 1.0 (knob minimum),
    /// asym 0, density 0, air gain 0 dB, full wet.
    private let neutral: [String: Double] = [
        "bus_slew": 1.0, "bus_channels": 32, "bus_drive": 1.0,
        "bus_asym": 0.0, "bus_density": 0.0,
        "bus_air_freq": 14000, "bus_air_gain": 0.0, "bus_mix": 1.0
    ]

    /// Render a mono signal through a fresh console bus with `overrides`
    /// applied on top of the neutral params. Returns the left channel.
    private func renderBus(_ input: [Float],
                           overrides: [String: Double]) -> [Float] {
        let bus = ConsoleBusAccumulation(sampleRate: sr)
        var params = neutral
        for (k, v) in overrides { params[k] = v }
        bus.updateParams(params)
        var l = input
        var r = input
        bus.process(left: &l, right: &r, frameCount: l.count, sampleRate: sr)
        return l
    }

    /// Harmonic amplitudes H1...H5 of the LAST `windowSamples` of `signal`.
    /// windowSamples = 22050 puts 100 Hz exactly on bin 50, 60 Hz on bin 30,
    /// 1 kHz on bin 500 -- no spectral leakage for any probe used here.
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

    /// Bright program-like material: a 220 Hz body, hot 12 kHz content, and
    /// deterministic noise. Peak amplitude ~0.75 (0.45 + 0.20 + 0.10 components).
    /// The 0.385 max-delta figure quoted in comments comes from the audit probe
    /// (a different signal); this function's actual max delta at 12 kHz is lower.
    private func brightMaterial(seconds: Float) -> [Float] {
        let n = Int(Float(sr) * seconds)
        var rng = SplitMix64(seed: 0xC0501EB5)
        var buf = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            let noise = Float.random(in: -1...1, using: &rng)
            buf[i] = 0.45 * sin(2 * .pi * 220 * t)
                   + 0.20 * sin(2 * .pi * 12000 * t)
                   + 0.10 * noise
        }
        return buf
    }

    // MARK: 1. Clean at minimum drive

    @Test("FS 100 Hz at drive 1.0, asym 0 stays below 1.5% THD")
    func cleanAtMinimumDrive() {
        let input = renderSine(freq: 100, amp: 1.0, seconds: 1.0, sr: Float(sr))
        let out = renderBus(input, overrides: [:])  // neutral = drive 1.0, asym 0
        let t = thd(harmonics(out, fundamental: 100))
        #expect(t < 0.015,
                "THD at knob-minimum drive = \(t) (audit baseline 0.067 -- no clean setting existed)")
    }

    // MARK: 2. Drive knob has real span

    @Test("THD at drive 1.3 is at least 3x THD at drive 1.0")
    func driveRangeHasSpan() {
        func thdAt(drive: Double) -> Float {
            let input = renderSine(freq: 100, amp: 1.0, seconds: 1.0, sr: Float(sr))
            let out = renderBus(input, overrides: ["bus_drive": drive])
            return thd(harmonics(out, fundamental: 100))
        }
        let lo = thdAt(drive: 1.0)
        let hi = thdAt(drive: 1.3)
        #expect(hi >= 3 * lo,
                "THD span drive 1.0 -> 1.3: \(lo) -> \(hi) (\(hi / max(lo, 1e-9))x; audit baseline 6.7% -> 11.7%, ~1.7x)")
    }

    // MARK: 3. Asymmetry adds no DC

    @Test("asym 0.3 on an FS sine leaves |mean(output)| below 1e-3")
    func asymAddsNoDC() {
        let input = renderSine(freq: 100, amp: 1.0, seconds: 1.0, sr: Float(sr))
        let out = renderBus(input, overrides: ["bus_asym": 0.3, "bus_drive": 1.06])
        // Measure the settled tail: the DC blocker needs a few time
        // constants (~32 ms at 5 Hz) to drain the initial offset.
        let steady = Array(out.suffix(22050))
        let mean = steady.reduce(Float(0), +) / Float(steady.count)
        #expect(abs(mean) < 1e-3,
                "ASYM must not leave DC on the bus: |mean| = \(abs(mean)) (audit baseline 0.108 at max)")
    }

    // MARK: 4. Asymmetry H2 is level-dependent (vanishes quietly)

    @Test("H2/H1 at amp 0.01 is below 0.2x H2/H1 at amp 0.7")
    func asymVanishesAtLowLevel() {
        func h2OverH1(amp: Float) -> Float {
            let input = renderSine(freq: 100, amp: amp, seconds: 1.0, sr: Float(sr))
            let out = renderBus(input, overrides: ["bus_asym": 0.3, "bus_drive": 1.06])
            let h = harmonics(out, fundamental: 100)
            return h[1] / max(h[0], 1e-12)
        }
        let quiet = h2OverH1(amp: 0.01)
        let loud = h2OverH1(amp: 0.7)
        #expect(quiet < 0.2 * loud,
                "H2/H1 quiet \(quiet) vs loud \(loud): bias-style asym must vanish at low level (audit: level-independent 3.4% crossover distortion)")
    }

    // MARK: 5a. Slew engages on bright program material

    @Test("slew 0.85 differs from slew 1.0 by more than -40 dB on bright material")
    func slewEngagesOnBrightMaterial() {
        let input = brightMaterial(seconds: 1.0)
        let open = renderBus(input, overrides: ["bus_slew": 1.0])
        let slewed = renderBus(input, overrides: ["bus_slew": 0.85])
        var diffSq: Float = 0
        for i in 0..<input.count {
            let d = open[i] - slewed[i]
            diffSq += d * d
        }
        let diffRms = (diffSq / Float(input.count)).squareRoot()
        let diffDb = 20 * log10(max(diffRms, 1e-12)) - rmsDb(input)
        #expect(diffDb > -40,
                "Slew 0.85 vs 1.0 diff = \(diffDb) dB rel signal (audit: ZERO engagements at every knob setting -- placebo)")
    }

    // MARK: 5b. Slew is bit-transparent at knob max

    @Test("slew 1.0 is bit-transparent: channel count cannot affect the output")
    func slewTransparentAtMax() {
        // CH only feeds the slew and density stages. With density 0, two
        // renders that differ only in channel count are bit-identical iff
        // the slew stage is a true no-op at knob 1.0 (any residual soft-knee
        // shaping would scale with channels and show up in the low bits).
        let input = brightMaterial(seconds: 0.5)
        let ch32 = renderBus(input, overrides: ["bus_slew": 1.0, "bus_channels": 32])
        let ch64 = renderBus(input, overrides: ["bus_slew": 1.0, "bus_channels": 64])
        var maxDiff: Float = 0
        for i in 0..<input.count {
            maxDiff = max(maxDiff, abs(ch32[i] - ch64[i]))
        }
        #expect(maxDiff == 0,
                "Slew at 1.0 must be exactly transparent (maxDiff \(maxDiff))")
    }

    // MARK: 6. Density lifts the low end, not broadband

    @Test("density max boosts 60 Hz at least 0.5 dB more than 1 kHz")
    func densityLiftsLowEnd() {
        func gainDb(freq: Float) -> Float {
            let input = renderSine(freq: freq, amp: 0.25, seconds: 1.0, sr: Float(sr))
            let out = renderBus(input, overrides: ["bus_density": 0.02])
            return rmsDb(Array(out.suffix(22050))) - rmsDb(Array(input.suffix(22050)))
        }
        let low = gainDb(freq: 60)
        let mid = gainDb(freq: 1000)
        #expect(low - mid > 0.5,
                "DENS max: 60 Hz \(low) dB vs 1 kHz \(mid) dB, delta \(low - mid) dB (audit baseline 0.0004 dB -- broadband trim, lowpass omitted)")
    }

    // MARK: 7. AIR knob changes do not click

    @Test("air gain step 1.5 -> 6.0 between blocks: boundary delta < 5x natural")
    func airKnobChangeNoClick() {
        let bus = ConsoleBusAccumulation(sampleRate: sr)
        var params = neutral
        params["bus_air_gain"] = 1.5
        bus.updateParams(params)

        // 22160 samples: NOT a whole number of 100 Hz cycles -- the block
        // boundary lands near a carrier PEAK (phase ~0.25), where a
        // state-zeroing filter rebuild produces its biggest click. (At a
        // whole-cycle boundary the carrier crosses zero and the old bug
        // hides.)
        let n1 = 22160
        var l1 = [Float](repeating: 0, count: n1)
        for i in 0..<n1 {
            l1[i] = 0.5 * sin(2 * .pi * 100 * Float(i) / Float(sr))
        }
        var r1 = l1
        bus.process(left: &l1, right: &r1, frameCount: n1, sampleRate: sr)

        params["bus_air_gain"] = 6.0
        bus.updateParams(params)
        // Continue the carrier phase-continuously into the second block.
        var l2 = [Float](repeating: 0, count: 4410)
        for i in 0..<l2.count {
            l2[i] = 0.5 * sin(2 * .pi * 100 * Float(n1 + i) / Float(sr))
        }
        var r2 = l2
        bus.process(left: &l2, right: &r2, frameCount: l2.count, sampleRate: sr)

        // Natural per-sample delta of the settled carrier: max over the
        // last full cycle-plus (500 samples > one 441-sample period).
        // n1 - 500 = 21660, which is always > 0, so no `where i > 0` guard needed.
        var natural: Float = 0
        for i in (n1 - 500)..<n1 {
            natural = max(natural, abs(l1[i] - l1[i - 1]))
        }
        let boundary = abs(l2[0] - l1[n1 - 1])
        #expect(boundary < 5 * natural,
                "AIR gain step boundary delta \(boundary) vs natural \(natural) (\(boundary / max(natural, 1e-9))x; audit baseline 44x -- filter state zeroed per knob tick)")
    }

    // MARK: 8. Level-neutral at defaults (hard gate)

    @Test("Enable vs bypass within +-0.75 dB on program-like material at defaults")
    func levelNeutralAtDefaults() {
        // Program-like material: same recipe as tapeLevelNeutral.
        let n = sr
        var input = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            input[i] = 0.3 * sin(2 * .pi * 220 * t)
                     + 0.2 * sin(2 * .pi * 880 * t)
                     + 0.15 * sin(2 * .pi * 3000 * t)
        }
        let bus = ConsoleBusAccumulation(sampleRate: sr)
        bus.updateParams(bus.defaultParams)
        var l = input
        var r = input
        bus.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
        let db = rmsDb(l) - rmsDb(input)
        #expect(abs(db) <= 0.75,
                "Console bus at defaults must be level-neutral: \(db) dB (audit baseline +0.28 dB)")
    }
}
