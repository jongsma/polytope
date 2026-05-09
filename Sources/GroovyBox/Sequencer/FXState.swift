import Foundation
import Accelerate

struct FXState {
    // Filter
    var filterOn: Bool = false
    var filterType: Int = 0       // 0=LP, 1=HP, 2=BP
    var filterFreq: Float = 1000
    var filterRes: Float = 2.0
    var filterL: VDSPBiquad? = nil
    var filterR: VDSPBiquad? = nil

    // Bit crusher
    var crushOn: Bool = false
    var crushRate: Int = 1
    var crushBits: Int = 16
    var crushHoldL: Float = 0
    var crushHoldR: Float = 0
    var crushCounter: Int = 0

    // Stutter
    // Buffers are pre-allocated at fixed capacity so the audio thread can
    // never trigger an Array realloc. The UI thread signals "re-capture"
    // by clearing stutterCaptureCount rather than re-assigning the array.
    var stutterOn: Bool = false
    var stutterLen: Int = 4
    var stutterBufferL: [Float] = Array(repeating: 0, count: Const.maxStutterSamples)
    var stutterBufferR: [Float] = Array(repeating: 0, count: Const.maxStutterSamples)
    var stutterCaptureCount: Int = 0
    var stutterPos: Int = 0
    var stutterCaptured: Bool = false

    mutating func recalculateFilter(
        sampleRate: Float,
        cutoffOverride: Float? = nil,
        qOverride: Float? = nil
    ) {
        let cutoff = cutoffOverride ?? filterFreq
        let q = qOverride ?? filterRes
        // Update coefficients in-place to preserve delay state (prevents crackle).
        // Only create new instances if filter type changed or filters don't exist yet.
        if let fL = filterL, let fR = filterR {
            switch filterType {
            case 1:
                fL.updateHighpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
                fR.updateHighpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            case 2:
                fL.updateBandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
                fR.updateBandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
            default:
                fL.updateLowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
                fR.updateLowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            }
        } else {
            switch filterType {
            case 1:
                filterL = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
                filterR = VDSPBiquad.highpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            case 2:
                filterL = VDSPBiquad.bandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
                filterR = VDSPBiquad.bandpass(center: cutoff, bandwidth: cutoff / q, sampleRate: sampleRate)
            default:
                filterL = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
                filterR = VDSPBiquad.lowpass(cutoff: cutoff, sampleRate: sampleRate, q: q)
            }
        }
    }
}

/// Per-block modulation offsets in normalized space (0..1) applied
/// to a single track's FX params. All four offsets are bipolar
/// (negative reduces, positive increases). Final value computed in
/// the audio path: clamp(baseNorm + offset, 0, 1) -> denormalize.
/// Defaults are zero so an unmodulated track produces the same audio
/// as before slice B.
struct FXModulation {
    var filterFreqOffset: Double = 0
    var filterResOffset: Double = 0
    var crushRateOffset: Double = 0
    var crushBitsOffset: Double = 0

    /// True if any offset is non-zero (cheap skip in the audio path).
    var hasAnyOffset: Bool {
        filterFreqOffset != 0 ||
        filterResOffset != 0 ||
        crushRateOffset != 0 ||
        crushBitsOffset != 0
    }
}

enum FXProcessor {

    static func applyFilter(left: inout [Float], right: inout [Float], count: Int, state: inout FXState) {
        guard state.filterOn else { return }
        if state.filterL == nil {
            state.recalculateFilter(sampleRate: Float(Const.sampleRate))
        }
        state.filterL?.processInPlace(&left, count: count)
        state.filterR?.processInPlace(&right, count: count)
    }

    static func applyCrush(
        left: inout [Float], right: inout [Float], count: Int,
        state: inout FXState,
        rateOverride: Int? = nil,
        bitsOverride: Int? = nil
    ) {
        guard state.crushOn else { return }
        let rate = rateOverride ?? state.crushRate
        let bits = bitsOverride ?? state.crushBits
        let levels = Float(1 << bits)
        for i in 0..<count {
            state.crushCounter += 1
            if state.crushCounter >= rate {
                state.crushCounter = 0
                state.crushHoldL = left[i]
                state.crushHoldR = right[i]
            }
            left[i] = (state.crushHoldL * levels).rounded() / levels
            right[i] = (state.crushHoldR * levels).rounded() / levels
        }
    }

    static func applyStutter(left: inout [Float], right: inout [Float], count: Int,
                              state: inout FXState, stepSamples: Int) {
        guard state.stutterOn else { return }
        let stutterSamples = min(stepSamples * state.stutterLen, state.stutterBufferL.count)
        guard stutterSamples > 0 else { return }
        // Short linear crossfade at both loop boundaries: kills the step
        // discontinuity that clicks hard on sustained/sine-heavy material.
        // Clamped to half the loop so the two fades never overlap.
        let xfade = min(64, stutterSamples / 2)
        for i in 0..<count {
            // End of loop: drop back into capture so the next cycle mirrors
            // the most recent live audio. Lets engine / sound-param changes
            // propagate within ~2 loop lengths instead of latching forever.
            if state.stutterCaptured && state.stutterPos >= stutterSamples {
                state.stutterCaptured = false
                state.stutterCaptureCount = 0
                state.stutterPos = 0
            }
            if !state.stutterCaptured {
                if state.stutterCaptureCount < stutterSamples {
                    state.stutterBufferL[state.stutterCaptureCount] = left[i]
                    state.stutterBufferR[state.stutterCaptureCount] = right[i]
                    state.stutterCaptureCount += 1
                    continue
                } else {
                    state.stutterCaptured = true
                    state.stutterPos = 0
                }
            }
            let liveL = left[i]
            let liveR = right[i]
            let bufL = state.stutterBufferL[state.stutterPos]
            let bufR = state.stutterBufferR[state.stutterPos]
            if xfade > 0 && state.stutterPos < xfade {
                // Loop start: fade live -> buffer.
                let t = Float(state.stutterPos) / Float(xfade)
                left[i] = (1 - t) * liveL + t * bufL
                right[i] = (1 - t) * liveR + t * bufR
            } else if xfade > 0 && stutterSamples - state.stutterPos <= xfade {
                // Loop end: fade buffer -> live so the next capture block
                // lines up with no step.
                let t = Float(stutterSamples - state.stutterPos) / Float(xfade)
                left[i] = t * bufL + (1 - t) * liveL
                right[i] = t * bufR + (1 - t) * liveR
            } else {
                left[i] = bufL
                right[i] = bufR
            }
            state.stutterPos += 1
        }
    }

    static func process(
        left: inout [Float], right: inout [Float], count: Int,
        state: inout FXState, stepSamples: Int,
        modulation: FXModulation? = nil
    ) {
        // Filter modulation: re-derive cutoff and q from base + offset in
        // normalized space, recalc biquad coefficients before processing.
        if let m = modulation, state.filterOn, (m.filterFreqOffset != 0 || m.filterResOffset != 0) {
            let cutoffOverride: Float?
            if m.filterFreqOffset != 0 {
                // 20...20000 Hz, curve 2.0 (matches KnobView).
                let baseLinear = (Double(state.filterFreq) - 20) / (20000 - 20)
                let baseNorm = baseLinear > 0 ? pow(baseLinear, 0.5) : 0
                let modNorm = max(0, min(1, baseNorm + m.filterFreqOffset))
                cutoffOverride = Float(20 + pow(modNorm, 2.0) * (20000 - 20))
            } else {
                cutoffOverride = nil
            }
            let qOverride: Float?
            if m.filterResOffset != 0 {
                // 0.5...20, curve 1.0 (linear).
                let baseNorm = (Double(state.filterRes) - 0.5) / (20 - 0.5)
                let modNorm = max(0, min(1, baseNorm + m.filterResOffset))
                qOverride = Float(0.5 + modNorm * (20 - 0.5))
            } else {
                qOverride = nil
            }
            state.recalculateFilter(
                sampleRate: Float(Const.sampleRate),
                cutoffOverride: cutoffOverride,
                qOverride: qOverride
            )
        }
        applyFilter(left: &left, right: &right, count: count, state: &state)

        // Crusher modulation: integer params, linear curve.
        if let m = modulation, state.crushOn, (m.crushRateOffset != 0 || m.crushBitsOffset != 0) {
            let rateOverride: Int?
            if m.crushRateOffset != 0 {
                let baseNorm = (Double(state.crushRate) - 1) / (44 - 1)
                let modNorm = max(0, min(1, baseNorm + m.crushRateOffset))
                rateOverride = max(1, Int((1.0 + modNorm * (44 - 1)).rounded()))
            } else {
                rateOverride = nil
            }
            let bitsOverride: Int?
            if m.crushBitsOffset != 0 {
                let baseNorm = (Double(state.crushBits) - 1) / (16 - 1)
                let modNorm = max(0, min(1, baseNorm + m.crushBitsOffset))
                bitsOverride = max(1, Int((1.0 + modNorm * (16 - 1)).rounded()))
            } else {
                bitsOverride = nil
            }
            applyCrush(left: &left, right: &right, count: count, state: &state,
                       rateOverride: rateOverride, bitsOverride: bitsOverride)
        } else {
            applyCrush(left: &left, right: &right, count: count, state: &state)
        }

        applyStutter(left: &left, right: &right, count: count, state: &state, stepSamples: stepSamples)
    }
}
