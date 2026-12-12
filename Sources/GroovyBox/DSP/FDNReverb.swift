import Foundation
import Accelerate

class FDNReverb: ReverbEffect {
    let name = "FDN"
    private let numLines = 8
    private var lines: [CircularBuffer]
    private var lineLengths: [Int] = [Int](repeating: 0, count: 8)
    private var lossStates: [Float]
    // Pre-delay buffer
    private var preDelay: CircularBuffer
    // Input diffusion allpass states
    private var diffuser1: CircularBuffer
    private var diffuser2: CircularBuffer
    // Output high-pass / low-pass state
    private var outHPL: Float = 0
    private var outHPR: Float = 0
    private var outLPL: Float = 0
    private var outLPR: Float = 0
    private var cachedSize: Double = -1
    private let maxLineLen: Int

    // RT-safe: lineGains stored as instance field, recomputed when size/decay/sr change.
    // This eliminates the per-block [Float] allocation that existed before.
    private var lineGains: [Float] = [Float](repeating: 0, count: 8)
    private var cachedDecayS: Double = -1
    private var cachedSampleRate: Int = 0

    // Typed params
    private var size: Double = 1.0
    private var predelayMs: Double = 12
    private var decayS: Double = 2.5
    private var damping: Float = 0.4
    private var diffusion: Float = 0.65
    private var lowCut: Double = 80
    private var highCut: Double = 8000
    private var mix: Float = 0.3

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var decay: Double = 0
        var damping: Double = 0
        var diffusion: Double = 0
        var lowCut: Double = 0
        var highCut: Double = 0
        var size: Double = 0
        var predelay: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding read positions for SIZE / PREDELAY modulation. `lineSlews`
    // chase `lineLengths` (the feedback reads); `tapSlews` chase the
    // output taps at lineLengths[0, 2, 4, 6] / 3; `preSlew` chases the
    // predelay length, `preTarget` is the last block's predelay target.
    private var lineSlews = [SlewedLength](repeating: SlewedLength(0), count: 8)
    private var tapSlews = [SlewedLength](repeating: SlewedLength(0), count: 4)
    private var preSlew = SlewedLength(0)
    // Offsets the glide path actually passed to readLinear for the 8
    // feedback lines (snapped with the slews). Written for the test-only
    // `debugSlews`: the feedback mix smooths a line left on an integer
    // read, so only this pins the wiring.
    private var lineReadOffsets = [Float](repeating: 0, count: 8)
    private var preTarget: Float = 0

    // Under SIZE / DECAY modulation `lineGains` move every block. Stepping
    // them writes a small step into the feedback that surfaces later as a
    // click, so they ramp across the block instead: `rampGains` holds the
    // gains in use, `gainStep` the per-sample increment. `gainRampLast`
    // remembers that the previous block ramped, so the return to the base
    // gains ramps too.
    private var rampGains = [Float](repeating: 0, count: 8)
    private var gainStep = [Float](repeating: 0, count: 8)
    private var gainRampLast = false

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        // Max size 3x at 44100 -> biggest prime (1559) * 3 * (sr/44100)
        let computedMaxLineLen = Int(Float(1559) * 3.0 * sr / 44100.0) + 4
        maxLineLen = computedMaxLineLen
        lines = (0..<8).map { _ in CircularBuffer(capacity: computedMaxLineLen) }
        lossStates = [Float](repeating: 0, count: 8)
        // Pre-delay max 100ms
        preDelay = CircularBuffer(capacity: Int(sr * 0.1) + 4)
        // Diffuser allpass lengths (short, coprime)
        diffuser1 = CircularBuffer(capacity: Int(Float(142) * sr / 44100) + 4)
        diffuser2 = CircularBuffer(capacity: Int(Float(107) * sr / 44100) + 4)
    }

    /// A new snap epoch (Play, a load): the next block starts on the set
    /// lengths (knob length glide, ruling 14). Only the fresh-start sentinels.
    func markFresh() {
        cachedSize = -1
        preTarget = 0
    }

    func reset() {
        for i in 0..<numLines { lines[i].clear() }
        for i in 0..<numLines { lossStates[i] = 0 }
        preDelay.clear()
        diffuser1.clear()
        diffuser2.clear()
        outHPL = 0; outHPR = 0
        outLPL = 0; outLPR = 0
        cachedSize = -1
        cachedDecayS = -1
        cachedSampleRate = 0
        off = Offsets()
        mixRamp.reset()
        // cachedSize == -1 and preTarget == 0 make the next process() snap
        // every slew to its (re)computed length.
        preTarget = 0
        gainRampLast = false
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.rvMix]
        off.decay = mod[.rvDecay]
        off.damping = mod[.rvDamping]
        off.diffusion = mod[.rvDiffusion]
        off.lowCut = mod[.rvLowCut]
        off.highCut = mod[.rvHighCut]
        off.size = mod[.rvSize]
        off.predelay = mod[.rvPredelay]
    }

    func updateParams(_ params: [String: Double]) {
        size       = max(0.1, min(3.0, params["rv_size"] ?? 1.0))
        predelayMs = max(0.0, min(100.0, params["rv_predelay"] ?? 12))
        decayS     = max(0.1, min(20.0, params["rv_decay"] ?? 2.5))
        damping    = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.4)))
        diffusion  = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.65)))
        lowCut     = max(20.0, min(500.0, params["rv_low_cut"] ?? 80))
        highCut    = max(1000.0, min(20000.0, params["rv_high_cut"] ?? 8000))
        mix        = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let size       = ModTarget.rvSize.modulated(self.size, by: off.size, reverbType: 1)
        let predelayMs = ModTarget.rvPredelay.modulated(self.predelayMs, by: off.predelay, reverbType: 1)
        let decayS     = ModTarget.rvDecay.modulated(self.decayS, by: off.decay, reverbType: 1)
        let damping    = Float(ModTarget.rvDamping.modulated(Double(self.damping), by: off.damping, reverbType: 1))
        let diffusion  = Float(ModTarget.rvDiffusion.modulated(Double(self.diffusion), by: off.diffusion, reverbType: 1))
        let lowCut     = ModTarget.rvLowCut.modulated(self.lowCut, by: off.lowCut, reverbType: 1)
        let highCut    = ModTarget.rvHighCut.modulated(self.highCut, by: off.highCut, reverbType: 1)
        let mix        = Float(ModTarget.rvMix.modulated(Double(self.mix), by: off.mix, reverbType: 1))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)

        let sr = Float(sampleRate)

        // Recompute line lengths and gains when size, decay, or sampleRate changes.
        // lineGains is stored as an instance field to eliminate the per-block
        // [Float] allocation that existed in the original per-block computation.
        //
        // SIZE modulation: `size` is the effective size, so `lineLengths`
        // are the glide targets and the slews below chase them.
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
            for i in 0..<numLines {
                let base = Float(ReverbPrimes.fdnBaseLengths[i])
                let scaled = Int(base * Float(size) * sr / 44100.0)
                lineLengths[i] = max(4, min(maxLineLen - 1, scaled))
                let delayS = Float(lineLengths[i]) / sr
                lineGains[i] = exp(-6.908 * delayS / Float(decayS))
            }
            if snap {
                for i in 0..<numLines {
                    lineSlews[i].reset(to: Float(lineLengths[i]))
                    lineReadOffsets[i] = Float(lineLengths[i])
                }
                for t in 0..<4 { tapSlews[t].reset(to: Float(lineLengths[2 * t] / 3)) }
            }
            if fresh {
                for j in 0..<8 { rampGains[j] = lineGains[j] }
            }
        }
        let sizeGlide = off.size != 0 || !sizeSlewsSettled()
        let gainsModulated = sizeGlide || off.decay != 0
        let gainRamp = gainsModulated || gainRampLast
        gainRampLast = gainsModulated
        let invFrames = 1 / Float(max(1, frameCount))
        for j in 0..<8 {
            if gainRamp { gainStep[j] = (lineGains[j] - rampGains[j]) * invFrames }
            else { rampGains[j] = lineGains[j] }
        }

        let preDelaySamples = max(1, Int(Float(predelayMs) * sr / 1000.0))
        // PREDELAY glide, same rules as SIZE: a turn (modulated or not)
        // chases the new target; only a fresh start snaps.
        let newPreTarget = Float(preDelaySamples)
        if preTarget == 0 || srChanged {
            preSlew.reset(to: newPreTarget)
        }
        preTarget = newPreTarget
        let preGlide = off.predelay != 0 || !preSlew.isSettled(at: newPreTarget)

        // Damping: one-pole LP per line
        let dampCoeff = 0.2 + damping * 0.7

        // Output high/low cut coefficients
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let lpCoeff = 1 - exp(-2 * Float.pi * min(Float(highCut), sr * 0.45) / sr)

        // Diffusion coefficients
        let apGain = diffusion * 0.7

        // Per-block NaN guard: check one representative feedback state.
        // NaN in lossStates[0] implies the feedback path is poisoned; flush
        // all states and buffers so the loop can recover on the next block.
        if !lossStates[0].isFinite {
            for i in 0..<numLines { lossStates[i] = 0 }
            for j in 0..<numLines { lines[j].clear() }
            preDelay.clear()
            diffuser1.clear()
            diffuser2.clear()
            outHPL = 0; outHPR = 0
            outLPL = 0; outLPR = 0
        }

        // Scale by 1/sqrt(N) for energy preservation (N=8 fixed)
        let invSqrtN: Float = 1.0 / sqrt(8.0)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            // Pre-delay
            preDelay.write(monoIn)
            let preDelayed = preGlide
                ? preDelay.readLinear(offset: preSlew.next(toward: newPreTarget))
                : preDelay.read(offset: preDelaySamples)

            // Input diffusion: 2-stage allpass
            let d1Out = diffuser1.read(offset: diffuser1.capacity - 4)
            let d1In = preDelayed + d1Out * apGain
            diffuser1.write(d1In)
            let afterD1 = d1Out - d1In * apGain

            let d2Out = diffuser2.read(offset: diffuser2.capacity - 4)
            let d2In = afterD1 + d2Out * apGain
            diffuser2.write(d2In)
            let afterD2 = d2Out - d2In * apGain

            // Read delay line tails and apply loss/damping.
            // RT-safe: 8 scalars instead of per-sample [Float] arrays (no allocation).
            // While SIZE glides, each read position chases its target.
            if sizeGlide {
                for j in 0..<8 {
                    let readOffset = lineSlews[j].next(toward: Float(lineLengths[j]))
                    lineReadOffsets[j] = readOffset
                    let tail = lines[j].readLinear(offset: readOffset)
                    lossStates[j] = dampCoeff * lossStates[j] + (1 - dampCoeff) * tail
                }
            } else {
                lossStates[0] = dampCoeff * lossStates[0] + (1 - dampCoeff) * lines[0].read(offset: lineLengths[0])
                lossStates[1] = dampCoeff * lossStates[1] + (1 - dampCoeff) * lines[1].read(offset: lineLengths[1])
                lossStates[2] = dampCoeff * lossStates[2] + (1 - dampCoeff) * lines[2].read(offset: lineLengths[2])
                lossStates[3] = dampCoeff * lossStates[3] + (1 - dampCoeff) * lines[3].read(offset: lineLengths[3])
                lossStates[4] = dampCoeff * lossStates[4] + (1 - dampCoeff) * lines[4].read(offset: lineLengths[4])
                lossStates[5] = dampCoeff * lossStates[5] + (1 - dampCoeff) * lines[5].read(offset: lineLengths[5])
                lossStates[6] = dampCoeff * lossStates[6] + (1 - dampCoeff) * lines[6].read(offset: lineLengths[6])
                lossStates[7] = dampCoeff * lossStates[7] + (1 - dampCoeff) * lines[7].read(offset: lineLengths[7])
            }

            if gainRamp {
                for j in 0..<8 { rampGains[j] += gainStep[j] }
            }
            var x0 = lossStates[0] * (gainRamp ? rampGains[0] : lineGains[0])
            var x1 = lossStates[1] * (gainRamp ? rampGains[1] : lineGains[1])
            var x2 = lossStates[2] * (gainRamp ? rampGains[2] : lineGains[2])
            var x3 = lossStates[3] * (gainRamp ? rampGains[3] : lineGains[3])
            var x4 = lossStates[4] * (gainRamp ? rampGains[4] : lineGains[4])
            var x5 = lossStates[5] * (gainRamp ? rampGains[5] : lineGains[5])
            var x6 = lossStates[6] * (gainRamp ? rampGains[6] : lineGains[6])
            var x7 = lossStates[7] * (gainRamp ? rampGains[7] : lineGains[7])

            // Hadamard butterfly (3 stages for N=8), RT-safe scalars -- no allocation.
            // Stage 1: pairs
            let y0 = x0 + x1; let y1 = x0 - x1
            let y2 = x2 + x3; let y3 = x2 - x3
            let y4 = x4 + x5; let y5 = x4 - x5
            let y6 = x6 + x7; let y7 = x6 - x7

            // Stage 2: stride 2
            x0 = y0 + y2; x1 = y1 + y3; x2 = y0 - y2; x3 = y1 - y3
            x4 = y4 + y6; x5 = y5 + y7; x6 = y4 - y6; x7 = y5 - y7

            // Stage 3: stride 4
            let z0 = (x0 + x4) * invSqrtN
            let z1 = (x1 + x5) * invSqrtN
            let z2 = (x2 + x6) * invSqrtN
            let z3 = (x3 + x7) * invSqrtN
            let z4 = (x0 - x4) * invSqrtN
            let z5 = (x1 - x5) * invSqrtN
            let z6 = (x2 - x6) * invSqrtN
            let z7 = (x3 - x7) * invSqrtN

            // Inject input into all lines and write back
            let inj = afterD2 * 0.5
            lines[0].write(z0 + inj)
            lines[1].write(z1 + inj)
            lines[2].write(z2 + inj)
            lines[3].write(z3 + inj)
            lines[4].write(z4 + inj)
            lines[5].write(z5 + inj)
            lines[6].write(z6 + inj)
            lines[7].write(z7 + inj)

            // Output tap: two different lines for stereo
            let wetL: Float, wetR: Float
            if sizeGlide {
                wetL = lines[0].readLinear(offset: tapSlews[0].next(toward: Float(lineLengths[0] / 3)))
                    + lines[2].readLinear(offset: tapSlews[1].next(toward: Float(lineLengths[2] / 3)))
                wetR = lines[4].readLinear(offset: tapSlews[2].next(toward: Float(lineLengths[4] / 3)))
                    + lines[6].readLinear(offset: tapSlews[3].next(toward: Float(lineLengths[6] / 3)))
            } else {
                wetL = lines[0].read(offset: lineLengths[0] / 3) + lines[2].read(offset: lineLengths[2] / 3)
                wetR = lines[4].read(offset: lineLengths[4] / 3) + lines[6].read(offset: lineLengths[6] / 3)
            }

            // Highpass (DC removal)
            outHPL += hpCoeff * (wetL - outHPL)
            outHPR += hpCoeff * (wetR - outHPR)
            let hpL = wetL - outHPL
            let hpR = wetR - outHPR

            // Lowpass (tone)
            outLPL += lpCoeff * (hpL - outLPL)
            outLPR += lpCoeff * (hpR - outLPR)

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + outLPL * mixNow
            right[i] = dryR * (1 - mixNow) + outLPR * mixNow
        }
        if mixRamping { mixRamp.land() }
        // Land the ramp exactly on this block's gains.
        if gainRamp {
            for j in 0..<8 { rampGains[j] = lineGains[j] }
        }
    }

    /// TEST ONLY -- never call from `process` (it allocates when `out`
    /// grows). Appends, per glided read, the slew's current length and
    /// the integer length the unmodulated path reads, in the order
    /// lines 0-7, taps 0-3 (lines 0, 2, 4, 6 at L / 3), predelay. For the
    /// lines it reports the offset last passed to readLinear, not the slew.
    func debugSlews(currents: inout [Float], targets: inout [Float]) {
        for i in 0..<numLines { currents.append(lineReadOffsets[i]); targets.append(Float(lineLengths[i])) }
        for t in 0..<4 { currents.append(tapSlews[t].current); targets.append(Float(lineLengths[2 * t] / 3)) }
        currents.append(preSlew.current); targets.append(preTarget)
    }

    /// True when every SIZE slew sits exactly on its current target.
    @inline(__always)
    private func sizeSlewsSettled() -> Bool {
        for i in 0..<numLines where !lineSlews[i].isSettled(at: Float(lineLengths[i])) { return false }
        for t in 0..<4 where !tapSlews[t].isSettled(at: Float(lineLengths[2 * t] / 3)) { return false }
        return true
    }
}

extension FDNReverb {
    var predelaySamples: Int { Int(Float(predelayMs) * Float(Const.sampleRate) / 1000) }
}
