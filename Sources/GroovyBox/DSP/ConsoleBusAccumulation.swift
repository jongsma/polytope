import Foundation
import Accelerate
import GroovyDSP

class ConsoleBusAccumulation: MasterBusEffect {
    let name = "Console Bus"
    var stageType: Int32 { Int32(GDSP_MASTER_CONSOLE) }
    var bypass = false
    let bypassParamKey: String? = "bus_bypass"
    let defaultBypassed = true

    let defaultParams: [String: Double] = [
        "bus_slew": 0.97, "bus_channels": 32, "bus_drive": 1.06,
        "bus_asym": 0.08, "bus_density": 0.005,
        "bus_air_freq": 14000, "bus_air_gain": 1.5, "bus_mix": 1.0
    ]

    // Typed params
    private var slew: Float = 0.97
    private var channels: Int = 32
    private var drive: Float = 1.06
    private var asym: Float = 0.08
    private var density: Float = 0.005
    private var airFreq: Double = 14000
    private var airGain: Double = 1.5
    private var mix: Float = 1.0

    // Slew state per channel
    private var slewPrevL: Float = 0
    private var slewPrevR: Float = 0

    #if DEBUG
    /// Tests only: skip the slew stage whatever the knob (the render with
    /// the stage absent, which slew 1.0 must equal, `consoleSlewKnee`).
    var slewDisabledForTesting = false
    #endif
    // Density feedback state: 120 Hz one-pole lowpass of the density
    // stage's own previous output (the spec's "lowpassed previous output";
    // the old code fed back the raw sample and was a broadband trim).
    private var densLpL: Float = 0
    private var densLpR: Float = 0
    // DC-blocker state per channel (y = x - x1 + R * y1)
    private var dcX1L: Float = 0
    private var dcY1L: Float = 0
    private var dcX1R: Float = 0
    private var dcY1R: Float = 0
    // Air shelf filters
    private var airL: BiquadFilter
    private var airR: BiquadFilter
    private var cachedAirFreq: Double = -1
    private var cachedAirGain: Double = -1
    private let sampleRate: Float
    private let densLpCoeff: Float
    private let dcBlockR: Float

    // MARK: Calibrated constants

    /// Operating-point scale k in `y = tanh(k*g*x) / (k*g)` where
    /// `g = driveCurve(drive)`. The division normalizes small-signal gain
    /// to unity for ANY drive, so the knob changes character, not volume.
    /// Probe (FS 100 Hz sine, asym 0, all other stages neutral):
    /// THD 1.03% at knob-minimum drive 1.0 -- the old unity-headroom
    /// `tanh(x*drive)` measured 6.7% at the same setting, i.e. no clean
    /// setting existed (cleanAtMinimumDrive, target < 1.5%).
    private static let satScale: Float = 0.28

    /// Drive curve slope: `g(drive) = 1 + driveGamma * (drive - 1)` maps the
    /// stored 1.0-1.3 knob onto an internal 1.0-2.5 span. With a plain
    /// linear drive the normalized-tanh THD only grows ~drive^2 (1.69x over
    /// the knob -- the audit measured 1.7x: a near-dead knob). The curve
    /// restores an audible span: measured THD 1.03% -> 3.94% (3.84x) over
    /// drive 1.0 -> 1.3, with 1.44% at the 1.06 default
    /// (driveRangeHasSpan, target >= 3x).
    private static let driveGamma: Float = 5.0

    /// Asymmetry bias coefficient: `b = asymBias * asym`. The biased form
    /// `tanh(k*g*x + b) - tanh(b)` makes H2 LEVEL-DEPENDENT (H2/H1 ~ b*u/2,
    /// u the tanh argument amplitude), so the colour vanishes on quiet
    /// material -- the old sign-switched gain was crossover-style and
    /// level-independent (3.4% H2 even at amp 0.01). Probe at asym max 0.3,
    /// FS 100 Hz, drive default: H2/H1 = 5.3% (target 5-8%); vs level:
    /// 0.06% at amp 0.01, 3.9% at amp 0.7 -- quiet/loud ratio 0.015 << 0.2
    /// (asymVanishesAtLowLevel).
    private static let asymBias: Float = 1.1

    /// SLEW knob -> internal max delta (FS/sample) at 32 channels:
    /// `maxDelta = slewMap / (1 - knob)`. Exact mapping per the plan:
    /// knob 1.0 -> no clamp (stage skipped, bit-transparent), 0.97 (default)
    /// -> 0.009/0.03 = 0.30 (audit bright-program max delta 0.385: grazes
    /// only hot HF), 0.85 -> 0.009/0.15 = 0.06 (audibly rounds bright
    /// transients). The old clamp mapped to 0.70-1.0 FS/sample and measured
    /// ZERO engagements on bright program material at every knob setting.
    /// Probe (220 Hz + 12 kHz + noise, peak 0.75, max delta 0.50), diff vs
    /// slew 1.0 rel signal: -125 dB at 0.99, -20 dB at 0.97, -8.4 dB at
    /// 0.85 (slewEngagesOnBrightMaterial; audit baseline -232 dB, placebo).
    private static let slewMap: Float = 0.009

    /// Transparent fraction of the slew knee: deltas below
    /// `slewKneeFrac * maxDelta` pass bit-exactly; above, a tanh ramp
    /// blends to the maxDelta asymptote (C1-continuous at the knee, same
    /// shape as TransformerSaturation.fluxSoftCeil). A knee-less
    /// `maxDelta * tanh(delta/maxDelta)` shaped EVERY delta and measured
    /// -11 dB diff at the 0.97 default on a hot-HF probe -- nothing like
    /// "barely engages". With the 0.6 knee the default passes normal
    /// program (deltas below 0.18 FS/sample) bit-exactly.
    private static let slewKneeFrac: Float = 0.6

    /// DENS knob -> feedback coefficient: `c = density * densScale * ch/32`.
    /// Loop: `y = x + c * lp120(y_prev)`. Probe at dens max 0.02, 32 ch:
    /// +1.42 dB at 60 Hz vs -0.01 dB at 1 kHz; default 0.005 -> +0.31 dB,
    /// 64 ch max -> +3.04 dB (densityLiftsLowEnd; the old no-lowpass
    /// feedback measured +0.043 dB broadband -- at BOTH frequencies).
    /// Stability: the loop transfer is c * H_lp(z) * z^-1 with H_lp a
    /// unity-DC-gain one-pole, so max loop gain over frequency is exactly
    /// c (at DC) and the loop is stable iff |c| < 1. Worst case here:
    /// c = 0.02 * 10 * (64/32) = 0.40 << 1 (closed-loop DC gain 1.67,
    /// +4.4 dB -- probed finite under sustained FS bass + FS HF,
    /// consoleBusNoNaN).
    private static let densScale: Float = 10.0

    /// Output guard headroom: `guardCeil * tanh(x / guardCeil)` replaces the
    /// old hard +-0.99 clamp (which engaged on 18% of samples at hot HF +
    /// max AIR, spraying clip edges). With 4.5x headroom the guard is
    /// transparent at master levels (its share of the 1.03% total
    /// cleanAtMinimumDrive THD at the saturator's ~0.97 FS output is well
    /// under the budget) while still rounding overshoot smoothly: the
    /// everything-maxed stability hammer peaks at 1.48, bounded. The bound
    /// is 4.5, not 0.99 -- the BusLimiter directly downstream in
    /// MasterBusChain is the actual ceiling, and the chain's final soft
    /// clip backs it up.
    private static let guardCeil: Float = 4.5

    /// The rate this stage was built for (`MasterBusEffect.creationSampleRate`).
    let creationSampleRate: Int?

    init(sampleRate: Int) {
        creationSampleRate = sampleRate
        let sr = Float(sampleRate)
        self.sampleRate = sr
        airL = BiquadFilter.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
        airR = BiquadFilter.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
        // 120 Hz one-pole for the density feedback path.
        densLpCoeff = 1 - exp(-2 * Float.pi * 120 / sr)
        // ~5 Hz DC blocker: belt-and-braces under the bias-style asymmetry
        // (the static tanh(b) offset is subtracted analytically, but the
        // signal-dependent rectification DC of the even term remains).
        dcBlockR = 1 - 2 * Float.pi * 5 / sr
    }

    /// Clear ALL console-bus signal-path state so re-enabling starts clean.
    ///
    /// Covers, exhaustively, every stateful field:
    ///   - Slew-limiter previous output: slewPrevL/R.
    ///   - Density feedback lowpass: densLpL/R (the loop's only memory --
    ///     a charged value would keep injecting low end on the first samples).
    ///   - DC-blocker state: dcX1L/dcY1L, dcX1R/dcY1R.
    ///   - Air high-shelf biquads: airL/R.
    ///   - Cached AIR coefficient sentinels: forced stale so the next process()
    ///     rebuilds the shelf against current params.
    /// Param fields (slew/drive/asym/...) are settings, untouched.
    func reset() {
        slewPrevL = 0; slewPrevR = 0
        densLpL = 0; densLpR = 0
        dcX1L = 0; dcY1L = 0
        dcX1R = 0; dcY1R = 0
        airL.reset(); airR.reset()
        cachedAirFreq = -1
        cachedAirGain = -1
    }

    func updateParams(_ params: [String: Double]) {
        // Keep-current-on-missing: only update a field when its key is present.
        // Defaults live in the field initializers.  A partial dict (e.g. only
        // valve keys) must not silently reset console-bus parameters.
        if let v = params["bus_slew"]      { slew     = Float(max(0.85, min(1.0, v))) }
        if let v = params["bus_channels"]  { channels = max(8, min(64, Int(v))) }
        if let v = params["bus_drive"]     { drive    = Float(max(1.0, min(1.3, v))) }
        if let v = params["bus_asym"]      { asym     = Float(max(0.0, min(0.3, v))) }
        if let v = params["bus_density"]   { density  = Float(max(0.0, min(0.02, v))) }
        if let v = params["bus_air_freq"]  { airFreq  = max(8000, min(20000, v)) }
        if let v = params["bus_air_gain"]  { airGain  = max(-3, min(6, v)) }
        if let v = params["bus_mix"]       { mix      = Float(max(0.0, min(1.0, v))) }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let slew = self.slew
        let channels = self.channels
        let drive = self.drive
        let asym = self.asym
        let density = self.density
        let airFreq = self.airFreq
        let airGain = self.airGain
        let mix = self.mix

        let sr = self.sampleRate

        // SLEW: knob -> internal max delta, scaled by channel count.
        // More channels = more coupled stages = MORE accumulation =
        // stronger rounding (smaller maxDelta); 32 channels is the
        // reference where the knob mapping holds exactly. Knob 1.0 skips
        // the stage entirely (bit-transparent by contract,
        // slewTransparentAtMax).
        #if DEBUG
        let slewActive = slew < 1.0 && !slewDisabledForTesting
        #else
        let slewActive = slew < 1.0
        #endif
        let maxDelta = slewActive
            ? Self.slewMap / (1 - slew) * (32 / Float(channels))
            : Float.greatestFiniteMagnitude
        // Piecewise-transparent soft knee (the TransformerSaturation
        // fluxSoftCeil shape): deltas below the knee pass bit-exactly, so
        // at the 0.97 default normal program (deltas < ~0.1) is untouched
        // and only genuinely hot HF transients get rounded.
        let slewKnee = Self.slewKneeFrac * maxDelta
        let slewSpan = maxDelta - slewKnee

        // DENS: feedback coefficient, channel-scaled like the slew (more
        // channels share the ground plane -> more low-end coupling).
        let densC = density * Self.densScale * Float(channels) / 32

        // DRIVE/ASYM operating point (hoisted per block).
        let satGain = Self.satScale * (1 + Self.driveGamma * (drive - 1))
        let biasB = Self.asymBias * asym
        let tanhB = tanh(biasB)
        // Normalize small-signal gain to exactly unity: d/dx of
        // tanh(g*x + b) at x = 0 is g * sech^2(b) = g * (1 - tanh^2(b)).
        let satNormInv = 1 / (satGain * (1 - tanhB * tanhB))

        let lpCoeff = densLpCoeff
        let dcCoef = dcBlockR
        let guardCeil = Self.guardCeil
        let invGuardCeil = 1 / guardCeil

        // AIR: swap coefficients without resetting filter state (the
        // TapeMachine head-bump pattern) so a live knob drag does not
        // click: the old full rebuild zeroed x1/x2/y1/y2 and measured a
        // 19x-natural boundary delta per knob tick (airKnobChangeNoClick).
        if airFreq != cachedAirFreq || airGain != cachedAirGain {
            cachedAirFreq = airFreq
            cachedAirGain = airGain
            let newL = BiquadFilter.highShelf(freq: Float(airFreq), gain_dB: Float(airGain),
                                              q: 0.707, sampleRate: sr)
            let newR = BiquadFilter.highShelf(freq: Float(airFreq), gain_dB: Float(airGain),
                                              q: 0.707, sampleRate: sr)
            airL.updateCoefficients(from: newL)
            airR.updateCoefficients(from: newR)
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // 1. Slew limiter with a soft knee: deltas below the knee pass
            // exactly; above it they blend through a tanh ramp asymptoting
            // to maxDelta instead of hitting a hard clamp corner, so heavy
            // engagement rounds transients without the aliasing edges (the
            // audit measured TIM junk where the old hard clamp engaged).
            var sL = dryL
            var sR = dryR
            if slewActive {
                sL = slewPrevL + softKneeDelta(dryL - slewPrevL,
                                               knee: slewKnee, span: slewSpan)
                sR = slewPrevR + softKneeDelta(dryR - slewPrevR,
                                               knee: slewKnee, span: slewSpan)
            }
            slewPrevL = sL
            slewPrevR = sR

            // 2. Low-end density: feedback through the 120 Hz lowpass of
            // the stage's own previous output (densLp holds lp(y) through
            // sample n-1, so the loop is y = x + c * lp(y_prev)).
            let dL = sL + densC * densLpL
            let dR = sR + densC * densLpR
            densLpL += (dL - densLpL) * lpCoeff
            densLpR += (dR - densLpR) * lpCoeff

            // 3. Summing-bus saturation at a normalized operating point.
            // The bias term generates level-dependent 2nd harmonic; the
            // - tanh(b) subtraction removes the static offset and the
            // satNormInv division keeps small-signal gain at unity.
            let satL = (tanh(satGain * dL + biasB) - tanhB) * satNormInv
            let satR = (tanh(satGain * dR + biasB) - tanhB) * satNormInv

            // 4. Air shelf (state preserved across coefficient changes)
            let airOutL = airL.processSample(satL)
            let airOutR = airR.processSample(satR)

            // 5. Soft output guard (see guardCeil comment)
            let gL = guardCeil * tanh(airOutL * invGuardCeil)
            let gR = guardCeil * tanh(airOutR * invGuardCeil)

            // 6. DC blocker (~5 Hz one-pole highpass) on the wet output:
            // drains the signal-dependent rectification DC of the bias
            // asymmetry (audit baseline +0.108 mean at asym max). Placed
            // LAST because the offset waveform re-rectifies in the guard
            // tanh: blocking before the guard left |mean| = 8.3e-4,
            // blocking after measures 1e-6 (asymAddsNoDC).
            let dcL = gL - dcX1L + dcCoef * dcY1L
            let dcR2 = gR - dcX1R + dcCoef * dcY1R
            dcX1L = gL; dcY1L = dcL
            dcX1R = gR; dcY1R = dcR2

            left[i] = dryL * (1 - mix) + dcL * mix
            right[i] = dryR * (1 - mix) + dcR2 * mix
        }
    }

    /// Piecewise-transparent soft knee for the slew delta (the
    /// TransformerSaturation.fluxSoftCeil shape, applied in the DELTA
    /// domain):
    ///
    /// - For |d| <= knee: returns d exactly (bit-transparent -- normal
    ///   program at the 0.97 default is untouched).
    /// - For |d| > knee: returns sign(d) * (knee + span*tanh((|d|-knee)/span)),
    ///   which asymptotes to exactly knee + span = maxDelta.
    ///
    /// C1-continuous at |d| = knee (tanh'(0) = 1), so the limiter has no
    /// hard corner and no TIM aliasing edge when it engages.
    @inline(__always)
    private func softKneeDelta(_ d: Float, knee: Float, span: Float) -> Float {
        let ad = abs(d)
        guard ad > knee else { return d }
        return (d > 0 ? 1 : -1) * (knee + span * tanh((ad - knee) / span))
    }
}
