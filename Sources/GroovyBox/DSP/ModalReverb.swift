import Foundation
import Accelerate

class ModalReverb: ReverbEffect {
    let name = "Modal"

    // Mode presets (ratios to fundamental)
    private static let modeSets: [[Float]] = [
        // 0: Bell (tubular bell)
        [1.0, 2.76, 5.40, 8.93, 13.34, 18.64],
        // 1: Bar (wood bar)
        [0.5, 1.38, 2.70, 4.47, 6.67, 9.32],
        // 2: Plate (Bessel-like)
        [1.0, 1.41, 1.73, 2.08, 2.45, 2.88],
        // 3: Cymbal (dense inharmonic), 12 modes
        [1.0, 1.17, 1.34, 1.52, 1.73, 2.04,
         2.31, 2.67, 3.14, 3.55, 4.12, 4.77],
        // 4: Custom (harmonic 1..6)
        [1.0, 2.0, 3.0, 4.0, 5.0, 6.0],
    ]

    // RT-safe: fixed-capacity preallocated bank of 12 modes (Cymbal is the maximum).
    // Mode count changes zero only newly-activated slots, not the whole bank.
    private static let maxModes = 12
    private var filtersL: [BiquadFilter]
    private var filtersR: [BiquadFilter]
    private var modeCount: Int = 0

    // Per-mode output gain: combines impulse-gain normalization (so the ring-out
    // is decay-invariant and audible on percussion) with the per-mode DAMP tilt.
    // Recomputed in rebuildBank; preallocated for RT-safety.
    private var modeGain: [Float] = [Float](repeating: 0, count: ModalReverb.maxModes)

    // Representative output state for the per-block NaN guard.
    private var nanProbe: Float = 0
    private var cachedPreset: Int = -1
    private var cachedTone: Double = -1
    private var cachedInharm: Float = -1
    private var cachedDecay: Double = -1
    private var cachedDamping: Float = -1

    // Typed params
    private var decayS: Double = 2.0
    private var damping: Float = 0.3
    private var tone: Double = 200
    private var preset: Int = 0
    private var inharm: Float = 0.3
    private var drive: Float = 1.2
    private var mix: Float = 0.3

    init(sampleRate: Int) {
        // Pre-allocate fixed-capacity bank: 12 identity biquads (pass-through until configured).
        filtersL = [BiquadFilter](repeating: BiquadFilter(), count: ModalReverb.maxModes)
        filtersR = [BiquadFilter](repeating: BiquadFilter(), count: ModalReverb.maxModes)
    }

    func reset() {
        for k in 0..<ModalReverb.maxModes {
            filtersL[k].reset()
            filtersR[k].reset()
        }
        nanProbe = 0
        cachedPreset = -1
        cachedTone = -1
        cachedInharm = -1
        cachedDecay = -1
        cachedDamping = -1
        modeCount = 0
    }

    func updateParams(_ params: [String: Double]) {
        decayS  = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        tone    = max(20.0, min(4000.0, params["rv_tone"] ?? 200))
        preset  = max(0, min(4, Int(params["rv_modes"] ?? 0)))
        inharm  = max(0.0, min(1.0, Float(params["rv_inharm"] ?? 0.3)))
        drive   = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        mix     = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    // Compute and apply new biquad coefficients for the mode bank.
    // STATE-PRESERVING: uses updateCoefficients(from:) for existing active modes
    // so the ringing tail survives a live knob drag (modalParamDragKeepsTail).
    // Only newly-activated slots (mode count expansion) are reset.
    private func rebuildBank(sampleRate: Float) {
        let ratios = ModalReverb.modeSets[preset]
        let newCount = ratios.count
        let prevCount = modeCount

        for (idx, ratio) in ratios.enumerated() {
            let stretch = 1.0 + inharm * 0.02 * Float(idx * idx)
            let freq = min(Float(tone) * ratio * stretch, sampleRate * 0.45)
            let idxF = Float(idx + 1)
            let decayPerMode = Float(decayS) / idxF

            // Q from the TRUE biquad pole envelope. A bandpass pole at radius r
            // decays as r^n; its T60 (-60 dB) is ln(1000)/(pi * f / Q) samples in
            // time, i.e. T60 = ln(1000) * Q / (pi * f). Inverting for Q:
            //   Q = pi * f * T60 / ln(1000),  ln(1000) = 6.908.
            // The previous Q = pi * f * T60 omitted the ln(1000) divisor and ran
            // the decay 6.9x too long (label 2 s measured 13.08 s).
            let q = max(Float.pi * freq * decayPerMode / 6.908, 0.5)
            let bw = freq / q
            let newL = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sampleRate)
            let newR = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sampleRate)

            if idx < prevCount {
                // Existing slot: update coefficients only (state preserved -> tail survives)
                filtersL[idx].updateCoefficients(from: newL)
                filtersR[idx].updateCoefficients(from: newR)
            } else {
                // Newly-activated slot: assign the new filter (init pre-fills identity
                // biquads, but those are pass-through -- replacing them with the tuned
                // bandpass is what activates the mode).
                filtersL[idx] = newL
                filtersR[idx] = newR
            }

            // Per-mode output gain.
            //
            // A unit-gain bandpass biquad has impulse-response peak ~ alpha =
            // sin(w0)/(2Q). High-Q (long-decay) modes have tiny alpha, so an
            // impulse rings out far below unity -- the old fixed *30 makeup left
            // a unit impulse at -43 dB (inaudible on drums) while a sustained
            // sine at resonance hit unity and pinned the soft-clip rail (57 dB
            // program swing). Normalising each mode by ~1/alpha makes the
            // impulse ring-out decay-INVARIANT and percussion-audible; we cap the
            // makeup so very-high-Q modes don't explode a sustained resonance.
            let w0 = 2 * Float.pi * min(freq, sampleRate * 0.45) / sampleRate
            let alpha = max(sin(w0) / (2 * q), 1e-4)
            let impulseMakeup = min(1.0 / alpha, 80.0)

            // Per-mode DAMP tilt: higher modes lose amplitude as damping rises.
            // pow(1 - damping*0.85, idx) -> mode 0 unaffected, top modes rolled
            // off hard at damp 1 (a real tone control, not the old flat trim).
            let dampGain = pow(max(1 - damping * 0.85, 0.0), idxF - 1)

            // Spread the energy across modes (more modes -> each quieter). The
            // 0.9 scaler lifts a unit-impulse ring-out to ~-20 dBFS at default
            // decay (clears the -30 dBFS audibility floor with margin); the
            // output limiter below catches the sustained-resonance buildup so a
            // parked tone never pins the rail (so the impulse can be boosted
            // freely -- the limiter protects the sustained side independently).
            let countNorm = 1.0 / sqrt(Float(newCount))
            modeGain[idx] = impulseMakeup * dampGain * countNorm * 0.9
        }

        // If mode count shrank, reset now-inactive slots so stale state
        // doesn't re-enter if the preset switches back to a larger bank.
        if newCount < prevCount {
            for idx in newCount..<prevCount {
                filtersL[idx].reset()
                filtersR[idx].reset()
            }
        }

        modeCount = newCount
        cachedPreset = preset
        cachedTone = tone
        cachedInharm = inharm
        cachedDecay = decayS
        cachedDamping = damping
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let decayS = self.decayS
        let damping = self.damping
        let tone = self.tone
        let preset = self.preset
        let inharm = self.inharm
        let drive = self.drive
        let mix = self.mix

        let sr = Float(sampleRate)

        // Rebuild filter bank when params change. DAMP now folds into the
        // per-mode output gain (modeGain), so a DAMP change must rebuild too.
        // rebuildBank uses updateCoefficients(from:) to preserve state on retune.
        if preset != cachedPreset || tone != cachedTone || inharm != cachedInharm
            || decayS != cachedDecay || damping != cachedDamping {
            rebuildBank(sampleRate: sr)
        }

        // Per-block NaN guard: nanProbe carries the last wet output. Biquad
        // states go NaN on a poisoned sample and stay NaN (NaN*coeff=NaN).
        if modeCount > 0 && !nanProbe.isFinite {
            for k in 0..<modeCount {
                filtersL[k].reset()
                filtersR[k].reset()
            }
            nanProbe = 0
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Sum of per-mode bandpass outputs, each scaled by its calibrated
            // modeGain (impulse normalization * DAMP tilt * count norm). The
            // resonators see the dry signal directly -- DRIVE is now an OUTPUT
            // saturation per its label (the old tanh(x*drive)/drive at the
            // input both attenuated and contradicted the "output" help).
            var wetL: Float = 0
            var wetR: Float = 0
            for k in 0..<modeCount {
                wetL += filtersL[k].processSample(dryL) * modeGain[k]
                wetR += filtersR[k].processSample(dryR) * modeGain[k]
            }

            // Output saturation (character, not volume). Normalize-before-
            // saturate per d8615e5: divide by tanh(drive) so DRIVE changes the
            // curve, not the level.
            let driveNorm = tanh(drive)
            wetL = tanh(wetL * drive) / driveNorm
            wetR = tanh(wetR * drive) / driveNorm

            // Output limiter: ceiling ~0.92 so a sustained tone parked on a
            // resonance (Q buildup -> per-mode output approaches its makeup gain)
            // cannot pin the +-1 rail, while transient ring-outs (well below the
            // knee) pass through linearly and audible.
            wetL = tanh(wetL * 1.087) * 0.92
            wetR = tanh(wetR * 1.087) * 0.92

            nanProbe = wetL
            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
