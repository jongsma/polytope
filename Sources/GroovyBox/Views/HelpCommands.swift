import SwiftUI

/// Help menu: Polytope Manual (Option-Cmd-?), then What's New in Polytope.
/// Replaces the system "Polytope Help" item, which only reports that the
/// app has no help book. The system's Help search field (Cmd-?) stays.
/// Also replaces Polytope > About Polytope with the custom About window
/// (`AboutWindow`).
struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    static let menuTitle = "What's New in Polytope"
    static let manualTitle = ManualWindow.title
    static let manualShortcut = KeyboardShortcut("?", modifiers: [.command, .option])

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(AboutWindow.title) {
                openWindow(id: AboutWindow.sceneID)
            }
        }
        CommandGroup(replacing: .help) {
            // Reopens at the last page; only "?" buttons and links navigate.
            Button(Self.manualTitle) {
                openWindow(id: ManualWindow.sceneID)
            }
            .keyboardShortcut(Self.manualShortcut)
            Button(Self.menuTitle) {
                WhatsNewPresenter.shared.showFromHelp()
                openWindow(id: WhatsNewWindow.sceneID)
            }
        }
    }
}
