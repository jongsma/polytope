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

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            section(title: "Name") {
                TextField("Name", text: $nameText)
                    .font(.mono(.headline, weight: .bold))
                    .frame(width: 200)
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
        .padding(12)
        .frame(width: 240)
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
