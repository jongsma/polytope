import Foundation
import Accelerate
import GroovyDSP

struct FXState {
    // Filter
    var filterOn: Bool = false
    var filterType: Int = 0       // 0=LP, 1=HP, 2=BP, 3=NOTCH
    var filterFreq: Float = 1000
    var filterRes: Float = 2.0
    var filterDrive: Float = 0
    var filterModel: Int = 0      // GDSP_FILTER_MODEL_*: 0=SVF, 1=LADDER, 2=SCREAM
    var filterSlope: Int = 0      // GDSP_FILTER_SLOPE_*: 0=12 dB, 1=24 dB
    var filterBass: Float = 1     // ladder and scream: 1 holds the passband under resonance
    var filterVoice: Int = 0      // GDSP_FILTER_VOICE_* (scream only): 0=CLIP, 1=DIODE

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

    /// This state with filter, crush and stutter switched off and every
    /// setting kept (filter model, slope, bass and voice included, so a
    /// ladder or scream filter does not engine-fade on un-bypass). The
    /// engine stores this for a bypassed lane.
    func bypassed() -> FXState {
        var s = self
        s.filterOn = false
        s.crushOn = false
        s.stutterOn = false
        return s
    }

    /// Copy the UI-owned controls from `state`, leaving the audio-thread
    /// state (crush hold, stutter buffers) alone. See `applyControls(_:)`.
    mutating func applyControls(from state: FXState) {
        applyControls(state.controls)
    }
}

/// The UI-owned filter / crush / stutter controls of an `FXState`: what
/// the UI thread hands to the audio thread, as their C struct (`gdsp`,
/// `GDSPFXControls`) through `SequencerEngine`'s per-track and master
/// `TripleBuffer<GDSPFXControls>`, adopted by the C++ chain
/// (`TrackFXChain.adopt`, `gdsp_fx_adopt_controls`) at the top of
/// `renderBlock`. Plain values only (no arrays or classes), so a copy is
/// free and holds nothing the writer could release.
struct FXControls: Equatable, Sendable {
    var filterOn: Bool
    var filterType: Int
    var filterFreq: Float
    var filterRes: Float
    var filterDrive: Float
    var filterModel: Int
    var filterSlope: Int
    var filterBass: Float
    var filterVoice: Int
    var crushOn: Bool
    var crushRate: Int
    var crushBits: Int
    var stutterOn: Bool
    var stutterLen: Int
}

extension FXState {
    /// The UI-owned controls of this state.
    var controls: FXControls {
        FXControls(
            filterOn: filterOn, filterType: filterType, filterFreq: filterFreq,
            filterRes: filterRes, filterDrive: filterDrive, filterModel: filterModel,
            filterSlope: filterSlope, filterBass: filterBass, filterVoice: filterVoice,
            crushOn: crushOn, crushRate: crushRate, crushBits: crushBits,
            stutterOn: stutterOn, stutterLen: stutterLen)
    }

    /// Copy the controls `c`, leaving the audio-thread state (crush hold,
    /// stutter buffers) alone. Resets the stutter capture when the length
    /// changes so the new division takes effect: clear the capture count
    /// only; never reassign the buffer arrays. The live path adopts in C++
    /// (`gdsp_fx_adopt_controls`, mirroring this); this runs on the audio
    /// thread only in `TrackFXChain.referenceMode` (tests), and must not
    /// allocate there.
    mutating func applyControls(_ c: FXControls) {
        filterOn = c.filterOn
        filterType = c.filterType
        filterFreq = c.filterFreq
        filterRes = c.filterRes
        filterDrive = c.filterDrive
        filterModel = c.filterModel
        filterSlope = c.filterSlope
        filterBass = c.filterBass
        filterVoice = c.filterVoice
        crushOn = c.crushOn
        crushRate = c.crushRate
        crushBits = c.crushBits
        if c.stutterLen != stutterLen {
            stutterCaptured = false
            stutterCaptureCount = 0
            stutterPos = 0
        }
        stutterOn = c.stutterOn
        stutterLen = c.stutterLen
    }
}

extension FXControls {
    /// The controls of a fresh `FXState()`, without allocating its
    /// stutter buffers.
    static let defaults = FXState().controls

    /// These controls with filter, crush and stutter switched off and every
    /// setting kept (see `FXState.bypassed()`).
    func bypassed() -> FXControls {
        var c = self
        c.filterOn = false
        c.crushOn = false
        c.stutterOn = false
        return c
    }

    /// From the C struct the C++ chain adopts (Bools as 0 / 1).
    init(_ c: GDSPFXControls) {
        self.init(
            filterOn: c.filterOn != 0, filterType: Int(c.filterType), filterFreq: c.filterFreq,
            filterRes: c.filterRes, filterDrive: c.filterDrive, filterModel: Int(c.filterModel),
            filterSlope: Int(c.filterSlope), filterBass: c.filterBass, filterVoice: Int(c.filterVoice),
            crushOn: c.crushOn != 0, crushRate: Int(c.crushRate), crushBits: Int(c.crushBits),
            stutterOn: c.stutterOn != 0, stutterLen: Int(c.stutterLen))
    }

    /// The C struct (`GDSPFXControls`): Bools as 0 / 1, every `Int` through
    /// `Int32(clamping:)`, so a corrupt preset's out-of-range value clamps
    /// instead of trapping at publish.
    var gdsp: GDSPFXControls {
        GDSPFXControls(
            filterOn: filterOn ? 1 : 0, filterType: Int32(clamping: filterType),
            filterFreq: filterFreq, filterRes: filterRes, filterDrive: filterDrive,
            filterModel: Int32(clamping: filterModel), filterSlope: Int32(clamping: filterSlope),
            filterBass: filterBass, filterVoice: Int32(clamping: filterVoice),
            crushOn: crushOn ? 1 : 0, crushRate: Int32(clamping: crushRate),
            crushBits: Int32(clamping: crushBits),
            stutterOn: stutterOn ? 1 : 0, stutterLen: Int32(clamping: stutterLen))
    }
}

/// Plain-value snapshot of an audio-owned `FXState` for tests: the
/// adopted controls plus the stutter and crush positions, without the
/// stutter buffers. Control fields read through (`snapshot.filterFreq`).
@dynamicMemberLookup
struct FXAudioSnapshot: Equatable, Sendable {
    let controls: FXControls
    let stutterCaptured: Bool
    let stutterCaptureCount: Int
    let stutterPos: Int
    let crushCounter: Int

    init(_ s: FXState) {
        self.init(controls: s.controls, stutterCaptured: s.stutterCaptured,
                  stutterCaptureCount: s.stutterCaptureCount, stutterPos: s.stutterPos,
                  crushCounter: s.crushCounter)
    }

    init(controls: FXControls, stutterCaptured: Bool, stutterCaptureCount: Int,
         stutterPos: Int, crushCounter: Int) {
        self.controls = controls
        self.stutterCaptured = stutterCaptured
        self.stutterCaptureCount = stutterCaptureCount
        self.stutterPos = stutterPos
        self.crushCounter = crushCounter
    }

    subscript<T>(dynamicMember keyPath: KeyPath<FXControls, T>) -> T {
        controls[keyPath: keyPath]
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

    /// The filter bank targets for one block: base knobs plus LFO offsets.
    static func filterParams(state: FXState, modulation: FXModulation?) -> GDSPFilterParams {
        filterParams(controls: state.controls, modulation: modulation)
    }

    /// `filterParams(state:modulation:)` from the controls alone.
    static func filterParams(controls c: FXControls, modulation: FXModulation?) -> GDSPFilterParams {
        let m = modulation ?? .zero
        return GDSPFilterParams(
            on: c.filterOn ? 1 : 0,
            model: Int32(clamping: c.filterModel),
            type: Int32(clamping: c.filterType),
            cutoffHz: Float(ModTarget.filterFreq.modulated(Double(c.filterFreq), by: m[.filterFreq])),
            res: Float(ModTarget.filterRes.modulated(Double(c.filterRes), by: m[.filterRes])),
            drive: Float(ModTarget.filterDrive.modulated(Double(c.filterDrive), by: m[.filterDrive])),
            slope: Int32(clamping: c.filterSlope),
            bass: Float(ModTarget.filterBass.modulated(Double(c.filterBass), by: m[.filterBass])),
            voice: Int32(clamping: c.filterVoice))
    }

    /// The four filter knobs (FREQ, RES, DRIVE, BASS) as knob positions
    /// plus their LFO offsets, unclamped: what the C++ envelope path moves
    /// further (ruling 9). Allocation-free.
    static func filterNorms(state: FXState, modulation: FXModulation?) -> (Float, Float, Float, Float) {
        let m = modulation ?? .zero
        func norm(_ target: ModTarget, _ base: Float) -> Float {
            guard let k = target.knob() else { return 0 }
            return Float(ParamCurve.normalise(Double(base), range: k.range, curve: k.curve) + m[target])
        }
        return (norm(.filterFreq, state.filterFreq), norm(.filterRes, state.filterRes),
                norm(.filterDrive, state.filterDrive), norm(.filterBass, state.filterBass))
    }

    /// `envelopes` / `track`: the voice pool whose trigger envelopes may
    /// move this track's filter (nil for the master); the filter then runs
    /// in sub-blocks in blocks where one is non-zero, else exactly as
    /// `filter.process`.
    static func process(
        left: inout [Float], right: inout [Float], count: Int,
        state: inout FXState, stepSamples: Int,
        filter: FilterBank, channel: Int,
        modulation: FXModulation? = nil,
        envelopes: StreamingVoices? = nil, track: Int = -1
    ) {
        // Filter: fresh targets every block (base + LFO offset in knob
        // space); the C++ bank ramps to them per sample, so a released
        // modulation can never leave the cutoff stuck.
        let params = filterParams(state: state, modulation: modulation)
        // A track channel always takes the envelope entry point (it runs
        // the single call itself while no envelope moves this filter), so
        // the bank records each block's knob positions for the next.
        if let envelopes, track >= 0 {
            filter.processEnv(channel: channel, left: &left, right: &right, count: count, params: params,
                              norm: filterNorms(state: state, modulation: modulation),
                              streaming: envelopes, track: track)
        } else {
            filter.process(channel: channel, left: &left, right: &right, count: count, params: params)
        }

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
