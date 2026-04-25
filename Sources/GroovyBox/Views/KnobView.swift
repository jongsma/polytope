import SwiftUI

struct KnobView: View {
    /// Standard knob slot width used across the editor. Any view that
    /// replaces a knob in a row (discrete-param menu, type chip, etc.)
    /// should constrain itself to this so the horizontal rhythm stays
    /// uniform. Circle diameter is 56pt; 4pt padding each side.
    static let slotWidth: CGFloat = 64

    let label: String
    var displayLabel: String? = nil
    @Binding var value: Double
    let range: ClosedRange<Double>
    let color: Color
    /// Curve exponent: 1.0 = linear, >1 = more resolution at low end (good for decay/time params)
    var curve: Double = 1.0

    @State private var dragStartValue: Double?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle()
                    .trim(from: 0.15, to: 0.85)
                    .stroke(Color.secondary.opacity(0.2), lineWidth: 3)
                    .rotationEffect(.degrees(90))

                Circle()
                    .trim(from: 0.15, to: 0.15 + normalizedValue * 0.7)
                    .stroke(color, lineWidth: 3)
                    .rotationEffect(.degrees(90))

                Circle()
                    .fill(
                        RadialGradient(
                            // Outer stop is 0.15 (not 0.08 from the global migration map) to compensate
                            // for gradient blending; keeps the knob cap visibly dimensional.
                            colors: [Color.secondary.opacity(0.2), Color.primary.opacity(0.15)],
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
                            dragStartValue = normalizedValue
                        }
                        let delta = -drag.translation.height / 200
                        let newNorm = min(1, max(0, (dragStartValue ?? normalizedValue) + delta))
                        value = denormalize(newNorm)
                    }
                    .onEnded { _ in
                        dragStartValue = nil
                    }
            )
            .onTapGesture(count: 2) {
                value = (range.lowerBound + range.upperBound) / 2
            }

            VStack(spacing: 1) {
                // Always reserve the displayLabel slot so knobs with and
                // without displayLabels share the same overall height. The
                // empty string still occupies a line; opacity hides it when
                // no value is supplied.
                Text(displayLabel ?? " ")
                    .font(GroovyTheme.mono(9, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .opacity(displayLabel == nil ? 0 : 1)
                Text(label)
                    .font(GroovyTheme.mono(11, weight: .semibold))
                    .foregroundStyle(Color.secondary.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .frame(width: Self.slotWidth)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(String(format: "%.0f%%", normalizedValue * 100))
        .accessibilityAdjustableAction { direction in
            let normStep = 1.0 / 20.0
            let norm = normalizedValue
            switch direction {
            case .increment: value = denormalize(min(1, norm + normStep))
            case .decrement: value = denormalize(max(0, norm - normStep))
            @unknown default: break
            }
        }
    }

    /// Normalize value to 0-1, applying curve (inverse power)
    private var normalizedValue: Double {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let linear = (value - range.lowerBound) / span
        guard curve != 1.0 else { return linear }
        return pow(linear, 1.0 / curve)
    }

    /// Convert normalized 0-1 back to value, applying curve (power)
    private func denormalize(_ norm: Double) -> Double {
        let span = range.upperBound - range.lowerBound
        let shaped = curve != 1.0 ? pow(norm, curve) : norm
        return range.lowerBound + shaped * span
    }
}
