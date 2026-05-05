/// Drag-rate preset for `KnobView`. Multiplier scales the knob's drag
/// divisor (default 200): larger multiplier = slower drag, more
/// precision. Picked in Preferences -> Accessibility.
enum KnobDragSensitivity: String, CaseIterable, Codable, Identifiable, Sendable {
    case slow
    case medium
    case fast

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .slow:   return "Slow"
        case .medium: return "Medium"
        case .fast:   return "Fast"
        }
    }

    /// Multiplier applied to KnobView's drag divisor. Larger = slower
    /// drag (more pixels per unit of value change), more precise.
    var multiplier: Double {
        switch self {
        case .slow:   return 2.0
        case .medium: return 1.0
        case .fast:   return 0.5
        }
    }
}
