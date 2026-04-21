import SwiftUI

/// Custom vertical fader. Stock SwiftUI `Slider` is horizontal only, and
/// `.rotationEffect` wrecks hit-testing + VoiceOver. A drag-based custom
/// control is cleaner and gives us full control over the handle look.
///
/// `value` is linear gain (caller chooses range, typically 0.0 ... 1.5 for
/// tracks, 0.0 ... 1.0 for master). The fader is linear in gain; a dB scale
/// is implied via tick marks at 0 dB / -6 dB / -12 dB.
struct VerticalFader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    /// Gain value that represents unity (0 dB). Used for the double-click reset
    /// and the tick position.
    let unityGain: Float
    let accessibilityLabel: String

    init(
        value: Binding<Float>,
        range: ClosedRange<Float>,
        unityGain: Float = 1.0,
        accessibilityLabel: String
    ) {
        self._value = value
        self.range = range
        self.unityGain = unityGain
        self.accessibilityLabel = accessibilityLabel
    }

    var body: some View {
        GeometryReader { geom in
            ZStack(alignment: .bottom) {
                // Background track
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.secondary.opacity(0.12))
                    .frame(width: 6)
                    .frame(maxHeight: .infinity)
                    .frame(maxWidth: .infinity)

                // Filled track (current level)
                RoundedRectangle(cornerRadius: 3)
                    .fill(Color.secondary.opacity(0.25))
                    .frame(width: 6, height: filledHeight(in: geom.size.height))
                    .frame(maxWidth: .infinity, alignment: .center)

                // Unity tick (0 dB) and -6 dB / -12 dB ticks
                ForEach(tickGains, id: \.self) { gain in
                    Rectangle()
                        .fill(Color.secondary.opacity(0.3))
                        .frame(width: 14, height: 1)
                        .offset(y: -gainToY(gain, height: geom.size.height))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }

                // Handle
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.primary.opacity(0.9))
                    .frame(width: 20, height: 8)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .offset(y: -gainToY(value, height: geom.size.height))
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { drag in
                        // Snap-to-click: clicking anywhere on the fader track
                        // jumps the handle to that Y position, then drag is
                        // absolute from there. Matches most DAW fader UX.
                        let y = min(max(0, drag.location.y), geom.size.height)
                        let fraction = 1.0 - (y / geom.size.height)
                        let raw = range.lowerBound + Float(fraction) * (range.upperBound - range.lowerBound)
                        value = min(range.upperBound, max(range.lowerBound, raw))
                    }
            )
            .onTapGesture(count: 2) {
                value = unityGain
            }
            .accessibilityElement()
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(dbLabel)
            .accessibilityAdjustableAction { direction in
                let step: Float = 0.02 // ~0.5 dB near unity
                switch direction {
                case .increment:
                    value = min(range.upperBound, value + step)
                case .decrement:
                    value = max(range.lowerBound, value - step)
                default: break
                }
            }
        }
        .frame(width: 24)
    }

    // MARK: - Geometry helpers

    private func gainToY(_ gain: Float, height: CGFloat) -> CGFloat {
        let fraction = (gain - range.lowerBound) / (range.upperBound - range.lowerBound)
        return CGFloat(fraction) * height
    }

    private func filledHeight(in height: CGFloat) -> CGFloat {
        gainToY(value, height: height)
    }

    private var tickGains: [Float] {
        // Unity + half + quarter of unity, clamped to range.
        [unityGain, unityGain * 0.5, unityGain * 0.25].filter { $0 >= range.lowerBound && $0 <= range.upperBound }
    }

    private var dbLabel: String {
        let db = 20 * log10f(max(0.0001, value))
        return String(format: "%+.1f dB", db)
    }
}
