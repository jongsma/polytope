import SwiftUI

struct SequencerGrid: View {
    let patternView: PatternView
    let selectedTrack: String
    let currentStep: Int
    let onSelectTrack: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Beat markers
            HStack(spacing: 4) {
                Color.clear.frame(width: 76)
                ForEach(0..<Const.steps, id: \.self) { step in
                    RoundedRectangle(cornerRadius: 2)
                        .fill(step == currentStep
                              ? GroovyTheme.accent
                              : (step % 4 == 0 ? GroovyTheme.surface0 : GroovyTheme.padInactive))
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
                    onSelect: { onSelectTrack(track) }
                )
                .padding(.vertical, 2)
            }
        }
        .padding(.vertical, 4)
    }
}
