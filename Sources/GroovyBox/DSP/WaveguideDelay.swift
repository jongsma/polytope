import Foundation

// Waveguide network delay -- 4 coupled delay lines connected via lossless
// 2-port scattering junctions (Kelly-Lochbaum form).
//
// Resonant pitches are set by delay-line lengths (base frequency x preset
// ratio). Scattering junctions exchange energy between lines, creating the
// ringing, metallic, deeply resonant character. The ONLY energy sink is the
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
    // so the round-trip period equals sr/(freq*ratio).
    private var readOffsets: [Float] = [0, 0, 0, 0]

    // Per-line attenuation per round trip (computed from decay time).
    private var lineGains: [Float] = [1, 1, 1, 1]

    // High-frequency damping state per line (one-pole LP).
    // Models air absorption -- HF dies faster than LF in real resonators.
    private var hfState: [Float] = [0, 0, 0, 0]

    // DC-blocking highpass state per output channel.
    private var dcPrevIn: (Float, Float) = (0, 0)
    private var dcPrevOut: (Float, Float) = (0, 0)

    // Cache last preset/freq to skip the read-offset recompute. DECAY does NOT
    // cache-gate -- it only writes lineGains every block, never touches buffers.
    private var cachedPreset: Int = -1
    private var cachedFreq: Double = -1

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

    init(sampleRate: Int) {
        sampleRateF = Float(sampleRate)
        maxLength = sampleRate / 20  // supports down to 20 Hz
        // +2 capacity headroom so readLinear's idx0+1 tap never wraps past the
        // write head at the longest offset.
        lines = (0..<4).map { _ in CircularBuffer(capacity: max(4, sampleRate / 20 + 2)) }
    }

    func reset() {
        for i in 0..<4 { lines[i].clear() }
        hfState = [0, 0, 0, 0]
        dcPrevIn = (0, 0)
        dcPrevOut = (0, 0)
        cachedPreset = -1
        cachedFreq = -1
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
        let freq      = self.freqParam
        let preset    = self.preset
        let lossRaw   = self.lossRaw
        let impedance = self.impedance
        let drive     = self.drive
        let mix       = self.mix
        let sr        = Double(sampleRate)

        // dl_loss is interpreted as decay time. UI range 0.8..0.9999 maps
        // exponentially to 0.1..10 seconds: decay = 0.1 * 100^position.
        // (The UI surfaces this in seconds via DelaySection's displayLabel.)
        let position = (lossRaw - 0.8) / 0.1999
        let decay    = 0.1 * pow(100.0, position)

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
        if preset != cachedPreset || freq != cachedFreq {
            cachedPreset = preset
            cachedFreq = freq
            let ratios = WaveguideDelay.presetRatios[preset]
            for i in 0..<4 {
                // Round-trip period for resonance (freq*ratio) is sr/(freq*ratio).
                // Subtract the damper's phase delay so the TOTAL loop length lands
                // on the target period (fixes the integer-rounding detune: audit had
                // Fifth@1500 at -53 c, Unison collapsing to one bin >= 1 kHz).
                let period = Float(sr / (freq * ratios[i]))
                let offset = max(2.0, min(Float(maxLength), period - damperDelay))
                readOffsets[i] = offset
            }
        }

        // Per-line RT60 gain (the ONLY energy sink -- junction is lossless).
        // gain^(round_trips_in_decay) = 0.001 => gain = exp(-6.908*trip/decay),
        // trip = lineLength/sr. Recomputed every block so a DECAY drag retunes the
        // tail without ever clearing buffers.
        for i in 0..<4 {
            let trip = readOffsets[i] / sampleRateF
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
        //   reflects into itself). So IMPED is a pure coupling/tone control.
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
            hfState = [0, 0, 0, 0]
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
            let out0 = lines[0].readLinear(offset: readOffsets[0])
            let out1 = lines[1].readLinear(offset: readOffsets[1])
            let out2 = lines[2].readLinear(offset: readOffsets[2])
            let out3 = lines[3].readLinear(offset: readOffsets[3])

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

            left[i]  = dryL * (1 - mix) + clampedL * mix
            right[i] = dryR * (1 - mix) + clampedR * mix
        }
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
