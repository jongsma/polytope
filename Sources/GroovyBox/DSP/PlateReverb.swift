import Foundation
import Accelerate

class PlateReverb: ReverbEffect {
    let name = "Plate"

    // Dattorro-style: 4 input allpass + 2 tank loops
    private var inputAllpass: [CircularBuffer]
    private var tankL: CircularBuffer
    private var tankR: CircularBuffer
    private var tankApL: CircularBuffer
    private var tankApR: CircularBuffer

    // Tank state
    private var prevTankL: Float = 0
    private var prevTankR: Float = 0

    // Filters
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    private var dampL: Float = 0
    private var dampR: Float = 0

    // Mod LFO
    private var modPhase: Float = 0
    private var cachedSize: Double = -1
    /// The rate the scaled lengths were computed at; a change recomputes
    /// them and snaps every slew and the feedback ramp (A14).
    private var cachedSampleRate: Int = 0
    private var scaledInputLengths: [Int] = [Int](repeating: 0, count: 4)
    private var scaledTankLength: Int = 4000
    private var scaledTankApL: Int = 1800
    private var scaledTankApR: Int = 2656

    // Typed params
    private var size: Double = 1.0
    private var decayS: Double = 2.0
    private var damping: Float = 0.35
    private var diffusion: Float = 0.75
    private var mod: Float = 0.25
    private var lowCut: Double = 100
    private var mix: Float = 0.3

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var decay: Double = 0
        var damping: Double = 0
        var diffusion: Double = 0
        var mod: Double = 0
        var lowCut: Double = 0
        var size: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding read positions for SIZE modulation. They chase
    // `scaledInputLengths`, `scaledTankLength` (both tank reads),
    // `scaledTankApL/R`, and the output taps at scaledTankLength / 3.
    private var inputSlews = [SlewedLength](repeating: SlewedLength(0), count: 4)
    private var tankSlew = SlewedLength(0)
    private var tankApLSlew = SlewedLength(0)
    private var tankApRSlew = SlewedLength(0)
    private var tapSlew = SlewedLength(0)

    // Under SIZE / DECAY modulation `tankFb` moves every block. Stepping it
    // writes a small step into the tank that surfaces later as a click, so
    // it ramps across the block instead (`BlockRamp`, which also ramps the
    // block after the offset returns to zero, the glide back to the base).
    private var tankFbRamp = BlockRamp()
    /// Test probe: the non-MIX ramp (tank feedback) ramped last block.
    var debugRampedTargets: Bool { tankFbRamp.lastBlockRamped }

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        // Input allpasses: first 4 in plateAllpassLengths
        inputAllpass = (0..<4).map { i in
            CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[i]) * 2.0 * sr / 44100) + 8)
        }
        // Tank delay lines. Tank base length is 4000 samples scaled by SIZE (max
        // 2.0), so the longest tap is 8000 at SIZE 2 -- the old 6000 cap clamped
        // SIZE > 1.5 to a placebo and let a modulated read wrap to a tiny tap
        // (tail RMS halved at SIZE 2 / MOD 1, audit). Capacity = 8000*size_max
        // + maxModDepth (8) + 8 slack.
        let tankCapacity = Int(Float(4000) * 2.0 * sr / 44100) + 8 + 8
        tankL = CircularBuffer(capacity: tankCapacity)
        tankR = CircularBuffer(capacity: tankCapacity)
        tankApL = CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[6]) * 2.0 * sr / 44100) + 8)
        tankApR = CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[7]) * 2.0 * sr / 44100) + 8)
    }

    /// A new snap epoch (Play, a load): the next block starts on the set
    /// lengths (knob length glide, ruling 14). Only the fresh-start sentinels.
    func markFresh() {
        cachedSize = -1
    }

    func reset() {
        for i in 0..<4 { inputAllpass[i].clear() }
        tankL.clear(); tankR.clear()
        tankApL.clear(); tankApR.clear()
        prevTankL = 0; prevTankR = 0
        hpStateL = 0; hpStateR = 0
        dampL = 0; dampR = 0
        modPhase = 0
        cachedSize = -1
        cachedSampleRate = 0
        off = Offsets()
        mixRamp.reset()
        tankFbRamp.reset()
        // cachedSize == -1 makes the next process() snap every slew.
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.rvMix]
        off.decay = mod[.rvDecay]
        off.damping = mod[.rvDamping]
        off.diffusion = mod[.rvDiffusion]
        off.mod = mod[.rvMod]
        off.lowCut = mod[.rvLowCut]
        off.size = mod[.rvSize]
    }

    func updateParams(_ params: [String: Double]) {
        size      = max(0.3, min(2.0, params["rv_size"] ?? 1.0))
        decayS    = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        damping   = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.35)))
        diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.75)))
        mod       = max(0.0, min(1.0, Float(params["rv_mod"] ?? 0.25)))
        lowCut    = max(20.0, min(500.0, params["rv_low_cut"] ?? 100))
        mix       = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let size      = ModTarget.rvSize.modulated(self.size, by: off.size, reverbType: 5)
        let decayS    = ModTarget.rvDecay.modulated(self.decayS, by: off.decay, reverbType: 5)
        let damping   = Float(ModTarget.rvDamping.modulated(Double(self.damping), by: off.damping, reverbType: 5))
        let diffusion = Float(ModTarget.rvDiffusion.modulated(Double(self.diffusion), by: off.diffusion, reverbType: 5))
        let mod       = Float(ModTarget.rvMod.modulated(Double(self.mod), by: off.mod, reverbType: 5))
        let lowCut    = ModTarget.rvLowCut.modulated(self.lowCut, by: off.lowCut, reverbType: 5)
        let mix       = Float(ModTarget.rvMix.modulated(Double(self.mix), by: off.mix, reverbType: 5))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)

        let sr = Float(sampleRate)

        // SIZE modulation: `size` is the effective size, so the scaled
        // lengths are the glide targets and the slews below chase them.
        let fresh = cachedSize == -1 || sampleRate != cachedSampleRate
        if size != cachedSize || fresh {
            // A SIZE turn (modulated or not) glides: the slews below chase the
            // new lengths. Only a fresh start snaps (no history to glide through).
            let snap = fresh
            cachedSize = size
            cachedSampleRate = sampleRate
            for i in 0..<4 {
                scaledInputLengths[i] = min(inputAllpass[i].capacity - 1,
                    Int(Float(ReverbPrimes.plateAllpassLengths[i]) * Float(size) * sr / 44100))
            }
            scaledTankLength = min(tankL.capacity - 1, Int(Float(4000) * Float(size) * sr / 44100))
            scaledTankApL = min(tankApL.capacity - 1,
                Int(Float(ReverbPrimes.plateAllpassLengths[6]) * Float(size) * sr / 44100))
            scaledTankApR = min(tankApR.capacity - 1,
                Int(Float(ReverbPrimes.plateAllpassLengths[7]) * Float(size) * sr / 44100))
            if snap {
                for a in 0..<4 { inputSlews[a].reset(to: Float(scaledInputLengths[a])) }
                tankSlew.reset(to: Float(scaledTankLength))
                tankApLSlew.reset(to: Float(scaledTankApL))
                tankApRSlew.reset(to: Float(scaledTankApR))
                tapSlew.reset(to: Float(scaledTankLength / 3))
            }
        }
        let sizeGlide = off.size != 0 || !sizeSlewsSettled()
        let tankTarget = Float(scaledTankLength)
        let tankMaxRead = Float(tankL.capacity - 1)

        // Tank feedback from RT60. Under SIZE modulation it follows the
        // target lengths, once per block.
        // The real feedback loop is tank-delay + tank-allpass (the allpass sits
        // inside the cross-coupled feedback path, see prevTank* below), so the
        // loop period is their mean across L/R -- NOT just the tank delay.
        // Audit measured the old (tank-delay-only) period giving T60 1.7x long
        // (label 2 s -> 3.37 s) because it overcounted the round-trip gain.
        let loopPeriod = (Float(scaledTankLength) + Float(scaledTankApL) +
                          Float(scaledTankLength) + Float(scaledTankApR)) * 0.5
        let tankDelayS = loopPeriod / sr
        let tankFb = exp(-6.908 * tankDelayS / Float(decayS))
        // A fresh start has no earlier value to glide from.
        if fresh { tankFbRamp.reset() }
        let fbRamp = tankFbRamp.beginBlock(target: tankFb, modulated: sizeGlide || off.decay != 0,
                                           frames: frameCount)

        let apGain = diffusion * 0.625
        // Damping as a one-pole lowpass smoothing coefficient (FDN/Diffusion form):
        //   dampL = c*dampL + (1-c)*x  -- higher c = MORE smoothing = darker.
        // Old code used `dampL += c*(x - dampL)` (a lowpass-PASS coefficient where
        // higher c = brighter), which inverted the DAMP control: audit measured HF
        // index 0.053 at damp 0 (dark) and 0.853 at damp 1 (bright), backwards vs
        // the "0=bright, 100=dark" label. The smoothing form fixes the direction.
        let dampCoeff = 0.05 + damping * 0.7
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let modInc: Float = 0.8 / sr
        let modDepth = mod * 8

        // Per-block NaN guard: prevTankL is the representative feedback state.
        // If poisoned, flush all tank and input states so recovery is possible.
        if !prevTankL.isFinite {
            prevTankL = 0; prevTankR = 0
            dampL = 0; dampR = 0
            hpStateL = 0; hpStateR = 0
            for i in 0..<4 { inputAllpass[i].clear() }
            tankL.clear(); tankR.clear()
            tankApL.clear(); tankApR.clear()
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            modPhase += modInc
            if modPhase >= 1 { modPhase -= 1 }
            let modOffset = Int(sin(2 * Float.pi * modPhase) * modDepth)

            // 4-stage input diffusion
            var sig = monoIn
            for a in 0..<4 {
                let delayed = sizeGlide
                    ? inputAllpass[a].readLinear(offset: inputSlews[a].next(toward: Float(scaledInputLengths[a])))
                    : inputAllpass[a].read(offset: scaledInputLengths[a])
                let apIn = sig + delayed * apGain
                inputAllpass[a].write(apIn)
                sig = delayed - apIn * apGain
            }

            // Tank: two cross-coupled loops
            let fb = fbRamp ? tankFbRamp.next() : tankFb
            let tankInL = sig + prevTankR * fb
            let tankInR = sig + prevTankL * fb

            // Read tank lines with modulation. Clamp to [1, capacity-1] so a
            // modulated read never wraps past the buffer into a stale tiny tap.
            let tankDelayedL: Float, tankDelayedR: Float
            if sizeGlide {
                // Gliding length plus the MOD LFO's (integer) offset.
                let len = tankSlew.next(toward: tankTarget)
                tankDelayedL = tankL.readLinear(offset: min(tankMaxRead, max(1, len + Float(modOffset))))
                tankDelayedR = tankR.readLinear(offset: min(tankMaxRead, max(1, len - Float(modOffset))))
            } else {
                let tankReadL = min(tankL.capacity - 1, max(1, scaledTankLength + modOffset))
                let tankReadR = min(tankR.capacity - 1, max(1, scaledTankLength - modOffset))
                tankDelayedL = tankL.read(offset: tankReadL)
                tankDelayedR = tankR.read(offset: tankReadR)
            }
            tankL.write(tankInL)
            tankR.write(tankInR)

            // Damping LP on tank output (smoothing form: higher coeff = darker).
            dampL = dampCoeff * dampL + (1 - dampCoeff) * tankDelayedL
            dampR = dampCoeff * dampR + (1 - dampCoeff) * tankDelayedR

            // Tank allpass for extra diffusion
            let tankApOutL = sizeGlide
                ? tankApL.readLinear(offset: tankApLSlew.next(toward: Float(scaledTankApL)))
                : tankApL.read(offset: scaledTankApL)
            let tankApInL = dampL + tankApOutL * apGain
            tankApL.write(tankApInL)
            let afterApL = tankApOutL - tankApInL * apGain

            let tankApOutR = sizeGlide
                ? tankApR.readLinear(offset: tankApRSlew.next(toward: Float(scaledTankApR)))
                : tankApR.read(offset: scaledTankApR)
            let tankApInR = dampR + tankApOutR * apGain
            tankApR.write(tankApInR)
            let afterApR = tankApOutR - tankApInR * apGain

            prevTankL = afterApL
            prevTankR = afterApR

            // Multi-tap output
            let wetL: Float, wetR: Float
            if sizeGlide {
                let tap = tapSlew.next(toward: Float(scaledTankLength / 3))
                wetL = afterApL + tankR.readLinear(offset: tap) * 0.5
                wetR = afterApR + tankL.readLinear(offset: tap) * 0.5
            } else {
                wetL = afterApL + tankR.read(offset: scaledTankLength / 3) * 0.5
                wetR = afterApR + tankL.read(offset: scaledTankLength / 3) * 0.5
            }

            // High-pass
            hpStateL += hpCoeff * (wetL - hpStateL)
            hpStateR += hpCoeff * (wetR - hpStateR)
            let outL = wetL - hpStateL
            let outR = wetR - hpStateR

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + outL * mixNow
            right[i] = dryR * (1 - mixNow) + outR * mixNow
        }
        if mixRamping { mixRamp.land() }
        // Land the ramp exactly on this block's value.
        if fbRamp { tankFbRamp.land() }
    }

    /// TEST ONLY -- never call from `process` (it allocates when `out`
    /// grows). Appends, per glided read, the slew's current length and
    /// the integer length the unmodulated path reads, in the order
    /// input allpasses 0-3, tank, tank allpass L, tank allpass R, tap.
    func debugSlews(currents: inout [Float], targets: inout [Float]) {
        for a in 0..<4 { currents.append(inputSlews[a].current); targets.append(Float(scaledInputLengths[a])) }
        currents.append(tankSlew.current); targets.append(Float(scaledTankLength))
        currents.append(tankApLSlew.current); targets.append(Float(scaledTankApL))
        currents.append(tankApRSlew.current); targets.append(Float(scaledTankApR))
        currents.append(tapSlew.current); targets.append(Float(scaledTankLength / 3))
    }

    /// True when every SIZE slew sits exactly on its current target.
    @inline(__always)
    private func sizeSlewsSettled() -> Bool {
        for a in 0..<4 where !inputSlews[a].isSettled(at: Float(scaledInputLengths[a])) { return false }
        return tankSlew.isSettled(at: Float(scaledTankLength))
            && tankApLSlew.isSettled(at: Float(scaledTankApL))
            && tankApRSlew.isSettled(at: Float(scaledTankApR))
            && tapSlew.isSettled(at: Float(scaledTankLength / 3))
    }
}
