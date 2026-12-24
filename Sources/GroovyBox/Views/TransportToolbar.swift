import SwiftUI

/// Native macOS toolbar containing every transport / file / session
/// control. Attached to the root window via `.toolbar { TransportToolbar(...) }`
/// in `ContentView`. Replaces the in-body `TransportBar` HStack as part
/// of the v0.7 "drop custom chrome" direction.
///
/// Native chrome where SwiftUI has equivalents (Button + SF Symbols,
/// Slider, Menu); custom views remain for the display (`ControlBarDisplay`:
/// BPMControl, TapTempoButton, the groove and the song clock) and
/// MeterView, which have no good native equivalents.
struct TransportToolbar: ToolbarContent {
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    /// Live recording: the Record button and the saved-take notice.
    let recorder: LiveRecorder
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?
    /// How much of the bar shows in full at the window's width
    /// (`ControlBarLayout.mode(forWidth:)`, set by `ContentView`).
    var layoutMode: ControlBarMode = .full
    /// The export whose status the bar shows; tests pass their own.
    var exportController: ExportController = .shared
    /// The mixer column on the grid rows (`Preferences.showsMixerColumn`).
    var mixerShown: Binding<Bool> = .constant(true)

    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    /// Space (Play) and T (TAP) have no modifier, so while a text field is
    /// edited (the BPM field, a rename) they would fire instead of typing.
    /// `isForwarding` is the app's text-field / sheet / panel gate, the one
    /// File > Record uses. The buttons stay clickable.
    static func playShortcut(isForwarding: Bool) -> KeyboardShortcut? {
        isForwarding ? nil : KeyboardShortcut(.space, modifiers: [])
    }

    /// The Mixer toggle's tooltip: what a click does, and the shortcut.
    static func mixerTooltip(shown: Bool) -> String {
        shown ? "Hide mixer (Cmd+Shift+M)" : "Show mixer (Cmd+Shift+M)"
    }

    static func tapShortcut(isForwarding: Bool) -> KeyboardShortcut? {
        isForwarding ? nil : KeyboardShortcut("t", modifiers: [])
    }

    var body: some ToolbarContent {
        // Changes only when focus moves into or out of a field.
        let isForwarding = ForwardingWatch.shared.isForwarding

        // Left, files: the mark, Open, Save, the presets, Export, then the
        // transient status items. They sit here (not right of the centre)
        // so the centre group never shifts when one appears.
        ToolbarItemGroup(placement: .navigation) {
            // Mark only: the title row already carries the pattern's name.
            PolytopeMark(size: 26)
                .padding(.trailing, 6)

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

            PresetMenu(engine: engine)

            Button { onExport?() } label: {
                Label("Export", systemImage: "square.and.arrow.up")
            }
            .keyboardShortcut("e", modifiers: .command)
            // One export at a time; disabling the button disables Cmd+E.
            .disabled(exportController.isBusy)
            // Outside `.disabled`, so it still explains a greyed-out Export.
            .tooltip("Export pattern (⌘E)")

            // Only while an export runs or has just finished, or a take's
            // notice shows, so the idle toolbar is unchanged. One item for
            // both, so the pair takes no toolbar gap between them.
            let showsExport = exportController.phase != .idle
            let showsNotice: Bool = { if case .notice = recorder.phase { true } else { false } }()
            if showsExport || showsNotice {
                HStack(spacing: 6) {
                    if showsExport {
                        ExportStatusItem(controller: exportController,
                                         compact: layoutMode.showsCompactStatus)
                    }
                    if showsNotice {
                        RecordingStatusItem(recorder: recorder,
                                            compact: layoutMode.showsCompactStatus)
                    }
                }
            }
        }

        // Centre, playing: Record, Play, the display and the pads. One
        // item, so the system keeps it together and centred; it never
        // collapses.
        ToolbarItem(placement: .principal) {
            HStack(spacing: 10) {
                RecordButton(recorder: recorder, isReady: engine.isReady, canPlay: engine.canPlay)

                Button(action: onPlayToggle) {
                    Image(systemName: isPlaying ? "stop.fill" : "play.fill")
                }
                .tint(isPlaying ? theme.destructive : theme.bass)
                .keyboardShortcut(Self.playShortcut(isForwarding: isForwarding))
                // SONG mode with an empty song: Play (and Space) is off.
                .disabled(!isPlaying && !engine.canPlay)
                .accessibilityLabel(isPlaying ? "Stop" : "Play")
                .tooltip(isPlaying ? "Stop (Space)" : "Play (Space)")

                // PATTERN / SONG, TAP, BPM, the groove and the song clock.
                ControlBarDisplay(patternView: patternView, engine: engine,
                                  tapShortcut: Self.tapShortcut(isForwarding: isForwarding))

                // The 16 pattern pads, 8 x 2, beside the display.
                PatternPadGrid(engine: engine)
            }
        }

        // Right, windows and output: MOD, Mixer, master volume and meter.
        ToolbarItemGroup(placement: .primaryAction) {
            Button { openWindow(id: "routing") } label: {
                Text("MOD")
                    .font(.mono(.body, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Modulation")
            .tooltip("Modulation routing (Cmd+Shift+L)")

            // Shows and hides the mixer column; reads as selected while shown.
            Toggle(isOn: mixerShown) {
                Label("Mixer", systemImage: "slider.vertical.3")
            }
            // The Toggle announces on / off itself; the tooltip says what a click does.
            .accessibilityLabel("Mixer")
            .tooltip(Self.mixerTooltip(shown: mixerShown.wrappedValue))

            MasterVolumeControl(volume: $masterVolume, meterUiState: engine.meterUiState,
                                collapsed: !layoutMode.showsVolumeSlider)
        }
    }
}

/// The toolbar's master output meter. Reads `MeterUiState` in its own body,
/// so the 30 Hz meter poll redraws only this view, never the rest of the
/// toolbar (`BPMControl` included: a rebuilt BPM field dropped keystrokes
/// and could hang the main thread, 0.9.2).
struct MasterOutputMeter: View {
    let meterUiState: MeterUiState

    var body: some View {
        MeterView(style: .stereo(
            leftCurrentDb: meterUiState.masterLeft.currentDb,
            leftPeakHoldDb: meterUiState.masterLeft.peakHoldDb,
            rightCurrentDb: meterUiState.masterRight.currentDb,
            rightPeakHoldDb: meterUiState.masterRight.peakHoldDb
        ))
    }
}
