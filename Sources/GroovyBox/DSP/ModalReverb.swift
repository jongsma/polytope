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

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var decay: Double = 0
        var damping: Double = 0
        var tone: Double = 0
        var inharm: Double = 0
        var drive: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Under TONE / INHARM / DECAY / DAMP modulation the bank is rebuilt
    // every block, and one step per block of high-Q resonator coefficients
    // and mode gains clicks. A modulated retune is therefore spread across
    // the block: the bank is rebuilt every `rampChunk` samples from values
    // interpolated between the last block's and this block's, landing
    // exactly on this block's in the last chunk. (Per-sample linear
    // coefficient increments were tried and rejected: at low mode
    // frequencies the poles sit a few float ulps inside the unit circle,
    // and 512 accumulated increments drift past it.) `bankRampLast`
    // remembers that the previous block was modulated, so the return to
    // the base values glides too. DRIVE ramps per sample (`BlockRamp`).
    private static let rampChunk = 32
    private var bankRampLast = false
    private var driveRamp = BlockRamp()
    /// Test probe: the non-MIX ramp (drive) ramped last block.
    var debugRampedTargets: Bool { driveRamp.lastBlockRamped }

    init(sampleRate: Int) {
        // Pre-allocate fixed-capacity bank: 12 identity biquads (pass-through until configured).
        filtersL = [BiquadFilter](repeating: BiquadFilter(), count: ModalReverb.maxModes)
        filtersR = [BiquadFilter](repeating: BiquadFilter(), count: ModalReverb.maxModes)
        // Initialise the lazy static here, off the audio thread: rebuildBank
        // (every block under TONE / INHARM / DECAY / DAMP modulation) reads it.
        _ = ModalReverb.modeSets.count
    }

    #if DEBUG
    /// TEST ONLY: the mode ratio presets, for the C++ ratio pin.
    static var modeSetsForTesting: [[Float]] { modeSets }
    /// The live modes' output gains (C++ pin).
    var modeGainsForTesting: [Float] { Array(modeGain.prefix(modeCount)) }
    #endif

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
        off = Offsets()
        mixRamp.reset()
        bankRampLast = false
        driveRamp.reset()
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.rvMix]
        off.decay = mod[.rvDecay]
        off.damping = mod[.rvDamping]
        off.tone = mod[.rvTone]
        off.inharm = mod[.rvInharm]
        off.drive = mod[.rvDrive]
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
    // Takes the effective (LFO-modulated) values, so a sweep retunes the
    // ringing modes without clearing them. Allocation-free:
    // `modeSets[preset]` retains a stored array, `enumerated()` is lazy.
    private func rebuildBank(sampleRate: Float, preset: Int, tone: Double,
                             inharm: Float, decayS: Double, damping: Float) {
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
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let decayS  = ModTarget.rvDecay.modulated(self.decayS, by: off.decay, reverbType: 6)
        let damping = Float(ModTarget.rvDamping.modulated(Double(self.damping), by: off.damping, reverbType: 6))
        let tone    = ModTarget.rvTone.modulated(self.tone, by: off.tone, reverbType: 6)
        let preset  = self.preset
        let inharm  = Float(ModTarget.rvInharm.modulated(Double(self.inharm), by: off.inharm, reverbType: 6))
        let drive   = Float(ModTarget.rvDrive.modulated(Double(self.drive), by: off.drive, reverbType: 6))
        let mix     = Float(ModTarget.rvMix.modulated(Double(self.mix), by: off.mix, reverbType: 6))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)

        let sr = Float(sampleRate)

        // Rebuild filter bank when params change. DAMP now folds into the
        // per-mode output gain (modeGain), so a DAMP change must rebuild too.
        // rebuildBank uses updateCoefficients(from:) to preserve state on retune.
        let fresh = cachedPreset == -1
        let bankModulated = off.tone != 0 || off.inharm != 0 || off.decay != 0 || off.damping != 0
        let bankRampWanted = bankModulated || bankRampLast
        bankRampLast = bankModulated
        var bankRamp = false
        // Where the glide starts: the values the bank was last built from.
        let fromTone = cachedTone, fromInharm = cachedInharm
        let fromDecay = cachedDecay, fromDamping = cachedDamping
        if preset != cachedPreset || tone != cachedTone || inharm != cachedInharm
            || decayS != cachedDecay || damping != cachedDamping {
            // Glide only a modulated retune of the same bank (rebuilt per
            // chunk in the loop below); a preset change, the first block or
            // an unmodulated knob turn rebuilds at once as before.
            bankRamp = bankRampWanted && preset == cachedPreset
            if !bankRamp {
                rebuildBank(sampleRate: sr, preset: preset, tone: tone,
                            inharm: inharm, decayS: decayS, damping: damping)
            }
        }

        // A fresh start has no earlier value to glide from.
        if fresh { driveRamp.reset() }
        let driveRamping = driveRamp.beginBlock(target: drive, modulated: off.drive != 0, frames: frameCount)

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
            if bankRamp && i % ModalReverb.rampChunk == 0 {
                let end = min(i + ModalReverb.rampChunk, frameCount)
                if end == frameCount {
                    // Last chunk: land exactly on this block's values.
                    rebuildBank(sampleRate: sr, preset: preset, tone: tone,
                                inharm: inharm, decayS: decayS, damping: damping)
                } else {
                    let t = Double(end) / Double(frameCount)
                    let tf = Float(t)
                    rebuildBank(sampleRate: sr, preset: preset,
                                tone: fromTone + (tone - fromTone) * t,
                                inharm: fromInharm + (inharm - fromInharm) * tf,
                                decayS: fromDecay + (decayS - fromDecay) * t,
                                damping: fromDamping + (damping - fromDamping) * tf)
                }
            }
            var wetL: Float = 0
            var wetR: Float = 0
            for k in 0..<modeCount {
                wetL += filtersL[k].processSample(dryL) * modeGain[k]
                wetR += filtersR[k].processSample(dryR) * modeGain[k]
            }

            // Output saturation (character, not volume). Normalize-before-
            // saturate per d8615e5: divide by tanh(drive) so DRIVE changes the
            // curve, not the level.
            let drv = driveRamping ? driveRamp.next() : drive
            let driveNorm = tanh(drv)
            wetL = tanh(wetL * drv) / driveNorm
            wetR = tanh(wetR * drv) / driveNorm

            // Output limiter: ceiling ~0.92 so a sustained tone parked on a
            // resonance (Q buildup -> per-mode output approaches its makeup gain)
            // cannot pin the +-1 rail, while transient ring-outs (well below the
            // knee) pass through linearly and audible.
            wetL = tanh(wetL * 1.087) * 0.92
            wetR = tanh(wetR * 1.087) * 0.92

            nanProbe = wetL
            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + wetL * mixNow
            right[i] = dryR * (1 - mixNow) + wetR * mixNow
        }
        if mixRamping { mixRamp.land() }
        // Land the drive ramp exactly on this block's value.
        if driveRamping { driveRamp.land() }
    }
}
