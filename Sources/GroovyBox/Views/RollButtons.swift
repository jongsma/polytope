import SwiftUI

/// Mutate / Randomise / Back icon cluster placed directly after the
/// pulldown it acts on (RHYTHM -> pattern, ENGINE -> sound). The pattern
/// cluster is part of `PatternToolbar`. Hover text: `PatternToolbarText`.
struct RollButtons: View {
    /// "pattern" or "sound" -- used in tooltips and accessibility labels.
    let subject: String
    let canStepBack: Bool
    let rollDisabled: Bool
    let onMutate: () -> Void
    let onRandomise: () -> Void
    let onBack: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ToolbarIconButton(symbol: "wand.and.stars",
                              text: PatternToolbarText.mutate(subject),
                              enabled: !rollDisabled, action: onMutate)
            ToolbarIconButton(symbol: "dice",
                              text: PatternToolbarText.randomise(subject),
                              enabled: !rollDisabled, action: onRandomise)
            ToolbarIconButton(symbol: "clock.arrow.circlepath",
                              text: PatternToolbarText.back(subject),
                              enabled: canStepBack, action: onBack)
        }
    }
}
