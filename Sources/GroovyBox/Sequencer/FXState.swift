import Foundation

struct FXState {
    // Filter
    var filterOn: Bool = false
    var filterType: Int = 0       // 0=LP, 1=HP, 2=BP
    var filterFreq: Float = 1000
    var filterRes: Float = 2.0
    var filter = BiquadFilter.lowpass(cutoff: 1000, sampleRate: 44100, q: 2.0)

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
        let sr = sampleRate
        switch filterType {
        case 1:
            filter = BiquadFilter.highpass(cutoff: filterFreq, sampleRate: sr, q: filterRes)
        case 2:
            filter = BiquadFilter.bandpass(center: filterFreq, bandwidth: filterFreq / filterRes, sampleRate: sr)
        default:
            filter = BiquadFilter.lowpass(cutoff: filterFreq, sampleRate: sr, q: filterRes)
        }
    }
}

enum FXProcessor {
    /// Apply filter to a stereo sample pair.
    static func applyFilter(left: Float, right: Float, state: inout FXState) -> (Float, Float) {
        guard state.filterOn else { return (left, right) }
        let l = state.filter.processSample(left)
        // Process right through same filter (mono-linked)
        // For true stereo we'd need two filter instances, but mono-linked is fine for DJ FX
        let r = state.filter.processSample(right)
        return (l, r)
    }

    /// Apply bit crusher to a stereo sample pair.
    static func applyCrush(left: Float, right: Float, state: inout FXState) -> (Float, Float) {
        guard state.crushOn else { return (left, right) }

        // Sample rate reduction: hold the value for crushRate samples
        state.crushCounter += 1
        if state.crushCounter >= state.crushRate {
            state.crushCounter = 0
            state.crushHoldL = left
            state.crushHoldR = right
        }

        // Bit depth reduction
        let levels = Float(1 << state.crushBits)
        let l = (state.crushHoldL * levels).rounded() / levels
        let r = (state.crushHoldR * levels).rounded() / levels

        return (l, r)
    }

    /// Apply stutter to a stereo sample pair.
    static func applyStutter(left: Float, right: Float, state: inout FXState, stepSamples: Int) -> (Float, Float) {
        guard state.stutterOn else { return (left, right) }

        let stutterSamples = stepSamples * state.stutterLen

        // Capture phase: fill the stutter buffer
        if !state.stutterCaptured {
            if state.stutterBufferL.count < stutterSamples {
                state.stutterBufferL.append(left)
                state.stutterBufferR.append(right)
                return (left, right)
            } else {
                state.stutterCaptured = true
                state.stutterPos = 0
            }
        }

        // Playback phase: loop the captured buffer
        guard !state.stutterBufferL.isEmpty else { return (left, right) }
        let idx = state.stutterPos % state.stutterBufferL.count
        let l = state.stutterBufferL[idx]
        let r = state.stutterBufferR[idx]
        state.stutterPos += 1

        return (l, r)
    }

    /// Apply full FX chain: filter -> crush -> stutter
    static func process(left: Float, right: Float, state: inout FXState, stepSamples: Int) -> (Float, Float) {
        var (l, r) = applyFilter(left: left, right: right, state: &state)
        (l, r) = applyCrush(left: l, right: r, state: &state)
        (l, r) = applyStutter(left: l, right: r, state: &state, stepSamples: stepSamples)
        return (l, r)
    }
}
