import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var engine: SequencerEngine
    let recorder: LiveRecorder
    @State private var selectedTrack = "kick"
    @State private var showEditor = false
    @State private var showExport = false
    @State private var fileFailure: (title: String, failure: ExportFailure)?
    /// The open Save as Preset / Rename sheet; its mode is fixed on open.
    @State private var nameSheet: PresetNameSheet.Request?
    /// Keyboard cursor column (0...15) on the grid's visible page.
    @State private var cursorStep: Int = 0
    /// How much of the control bar shows in full; changes only when the
    /// window's width crosses a `ControlBarLayout` threshold.
    @State private var barMode: ControlBarMode = .full
    /// Hosting window, captured via `WindowAccessor` so LFO assign-mode
    /// can raise it. Held weakly (see `WeakWindowRef`).
    @State private var mainWindow = WeakWindowRef()
    @FocusState private var gridFocused: Bool
    /// The SONG panel's row list has the keys (S11).
    @FocusState private var songListFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme
    @Environment(\.openWindow) private var openWindow
    @Environment(\.preferences) private var preferences

    /// The grid's keyboard shortcuts act only while no text field is being
    /// edited (see `KeyboardNavigation.gridHandlesKeys`) and not while the
    /// hit-picking overlay or assign mode is up (they edit no steps).
    private var gridOwnsKeys: Bool {
        !engine.modAssign.isPickingHits && !engine.modAssign.isAssigning
            && KeyboardNavigation.gridHandlesKeys(firstResponder: NSApp.keyWindow?.firstResponder,
                                                  songListFocused: songListFocused)
    }

    /// Bring the main window in front (assign mode and hit picking start
    /// from the routing window, but their targets live here).
    private func bringMainWindowForward() {
        NSApp.activate()
        if let w = mainWindow.window {
            if w.isMiniaturized { w.deminiaturize(nil) }
            w.makeKeyAndOrderFront(nil)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            theme.background.ignoresSafeArea()

            if engine.isReady {
                VStack(spacing: 0) {
                    // The pattern pads are in the toolbar (PatternPadGrid);
                    // the grid starts right under the bar.
                    // SONG: the song panel sits right of the grid (S14).
                    HStack(alignment: .top, spacing: 0) {
                        SequencerGrid(
                            patternView: engine.patternView,
                            engine: engine,
                            selectedTrack: selectedTrack,
                            // A grid click takes the keys back from the
                            // song panel (cells are buttons; a click does
                            // not move SwiftUI focus by itself).
                            onSelectTrack: { track in
                                selectedTrack = track
                                gridFocused = true
                                showEditor = true
                            },
                            cursorStep: cursorStep,
                            cursorVisible: gridFocused,
                            onCellClick: { track, step in
                                selectedTrack = track
                                cursorStep = step
                                gridFocused = true
                            },
                            // Shift-click (or VoiceOver "Hold for velocity")
                            // opens the editor; EditorPanel turns to TRACK.
                            onHoldSteps: { track in
                                selectedTrack = track
                                gridFocused = true
                                showEditor = true
                            }
                        )
                        // Envelope assign mode: the grid dims itself, all but
                        // the envelope's trigger cells (0.9.1 addendum 3).
                        .notMappable(exempt: engine.modAssign.isAssigningEnvelope)
                        .focusable(true)
                        .focusEffectDisabled()
                        .focused($gridFocused)
                        .defaultFocus($gridFocused, true)
                        .onKeyPress(.upArrow, phases: [.down, .repeat]) { press in
                            guard gridOwnsKeys,
                                  KeyboardNavigation.gridTakesKey(modifiers: press.modifiers)
                            else { return .ignored }
                            selectedTrack = KeyboardNavigation.wrappedTrack(
                                current: selectedTrack, delta: -1, tracks: Const.tracks)
                            return .handled
                        }
                        .onKeyPress(.downArrow, phases: [.down, .repeat]) { press in
                            guard gridOwnsKeys,
                                  KeyboardNavigation.gridTakesKey(modifiers: press.modifiers)
                            else { return .ignored }
                            selectedTrack = KeyboardNavigation.wrappedTrack(
                                current: selectedTrack, delta: 1, tracks: Const.tracks)
                            return .handled
                        }
                        // The cursor is a column on the visible page (R15):
                        // Left / Right cross page borders and flip the page,
                        // except during playback with FOLLOW on, where they
                        // wrap inside the page (`GridPaging.moveCursor`).
                        .onKeyPress(.leftArrow, phases: [.down, .repeat]) { press in
                            guard gridOwnsKeys,
                                  KeyboardNavigation.gridTakesKey(modifiers: press.modifiers)
                            else { return .ignored }
                            cursorStep = engine.moveCursor(column: cursorStep, delta: -1)
                            return .handled
                        }
                        .onKeyPress(.rightArrow, phases: [.down, .repeat]) { press in
                            guard gridOwnsKeys,
                                  KeyboardNavigation.gridTakesKey(modifiers: press.modifiers)
                            else { return .ignored }
                            cursorStep = engine.moveCursor(column: cursorStep, delta: 1)
                            return .handled
                        }
                        .onKeyPress(.return, phases: [.down, .repeat]) { press in
                            guard gridOwnsKeys,
                                  KeyboardNavigation.gridTakesKey(modifiers: press.modifiers)
                            else { return .ignored }
                            let length = engine.patternView.masterLength
                            let paging = engine.paging.clamped(masterLength: length)
                            let column = paging.clampedColumn(cursorStep, masterLength: length)
                            engine.patternView.toggleCell(
                                track: selectedTrack, step: paging.absoluteStep(column: column))
                            return .handled
                        }

                        if engine.patternView.songMode {
                            SongPanel(engine: engine, listFocused: $songListFocused)
                                .notMappable()
                                .padding(.trailing, 24)
                                .padding(.bottom, 8)
                                .transition(.move(edge: .trailing))
                        }
                    }
                    // The grid and the song panel start 8 pt under the bar.
                    .padding(.top, 8)
                    // Slides with the mode; no animation under Reduce Motion.
                    .animation(reduceMotion ? .none : .easeInOut(duration: 0.25),
                               value: engine.patternView.songMode)
                    // Leaving SONG removes the panel: the grid takes the keys.
                    .onChange(of: engine.patternView.songMode) { _, on in
                        if !on { gridFocused = true }
                    }

                    if showEditor {
                        EditorPanel(
                            patternView: engine.patternView,
                            engine: engine,
                            selectedTrack: $selectedTrack,
                            onParamsChanged: { track, params in
                                engine.updateSynthParams(track: track, params: params)
                            },
                            onEngineChanged: { track, newEngine in
                                engine.setEngine(track: track, engine: newEngine)
                            },
                            onFXChanged: { index, state in
                                engine.setTrackFX(index: index, controls: state)
                            },
                            onMasterFXChanged: { state in
                                engine.setMasterFX(controls: state)
                            },
                            onDynamicsChanged: { params in
                                engine.setDynamicsParams(params)
                            },
                            onDelayChanged: { index, type, params in
                                engine.setTrackDelay(index: index, type: type, params: params)
                            },
                            onReverbChanged: { index, type, params in
                                engine.setTrackReverb(index: index, type: type, params: params)
                            },
                            onAnalogChanged: { params in
                                engine.setAnalogParams(params)
                            },
                            masterBusChain: engine.masterBusChain,
                            onClose: { showEditor = false }
                        )
                        // Hit picking: the editor is off limits (the
                        // `.notMappable()` look).
                        .disabled(engine.modAssign.isPickingHits)
                        .opacity(engine.modAssign.isPickingHits ? 0.35 : 1)
                        .transition(.move(edge: .bottom))
                    }
                }
                .toolbar {
                    TransportToolbar(
                        patternView: engine.patternView,
                        engine: engine,
                        recorder: recorder,
                        isPlaying: engine.isPlaying,
                        // Stop also ends a take (plan ruling).
                        onPlayToggle: { recorder.playToggle() },
                        masterVolume: Binding(
                            get: { engine.masterVolume },
                            set: { engine.masterVolume = $0 }
                        ),
                        onSave: { savePreset() },
                        onOpen: { openPreset() },
                        onExport: { showExport = true },
                        layoutMode: barMode
                    )
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing...")
                        .font(.mono(.headline))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .onGeometryChange(for: ControlBarMode.self) { proxy in
            ControlBarLayout.mode(forWidth: proxy.size.width)
        } action: { barMode = $0 }
        .environment(\.assignFocus, engine.modAssign.isAssigning)
        // The Edit menu's track commands act on this track.
        .focusedSceneValue(\.selectedTrack, selectedTrack)
        .alert(fileFailure?.title ?? "",
               isPresented: Binding(get: { fileFailure != nil },
                                    set: { if !$0 { fileFailure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileFailure.map { "\($0.failure.fileName): \($0.failure.reason)" } ?? "")
        }
        .alert(PresetBrowser.shared.failure?.title ?? "",
               isPresented: Binding(get: { PresetBrowser.shared.failure != nil },
                                    set: { if !$0 { PresetBrowser.shared.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(PresetBrowser.shared.failure.map { "\($0.failure.fileName): \($0.failure.reason)" } ?? "")
        }
        // Save as Preset (pulldown, File menu) and Rename share one sheet.
        // `initial: true`: a request made while this window was closed
        // (the menu reopens it) opens the sheet on appear.
        .onChange(of: PresetBrowser.shared.saveRequest, initial: true) {
            if nameSheet == nil, PresetBrowser.shared.consumeSaveRequest() {
                nameSheet = .init(mode: .save)
            }
        }
        .onChange(of: PresetBrowser.shared.renaming, initial: true) { _, entry in
            if let entry, nameSheet == nil { nameSheet = .init(mode: .rename(entry)) }
        }
        .sheet(item: $nameSheet, onDismiss: { Self.closeNameSheet() }) { request in
            PresetNameSheet(mode: request.mode, engine: engine,
                            onDone: { nameSheet = nil })
        }
        .sheet(isPresented: $showExport) {
            ExportView(
                patternView: engine.patternView,
                engine: engine,
                controller: ExportController.shared,
                isPresented: $showExport
            )
        }
        .overlay(alignment: .top) {
            VStack(spacing: 0) {
                AssignmentBanner(engine: engine)
                    .animation(reduceMotion ? .none : .easeOut(duration: 0.18),
                               value: engine.modAssign.assigning)
                HitPickerBanner(engine: engine)
                    .animation(reduceMotion ? .none : .easeOut(duration: 0.18),
                               value: engine.modAssign.pickingHits)
            }
        }
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.25), value: showEditor)
        .navigationTitle(engine.patternView.windowTitle)
        .background(WindowAccessor { window in
            mainWindow.window = window
            if let window { WeakWindowRef.main.window = window }
        })
        // "+ Add binding" in the LFO Routing window enters assign-mode,
        // but the targets (Sound and FX knobs) live here. Open the editor
        // (EditorPanel keeps its tab, leaving only the pitch / algorithm
        // views; FXPanel leaves its MASTER view) and bring this window in
        // front of the LFO window.
        // `initial: true` so a main window opened by "+ Add binding"
        // (after the user closed it) reacts to the already-set state.
        .onChange(of: engine.modAssign.assigning, initial: true) { _, new in
            guard new != nil else { return }
            showEditor = true
            bringMainWindowForward()
        }
        // A click on a trigger cell in envelope assign mode: show that
        // track's SOUND tab (EditorPanel turns to it); assign mode stays.
        .onChange(of: engine.modAssign.soundTabRequest) { _, request in
            guard let request else { return }
            selectedTrack = request.track
            showEditor = true
        }
        // "Selected hits..." in the TRIGGER menu: the overlay lives on this
        // window's grid. `initial: true` for a window it opened.
        .onChange(of: engine.modAssign.pickingHits, initial: true) { _, new in
            guard new != nil else { return }
            bringMainWindowForward()
        }
        // Every way the editor closes (X, Esc, menu) goes through
        // `showEditor`; closing it ends assign mode (A15).
        .onChange(of: showEditor) { _, open in
            if !open { engine.modAssign.editorClosed() }
        }
        .onAppear {
            engine.initBridge()
        }
        // The choke same-step rule is app-wide: launch seeds it
        // (`applyPreferences`); a change in Preferences reaches the pattern here
        // (`initial` also resyncs a main window reopened after a change).
        .onChange(of: preferences.chokeSameStep, initial: true) { _, rule in
            engine.patternView.setChokeLowerWins(rule == .lowerWins)
        }
        // "Default track length" (R20): a change applies to the next new or
        // cleared track only, never to the open session's tracks.
        .onChange(of: preferences.defaultStepCount, initial: true) { _, length in
            engine.patternView.setDefaultTrackLength(length)
        }
        .onChange(of: engine.isReady, initial: true) { _, ready in
            guard ready, WhatsNewPresenter.shared.launchCheck() else { return }
            openWindow(id: WhatsNewWindow.sceneID)
        }
        // The held set belongs to the selected track: selecting another
        // track lets it go.
        .onChange(of: selectedTrack) { _, new in
            if engine.patternView.heldSteps?.track != new {
                engine.patternView.clearHeldSteps()
            }
        }
        // Escape order: hit picking > assign mode (LFO or ENV) > held steps
        // > Export sheet > Editor. While a text field is edited (the BPM
        // field, a rename) Escape is the field's: it cancels the edit only.
        .onKeyPress(.escape) {
            guard KeyboardNavigation.gridHandlesKeys(
                firstResponder: NSApp.keyWindow?.firstResponder) else { return .ignored }
            if engine.modAssign.isPickingHits {
                engine.modAssign.endHitPicking()
                return .handled
            } else if engine.modAssign.assigning != nil {
                engine.modAssign.cancel()
                return .handled
            } else if engine.patternView.heldSteps != nil {
                engine.patternView.clearHeldSteps()
                return .handled
            } else if showExport {
                showExport = false
                gridFocused = true
                return .handled
            } else if showEditor {
                showEditor = false
                gridFocused = true
                return .handled
            }
            return .ignored
        }
    }

    private func savePreset() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.init(filenameExtension: "groovy")!]
        panel.nameFieldStringValue = "\(engine.patternView.presetName ?? "pattern").groovy"
        panel.title = "Save Preset"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        if let failure = PresetFileIO.save(engine: engine, to: url) {
            fileFailure = ("Could not save the pattern", failure)
        }
    }

    private func openPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "groovy")!]
        panel.title = "Open Preset"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        let open: @MainActor () -> Void = {
            if let failure = PresetFileIO.open(url: url, into: engine,
                                               limiterCeiling: Preferences.shared.safetyClipCeiling) {
                fileFailure = ("Could not open the pattern", failure)
            }
        }
        // Same check as the PRESETS menu: ask only when the pattern changed
        // since it was loaded or saved.
        guard engine.hasUnsavedChanges else { open(); return }
        let alert = NewPatternAlert.makeLoad(presetName: engine.patternView.presetName,
                                             loading: GroovyPreset.displayName(for: url))
        DiscardConfirmation.present(alert, onConfirm: open)
    }

    private static func closeNameSheet() {
        PresetBrowser.shared.discardRequests()
    }
}
