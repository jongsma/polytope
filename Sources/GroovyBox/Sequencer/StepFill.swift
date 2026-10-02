import Foundation

/// One-click fill presets for the Manual rhythm panel. A fill replaces
/// the row's on/off steps over the full pattern length; velocities and
/// notes are left alone (see `PatternView.applyFill`).
enum StepFill: CaseIterable, Hashable {
    case fourOnFloor, eighths, sixteenths, offbeat, backbeat, clear

    var label: String {
        switch self {
        case .fourOnFloor: return "4/4"
        case .eighths: return "8ths"
        case .sixteenths: return "16ths"
        case .offbeat: return "Offbeat"
        case .backbeat: return "Backbeat"
        case .clear: return "Clear"
        }
    }

    var help: String {
        switch self {
        case .fourOnFloor: return "Four-on-the-floor: every 4th step from step 1. Replaces the row."
        case .eighths: return "Eighths: every 2nd step from step 1. Replaces the row."
        case .sixteenths: return "Sixteenths: every step. Replaces the row."
        case .offbeat: return "Offbeat: every 4th step from step 3 (the off-beat hats). Replaces the row."
        case .backbeat: return "Backbeat: every 8th step from step 5 (snare on 2 and 4). Replaces the row."
        case .clear: return "Clear every step in the row."
        }
    }

    /// (start, interval) in 0-based steps; nil for `clear`.
    private var rule: (start: Int, interval: Int)? {
        switch self {
        case .fourOnFloor: return (0, 4)
        case .eighths: return (0, 2)
        case .sixteenths: return (0, 1)
        case .offbeat: return (2, 4)
        case .backbeat: return (4, 8)
        case .clear: return nil
        }
    }

    /// Step `i` is on when `i >= start && (i - start) % interval == 0`.
    func pattern(count: Int) -> [Bool] {
        guard count > 0 else { return [] }
        guard let rule else { return [Bool](repeating: false, count: count) }
        return (0..<count).map { $0 >= rule.start && ($0 - rule.start) % rule.interval == 0 }
    }
}
