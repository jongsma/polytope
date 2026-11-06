import Foundation

/// The unit an engine param is shown in under its knob. Declared per
/// engine (`SynthEngine.paramUnits`), because param keys are not unique
/// across engines (`body_spread` is milliseconds in LayeredTransient and an
/// exponent in Modal). Display-only: the C++ side never formats.
enum ParamUnit: Equatable, Sendable {
    /// Frequency in hertz.
    case hz
    /// Time stored in milliseconds.
    case ms
    /// Time stored in seconds: "ms" below 999.5 ms, "1.00s" and up from there.
    case seconds
    /// Abstract 0..1 amount, shown as a percentage.
    case percent
    /// A 0..1 amount whose range is narrow near 1 (damping): two decimals.
    case percentFine
    /// A ratio or gain, such as DRIVE ("2.50x").
    case multiplier
    /// A whole count; truncated as the engines truncate it.
    case count
    /// A pitch interval in semitones ("12.0 st").
    case semitones
    /// A Tune knob: signed semitones (`TuneFormat`).
    case tune
    /// A plain number with no unit (an exponent).
    case number
    /// A menu param: the menu label.
    case choice
}

/// The knob value formatter, shared by the FX knobs and the engine knobs:
/// "1.2k" for >= 1000, integer for >= 100, one decimal for >= 10, two
/// decimals below. The unit is appended with no space.
enum KnobReadout {
    static func format(_ scaled: Double, unit: String?) -> String {
        let absVal = abs(scaled)
        let formatted: String
        if absVal >= 1000 {
            formatted = String(format: "%.1fk", scaled / 1000)
        } else if absVal >= 100 {
            formatted = String(format: "%.0f", scaled)
        } else if absVal >= 10 {
            formatted = String(format: "%.1f", scaled)
        } else {
            formatted = String(format: "%.2f", scaled)
        }
        if let unit { return formatted + unit }
        return formatted
    }
}

extension ParamUnit {
    /// The readout for stored param `value`. `range` and `labels` are used
    /// only by `.choice` (same index math as the Sound editor's menus).
    func readout(_ value: Double, range: ClosedRange<Double>, labels: [String]?) -> String {
        switch self {
        case .hz:
            return KnobReadout.format(value, unit: "Hz")
        case .ms:
            return KnobReadout.format(value, unit: "ms")
        case .seconds:
            // Below 999.5 ms, so a value just under 1 s never reads "1000ms".
            if value * 1000 < 999.5 { return KnobReadout.format(value * 1000, unit: "ms") }
            return String(format: "%.2fs", value)
        case .percent:
            return KnobReadout.format(value * 100, unit: "%")
        case .percentFine:
            return String(format: "%.2f%%", value * 100)
        case .multiplier:
            return KnobReadout.format(value, unit: "x")
        case .count:
            return "\(Int(value))"
        case .semitones:
            return String(format: "%.1f st", value)
        case .tune:
            return TuneFormat.label(value)
        case .number:
            return KnobReadout.format(value, unit: nil)
        case .choice:
            let index = Int(value) - Int(range.lowerBound)
            if let labels, labels.indices.contains(index) { return labels[index] }
            return "\(Int(value))"
        }
    }
}

extension SynthEngine {
    /// The knob readout for `key` at `value`, or nil when the key has no unit.
    func paramReadout(_ key: String, value: Double) -> String? {
        guard let unit = paramUnits[key] else { return nil }
        let range = paramRanges[key] ?? value...value
        return unit.readout(value, range: range, labels: discreteParams[key])
    }
}
