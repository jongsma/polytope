import Accelerate
import Foundation
import GroovyDSP

struct PitchSweepDrum: SynthEngine {
    let name = "PitchSweepDrum"
    let subtitle = "Analog kick"

    let defaultParams: [String: Double] = [
        "body_freq": 52, "pitch_drop": 2.0, "pitch_time": 0.038,
        "body_decay": 0.1625, "click_tone": 2800, "click_decay": 0.006,
        "click_level": 0.55, "sub_level": 0.35, "drive": 2.2,
        "asym": 0.0, "tone_fold": 0.0, "hp_freq": 28
    ]

    let paramHelp: [String: String] = [
        "body_freq": "Fundamental body frequency (Hz)",
        "pitch_drop": "Pitch sweep multiplier (1-5)",
        "pitch_time": "Sweep duration (s)",
        "body_decay": "Body envelope decay (s)",
        "click_tone": "Click transient center frequency (Hz)",
        "click_decay": "Click envelope decay (s)",
        "click_level": "Click mix level (0-1)",
        "sub_level": "Sub oscillator level (0-0.8)",
        "drive": "Saturation drive (0.5-11)",
        "asym": "Asymmetric waveshaping bias (0-1)",
        "tone_fold": "Wave-folding amount (0-1)",
        "hp_freq": "Highpass filter cutoff (Hz)"
    ]

    let paramRanges: [String: ClosedRange<Double>] = [
        "body_freq": 30...120, "pitch_drop": 1...5, "pitch_time": 0.01...0.15,
        "body_decay": 0.05...0.5, "click_tone": 800...6000, "click_decay": 0.002...0.02,
        "click_level": 0...1, "sub_level": 0...0.8, "drive": 0.5...11,
        "asym": 0...1, "tone_fold": 0...1, "hp_freq": 10...80
    ]

    var streamKind: Int32 { Int32(GDSP_ENGINE_PITCHSWEEP) }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        render(sampleCount: sampleCount, sampleRate: sampleRate, params: params,
               seed: UInt32.random(in: .min ... .max))
    }

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double], seed: UInt32) -> [Float] {
        let sr = Float(sampleRate)
        let n = sampleCount

        let bodyFreq = Float(params["body_freq"] ?? 52)
        let pitchDrop = Float(params["pitch_drop"] ?? 2.0)
        let pitchTime = Float(max(params["pitch_time"] ?? 0.038, 0.0001))
        let bodyDecay = Float(params["body_decay"] ?? 0.1625)
        let clickTone = Float(params["click_tone"] ?? 2800)
        let clickDecay = Float(max(params["click_decay"] ?? 0.006, 0.0001))
        let clickLevel = Float(params["click_level"] ?? 0.55)
        let subLevel = Float(params["sub_level"] ?? 0.35)
        let drive = Float(params["drive"] ?? 2.2)
        let asym = Float(params["asym"] ?? 0.0)
        let toneFold = Float(params["tone_fold"] ?? 0.0)
        let hpFreq = Float(params["hp_freq"] ?? 28)

        // Pitch sweep frequency curve, scalar: the body and sub phase
        // accumulators integrate every ulp of freq, so it is built with a
        // per-sample Float(i) * tStep ramp and libm exp (the C++ stream
        // mirrors this form; Accelerate's ramp and vvexpf vary by CPU/OS).
        // freq[i] = clamp(exp(-t / pitchTime) * bodyFreq * 2^pitchDrop + bodyFreq, 10, 1200)
        var freq = [Float](repeating: 0, count: n)
        let tStep: Float = 1.0 / sr
        let negInvPitchTime = -1.0 / pitchTime
        let sweepAmp = bodyFreq * pow(2, pitchDrop)
        for i in 0..<n {
            let t = Float(i) * tStep
            freq[i] = min(max(exp(t * negInvPitchTime) * sweepAmp + bodyFreq, 10), 1200)
        }

        // Body oscillator with phase accumulation — must stay scalar
        var bodyEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &bodyEnv, count: n, decay: bodyDecay, sampleRate: sampleRate)
        var phase: Float = 0
        var body = [Float](repeating: 0, count: n)
        for i in 0..<n {
            phase += 2 * Float.pi * freq[i] / sr
            body[i] = (sin(phase) + 0.12 * sin(2 * phase + 0.3)) * bodyEnv[i]
        }

        // Sub oscillator — must stay scalar (phase accumulation)
        var subPhase: Float = 0
        var subEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &subEnv, count: n, decay: bodyDecay * 1.4, sampleRate: sampleRate)
        var sub = [Float](repeating: 0, count: n)
        for i in 0..<n {
            subPhase += 2 * Float.pi * freq[i] * 0.5 / sr
            sub[i] = sin(subPhase) * subLevel * subEnv[i]
        }

        // Membrane texture: short KS burst
        let wgN = min(n, Int(sr * 0.06))
        var memRng = VoiceRng.stream(seed, 1)
        var wg = karplusStrong(frequency: bodyFreq * 1.7, sampleCount: wgN,
                                sampleRate: sampleRate, feedback: 0.88, brightness: 0.7, rng: &memRng)
        var wgEnv = [Float](repeating: 0, count: n)
        expDecayEnvelope(into: &wgEnv, count: n, decay: 0.035, sampleRate: sampleRate)
        // Pad to full length
        if wg.count < n { wg += [Float](repeating: 0, count: n - wg.count) }
        // wg[i] *= wgEnv[i] * 0.16  =>  vDSP_vmul then vDSP_vsmul
        vDSP_vmul(wg, 1, wgEnv, 1, &wg, 1, vDSP_Length(n))
        var wgScale: Float = 0.16
        vDSP_vsmul(wg, 1, &wgScale, &wg, 1, vDSP_Length(n))

        // Click transient — vectorized tone + envelope
        let clN = min(n, Int(sr * 0.022))
        var click = [Float](repeating: 0, count: clN)
        // Build time array for click
        var clTStart: Float = 0
        var clTStep: Float = 1.0 / sr
        vDSP_vramp(&clTStart, &clTStep, &click, 1, vDSP_Length(clN))
        // Compute sin(2*pi*clickTone*t) via vvsinf
        var twoPiClickTone = 2 * Float.pi * clickTone
        vDSP_vsmul(click, 1, &twoPiClickTone, &click, 1, vDSP_Length(clN))
        var clCount = Int32(clN)
        vvsinf(&click, click, &clCount)
        // Compute exp(-t/clickDecay) in a temp buffer, then multiply
        var clExp = [Float](repeating: 0, count: clN)
        var clExpStart: Float = 0
        var clExpStep: Float = 1.0 / sr
        vDSP_vramp(&clExpStart, &clExpStep, &clExp, 1, vDSP_Length(clN))
        var negInvClickDecay = -1.0 / clickDecay
        vDSP_vsmul(clExp, 1, &negInvClickDecay, &clExp, 1, vDSP_Length(clN))
        vvexpf(&clExp, clExp, &clCount)
        vDSP_vmul(click, 1, clExp, 1, &click, 1, vDSP_Length(clN))

        // click[i] += pink[i] * 0.35  =>  vDSP_vsma (y = a*x + b)
        var pinkBuf = [Float](repeating: 0, count: clN)
        var clickRng = VoiceRng.stream(seed, 0)
        pinkNoise(into: &pinkBuf, count: clN, rng: &clickRng)
        var pinkScale: Float = 0.35
        // vDSP_vsma: click = pink * 0.35 + click
        vDSP_vsma(pinkBuf, 1, &pinkScale, click, 1, &click, 1, vDSP_Length(clN))

        var bpFilter = BiquadFilter.bandpass(center: 3800, bandwidth: 6400, sampleRate: sr)
        bpFilter.processInPlace(&click, count: clN)

        // clickPadded[i] = click[i] * clickLevel  =>  vDSP_vsmul into separate array
        var clickPadded = [Float](repeating: 0, count: n)
        var clickLevelVar = clickLevel
        vDSP_vsmul(click, 1, &clickLevelVar, &clickPadded, 1, vDSP_Length(clN))

        // Mix: sig = body + sub + wg + clickPadded  =>  chained vDSP_vadd
        var sig = [Float](repeating: 0, count: n)
        vDSP_vadd(body, 1, sub, 1, &sig, 1, vDSP_Length(n))
        vDSP_vadd(sig, 1, wg, 1, &sig, 1, vDSP_Length(n))
        vDSP_vadd(sig, 1, clickPadded, 1, &sig, 1, vDSP_Length(n))

        // Wave fold
        if toneFold > 0.01 {
            var folded = sig
            waveFold(&folded, drive: 1 + toneFold * 2.5)
            // sig = sig * (1 - toneFold) + folded * toneFold
            // Use vDSP_vsma: sig = folded * toneFold + sig * (1 - toneFold)
            var tF = toneFold
            var oneMinusTF = 1 - toneFold
            // tmp = sig * (1 - toneFold)
            var tmp = [Float](repeating: 0, count: n)
            vDSP_vsmul(sig, 1, &oneMinusTF, &tmp, 1, vDSP_Length(n))
            // sig = folded * toneFold + tmp
            vDSP_vsma(folded, 1, &tF, tmp, 1, &sig, 1, vDSP_Length(n))
        }

        // Asymmetric shaping -- bias waveform before saturation
        // This produces audible harmonic differences unlike post-sat asymmetry
        // Scalar: conditional per-sample (cannot vectorize branching)
        if asym > 0.01 {
            for i in 0..<n {
                let x = sig[i]
                if x >= 0 {
                    sig[i] = x * (1 + asym * 1.5)
                } else {
                    sig[i] = x * (1 - asym * 0.6)
                }
            }
        }

        // Highpass + fade-out + normalize + saturation
        highpassDouble(&sig, count: n, cutoff: hpFreq, sampleRate: sr)

        // Fade out the last 50ms to avoid a click when the buffer ends while
        // the body envelope is still non-zero. 50ms is long enough to sound
        // natural even when the decay hasn't fully died out.
        let fadeLen = min(n, Int(sr * 0.05))
        if fadeLen > 0 {
            for i in 0..<fadeLen {
                let t = Float(i) / Float(fadeLen)
                let fade = 0.5 + 0.5 * cos(Float.pi * t)  // 1.0 -> 0.0
                sig[n - fadeLen + i] *= fade
            }
        }

        normalize(&sig)
        asymmetricSaturation(&sig, drive: drive, asymmetry: 0)

        return sig
    }

    /// BiquadFilter.highpass coefficients (Float, verbatim) run with Double
    /// state. Near z = 1 (hp_freq 10 Hz) a Float recursion's rounding noise
    /// reaches about -60 dB of the signal and depends on the exact input
    /// bits, so a Float reference cannot be matched by the C++ stream to
    /// -60 dB. Both sides use this form (C++ HighpassD in PitchSweepDrum.h).
    private func highpassDouble(_ x: inout [Float], count: Int, cutoff: Float, sampleRate sr: Float) {
        let w0 = 2 * Float.pi * min(cutoff, sr * Const.nyquistSafety) / sr
        let alpha = sin(w0) / (2 * Const.butterworthQ)
        let cosw0 = cos(w0)
        let a0 = 1 + alpha
        let b0 = Double(((1 + cosw0) / 2) / a0)
        let b1 = Double((-(1 + cosw0)) / a0)
        let b2 = Double(((1 + cosw0) / 2) / a0)
        let a1 = Double((-2 * cosw0) / a0)
        let a2 = Double((1 - alpha) / a0)
        var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0
        for i in 0..<count {
            let x0 = Double(x[i])
            let y0 = b0 * x0 + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
            x2 = x1; x1 = x0
            y2 = y1; y1 = y0
            x[i] = Float(y0)
        }
    }
}
