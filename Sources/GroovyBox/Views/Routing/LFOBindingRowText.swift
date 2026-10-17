import Foundation

/// Text for the LFO window's binding rows, kept out of the view so tests
/// can check it.
enum LFOBindingRowText {
    /// Bindings per LFO: forwards `LFO.maxBindings`, the cap
    /// `ModulationAssignState` and the "+ Add binding" button enforce.
    static let cap = LFO.maxBindings

    /// "Bindings 2/4".
    static func heading(count: Int) -> String { "Bindings \(count)/\(cap)" }

    /// Says what clicking the on/off switch will do.
    static func switchTooltip(enabled: Bool) -> String {
        enabled ? "Turn this binding off without losing it" : "Turn this binding back on"
    }

    static let switchAccessibilityLabel = "Binding on"
    static let removeTooltip = "Remove binding"
    static let removeAccessibilityLabel = "Remove binding"
}
