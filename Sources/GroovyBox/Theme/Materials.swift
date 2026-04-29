import SwiftUI

extension View {
    /// v0.7 chrome material. Liquid Glass on macOS 26+, `.regularMaterial`
    /// fallback on macOS 14 / 15. Centralised so the OS-version gate
    /// lives in one place -- call sites just say `.liquidGlassBackground()`.
    ///
    /// Use for translucent surfaces that should track the OS appearance:
    /// transport bar pills, sheets, the mixer panel chrome, etc. Themed
    /// (Catppuccin) panel fills bypass this and go straight to the
    /// opaque hex from `Theme.background` -- see `themePanelBackground`.
    @ViewBuilder
    func liquidGlassBackground() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect()
        } else {
            self.background(.regularMaterial)
        }
    }

    /// Variant-aware panel background. System theme uses Liquid Glass /
    /// `.regularMaterial`; Catppuccin variants use their canonical opaque
    /// `theme.background` hex (the layered chrome relies on the solid
    /// fill underneath).
    @ViewBuilder
    func themePanelBackground(theme: Theme) -> some View {
        switch theme.variant {
        case .system:
            self.liquidGlassBackground()
        default:
            self.background(theme.background)
        }
    }
}
