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
    /// Live recording: the Record button and the saved-take notice.
    let recorder: LiveRecorder
    let isPlaying: Bool
    let onPlayToggle: () -> Void
    @Binding var masterVolume: Float
    var onSave: (() -> Void)?
    var onOpen: (() -> Void)?
    var onExport: (() -> Void)?

    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow

    /// Space (Play) and T (TAP) have no modifier, so while a text field is
    /// edited (the BPM field, a rename) they would fire instead of typing.
    /// `isForwarding` is the app's text-field / sheet / panel gate, the one
    /// File > Record uses. The buttons stay clickable.
    static func playShortcut(isForwarding: Bool) -> KeyboardShortcut? {
        isForwarding ? nil : KeyboardShortcut(.space, modifiers: [])
    }

    static func tapShortcut(isForwarding: Bool) -> KeyboardShortcut? {
        isForwarding ? nil : KeyboardShortcut("t", modifiers: [])
    }

    var body: some ToolbarContent {
        // Changes only when focus moves into or out of a field.
        let isForwarding = ForwardingWatch.shared.isForwarding
        ToolbarItemGroup(placement: .navigation) {
            // Mark only: the window title already carries "Polytope" from
            // CFBundleName, so the wordmark would say it twice.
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
            .disabled(ExportController.shared.isBusy)
            // Outside `.disabled`, so it still explains a greyed-out Export.
            .tooltip("Export pattern (⌘E)")

            // Only while an export runs or has just finished, so the idle
            // toolbar is unchanged.
            if ExportController.shared.phase != .idle {
                ExportStatusItem(controller: .shared)
            }
        }

        ToolbarItemGroup(placement: .primaryAction) {
            Button { openWindow(id: "routing") } label: {
                Text("MOD")
                    .font(.mono(.body, weight: .bold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("Modulation")
            .tooltip("Modulation routing (Cmd+Shift+L)")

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

            // RESYNC-CRITICAL: both bindings must route through engine.setBPM,
            // not patternView.bpm directly.  setBPM writes patternView.bpm AND
            // calls resyncBPMLockedDelays so every track's BPM-locked delay echo
            // timing follows the new tempo.  Bypassing setBPM silently breaks delay
            // sync on all tracks that are not currently visible in the FX panel.
            TapTempoButton(bpm: Binding(
                get: { patternView.bpm },
                set: { engine.setBPM($0) }
            ), shortcut: Self.tapShortcut(isForwarding: isForwarding))

            BPMControl(bpm: Binding(
                get: { patternView.bpm },
                set: { engine.setBPM($0) }
            ))

            HStack(spacing: 6) {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Slider(value: $masterVolume, in: 0...1)
                    .frame(width: 80)
                    .accessibilityLabel("Master volume")
                    .accessibilityValue("\(Int(masterVolume * 100))%")
                // Its own view: reading the meter here would rebuild the
                // whole toolbar 30 times a second while audio plays.
                MasterOutputMeter(meterUiState: engine.meterUiState)
                    .frame(width: 8, height: 18)
            }
            .tooltip("Master volume and output meter")

            if case .notice = recorder.phase {
                RecordingStatusItem(recorder: recorder)
            }

            // PATTERN / SONG next to Play; in SONG the song clock.
            SongModeSwitch(patternView: patternView)
            if patternView.songMode {
                SongClock(engine: engine)
            }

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

/// The toolbar's PATTERN / SONG switch (Edit > Song Mode, Cmd+Shift+K).
/// A switch while playing takes effect at the playing pattern's pass end;
/// it is not an undo step.
struct SongModeSwitch: View {
    let patternView: PatternView

    var body: some View {
        Picker("Mode", selection: Binding(get: { patternView.songMode },
                                          set: { patternView.setSongMode($0) })) {
            Text("PATTERN").tag(false)
            Text("SONG").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel("Play mode")
        .tooltip("Play the selected pattern or the song (Cmd+Shift+K)")
    }
}

/// The SONG clock, "00:41 / 01:20": the song position while the song
/// plays, else where Play starts (the selected row). Its own view, so the
/// poll's `songElapsedSamples` redraws only this, not the toolbar.
struct SongClock: View {
    let engine: SequencerEngine

    var body: some View {
        let pv = engine.patternView
        let pending = pv.pending
        let stepSamples = SequencerPosition.stepSamples(bpm: pending.bpm)
        let elapsed = SongRowModel.clockElapsed(playingElapsed: engine.songElapsedSamples,
                                                song: pending.song, selected: pv.selectedSongRow,
                                                masterLength: { pending.songMasterLength(ofPattern: $0) },
                                                stepSamples: stepSamples)
        let total = pending.songTotalSamples
        Text(SongRowModel.clock(elapsedSamples: elapsed, totalSamples: total))
            .font(.mono(.body))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .fixedSize()
            .accessibilityLabel("Song time \(SongTiming.mmss(samples: elapsed)) of \(SongTiming.mmss(samples: total))")
            .tooltip("Song time: elapsed / total")
    }
}
