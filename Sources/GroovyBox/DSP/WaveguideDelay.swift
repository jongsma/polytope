import Foundation

// Waveguide network delay -- 4 coupled delay lines connected via lossless
// 2-port scattering junctions (Kelly-Lochbaum form).
//
// Resonant pitches are set by delay-line lengths. Junction J1 couples lines 0
// and 3, J2 couples lines 1 and 2; a coupled pair rings at its own lowest
// mode, not at either line's frequency. Each pair's line lengths are scaled
// (per block, from the current IMPED, see `pairRoot`) so its lowest mode
// lands on FREQ x the preset ratio of its first line (pair 0/3 on FREQ,
// pair 1/2 on FREQ x line 1's ratio; A4, 2026-11-03). Scattering junctions exchange
// energy between lines, creating the ringing, metallic, deeply resonant
// character. The ONLY energy sink is the
// per-line RT60 gain -- the junction is lossless at every impedance, so the
// DECAY knob controls tail length identically regardless of IMPED.
//
// Presets (ratio sets applied to base frequency):
//   0 = Unison:      [1.0, 1.003, 0.997, 1.006]      -- dense near-unison beating
//   1 = Fifth+Oct:   [1.0, 1.5, 2.0, 3.0]            -- harmonic series
//   2 = Metal:       [1.0, sqrt2, sqrt3, sqrt5]      -- inharmonic metallic
//   3 = Custom:      [1.0, 1.003, 1.5, 2.001]        -- detuned hybrid
//
// Params: dl_freq, dl_preset, dl_loss (decay time in seconds), dl_impedance,
//         dl_feedback (unused -- no UI knob; left dead per audit), dl_drive, dl_mix

class WaveguideDelay: DelayEffect {
    let name = "Waveguide"

    // 4 delay lines.
    private var lines: [CircularBuffer]
    // Fractional read offsets (samples). Compensated for the damper's phase delay
    // so the round-trip period equals sr*k/(freq*ratio), k the pair's root.
    private var readOffsets: [Float] = [Float](repeating: 0, count: 4)

    // Per-line attenuation per round trip (computed from decay time).
    private var lineGains: [Float] = [Float](repeating: 1, count: 4)
#if DEBUG
    /// Test-only: the DECAY time (s) the last block's gains used.
    fileprivate var lastDecaySeconds: Double = 0
#endif

    // High-frequency damping state per line (one-pole LP).
    // Models air absorption -- HF dies faster than LF in real resonators.
    private var hfState: [Float] = [Float](repeating: 0, count: 4)

    // DC-blocking highpass state per output channel.
    private var dcPrevIn: (Float, Float) = (0, 0)
    private var dcPrevOut: (Float, Float) = (0, 0)

    // Cache last preset/freq to skip the read-offset recompute. DECAY does NOT
    // cache-gate -- it only writes lineGains every block, never touches buffers.
    private var cachedPreset: Int = -1
    private var cachedFreq: Double = -1
    // IMPED moves the pairs' lowest modes, so it retunes the line lengths
    // too (-1: nothing cached yet).
    private var cachedImpedance: Float = -1
    // Line-length scale per pair (lines 0/3, lines 1/2): `pairRoot` of the
    // pair at the current IMPED, so the pair's lowest mode is FREQ x ratio.
    private var pairScale: (Double, Double) = (1, 1)

    private let maxLength: Int
    private let sampleRateF: Float

    private static let presetRatios: [[Double]] = [
        [1.0, 1.003, 0.997, 1.006],                                          // 0: Unison
        [1.0, 1.5, 2.0, 3.0],                                                // 1: Fifth+Oct
        [1.0, 1.4142135623730951, 1.7320508075688772, 2.23606797749979],     // 2: Metal (sqrt 1,2,3,5)
        // 3: Custom -- detuned hybrid. Distinct from Fifth: a near-unison pair
        //    (1.0/1.003) under a fifth-plus-octave (1.5/2.001). Audibly beats
        //    AND differs from preset 1. (Spec's len_1..len_4 custom-length params
        //    remain unimplemented -- documented in DELAY_EFFECTS.md / TODO.md.)
        [1.0, 1.003, 1.5, 2.001],
    ]

    // Typed params.
    private var freqParam: Double = 440.0
    private var preset: Int = 1
    private var lossRaw: Double = 0.93
    private var impedance: Float = 2.0
    private var drive: Float = 1.0
    private var mix: Float = 0.5

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var drive: Double = 0
        var impedance: Double = 0
        var loss: Double = 0
        var freq: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding read offsets for FREQ modulation, one per line. They chase
    // `readOffsets`, which follow the effective freq.
    private var slew0 = SlewedLength(0)
    private var slew1 = SlewedLength(0)
    private var slew2 = SlewedLength(0)
    private var slew3 = SlewedLength(0)

    init(sampleRate: Int) {
        sampleRateF = Float(sampleRate)
        maxLength = sampleRate / 20  // supports down to 20 Hz
        // +2 capacity headroom so readLinear's idx0+1 tap never wraps past the
        // write head at the longest offset.
        lines = (0..<4).map { _ in CircularBuffer(capacity: max(4, sampleRate / 20 + 2)) }
        // Initialise the lazy static table here (UI thread), not in the
        // first `process` on the audio thread.
        _ = Self.presetRatios.count
    }

    func reset() {
        for i in 0..<4 { lines[i].clear() }
        for i in 0..<4 { hfState[i] = 0 }
        dcPrevIn = (0, 0)
        dcPrevOut = (0, 0)
        cachedPreset = -1
        cachedFreq = -1
        cachedImpedance = -1
        off = Offsets()
        mixRamp.reset()
        slew0.reset(to: readOffsets[0])
        slew1.reset(to: readOffsets[1])
        slew2.reset(to: readOffsets[2])
        slew3.reset(to: readOffsets[3])
    }

    /// The lowest mode of a lossless coupled pair, as a fraction `x` of
    /// line A's frequency (mode = `x * fA`). Line A takes the junction's
    /// `+c` (line 0, line 1), line B takes `-c` (line 3, line 2). The modes
    /// satisfy `Z * tan(pi * x) + tan(pi * x * q) = 0` with `q = ratioA /
    /// ratioB`; at `Z = 1` (pure swap) the root is `1 / (1 + q)`, one loop
    /// through both lines. `f` is strictly increasing on `(lo, hi)`, from
    /// minus infinity to a positive value, so 50 bisections in `Double`
    /// find the root. No allocation; runs once per block at most.
    static func pairRoot(impedance: Double, ratioA: Double, ratioB: Double) -> Double {
        if abs(ratioB / ratioA - 1) < 1e-9 { return 0.5 }
        let q = ratioA / ratioB
        let lo = min(0.5, 0.5 / q)
        let hi = min(max(0.5, 0.5 / q), 1.0)
        var a = lo + 1e-12
        var b = hi - 1e-12
        for _ in 0..<50 {
            let m = (a + b) * 0.5
            let f = impedance * tan(Double.pi * m) + tan(Double.pi * m * q)
            if f < 0 { a = m } else { b = m }
        }
        return (a + b) * 0.5
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.dlMix]
        off.drive = mod[.dlDrive]
        off.impedance = mod[.dlImpedance]
        off.loss = mod[.dlLoss]
        off.freq = mod[.dlFreq]
    }

    func updateParams(_ params: [String: Double]) {
        freqParam = max(20.0, min(Double(sampleRateF) / 4.0, params["dl_freq"]      ?? 440.0))
        preset    = max(0, min(3, Int(params["dl_preset"]    ?? 1)))
        lossRaw   = max(0.8, min(0.9999, params["dl_loss"]   ?? 0.93))
        impedance = Float(max(1.0, params["dl_impedance"]    ?? 2.0))
        drive     = Float(max(0.1, params["dl_drive"]        ?? 1.0))
        mix       = Float(max(0, min(1, params["dl_mix"]     ?? 0.5)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let freq      = ModTarget.dlFreq.modulated(self.freqParam, by: off.freq, delayType: 5)
        let preset    = self.preset
        let lossRaw   = ModTarget.dlLoss.modulated(self.lossRaw, by: off.loss, delayType: 5)
        let impedance = Float(ModTarget.dlImpedance.modulated(Double(self.impedance), by: off.impedance, delayType: 5))
        let drive     = Float(ModTarget.dlDrive.modulated(Double(self.drive), by: off.drive, delayType: 5))
        let mix       = Float(ModTarget.dlMix.modulated(Double(self.mix), by: off.mix, delayType: 5))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)
        let sr        = Double(sampleRate)

        // dl_loss is interpreted as decay time. UI range 0.8..0.9999 maps
        // exponentially to 0.1..10 seconds: decay = 0.1 * 100^position.
        // (The UI surfaces this in seconds via DelaySection's displayLabel.)
        let position = (lossRaw - 0.8) / 0.1999
        let decay    = 0.1 * pow(100.0, position)
#if DEBUG
        lastDecaySeconds = decay
#endif

        // One-pole HF damper. 12 kHz cutoff: gentle enough that resonances below
        // ~5 kHz are barely tinted, but HF bleeds off over time. The damper adds
        // ~0.22 samples of phase delay across the audio band (near-constant:
        // measured 0.2208 at 220 Hz, 0.2144 at 2250 Hz -- see the read-offset
        // compensation below). a = 1 - exp(-2*pi*fc/sr).
        let hfCoeff: Float = 1 - exp(-2 * Float.pi * 12000 / sampleRateF)
        // Phase delay of the one-pole at DC = (1-a)/a. We compensate the read
        // offset by this so the loop period (offset + damper) hits sr/f exactly.
        let damperDelay = Float((1 - hfCoeff) / hfCoeff)

        // Recompute fractional read offsets when preset/freq changes.
        // NOTE: this does NOT clear the buffers (audit: the old clear killed the
        // tail mid-ring and stepped level on every FREQ/preset twitch). Keeping
        // the buffer contents and just moving the read offsets chirps the pitch
        // rather than dropping to silence -- a chirp beats a gap.
        //
        // FREQ / IMPED modulation: `freq` and `impedance` are the effective
        // values, so the targets move with the LFO and the slews below glide
        // the reads toward them.
        //
        // Read the changed flags before anything overwrites the caches.
        let presetChanged = preset != cachedPreset
        let impedanceChanged = impedance != cachedImpedance
        if presetChanged || freq != cachedFreq || impedanceChanged {
            // Snap only for an unmodulated knob turn (keeps the chirp exactly
            // as before); under modulation the glide carries the reads. A
            // fresh start (first block, or after reset) always snaps: the
            // lines hold no history to glide through.
            let fresh = cachedPreset == -1
            let unmod = off.freq == 0 && off.impedance == 0
            let snap0 = fresh || (unmod && slew0.isSettled(at: readOffsets[0]))
            let snap1 = fresh || (unmod && slew1.isSettled(at: readOffsets[1]))
            let snap2 = fresh || (unmod && slew2.isSettled(at: readOffsets[2]))
            let snap3 = fresh || (unmod && slew3.isSettled(at: readOffsets[3]))
            cachedPreset = preset
            cachedFreq = freq
            cachedImpedance = impedance
            let ratios = WaveguideDelay.presetRatios[preset]
            if presetChanged || impedanceChanged {
                let z = Double(impedance)
                pairScale.0 = Self.pairRoot(impedance: z, ratioA: ratios[0], ratioB: ratios[3])
                pairScale.1 = Self.pairRoot(impedance: z, ratioA: ratios[1], ratioB: ratios[2])
            }
            for i in 0..<4 {
                // Line i alone would ring at freq*ratio with period sr/(freq*ratio).
                // Scaled by its pair's root k, the pair's lowest mode lands on
                // FREQ x the ratio of the pair's first line (A4).
                // Subtract the damper's phase delay so the TOTAL loop length lands
                // on the target period (fixes the integer-rounding detune: audit had
                // Fifth@1500 at -53 c, Unison collapsing to one bin >= 1 kHz).
                let k = (i == 0 || i == 3) ? pairScale.0 : pairScale.1
                let period = Float(sr * k / (freq * ratios[i]))
                let offset = max(2.0, min(Float(maxLength), period - damperDelay))
                readOffsets[i] = offset
            }
            if snap0 { slew0.reset(to: readOffsets[0]) }
            if snap1 { slew1.reset(to: readOffsets[1]) }
            if snap2 { slew2.reset(to: readOffsets[2]) }
            if snap3 { slew3.reset(to: readOffsets[3]) }
        }
        let t0 = readOffsets[0], t1 = readOffsets[1], t2 = readOffsets[2], t3 = readOffsets[3]
        let glide = off.freq != 0 || off.impedance != 0
            || !slew0.isSettled(at: t0) || !slew1.isSettled(at: t1)
            || !slew2.isSettled(at: t2) || !slew3.isSettled(at: t3)
        if !glide {
            slew0.reset(to: t0); slew1.reset(to: t1)
            slew2.reset(to: t2); slew3.reset(to: t3)
        }

        // Per-line RT60 gain (the ONLY energy sink -- junction is lossless).
        // gain^(round_trips_in_decay) = 0.001 => gain = exp(-6.908*trip/decay),
        // trip = lineLength/sr. Recomputed every block so a DECAY drag retunes the
        // tail without ever clearing buffers.
        // A13: the gains follow the slewed reads, at their block-start
        // position (no per-sample exp). Settled, each slew sits on its
        // target, so the unmodulated gains are unchanged.
        let slewed = (slew0.current, slew1.current, slew2.current, slew3.current)
        for i in 0..<4 {
            let len = i == 0 ? slewed.0 : (i == 1 ? slewed.1 : (i == 2 ? slewed.2 : slewed.3))
            let trip = len / sampleRateF
            lineGains[i] = exp(-6.908 * trip / Float(decay))
        }

        // Lossless 2-port scattering junction (energy-conserving Kelly-Lochbaum).
        //
        //   Reflection coefficient from the impedance ratio:  r = (Z-1)/(Z+1).
        //   Junction matrix for waves (a, b) meeting at the port:
        //       [ c  s ]   with c = r,  s = sqrt(1 - r^2)
        //       [ s -c ]
        //   This matrix is ORTHOGONAL (M^T M = I), so out0^2 + out1^2 ==
        //   in0^2 + in1^2 for ANY impedance -- no energy created or destroyed.
        //   (The spec's pressure-wave form [[r,1-r],[1+r,-r]] is NOT L2-orthogonal:
        //   at Z=4 it nearly triples energy; the old M = I - r*J form LOST energy,
        //   collapsing T60 to ~0.12 s at default IMPED regardless of DECAY. This
        //   reflection form fixes both: DECAY now sets the tail at any impedance.)
        //   At Z=1 -> r=0 -> c=0,s=1 -> pure swap (lossless crossover, the spec's
        //   stated z=1 behavior). At large Z -> r->1 -> near-identity (each line
        //   reflects into itself).
        //   A pair's modes (line A on +c at fA, line B on -c at fB, lossless)
        //   solve Z*tan(pi*f/fA) + tan(pi*f/fB) = 0; at Z=1 the lowest is
        //   1/(1/fA + 1/fB), one loop through both lines. IMPED moves that
        //   mode, so the line lengths above are retuned from it (`pairRoot`)
        //   and the pair keeps ringing at FREQ x ratio at every IMPED.
        let r = (impedance - 1.0) / (impedance + 1.0)
        let c = r
        let s = sqrt(max(0, 1 - r * r))

        // DC-block coefficient (high-pass pole near DC).
        let dcCoeff: Float = 0.9995

        // Input injection gain. 2.0 -- recalibrated, not the audit's hot stack.
        // The old +3 dB came from inputGain 2.0 STACKED with a 4-line *0.5 sum and
        // a bogus *1.4 makeup. The rebuild drops the 1.4, taps only 2 lines per
        // channel ((out0+out1)*0.5), and normalizes drive by /drive. With those,
        // inputGain 2.0 lands wet at -9.2 dB vs dry -9.0 dB on a 0.5-amp 220 Hz
        // sine (measured) -- wet ~= dry at mix 1 / drive 1 defaults.
        let inputGain: Float = 2.0

        // Drive normalization (the d8615e5 "normalize before saturate" invariant):
        // tanhApprox(x*drive)/drive. The slope of tanh(x*drive) at x=0 is `drive`,
        // so dividing by `drive` makes the small-signal gain ~1 at every knob
        // position -- drive shapes CHARACTER, not volume. Measured wet-RMS span
        // across drive 0.5..3.0 with this: ~1.7 dB (audit red: 7.2 dB rising; the
        // old 1.4 "makeup keeps level consistent" comment was false). Hoisted out
        // of the loop.
        let driveNorm: Float = 1.0 / drive

        // In-loop soft-clamp ceiling, mirroring the benchmark WaveguideEngine's
        // +-0.95 limiter. This is a DORMANT safety net, not the termination
        // mechanism: the orthogonal junction has unit spectral norm (energy-
        // neutral) and every lineGain is strictly < 1, so the loop is already a
        // strict contraction -- it rings out on its own at any impedance/decay.
        // The clamp only bounds peak internal excursion during hard excitation
        // (and catches a hypothetical denormal/transient blow-up); it never fires
        // in steady state. +-4.0 (vs the synth's 0.95) leaves headroom for the
        // resonant peaks. (The audit's ">10 s squeal" was the OLD M = I - r*J
        // junction, which was NOT energy-neutral; this rebuild fixes that at the
        // junction, so the clamp is no longer doing load-bearing work.)
        let loopCeil: Float = 4.0

        // Per-block finite guard (RT-safe NaN recovery): if any feedback state has
        // gone non-finite, flush every line and filter state to zero.
        if !hfState[0].isFinite || !hfState[1].isFinite ||
           !hfState[2].isFinite || !hfState[3].isFinite {
            for i in 0..<4 { lines[i].clear() }
            for i in 0..<4 { hfState[i] = 0 }
            dcPrevIn = (0, 0)
            dcPrevOut = (0, 0)
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let inputL = dryL * inputGain
            let inputR = dryR * inputGain

            // Read outputs from each line at its fractional offset (linear interp
            // -- fixes integer-length detune).
            // While FREQ glides, each read offset chases its target.
            let out0: Float, out1: Float, out2: Float, out3: Float
            if glide {
                out0 = lines[0].readLinear(offset: slew0.next(toward: t0))
                out1 = lines[1].readLinear(offset: slew1.next(toward: t1))
                out2 = lines[2].readLinear(offset: slew2.next(toward: t2))
                out3 = lines[3].readLinear(offset: slew3.next(toward: t3))
            } else {
                out0 = lines[0].readLinear(offset: readOffsets[0])
                out1 = lines[1].readLinear(offset: readOffsets[1])
                out2 = lines[2].readLinear(offset: readOffsets[2])
                out3 = lines[3].readLinear(offset: readOffsets[3])
            }

            // Lossless scattering. J1 couples lines 0<->3, J2 couples lines 1<->2.
            //   out_a = c*a + s*b ; out_b = s*a - c*b  (orthogonal, energy-exact).
            let scat0 = c * out0 + s * out3
            let scat3 = s * out0 - c * out3
            let scat1 = c * out1 + s * out2
            let scat2 = s * out1 - c * out2

            // Inject input. L hits lines 0+1, R hits lines 2+3 -- distinct L/R
            // injection so the wet tail is genuinely stereo (L taps 0+1, R taps 2+3).
            let feed0 = scat0 + inputL
            let feed1 = scat1 + inputL
            let feed2 = scat2 + inputR
            let feed3 = scat3 + inputR

            // One-pole HF damper then per-line RT60 attenuation.
            hfState[0] += hfCoeff * (feed0 - hfState[0])
            hfState[1] += hfCoeff * (feed1 - hfState[1])
            hfState[2] += hfCoeff * (feed2 - hfState[2])
            hfState[3] += hfCoeff * (feed3 - hfState[3])
            var lp0 = hfState[0] * lineGains[0]
            var lp1 = hfState[1] * lineGains[1]
            var lp2 = hfState[2] * lineGains[2]
            var lp3 = hfState[3] * lineGains[3]

            // In-loop soft clamp -- dormant safety net (see loopCeil note above).
            // Termination is guaranteed by lineGain < 1, not by this clamp.
            lp0 = max(-loopCeil, min(loopCeil, lp0))
            lp1 = max(-loopCeil, min(loopCeil, lp1))
            lp2 = max(-loopCeil, min(loopCeil, lp2))
            lp3 = max(-loopCeil, min(loopCeil, lp3))

            lines[0].write(lp0)
            lines[1].write(lp1)
            lines[2].write(lp2)
            lines[3].write(lp3)

            // Stereo wet: L from lines 0+1, R from lines 2+3. Each pair summed and
            // halved keeps a single-line resonance near unity. Drive is a character
            // control via normalized tanh (level-flat across the knob).
            let wetL = (out0 + out1) * 0.5
            let wetR = (out2 + out3) * 0.5
            let drivenL = tanhApprox(wetL * drive) * driveNorm
            let drivenR = tanhApprox(wetR * drive) * driveNorm

            // DC-blocking highpass per channel.
            let rawOutL = drivenL - dcPrevIn.0 + dcCoeff * dcPrevOut.0
            let rawOutR = drivenR - dcPrevIn.1 + dcCoeff * dcPrevOut.1
            dcPrevIn = (drivenL, drivenR)
            dcPrevOut = (rawOutL, rawOutR)

            // Output safety clamp.
            let clampedL = max(-2.0, min(2.0, rawOutL))
            let clampedR = max(-2.0, min(2.0, rawOutR))

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i]  = dryL * (1 - mixNow) + clampedL * mixNow
            right[i] = dryR * (1 - mixNow) + clampedR * mixNow
        }
        if mixRamping { mixRamp.land() }
    }

    // Pade approximant for tanh -- fast and safe for any float input.
    @inline(__always)
    private func tanhApprox(_ x: Float) -> Float {
        if x > 3 { return 1 }
        if x < -3 { return -1 }
        let x2 = x * x
        return x * (27 + x2) / (27 + 9 * x2)
    }
}

extension WaveguideDelay {
    /// One period of the resonator loop.
    var longestDelaySamples: Int { Int(Float(Const.sampleRate) / Float(freqParam)) }
}

#if DEBUG
extension WaveguideDelay {
    /// Test-only: the per-line gains of the last block (A13).
    func debugLineGains() -> [Float] { Array(lineGains) }
    /// Test-only: the DECAY time (s) of the last block (`dl_loss` mapped).
    func debugDecaySeconds() -> Double { lastDecaySeconds }
    /// Test-only: the four read slews' current lengths.
    func debugSlewCurrents() -> [Float] { [slew0.current, slew1.current, slew2.current, slew3.current] }
}
#endif
