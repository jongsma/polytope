import Foundation

/// Step velocity as the UI shows it: 1...127 units. A step stores its
/// velocity as `Float` 0...1, written as `Float(units) / 127`, so 127 is
/// exactly 1.0 and an old session (all 1.0) reads 127 everywhere.
enum Velocity {
    static let maxUnits = 127

    /// Velocity of a newly switched-on step and of every step of a new or
    /// cleared track: 100 units. Loaded files keep their stored values.
    static let defaultUnits = 100

    /// `defaultUnits` as stored: `Float(100) / 127`.
    static let defaultStored: Float = stored(units: defaultUnits)

    /// Stored 0...1 -> 1...127, rounded (0.5 -> 64).
    static func units(_ stored: Float) -> Int {
        guard !stored.isNaN else { return maxUnits }
        let scaled = (min(max(stored, 0), 1) * Float(maxUnits)).rounded()
        return min(max(Int(scaled), 1), maxUnits)
    }

    /// 1...127 (clamped) -> `Float(units) / 127`; 127 -> exactly 1.0.
    static func stored(units: Int) -> Float {
        Float(min(max(units, 1), maxUnits)) / Float(maxUnits)
    }
}

/// Steps held for the VELOCITY knob: one track, ascending step order.
struct HeldSteps: Equatable {
    var track: String
    var steps: [Int]
}
