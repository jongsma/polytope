import Foundation

/// Knob-position mapping shared by `KnobView`, `SoundEditor` and the
/// randomisers, so a roll moves params the way dragging a knob would.
/// Normalised position `n` maps to `lower + n^curve * span`, or
/// `lower * (upper/lower)^n` for `exponential`.
enum ParamCurve {
    /// Curve value for an exponential law: equal knob travel per octave
    /// (`lower * (upper / lower)^n`). Needs a positive lower bound.
    static let exponential: Double = 0

    /// Curve exponent for an engine param key: 2.0 (fine control at the
    /// low end) for decay / time / pitch / freq keys and ks_ring, else linear.
    static func knobCurve(for key: String) -> Double {
        if key.contains("decay") || key.contains("time") || key == "ks_ring" { return 2.0 }
        if key.contains("pitch") || key.contains("freq") { return 2.0 }
        return 1.0
    }

    /// Value -> knob position in 0...1. Values outside `range` clamp to
    /// the nearest end; a zero-width range maps to 0.
    static func normalise(_ value: Double, range: ClosedRange<Double>, curve: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0, value.isFinite else { return 0 }
        if curve == exponential {
            guard range.lowerBound > 0, value > range.lowerBound else { return 0 }
            return min(1, log(value / range.lowerBound) / log(range.upperBound / range.lowerBound))
        }
        let linear = min(1, max(0, (value - range.lowerBound) / span))
        return curve == 1.0 ? linear : pow(linear, 1.0 / curve)
    }

    /// Knob position (clamped to 0...1) -> value.
    static func denormalise(_ norm: Double, range: ClosedRange<Double>, curve: Double) -> Double {
        let n = min(1, max(0, norm))
        if curve == exponential, range.lowerBound > 0 {
            return range.lowerBound * pow(range.upperBound / range.lowerBound, n)
        }
        let shaped = curve == 1.0 ? n : pow(n, curve)
        return range.lowerBound + shaped * (range.upperBound - range.lowerBound)
    }
}
