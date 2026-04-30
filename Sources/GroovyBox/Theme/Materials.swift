import SwiftUI

extension View {
    /// v0.7 chrome material. Liquid Glass on macOS 26+, `.regularMaterial`
    /// fallback on macOS 14 / 15. Centralised so the OS-version gate
    /// lives in one place -- call sites just say `.liquidGlassBackground()`.
    ///
    /// Default shape is `Capsule` (matches `.glassEffect()` default and
    /// fits the transport-bar pills cleanly). Pass `Rectangle()` or a
    /// `RoundedRectangle` for panel-sized chrome -- without an explicit
    /// shape the capsule's rounded ends bleed through on wide rectangular
    /// surfaces (e.g. the mixer window).
    @ViewBuilder
    func liquidGlassBackground<S: Shape>(in shape: S) -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(in: shape)
        } else {
            self.background(.regularMaterial, in: shape)
        }
    }

    @ViewBuilder
    func liquidGlassBackground() -> some View {
        self.liquidGlassBackground(in: Capsule())
    }

    /// Variant-aware panel background. System theme uses Liquid Glass /
    /// `.regularMaterial` clipped to a rectangle (panels are not pills);
    /// Catppuccin variants use their canonical opaque `theme.background`
    /// hex (the layered chrome relies on the solid fill underneath).
    @ViewBuilder
    func themePanelBackground(theme: Theme) -> some View {
        switch theme.variant {
        case .system:
            self.liquidGlassBackground(in: Rectangle())
        default:
            self.background(theme.background)
        }
    }
}
