import SwiftUI

/// The look of a trigger tag (0.9.1 addendum, goal 7): a neutral capsule,
/// secondary text in `.mono(.caption2, weight: .bold)` with a secondary
/// outline over a faint primary fill, so it reads in light and dark mode
/// and never looks like part of a track-coloured pill. Also drawn hidden
/// with the widest label to reserve the tag column's width.
struct EnvelopeTagChip: View {
    let label: String

    var body: some View {
        Text(label)
            .font(.mono(.caption2, weight: .bold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.6), lineWidth: 1))
    }
}

/// The trigger tag in a track row's tag column (plan ruling 19, 0.9.1
/// addendum): "E1", "E1 E3", "E1•" for custom hits. It is static (no
/// pulse on hits). Its tooltip lists each envelope and its targets; a
/// click opens the routing window on the lowest envelope.
struct EnvelopeTriggerTagView: View {
    let tag: EnvelopeTriggerTag
    let onOpen: (Int) -> Void

    var body: some View {
        Button {
            onOpen(tag.firstEnvelope)
        } label: {
            EnvelopeTagChip(label: tag.label)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .tooltip(tag.tooltip)
        .accessibilityLabel(tag.accessibilityLabel)
        .accessibilityHint("Opens the envelope in the LFO Routing window")
    }
}

/// A row's tag column (0.9.1 addendum, goal 7): as wide as
/// `EnvelopeTagColumn.widestLabel` on every row, the row's own tag (if
/// any) at its leading edge. The grid's beat markers and page bar reserve
/// the same width with `tag == nil`.
struct EnvelopeTagSlot: View {
    let widestLabel: String
    var tag: EnvelopeTriggerTag? = nil
    var onOpen: (Int) -> Void = { _ in }

    var body: some View {
        ZStack(alignment: .leading) {
            EnvelopeTagChip(label: widestLabel)
                .hidden()
                .accessibilityHidden(true)
            if let tag {
                EnvelopeTriggerTagView(tag: tag, onOpen: onOpen)
            }
        }
    }
}
