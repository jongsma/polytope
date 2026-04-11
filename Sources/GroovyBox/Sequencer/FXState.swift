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
    var stutterOn: Bool = false
    var stutterLen: Int = 4
    var stutterBufferL: [Float] = []
    var stutterBufferR: [Float] = []
    var stutterPos: Int = 0
    var stutterCaptured: Bool = false

    mutating func recalculateFilter(sampleRate: Float) {
        // Update coefficients in-place to preserve delay state (prevents crackle).
        // Only create new instances if filter type changed or filters don't exist yet.
        if let fL = filterL, let fR = filterR {
            switch filterType {
            case 1:
                fL.updateHighpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
                fR.updateHighpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            case 2:
                fL.updateBandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
                fR.updateBandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
            default:
                fL.updateLowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
                fR.updateLowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            }
        } else {
            switch filterType {
            case 1:
                filterL = VDSPBiquad.highpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
                filterR = VDSPBiquad.highpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            case 2:
                filterL = VDSPBiquad.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
                filterR = VDSPBiquad.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sampleRate)
            default:
                filterL = VDSPBiquad.lowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
                filterR = VDSPBiquad.lowpass(cutoff: filterFreq, sampleRate: sampleRate, q: filterRes)
            }
        }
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

    static func applyCrush(left: inout [Float], right: inout [Float], count: Int, state: inout FXState) {
        guard state.crushOn else { return }
        let levels = Float(1 << state.crushBits)
        for i in 0..<count {
            state.crushCounter += 1
            if state.crushCounter >= state.crushRate {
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
        let stutterSamples = stepSamples * state.stutterLen
        for i in 0..<count {
            if !state.stutterCaptured {
                if state.stutterBufferL.count < stutterSamples {
                    state.stutterBufferL.append(left[i])
                    state.stutterBufferR.append(right[i])
                    continue
                } else {
                    state.stutterCaptured = true
                    state.stutterPos = 0
                }
            }
            guard !state.stutterBufferL.isEmpty else { continue }
            let idx = state.stutterPos % state.stutterBufferL.count
            left[i] = state.stutterBufferL[idx]
            right[i] = state.stutterBufferR[idx]
            state.stutterPos += 1
        }
    }

    static func process(left: inout [Float], right: inout [Float], count: Int,
                         state: inout FXState, stepSamples: Int) {
        applyFilter(left: &left, right: &right, count: count, state: &state)
        applyCrush(left: &left, right: &right, count: count, state: &state)
        applyStutter(left: &left, right: &right, count: count, state: &state, stepSamples: stepSamples)
    }
}
