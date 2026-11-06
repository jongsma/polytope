import SwiftUI

/// Contents of the standalone Mixer window scene. Hosts 6 ChannelStrips +
/// a MasterStrip. The 30 Hz poll (common run-loop modes) is started and
/// stopped with the transport by `SequencerEngine`; this window only reads
/// `meterUiState`. The same poll reads the step indicator.
struct MixerWindow: View {
    @Bindable var engine: SequencerEngine

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Const.tracks.indices, id: \.self) { idx in
                ChannelStrip(
                    patternView: engine.patternView,
                    engine: engine,
                    trackId: Const.tracks[idx],
                    meterValues: engine.meterUiState.trackMeters[idx]
                )
            }

            Divider()
                .padding(.horizontal, 8)
                .padding(.vertical, 20)

            MasterStrip(
                masterVolume: Binding(
                    get: { engine.masterVolume },
                    set: { engine.masterVolume = $0 }
                ),
                leftMeter: engine.meterUiState.masterLeft,
                rightMeter: engine.meterUiState.masterRight,
                fxBypassed: engine.patternView.masterFXBypassed
            )
            .notMappable()
        }
        .environment(\.assignFocus, engine.modAssign.isAssigning)
        .cancelsAssignOnEscape(engine)
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .themePanelBackground(theme: theme)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                ManualHelpButton(anchor: .mixer, framed: false)
            }
        }
    }
}
