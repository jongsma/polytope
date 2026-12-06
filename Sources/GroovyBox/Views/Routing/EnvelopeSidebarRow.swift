import SwiftUI

/// Texts of an envelope's trigger (ruling 17; 0.9.1 addendum, goals 9
/// and 10). `hits` are the custom hits that fire, per track
/// (`TriggerEnvelope.playableHitsPerTrack`).
enum EnvelopeTriggerText {
    /// The panel row that picks what starts the envelope (was TRIGGER).
    static let rowTitle = "FIRES ON"
    /// The menu item that switches to custom hits and opens the picker.
    static let customHitsItem = "Custom hits..."
    /// The FIRES ON row's note under the custom-hits summary.
    static let customHitsNote = "Custom trigger locations: fires only on the picked hits"
    /// Tooltip of the FIRES ON menu.
    static let menuTooltip = "What starts this envelope: a track's hits (muted tracks too), or custom hits you pick on the grid. What it moves is set under MODULATES."
    /// Tooltip and accessibility hint of the custom-hits summary.
    static let summaryHint = "Click to pick the hits again on the grid"

    /// Sidebar status: "no trigger", the trigger track's display name, or
    /// "Custom: Hihat, Open" (the tracks holding custom hits that fire;
    /// "Custom: none" without one, "Custom: none here" when the envelope
    /// has stored hits (`hasStoredHits`) but none fire in the selected
    /// pattern).
    static func status(source: EnvelopeTriggerSource, hits: [EnvelopeTrackHits],
                       hasStoredHits: Bool = false,
                       displayName: (Int) -> String) -> String {
        switch source {
        case .none: return "no trigger"
        case .track(let t): return displayName(t)
        case .selectedHits:
            let names = hits.map { displayName($0.track) }
            guard !names.isEmpty else { return hasStoredHits ? "Custom: none here" : "Custom: none" }
            return "Custom: " + names.joined(separator: ", ")
        }
    }

    /// FIRES ON menu label: "None", the trigger track's display name, or
    /// "Custom hits" (the summary below the row lists them).
    static func menuLabel(source: EnvelopeTriggerSource, displayName: (Int) -> String) -> String {
        switch source {
        case .none: return "None"
        case .track(let t): return displayName(t)
        case .selectedHits: return "Custom hits"
        }
    }

    /// The summary under FIRES ON while on custom hits, nil otherwise:
    /// "Custom hits: Hihat (1), Open (1)", hits per track, or
    /// "Custom hits: none picked", or "Custom hits: none in this pattern"
    /// when the envelope has stored hits (`hasStoredHits`) but none fire
    /// in the selected pattern (hits are per pattern).
    static func customHitsSummary(source: EnvelopeTriggerSource, hits: [EnvelopeTrackHits],
                                  hasStoredHits: Bool = false,
                                  displayName: (Int) -> String) -> String? {
        guard source == .selectedHits else { return nil }
        let list = hits.map { "\(displayName($0.track)) (\($0.count))" }
        guard !list.isEmpty else {
            return hasStoredHits ? "Custom hits: none in this pattern" : "Custom hits: none picked"
        }
        return "Custom hits: " + list.joined(separator: ", ")
    }
}

/// One envelope row in the routing window sidebar, the same recipe as
/// `LFOSidebarRow`: a dot lit while the envelope is active, "ENV n", the
/// trigger track, "Custom: Hihat, Open" (or "no trigger") and the
/// binding-count chip.
/// The status turns `Color.pink` while the envelope has bindings but
/// cannot fire (`ModSourceStatus.sidebarWarns`).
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
                                            hits: envelope.playableHitsPerTrack(in: patternView.pending,
                                                                          pattern: patternView.pending.selectedPattern),
                                            hasStoredHits: !envelope.selectedHits.isEmpty) { t in
                patternView.displayName(for: Const.tracks[t])
            })
            .font(.mono(.footnote))
            .foregroundStyle(ModSourceStatus.sidebarWarns(canFire: ModSourceStatus.canFire(envelope),
                                                          bindingCount: envelope.bindings.count)
                             ? AnyShapeStyle(Color.pink) : AnyShapeStyle(.secondary))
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
