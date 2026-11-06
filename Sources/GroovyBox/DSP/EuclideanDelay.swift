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
    // Slot multiples of the previous tap set (capacity 16), read by the
    // modulated-time path: under TIME modulation a STEPS / TAPS change
    // crossfades from the old set at prevTapSlots * spp to the new one at
    // tapSlots * spp (A11).
    private var prevTapSlots: [Int]     = [Int](repeating: 0, count: 16)
    // True when the pending crossfade comes from a STEPS / TAPS change (the
    // slot sets differ). A TIME-only change under modulation needs none:
    // the glide carries it, as before.
    private var crossfadeSlots: Bool    = false
#if DEBUG
    /// Test-only: the last block took the modulated-time (glide) path.
    private(set) var debugGliding = false
#endif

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
    // Tempo sync (for LFO division modulation): `stepMs` already holds the
    // synced time; these let the division offset step the index.
    private var syncOn: Bool = false
    private var divBase: Double = 5
    private var bpm: Double = 120

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var feedback: Double = 0
        var decay: Double = 0
        var filter: Double = 0
        var time: Double = 0
        var div: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Slot multiple of each active tap (tap offset = slot * samplesPerStep),
    // preallocated to 16 like tapOffsets; read by the modulated time path.
    private var tapSlots: [Int] = [Int](repeating: 0, count: 16)
    /// The Euclidean pattern of `patternSteps` / `patternTaps` (capacity
    /// 32, never reassigned). On the live path a steps / taps change
    /// arrives as a prepared `EuclideanLayout` that `updateParams(_:prepared:)`
    /// copies in; only the off-thread paths (init, plain `updateParams`)
    /// generate it themselves.
    private var patternBuf: [Bool] = [Bool](repeating: false, count: 32)
    private var patternSteps: Int = 0
    private var patternTaps: Int = 0
    /// `rebuildTaps` scratch, capacity 16, never reassigned.
    private var newOffsets: [Int] = [Int](repeating: 0, count: 16)
    private var newGains: [Float] = [Float](repeating: 0, count: 16)
    private var newSlots: [Int] = [Int](repeating: 0, count: 16)
    // Unmodulated samples-per-step from the last rebuildTaps.
    private var baseSpp: Float = 0
    // Gliding samples-per-step for TIME modulation (tape-style bend).
    private var sppSlew = SlewedLength(0)
    // baseSpp as last seen by process (audio thread). A base change while
    // the slew rests on the old base snaps it, so an unmodulated TIME knob
    // change keeps the tap-set crossfade instead of starting a glide.
    private var slewBase: Float = 0
    // Decay the current tapGains were computed from.
    private var lastGainDecay: Float = 0.75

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
        // Pre-build the pattern and tap offsets with default params so the
        // first process() call (on the audio thread) never has to allocate.
        // Construction happens on the UI thread (`DelayProcessor` builds the
        // effect and publishes it in a `DelayConfig`). Const.sampleRate is
        // fixed at 44100; same rate used in updateParams (deliberate --
        // matches the session rate assumption).
        generatePatternIfNeeded()
        rebuildTaps(sampleRate: 44100)
        sppSlew.reset(to: baseSpp)
        slewBase = baseSpp
    }

    func reset() {
        bufferL.clear()
        bufferR.clear()
        lpStateL = 0; lpStateR = 0
        dcPrevInL = 0; dcPrevOutL = 0
        dcPrevInR = 0; dcPrevOutR = 0
        crossfadeRemain = 0  // cancel any in-flight crossfade -- buffer is cleared
        crossfadeTotal  = 0
        crossfadeSlots  = false
        off = Offsets()
        mixRamp.reset()
        // Rebuild tap offsets on the calling thread (quiescent: no render
        // running, e.g. SequencerEngine.clearFXTails; export builds fresh
        // processors). No allocation: the pattern is already buffered.
        // tapOffsets must be repopulated here because clear() zeroes the circular
        // buffer but does not touch tapOffsets; without a rebuild the next process()
        // call would read stale (possibly empty) offsets and produce no wet signal.
        // The defensive guard in process() would eventually catch a param mismatch,
        // but only if steps/taps/stepMs differ from the cached values -- which they
        // may not be after a plain reset with no param change.
        // The cache keys are updated inside rebuildTaps; we do NOT zero them first so
        // the current steps/taps/stepMs values drive the rebuild.
        rebuildTaps(sampleRate: 44100)
        sppSlew.reset(to: baseSpp)
        slewBase = baseSpp
    }

    /// The clamped steps / taps `params` select (as `updateParams` reads them).
    static func layoutKey(_ params: [String: Double]) -> (steps: Int, taps: Int) {
        (max(4, min(32, Int(params["dl_steps"] ?? 16))),
         max(1, min(16, Int(params["dl_taps"] ?? 5))))
    }

    /// UI thread: a new `EuclideanLayout` when there is no previous params
    /// or the clamped steps / taps changed; nil otherwise (the processor
    /// carries the previous layout forward).
    static func prepare(_ params: [String: Double], previous: [String: Double]?,
                        sampleRate: Int) -> AnyObject? {
        let key = layoutKey(params)
        if let previous {
            let old = layoutKey(previous)
            if old.steps == key.steps && old.taps == key.taps { return nil }
        }
        return EuclideanLayout(steps: key.steps, taps: key.taps)
    }

    /// Off the audio thread (tests, standalone use): generates the pattern
    /// itself when steps / taps changed.
    func updateParams(_ params: [String: Double]) {
        readParams(params)
        generatePatternIfNeeded()
        rebuildTaps(sampleRate: 44100)  // Const.sampleRate is fixed at 44100; cache key has no sr
    }

    /// Audio thread, at adoption: the layout for these steps / taps comes
    /// prepared (`prepare`, carried forward by the processor), so nothing
    /// allocates. The layout is copied into `patternBuf`, never stored.
    func updateParams(_ params: [String: Double], prepared: AnyObject?) {
        readParams(params)
        if let layout = prepared as? EuclideanLayout,
           layout.steps == steps, layout.taps == taps {
            if patternSteps != steps || patternTaps != taps {
                for i in 0..<steps { patternBuf[i] = layout.pattern[i] }
                patternSteps = steps
                patternTaps = taps
            }
        } else {
            // Not reached through the processor; correct, but allocates.
            generatePatternIfNeeded()
        }
        rebuildTaps(sampleRate: 44100)
    }

    /// Off the audio thread: regenerate `patternBuf` when steps / taps changed.
    private func generatePatternIfNeeded() {
        guard steps != patternSteps || taps != patternTaps else { return }
        let generated = EuclideanGenerator(k: taps, n: steps).generate()
        for i in 0..<steps { patternBuf[i] = generated[i] }
        patternSteps = steps
        patternTaps = taps
    }

    private func readParams(_ params: [String: Double]) {
        (steps, taps) = Self.layoutKey(params)
        stepMs   = Float(params["dl_time"]     ?? 60)
        // `dl_feedback` is shared by every delay type (PITCH runs to 1.2);
        // Euclidean keeps its own knob maximum.
        feedback = Float(min(0.9, params["dl_feedback"] ?? 0.4))
        tapDecay = Float(params["dl_decay"]    ?? 0.75)
        lpCutoff = Float(params["dl_filter"]   ?? 6000)
        mix      = Float(params["dl_mix"]      ?? 0.5)
        syncOn   = (params["dl_sync"] ?? 0) != 0
        divBase  = params["dl_div"] ?? 5
        bpm      = params["dl_bpm"] ?? 120
    }

    // MARK: - Tap rebuild
    //
    // Called from init and reset (off the audio thread) and from both
    // updateParams paths; on the live path that is the audio thread, at
    // adoption. Reads `patternBuf` and writes preallocated arrays only: no
    // allocation, lock or free.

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

        // `patternBuf` holds the pattern of `steps` / `taps` (callers
        // ensure it); if a rebuild changed the layout, begin a one-block
        // crossfade from the old set. No allocation.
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
                prevTapSlots[i]   = tapSlots[i]
            }
            prevTapCount    = tapCount
            crossfadeRemain = 512  // one block; total also set for small-block continuity
            crossfadeTotal  = 512
            crossfadeSlots  = steps != cachedSteps || taps != cachedTaps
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
        for i in 0..<16 { newOffsets[i] = 0; newGains[i] = 0; newSlots[i] = 0 }
        var tapIdx = 0
        // First pass: non-zero slots (i > 0) in slot order.
        for i in 0..<steps {
            if patternBuf[i] && i > 0 {
                newOffsets[newCount] = i * samplesPerStep
                newSlots[newCount]   = i
                newGains[newCount]   = pow(tapDecay, Float(tapIdx))
                newCount += 1
                tapIdx += 1
            }
        }
        // Slot 0 -> full-grid tap (appended last so it has the largest offset and
        // receives the highest tap-index gain decay, i.e. lowest amplitude).
        // The clamp on samplesPerStep above guarantees steps*spp < capacity,
        // so this offset is always safe to read.
        if patternBuf[0] {
            newOffsets[newCount] = steps * samplesPerStep
            newSlots[newCount]   = steps
            newGains[newCount]   = pow(tapDecay, Float(tapIdx))
            newCount += 1
        }

        // Emergency guard: if pattern produced no taps (should not happen with
        // taps >= 1, but defend against degenerate inputs), install a single tap
        // at one step offset.
        if newCount == 0 {
            newOffsets[0] = max(1, samplesPerStep)
            newGains[0]   = 1.0
            newSlots[0]   = 1
            newCount = 1
        }

        // Write back.  tapOffsets/tapGains are also preallocated to 16 -- no allocation.
        for i in 0..<newCount {
            tapOffsets[i] = newOffsets[i]
            tapGains[i]   = newGains[i]
            tapSlots[i]   = newSlots[i]
        }
        tapCount = newCount
        baseSpp = Float(samplesPerStep)
        lastGainDecay = tapDecay

        // Recompute tapGainSum from precomputed gains (sum of all tap gains).
        var gs: Float = 0
        for i in 0..<newCount { gs += newGains[i] }
        tapGainSum = max(1, gs)  // guard division; <=1 paths unchanged
    }

    /// Rewrite the per-tap gains for a modulated decay, in the same order
    /// and with the same formula as `rebuildTaps`. Audio thread; no allocation.
    private func retuneGains(decay: Float) {
        var gs: Float = 0
        for i in 0..<tapCount {
            let g = pow(decay, Float(i))
            tapGains[i] = g
            gs += g
        }
        tapGainSum = max(1, gs)
        lastGainDecay = decay
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.dlMix]
        off.feedback = mod[.dlFeedback]
        off.decay = mod[.dlDecay]
        off.filter = mod[.dlFilter]
        off.time = mod[.dlTime]
        off.div = mod[.dlDivEuclid]
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let steps    = self.steps
        let taps     = self.taps
        let stepMs   = self.stepMs
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero).
        let feedback = Float(ModTarget.dlFeedback.modulated(Double(self.feedback), by: off.feedback, delayType: 1))
        let lpCutoff = Float(ModTarget.dlFilter.modulated(Double(self.lpCutoff), by: off.filter, delayType: 1))
        let mix      = Float(ModTarget.dlMix.modulated(Double(self.mix), by: off.mix, delayType: 1))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)
        let decay    = Float(ModTarget.dlDecay.modulated(Double(tapDecay), by: off.decay, delayType: 1))

        // Defensive rebuild: params can only diverge from cache via updateParams,
        // which already calls rebuildTaps (at adoption, before this block's
        // process).  init pre-builds defaults so the first process() call never
        // reaches this path either.  This guard is kept as a safety net against
        // future code paths that might update typed params without calling
        // rebuildTaps; it does not allocate.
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

        if decay != lastGainDecay {
            retuneGains(decay: decay)
        }

        // TIME modulation: glide samples-per-step toward the modulated value.
        // An unchanged time targets the exact integer base spp so the glide
        // settles and hands back to the integer-read path below.
        let sr = Float(sampleRate)
        // Snap only for an unmodulated knob turn; under modulation the
        // glide carries the slew to the new base.
        if baseSpp != slewBase {
            if off.time == 0 && off.div == 0 && sppSlew.isSettled(at: slewBase) {
                sppSlew.reset(to: baseSpp)
            }
            slewBase = baseSpp
        }
        let effMs = DelayDivision.modulatedMs(
            baseMs: Double(stepMs), sync: syncOn, div: divBase, bpm: bpm,
            timeOffset: off.time, divOffset: off.div,
            delayType: 1, divTarget: .dlDivEuclid)
        let targetSpp: Float = Float(effMs) == stepMs
            ? baseSpp
            : min(Float(effMs) * sr / 1000, Float((bufferCapacity - 1) / steps))
        let glide = targetSpp != baseSpp || !sppSlew.isSettled(at: baseSpp)
        let sppMaxStep = SlewedLength.maxStepPerSample / Float(steps)
        if glide {
            // A TIME-only change: the glide replaces the tap-set crossfade.
            // A STEPS / TAPS change keeps it: the glide path crossfades the
            // old and new slot sets at the gliding spp (A11).
            if !crossfadeSlots {
                crossfadeRemain = 0
                crossfadeTotal  = 0
            }
        } else {
            sppSlew.reset(to: baseSpp)
        }
#if DEBUG
        debugGliding = glide
#endif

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

            if glide {
                // Modulated time: every tap reads at slot * spp; the farthest
                // tap (slot == steps) moves at most maxStepPerSample.
                let spp = sppSlew.next(toward: targetSpp, maxStep: sppMaxStep)
                for ti in 0..<tapCount {
                    let g = tapGains[ti]
                    let o = Float(tapSlots[ti]) * spp
                    wetL += bufferL.readLinear(offset: o) * g
                    wetR += bufferR.readLinear(offset: o) * g
                }
                if xfadeTotal > 0 && (xfadeDone + i) < xfadeTotal {
                    // A STEPS / TAPS change during the glide: the same
                    // linear ramp as the unmodulated crossfade, with the old
                    // set read at its own slots on the gliding spp (A11).
                    let t = Float(xfadeDone + i) / Float(xfadeTotal)
                    var wOldL: Float = 0; var wOldR: Float = 0
                    for ti in 0..<prevTapCount {
                        let g = prevTapGains[ti]
                        // The old set may have more steps than the new
                        // spp clamp allows for; keep its reads in the buffer.
                        let o = min(Float(prevTapSlots[ti]) * spp, Float(bufferCapacity - 2))
                        wOldL += bufferL.readLinear(offset: o) * g
                        wOldR += bufferR.readLinear(offset: o) * g
                    }
                    wetL = t * wetL + (1.0 - t) * wOldL
                    wetR = t * wetR + (1.0 - t) * wOldR
                }
            } else if xfadeTotal > 0 && (xfadeDone + i) < xfadeTotal {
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
            let mixNow = mixRamping ? mixRamp.next() : mix
            left[i] = dryL * (1 - mixNow) + wetL * wetNorm * mixNow
            right[i] = dryR * (1 - mixNow) + wetR * wetNorm * mixNow
        }
        if mixRamping { mixRamp.land() }

        // Decrement crossfade counter after processing the block.
        if crossfadeRemain > 0 {
            crossfadeRemain = max(0, crossfadeRemain - frameCount)
        }
    }
}

extension EuclideanDelay {
    /// The full-grid tap: `steps` steps of the (buffer-clamped) step length.
    var longestDelaySamples: Int {
        let spp = min(Int(stepMs * Float(Const.sampleRate) / 1000), (bufferCapacity - 1) / steps)
        return steps * spp
    }
}

/// The Euclidean tap pattern for one steps / taps pair, built on the UI
/// thread by `EuclideanDelay.prepare` and carried in the delay's published
/// config; the effect copies it and never keeps a reference.
final class EuclideanLayout {
    let steps: Int
    let taps: Int
    let pattern: [Bool]

    init(steps: Int, taps: Int) {
        self.steps = steps
        self.taps = taps
        pattern = EuclideanGenerator(k: taps, n: steps).generate()
    }
}
