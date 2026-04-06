import SwiftUI

struct ContentView: View {
    @State private var engine = SequencerEngine()
    @State private var selectedTrack = "kick"
    @State private var showEditor = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            GroovyTheme.base.ignoresSafeArea()

            if engine.isReady {
                VStack(spacing: 0) {
                    TransportBar(
                        patternView: engine.patternView,
                        isPlaying: engine.isPlaying,
                        onPlayToggle: { engine.togglePlayback() },
                        masterVolume: Binding(
                            get: { engine.masterVolume },
                            set: { engine.masterVolume = $0 }
                        )
                    )
                    .zIndex(1)

                    ZStack(alignment: .bottom) {
                        SequencerGrid(
                            patternView: engine.patternView,
                            selectedTrack: selectedTrack,
                            currentStep: engine.currentStep,
                            onSelectTrack: { track in
                                selectedTrack = track
                                showEditor = true
                            }
                        )

                        if showEditor {
                            Color.clear
                                .contentShape(Rectangle())
                                .onTapGesture { showEditor = false }

                            EditorPanel(
                                patternView: engine.patternView,
                                selectedTrack: $selectedTrack,
                                onParamsChanged: { track, params in
                                    engine.updateSynthParams(track: track, params: params)
                                },
                                onClose: { showEditor = false }
                            )
                            .transition(.move(edge: .bottom))
                        }
                    }
                }
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                        .controlSize(.regular)
                    Text("Initializing...")
                        .font(GroovyTheme.mono(14))
                        .foregroundStyle(GroovyTheme.overlay1)
                }
            }
        }
        .animation(reduceMotion ? .none : .easeInOut(duration: 0.25), value: showEditor)
        .onAppear {
            engine.initBridge()
        }
    }
}
