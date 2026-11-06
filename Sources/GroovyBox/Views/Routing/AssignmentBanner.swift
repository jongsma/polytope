import SwiftUI

/// Top-of-window banner shown while assign-mode is active. Tells the
/// user which source (LFO or envelope) they're binding and offers an explicit cancel.
/// Rendered as `.overlay(alignment: .top)` on the main `ContentView`
/// body, gated by `engine.modAssign.assigning != nil`.
struct AssignmentBanner: View {
    @Bindable var engine: SequencerEngine
    @Environment(\.theme) private var theme

    var body: some View {
        if let source = engine.modAssign.assigning {
            HStack(spacing: 12) {
                Text("Assigning \(source.title) -- click a knob with a green ring to bind")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.white)

                Spacer()

                Text("Esc to cancel")
                    .font(.mono(.footnote))
                    .foregroundStyle(.white.opacity(0.7))

                Button {
                    engine.modAssign.cancel()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.white.opacity(0.85))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Cancel assign mode")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(theme.accent.opacity(0.9))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
