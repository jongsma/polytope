import SwiftUI

struct ManualControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    var body: some View {
        HStack(alignment: .top, spacing: 24) {
            group("FILL") {
                ForEach(StepFill.allCases, id: \.self) { fill in
                    Button(fill.label) {
                        patternView.applyFill(track: track, fill)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .tooltip(fill.help)
                }
            }

            group("SHIFT") {
                Button {
                    patternView.shiftManual(track: track, by: -1)
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Shift pattern one step earlier")
                .tooltip("Shift the row one step earlier. The first step wraps to the end; velocities and notes move with their hits.")

                Button {
                    patternView.shiftManual(track: track, by: 1)
                } label: {
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Shift pattern one step later")
                .tooltip("Shift the row one step later. The last step wraps to the start; velocities and notes move with their hits.")
            }

            group("TRANSFORM") {
                Button("Invert") {
                    patternView.invertManual(track: track)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Invert pattern")
                .tooltip("Flip every step in the row: hits become rests and rests become hits.")

                Button("Reverse") {
                    patternView.reverseManual(track: track)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("Reverse pattern")
                .tooltip("Play the row backwards. Velocities and notes move with their hits.")

                Menu("Invert To") {
                    ForEach(Const.tracks.filter { $0 != track }, id: \.self) { other in
                        Button(patternView.displayName(for: other)) {
                            patternView.invertManual(track: track, onto: other)
                        }
                    }
                }
                .menuStyle(.button)
                .buttonStyle(.bordered)
                .controlSize(.small)
                .fixedSize()
                .accessibilityLabel("Invert pattern onto another track")
                .tooltip("Write the inverse of this row onto another track, which becomes a Manual row and keeps its length. This row stays as it is.")
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private func group<Content: View>(_ title: String,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.mono(.caption))
                .foregroundStyle(.secondary)
            HStack(spacing: 6) {
                content()
            }
        }
    }
}
