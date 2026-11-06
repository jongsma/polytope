import Foundation
import GroovyDSP

// Pitch-shifting feedback delay (delay type 4). Each echo is shifted by
// `dl_shift` semitones (feedback echoes stack: +7 fifths, +12 octaves);
// SHIFT 0 is a plain delay with the FILTER in the feedback loop.
//
// The per-sample work runs in GroovyDSP (`PitchShift.cpp`): two read heads
// drift at the exact pitch ratio, crossfaded by one equal-sum clock, and
// each new grain is placed by a short cross-correlation search so held
// notes stay in tune and steady. This class is the `DelayEffect` adapter:
// typed params, LFO offsets and the MIX ramp per block, then one
// `gdsp_pitchshift_process` call. The C++ unit is created here (UI thread)
// and destroyed in `deinit`, which runs on the UI thread too, where the
// `DelayProcessor` hand-off frees its slots. The pre-2026-11 Swift engine
// was deleted after the A/B sign-off (its numbers: DELAY_EFFECTS.md).

final class PitchShiftDelay: DelayEffect {
    let name = "PitchShift"

    /// FDBK cap (knob, load clamp, adapter). Above 1 the loop runs away into
    /// a bounded wash; the C++ unit clamps to the same literal 1.2.
    static let maxFeedback = 1.2

    private let handle: OpaquePointer
    /// The rate the C++ unit was built for; `process`'s `sampleRate` is
    /// ignored (plan review 8: in the app both are `Const.sampleRate`).
    private let sampleRate: Int
    /// Unmodulated delay in samples, for `reset`.
    private var cachedDelay: Float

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

    init(sampleRate: Int) {
        self.sampleRate = sampleRate
        handle = gdsp_pitchshift_create(Int32(sampleRate))
        cachedDelay = Float(sampleRate) * 0.2  // default 200 ms
    }

    deinit { gdsp_pitchshift_destroy(handle) }

    /// The C++ unit (tests: stats and the search switch).
    var handleForTesting: OpaquePointer { handle }

    func reset() {
        gdsp_pitchshift_reset(handle, cachedDelay)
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
        feedback  = Float(min(Self.maxFeedback, max(0, params["dl_feedback"] ?? 0.5)))
        grainMs   = Float(max(10,   params["dl_grain"] ?? 60))
        filterHz  = Float(max(20,   params["dl_filter"] ?? 12000))
        mix       = Float(max(0, min(1, params["dl_mix"] ?? 0.5)))
        syncOn    = (params["dl_sync"] ?? 0) != 0
        divBase   = params["dl_div"] ?? 5
        bpm       = params["dl_bpm"] ?? 120
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate _: Int) {
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let shiftSemi = Float(ModTarget.dlShift.modulated(Double(self.shiftSemi), by: off.shift, delayType: 4))
        let feedback  = Float(ModTarget.dlFeedback.modulated(Double(self.feedback), by: off.feedback, delayType: 4))
        let grainMs   = Float(ModTarget.dlGrain.modulated(Double(self.grainMs), by: off.grain, delayType: 4))
        let filterHz  = Float(ModTarget.dlFilter.modulated(Double(self.filterHz), by: off.filter, delayType: 4))
        let mix       = Float(ModTarget.dlMix.modulated(Double(self.mix), by: off.mix, delayType: 4))
        let sr = Float(sampleRate)
        let maxDelay = Float(2 * sampleRate - 1)

        cachedDelay = min(delayMs / 1000 * sr, maxDelay)
        let effMs = DelayDivision.modulatedMs(
            baseMs: Double(delayMs), sync: syncOn, div: divBase, bpm: bpm,
            timeOffset: off.time, divOffset: off.div,
            delayType: 4, divTarget: .dlDivPitch)

        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)
        var p = GDSPPitchShiftParams(
            delaySamples: min(Float(effMs) / 1000 * sr, maxDelay),
            modulated: off.time != 0 || off.div != 0 ? 1 : 0,
            shiftSemis: shiftSemi,
            grainSamples: grainMs / 1000 * sr,
            feedback: feedback,
            filterHz: filterHz,
            mixStart: mixRamping ? mixRamp.current : mix,
            mixEnd: mix)
        if mixRamping { mixRamp.land() }

        let handle = self.handle
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_pitchshift_process(handle, l.baseAddress, r.baseAddress,
                                        Int32(min(frameCount, l.count, r.count)), &p)
            }
        }
    }
}

extension PitchShiftDelay {
    /// TIME plus the farthest a grain's start sits behind it
    /// (|1 - r| x GRAIN / 2) plus the search radius (10 ms), from the base
    /// params at `Const.sampleRate`: an echo can land that late.
    var longestDelaySamples: Int {
        let sr = Double(Const.sampleRate)
        let r = pow(2, Double(shiftSemi) / 12)
        let time = Double(delayMs) * sr / 1000
        let grain = Double(grainMs) * sr / 1000
        return Int(time + abs(1 - r) * grain / 2 + (0.010 * sr).rounded())
    }
}
