import SwiftUI

/// Per-track mixer channel strip. Name + optional pan-spread indicator +
/// M / S toggles + vertical fader + mono peak meter + numeric dB readout.
struct ChannelStrip: View {
    @Bindable var patternView: PatternView
    let trackId: String
    let meterValues: MixerViewState.MeterValues

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            // Name: track-coloured chip, hard-coded .black text. Track
            // colours are light-family pastels across all variants, so
            // .black reads regardless of OS appearance. Same contrast rule
            // as the selected-track chip in the main grid (see
            // UI_GUIDELINES.md "Foreground contrast on themed fills").
            Text(Const.trackLabels[trackId] ?? trackId.uppercased())
                .font(.mono(14, weight: .bold))
                .foregroundStyle(.black)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.trackColor(trackId))
                )

            // Pan slot: spread indicator on multi-stem tracks (Phase /
            // Polyrhythm), single-knob pan on everything else. The two are
            // mutually exclusive per track -- multi-stem voices ignore
            // `pan` and single-stem voices ignore `panSpread`.
            Group {
                if isMultiStem {
                    PanSpreadIndicator(
                        spread: Binding(
                            get: { patternView.panSpread(for: trackId) },
                            set: { patternView.setPanSpread(track: trackId, spread: $0) }
                        ),
                        trackColor: theme.trackColor(trackId),
                        trackName: Const.trackLabels[trackId] ?? trackId
                    )
                    .frame(width: 48)
                } else {
                    PanIndicator(
                        pan: Binding(
                            get: { patternView.pan(for: trackId) },
                            set: { patternView.setPan(track: trackId, pan: $0) }
                        ),
                        trackColor: theme.trackColor(trackId),
                        trackName: Const.trackLabels[trackId] ?? trackId
                    )
                    .frame(width: 48)
                }
            }
            .frame(height: 16)

            muteSoloButtons

            // Fader + meter. Dimmed when the track is silenced (muted, or
            // solo is active elsewhere) so it's obvious nothing is reaching
            // the bus from this lane.
            HStack(spacing: 4) {
                VerticalFader(
                    value: Binding(
                        get: { patternView.gain(for: trackId) },
                        set: { patternView.setGain(track: trackId, gain: $0) }
                    ),
                    range: 0...1.5,
                    unityGain: 1.0,
                    accessibilityLabel: "\(Const.trackLabels[trackId] ?? trackId) fader"
                )
                MeterView(style: .mono(
                    currentDb: meterValues.currentDb,
                    peakHoldDb: meterValues.peakHoldDb
                ))
                .frame(width: 6)
            }
            .frame(maxHeight: .infinity)
            .opacity(isSilenced ? 0.35 : 1)

            // dB readout
            Text(dbLabel)
                .font(.mono(12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .opacity(isSilenced ? 0.5 : 1)
        }
        .frame(minWidth: 60, maxWidth: .infinity)
        .padding(.vertical, 12)
    }

    /// Compact M / S pill pair sitting between the pan indicator and the
    /// fader. Mute uses the destructive theme colour when active; solo
    /// uses the system .yellow (themed colours don't have a "warning"
    /// slot, and yellow is the standard DAW convention).
    @ViewBuilder
    private var muteSoloButtons: some View {
        let muted = patternView.isMuted(track: trackId)
        let soloed = patternView.isSoloed(track: trackId)
        HStack(spacing: 4) {
            chip(label: "M",
                 active: muted,
                 activeFill: theme.destructive,
                 accessibilityLabel: "Mute \(Const.trackLabels[trackId] ?? trackId)") {
                patternView.toggleMuted(track: trackId)
            }
            chip(label: "S",
                 active: soloed,
                 activeFill: .yellow,
                 accessibilityLabel: "Solo \(Const.trackLabels[trackId] ?? trackId)") {
                patternView.toggleSoloed(track: trackId)
            }
        }
    }

    private func chip(
        label: String,
        active: Bool,
        activeFill: Color,
        accessibilityLabel: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.mono(11, weight: .bold))
                .foregroundStyle(active ? .black : Color.secondary)
                .frame(width: 22, height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(active ? activeFill : Color.primary.opacity(0.08))
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// True when no audio is reaching the master from this lane. The fader
    /// + meter dim to make this state obvious in the mixer.
    private var isSilenced: Bool {
        if patternView.isMuted(track: trackId) { return true }
        if patternView.anyTrackSoloed && !patternView.isSoloed(track: trackId) {
            return true
        }
        return false
    }

    private var isMultiStem: Bool {
        let mode = patternView.rhythmMode(for: trackId)
        switch mode {
        case .phase, .polyrhythm: return true
        default: return false
        }
    }

    private var dbLabel: String {
        let gain = patternView.gain(for: trackId)
        guard gain > 0 else { return "-inf dB" }
        let db = 20 * log10f(gain)
        return String(format: "%+.1f dB", db)
    }
}
