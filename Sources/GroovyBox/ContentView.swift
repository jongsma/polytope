import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
    @Bindable var engine: SequencerEngine
    @State private var selectedTrack = "kick"
    @State private var showEditor = false
    @State private var showExport = false
    @State private var cursorStep: Int = 0
    /// Hosting window, captured via `WindowAccessor` so LFO assign-mode
    /// can raise it. Held weakly (see `WeakWindowRef`).
    @State private var mainWindow = WeakWindowRef()
    @FocusState private var gridFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.theme) private var theme

    /// The grid's keyboard shortcuts act only while no text field is being
    /// edited (see `KeyboardNavigation.gridHandlesKeys`).
    private var gridOwnsKeys: Bool {
        KeyboardNavigation.gridHandlesKeys(firstResponder: NSApp.keyWindow?.firstResponder)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            theme.background.ignoresSafeArea()

            if engine.isReady {
                VStack(spacing: 0) {
                    SequencerGrid(
                        patternView: engine.patternView,
                        engine: engine,
                        selectedTrack: selectedTrack,
                        onSelectTrack: { track in
                            selectedTrack = track
                            showEditor = true
                        },
                        cursorStep: cursorStep,
                        cursorVisible: gridFocused,
                        onCellClick: { track, step in
                            selectedTrack = track
                            cursorStep = step
                        }
                    )
                    .notMappable()
                    .focusable(true)
                    .focusEffectDisabled()
                    .focused($gridFocused)
                    .defaultFocus($gridFocused, true)
                    .onKeyPress(.upArrow) {
                        guard gridOwnsKeys else { return .ignored }
                        selectedTrack = KeyboardNavigation.wrappedTrack(
                            current: selectedTrack, delta: -1, tracks: Const.tracks)
                        return .handled
                    }
                    .onKeyPress(.downArrow) {
                        guard gridOwnsKeys else { return .ignored }
                        selectedTrack = KeyboardNavigation.wrappedTrack(
                            current: selectedTrack, delta: 1, tracks: Const.tracks)
                        return .handled
                    }
                    .onKeyPress(.leftArrow) {
                        guard gridOwnsKeys else { return .ignored }
                        cursorStep = KeyboardNavigation.wrappedIndex(
                            current: cursorStep, delta: -1, count: Const.steps)
                        return .handled
                    }
                    .onKeyPress(.rightArrow) {
                        guard gridOwnsKeys else { return .ignored }
                        cursorStep = KeyboardNavigation.wrappedIndex(
                            current: cursorStep, delta: 1, count: Const.steps)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        guard gridOwnsKeys else { return .ignored }
                        engine.patternView.toggleCell(track: selectedTrack, step: cursorStep)
                        return .handled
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
                                engine.setTrackFX(index: index, state: state)
                            },
                            onMasterFXChanged: { state in
                                engine.setMasterFX(state: state)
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
                        .transition(.move(edge: .bottom))
                    }
                }
                .toolbar {
                    TransportToolbar(
                        patternView: engine.patternView,
                        engine: engine,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() },
                        masterVolume: Binding(
                            get: { engine.masterVolume },
                            set: { engine.masterVolume = $0 }
                        ),
                        onSave: { savePreset() },
                        onOpen: { openPreset() },
                        onExport: { showExport = true }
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
        .environment(\.assignFocus, engine.modAssign.isAssigning)
        // The Edit menu's track commands act on this track.
        .focusedSceneValue(\.selectedTrack, selectedTrack)
        .sheet(isPresented: $showExport) {
            ExportView(
                patternView: engine.patternView,
                setupPublisher: engine.setupPublisher,
                engine: engine,
                isPresented: $showExport,
                defaultFormat: Preferences.shared.defaultExportFormat,
                defaultMode: Preferences.shared.defaultExportMode,
                defaultBypassFX: Preferences.shared.defaultBypassFX
            )
        }
        .overlay(alignment: .top) {
            AssignmentBanner(engine: engine)
                .animation(reduceMotion ? .none : .easeOut(duration: 0.18),
                           value: engine.modAssign.assigningLFO)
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
        .onChange(of: engine.modAssign.assigningLFO, initial: true) { _, new in
            guard new != nil else { return }
            showEditor = true
            NSApp.activate()
            if let w = mainWindow.window {
                if w.isMiniaturized { w.deminiaturize(nil) }
                w.makeKeyAndOrderFront(nil)
            }
        }
        .onAppear {
            engine.initBridge()
        }
        .onKeyPress(.escape) {
            if engine.modAssign.assigningLFO != nil {
                engine.modAssign.cancel()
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

        do {
            // The saved file's name becomes the pattern name (window title).
            engine.patternView.presetName = GroovyPreset.displayName(for: url)
            let preset = GroovyPreset.from(patternView: engine.patternView, engine: engine)
            let data = try preset.encode()
            try data.write(to: url)
        } catch {
            print("Failed to save preset: \(error)")
        }
    }

    private func openPreset() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.init(filenameExtension: "groovy")!]
        panel.title = "Open Preset"

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            let data = try Data(contentsOf: url)
            let preset = try GroovyPreset.decode(from: data)
            engine.patternView.loadPreset(preset)
            // Older files carry no name; fall back to the file name.
            if engine.patternView.presetName == nil {
                engine.patternView.presetName = GroovyPreset.displayName(for: url)
            }
            SessionPersistence.applyLFOs(from: preset, to: engine)
            // Re-sync BPM-locked delays after preset load.  loadPreset writes
            // pending.bpm directly; calling setBPM propagates the new BPM to
            // resyncBPMLockedDelays so every track whose delay has a dlSync* flag
            // gets its echo timing updated immediately (idempotent write + resync).
            // applyAllTrackFX then pushes the restored per-track FX (FXPanel only
            // pushes for the visible track).
            engine.setBPM(engine.patternView.bpm)
            engine.applyAllTrackFX()
            engine.rollHistory.clearAll()
            engine.patternHistory.clear()
            engine.republishAll()
        } catch {
            print("Failed to open preset: \(error)")
        }
    }
}
