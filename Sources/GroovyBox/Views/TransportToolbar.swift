import SwiftUI

/// Native macOS toolbar containing every transport / file / session
/// control. Attached to the root window via `.toolbar { TransportToolbar(...) }`
/// in `ContentView`. Replaces the in-body `TransportBar` HStack as part
/// of the v0.7 "drop custom chrome" direction.
///
/// Native chrome where SwiftUI has equivalents (Button + SF Symbols,
/// Slider, Menu); custom views remain for BPMControl, TapTempoButton,
/// and MeterView, which have no good native equivalents.
struct TransportToolbar: ToolbarContent {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?

    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    var body: some ToolbarContent {
        ToolbarItemGroup(placement: .navigation) {
            Button { onOpen?() } label: {
                Label("Open", systemImage: "folder")
            }
            .keyboardShortcut("o", modifiers: .command)
            .tooltip("Open preset (⌘O)")

            Button { onSave?() } label: {
                Label("Save", systemImage: "square.and.arrow.down")
            }
            .keyboardShortcut("s", modifiers: .command)
            .tooltip("Save preset (⌘S)")

            Button { onExport?() } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("e", modifiers: .command)
            .tooltip("Export pattern (⌘E)")
        }

        ToolbarItemGroup(placement: .primaryAction) {
            ModButton(engine: engine)

            Button { openWindow(id: "mixer") } label: {
                Label("Mixer", systemImage: "slider.vertical.3")
            }
            .accessibilityLabel("Open mixer")
            .tooltip("Open mixer window")

            Menu {
                ForEach(Array(Const.grooveStyles.keys.sorted()), id: \.self) { groove in
                    Button(groove) { patternView.setGroove(groove) }
                        .tooltip(groove)
                }
            } label: {
                Label(patternView.groove, systemImage: "music.note")
            }
            .tooltip("Groove style")

            TapTempoButton(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            BPMControl(bpm: Binding(
                get: { patternView.bpm },
                set: { patternView.bpm = $0 }
            ))

            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
                MeterView(style: .stereo(
                    leftCurrentDb: engine.meterUiState.masterLeft.currentDb,
                    leftPeakHoldDb: engine.meterUiState.masterLeft.peakHoldDb,
                    rightCurrentDb: engine.meterUiState.masterRight.currentDb,
                    rightPeakHoldDb: engine.meterUiState.masterRight.peakHoldDb
                ))
                .frame(width: 8, height: 18)
            }
            .tooltip("Master volume and output meter")

            Button(action: onPlayToggle) {
                Image(systemName: isPlaying ? "stop.fill" : "play.fill")
            }
            .tint(isPlaying ? theme.destructive : theme.bass)
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(isPlaying ? "Stop" : "Play")
            .tooltip(isPlaying ? "Stop (Space)" : "Play (Space)")
        }
    }
}

/// Isolated view that owns the popover state for the MOD button.
/// Factored out of TransportToolbar (a ToolbarContent, not a View)
/// so @State has a proper View host.
private struct ModButton: View {
    @Bindable var engine: SequencerEngine
    @State private var shown: Bool = false

    var body: some View {
        Button {
            shown.toggle()
        } label: {
            Text("MOD")
                .font(.mono(.body, weight: .bold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            ModPopover(engine: engine)
        }
        .tooltip("Modulation -- 4 LFOs (slice A: LFO 1 modulates every track's filter cutoff)")
        .accessibilityLabel("Modulation")
    }
}
