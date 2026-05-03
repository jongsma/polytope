import SwiftUI

/// Circular swatch button + popover with the curated `TrackPalette`.
/// Sits next to the rename pill in `SoundEditor`. Selection wins over
/// the theme; "Default" row sets `customColor = nil` and the track
/// reverts to `theme.trackColor(name)`.
struct TrackColorPicker: View {
    @Bindable var patternView: PatternView
    let track: String
    @Environment(\.theme) private var theme
    @State private var showPalette = false

    private var resolvedColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }
    private var currentHex: String? { patternView.customColor(for: track) }

    var body: some View {
        Button { showPalette.toggle() } label: {
            Circle()
                .fill(resolvedColor)
                .frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Track colour")
        .popover(isPresented: $showPalette, arrowEdge: .bottom) {
            paletteContent.padding(12)
        }
    }

    @ViewBuilder
    private var paletteContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // "Default (theme)" row
            Button {
                patternView.setCustomColor(track: track, hex: nil)
                showPalette = false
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
                        .font(.mono(12))
                }
            }
            .buttonStyle(.plain)

            Divider()

            // 2 x 6 swatch grid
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
            showPalette = false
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
    }
}
