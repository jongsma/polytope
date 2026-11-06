import SwiftUI

/// A "?" that opens the manual at a panel's chapter. One per surface. Not
/// `.notMappable()`: help stays usable during LFO assign.
///
/// `framed` (the default) draws it in the style of the editor's inactive
/// tab buttons so it is easy to find in a panel. In a window toolbar pass
/// `framed: false`: the toolbar draws its own button bezel, and a second
/// frame inside it would read as a double bezel.
struct ManualHelpButton: View {
    let anchor: ManualAnchor
    var framed: Bool = true
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if framed {
            button
                .buttonStyle(.plain)
                .tooltip(tooltip)
        } else {
            button
                .tooltip(tooltip)
        }
    }

    private var tooltip: String { "Open the manual: \(anchor.chapterTitle)" }

    private var button: some View {
        Button {
            ManualNavigator.shared.open(anchor.rawValue)
            openWindow(id: ManualWindow.sceneID)
        } label: {
            if framed {
                Image(systemName: "questionmark")
                    .font(.mono(.subheadline, weight: .bold))
                    .foregroundStyle(Color.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(Color.primary.opacity(0.08))
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 8))
            } else {
                Image(systemName: "questionmark")
            }
        }
        .accessibilityLabel("Help: \(anchor.chapterTitle)")
    }
}
