import Foundation

/// Text for the LFO window's binding rows, kept out of the view so tests
/// can check it.
enum LFOBindingRowText {
    /// Bindings per LFO: forwards `LFO.maxBindings`, the cap
    /// `ModulationAssignState` and the "+ Add binding" button enforce.
    static let cap = LFO.maxBindings

    /// "MODULATES 2/4" (0.9.1 addendum, goal 9): the section's track menus
    /// pick what the source moves, apart from what starts an envelope.
    static func heading(count: Int) -> String { "MODULATES \(count)/\(cap)" }

    /// Says what clicking the on/off switch will do.
    static func switchTooltip(enabled: Bool) -> String {
        enabled ? "Turn this binding off without losing it" : "Turn this binding back on"
    }

    static let switchAccessibilityLabel = "Binding on"
    static let removeTooltip = "Remove binding"
    static let removeAccessibilityLabel = "Remove binding"
}
