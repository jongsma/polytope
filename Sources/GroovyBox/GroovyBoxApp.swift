import SwiftUI

@main
struct GroovyBoxApp: App {
    @State private var preferences = Preferences.shared
    @State private var engine = SequencerEngine()

    init() {
        // Ensure the app is a regular foreground app that receives keyboard input.
        // Without this, launching via `swift run` leaves keyboard focus in the terminal.
        NSApplication.shared.setActivationPolicy(.regular)
        NSApplication.shared.activate(ignoringOtherApps: true)

        // Ignore SIGQUIT from the terminal -- prevents crash report when closing
        // an app launched via `swift run`. The terminal sends SIGQUIT on exit.
        signal(SIGQUIT, SIG_IGN)
    }

    var body: some Scene {
        let theme = preferences.themeVariant.makeTheme()

        WindowGroup {
            ContentView(engine: engine)
                .frame(minWidth: 1080, minHeight: 760)
                .environment(\.theme, theme)
                .environment(\.preferences, preferences)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .defaultSize(width: 1300, height: 880)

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

        Settings {
            PreferencesView(preferences: preferences)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.preferredColorScheme)
        }
    }
}
