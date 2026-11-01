import Foundation

// Pitch-shifting delay using two crossfading granular read heads.
//
// Each feedback echo is pitch-shifted by `dl_shift` semitones. At +7 semitones
// successive echoes stack fifths; at +12 each echo is an octave higher, producing
// shimmer reverb. At shift=0 the effect collapses to a standard transparent delay.
//
// Algorithm: two read heads (A and B) stride through the delay buffer at `ratio`
// samples per output sample, where ratio = 2^(shift/12). They are 180 degrees out
// of phase (half a grain apart) and crossfaded with Hann windows so the sum of
// their window weights is always 1. Each time a head completes a grain it jumps
// back to `delaySamples` behind the write cursor, re-anchoring the window to the
// nominal delay tap. At ratio=1 the heads advance exactly with the write cursor,
// reproducing a plain delay with no pitch change.

class PitchShiftDelay: DelayEffect {
    let name = "PitchShift"

    private struct ChannelState {
        var buffer: CircularBuffer
        // Read-head positions expressed as floating-point offsets from the
        // write cursor (positive = further into the past).
        var readOffsetA: Float
        var readOffsetB: Float
        var grainPhaseA: Float = 0      // 0..1 progress through current grain (head A)
        var grainPhaseB: Float = 0.5   // head B starts half a grain ahead
        var lpState: Float = 0          // one-pole LP on feedback path
        // Gliding grain anchor for TIME modulation; grain resets read it.
        var delaySlew: SlewedLength

        init(capacity: Int, delaySamples: Float) {
            buffer = CircularBuffer(capacity: capacity)
            readOffsetA = delaySamples
            readOffsetB = delaySamples
            delaySlew = SlewedLength(delaySamples)
        }

        mutating func reset(delaySamples: Float) {
            buffer.clear()
            readOffsetA = delaySamples
            readOffsetB = delaySamples
            delaySlew.reset(to: delaySamples)
            grainPhaseA = 0
            grainPhaseB = 0.5
            lpState = 0
        }
    }

    private var stateL: ChannelState
    private var stateR: ChannelState
    private let maxCapacity: Int
    private var cachedDelay: Float = 0

    // Typed params
    private var delayMs: Float = 200
    private var shiftSemi: Float = 0
    private var feedback: Float = 0.5
    private var grainMs: Float = 60
    private var filterHz: Float = 12000
    private var mix: Float = 0.5
    // Tempo sync (for LFO division modulation): `delayMs` already holds the
    // synced time; these let the division offset step the index.
    private var syncOn: Bool = false
    private var divBase: Double = 5
    private var bpm: Double = 120

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var feedback: Double = 0
        var filter: Double = 0
        var grain: Double = 0
        var shift: Double = 0
        var time: Double = 0
        var div: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()
    // Unmodulated delay in samples as last seen by process (audio thread).
    // A base change while the slews rest on the old base snaps them, so an
    // unmodulated TIME knob change behaves exactly as before.
    private var slewBase: Float

    init(sampleRate: Int) {
        // 2 seconds maximum delay at given sample rate
        maxCapacity = sampleRate * 2
        cachedDelay = Float(sampleRate) * 0.2  // default 200 ms
        stateL = ChannelState(capacity: maxCapacity, delaySamples: cachedDelay)
        stateR = ChannelState(capacity: maxCapacity, delaySamples: cachedDelay)
        slewBase = cachedDelay
    }

    func reset() {
        stateL.reset(delaySamples: cachedDelay)
        stateR.reset(delaySamples: cachedDelay)
        slewBase = cachedDelay
        off = Offsets()
        mixRamp.reset()
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.dlMix]
        off.feedback = mod[.dlFeedback]
        off.filter = mod[.dlFilter]
        off.grain = mod[.dlGrain]
        off.shift = mod[.dlShift]
        off.time = mod[.dlTime]
        off.div = mod[.dlDivPitch]
    }

    func updateParams(_ params: [String: Double]) {
        delayMs   = Float(max(1, params["dl_time"]     ?? 200))
        shiftSemi = Float(params["dl_shift"]           ?? 0)
        feedback  = Float(min(0.95, max(0, params["dl_feedback"] ?? 0.5)))
        grainMs   = Float(max(10,   params["dl_grain"] ?? 60))
        filterHz  = Float(max(20,   params["dl_filter"] ?? 12000))
        mix       = Float(max(0, min(1, params["dl_mix"] ?? 0.5)))
        syncOn    = (params["dl_sync"] ?? 0) != 0
        divBase   = params["dl_div"] ?? 5
        bpm       = params["dl_bpm"] ?? 120
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let delayMs   = self.delayMs
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let shiftSemi = Float(ModTarget.dlShift.modulated(Double(self.shiftSemi), by: off.shift, delayType: 4))
        let feedback  = Float(ModTarget.dlFeedback.modulated(Double(self.feedback), by: off.feedback, delayType: 4))
        let grainMs   = Float(ModTarget.dlGrain.modulated(Double(self.grainMs), by: off.grain, delayType: 4))
        let filterHz  = Float(ModTarget.dlFilter.modulated(Double(self.filterHz), by: off.filter, delayType: 4))
        let mix       = Float(ModTarget.dlMix.modulated(Double(self.mix), by: off.mix, delayType: 4))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)
        let sr        = Float(sampleRate)

        // Derived quantities
        let ratio         = pow(2.0, shiftSemi / 12.0)  // playback speed per sample
        let delaySamples  = min(delayMs / 1000.0 * sr, Float(maxCapacity - 1))
        let grainSamples  = grainMs / 1000.0 * sr
        let phaseInc      = 1.0 / grainSamples           // grain phase advance per sample

        // One-pole LP coefficient for feedback filter
        let lpCoeff = 1.0 - exp(-2.0 * Float.pi * min(filterHz, sr * 0.49) / sr)

        cachedDelay = delaySamples

        // TIME modulation: the grain anchor glides toward the modulated delay
        // (L and R share the target). An unchanged time targets the exact
        // base so the glide settles and hands back to the constant anchor.
        // Snap only for an unmodulated knob turn; under modulation the
        // glide carries the slews to the new base.
        if delaySamples != slewBase {
            if off.time == 0 && off.div == 0 {
                if stateL.delaySlew.isSettled(at: slewBase) { stateL.delaySlew.reset(to: delaySamples) }
                if stateR.delaySlew.isSettled(at: slewBase) { stateR.delaySlew.reset(to: delaySamples) }
            }
            slewBase = delaySamples
        }
        let effMs = DelayDivision.modulatedMs(
            baseMs: Double(delayMs), sync: syncOn, div: divBase, bpm: bpm,
            timeOffset: off.time, divOffset: off.div,
            delayType: 4, divTarget: .dlDivPitch)
        let targetDelay: Float = Float(effMs) == delayMs
            ? delaySamples
            : min(Float(effMs) / 1000.0 * sr, Float(maxCapacity - 1))
        let glide = targetDelay != delaySamples
            || !stateL.delaySlew.isSettled(at: delaySamples)
            || !stateR.delaySlew.isSettled(at: delaySamples)
        if !glide {
            stateL.delaySlew.reset(to: delaySamples)
            stateR.delaySlew.reset(to: delaySamples)
        }

        processChannel(signal: &left,  state: &stateL, frameCount: frameCount,
                       ratio: ratio, delaySamples: glide ? targetDelay : delaySamples,
                       glide: glide,
                       grainSamples: grainSamples, phaseInc: phaseInc,
                       feedback: feedback, lpCoeff: lpCoeff, mix: mix,
                       mixRamping: mixRamping, mixRamp: mixRamp)
        processChannel(signal: &right, state: &stateR, frameCount: frameCount,
                       ratio: ratio, delaySamples: glide ? targetDelay : delaySamples,
                       glide: glide,
                       grainSamples: grainSamples, phaseInc: phaseInc,
                       feedback: feedback, lpCoeff: lpCoeff, mix: mix,
                       mixRamping: mixRamping, mixRamp: mixRamp)
        if mixRamping { mixRamp.land() }
    }

    // MARK: - Per-channel processing

    /// `delaySamples` is the grain anchor. With `glide` it is the target
    /// instead: the channel's slew advances toward it per sample and grain
    /// resets read the slewed value.
    private func processChannel(signal: inout [Float],
                                 state: inout ChannelState,
                                 frameCount: Int,
                                 ratio: Float,
                                 delaySamples: Float,
                                 glide: Bool,
                                 grainSamples: Float,
                                 phaseInc: Float,
                                 feedback: Float,
                                 lpCoeff: Float,
                                 mix: Float,
                                 mixRamping: Bool,
                                 mixRamp: BlockRamp) {
        // Per-block NaN flush: lpState is on the feedback path; if it becomes
        // non-finite it re-poisons every subsequent write.  Also check the buffer
        // head -- a NaN already written into the circular buffer must be cleared.
        // Root cause: one NaN input sample produced feedbackSample = NaN, which
        // was written into the buffer and then read back on every future call.
        if !state.lpState.isFinite || !state.buffer.read(offset: 1).isFinite {
            state.buffer.clear()
            state.lpState = 0
            let anchor = glide ? state.delaySlew.current : delaySamples
            state.readOffsetA = anchor
            state.readOffsetB = anchor
            state.grainPhaseA = 0
            state.grainPhaseB = 0.5
        }

        // Each channel walks its own copy of the block's mix ramp, so L and
        // R see the same per-sample values; `process` lands the original.
        var mixRamp = mixRamp
        for i in 0..<frameCount {
            let dry = signal[i]
            let anchor = glide ? state.delaySlew.next(toward: delaySamples) : delaySamples

            // Hann window weights for the two heads
            let winA = 0.5 * (1.0 - cos(2.0 * Float.pi * state.grainPhaseA))
            let winB = 0.5 * (1.0 - cos(2.0 * Float.pi * state.grainPhaseB))

            // Read from the delay buffer at each head's current offset
            let sampleA = state.buffer.readLinear(offset: state.readOffsetA)
            let sampleB = state.buffer.readLinear(offset: state.readOffsetB)
            let wetSample = sampleA * winA + sampleB * winB

            // One-pole LP on feedback path.
            // Guard: if wetSample is non-finite (e.g. from a poisoned buffer),
            // clamp to 0 so the lpState doesn't absorb the NaN.  The per-block
            // flush above handles recovery from a pre-existing poisoned state.
            let safWet = wetSample.isFinite ? wetSample : 0
            state.lpState += lpCoeff * (safWet - state.lpState)
            let feedbackSample = state.lpState * feedback

            // Write dry + feedback into buffer
            state.buffer.write(dry + feedbackSample)

            // Advance grain phases
            state.grainPhaseA += phaseInc
            state.grainPhaseB += phaseInc

            // Advance read offsets: offset shrinks by (ratio-1) relative to write
            // cursor per sample. When offset is large it reads farther in the past;
            // advancing the read position by `ratio` means the read head moves
            // through the buffer at a different speed than the write head.
            //
            // Implementation: after writing, the write cursor advanced by 1 sample.
            // To keep reading the same absolute position the offset must increase by 1.
            // To play back at `ratio`, we only increase offset by ratio, so the read
            // head lags by (ratio-1) additional samples per step relative to baseline.
            //
            // Simpler: offset += (1 - ratio) each sample means:
            //   ratio=1 => offset unchanged => same tap => no pitch shift
            //   ratio>1 => offset shrinks => read head moves toward present => pitch up
            //   ratio<1 => offset grows  => read head moves into past => pitch down
            state.readOffsetA += (1.0 - ratio)
            state.readOffsetB += (1.0 - ratio)

            // When a grain completes (phase crosses 1.0), reset that head back to the
            // nominal delay tap so it starts a fresh grain from the correct position.
            if state.grainPhaseA >= 1.0 {
                state.grainPhaseA -= 1.0
                state.readOffsetA = anchor
            }
            if state.grainPhaseB >= 1.0 {
                state.grainPhaseB -= 1.0
                state.readOffsetB = anchor
            }

            // Clamp offsets to valid range
            let maxOff = Float(state.buffer.capacity - 1)
            state.readOffsetA = max(1.0, min(maxOff, state.readOffsetA))
            state.readOffsetB = max(1.0, min(maxOff, state.readOffsetB))

            let mixNow = mixRamping ? mixRamp.next() : mix
            signal[i] = dry * (1.0 - mixNow) + wetSample * mixNow
        }
    }
}

extension PitchShiftDelay {
    var longestDelaySamples: Int { Int(delayMs * Float(Const.sampleRate) / 1000) }
}
