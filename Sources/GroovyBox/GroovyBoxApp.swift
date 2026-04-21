import SwiftUI

@main
struct GroovyBoxApp: App {
    @AppStorage("com.tonefreak.groovybox.preferences.theme")
    private var themeRawValue: String = ThemeVariant.system.rawValue

    private var selectedVariant: ThemeVariant {
        ThemeVariant(rawValue: themeRawValue) ?? .system
    }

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
        let theme = selectedVariant.makeTheme()

        WindowGroup {
            ContentView(engine: engine)
                .frame(minWidth: 1080, minHeight: 760)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.preferredColorScheme)
        }
        .defaultSize(width: 1300, height: 880)
        .commands {
            ThemeMenuCommands(themeRawValue: $themeRawValue)
        }

        Window("Mixer", id: "mixer") {
            MixerWindow(engine: engine)
                .environment(\.theme, theme)
                .preferredColorScheme(theme.preferredColorScheme)
                .frame(minWidth: 520, minHeight: 320)
        }
        .defaultSize(width: 560, height: 420)
        .windowResizability(.contentMinSize)
        .keyboardShortcut("m", modifiers: [.command, .shift])
    }
}

struct ThemeMenuCommands: Commands {
    @Binding var themeRawValue: String

    var body: some Commands {
        CommandMenu("Theme") {
            ForEach(ThemeVariant.allCases) { variant in
                Button {
                    themeRawValue = variant.rawValue
                } label: {
                    if variant.rawValue == themeRawValue {
                        Label(variant.displayName, systemImage: "checkmark")
                    } else {
                        Text(variant.displayName)
                    }
                }
            }
        }
    }
}
