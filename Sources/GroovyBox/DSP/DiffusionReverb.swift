import Foundation
import Accelerate

class DiffusionReverb: ReverbEffect {
    let name = "Diffusion"

    // 4 parallel comb filters + 2 series allpass
    private var combs: [CircularBuffer]
    private var combStates: [Float] = [Float](repeating: 0, count: 4)
    private var allpasses: [CircularBuffer]
    private var cachedSize: Double = -1
    private var combLengths: [Int] = [Int](repeating: 0, count: 4)
    private var allpassLengths: [Int] = [Int](repeating: 0, count: 2)

    // Stereo decorrelation allpass (mono-compatible side signal). The wet base
    // is mono; L = wet + d, R = wet - d where d is a decorrelated, allpass-
    // diffused version of the comb-pair difference. (L+R)/2 == wet exactly, so
    // the output is perfectly mono-compatible while L/R decorrelate.
    private var decorrAllpass: CircularBuffer
    private var decorrLength: Int = 0

    // Filters (per channel so L and R get independent tone smoothing).
    private var hpStateL: Float = 0
    private var lpStateL: Float = 0
    private var hpStateR: Float = 0
    private var lpStateR: Float = 0

    // Per-comb modulation phase accumulators.
    //
    // Using a SINGLE shared phase gave identical modOffset to all 4 combs --
    // every comb pitched the same way at the same instant, producing periodic
    // beating and limiting the decorrelation gain per unit MOD depth.
    //
    // Four independent accumulators staggered by 0.25 cycle (90 deg) ensure
    // each comb moves through a different point in the LFO cycle at all times.
    // At 0.3 Hz the quarter-cycle stagger equals ~0.83 s, so consecutive combs
    // are never in phase. This maximises decorrelation per unit MOD depth and
    // suppresses the shared-phase periodic beat.
    //
    // Start offsets: [0, 0.25, 0.5, 0.75] (uniformly spaced quadrants).
    // These are incommensurate with each other mod 1, so no two combs re-align
    // within a full LFO period.
    private var modPhases: [Float] = (0..<4).map { Float($0) * 0.25 }

    private let maxCombLen: Int
    private let maxAllpassLen: Int

    // RT-safe: combGains stored as instance field, recomputed when size/decay/sr change.
    // This eliminates the per-block [Float] allocation that existed before.
    private var combGains: [Float] = [Float](repeating: 0, count: 4)
    private var cachedDecayS: Double = -1
    private var cachedSampleRate: Int = 0

    // Typed params
    private var size: Double = 1.0
    private var decayS: Double = 1.5
    private var diffusion: Float = 0.7
    private var damping: Float = 0.4
    private var mod: Float = 0.2
    private var lowCut: Double = 80
    private var highCut: Double = 10000
    private var mix: Float = 0.3

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var decay: Double = 0
        var diffusion: Double = 0
        var damping: Double = 0
        var mod: Double = 0
        var lowCut: Double = 0
        var highCut: Double = 0
        var size: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding read positions for SIZE modulation; they chase
    // `combLengths`, `allpassLengths` and `decorrLength`.
    private var combSlews = [SlewedLength](repeating: SlewedLength(0), count: 4)
    private var allpassSlews = [SlewedLength](repeating: SlewedLength(0), count: 2)
    private var decorrSlew = SlewedLength(0)

    // Under SIZE / DECAY modulation `combGains` move every block. Stepping
    // them writes a small step into the feedback that surfaces later as a
    // click, so they ramp across the block instead: `rampGains` holds the
    // gains in use, `gainStep` the per-sample increment. `gainRampLast`
    // remembers that the previous block ramped, so the return to the base
    // gains ramps too.
    private var rampGains = [Float](repeating: 0, count: 4)
    private var gainStep = [Float](repeating: 0, count: 4)
    private var gainRampLast = false

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        maxCombLen = Int(Float(2251) * 2.0 * sr / 44100) + 16
        maxAllpassLen = Int(Float(389) * 2.0 * sr / 44100) + 16
        let maxComb = maxCombLen
        let maxAp = maxAllpassLen
        combs = (0..<4).map { _ in CircularBuffer(capacity: maxComb) }
        allpasses = (0..<2).map { _ in CircularBuffer(capacity: maxAp) }
        // Decorrelation allpass: a prime length distinct from the diffusion
        // allpasses (241) so it adds independent phase to the side signal.
        decorrAllpass = CircularBuffer(capacity: Int(Float(241) * 2.0 * sr / 44100) + 16)
    }

    /// A new snap epoch (Play, a load): the next block starts on the set
    /// lengths (knob length glide, ruling 14). Only the fresh-start sentinels.
    func markFresh() {
        cachedSize = -1
    }

    func reset() {
        for i in 0..<4 { combs[i].clear() }
        for i in 0..<2 { allpasses[i].clear() }
        for i in 0..<4 { combStates[i] = 0 }
        decorrAllpass.clear()
        hpStateL = 0
        lpStateL = 0
        hpStateR = 0
        lpStateR = 0
        // Reset per-comb phases to their initial staggered offsets so the
        // decorrelation pattern restarts consistently after bypass/re-enable.
        // In place: a literal would be static read-only storage, copied
        // (allocated) by the next write on the audio thread.
        for i in 0..<4 { modPhases[i] = Float(i) * 0.25 }
        cachedSize = -1
        cachedDecayS = -1
        cachedSampleRate = 0
        off = Offsets()
        mixRamp.reset()
        gainRampLast = false
        // cachedSize == -1 makes the next process() snap every slew.
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.rvMix]
        off.decay = mod[.rvDecay]
        off.diffusion = mod[.rvDiffusion]
        off.damping = mod[.rvDamping]
        off.mod = mod[.rvMod]
        off.lowCut = mod[.rvLowCut]
        off.highCut = mod[.rvHighCut]
        off.size = mod[.rvSize]
    }

    func updateParams(_ params: [String: Double]) {
        size      = max(0.2, min(2.0, params["rv_size"] ?? 1.0))
        decayS    = max(0.3, min(8.0, params["rv_decay"] ?? 1.5))
        diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.7)))
        damping   = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.4)))
        mod       = max(0.0, min(1.0, Float(params["rv_mod"] ?? 0.2)))
        lowCut    = max(20.0, min(500.0, params["rv_low_cut"] ?? 80))
        highCut   = max(1000.0, min(20000.0, params["rv_high_cut"] ?? 10000))
        mix       = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let size      = ModTarget.rvSize.modulated(self.size, by: off.size, reverbType: 3)
        let decayS    = ModTarget.rvDecay.modulated(self.decayS, by: off.decay, reverbType: 3)
        let diffusion = Float(ModTarget.rvDiffusion.modulated(Double(self.diffusion), by: off.diffusion, reverbType: 3))
        let damping   = Float(ModTarget.rvDamping.modulated(Double(self.damping), by: off.damping, reverbType: 3))
        let mod       = Float(ModTarget.rvMod.modulated(Double(self.mod), by: off.mod, reverbType: 3))
        let lowCut    = ModTarget.rvLowCut.modulated(self.lowCut, by: off.lowCut, reverbType: 3)
        let highCut   = ModTarget.rvHighCut.modulated(self.highCut, by: off.highCut, reverbType: 3)
        let mix       = Float(ModTarget.rvMix.modulated(Double(self.mix), by: off.mix, reverbType: 3))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)

        let sr = Float(sampleRate)

        // Recompute lengths and gains when size, decay, or sampleRate changes.
        // combGains is stored as an instance field to eliminate the per-block
        // [Float] allocation that existed in the original per-block computation.
        //
        // SIZE modulation: `size` is the effective size, so the lengths are
        // the glide targets and the slews below chase them.
        // A sample-rate change counts as a fresh start (A14): every slew and
        // gain ramp snaps to the new lengths.
        let srChanged = sampleRate != cachedSampleRate
        if size != cachedSize || decayS != cachedDecayS || srChanged {
            // A SIZE turn (modulated or not) glides: the slews below chase the
            // new lengths. Only a fresh start snaps (no history to glide through).
            let fresh = cachedSize == -1 || srChanged
            let snap = fresh
            cachedSize = size
            cachedDecayS = decayS
            cachedSampleRate = sampleRate
            for i in 0..<4 {
                combLengths[i] = min(maxCombLen - 1,
                    Int(Float(ReverbPrimes.diffusionCombLengths[i]) * Float(size) * sr / 44100))
                let delayS = Float(combLengths[i]) / sr
                combGains[i] = exp(-6.908 * delayS / Float(decayS))
            }
            for i in 0..<2 {
                allpassLengths[i] = min(maxAllpassLen - 1,
                    Int(Float(ReverbPrimes.diffusionAllpassLengths[i]) * Float(size) * sr / 44100))
            }
            decorrLength = min(decorrAllpass.capacity - 1,
                Int(Float(241) * Float(size) * sr / 44100))
            if snap {
                for c in 0..<4 { combSlews[c].reset(to: Float(combLengths[c])) }
                for a in 0..<2 { allpassSlews[a].reset(to: Float(allpassLengths[a])) }
                decorrSlew.reset(to: Float(decorrLength))
            }
            if fresh {
                for c in 0..<4 { rampGains[c] = combGains[c] }
            }
        }
        let sizeGlide = off.size != 0 || !sizeSlewsSettled()
        let gainsModulated = sizeGlide || off.decay != 0
        let gainRamp = gainsModulated || gainRampLast
        gainRampLast = gainsModulated
        let invFrames = 1 / Float(max(1, frameCount))
        for c in 0..<4 {
            if gainRamp { gainStep[c] = (combGains[c] - rampGains[c]) * invFrames }
            else { rampGains[c] = combGains[c] }
        }

        // Damping: lowpass coefficient applied inside feedback path
        let dampCoeff = 0.1 + damping * 0.7

        // Filter coefficients
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(Float(highCut), sr * 0.45) / sr)

        // Allpass diffusion gain
        let apGain = diffusion * 0.6

        // Modulation: slow LFO that adds a per-comb delay offset.
        // Each comb has its own phase accumulator (staggered by 0.25 cycle)
        // so the four read-length offsets are independent at all times.
        // At MOD=0 all offsets are zero regardless of phase (modDepth=0),
        // so the MOD=0 path is unchanged.
        let modRate: Float = 0.3          // LFO rate: 0.3 Hz (slow chorusing)
        let modInc = modRate / sr         // per-sample phase increment
        let modDepth = mod * 4            // max modulation: +-4 samples at MOD=1

        // Per-block NaN guard: combStates[0] is the representative feedback state.
        // If poisoned, flush all states and delay buffers so recovery can happen.
        if !combStates[0].isFinite {
            for i in 0..<4 { combStates[i] = 0 }
            for c in 0..<4 { combs[c].clear() }
            for a in 0..<2 { allpasses[a].clear() }
            decorrAllpass.clear()
            hpStateL = 0; lpStateL = 0
            hpStateR = 0; lpStateR = 0
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Parallel combs. Accumulate the sum (mono wet base) and the
            // cross-pair difference (combs 0+2 vs 1+3) as a decorrelation source.
            // Each comb advances its own phase and computes its own modOffset.
            var combOut: Float = 0
            var combDiff: Float = 0
            for c in 0..<4 {
                modPhases[c] += modInc
                if modPhases[c] >= 1 { modPhases[c] -= 1 }
                let modOffset = Int(sin(2 * Float.pi * modPhases[c]) * modDepth)
                let delayed: Float
                if sizeGlide {
                    // Gliding length plus the MOD LFO's (integer) offset.
                    let len = combSlews[c].next(toward: Float(combLengths[c]))
                    delayed = combs[c].readLinear(offset: max(1, len + Float(modOffset)))
                } else {
                    let readPos = max(1, combLengths[c] + modOffset)
                    delayed = combs[c].read(offset: readPos)
                }
                combStates[c] = dampCoeff * combStates[c] + (1 - dampCoeff) * delayed
                let filtered = combStates[c]
                if gainRamp {
                    rampGains[c] += gainStep[c]
                    combs[c].write(monoIn + filtered * rampGains[c])
                } else {
                    combs[c].write(monoIn + filtered * combGains[c])
                }
                combOut += filtered
                combDiff += (c == 0 || c == 2) ? filtered : -filtered
            }
            combOut *= 0.25
            combDiff *= 0.25

            // Series allpass stages (mono diffusion)
            var apSig = combOut
            for a in 0..<2 {
                let delayed = sizeGlide
                    ? allpasses[a].readLinear(offset: allpassSlews[a].next(toward: Float(allpassLengths[a])))
                    : allpasses[a].read(offset: allpassLengths[a])
                let apIn = apSig + delayed * apGain
                allpasses[a].write(apIn)
                apSig = delayed - apIn * apGain
            }

            // Decorrelation allpass on the side signal -> independent phase.
            let dDelayed = sizeGlide
                ? decorrAllpass.readLinear(offset: max(1, decorrSlew.next(toward: Float(decorrLength))))
                : decorrAllpass.read(offset: max(1, decorrLength))
            let dIn = combDiff + dDelayed * apGain
            decorrAllpass.write(dIn)
            let side = dDelayed - dIn * apGain

            // Wet makeup. Audit measured Diffusion wet -10 dB vs FDN -4.8 dB
            // (5 dB quieter) because the 0.25 comb-sum normalization plus the
            // two allpass stages lose level. x1.8 brings the wet-only RMS within
            // +-3 dB of FDN/Plate on a noise probe.
            let makeup: Float = 1.8

            // L = wet + side, R = wet - side. (L+R)/2 == wet so the mix stays
            // mono-compatible while L/R decorrelate.
            let wetMonoL = (apSig + side * 0.6) * makeup
            let wetMonoR = (apSig - side * 0.6) * makeup

            // Independent high/low cut per channel.
            hpStateL += hpCoeff * (wetMonoL - hpStateL)
            let hpOutL = wetMonoL - hpStateL
            lpStateL += lpCoeff * (hpOutL - lpStateL)

            hpStateR += hpCoeff * (wetMonoR - hpStateR)
            let hpOutR = wetMonoR - hpStateR
            lpStateR += lpCoeff * (hpOutR - lpStateR)

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + lpStateL * mixNow
            right[i] = dryR * (1 - mixNow) + lpStateR * mixNow
        }
        if mixRamping { mixRamp.land() }
        // Land the ramp exactly on this block's gains.
        if gainRamp {
            for c in 0..<4 { rampGains[c] = combGains[c] }
        }
    }

    /// TEST ONLY -- never call from `process` (it allocates when `out`
    /// grows). Appends, per glided read, the slew's current length and
    /// the integer length the unmodulated path reads, in the order
    /// combs 0-3, allpasses 0-1, decorrelator.
    func debugSlews(currents: inout [Float], targets: inout [Float]) {
        for c in 0..<4 { currents.append(combSlews[c].current); targets.append(Float(combLengths[c])) }
        for a in 0..<2 { currents.append(allpassSlews[a].current); targets.append(Float(allpassLengths[a])) }
        currents.append(decorrSlew.current); targets.append(Float(decorrLength))
    }

    /// True when every SIZE slew sits exactly on its current target.
    @inline(__always)
    private func sizeSlewsSettled() -> Bool {
        for c in 0..<4 where !combSlews[c].isSettled(at: Float(combLengths[c])) { return false }
        for a in 0..<2 where !allpassSlews[a].isSettled(at: Float(allpassLengths[a])) { return false }
        return decorrSlew.isSettled(at: Float(decorrLength))
    }

    // MARK: - Test hook

    /// Returns the instantaneous per-comb modulation offsets (in samples)
    /// computed from the current `modPhases` state and the cached params.
    /// Intended ONLY for test assertions -- not called from the render path.
    ///
    /// The test `diffusionPerCombModDecorrelated` uses this to verify that
    /// the 4 offsets are not all equal when MOD > 0 (the shared-phase version
    /// returned identical values for every comb; per-comb phases differ).
    func testHook_combModOffsets(sampleRate: Int) -> [Int] {
        let modDepth = mod * 4
        return (0..<4).map { c in
            Int(sin(2 * Float.pi * modPhases[c]) * modDepth)
        }
    }

    #if DEBUG
    /// TEST ONLY: the MOD LFO's sine at `phase`, the expression `process`
    /// truncates into an integer read offset, for the C++ pin
    /// (`gdsp_reverb_diffusion_mod_sin`).
    static func modSinForTesting(phase: Float) -> Float {
        sin(2 * Float.pi * phase)
    }
    #endif
}
