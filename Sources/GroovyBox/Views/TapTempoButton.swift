import SwiftUI

/// TAP button: each click registers a tap with the wall-clock and pushes
/// the resulting BPM into the binding once at least two taps land within
/// the tracker's reset window. Lives next to BPMControl in the transport
/// bar. Keyboard shortcut `T` triggers a tap without focus on the button.
struct TapTempoButton: View {
    @Binding var bpm: Double
    @State private var tracker = TapTempoTracker()

    var body: some View {
        Button("TAP") {
            registerTap()
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .tooltip("Tap tempo (T) -- click on each beat to set BPM from your tapping")
        .accessibilityLabel("Tap tempo")
        .keyboardShortcut("t", modifiers: [])
    }

    private func registerTap() {
        if let newBPM = tracker.tap(at: Date().timeIntervalSinceReferenceDate) {
            bpm = newBPM
        }
    }
}
