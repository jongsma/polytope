import Foundation
import Accelerate
import GroovyDSP

class TransformerSaturation: MasterBusEffect {
    let name = "Transformer"
    var stageType: Int32 { Int32(GDSP_MASTER_TRANSFORMER) }
    var bypass = false
    let bypassParamKey: String? = "xform_bypass"
    let defaultBypassed = true

    let defaultParams: [String: Double] = [
        "xform_drive": 1.8, "xform_sat": 0.4, "xform_hp": 30,
        "xform_resonance": 0.05, "xform_harmonic": 0.3,
        "xform_flux_leak": 0.001, "xform_mix": 0.7, "xform_core": 0
    ]

    // Typed params
    private var drive: Float = 1.8
    private var saturation: Float = 0.4
    private var hpFreq: Double = 30
    private var resonance: Float = 0.05
    private var harmonic: Float = 0.3
    private var fluxLeak: Float = 0.001
    private var mix: Float = 0.7
    private var core: Int = 0

    // Flux state per channel
    private var fluxL: Float = 0
    private var fluxR: Float = 0
    private var fluxPrevL: Float = 0
    private var fluxPrevR: Float = 0

    // Slow running mean of the scaled flux squared, used to AC-couple the
    // asymmetric (2nd-harmonic) term. Without it the always-positive
    // asym*s*x^2 push ratchets a standing DC offset into the flux state
    // (~0.41 scaled at harm 1, sat 0.5), biasing the core into compression
    // and costing -9.1 dB of fundamental (measured). Subtracting the mean
    // keeps the 2nd-harmonic AC component and cancels the net push.
    private var fluxMsqL: Float = 0
    private var fluxMsqR: Float = 0

    #if DEBUG
    /// Tests only: the samples (both channels counted) whose scaled flux
    /// entered the soft ceiling above `fluxKnee`, since init (the witness of
    /// `transformerSustainedBass`).
    private(set) var fluxOverKneeForTesting = 0
    #endif
    private let fluxMsqCoeff: Float

    // RESO input envelope followers (10 ms attack / 200 ms release per the
    // MASTER_BUS_EFFECTS.md spec): the follower gates the injection MIX so
    // the bandpass can run every sample without chopping its state.
    private var resoEnvL = EnvelopeFollower()
    private var resoEnvR = EnvelopeFollower()
    private let resoAtkCoeff: Float
    private let resoRelCoeff: Float

    // Filters
    private var hpL: BiquadFilter
    private var hpR: BiquadFilter
    private var resonantL: BiquadFilter
    private var resonantR: BiquadFilter

    private var cachedHP: Double = -1
    private var cachedCore: Int = -1
    private let sampleRate: Float

    // MARK: Calibrated constants

    /// Pre-scale that maps typical flux magnitudes (~0.001-0.01 at audio
    /// levels) into the polynomial's bite zone (bends above ~0.3).
    private static let fluxScale: Float = 150

    /// Soft ceiling on the scaled flux entering fluxSaturate -- the physical
    /// core cannot exceed its saturation flux density Bsat. Stability math
    /// (Task 4, 2026-06-11 plan): with the asymmetric term, drift per
    /// sample is s*x^2*(a - x + s*x^3/3). For x > 0 the contracting band
    /// closes when a >= 2/(3*sqrt(s)) (worst 2/3 at s = 1), and even for
    /// a_max = 0.56 the map escapes beyond x ~ 1.31. Limiting to 1.2 keeps
    /// the state strictly inside the basin: max f(x) over [-1.2, 1.2] at
    /// s = 1, a = 0.56 is f(1.2) = 1.107 < 1.2, so the state re-enters
    /// every sample and can never latch or run away. Probe: 2 s of 40 Hz
    /// at amp 0.95, drive 4, sat 1, harm 1, hp 10 (Vintage) stays finite
    /// with tail RMS ~-4 dB (sustainedBassStableAtExtremes).
    ///
    /// Implementation: piecewise-transparent soft knee. Identity for
    /// |x| <= fluxKnee (0.8) -- the old hard clamp was inactive here so
    /// calibrated H2/THD tests are unaffected. Above the knee, a tanh ramp
    /// blends smoothly to the 1.2 ceiling: f(x) = knee + span*tanh((x-knee)/span)
    /// where span = fluxClamp - fluxKnee. This form is C1-continuous at the
    /// knee (derivative = 1 on both sides), asymptotes to exactly fluxClamp,
    /// and -- crucially -- the differentiator sees no corners: at sat = 0
    /// drive 4 / 40 Hz the old hard clamp clamped 46% of samples, turning
    /// the corner into output discontinuities (maxDelta 0.847, -43 dB
    /// off-harmonic junk at 5-10 kHz). The soft knee reduces both to
    /// within 3x of the smooth-operation baseline.
    private static let fluxClamp: Float = 1.2
    private static let fluxKnee: Float = 0.8

    /// Global scale on coreAsym * harmKnob. The iterated flux map
    /// compounds the even term (~15x over a single static pass), so a
    /// small coefficient buys a lot of 2nd harmonic: measured at 200 Hz,
    /// amp 0.5, drive 1.8, sat 0.5 (Neve) -- H2/H1 = -111 dB at harm 0,
    /// 6.9% at harm 0.5, 13.5% at harm 1 (harmGeneratesSecondHarmonic;
    /// scale 0.4 gave an overcooked 31%). Stability: a_max = 0.15 * 1.4
    /// (Vintage) = 0.21, far below the 2/3 basin bound above.
    private static let asymScale: Float = 0.15

    /// Headroom normalization before the guardKnee * tanh(x / guardKnee) guard.
    /// The wet path is divided by drive * headroomNorm so the guard sees
    /// ~0.45 at a 0.9-amp input and contributes < 0.3% THD (the old
    /// unity-headroom tanh added 5.6% with every knob at zero); the same
    /// factor is multiplied back after the guard, so drive changes
    /// character, not volume (measured span 0.5 -> 4.0: 17.6 dB before,
    /// < 1 dB after).
    private static let headroomNorm: Float = 2.0

    /// Soft headroom ceiling for the normalized wet signal: `guardKnee * tanh(x / guardKnee)`.
    /// With the wetNorm pre-scale, a 0.9-amp input arrives at ~0.45, well inside
    /// the guard's transparent range. Mirrors ValveAmplifier.headroomK in intent
    /// and form. Value 2.5 chosen so `tanh(0.45/2.5) ~= 0.174`, < 0.3% THD at
    /// that operating point.
    private static let guardKnee: Float = 2.5

    /// Flat output trim after the headroom guard, probe-set so enable vs
    /// bypass at defaults is within +-1 dB at 100 / 400 / 1000 Hz
    /// (levelNeutralAtDefaults; the wet chain is ~unity already, so the
    /// trim only recenters residual HP / saturation losses).
    private static let outputTrim: Float = 1.0

    /// Single resonant-bandpass bandwidth (the old code built 3000 in init
    /// but 6000 on every rebuild -- one constant, one place).
    private static let resoBandwidth: Float = 6000

    /// The rate this stage was built for (`MasterBusEffect.creationSampleRate`).
    let creationSampleRate: Int?

    init(sampleRate: Int) {
        creationSampleRate = sampleRate
        let sr = Float(sampleRate)
        self.sampleRate = sr
        hpL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        hpR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        let preset = Self.corePresets[0]
        resonantL = BiquadFilter.bandpass(center: preset.resFreq,
                                          bandwidth: Self.resoBandwidth, sampleRate: sr)
        resonantR = BiquadFilter.bandpass(center: preset.resFreq,
                                          bandwidth: Self.resoBandwidth, sampleRate: sr)
        resoAtkCoeff = envCoeff(timeMs: 10, sampleRate: sr)
        resoRelCoeff = envCoeff(timeMs: 200, sampleRate: sr)
        // 50 ms (~3 Hz) -- tracks only the DC of x^2; the 2nd-harmonic
        // component at 2*f is far above this corner for any audible f.
        fluxMsqCoeff = envCoeff(timeMs: 50, sampleRate: sr)
    }

    /// Clear ALL transformer signal-path state so re-enabling does not bleed
    /// the prior loud passage through the iterated flux model and its filters.
    ///
    /// Covers, exhaustively, every stateful field:
    ///   - Flux integrator: fluxL/R.
    ///   - Flux differentiator history: fluxPrevL/R.
    ///   - Asymmetric-term AC-coupling running mean: fluxMsqL/R.
    ///   - RESO input envelope followers: resoEnvL/R.
    ///   - Input highpass biquads: hpL/R.
    ///   - Self-resonance bandpass biquads: resonantL/R.
    ///   - Cached coefficient sentinels (cachedHP/cachedCore): forced stale so
    ///     the next process() rebuilds the HP/bandpass against current params.
    /// Param fields (drive/sat/hp/...) are settings, untouched.  This stage has
    /// no oversampler (the valve has the oversampler; the transformer is the
    /// iterated feedback flux model).
    func reset() {
        fluxL = 0; fluxR = 0
        fluxPrevL = 0; fluxPrevR = 0
        fluxMsqL = 0; fluxMsqR = 0
        resoEnvL.reset(); resoEnvR.reset()
        hpL.reset(); hpR.reset()
        resonantL.reset(); resonantR.reset()
        cachedHP = -1
        cachedCore = -1
    }

    func updateParams(_ params: [String: Double]) {
        // Keep-current-on-missing: only update a field when its key is present.
        // Defaults live in the field initializers.  A partial dict (e.g. only
        // tape keys) must not silently reset transformer parameters.
        if let v = params["xform_drive"]      { drive      = Float(max(0.5, min(4.0, v))) }
        if let v = params["xform_sat"]        { saturation = Float(max(0.0, min(1.0, v))) }
        if let v = params["xform_hp"]         { hpFreq     = max(10, min(120, v)) }
        if let v = params["xform_resonance"]  { resonance  = Float(max(0.0, min(0.3, v))) }
        if let v = params["xform_harmonic"]   { harmonic   = Float(max(0.0, min(1.0, v))) }
        if let v = params["xform_flux_leak"]  { fluxLeak   = Float(max(0.0, min(0.05, v))) }
        if let v = params["xform_mix"]        { mix        = Float(max(0.0, min(1.0, v))) }
        if let v = params["xform_core"]       { core       = max(0, min(Self.corePresets.count - 1, Int(v))) }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let drive = self.drive
        let hpFreq = self.hpFreq
        let resonance = self.resonance
        let fluxLeak = self.fluxLeak
        let mix = self.mix
        let core = max(0, min(Self.corePresets.count - 1, self.core))
        let preset = Self.corePresets[core]

        let sr = self.sampleRate

        let effectiveSat = max(0, min(1, saturation * preset.satMul))
        // True 2nd-harmonic control: an even term in the FLUX domain,
        // scaled per core. The differentiator blocks the term's DC
        // (d/dt of the x^2 offset's mean is zero; probe: |mean(out)| <
        // 1e-3 at harm 1 in harmGeneratesSecondHarmonic).
        let asym = Self.asymScale * preset.coreAsym * harmonic

        // HP knob is absolute Hz (10-120) on EVERY core; cores
        // differentiate via satMul / resFreq / coreAsym instead.
        if hpFreq != cachedHP {
            cachedHP = hpFreq
            let newL = BiquadFilter.highpass(cutoff: Float(hpFreq), sampleRate: sr)
            let newR = BiquadFilter.highpass(cutoff: Float(hpFreq), sampleRate: sr)
            hpL.updateCoefficients(from: newL)
            hpR.updateCoefficients(from: newR)
        }

        // Rebuild the resonant biquads when the preset changes.
        // updateCoefficients preserves filter state so switches do not click.
        if core != cachedCore {
            cachedCore = core
            let rL = BiquadFilter.bandpass(center: preset.resFreq,
                                           bandwidth: Self.resoBandwidth, sampleRate: sr)
            let rR = BiquadFilter.bandpass(center: preset.resFreq,
                                           bandwidth: Self.resoBandwidth, sampleRate: sr)
            resonantL.updateCoefficients(from: rL)
            resonantR.updateCoefficients(from: rR)
        }

        let dt: Float = 1.0 / sr
        let fluxScale = Self.fluxScale
        let fluxKnee = Self.fluxKnee
        let fluxSpan = Self.fluxClamp - fluxKnee   // 0.4 -- blend span above knee
        // Drive makeup: the flux path is linear in drive at small signal,
        // so dividing the wet path by drive flattens the old 17.6 dB
        // volume span to < 1 dB; the extra headroomNorm gives the
        // guardKnee * tanh(x / guardKnee) guard its calibrated headroom
        // and is restored after it.
        let wetNorm = 1 / (drive * Self.headroomNorm)
        let wetTrim = Self.headroomNorm * Self.outputTrim
        let resoGain = resonance * 3.0
        let atk = resoAtkCoeff
        let rel = resoRelCoeff

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP + drive
            let hp1L = hpL.processSample(dryL * drive)
            let hp1R = hpR.processSample(dryR * drive)

            // Flux integration
            fluxL += hp1L * dt
            fluxR += hp1R * dt

            // Pre-scale into the polynomial's bite zone, then apply a
            // piecewise-transparent soft ceiling (see fluxClamp/fluxKnee
            // comments): identity for |x| <= 0.8, smooth tanh blend above
            // that asymptotes to exactly 1.2. Transparent zone keeps the
            // calibrated H2/THD numbers intact; the smooth upper region
            // eliminates the output discontinuities the old hard clamp
            // caused at sat = 0, drive 4 / 40 Hz (maxDelta 0.847 -> < 0.01).
            let rawL = fluxL * fluxScale
            let rawR = fluxR * fluxScale
            let xsL = fluxSoftCeil(rawL, knee: fluxKnee, span: fluxSpan)
            let xsR = fluxSoftCeil(rawR, knee: fluxKnee, span: fluxSpan)

            // Core asymmetry: even term in the flux domain, AC-coupled
            // (x^2 minus its slow mean) so it adds 2nd harmonic without
            // ratcheting a DC operating-point shift into the core.
            let x2L = xsL * xsL
            let x2R = xsR * xsR
            fluxMsqL += (x2L - fluxMsqL) * fluxMsqCoeff
            fluxMsqR += (x2R - fluxMsqR) * fluxMsqCoeff
            let evenL = asym * effectiveSat * (x2L - fluxMsqL)
            let evenR = asym * effectiveSat * (x2R - fluxMsqR)

            fluxL = (fluxSaturate(xsL, sat: effectiveSat) + evenL) / fluxScale
            fluxR = (fluxSaturate(xsR, sat: effectiveSat) + evenR) / fluxScale

            // Differentiate back to voltage (multiply by sr cancels dt)
            var outL = (fluxL - fluxPrevL) * sr
            var outR = (fluxR - fluxPrevR) * sr
            fluxPrevL = fluxL
            fluxPrevR = fluxR

            // Flux bleed (prevents DC buildup)
            fluxL *= (1 - fluxLeak)
            fluxR *= (1 - fluxLeak)

            // Self-resonance sheen: the bandpass runs EVERY sample (no
            // state chopping); a 10/200 ms input envelope gates the
            // injection mix through a smooth 0.2-0.4 ramp, so the sheen
            // fades in on loud program instead of switching per sample.
            // Old per-sample |out| > 0.3 gate sprayed AM sidebands at
            // -47.6 dB rel fundamental; this measures below -90 dB.
            let envL = resoEnvL.process(dryL, attackCoeff: atk, releaseCoeff: rel)
            let envR = resoEnvR.process(dryR, attackCoeff: atk, releaseCoeff: rel)
            let gateL = min(1, max(0, (envL - 0.2) * 5))
            let gateR = min(1, max(0, (envR - 0.2) * 5))
            outL += resonantL.processSample(outL) * resoGain * gateL
            outR += resonantR.processSample(outR) * resoGain * gateR

            // Normalize (drive makeup + headroom), guard, restore level.
            // guardKnee * tanh(x / guardKnee) is transparent at master levels:
            // < 0.3% THD at a 0.9-amp input (the old unity tanh added 5.6%).
            outL *= wetNorm
            outR *= wetNorm
            outL = Self.guardKnee * tanhf(outL / Self.guardKnee)
            outR = Self.guardKnee * tanhf(outR / Self.guardKnee)
            outL *= wetTrim
            outR *= wetTrim

            left[i] = dryL * (1 - mix) + outL * mix
            right[i] = dryR * (1 - mix) + outR * mix
        }
    }

    /// Symmetric core B-H curve in the (scaled) flux domain:
    /// `x - sat*x^3 + sat^2*x^5/3` -- purely odd, so it can only make odd
    /// harmonics. The 2nd harmonic comes from the separate AC-coupled
    /// `asym * sat * (x^2 - mean)` term added in the process loop (core
    /// asymmetry: remanence offset / single-ended magnetization). The
    /// differentiator inherently blocks that term's DC: probed |mean(out)|
    /// < 1e-3 at harm 1 (harmGeneratesSecondHarmonic).
    private func fluxSaturate(_ x: Float, sat: Float) -> Float {
        let x2 = x * x
        return x * (1 - sat * x2 * (1 - sat * x2 * 0.333))
    }

    /// Piecewise-transparent soft ceiling for the scaled flux state.
    ///
    /// - For |x| <= knee: returns x exactly (identity -- no coloration of
    ///   normal program material, calibrated H2/THD numbers unchanged).
    /// - For |x| > knee: returns sign(x) * (knee + span*tanh((|x|-knee)/span))
    ///   which asymptotes to exactly knee + span = fluxClamp = 1.2.
    ///
    /// The form is C1-continuous at |x| = knee (derivative = 1 on both
    /// sides: tanh'(0) = sech^2(0) = 1). The smooth transition means the
    /// differentiator (which follows in the process loop) sees no corners,
    /// eliminating the output discontinuities the old hard clamp caused
    /// when sat = 0 and the polynomial exerted no restoring force.
    @inline(__always)
    private func fluxSoftCeil(_ x: Float, knee: Float, span: Float) -> Float {
        let ax = abs(x)
        guard ax > knee else { return x }
        #if DEBUG
        // Counted in the over-knee branch itself, so the witness is the
        // branch the soft ceiling takes (Task 11 review).
        fluxOverKneeForTesting += 1
        #endif
        return (x > 0 ? 1 : -1) * (knee + span * tanh((ax - knee) / span))
    }

    /// Core preset table: (saturationMul, resonantFreq, coreAsym).
    /// Index: 0=Neve, 1=API, 2=Vintage, 3=Custom.
    /// The HP knob is absolute Hz everywhere, so cores differentiate via
    /// saturation depth, self-resonance colour, and 2nd-harmonic asymmetry.
    /// Custom is neutral: knob values used absolutely (satMul 1.0) with a
    /// lighter asymmetry than Neve and a slightly higher resonance.
    private static let corePresets: [(satMul: Float, resFreq: Float, coreAsym: Float)] = [
        (1.0,  9000, 1.0),   // 0: Neve -- warm, generous 2nd
        (0.7, 12000, 0.5),   // 1: API -- punchy, cleaner, airier sheen
        (1.4,  7000, 1.4),   // 2: Vintage -- most colour, rounder top
        (1.0, 10000, 0.8),   // 3: Custom -- neutral, knobs act absolutely
    ]
}
