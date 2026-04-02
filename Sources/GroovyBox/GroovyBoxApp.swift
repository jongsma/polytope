import SwiftUI
import Foundation

@main
struct GroovyBoxApp: App {
    init() {
        // Pin PythonKit to Python 3.13 to match the project venv
        if getenv("PYTHON_LIBRARY") == nil {
            setenv("PYTHON_LIBRARY", "/opt/homebrew/opt/python@3.13/Frameworks/Python.framework/Versions/3.13/lib/libpython3.13.dylib", 1)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 1080, minHeight: 760)
        }
        .defaultSize(width: 1300, height: 880)
    }
}
