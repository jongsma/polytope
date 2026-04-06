import SwiftUI

struct KnobView: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color

    @State private var dragStartValue: Double?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(GroovyTheme.surface0, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                Circle()
                    .trim(from: 0.15, to: 0.15 + normalizedValue * 0.7)
                    .stroke(color, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                Circle()
                    .fill(
                        RadialGradient(
                            colors: [GroovyTheme.surface0, GroovyTheme.padInactive],
                            center: .init(x: 0.35, y: 0.35),
                            startRadius: 0,
                            endRadius: 28
                        )
                    )
                    .padding(6)
            }
            .frame(width: 56, height: 56)
            .gesture(
                DragGesture(minimumDistance: 2)
                    .onChanged { drag in
                        if dragStartValue == nil {
                            dragStartValue = value
                        }
                        let span = range.upperBound - range.lowerBound
                        let delta = -drag.translation.height / 200 * span
                        value = min(range.upperBound,
                                    max(range.lowerBound,
                                        (dragStartValue ?? value) + delta))
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                    }
            )
            .onTapGesture(count: 2) {
                value = (range.lowerBound + range.upperBound) / 2
            }

            Text(label)
                .font(GroovyTheme.mono(11, weight: .semibold))
                .foregroundStyle(GroovyTheme.overlay1)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%.0f%%", normalizedValue * 100))
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            @unknown default: break
            }
        }
    }

    private var normalizedValue: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return (value - range.lowerBound) / span
    }
}
