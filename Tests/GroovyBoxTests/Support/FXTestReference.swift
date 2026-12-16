import Foundation
import GroovyDSP
@testable import GroovyBox

/// Swift statements of FX rules that the app now runs only in C++ (GroovyDSP).
/// The tests compare the C++ values against these. They moved here from
/// Sources once the app stopped calling them (post-migration clean-up A,
/// ruling 14).
extension FXProcessor {
    /// `filterParams(controls:modulation:)` from a whole `FXState`.
    static func filterParams(state: FXState, modulation: FXModulation?) -> GDSPFilterParams {
        filterParams(controls: state.controls, modulation: modulation)
    }

    /// The four filter knobs (FREQ, RES, DRIVE, BASS) as knob positions
    /// plus their LFO offsets, unclamped: what the C++ envelope path moves
    /// further (ruling 9; the C++ is `gdsp_fx_filter_targets`). The
    /// knob law is `PortableKnob`'s (portable libm follow-up, ruling 8),
    /// not Foundation's `ParamCurve`.
    static func filterNorms(state: FXState, modulation: FXModulation?) -> (Float, Float, Float, Float) {
        let m = modulation ?? .zero
        func norm(_ target: ModTarget, _ base: Float) -> Float {
            guard let k = target.knob() else { return 0 }
            return Float(PortableKnob.normalise(Double(base), lo: k.range.lowerBound, hi: k.range.upperBound,
                                                curve: k.curve) + m[target])
        }
        return (norm(.filterFreq, state.filterFreq), norm(.filterRes, state.filterRes),
                norm(.filterDrive, state.filterDrive), norm(.filterBass, state.filterBass))
    }
}

extension DelayDivision {
    /// Effective delay time in ms under LFO modulation. Unsynced: the
    /// `dlTime` offset moves `baseMs` along the type's TIME knob. Synced:
    /// the division offset steps the division index (the TIME offset is
    /// ignored, its knob is hidden). Zero offsets return `baseMs` exactly.
    /// The C++ `modulatedMs` (`Delay.cpp`) is the one the app runs.
    static func modulatedMs(baseMs: Double, sync: Bool, div: Double, bpm: Double,
                            timeOffset: Double, divOffset: Double,
                            delayType: Int, divTarget: ModTarget) -> Double {
        if sync {
            guard divOffset != 0 else { return baseMs }
            let idx = divTarget.modulated(div, by: divOffset, delayType: delayType)
            return msAt(index: Int(idx), bpm: bpm)
        }
        return ModTarget.dlTime.modulated(baseMs, by: timeOffset, delayType: delayType)
    }
}
