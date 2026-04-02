import SwiftUI

struct ContentView: View {
    @State private var engine = AudioEngine()
    @State private var selectedTrack = "kick"
    @State private var showEditor = false

    var body: some View {
        ZStack(alignment: .bottom) {
            GroovyTheme.base.ignoresSafeArea()

            if engine.isReady {
                VStack(spacing: 0) {
                    TransportBar(
                        pattern: engine.pattern,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() }
                    )

                    SequencerGrid(
                        pattern: engine.pattern,
                        selectedTrack: selectedTrack,
                        currentStep: engine.currentStep,
                        onSelectTrack: { track in
                            selectedTrack = track
                            showEditor = true
                        }
                    )
                }

                if showEditor {
                    VStack(spacing: 0) {
                        Color.clear
                            .contentShape(Rectangle())
                            .onTapGesture { showEditor = false }

                        EditorPanel(
                            pattern: engine.pattern,
                            selectedTrack: $selectedTrack
                        )
                        .transition(.move(edge: .bottom))
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing Python bridge...")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                }
            }
        }
        .animation(.easeInOut(duration: 0.25), value: showEditor)
        .onAppear {
            engine.initBridge()
            // Start with a simple four-on-the-floor kick for testing
            engine.pattern.steps["kick"] = [
                true, false, false, false,
                true, false, false, false,
                true, false, false, false,
                true, false, false, false
            ]
        }
    }
}
