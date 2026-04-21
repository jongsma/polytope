import SwiftUI

/// Per-track mixer channel strip. Name + optional pan-spread indicator +
/// vertical fader + mono peak meter + numeric dB readout.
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
                .font(GroovyTheme.mono(14, weight: .bold))
                .foregroundStyle(.black)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(theme.trackColor(trackId))
                )

            // Pan spread (multi-stem only) or empty slot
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
                    Color.clear
                }
            }
            .frame(height: 16)

            // Fader + meter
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

            // dB readout
            Text(dbLabel)
                .font(GroovyTheme.mono(12))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(minWidth: 60, maxWidth: .infinity)
        .padding(.vertical, 12)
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
