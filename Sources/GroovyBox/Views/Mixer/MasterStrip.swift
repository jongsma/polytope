import SwiftUI

/// Master channel strip. Fixed "MASTER" label + empty pan slot +
/// vertical fader bound to the engine's masterVolume + stereo meter +
/// dB readout.
struct MasterStrip: View {
    @Binding var masterVolume: Float
    let leftMeter: MeterUiState.MeterValues
    let rightMeter: MeterUiState.MeterValues
    let fxBypassed: Bool

    var body: some View {
        VStack(spacing: 8) {
            Text("MASTER")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.primary)
                .lineLimit(1)

            // Empty pan slot to align fader tops with the track strips.
            Color.clear.frame(height: 16)

            HStack(spacing: 4) {
                VerticalFader(
                    value: $masterVolume,
                    range: 0...1,
                    unityGain: 0.8,
                    accessibilityLabel: "Master fader"
                )
                MeterView(style: .stereo(
                    leftCurrentDb: leftMeter.currentDb,
                    leftPeakHoldDb: leftMeter.peakHoldDb,
                    rightCurrentDb: rightMeter.currentDb,
                    rightPeakHoldDb: rightMeter.peakHoldDb
                ))
                .frame(width: 8)
            }
            .frame(maxHeight: .infinity)

            Text(dbLabel)
                .font(.mono(.body))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .frame(minWidth: 60, maxWidth: .infinity)
        .bypassedLook(
            fxBypassed,
            mark: .master,
            accessibilityLabel: FXBypassText.balloonLabel(.master, displayName: "Master"),
            stripes: .light)
        .padding(.vertical, 12)
    }

    private var dbLabel: String {
        guard masterVolume > 0 else { return "-inf dB" }
        let db = 20 * log10f(masterVolume)
        return String(format: "%+.1f dB", db)
    }
}
