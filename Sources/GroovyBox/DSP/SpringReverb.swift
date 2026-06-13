import Foundation
import Accelerate

class SpringReverb: ReverbEffect {
    let name = "Spring"

    // 3 springs, 4 allpass stages each
    private var springBuffers: [[CircularBuffer]]
    // Pre-computed allpass lengths per spring per stage (hoisted from per-sample Int conversion).
    // Recomputed per-block when tension or sampleRate changes.
    private var springLengths: [[Int]] = Array(repeating: Array(repeating: 0, count: 4), count: 3)
    private var cachedTension: Float = -1
    private var cachedSampleRate: Int = 0
    // Feedback state per spring
    private var springState: [Float] = [0, 0, 0]
    // Input HP state
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    // Damping LP state per spring
    private var lpState: [Float] = [0, 0, 0]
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

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        springBuffers = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { len in
                CircularBuffer(capacity: Int(Float(len) * sr / 44100) * 3 + 4)
            }
        }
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
        let tension = self.tension
        let decayS = self.decayS
        let bounce = self.bounce
        let tone = self.tone
        let damping = self.damping
        let drive = self.drive
        let mix = self.mix

        let sr = Float(sampleRate)

        // Tension scales allpass offsets (longer = lower pitch)
        let tensionScale = 0.5 + tension * 1.5

        // Sum of raw allpass delay-line lengths per spring (the geometric loop).
        let rawChainLength: Float = ReverbPrimes.springAllpassLengths.map { lengths in
            lengths.map { Float($0) }.reduce(0, +)
        }.reduce(0, +) / 3.0 * tensionScale * sr / 44100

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
        let avgChainLength = rawChainLength * groupDelayFactor

        // Feedback coefficient: one application per full delay-chain round-trip.
        // True RT60 (-60 dB) uses ln(1000) = 6.908; the previous -3.0 gave ~RT26
        // and made the decay knob's perceptual range very narrow.
        let feedback = exp(-6.908 * avgChainLength / (Float(decayS) * sr))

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
        if tension != cachedTension || sampleRate != cachedSampleRate {
            cachedTension = tension
            cachedSampleRate = sampleRate
            for s in 0..<3 {
                for j in 0..<4 {
                    let len = max(4, Int(Float(ReverbPrimes.springAllpassLengths[s][j]) * tensionScale * sr / 44100))
                    springLengths[s][j] = min(len, springBuffers[s][j].capacity - 1)
                }
            }
        }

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

            // Soft saturation (driver nonlinearity). Drive is character, not
            // volume -- do NOT divide by drive afterwards (see d8615e5).
            let saturated = tanh(monoIn * drive)

            // Input highpass
            hpStateL = hpCoeff * (hpStateL + saturated - hpStateR)
            hpStateR = saturated
            let hpOut = hpStateL

            // RT-safe: three scalars instead of per-sample [Float] array (no allocation).
            var out0: Float = 0
            var out1: Float = 0
            var out2: Float = 0

            // Spring 0
            var sig0 = hpOut + springState[0] * feedback
            for j in 0..<4 {
                let delayed = springBuffers[0][j].read(offset: springLengths[0][j])
                let apOut = delayed - sig0 * 0.7
                springBuffers[0][j].write(sig0 + apOut * 0.7)
                sig0 = apOut
            }
            lpState[0] += dampCoeff * (sig0 - lpState[0])
            out0 = lpState[0]

            // Spring 1
            var sig1 = hpOut + springState[1] * feedback
            for j in 0..<4 {
                let delayed = springBuffers[1][j].read(offset: springLengths[1][j])
                let apOut = delayed - sig1 * 0.7
                springBuffers[1][j].write(sig1 + apOut * 0.7)
                sig1 = apOut
            }
            lpState[1] += dampCoeff * (sig1 - lpState[1])
            out1 = lpState[1]

            // Spring 2
            var sig2 = hpOut + springState[2] * feedback
            for j in 0..<4 {
                let delayed = springBuffers[2][j].read(offset: springLengths[2][j])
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
            toneStateL += toneCoeff * (rawL - toneStateL)
            toneStateR += toneCoeff * (rawR - toneStateR)
            let wetL = toneStateL * (1 - tone) + (rawL - toneStateL) * tone * 2
            let wetR = toneStateR * (1 - tone) + (rawR - toneStateR) * tone * 2

            left[i] = dryL * (1 - mix) + wetL * mix
            right[i] = dryR * (1 - mix) + wetR * mix
        }
    }
}
