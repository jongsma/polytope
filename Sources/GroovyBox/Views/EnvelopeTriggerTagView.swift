import SwiftUI

/// The trigger tag on a track's name pill (plan ruling 19): a small
/// capsule in the track colour with a dark stroke (so it still shows on a
/// selected, filled pill) and `.black` text, "E1" / "E13" / "E1234". It
/// is static (no pulse on hits). Its tooltip lists each envelope and its
/// targets; a click opens the routing window on the lowest envelope.
struct EnvelopeTriggerTagView: View {
    let tag: EnvelopeTriggerTag
    let color: Color
    let onOpen: (Int) -> Void

    var body: some View {
        Button {
            onOpen(tag.firstEnvelope)
        } label: {
            Text(tag.label)
                .font(.mono(.caption2, weight: .bold))
                .foregroundStyle(.black)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 3)
                .background(Capsule().fill(color))
                .overlay(Capsule().stroke(Color.black.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .tooltip(tag.tooltip)
        .accessibilityLabel(tag.accessibilityLabel)
        .accessibilityHint("Opens the envelope in the LFO Routing window")
    }
}
