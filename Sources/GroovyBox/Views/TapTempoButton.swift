import SwiftUI

/// TAP button: each click registers a tap with the wall-clock and pushes
/// the resulting BPM into the binding once at least two taps land within
/// the tracker's reset window. Lives next to BPMControl in the transport
/// bar. Keyboard shortcut `T` triggers a tap without focus on the button.
struct TapTempoButton: View {
    @Binding var bpm: Double
    /// T, or nil while a text field is edited (`TransportToolbar.tapShortcut`).
    var shortcut: KeyboardShortcut? = KeyboardShortcut("t", modifiers: [])
    /// `.mini` in the control bar's display, whose rows are 18 pt.
    var size: ControlSize = .small
    @State private var tracker = TapTempoTracker()

    var body: some View {
        Button("TAP") {
            registerTap()
        }
        .buttonStyle(.bordered)
        .controlSize(size)
        .tooltip("Tap tempo (T) -- click on each beat to set BPM from your tapping")
        .accessibilityLabel("Tap tempo")
        .keyboardShortcut(shortcut)
    }

    private func registerTap() {
        if let newBPM = tracker.tap(at: Date().timeIntervalSinceReferenceDate) {
            bpm = newBPM
        }
    }
}
