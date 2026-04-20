import SwiftUI

struct TrackRow: View {
    let track: String
    let patternView: PatternView
    let isSelected: Bool
    let currentStep: Int
    let onSelect: () -> Void
    let cursorStep: Int
    let cursorVisible: Bool
    let onCellClick: (Int) -> Void

    @Environment(\.theme) private var theme

    private var trackColor: Color { theme.trackColor(track) }
    private var label: String { patternView.displayName(for: track) }

    private var algorithmBadge: String? {
        let mode = patternView.rhythmMode(for: track)
        if case .manual = mode { return nil }
        return mode.name
    }

    private var stemASteps: [Bool]? { patternView.stemA(for: track) }
    private var stemBSteps: [Bool]? { patternView.stemB(for: track) }

    var body: some View {
        HStack(spacing: 8) {
            Button(action: onSelect) {
                VStack(spacing: 2) {
                    Text(label)
                        .font(GroovyTheme.mono(14, weight: .bold))
                        .foregroundStyle(isSelected ? .black : trackColor)
                    if let badge = algorithmBadge {
                        Text(badge)
                            .font(GroovyTheme.mono(8, weight: .semibold))
                            .foregroundStyle(isSelected ? Color.black.opacity(0.7) : Color.secondary.opacity(0.6))
                    }
                }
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
                    let isActive = patternView.isStepActive(track: track, step: step)
                    let velocity = patternView.velocity(track: track, step: step)
                    let stemAOn = stemASteps.map { step < $0.count && $0[step] } ?? false
                    let stemBOn = stemBSteps.map { step < $0.count && $0[step] } ?? false
                    let isMultiStem = stemASteps != nil

                    MultiStepCell(
                        isActive: isActive,
                        velocity: velocity,
                        isCurrent: step == currentStep,
                        isBeat: step % 4 == 0,
                        color: trackColor,
                        isMultiStem: isMultiStem,
                        stemAOn: stemAOn,
                        stemBOn: stemBOn,
                        isCursor: isSelected && step == cursorStep,
                        cursorVisible: cursorVisible,
                        cursorColor: theme.accent
                    ) {
                        let mode = patternView.rhythmMode(for: track)
                        if case .manual = mode {
                            patternView.toggleStep(track: track, step: step)
                        } else if case .phase = mode {
                            patternView.togglePhaseSource(track: track, step: step)
                        }
                        onCellClick(step)
                    }
                }
            }
        }
        .padding(.horizontal, 24)
    }
}

struct MultiStepCell: View {
    let isActive: Bool
    let velocity: Double
    let isCurrent: Bool
    let isBeat: Bool
    let color: Color
    let isMultiStem: Bool
    let stemAOn: Bool
    let stemBOn: Bool
    let isCursor: Bool
    let cursorVisible: Bool
    let cursorColor: Color
    let onToggle: () -> Void

    var body: some View {
        Button(action: onToggle) {
            RoundedRectangle(cornerRadius: 8)
                .fill(fillColor)
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(borderColor, lineWidth: borderWidth)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(
                            isCursor && cursorVisible ? cursorColor : Color.clear,
                            lineWidth: 1.5
                        )
                )
        }
        .buttonStyle(.plain)
    }

    private var fillColor: Color {
        if !isActive {
            return isBeat
                ? Color.primary.opacity(0.16)
                : Color.primary.opacity(0.08)
        }
        if isMultiStem {
            if stemAOn && stemBOn {
                return color.opacity(0.5 + velocity * 0.5)
            } else if stemBOn {
                return color.opacity(0.25 + velocity * 0.3)
            }
        }
        return color.opacity(0.4 + velocity * 0.6)
    }

    private var borderColor: Color {
        if isCurrent {
            return Color.primary.opacity(0.5)
        }
        if isMultiStem && isActive && stemAOn && stemBOn {
            return Color.white.opacity(0.3)
        }
        if isMultiStem && isActive && stemBOn && !stemAOn {
            return color.opacity(0.5)
        }
        return Color.clear
    }

    private var borderWidth: CGFloat {
        if isCurrent { return 2.5 }
        if isMultiStem && isActive { return 1.5 }
        return 0
    }
}
