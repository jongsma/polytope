import SwiftUI

/// Top-of-window banner shown while the hit-picking overlay is up (the
/// `AssignmentBanner` recipe): which envelope the clicked hits trigger,
/// how many are selected, and a Done button. Rendered as
/// `.overlay(alignment: .top)` on `ContentView`, gated by
/// `engine.modAssign.pickingHits`.
struct HitPickerBanner: View {
    @Bindable var engine: SequencerEngine
    @Environment(\.theme) private var theme

    var body: some View {
        if let env = engine.modAssign.pickingHits, engine.envelopes.indices.contains(env) {
            let count = engine.envelopes[env].playableHitCount(in: engine.patternView)
            HStack(spacing: 12) {
                Text("ENV \(env + 1): click hits to trigger it")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.white)

                Text("\(count) selected")
                    .font(.mono(.footnote, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))

                Spacer()

                Text("Esc or Done")
                    .font(.mono(.footnote))
                    .foregroundStyle(.white.opacity(0.7))

                Button("Done") {
                    engine.modAssign.endHitPicking()
                }
                .font(.mono(.footnote, weight: .semibold))
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Done picking hits")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(theme.accent.opacity(0.9))
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
