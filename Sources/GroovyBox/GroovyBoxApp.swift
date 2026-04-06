import SwiftUI

@main
struct GroovyBoxApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 1300, height: 880)
    }
}
