import SwiftUI

struct TrackRow: View {
    let track: String
    let patternView: PatternView
    let isSelected: Bool
    let currentStep: Int
    let onSelect: () -> Void

    private var trackColor: Color { GroovyTheme.trackColor(track) }
    private var label: String { Const.trackLabels[track] ?? track.uppercased() }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                Text(label)
                    .font(GroovyTheme.mono(14, weight: .bold))
                    .foregroundStyle(isSelected ? GroovyTheme.base : trackColor)
                    .frame(width: 68)
                    .frame(maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(isSelected ? trackColor : Color.clear)
                    )
            }
            .buttonStyle(.plain)

            HStack(spacing: 4) {
                ForEach(0..<Const.steps, id: \.self) { step in
                    StepCell(
                        isActive: patternView.isStepActive(track: track, step: step),
                        velocity: patternView.velocity(track: track, step: step),
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor
                    ) {
                        patternView.toggleStep(track: track, step: step)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

struct StepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isCurrent ? GroovyTheme.text.opacity(0.5) : Color.clear,
                            lineWidth: 2.5
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        if isActive {
            return color.opacity(0.4 + velocity * 0.6)
        }
        return isBeat ? GroovyTheme.padBeat : GroovyTheme.padInactive
    }
}
