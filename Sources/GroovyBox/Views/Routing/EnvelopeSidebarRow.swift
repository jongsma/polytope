import SwiftUI

/// Texts of an envelope's TRIGGER (ruling 17). `hitCount` is the number
/// of selected hits that fire (`TriggerEnvelope.playableHitCount`).
enum EnvelopeTriggerText {
    /// "1 hit", "3 hits".
    static func hits(_ n: Int) -> String { n == 1 ? "1 hit" : "\(n) hits" }

    /// Sidebar status: "off", the trigger track's display name, or "N hits".
    static func status(source: EnvelopeTriggerSource, hitCount: Int, displayName: (Int) -> String) -> String {
        switch source {
        case .none: return "off"
        case .track(let t): return displayName(t)
        case .selectedHits: return hits(hitCount)
        }
    }

    /// TRIGGER menu label: "None", the trigger track's display name, or "N hits".
    static func menuLabel(source: EnvelopeTriggerSource, hitCount: Int, displayName: (Int) -> String) -> String {
        switch source {
        case .none: return "None"
        case .track(let t): return displayName(t)
        case .selectedHits: return hits(hitCount)
        }
    }
}

/// One envelope row in the routing window sidebar, the same recipe as
/// `LFOSidebarRow`: a dot lit while the envelope is active, "ENV n", the
/// trigger track, "N hits" (or "off") and the binding-count chip.
struct EnvelopeSidebarRow: View {
    let index: Int
    let envelope: TriggerEnvelope
    let patternView: PatternView

    var body: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(envelope.isActive ? Color.accentColor : Color.secondary.opacity(0.3))
                .frame(width: 8, height: 8)

            Text("ENV \(index + 1)")
                .font(.mono(.callout, weight: .semibold))
                .frame(maxWidth: .infinity, alignment: .leading)

            Text(EnvelopeTriggerText.status(source: envelope.source,
                                            hitCount: envelope.playableHitCount(in: patternView)) { t in
                patternView.displayName(for: Const.tracks[t])
            })
            .font(.mono(.footnote))
            .foregroundStyle(.secondary)
            .lineLimit(1)

            if !envelope.bindings.isEmpty {
                Text("\(envelope.bindings.count)")
                    .font(.mono(.footnote, weight: .semibold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(Color.secondary.opacity(0.2))
                    )
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 8)
    }
}
