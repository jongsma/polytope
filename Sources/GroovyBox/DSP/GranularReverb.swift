import Foundation
import Accelerate

class GranularReverb: ReverbEffect {
    let name = "Granular"

    private let maxVoices = 16
    private struct Grain {
        var active: Bool = false
        var readPosL: Float = 0
        var readPosR: Float = 0
        var phase: Float = 0  // 0..1 through the grain
        var length: Int = 0
        var pitchRatio: Float = 1
        var panL: Float = 0.707
        var panR: Float = 0.707
    }

    private var voices: [Grain]
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private var spawnCounter: Int = 0
    private var rng: UInt32 = 1

    // Feedback injection state (added into the input buffer next sample) and a
    // one-pole highpass in the loop to keep DC from accumulating.
    private var fbInjectL: Float = 0
    private var fbInjectR: Float = 0
    private var fbHpL: Float = 0
    private var fbHpR: Float = 0
    private var fbHpPrevL: Float = 0
    private var fbHpPrevR: Float = 0

    // Typed params
    private var sizeS: Double = 1.5
    private var density: Float = 0.6
    private var grainMs: Double = 120
    private var decayS: Double = 3.0
    private var pitchSemis: Double = 0
    private var spread: Float = 0.7
    private var mix: Float = 0.4

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    // Every target is continuous or stepped: grains in flight keep their
    // own read position, rate and length, so a parameter change only
    // shapes the grains spawned after it (no slews needed).
    private struct Offsets {
        var mix: Double = 0
        var decay: Double = 0
        var size: Double = 0
        var density: Double = 0
        var grain: Double = 0
        var pitch: Double = 0
        var spread: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Under DENSITY / DECAY modulation the density normalisation and the
    // feedback gain move every block; stepping them clicks, so they ramp
    // across the block instead (`BlockRamp`, which also ramps the block
    // after the offset returns to zero, and starts the first block after
    // init / reset on its own values).
    private var densityNormRamp = BlockRamp()
    private var feedbackRamp = BlockRamp()
    /// Test probe: a non-MIX ramp (density norm, feedback) ramped last block.
    var debugRampedTargets: Bool { densityNormRamp.lastBlockRamped || feedbackRamp.lastBlockRamped }

    init(sampleRate: Int) {
        voices = [Grain](repeating: Grain(), count: 16)
        let maxSamples = Int(Float(sampleRate) * 10.0) + 1
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
    }

    func reset() {
        // In place, so the array keeps its own storage (no allocation).
        for v in 0..<maxVoices { voices[v] = Grain() }
        bufferL.clear()
        bufferR.clear()
        spawnCounter = 0
        rng = 1
        fbInjectL = 0; fbInjectR = 0
        fbHpL = 0; fbHpR = 0
        fbHpPrevL = 0; fbHpPrevR = 0
        off = Offsets()
        mixRamp.reset()
        densityNormRamp.reset()
        feedbackRamp.reset()
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.rvMix]
        off.decay = mod[.rvDecay]
        off.size = mod[.rvSize]
        off.density = mod[.rvDensity]
        off.grain = mod[.rvGrain]
        off.pitch = mod[.rvPitch]
        off.spread = mod[.rvSpread]
    }

    // 0..1 uniform from the inline LCG, using the HIGH bits (rng >> 8). The low
    // bits of a linear congruential generator have a very short period; reading
    // bits 8..31 gives a far better-distributed sequence.
    private func nextRand() -> Float {
        rng = rng &* 1664525 &+ 1013904223
        return Float(rng >> 8) / Float(1 << 24)
    }

    func updateParams(_ params: [String: Double]) {
        sizeS      = max(0.1, min(4.0, params["rv_size"] ?? 1.5))
        density    = max(0.0, min(1.0, Float(params["rv_density"] ?? 0.6)))
        grainMs    = max(20.0, min(500.0, params["rv_grain"] ?? 120))
        decayS     = max(0.5, min(10.0, params["rv_decay"] ?? 3.0))
        pitchSemis = max(-12.0, min(12.0, params["rv_pitch"] ?? 0))
        spread     = max(0.0, min(1.0, Float(params["rv_spread"] ?? 0.7)))
        mix        = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.4)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let sizeS      = ModTarget.rvSize.modulated(self.sizeS, by: off.size, reverbType: 4)
        let density    = Float(ModTarget.rvDensity.modulated(Double(self.density), by: off.density, reverbType: 4))
        let grainMs    = ModTarget.rvGrain.modulated(self.grainMs, by: off.grain, reverbType: 4)
        let decayS     = ModTarget.rvDecay.modulated(self.decayS, by: off.decay, reverbType: 4)
        let pitchSemis = ModTarget.rvPitch.modulated(self.pitchSemis, by: off.pitch, reverbType: 4)
        let spread     = Float(ModTarget.rvSpread.modulated(Double(self.spread), by: off.spread, reverbType: 4))
        let mix        = Float(ModTarget.rvMix.modulated(Double(self.mix), by: off.mix, reverbType: 4))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)

        let sr = Float(sampleRate)
        let grainSamples = Int(Float(grainMs) * sr / 1000)
        let grainsActive = 1.0 + density * 7.0
        let spawnInterval = max(32, Int(Float(grainSamples) / grainsActive))
        let basePitchRatio = pow(2.0, Float(pitchSemis) / 12.0)
        // The write head advances at rate 1; a grain whose read offset shrinks
        // by `delta` per sample reads at absolute rate (1 + delta). For unison
        // (PITCH 0, ratio 1) the read must track the write head, i.e. delta = 0.
        // Hence the per-sample offset decrement is (ratio - 1), NOT ratio --
        // the old `-= ratio` made PITCH 0 an octave up and pitch-down impossible.
        let maxOffset = Float(min(bufferL.capacity - grainSamples - 4, Int(Float(sizeS) * sr)))

        // DENS loudness normalization: the scheduler runs ~grainsActive grains
        // at once, so summed amplitude grows ~sqrt(grainsActive). Divide it out
        // so DENS controls overlap/texture, not level (was +8.7 dB unnormalized).
        let densityNorm: Float = 1.0 / sqrt(grainsActive)

        // Real DECAY feedback. decayS -> a feedback gain bounded < 0.85 for
        // stability; the grain cloud is written back into the input buffer so
        // the tail length follows DECAY (was a static output trim only, tail
        // shape identical 0.5 vs 10 s). Off-pitch feedback now accumulates
        // correctly because the rate fix above lands grains on-pitch.
        let fb: Float = min(0.85, 0.2 + 0.65 * (Float(decayS) - 0.5) / 9.5)
        // One-pole highpass coefficient (~20 Hz) for the feedback loop.
        let hpCoeff: Float = 1 - 2 * Float.pi * 20 / sr

        let normRamp = densityNormRamp.beginBlock(target: densityNorm, modulated: off.density != 0,
                                                  frames: frameCount)
        let fbRamp = feedbackRamp.beginBlock(target: fb, modulated: off.decay != 0, frames: frameCount)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Inject the (HP-filtered) feedback from the previous sample.
            bufferL.write(dryL + fbInjectL)
            bufferR.write(dryR + fbInjectR)

            // Spawn new grain periodically
            spawnCounter += 1
            if spawnCounter >= spawnInterval {
                spawnCounter = 0
                var slot = 0
                for v in 0..<maxVoices {
                    if !voices[v].active {
                        slot = v
                        break
                    }
                }
                // SPRD: continuous offset scatter. offsetR is offsetL plus a
                // spread-scaled random deviation (was a binary all-or-nothing
                // switch -- full decorrelation at knob 0.02). At spread 0 both
                // channels share the same read tap (mono).
                let offsetL = nextRand() * maxOffset
                let scatter = spread * (nextRand() - 0.5) * maxOffset
                let offsetR = min(max(offsetL + scatter, 1), maxOffset)
                let pan = 0.5 + (nextRand() - 0.5) * spread

                // Per-grain pitch jitter: each grain gets its own shimmer offset
                // (was deterministic -- identical ratio for every grain despite
                // the "std deviation per grain" label). jitter is zero-centered
                // in [-1, 1] so the cloud spreads around the base ratio.
                let jitter = (nextRand() - 0.5) * 2
                let grainRatio = basePitchRatio * pow(2.0, Float(pitchSemis) * jitter * 0.04 / 12.0)

                voices[slot].active = true
                voices[slot].readPosL = offsetL
                voices[slot].readPosR = offsetR
                voices[slot].phase = 0
                voices[slot].length = grainSamples
                voices[slot].pitchRatio = grainRatio
                voices[slot].panL = sqrt(max(0, 1 - pan))
                voices[slot].panR = sqrt(max(0, pan))
            }

            // Accumulate grain output
            var wetL: Float = 0
            var wetR: Float = 0
            for v in 0..<maxVoices {
                guard voices[v].active else { continue }
                let phase = voices[v].phase
                let window = 0.5 - 0.5 * cos(2 * Float.pi * phase)
                let sampleL = bufferL.readLinear(offset: voices[v].readPosL)
                let sampleR = bufferR.readLinear(offset: voices[v].readPosR)
                wetL += sampleL * window * voices[v].panL
                wetR += sampleR * window * voices[v].panR
                // Absolute read rate is (1 + (ratio - 1)) = ratio; decrement the
                // offset by (ratio - 1) so PITCH 0 tracks the write head exactly.
                voices[v].readPosL -= voices[v].pitchRatio - 1
                voices[v].readPosR -= voices[v].pitchRatio - 1
                voices[v].phase += 1.0 / Float(voices[v].length)
                // Deactivate on window end OR when the read offset reaches the
                // write head (offset < 1) at either end -- a clamped grain would
                // otherwise freeze on the current sample and leak dry signal.
                if voices[v].phase >= 1 || voices[v].readPosL < 1 || voices[v].readPosR < 1 {
                    voices[v].active = false
                }
            }

            let norm = normRamp ? densityNormRamp.next() : densityNorm
            wetL *= norm
            wetR *= norm

            // Feedback path: HP-filter wet*fb and stash for the next sample's
            // buffer write. The HP (first-difference one-pole) blocks DC so the
            // loop cannot wind up a constant offset.
            let g = fbRamp ? feedbackRamp.next() : fb
            let fbL = wetL * g
            let fbR = wetR * g
            fbHpL = fbL - fbHpPrevL + hpCoeff * fbHpL
            fbHpR = fbR - fbHpPrevR + hpCoeff * fbHpR
            fbHpPrevL = fbL; fbHpPrevR = fbR
            fbInjectL = fbHpL
            fbInjectR = fbHpR

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + wetL * mixNow
            right[i] = dryR * (1 - mixNow) + wetR * mixNow
        }
        if mixRamping { mixRamp.land() }
        // Land the ramps exactly on this block's values.
        if normRamp { densityNormRamp.land() }
        if fbRamp { feedbackRamp.land() }

        // Per-block NaN guard on the feedback state (the only recirculating path).
        if !fbInjectL.isFinite || !fbInjectR.isFinite {
            fbInjectL = 0; fbInjectR = 0
            fbHpL = 0; fbHpR = 0
            fbHpPrevL = 0; fbHpPrevR = 0
            bufferL.clear(); bufferR.clear()
            for v in 0..<maxVoices { voices[v].active = false }
        }
    }

    #if DEBUG
    /// TEST ONLY -- never call from `process` (it allocates). The grain
    /// decisions alone (plan ruling 17): the LCG, the spawn counter and all
    /// 16 grains' active flags, read positions and phases, so the C++ port's
    /// scheduler can be compared without the audio.
    var debugGrainState: (rng: UInt32, spawnCounter: Int, active: [Bool], readL: [Float], readR: [Float],
                          phase: [Float]) {
        (rng, spawnCounter, voices.map(\.active), voices.map(\.readPosL), voices.map(\.readPosR),
         voices.map(\.phase))
    }
    #endif
}
