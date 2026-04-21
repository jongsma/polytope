import SwiftUI

/// Horizontal bar with two dots at ±spread. Draggable outward to increase
/// spread, inward to decrease. Used on multi-stem (Phase / Polyrhythm) track
/// strips. Bound to `patternView.panSpread(for:)` via a `Binding<Float>`.
struct PanSpreadIndicator: View {
    @Binding var spread: Float
    let trackColor: Color
    let trackName: String

    var body: some View {
        GeometryReader { geom in
            ZStack {
                // Centerline
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity)

                // Left dot
                Circle()
                    .fill(trackColor.opacity(0.7))
                    .frame(width: 6, height: 6)
                    .offset(x: -dotOffset(in: geom.size.width))

                // Right dot
                Circle()
                    .fill(trackColor.opacity(0.7))
                    .frame(width: 6, height: 6)
                    .offset(x: dotOffset(in: geom.size.width))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .local)
                    .onChanged { drag in
                        let center = geom.size.width / 2
                        let distanceFromCenter = abs(drag.location.x - center)
                        let fraction = min(1.0, distanceFromCenter / (center * 0.9))
                        spread = Float(fraction)
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("\(trackName) stem pan spread")
            .accessibilityValue(String(format: "spread %.0f%%", spread * 100))
            .accessibilityAdjustableAction { direction in
                let step: Float = 0.05
                switch direction {
                case .increment:
                    spread = min(1, spread + step)
                case .decrement:
                    spread = max(0, spread - step)
                default: break
                }
            }
        }
        .frame(height: 16)
    }

    private func dotOffset(in width: CGFloat) -> CGFloat {
        let maxOffset = width * 0.45
        return CGFloat(spread) * maxOffset
    }
}
