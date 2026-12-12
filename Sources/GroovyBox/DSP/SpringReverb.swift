import Foundation
import Accelerate

class SpringReverb: ReverbEffect {
    let name = "Spring"

    // 3 springs, 4 allpass stages each
    private var springBuffers: [[CircularBuffer]]
    // Pre-computed allpass lengths per spring per stage (hoisted from per-sample Int conversion).
    // Recomputed per-block when tension or sampleRate changes.
    private var springLengths: [[Int]] = (0..<3).map { _ in [Int](repeating: 0, count: 4) }
    private var cachedTension: Float = -1
    private var cachedSampleRate: Int = 0
    // Feedback state per spring
    private var springState: [Float] = [Float](repeating: 0, count: 3)
    // Input HP state
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    // Damping LP state per spring
    private var lpState: [Float] = [Float](repeating: 0, count: 3)
    // Output tone tilt (per channel lowpass for the dark/bright blend)
    private var toneStateL: Float = 0
    private var toneStateR: Float = 0

    // Typed params
    private var tension: Float = 0.5
    private var decayS: Double = 2.0
    private var bounce: Float = 0.3
    private var tone: Float = 0.55
    private var damping: Float = 0.3
    private var drive: Float = 1.2
    private var mix: Float = 0.35

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var decay: Double = 0
        var tension: Double = 0
        var bounce: Double = 0
        var tone: Double = 0
        var damping: Double = 0
        var drive: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding read positions for TENSION modulation, one per allpass
    // stage, indexed `s * 4 + j`; each chases `springLengths[s][j]`.
    private var slews = [SlewedLength](repeating: SlewedLength(0), count: 12)
    // The 4 stages of a spring sit in series, so the signal's total delay
    // through one spring moves at the sum of their rates. Dividing the
    // limit by 4 keeps that sum within `SlewedLength.maxStepPerSample`,
    // the same bound on the pitch bend as every other glided read (the
    // Euclidean taps divide by their slot count for the same reason).
    private let stageMaxStep = SlewedLength.maxStepPerSample / 4

    // Under TENSION / DECAY modulation `feedback` moves every block. It
    // ramps across the block instead of stepping (`BlockRamp`, which also
    // ramps the block after the offset returns to zero, the glide back to
    // the base value).
    private var feedbackRamp = BlockRamp()
    // Under TONE modulation the tilt blend and its lowpass coefficient
    // ramp the same way (stepping them clicks).
    private var toneRamp = BlockRamp()
    private var toneCoeffRamp = BlockRamp()
    // Under DRIVE modulation the drive and its level makeup ramp together
    // (same `modulated` flag and frames), so the tanh argument and its
    // compensation never disagree within a block.
    private var driveRamp = BlockRamp()
    private var makeupRamp = BlockRamp()
    /// Test probe: a non-MIX ramp (feedback, tone, drive) ramped last block.
    var debugRampedTargets: Bool {
        feedbackRamp.lastBlockRamped || toneRamp.lastBlockRamped || driveRamp.lastBlockRamped
    }

    // Mean raw allpass chain length per spring (sum of all stage lengths
    // / 3), in samples at 44.1 kHz. Computed once here: `process` used to
    // rebuild it with map/reduce (allocating) every block.
    private let rawChainLength: Float

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        springBuffers = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { len in
                CircularBuffer(capacity: Int(Float(len) * sr / 44100) * 3 + 4)
            }
        }
        rawChainLength = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { Float($0) }.reduce(0, +)
        }.reduce(0, +) / 3.0
    }

    /// A new snap epoch (Play, a load): the next block starts on the set
    /// lengths (knob length glide, ruling 14). Only the fresh-start sentinels.
    func markFresh() {
        cachedTension = -1
    }

    func reset() {
        for s in 0..<3 {
            for j in 0..<4 { springBuffers[s][j].clear() }
        }
        for i in 0..<3 { springState[i] = 0 }
        for i in 0..<3 { lpState[i] = 0 }
        hpStateL = 0; hpStateR = 0
        toneStateL = 0; toneStateR = 0
        cachedTension = -1
        cachedSampleRate = 0
        off = Offsets()
        mixRamp.reset()
        feedbackRamp.reset()
        toneRamp.reset()
        toneCoeffRamp.reset()
        driveRamp.reset()
        makeupRamp.reset()
        // cachedTension == -1 makes the next process() snap every slew.
    }

    /// Level makeup for the driver saturator: peak-normalised at a -12 dBFS
    /// input (0.25) and referenced to the default DRIVE 1.2, so DRIVE changes
    /// grit, not level. Both tanh calls share one Float expression, so
    /// `driveMakeup(1.2)` is exactly 1 and default-DRIVE renders do not move.
    static func driveMakeup(_ drive: Float) -> Float {
        func t(_ d: Float) -> Float { tanh(0.25 * d) }
        return t(1.2) / t(drive)
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.rvMix]
        off.decay = mod[.rvDecay]
        off.tension = mod[.rvTension]
        off.bounce = mod[.rvBounce]
        off.tone = mod[.rvTone]
        off.damping = mod[.rvDamping]
        off.drive = mod[.rvDrive]
    }

    func updateParams(_ params: [String: Double]) {
        tension = max(0.0, min(1.0, Float(params["rv_tension"] ?? 0.5)))
        decayS  = max(0.5, min(8.0, params["rv_decay"] ?? 2.0))
        bounce  = max(0.0, min(1.0, Float(params["rv_bounce"] ?? 0.3)))
        tone    = max(0.0, min(1.0, Float(params["rv_tone"] ?? 0.55)))
        damping = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.3)))
        drive   = max(0.5, min(3.0, Float(params["rv_drive"] ?? 1.2)))
        mix     = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.35)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let tension = Float(ModTarget.rvTension.modulated(Double(self.tension), by: off.tension, reverbType: 2))
        let decayS  = ModTarget.rvDecay.modulated(self.decayS, by: off.decay, reverbType: 2)
        let bounce  = Float(ModTarget.rvBounce.modulated(Double(self.bounce), by: off.bounce, reverbType: 2))
        let tone    = Float(ModTarget.rvTone.modulated(Double(self.tone), by: off.tone, reverbType: 2))
        let damping = Float(ModTarget.rvDamping.modulated(Double(self.damping), by: off.damping, reverbType: 2))
        let drive   = Float(ModTarget.rvDrive.modulated(Double(self.drive), by: off.drive, reverbType: 2))
        let mix     = Float(ModTarget.rvMix.modulated(Double(self.mix), by: off.mix, reverbType: 2))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)

        let sr = Float(sampleRate)

        // Tension scales allpass offsets (longer = lower pitch)
        let tensionScale = 0.5 + tension * 1.5

        // Mean raw allpass delay-line length per spring (the geometric loop).
        // Under TENSION modulation it follows the target lengths, once per block.
        let chainLength = rawChainLength * tensionScale * sr / 44100

        // Effective round-trip period for feedback RT60.
        //
        // Each stage is a Schroeder delay-line allpass H(z) = (-g + z^-L)/(1 - g z^-L)
        // with g = 0.7. Its DC group delay is L*(1+g)/(1-g), so the chain's true
        // loop period is the raw length scaled by the dispersion factor (1+g)/(1-g).
        // The previous code used the raw length only, underestimating the loop
        // period and making the decay knob's tail run long at low frequencies.
        //
        // Full (1+g)/(1-g) = 5.67 over-corrects (the high-frequency loop period is
        // much shorter than the DC group delay), so we calibrate a partial factor.
        // Probe basis (label 2.0 s, default damp 0.3): factor 1.0 gave T60 ~1.93 s
        // at 400 Hz / ~0.76 s at 100 Hz (low band running short). groupDelayFactor
        // = 1.35 lands the 400 Hz band at ~2.0 s and lifts the low band toward the
        // label without the broadband tail ballooning.
        let g: Float = 0.7
        let dispersion = (1 + g) / (1 - g)               // 5.67 at DC (documented)
        let groupDelayFactor: Float = 1.0 + (dispersion - 1.0) * 0.075  // ~1.35
        let avgChainLength = chainLength * groupDelayFactor

        // Feedback coefficient: one application per full delay-chain round-trip.
        // True RT60 (-60 dB) uses ln(1000) = 6.908; the previous -3.0 gave ~RT26
        // and made the decay knob's perceptual range very narrow.
        let feedbackTarget = exp(-6.908 * avgChainLength / (Float(decayS) * sr))

        // Input highpass (spring drivers roll off bass)
        let hpCoeff: Float = 0.98

        // Damping LP. `lpState += dampCoeff * (x - lpState)` is a one-pole lowpass:
        // a HIGHER coefficient passes MORE highs (brighter). The label says
        // 0=bright, 100=dark, so damping must DECREASE the coefficient as it rises.
        // The previous form `0.05 + damping*0.5` was inverted (tilt -10.9 dB at
        // damp 0 -> +5.9 dB at damp 1). Flip to `0.55 - damping*0.5`: damp 0 keeps
        // a wide-open ~bright tail, damp 1 clamps to a dark ~0.05 coefficient, and
        // the default 0.3 lands at ~0.40 (~1.5 kHz character).
        let dampCoeff = 0.55 - damping * 0.5

        // Tone: blend between dark and bright
        let toneCoeff: Float = 1 - exp(-2 * Float.pi * (500 + tone * 6000) / sr)

        // BOUNCE rotation coefficients (Rodrigues about the (1,1,1) axis).
        // bounce 0 -> theta 0 (identity), bounce 1 -> theta 2*pi/3.
        let theta = bounce * (2 * Float.pi / 3)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let rotDiagBase = (1 - cosT) / 3
        let rotCosScaled = cosT
        let rotOff = (1 - cosT) / 3
        let rotSin = sinT / Float(3).squareRoot()

        // Hoist per-sample Int() conversions to per-block (tension/sr change is rare).
        // RT-safe: no allocation in the sample loop -- springLengths is preallocated.
        // `tension` is the effective tension, so under TENSION modulation
        // springLengths are the glide targets and the slews chase them.
        let fresh = cachedTension == -1 || sampleRate != cachedSampleRate
        if tension != cachedTension || sampleRate != cachedSampleRate {
            // A TENSION turn (modulated or not) glides: the slews chase the
            // new lengths. Only a fresh start snaps (no history to glide through).
            let snap = fresh
            cachedTension = tension
            cachedSampleRate = sampleRate
            for s in 0..<3 {
                for j in 0..<4 {
                    let len = max(4, Int(Float(ReverbPrimes.springAllpassLengths[s][j]) * tensionScale * sr / 44100))
                    springLengths[s][j] = min(len, springBuffers[s][j].capacity - 1)
                    if snap { slews[s * 4 + j].reset(to: Float(springLengths[s][j])) }
                }
            }
        }
        let glide = off.tension != 0 || !slewsSettled()

        // A fresh start (or sample-rate change) has no earlier value to
        // glide from: the ramps start the block on its own values.
        if fresh {
            feedbackRamp.reset()
            toneRamp.reset()
            toneCoeffRamp.reset()
            driveRamp.reset()
            makeupRamp.reset()
        }
        let fbRamping = feedbackRamp.beginBlock(target: feedbackTarget, modulated: glide || off.decay != 0,
                                                frames: frameCount)
        let toneRamping = toneRamp.beginBlock(target: tone, modulated: off.tone != 0, frames: frameCount)
        // Result discarded: toneCoeffRamp moves in lockstep with toneRamp
        // (same `modulated` flag and frames), so `toneRamping` covers both.
        _ = toneCoeffRamp.beginBlock(target: toneCoeff, modulated: off.tone != 0, frames: frameCount)
        let makeup = Self.driveMakeup(drive)
        let driveRamping = driveRamp.beginBlock(target: drive, modulated: off.drive != 0, frames: frameCount)
        // Result discarded: makeupRamp moves in lockstep with driveRamp.
        _ = makeupRamp.beginBlock(target: makeup, modulated: off.drive != 0, frames: frameCount)

        // Per-block NaN guard: springState[0] is the representative feedback state.
        // Spring buffers also store NaN (NaN * g = NaN) -- clear them all on poison.
        if !springState[0].isFinite {
            for i in 0..<3 { springState[i] = 0 }
            for i in 0..<3 { lpState[i] = 0 }
            hpStateL = 0; hpStateR = 0
            toneStateL = 0; toneStateR = 0
            for s in 0..<3 {
                for j in 0..<4 { springBuffers[s][j].clear() }
            }
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Soft saturation (driver nonlinearity), then level makeup. The
            // old "do NOT divide by drive (d8615e5)" rule is overturned by A3
            // (2026-11-03): the makeup is level compensation measured at a
            // -12 dBFS input, so DRIVE changes grit, not level. It is exactly
            // 1 at the default DRIVE 1.2.
            let driveNow = driveRamping ? driveRamp.next() : drive
            let makeupNow = driveRamping ? makeupRamp.next() : makeup
            let saturated = tanh(monoIn * driveNow) * makeupNow

            // Input highpass
            hpStateL = hpCoeff * (hpStateL + saturated - hpStateR)
            hpStateR = saturated
            let hpOut = hpStateL

            // RT-safe: three scalars instead of per-sample [Float] array (no allocation).
            var out0: Float = 0
            var out1: Float = 0
            var out2: Float = 0

            let feedback = fbRamping ? feedbackRamp.next() : feedbackTarget

            // Spring 0
            var sig0 = hpOut + springState[0] * feedback
            for j in 0..<4 {
                let delayed = glide
                    ? springBuffers[0][j].readLinear(offset: slews[0 + j].next(toward: Float(springLengths[0][j]), maxStep: stageMaxStep))
                    : springBuffers[0][j].read(offset: springLengths[0][j])
                let apOut = delayed - sig0 * 0.7
                springBuffers[0][j].write(sig0 + apOut * 0.7)
                sig0 = apOut
            }
            lpState[0] += dampCoeff * (sig0 - lpState[0])
            out0 = lpState[0]

            // Spring 1
            var sig1 = hpOut + springState[1] * feedback
            for j in 0..<4 {
                let delayed = glide
                    ? springBuffers[1][j].readLinear(offset: slews[4 + j].next(toward: Float(springLengths[1][j]), maxStep: stageMaxStep))
                    : springBuffers[1][j].read(offset: springLengths[1][j])
                let apOut = delayed - sig1 * 0.7
                springBuffers[1][j].write(sig1 + apOut * 0.7)
                sig1 = apOut
            }
            lpState[1] += dampCoeff * (sig1 - lpState[1])
            out1 = lpState[1]

            // Spring 2
            var sig2 = hpOut + springState[2] * feedback
            for j in 0..<4 {
                let delayed = glide
                    ? springBuffers[2][j].readLinear(offset: slews[8 + j].next(toward: Float(springLengths[2][j]), maxStep: stageMaxStep))
                    : springBuffers[2][j].read(offset: springLengths[2][j])
                let apOut = delayed - sig2 * 0.7
                springBuffers[2][j].write(sig2 + apOut * 0.7)
                sig2 = apOut
            }
            lpState[2] += dampCoeff * (sig2 - lpState[2])
            out2 = lpState[2]

            // Cross-feedback between springs (mechanical coupling of the tank).
            //
            // The old mix `next*b + self*(1-b)` is a circulant whose rows sum to
            // 1, but two of its three eigenvalues are sN + bN*omega^k with
            // modulus down to 0.5 at b=0.5 -- those modes decayed twice as fast,
            // collapsing the mid-knob tail ~17 dB at 2 s. (Per-row L2 normalising
            // makes it worse: the DC eigenvalue then climbs to 1.41 and the loop
            // diverges.)
            //
            // Energy-preserving fix: rotate the 3-spring state vector about the
            // (1,1,1) axis by angle theta(bounce). Rodrigues' rotation about the
            // symmetric axis is an orthogonal circulant -- ALL eigenvalues have
            // unit modulus, so every mode decays only via `feedback`, making the
            // tail length bounce-invariant. bounce 0 -> identity (no coupling),
            // bounce 1 -> 120-degree rotation (full channel cycle).
            let rotDiag = rotCosScaled + rotDiagBase   // cosθ + (1-cosθ)/3
            let rotFwd = rotOff - rotSin               // (1-cosθ)/3 - sinθ/√3
            let rotBwd = rotOff + rotSin               // (1-cosθ)/3 + sinθ/√3
            springState[0] = out0 * rotDiag + out1 * rotFwd + out2 * rotBwd
            springState[1] = out1 * rotDiag + out2 * rotFwd + out0 * rotBwd
            springState[2] = out2 * rotDiag + out0 * rotFwd + out1 * rotBwd

            // Stereo: use all three springs. L = avg(spring0, spring1),
            // R = avg(spring1, spring2). Spring 1 intentionally shared --
            // real three-spring tanks have mechanical cross-coupling.
            let rawL = (out0 + out1) * 0.5
            let rawR = (out1 + out2) * 0.5

            // TONE: tilt the output between dark (lowpass) and bright (highpass).
            // toneCoeff is the one-pole lowpass coefficient at the TONE-mapped
            // cutoff. `lp` is the dark band; `raw - lp` is the bright band. tone=0
            // -> all lowpass (dark), tone=1 -> all highpass complement (bright),
            // with a midpoint that keeps roughly the full signal. Routed per
            // channel; previously TONE was computed but discarded (dead knob).
            let tilt = toneRamping ? toneRamp.next() : tone
            let tiltCoeff = toneRamping ? toneCoeffRamp.next() : toneCoeff
            toneStateL += tiltCoeff * (rawL - toneStateL)
            toneStateR += tiltCoeff * (rawR - toneStateR)
            let wetL = toneStateL * (1 - tilt) + (rawL - toneStateL) * tilt * 2
            let wetR = toneStateR * (1 - tilt) + (rawR - toneStateR) * tilt * 2

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + wetL * mixNow
            right[i] = dryR * (1 - mixNow) + wetR * mixNow
        }
        if mixRamping { mixRamp.land() }
        // Land the ramps exactly on this block's values.
        if fbRamping { feedbackRamp.land() }
        if toneRamping { toneRamp.land(); toneCoeffRamp.land() }
        if driveRamping { driveRamp.land(); makeupRamp.land() }
    }

    #if DEBUG
    /// TEST ONLY: the BOUNCE rotation coefficients (rotDiag, rotFwd,
    /// rotBwd) for `bounce`, computed with the same layout as `process`
    /// (cos and sin of one `theta` in one straight-line block, which LLVM
    /// fuses into one sincos call), for the C++ pin.
    static func rotationForTesting(bounce: Float) -> (diag: Float, fwd: Float, bwd: Float) {
        let theta = bounce * (2 * Float.pi / 3)
        let cosT = cos(theta)
        let sinT = sin(theta)
        let rotDiagBase = (1 - cosT) / 3
        let rotCosScaled = cosT
        let rotOff = (1 - cosT) / 3
        let rotSin = sinT / Float(3).squareRoot()
        return (rotCosScaled + rotDiagBase, rotOff - rotSin, rotOff + rotSin)
    }
    #endif

    /// TEST ONLY -- never call from `process` (it allocates when `out`
    /// grows). Appends, per allpass stage in `s * 4 + j` order, the slew's
    /// current length and the integer length the unmodulated path reads.
    func debugSlews(currents: inout [Float], targets: inout [Float]) {
        for s in 0..<3 {
            for j in 0..<4 {
                currents.append(slews[s * 4 + j].current)
                targets.append(Float(springLengths[s][j]))
            }
        }
    }

    /// True when every TENSION slew sits exactly on its current target.
    @inline(__always)
    private func slewsSettled() -> Bool {
        for s in 0..<3 {
            for j in 0..<4 where !slews[s * 4 + j].isSettled(at: Float(springLengths[s][j])) {
                return false
            }
        }
        return true
    }
}
