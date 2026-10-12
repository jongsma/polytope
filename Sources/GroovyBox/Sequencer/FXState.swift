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

/// Read-only view of one track's LFO offsets (normalised knob space,
/// bipolar), one per `ModTarget`. Points into a `ModOffsetTable` row;
/// `.zero` reads 0 everywhere. Copying is free and never allocates.
/// Only valid while the owning table is alive -- read it within the
/// block it was handed out for.
struct FXModulation: @unchecked Sendable {
    private let storage: UnsafePointer<Double>?

    init(storage: UnsafePointer<Double>?) {
        self.storage = storage
    }

    static let zero = FXModulation(storage: nil)

    @inline(__always)
    subscript(_ target: ModTarget) -> Double {
        guard let storage else { return 0 }
        return storage[target.index]
    }

    /// True if any offset in the row is non-zero (cheap skip).
    var hasAnyOffset: Bool {
        guard let storage else { return false }
        for i in 0..<ModTarget.count where storage[i] != 0 { return true }
        return false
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
                              state: inout FXState, stepSamples: Int,
                              lenOverride: Int? = nil) {
        guard state.stutterOn else { return }
        let len = lenOverride ?? state.stutterLen
        let stutterSamples = min(stepSamples * len, state.stutterBufferL.count)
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
        // Filter modulation: base + offset in knob space, then recalc the
        // biquad coefficients in place before processing.
        if let m = modulation, state.filterOn, (m[.filterFreq] != 0 || m[.filterRes] != 0) {
            let cutoffOverride: Float? = m[.filterFreq] != 0
                ? Float(ModTarget.filterFreq.modulated(Double(state.filterFreq), by: m[.filterFreq]))
                : nil
            let qOverride: Float? = m[.filterRes] != 0
                ? Float(ModTarget.filterRes.modulated(Double(state.filterRes), by: m[.filterRes]))
                : nil
            state.recalculateFilter(
                sampleRate: Float(Const.sampleRate),
                cutoffOverride: cutoffOverride,
                qOverride: qOverride
            )
        }
        applyFilter(left: &left, right: &right, count: count, state: &state)

        // Crusher modulation: integer params (stepped targets round).
        if let m = modulation, state.crushOn, (m[.crushRate] != 0 || m[.crushBits] != 0) {
            let rateOverride: Int? = m[.crushRate] != 0
                ? max(1, Int(ModTarget.crushRate.modulated(Double(state.crushRate), by: m[.crushRate])))
                : nil
            let bitsOverride: Int? = m[.crushBits] != 0
                ? max(1, Int(ModTarget.crushBits.modulated(Double(state.crushBits), by: m[.crushBits])))
                : nil
            applyCrush(left: &left, right: &right, count: count, state: &state,
                       rateOverride: rateOverride, bitsOverride: bitsOverride)
        } else {
            applyCrush(left: &left, right: &right, count: count, state: &state)
        }

        let lenOverride: Int? = (modulation.map { $0[.stutterLen] } ?? 0) != 0
            ? max(1, Int(ModTarget.stutterLen.modulated(Double(state.stutterLen),
                                                       by: modulation?[.stutterLen] ?? 0)))
            : nil
        applyStutter(left: &left, right: &right, count: count, state: &state,
                     stepSamples: stepSamples, lenOverride: lenOverride)
    }
}
