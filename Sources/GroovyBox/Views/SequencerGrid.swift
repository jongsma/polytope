import SwiftUI

struct SequencerGrid: View {
    let patternView: PatternView
    /// Read here rather than passed in as an `Int`: `currentStep` changes on
    /// every step while playing, and reading it in the parent's body would
    /// re-render the whole ContentView (including EditorPanel, whose engine
    /// submenu AppKit dismisses when rebuilt).
    let engine: SequencerEngine
    let selectedTrack: String
    let onSelectTrack: (String) -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (String, Int) -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        let currentStep = engine.currentStep
        VStack(spacing: 0) {
            // Beat markers
            HStack(spacing: 4) {
                Color.clear.frame(width: 76)
                ForEach(0..<Const.steps, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? theme.accent
                              : (step % 4 == 0
                                 ? Color.primary.opacity(0.16)
                                 : Color.primary.opacity(0.08)))
                        .frame(height: 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)

            // Track rows fill remaining space equally
            ForEach(Const.tracks, id: \.self) { track in
                TrackRow(
                    track: track,
                    patternView: patternView,
                    isSelected: track == selectedTrack,
                    currentStep: currentStep,
                    onSelect: { onSelectTrack(track) },
                    cursorStep: cursorStep,
                    cursorVisible: cursorVisible,
                    onCellClick: { step in onCellClick(track, step) }
                )
                .padding(.vertical, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
