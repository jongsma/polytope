import SwiftUI

struct KnobView: View {
    let label: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color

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
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let delta = -drag.translation.height / 150
                        let span = range.upperBound - range.lowerBound
                        value = min(range.upperBound,
                                    max(range.lowerBound,
                                        value + delta * span))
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
    }

    private var normalizedValue: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return (value - range.lowerBound) / span
    }
}
