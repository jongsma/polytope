import SwiftUI

extension Font {
    /// Monospaced system font for the editor's value-y text -- knob labels,
    /// section pills, the BPM display, and similar. Calling sites read as
    /// `.font(.mono(13, weight: .bold))` thanks to Swift type inference on
    /// the `.font(_:)` modifier.
    ///
    /// Single source of truth for typography until the v0.7 typography
    /// sub-project lands and replaces direct font calls with semantic
    /// tiers (title / section / control / value / caption / monoValue).
    static func mono(_ size: CGFloat, weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}
