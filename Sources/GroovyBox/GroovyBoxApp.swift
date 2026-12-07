import SwiftUI

@main
struct GroovyBoxApp: App {
    /// Asks before quitting during an export.
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var preferences = Preferences.shared
    @State private var engine: SequencerEngine
    /// Live recording of the master output (one per app, beside the engine).
    @State private var recorder: LiveRecorder

    init() {
        // Ensure the app is a regular foreground app that receives keyboard input.
        // Without this, launching via `swift run` leaves keyboard focus in the terminal.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)

        // Ignore SIGQUIT from the terminal -- prevents crash report when closing
        // an app launched via `swift run`. The terminal sends SIGQUIT on exit.
        signal(SIGQUIT, SIG_IGN)

        // Preferences-driven launch sequence:
        // 1. Apply defaults to engine + pattern (idempotent).
        // 2. Restore last session / default preset if the user picked that
        //    startupMode. Failures fall through to the defaults applied in
        //    step 1.
        // 3. Install the terminate observer so the user's current pattern
        //    survives the next launch.
        //
        // App.init() runs on the main thread; the @MainActor methods are
        // reachable via assumeIsolated since we are already on the main thread.
        // Preferences.shared and @State preferences refer to the same singleton.
        // @State's stored value isn't accessible from init(), so we read the
        // singleton directly here.
        //
        // Same for the engine: reading `engine` here, before SwiftUI installs
        // the State, builds a fresh SequencerEngine on every access -- the
        // restore and the terminate-save would hit throwaway instances. So
        // build one local engine, set it up, and hand that instance to State.
        let prefs = Preferences.shared
        let engine = SequencerEngine()
        _engine = State(initialValue: engine)
        MainActor.assumeIsolated {
            engine.applyPreferences(prefs)
            engine.patternView.applyDefaults(prefs)
            SessionPersistence.restoreOrSeed(into: engine, preferences: prefs)
            // Launch seeding is not an edit the user can undo.
            engine.patternHistory.clear()
        }
        let recorder = LiveRecorder(
            tap: engine.recordingTap, transport: engine,
            presetName: { engine.patternView.presetName },
            settings: { Preferences.shared.takeSettings(defaultFolder: RecordingFolder.defaultFolder()) })
        _recorder = State(initialValue: recorder)
        MainActor.assumeIsolated { engine.attachRecorder(recorder) }

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [engine, recorder] _ in
            // queue: .main guarantees this closure runs on the main thread;
            // assumeIsolated asserts that and satisfies the @MainActor requirement
            // without an async hop.
            MainActor.assumeIsolated {
                // First: a take in progress is finalised before anything else.
                recorder.finishForQuit()
                do {
                    let dir = try SessionPersistence.defaultDirectory()
                    try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
                } catch {
                    // App is exiting; the error is already logged inside
                    // SessionPersistence.save — nothing else to do here.
                }
            }
        }

        // Parse the manual off the main thread, so opening it or searching
        // it does not wait on the parse.
        Task.detached(priority: .utility) { for page in ManualBook.pages { _ = page.blocks } }
    }

    private var currentTheme: Theme {
        let baseTheme = preferences.themeVariant.makeTheme()
        if case .palette(let hex) = preferences.accentOverride,
           TrackPalette.isValidHex(hex) {
            return baseTheme.withAccent(Color(hex: hex))
        }
        return baseTheme
    }

    var body: some Scene {
        let theme = currentTheme

        WindowGroup(id: "main") {
            ContentView(engine: engine, recorder: recorder)
                .frame(minWidth: ControlBarLayout.minimumWindowWidth, minHeight: 760)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .defaultSize(width: 1300, height: 880)
        // Title row (the pattern's name) above a full control-bar row.
        .windowToolbarStyle(.expanded)
        .commands {
            PatternCommands(engine: engine)
            FileCommands(engine: engine, recorder: recorder)
            HelpCommands()
        }

        Window("Mixer", id: "mixer") {
            MixerWindow(engine: engine)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
                .frame(minWidth: 520, minHeight: 320)
        }
        .defaultSize(width: 560, height: 420)
        .windowResizability(.contentMinSize)
        .keyboardShortcut("m", modifiers: [.command, .shift])

        Window("LFO Routing", id: "routing") {
            RoutingWindowView(engine: engine)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
                .frame(minWidth: 720, minHeight: 420)
        }
        .defaultSize(width: 880, height: 540)
        .windowResizability(.contentMinSize)
        .keyboardShortcut("l", modifiers: [.command, .shift])

        Window(WhatsNewWindow.title, id: WhatsNewWindow.sceneID) {
            WhatsNewWindow(presenter: .shared)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .defaultSize(width: 480, height: 560)
        .defaultPosition(.center)
        .windowResizability(.contentMinSize)

        Window(ManualWindow.title, id: ManualWindow.sceneID) {
            ManualWindow(navigator: .shared)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .defaultSize(width: 900, height: 640)
        .windowResizability(.contentMinSize)

        Window(AboutWindow.title, id: AboutWindow.sceneID) {
            AboutWindow(info: .current)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .windowResizability(.contentSize)
        .defaultPosition(.center)

        Settings {
            PreferencesView(preferences: preferences, presetName: engine.patternView.presetName)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.preferredColorScheme)
        }
    }
}

/// Guards quitting while an audio export runs: during the render it asks
/// whether to cancel it and quit; during the write it waits for the files.
/// The session save on quit stays on `willTerminateNotification`.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        AppIcon.installForUnbundledRun()
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            Self.terminateReply(ExportController.shared) {
                ExportAlerts.quitDuringExport().runModal() == .alertSecondButtonReturn
            }
        }
    }

    /// `askToQuit` shows the quit-during-export alert and returns true for
    /// Quit. After Quit the export may have finished or begun writing while
    /// the alert was up, so `confirmQuit` decides.
    @MainActor
    static func terminateReply(_ controller: ExportController,
                               askToQuit: () -> Bool) -> NSApplication.TerminateReply {
        switch controller.quitDecision {
        case .now:
            return .terminateNow
        case .askToCancel:
            return askToQuit() ? controller.confirmQuit() : .terminateCancel
        case .waitForWrite:
            controller.replyToTerminateWhenDone = true
            return .terminateLater
        }
    }
}
