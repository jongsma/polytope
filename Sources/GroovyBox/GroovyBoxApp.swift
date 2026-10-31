import SwiftUI

@main
struct GroovyBoxApp: App {
    @State private var preferences = Preferences.shared
    @State private var engine: SequencerEngine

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

        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: .main
        ) { [engine] _ in
            // queue: .main guarantees this closure runs on the main thread;
            // assumeIsolated asserts that and satisfies the @MainActor requirement
            // without an async hop.
            MainActor.assumeIsolated {
                do {
                    let dir = try SessionPersistence.defaultDirectory()
                    try SessionPersistence.save(patternView: engine.patternView, engine: engine, to: dir)
                } catch {
                    // App is exiting; the error is already logged inside
                    // SessionPersistence.save — nothing else to do here.
                }
            }
        }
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
            ContentView(engine: engine)
                .frame(minWidth: 1080, minHeight: 760)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .defaultSize(width: 1300, height: 880)
        .commands {
            PatternCommands(engine: engine)
            FileCommands(engine: engine)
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

        Settings {
            PreferencesView(preferences: preferences)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.preferredColorScheme)
        }
    }
}
