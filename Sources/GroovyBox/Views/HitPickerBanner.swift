import SwiftUI

/// Texts of the hit-picking banner (0.9.1).
enum HitPickerText {
    /// "Click a step that is on to make it trigger ENV 1".
    static func prompt(envelope: Int) -> String {
        "Click a step that is on to make it trigger ENV \(envelope + 1)"
    }
}

/// Top-of-window banner shown while the hit-picking overlay is up (the
/// `AssignmentBanner` recipe): which envelope the clicked hits trigger,
/// how many are selected, and a Done button. Rendered as
/// `.overlay(alignment: .top)` on `ContentView`, gated by
/// `engine.modAssign.pickingHits`. A click on a step that is not a hit
/// (`modAssign.refusedHitClicks`) runs a keyframe cue on the prompt: a
/// white flash, plus a shake unless Reduce Motion is on.
struct HitPickerBanner: View {
    @Bindable var engine: SequencerEngine
    @Environment(\.theme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let env = engine.modAssign.pickingHits, engine.envelopes.indices.contains(env) {
            let count = engine.envelopes[env].playableHitCount(in: engine.patternView,
                                                               pattern: engine.patternView.pending.selectedPattern)
            HStack(spacing: 12) {
                Text(HitPickerText.prompt(envelope: env))
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    // One keyframe run per refused click: the flash always
                    // plays (the only cue under Reduce Motion), the shake
                    // only with motion on.
                    .keyframeAnimator(initialValue: RefusalCue(),
                                      trigger: engine.modAssign.refusedHitClicks) { [reduceMotion] content, cue in
                        content
                            .background(
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(Color.white.opacity(cue.flash))
                            )
                            .offset(x: reduceMotion ? 0 : cue.shake)
                    } keyframes: { _ in
                        KeyframeTrack(\.flash) {
                            LinearKeyframe(0.3, duration: 0.05)
                            LinearKeyframe(0.3, duration: 0.1)
                            LinearKeyframe(0, duration: 0.3)
                        }
                        KeyframeTrack(\.shake) {
                            LinearKeyframe(5, duration: 0.05)
                            LinearKeyframe(-5, duration: 0.05)
                            LinearKeyframe(5, duration: 0.05)
                            LinearKeyframe(-5, duration: 0.05)
                            LinearKeyframe(5, duration: 0.05)
                            LinearKeyframe(-5, duration: 0.05)
                            LinearKeyframe(0, duration: 0.05)
                        }
                    }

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

/// Animated values of the refused-click cue: the prompt's white
/// backing opacity and its horizontal offset (pt). At rest both are 0.
private struct RefusalCue {
    var flash: Double = 0
    var shake: CGFloat = 0
}
