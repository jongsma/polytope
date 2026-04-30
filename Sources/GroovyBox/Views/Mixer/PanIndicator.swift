import SwiftUI

/// Horizontal centerline with a single dot at the current pan position.
/// Drag horizontally to pan -1 (full left) ... +1 (full right). Double-click
/// re-centers to 0. Used on single-stem track strips; multi-stem (Phase /
/// Polyrhythm) tracks show `PanSpreadIndicator` in the same slot instead.
struct PanIndicator: View {
    @Binding var pan: Float
    let trackColor: Color
    let trackName: String

    var body: some View {
        GeometryReader { geom in
            ZStack {
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity)

                // Center tick
                Rectangle()
                    .fill(Color.secondary.opacity(0.4))
                    .frame(width: 1, height: 6)

                Circle()
                    .fill(trackColor.opacity(0.8))
                    .frame(width: 8, height: 8)
                    .offset(x: dotOffset(in: geom.size.width))
            }
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .onChanged { drag in
                            let center = geom.size.width / 2
                            let fraction = (drag.location.x - center) / (center * 0.9)
                            pan = max(-1, min(1, Float(fraction)))
                        },
                    TapGesture(count: 2)
                        .onEnded { pan = 0 }
                )
            )
            .accessibilityElement()
            .accessibilityLabel("\(trackName) pan")
            .accessibilityValue(panLabel)
            .accessibilityAdjustableAction { direction in
                let step: Float = 0.05
                switch direction {
                case .increment: pan = min(1, pan + step)
                case .decrement: pan = max(-1, pan - step)
                default: break
                }
            }
        }
        .frame(height: 16)
    }

    private func dotOffset(in width: CGFloat) -> CGFloat {
        let maxOffset = width * 0.45
        return CGFloat(pan) * maxOffset
    }

    private var panLabel: String {
        if abs(pan) < 0.01 { return "centre" }
        let pct = Int(abs(pan) * 100)
        return pan < 0 ? "L\(pct)" : "R\(pct)"
    }
}
