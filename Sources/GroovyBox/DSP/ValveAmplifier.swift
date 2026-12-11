import Foundation
import Accelerate
import GroovyDSP

class ValveAmplifier: MasterBusEffect {
    let name = "Valve"
    var stageType: Int32 { Int32(GDSP_MASTER_VALVE) }
    var bypass = false
    let bypassParamKey: String? = "valve_bypass"
    let defaultBypassed = true

    let defaultParams: [String: Double] = [
        "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 0.3,
        "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0.0,
        "valve_out_gain": 0.7, "valve_mix": 0.6, "valve_tube": 0
    ]

    // Typed params
    private var drive: Float = 2.0
    private var bias: Float = 0.5
    private var sagAmt: Float = 0.3
    private var sagAtkMs: Float = 10
    private var sagRelMs: Float = 250
    private var even: Float = 0.0
    private var outGain: Float = 0.7
    private var mix: Float = 0.6
    private var tubeIdx: Int = 0

    // Sag envelope state per channel
    private var envL: Float = 0
    private var envR: Float = 0
    private var sagL: Float = 0
    private var sagR: Float = 0

    // Input/output highpass
    private var inHPL: BiquadFilter
    private var inHPR: BiquadFilter
    private var outHPL: BiquadFilter
    private var outHPR: BiquadFilter

    // 4x oversamplers for the MEMORYLESS span: triode curve + wet makeup +
    // headroom tanh. The valve curve is purely feedforward (no feedback loop,
    // unlike the transformer flux model), so the oversampler's group delay sits
    // harmlessly between the input HP and the sag/even/output-HP stages, which
    // stay at base rate. Only HF alias folding drops; the in-band profile is
    // unchanged (the curve value at every operating point is identical, the
    // up/down round trip is linear-phase unity-gain). 4x (not 2x): the triode
    // curve at high drive makes harmonics that lie above the 2x clean band for
    // a near-Nyquist input, so 2x barely helps -- see WaveshaperOversampler4x.
    private var osL = WaveshaperOversampler4x()
    private var osR = WaveshaperOversampler4x()

    // Dry-path delay compensation. The 4x oversampler adds a fixed
    // `WaveshaperOversampler4x.groupDelaySamples` (= 31) base samples of group
    // delay to the WET (nonlinear) path. The final blend `dry*(1-mix) +
    // wet*mix` would otherwise sum an UNDELAYED dry against the DELAYED wet --
    // a comb filter that, at the default valve_mix of 0.6, notches ~16 dB near
    // 5 kHz (a new HF coloration on bright material). We delay the dry signal
    // by EXACTLY the wet group delay so dry and wet are time-aligned before the
    // mix, making the blend comb-free at every mix setting.
    //
    // Alignment map (every tap that crosses the delay boundary):
    //   - dry (this delay line)  -- NOW delayed by groupDelaySamples.
    //   - input HP -> oversampler -- feeds INTO the delay, part of the wet path.
    //   - sag detector            -- reads the post-oversampler (delayed) wet
    //                                 output, so it is self-aligned (unchanged).
    //   - EVEN stage              -- operates on the delayed wet, self-aligned.
    //   - output HP               -- operates on the delayed wet, self-aligned.
    // Only the raw dry tap was misaligned; nothing else reads the pre-delay
    // input relative to the wet.
    //
    // Integer ring buffer per channel, length = group delay, preallocated; the
    // process path allocates nothing (scalar read/write index).
    private static let dryDelay = WaveshaperOversampler4x.groupDelaySamples
    private var dryLineL = [Float](repeating: 0, count: ValveAmplifier.dryDelay)
    private var dryLineR = [Float](repeating: 0, count: ValveAmplifier.dryDelay)
    private var dryPos = 0

    /// Testable: exposes the dry-delay ring buffer length so tests can assert
    /// it matches `WaveshaperOversampler4x.groupDelaySamples`.
    /// This guards against the two values silently diverging if the FIR tap
    /// count changes. (Access is internal so `@testable import` reaches it.)
    var dryDelayLength: Int { dryLineL.count }

    // Tube presets: (mu, asym). `mu` scales the effective drive into the
    // curve (higher gain tube = hits its knee earlier at the same knob
    // setting); `asym` is the push-pull half mismatch that sets how much
    // 2nd harmonic the stage makes (see triode curve comment below).
    //   0  12AX7  mu 100, asym 0.45  -- studio standard, clear 2nd harmonic
    //   1  12AU7  mu  20, asym 0.30  -- low gain, open, cleanest
    //   2  EF86   mu 200, asym 0.35  -- high gain, sensitive, saturates first
    //   3  6SL7   mu  70, asym 0.55  -- vintage, loosest matching, most 2nd
    //   4  Custom mu 100, asym 0.20  -- 12AX7 gain with tight matching
    private static let tubeMus: [Float] = [100, 20, 200, 70, 100]
    /// Number of entries in the tube table (the TUBE menu mirrors it).
    static var tubeCount: Int { tubeMus.count }
    /// The tube currently selected (read by tests of what the chain plays).
    var tubeIndex: Int { tubeIdx }
    private static let tubeAsyms: [Float] = [0.45, 0.30, 0.35, 0.55, 0.20]

    /// The rate this stage was built for (`MasterBusEffect.creationSampleRate`).
    let creationSampleRate: Int?

    init(sampleRate: Int) {
        creationSampleRate = sampleRate
        let sr = Float(sampleRate)
        inHPL = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        inHPR = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        outHPL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        outHPR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        // Initialise the lazy static tables here (UI thread), not in the
        // first `process` on the audio thread.
        _ = Self.tubeMus.count + Self.tubeAsyms.count + WaveshaperOversampler2x.taps.count
    }

    /// Clear all internal state so re-enabling the stage starts from silence
    /// (no stale ringing or pre-charged sag/dry-delay from a previous burst).
    /// The dry-delay ring buffers MUST be zeroed here too -- a stale dry tail
    /// would leak through the mix for `dryDelay` samples after un-bypass.
    ///
    /// Satisfies MasterBusEffect.reset() (Task 7).  Exhaustive: input/output
    /// HP biquads, both 4x oversamplers, sag envelope + sag state per channel,
    /// and the dry-delay ring buffers + position.  Param fields untouched.
    func reset() {
        inHPL.reset(); inHPR.reset()
        outHPL.reset(); outHPR.reset()
        osL.reset(); osR.reset()
        envL = 0; envR = 0
        sagL = 0; sagR = 0
        for i in 0..<dryLineL.count { dryLineL[i] = 0 }
        for i in 0..<dryLineR.count { dryLineR[i] = 0 }
        dryPos = 0
    }

    func updateParams(_ params: [String: Double]) {
        // Keep-current-on-missing: only update a field when its key is present.
        // Defaults live in the field initializers.  A partial dict (e.g. only
        // console-bus keys) must not silently reset valve parameters.
        if let v = params["valve_drive"]    { drive    = Float(max(0.5, min(6.0, v))) }
        if let v = params["valve_bias"]     { bias     = Float(max(0.3, min(0.8, v))) }
        if let v = params["valve_sag_amt"]  { sagAmt   = Float(max(0.0, min(1.0, v))) }
        if let v = params["valve_sag_atk"]  { sagAtkMs = Float(max(1.0, min(50.0, v))) }
        if let v = params["valve_sag_rel"]  { sagRelMs = Float(max(50.0, min(1000.0, v))) }
        if let v = params["valve_even"]     { even     = Float(max(0.0, min(1.0, v))) }
        if let v = params["valve_out_gain"] { outGain  = Float(max(0.1, min(2.0, v))) }
        if let v = params["valve_mix"]      { mix      = Float(max(0.0, min(1.0, v))) }
        if let v = params["valve_tube"]     { tubeIdx  = max(0, min(Self.tubeMus.count - 1, Int(v))) }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let sagAmt = self.sagAmt
        let even = self.even
        let outGain = self.outGain
        let mix = self.mix

        let sr = Float(sampleRate)
        let envAtk = envCoeff(timeMs: 0.5, sampleRate: sr)
        let sagAtk = envCoeff(timeMs: sagAtkMs, sampleRate: sr)
        let sagRel = envCoeff(timeMs: sagRelMs, sampleRate: sr)

        // ---- Per-block curve constants (everything derivable from params
        // is hoisted; the per-sample loop is pure arithmetic). ----

        // Quiescent operating point from BIAS: q doubles per +0.2 of knob,
        // q = 2^((bias - 0.5) * 5), mapping 0.3...0.8 to q = 0.5...2.83 with
        // q = 1.0 at the default 0.5. q sets where each push-pull half cuts
        // off (|v| > q), so smaller q means earlier cutoff clipping. The
        // exponential mapping was chosen by probe: probed THD vs q on a
        // 0.3-amplitude 200 Hz sine at drive 2 PEAKS near q = 0.5 (4.7%)
        // and falls on both sides (q below ~0.4 re-approaches a smooth
        // class-B |v|^1.5 curve and gets cleaner again), so pinning the
        // knob bottom at q = 0.5 makes THD monotonic across the whole
        // travel: 4.7% at bias 0.3, 3.0% at 0.5, 0.8% at 0.8 -- the BIAS
        // tooltip ("0.5 = class A, lower = more saturation") is true
        // everywhere.
        let q = exp2((bias - 0.5) * 5.0)

        // Tube character: mu rescales the effective drive with a gentle
        // fourth-root taper, (mu/100)^0.25 = 0.67 (12AU7) ... 1.19 (EF86),
        // so a hotter tube reaches the same knee at lower input -- the
        // small-signal normalization below keeps quiet gain identical, so
        // presets differ in WHERE they saturate, not in level.
        let mu = Self.tubeMus[tubeIdx]
        let asym = Self.tubeAsyms[tubeIdx]
        let muScale = powf(mu / 100.0, 0.25)
        let driveEff = drive * muScale

        // Push-pull half mismatch: real push-pull pairs are never perfectly
        // matched -- unequal quiescent currents in the two halves are what
        // re-introduce 2nd harmonic in an otherwise odd-symmetric stage.
        // qp > qn biases one half hotter (soft, grid-conduction-like) and
        // the other colder (hard cutoff). asym = 0.45 (12AX7) measures
        // H2/H1 = 0.027 with H3/H1 = 0.013 on a 0.3-amplitude 200 Hz sine
        // at default drive -- 2nd harmonic dominant, as a triode should be.
        let qp = q * (1.0 + asym)
        let qn = q * (1.0 - asym)

        // Quiescent output (curve value at zero input). Subtracted inside
        // the curve so silence produces exactly zero -- no standing DC to
        // pre-charge the sag detector (the audit's "no bloom" finding).
        let g0 = qp * sqrt(qp) - qn * sqrt(qn)

        // Small-signal normalization: the curve derivative at 0 is
        // 1.5 * (sqrt(qp) + sqrt(qn)); dividing by it (and by driveEff)
        // makes low-level wet gain exactly unity, so DRIVE and BIAS change
        // character, not volume (engine invariant: normalize before
        // saturation).
        let norm = 1.0 / (driveEff * 1.5 * (sqrt(qp) + sqrt(qn)))

        // Wet makeup so enable vs bypass is level-neutral at the default
        // out_gain of 0.7 ("triode adds gain, out_gain compensates" per
        // MASTER_BUS_EFFECTS.md). 1/0.7 = 1.4286; probed enable-vs-bypass
        // delta at defaults: -0.3 dB at amp 0.1, -1.0 dB at amp 0.4 (the
        // residual at 0.4 is genuine curve + sag compression).
        let makeup: Float = 1.0 / 0.7

        // Headroom stage: k * tanh(x / k) with k = 2 keeps the stage
        // transparent below |x| ~ 0.37 (<0.1 dB) and compresses smoothly
        // above, so the stage as a whole COMPRESSES with level: probed wet
        // gain falls monotonically +3.1 dB at amp 0.05 (the 1/0.7 makeup)
        // to +2.2 dB at 0.6 and +1.8 dB at 0.8 -- the parent-branch audit
        // baseline was +9.6 dB of EXPANSION over 0.05 -> 0.6 (the original
        // 2026-06-11 audit measured +16.6 dB at full wet before partial
        // fixes). The hard 0.98 clamp below is last-resort only.
        let headroomK: Float = 2.0

        // Squared knob taper: depth = 3 * sagAmt^2. Probed at defaults,
        // amp 0.4: sag contributes -0.6 dB (total enable-vs-bypass
        // -1.0 dB, inside the +-1.5 dB neutrality budget) where the old
        // linear taper's depth 0.9 contributes -1.6 dB (total -2.1 dB,
        // breaking it). Max sag (depth 3.0) still delivers the pinned
        // >=2.5 dB of gain reduction (valveSagAudible) and the >=1.5x
        // attack bloom (sagBloomsOnAttack). Hoisted outside the per-sample
        // loop -- sagAmt is constant for the duration of this block.
        let sagDepth = 3.0 * sagAmt * sagAmt

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP (coupling cap)
            let hpL = inHPL.processSample(dryL)
            let hpR = inHPR.processSample(dryR)

            // Push-pull class A triode curve (unity small-signal gain) + wet
            // makeup + headroom tanh, run as ONE memoryless composite at 4x to
            // suppress HF alias folding. driveEff scales the input INTO the
            // curve, so it is applied inside the oversampled function (the
            // oversampler interpolates hpL, scales, shapes, and decimates).
            var outL = osL.process(hpL) { x in
                let s = triodeShape(x * driveEff, qp: qp, qn: qn, g0: g0, norm: norm) * makeup
                return headroomK * tanhf(s / headroomK)
            }
            var outR = osR.process(hpR) { x in
                let s = triodeShape(x * driveEff, qp: qp, qn: qn, g0: g0, norm: norm) * makeup
                return headroomK * tanhf(s / headroomK)
            }

            // Plate sag envelope. The detector reads the DC-free curve
            // output (curve(0) == 0 by construction), so it sits at zero
            // during silence and the first cycles of a burst pass at full
            // gain -- the "bloom".
            envL += (abs(outL) - envL) * envAtk
            envR += (abs(outR) - envR) * envAtk
            let sagCoL: Float = envL > sagL ? sagAtk : sagRel
            let sagCoR: Float = envR > sagR ? sagAtk : sagRel
            sagL += (envL - sagL) * sagCoL
            sagR += (envR - sagR) * sagCoR
            outL *= 1.0 / (1.0 + sagDepth * sagL)
            outR *= 1.0 / (1.0 + sagDepth * sagR)

            // Even harmonic trim -- BEFORE the output HP so the DC part of
            // the x^2 term is actually removed (the audit measured +0.149
            // of standing DC when this ran after the HP). out^2 is an even
            // function, so for a sine it adds a 2nd harmonic at
            // ~ even * |out| / 2 relative to the fundamental (-13 dB at
            // max on 0.4-level program) plus DC the HP now blocks.
            if even > 0.01 {
                outL = outL + even * (outL * outL)
                outR = outR + even * (outR * outR)
            }

            // Output HP (output coupling cap, removes curve/EVEN DC)
            outL = outHPL.processSample(outL) * outGain
            outR = outHPR.processSample(outR) * outGain

            // Safety clamp -- last resort only; the tanh headroom stage
            // keeps program material well inside this. Same pattern as
            // TapeMachine.
            let cL = max(-0.98, min(0.98, outL))
            let cR = max(-0.98, min(0.98, outR))

            // Delay-compensate the dry path: read the dry sample from
            // `dryDelay` samples ago (the slot we are about to overwrite holds
            // exactly that), then store the current dry. This aligns dry with
            // the oversampler-delayed wet so the blend is comb-free.
            let delayedDryL = dryLineL[dryPos]
            let delayedDryR = dryLineR[dryPos]
            dryLineL[dryPos] = dryL
            dryLineR[dryPos] = dryR
            dryPos += 1
            if dryPos >= Self.dryDelay { dryPos = 0 }

            left[i] = delayedDryL * (1 - mix) + cL * mix
            right[i] = delayedDryR * (1 - mix) + cR * mix
        }
    }

    /// Push-pull class A triode pair (Child-Langmuir 3/2 power law per half,
    /// `pow(x, 1.5)` computed as `x * sqrt(x)` for x >= 0).
    ///
    /// Both halves carry a SAME-signed quiescent offset (qp, qn > 0), so
    /// around zero both conduct and their 3/2-law curvatures partially
    /// cancel -- class A operation: low distortion for small signals,
    /// rising compression as either half approaches cutoff (|v| > q),
    /// hard cutoff clipping beyond. The qp/qn mismatch (see caller)
    /// models unmatched quiescent currents and produces the 2nd harmonic.
    /// `g0` (the curve value at v = 0) is subtracted so silence is exactly
    /// zero; `norm` divides out the small-signal slope for unity gain.
    @inline(__always)
    private func triodeShape(_ v: Float, qp: Float, qn: Float,
                             g0: Float, norm: Float) -> Float {
        let pos = max(v + qp, 0)
        let neg = max(qn - v, 0)
        return (pos * sqrt(pos) - neg * sqrt(neg) - g0) * norm
    }
}
