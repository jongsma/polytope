import Foundation
import Accelerate

class EuclideanDelay: DelayEffect {
    let name = "Euclidean"
    private var bufferL: CircularBuffer
    private var bufferR: CircularBuffer
    private let bufferCapacity: Int
    private var lpStateL: Float = 0
    private var lpStateR: Float = 0
    // DC-blocker state: one-pole highpass to remove any steady DC offset
    // that could accumulate when feedback > 0.
    private var dcPrevInL: Float = 0; private var dcPrevOutL: Float = 0
    private var dcPrevInR: Float = 0; private var dcPrevOutR: Float = 0

    // Active tap set (consumed by process on the audio thread).
    // Preallocated to maximum tap count (16) so no allocation occurs after init.
    private var tapOffsets: [Int]    = [Int](repeating: 0, count: 16)
    private var tapGains: [Float]    = [Float](repeating: 0, count: 16)
    private var tapCount: Int        = 0
    private var tapGainSum: Float    = 1

    // Previous tap set: held for one-block crossfade after a TIME/grid change.
    // Crossfade mechanism: when updateParams detects a tap-layout change, it
    // copies the current tapOffsets/tapGains into prevTap* and sets
    // crossfadeRemain = blockSize.  process() then linearly ramps from
    // prevTap* (weight rampOld) to tapOffsets/tapGains (weight rampNew) over
    // the block, zeroing prevTap* reads when the ramp completes.
    // The ramp is applied to the summed wet contribution of each set, NOT per
    // individual tap, so the total wet is always a convex combination:
    //   wet = rampOld * wetOld + rampNew * wetNew
    // This keeps the block-boundary amplitude continuous at the cost of a brief
    // double-echo during the crossfade (inaudible at <= 512-sample block sizes).
    // No allocation: both arrays are preallocated to capacity 16 in init.
    // The crossfade does NOT interact with the feedback/DC-blocker path: the
    // buffer write always uses the NEW fbEff so there is no double-reading of
    // the loop gain; the one-block transient is well below perception threshold.
    private var prevTapOffsets: [Int]   = [Int](repeating: 0, count: 16)
    private var prevTapGains: [Float]   = [Float](repeating: 0, count: 16)
    private var prevTapCount: Int       = 0
    private var crossfadeRemain: Int    = 0   // samples of crossfade left; 0 = none
    private var crossfadeTotal: Int     = 0   // total crossfade length (set alongside remain)

    private var cachedSteps: Int = 0
    private var cachedTaps: Int = 0
    private var cachedTime: Float = 0

    // Typed params
    private var steps: Int = 16
    private var taps: Int = 5
    private var stepMs: Float = 60
    private var feedback: Float = 0.4
    private var tapDecay: Float = 0.75
    private var lpCutoff: Float = 6000
    private var mix: Float = 0.5

    // Wet-output trim constant.
    // Measured 2026-06-13 (post Task 1, pre Task 3): with wetNorm = 1/tapGainSum,
    // the wet/dry RMS ratio at default params (steps=16, taps=5, stepMs=60,
    // feedback=0.4, tapDecay=0.75, filter=6000, mix=1) was -5.0 dB.
    // Target: within +-3 dB (spec Task 3).  A trim of 1.778 (+5 dB) centres
    // the ratio at ~0 dB; we apply 1.78 to land near unity.
    // The trim multiplies only the output wet signal, NOT the feedback path
    // (fbEff is computed separately from tapGainSum and is unaffected).
    // Loop-gain algebra after trim: fbEff = feedback/tapGainSum (unchanged);
    // output = dry*(1-mix) + wet*(kWetTrim/tapGainSum)*mix.  The trim does not
    // alter stability; it is a post-sum makeup gain only.
    private let kWetTrim: Float = 1.78

    init(sampleRate: Int) {
        let maxSamples = Int(Float(sampleRate) * 8.0) + 1
        bufferCapacity = maxSamples
        bufferL = CircularBuffer(capacity: maxSamples)
        bufferR = CircularBuffer(capacity: maxSamples)
        // Pre-build tap offsets with default params so the first process() call
        // (on the audio thread) never has to allocate.  Construction always
        // happens on the UI thread (inside SequencerEngine.setTrackDelay ->
        // DelayProcessor.updateType), before the effect reference is published to
        // the audio thread.  Const.sampleRate is fixed at 44100; same rate used
        // in updateParams (deliberate -- matches the session rate assumption).
        rebuildTaps(sampleRate: 44100)
    }

    func reset() {
        bufferL.clear()
        bufferR.clear()
        lpStateL = 0; lpStateR = 0
        dcPrevInL = 0; dcPrevOutL = 0
        dcPrevInR = 0; dcPrevOutR = 0
        crossfadeRemain = 0  // cancel any in-flight crossfade -- buffer is cleared
        crossfadeTotal  = 0
        // Rebuild tap offsets on the calling thread (UI/export thread -- callers are
        // SequencerEngine.exportLoop -> resetFXState, both UI-thread).
        // tapOffsets must be repopulated here because clear() zeroes the circular
        // buffer but does not touch tapOffsets; without a rebuild the next process()
        // call would read stale (possibly empty) offsets and produce no wet signal.
        // The defensive guard in process() would eventually catch a param mismatch,
        // but only if steps/taps/stepMs differ from the cached values -- which they
        // may not be after a plain reset with no param change.
        // The cache keys are updated inside rebuildTaps; we do NOT zero them first so
        // the current steps/taps/stepMs values drive the rebuild.
        rebuildTaps(sampleRate: 44100)
    }

    func updateParams(_ params: [String: Double]) {
        steps    = max(4, min(32, Int(params["dl_steps"]    ?? 16)))
        taps     = max(1, min(16, Int(params["dl_taps"]     ?? 5)))
        stepMs   = Float(params["dl_time"]     ?? 60)
        feedback = Float(params["dl_feedback"] ?? 0.4)
        tapDecay = Float(params["dl_decay"]    ?? 0.75)
        lpCutoff = Float(params["dl_filter"]   ?? 6000)
        mix      = Float(params["dl_mix"]      ?? 0.5)
        // Rebuild tap offsets here on the UI thread so process() never allocates.
        // If the tap layout changed, begin a one-block crossfade from the old set.
        rebuildTaps(sampleRate: 44100)  // Const.sampleRate is fixed at 44100; cache key has no sr
    }

    // MARK: - Tap rebuild (called eagerly from init, reset, and updateParams on UI thread)

    private func rebuildTaps(sampleRate: Int) {
        let sr = Float(sampleRate)

        // Clamp samplesPerStep so that steps*spp < capacity.
        // The highest offset written is the full-grid tap at (steps * spp), which
        // corresponds to slot 0 mapping (see slot-0 fix below).  Without the clamp,
        // a long sync setting (e.g. 1000 ms per step, 16 steps) would place
        // steps*spp = 16*44100 = 705600 > 352800-sample buffer; CircularBuffer.read
        // wraps, silently reversing echo order (wrap aliasing).
        // After clamp: the grid is compressed to fit the buffer while the relative
        // Euclidean pattern is preserved.  (steps-1)*spp taps also fit since they
        // are strictly smaller than steps*spp.
        let rawSpp = Int(stepMs * sr / 1000)
        let maxSppForGrid = (bufferCapacity - 1) / steps  // steps*spp < capacity
        let samplesPerStep = min(rawSpp, maxSppForGrid)

        let pattern = EuclideanGenerator(k: taps, n: steps).generate()

        // Capture current tap set before overwriting, for crossfade.
        // Only set up a crossfade if the layout actually changed (not on first build
        // or reset, where crossfadeRemain is already 0 and buffers are silent).
        let layoutChanged = (steps != cachedSteps || taps != cachedTaps || stepMs != cachedTime)
        if layoutChanged && cachedSteps > 0 && tapCount > 0 {
            // Copy current taps into the "previous" set.
            // prevTapOffsets/prevTapGains are preallocated to 16 -- no allocation.
            for i in 0..<tapCount {
                prevTapOffsets[i] = tapOffsets[i]
                prevTapGains[i]   = tapGains[i]
            }
            prevTapCount    = tapCount
            crossfadeRemain = 512  // one block; total also set for small-block continuity
            crossfadeTotal  = 512
        }

        cachedSteps = steps; cachedTaps = taps; cachedTime = stepMs

        // Build new tap offsets.
        // Slot-0 fix: Bjorklund always places a hit at slot 0 (the algorithm begins
        // distributing from the start of the pattern).  The old guard `i > 0` silently
        // dropped that hit, delivering N-1 echoes for a TAPS=N request.
        //
        // Resolution: map slot 0 to a full-grid tap at (steps * samplesPerStep).
        // This places the "first" Euclidean hit at the very end of the grid, which is
        // acoustically natural -- it becomes the longest (latest) echo, equivalent to
        // the grid wrapping around once.  All other active slots (i > 0) map to their
        // standard offsets (i * samplesPerStep) as before.
        //
        // Rationale for full-grid vs rotation: rotation would shift all taps uniformly
        // by one step, moving slot 0 to slot 1 position.  Full-grid tap is simpler
        // (one append, no re-indexing) and produces a clean "tail" echo at the grid
        // boundary, which is musically useful and easy to understand from the knob label.
        //
        // Per-tap gains are precomputed here (rather than at per-sample with pow()) to
        // avoid up to 16 pow() calls per sample in the render loop.
        // Pre-Task-3 cost: pow(tapDecay, Float(tapIdx)) called once per tap per sample.
        // At 44100 Hz with 16 taps: 705600 pow() calls/second; now 0.
        var newCount = 0
        var newOffsets = [Int](repeating: 0, count: 16)
        var newGains   = [Float](repeating: 0, count: 16)
        var tapIdx = 0
        // First pass: non-zero slots (i > 0) in slot order.
        for (i, active) in pattern.enumerated() {
            if active && i > 0 {
                newOffsets[newCount] = i * samplesPerStep
                newGains[newCount]   = pow(tapDecay, Float(tapIdx))
                newCount += 1
                tapIdx += 1
            }
        }
        // Slot 0 -> full-grid tap (appended last so it has the largest offset and
        // receives the highest tap-index gain decay, i.e. lowest amplitude).
        // The clamp on samplesPerStep above guarantees steps*spp < capacity,
        // so this offset is always safe to read.
        if pattern.first == true {
            newOffsets[newCount] = steps * samplesPerStep
            newGains[newCount]   = pow(tapDecay, Float(tapIdx))
            newCount += 1
        }

        // Emergency guard: if pattern produced no taps (should not happen with
        // taps >= 1, but defend against degenerate inputs), install a single tap
        // at one step offset.
        if newCount == 0 {
            newOffsets[0] = max(1, samplesPerStep)
            newGains[0]   = 1.0
            newCount = 1
        }

        // Write back.  tapOffsets/tapGains are also preallocated to 16 -- no allocation.
        for i in 0..<newCount {
            tapOffsets[i] = newOffsets[i]
            tapGains[i]   = newGains[i]
        }
        tapCount = newCount

        // Recompute tapGainSum from precomputed gains (sum of all tap gains).
        var gs: Float = 0
        for i in 0..<newCount { gs += newGains[i] }
        tapGainSum = max(1, gs)  // guard division; <=1 paths unchanged
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let steps    = self.steps
        let taps     = self.taps
        let stepMs   = self.stepMs
        let feedback = self.feedback
        let lpCutoff = self.lpCutoff
        let mix      = self.mix

        // Defensive rebuild: params can only diverge from cache via updateParams,
        // which already calls rebuildTaps on the UI thread before returning.  init
        // pre-builds defaults so the first process() call never reaches this path
        // either.  This guard is kept as a safety net against future code paths
        // that might update typed params without calling rebuildTaps.
        if steps != cachedSteps || taps != cachedTaps || stepMs != cachedTime {
            rebuildTaps(sampleRate: sampleRate)
        }

        // Per-block NaN flush: if either LP state or either buffer became poisoned,
        // clear all DSP state before continuing.  One poisoned sample re-poisons
        // every subsequent write via feedback, so we must also clear the buffers.
        // Basis: measured permanent-NaN in lpStateL when a single NaN enters.
        if !lpStateL.isFinite || !lpStateR.isFinite
            || !bufferL.read(offset: 1).isFinite
            || !bufferR.read(offset: 1).isFinite {
            bufferL.clear(); bufferR.clear()
            lpStateL = 0; lpStateR = 0
            dcPrevInL = 0; dcPrevOutL = 0
            dcPrevInR = 0; dcPrevOutR = 0
            crossfadeRemain = 0
            crossfadeTotal  = 0
        }

        // Effective feedback: normalise by tapGainSum so the total loop gain stays
        // below 1 when the tap weights alone would already exceed unity.
        // At default settings (taps=5, tapDecay=0.75):
        //   tapGainSum = sum(0.75^i, i=0..4) ~ 2.61 => fbEff ~ 0.15.
        //   Old defaults had loop gain feedback * tapGainSum ~ 0.4 * 2.61 ~ 1.05 --
        //   marginally divergent; the tail regrew ~17%/s (audit-measured 2026-06-12).
        //   fbEff makes default settings properly decay (loop gain 0.4).
        //   Sound change at defaults is intentional; full recalibration in Task 3
        //   (plan 2026-06-12).
        // At max knobs (taps=16, tapDecay=0.99): tapGainSum ~ 14 -> without this fix
        //   loop gain = 14*0.99 ~ 13.9 -> Inf at 9 s.  With fix fbEff = 0.99/14 ~ 0.07.
        // Settings with tapGainSum <= 1 are bit-identical to the old behaviour.
        let fbEff = feedback / tapGainSum

        // Wet normalisation: dividing the summed tap output by tapGainSum keeps the
        // effective wet level consistent regardless of tap count.  kWetTrim applies a
        // calibrated makeup gain (+5 dB, measured 2026-06-13) to bring the wet/dry
        // ratio to ~0 dB at default settings (measured -5.0 dB pre-trim, post Task 1).
        // The trim is a post-sum multiplier; it does NOT interact with fbEff or the
        // DC-blocker path.  See kWetTrim declaration for the calibration basis.
        let wetNorm = kWetTrim / tapGainSum

        let sr = Float(sampleRate)
        let lpCoeff = 1 - exp(-2 * Float.pi * lpCutoff / sr)
        // DC-block pole: 0.9995 gives -3 dB at ~3.5 Hz at 44100 Hz (removes steady offset,
        // transparent to audio content).
        let dcCoeff: Float = 0.9995

        // Local copies of crossfade state (read once; written at block end).
        // crossfadeRemain > 0 means we must blend the previous tap set into this block.
        // The ramp position is tracked as a fraction of crossfadeTotal so the ramp is
        // continuous across multiple small OS blocks.  With a total/done pair:
        //   done = crossfadeTotal - crossfadeRemain  (samples already consumed)
        //   t(i) = (done + i) / crossfadeTotal       (global ramp position)
        // This avoids the per-block t=0 restart that occurred when frameCount < 512:
        // before this fix each new block restarted the ramp from 0 because xfadeSamples
        // was taken from the already-decremented crossfadeRemain, not the original total.
        // Example with crossfadeTotal=512 and four 128-sample blocks:
        //   old: t restarts 0->0.248 four times -> discontinuous amplitude steps.
        //   new: t advances 0->0.248->0.498->0.748->0.998 -> smooth linear ramp.
        let xfadeTotal = crossfadeTotal  // 0 when no crossfade pending
        let xfadeDone  = xfadeTotal - crossfadeRemain  // samples already consumed

        for i in 0..<frameCount {
            let dryL = left[i]; let dryR = right[i]
            var wetL: Float = 0; var wetR: Float = 0

            if xfadeTotal > 0 && (xfadeDone + i) < xfadeTotal {
                // During crossfade: blend old and new tap sets.
                // rampOld: 1 -> 0 over xfadeTotal; rampNew: 0 -> 1 over xfadeTotal.
                // t is the global position in the crossfade (not restarted per block).
                let t = Float(xfadeDone + i) / Float(xfadeTotal)
                let rampOld: Float = 1.0 - t
                let rampNew: Float = t

                // New tap set contribution (destination).
                var wNewL: Float = 0; var wNewR: Float = 0
                for ti in 0..<tapCount {
                    let g = tapGains[ti]
                    wNewL += bufferL.read(offset: tapOffsets[ti]) * g
                    wNewR += bufferR.read(offset: tapOffsets[ti]) * g
                }

                // Old tap set contribution (source).
                var wOldL: Float = 0; var wOldR: Float = 0
                for ti in 0..<prevTapCount {
                    let g = prevTapGains[ti]
                    wOldL += bufferL.read(offset: prevTapOffsets[ti]) * g
                    wOldR += bufferR.read(offset: prevTapOffsets[ti]) * g
                }

                wetL = rampNew * wNewL + rampOld * wOldL
                wetR = rampNew * wNewR + rampOld * wOldR
            } else {
                // Steady state: use new tap set only.
                for ti in 0..<tapCount {
                    let g = tapGains[ti]
                    wetL += bufferL.read(offset: tapOffsets[ti]) * g
                    wetR += bufferR.read(offset: tapOffsets[ti]) * g
                }
            }

            lpStateL += lpCoeff * (wetL - lpStateL)
            lpStateR += lpCoeff * (wetR - lpStateR)

            // One-pole DC blocker on the feedback path: removes the standing DC
            // component that builds up with any asymmetric input signal.
            let fbInL = lpStateL * fbEff
            let fbInR = lpStateR * fbEff
            let dcOutL = fbInL - dcPrevInL + dcCoeff * dcPrevOutL
            let dcOutR = fbInR - dcPrevInR + dcCoeff * dcPrevOutR
            dcPrevInL = fbInL; dcPrevOutL = dcOutL
            dcPrevInR = fbInR; dcPrevOutR = dcOutR

            bufferL.write(dryL + dcOutL)
            bufferR.write(dryR + dcOutR)
            left[i] = dryL * (1 - mix) + wetL * wetNorm * mix
            right[i] = dryR * (1 - mix) + wetR * wetNorm * mix
        }

        // Decrement crossfade counter after processing the block.
        if crossfadeRemain > 0 {
            crossfadeRemain = max(0, crossfadeRemain - frameCount)
        }
    }
}
