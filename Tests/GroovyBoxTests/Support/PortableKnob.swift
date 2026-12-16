import GroovyDSP
@testable import GroovyBox

/// The C++ FX knob table's laws (`TrackFX.cpp` `normalise` / `denormalise`
/// / `modulateKnob`, and `Delay.cpp` `modulatedMs`) over the portable C
/// pins, as `PortableBiquad` mirrors the biquad factories (portable libm
/// follow-up, plan ruling 8 as corrected by R-1). The knob-table pins
/// compare the C++ against this bit for bit; Swift's `ModTarget.modulated`
/// / `ParamCurve` stay on Foundation for the display only, and are checked
/// to within 1 float ulp.
enum PortableKnob {
    /// `TrackFX.cpp` `normalise`: ParamCurve.normalise with the portable
    /// log and pow (Swift's `min` / `max`, as the C++ `swiftMin` /
    /// `swiftMax`).
    static func normalise(_ v: Double, lo: Double, hi: Double, curve: Double) -> Double {
        let span = hi - lo
        guard span > 0, v.isFinite else { return 0 }
        if curve == 0 {
            guard lo > 0, v > lo else { return 0 }
            return min(1, gdsp_portable_log_d(v / lo) / gdsp_portable_log_d(hi / lo))
        }
        let linear = min(1, max(0, (v - lo) / span))
        return curve == 1.0 ? linear : gdsp_portable_pow_d(linear, 1.0 / curve)
    }

    /// `TrackFX.cpp` `denormalise` (and `Envelope.h` `knobValue`, the same
    /// law for the filter's envelope targets).
    static func denormalise(_ n: Double, lo: Double, hi: Double, curve: Double) -> Double {
        let n = min(1, max(0, n))
        if curve == 0, lo > 0 {
            return lo * gdsp_portable_pow_d(hi / lo, n)
        }
        let shaped = curve == 1.0 ? n : gdsp_portable_pow_d(n, curve)
        return lo + shaped * (hi - lo)
    }

    /// `TrackFX.cpp` `modulateKnob`: `base` for a zero offset, else moved
    /// in knob space, rounded if `stepped` (the knob's `stepped` flag).
    static func modulated(_ base: Double, by off: Double, lo: Double, hi: Double, curve: Double,
                          stepped: Bool = false) -> Double {
        if off == 0 { return base }
        let v = denormalise(normalise(base, lo: lo, hi: hi, curve: curve) + off, lo: lo, hi: hi, curve: curve)
        return stepped ? v.rounded() : v
    }

    /// `modulated` on `target`'s knob for the delay / reverb type (the
    /// model's `ModTarget.knob(delayType:reverbType:)`, which
    /// `gdsp_fx_knob_typed` is pinned against); `base` when it has none.
    static func modulated(_ target: ModTarget, _ base: Double, by off: Double,
                          delayType: Int = 0, reverbType: Int = 0) -> Double {
        guard off != 0, let k = target.knob(delayType: delayType, reverbType: reverbType) else { return base }
        return modulated(base, by: off, lo: k.range.lowerBound, hi: k.range.upperBound, curve: k.curve,
                         stepped: target.behaviour == .stepped)
    }

    /// `a` within one float ulp (of `b`'s magnitude) of `b`; equal values,
    /// equal infinities and two NaNs pass. The ruling 8 bar for the
    /// Foundation model against the portable C++.
    static func withinFloatUlp(_ a: Double, _ b: Double) -> Bool {
        if a.bitPattern == b.bitPattern || a == b || (a.isNaN && b.isNaN) { return true }
        guard a.isFinite, b.isFinite else { return false }
        return abs(a - b) <= Double(Float(b).ulp)
    }

    /// `Delay.cpp` `modulatedMs` (DelayDivision.modulatedMs in the tests'
    /// Foundation reference) over the portable knob law.
    static func modulatedMs(baseMs: Double, sync: Bool, div: Double, bpm: Double,
                            timeOffset: Double, divOffset: Double,
                            delayType: Int, divTarget: ModTarget) -> Double {
        if sync {
            guard divOffset != 0 else { return baseMs }
            let idx = modulated(divTarget, div, by: divOffset, delayType: delayType)
            return DelayDivision.msAt(index: Int(idx), bpm: bpm)
        }
        return modulated(.dlTime, baseMs, by: timeOffset, delayType: delayType)
    }
}
