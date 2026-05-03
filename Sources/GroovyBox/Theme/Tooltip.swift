import SwiftUI

/// View modifier that emits SwiftUI's `.help(...)` only when the user's
/// `Preferences.tooltipsEnabled` toggle is on AND the text is non-empty.
/// Use via the `View.tooltip(_:)` extension below.
struct TooltipModifier: ViewModifier {
    let text: String
    @Environment(\.preferences) private var preferences

    func body(content: Content) -> some View {
        if preferences.tooltipsEnabled, !text.isEmpty {
            content.help(text)
        } else {
            content
        }
    }
}

extension View {
    /// Tooltip honouring the user's `Preferences.tooltipsEnabled`
    /// toggle. Use in place of SwiftUI's `.help(...)` everywhere in
    /// the app -- raw `.help(...)` bypasses the toggle. Passing nil
    /// or empty text is a no-op.
    func tooltip(_ text: String?) -> some View {
        modifier(TooltipModifier(text: text ?? ""))
    }
}
