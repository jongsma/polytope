import SwiftUI

/// Track-identity popover: rename TextField + colour palette. Anchored
/// to the track-name pill in `TrackRow`; opened via double-click or
/// right-click context menu. Hidden by default — single-click on the
/// pill still just selects the track.
struct TrackIdentityPopover: View {
    @Bindable var patternView: PatternView
    let track: String
    /// Two-way binding to the parent's popover-presented state. Set
    /// to false to dismiss.
    @Binding var isPresented: Bool

    @State private var nameText: String = ""
    @FocusState private var nameFieldFocused: Bool

    @Environment(\.theme) private var theme

    @ScaledMetric private var popoverWidth: CGFloat = 240
    @ScaledMetric private var popoverPadding: CGFloat = 12
    @ScaledMetric private var nameFieldWidth: CGFloat = 200

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(title: "Name") {
                TextField("Name", text: $nameText)
                    .font(.mono(.headline, weight: .bold))
                    .frame(width: nameFieldWidth)
                    .textFieldStyle(.roundedBorder)
                    .focused($nameFieldFocused)
                    .onSubmit { commitNameAndDismiss() }
                    .onKeyPress(.escape) {
                        // Cancel without saving. .handled blocks the
                        // window-level escape cascade in ContentView.
                        isPresented = false
                        return .handled
                    }
                    .onExitCommand {
                        isPresented = false
                    }
                    .onChange(of: nameFieldFocused) { _, focused in
                        // Click outside the field but inside the popover:
                        // commit before any subsequent dismissal.
                        if !focused && isPresented {
                            patternView.setDisplayName(track: track, name: nameText)
                        }
                    }
            }

            section(title: "Colour") {
                TrackColorPalette(
                    patternView: patternView,
                    track: track,
                    onPick: { isPresented = false }
                )
            }
        }
        .padding(popoverPadding)
        .frame(width: popoverWidth)
        .onAppear {
            nameText = patternView.displayName(for: track)
            nameFieldFocused = true
        }
    }

    private func commitNameAndDismiss() {
        patternView.setDisplayName(track: track, name: nameText)
        isPresented = false
    }

    @ViewBuilder
    private func section<Content: View>(
        title: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary.opacity(0.6))
            content()
        }
    }
}
