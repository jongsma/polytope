import SwiftUI

/// Mutate / Randomise / Back icon cluster placed directly after the
/// pulldown it acts on (RHYTHM -> pattern, ENGINE -> sound).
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
            iconButton("wand.and.stars", label: "Mutate \(subject)", action: onMutate)
                .disabled(rollDisabled)
            iconButton("dice", label: "Randomise \(subject)", action: onRandomise)
                .disabled(rollDisabled)
            iconButton("arrow.uturn.backward",
                       label: "Back to previous \(subject) (undoes later edits too)",
                       action: onBack)
                .disabled(!canStepBack)
        }
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .accessibilityLabel(label)
        .tooltip(label)
    }
}
