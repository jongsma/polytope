import SwiftUI

/// Help menu: What's New in Polytope. Replaces the system "Polytope Help"
/// item, which only reports that the app has no help book. The system's
/// Help search field stays.
struct HelpCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    static let menuTitle = "What's New in Polytope"

    var body: some Commands {
        CommandGroup(replacing: .help) {
            Button(Self.menuTitle) {
                WhatsNewPresenter.shared.showFromHelp()
                openWindow(id: WhatsNewWindow.sceneID)
            }
        }
    }
}
