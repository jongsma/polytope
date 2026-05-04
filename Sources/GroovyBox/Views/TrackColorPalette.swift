import SwiftUI

/// Inline palette grid: "Default (theme)" row + 2 × 6 swatch grid from
/// `TrackPalette.entries`. Used inside `TrackIdentityPopover` (and any
/// future surface that wants to expose the swatch picker without its
/// own anchor button). Calls `onPick` after a successful selection so
/// the parent popover can dismiss.
struct TrackColorPalette: View {
    @Bindable var patternView: PatternView
    let track: String
    /// Fired after the user picks a swatch or "Default". Parent uses
    /// this to dismiss its enclosing popover.
    var onPick: () -> Void = {}

    @Environment(\.theme) private var theme

    private var currentHex: String? { patternView.customColor(for: track) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // "Default (theme)" row
            Button {
                patternView.setCustomColor(track: track, hex: nil)
                onPick()
            } label: {
                HStack(spacing: 8) {
                    Circle()
                        .fill(theme.trackColor(track))
                        .frame(width: 22, height: 22)
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        .overlay {
                            if currentHex == nil {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(.black)
                            }
                        }
                    Text("Default")
                        .font(.mono(.body))
                }
            }
            .buttonStyle(.plain)
            .tooltip("Default (theme colour)")

            Divider()

            // 2 × 6 swatch grid
            VStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: 6) {
                        ForEach(0..<6, id: \.self) { col in
                            let entry = TrackPalette.entries[row * 6 + col]
                            swatchButton(entry: entry)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func swatchButton(entry: TrackPalette.Entry) -> some View {
        Button {
            patternView.setCustomColor(track: track, hex: entry.hex)
            onPick()
        } label: {
            Circle()
                .fill(entry.color)
                .frame(width: 28, height: 28)
                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                .overlay {
                    if currentHex?.lowercased() == entry.hex.lowercased() {
                        Image(systemName: "checkmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                    }
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(entry.label)
        .tooltip(entry.label)
    }
}
