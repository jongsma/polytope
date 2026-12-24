import SwiftUI

/// Compact circular pan dial. The track-coloured notch sits at 12 o'clock
/// for centre and rotates +/-135 degrees for full L / full R, so small
/// pan values are easy to dial in. Vertical drag adjusts pan (up = right,
/// down = left, matching KnobView). Double-click recentres. Used on
/// single-stem track rows; multi-stem (Phase / Polyrhythm) tracks show
/// `PanSpreadIndicator` in the same slot instead.
struct PanIndicator: View {
    @Binding var pan: Float
    let trackColor: Color
    let trackName: String
    /// Called once per press, at its start (the mixer column selects the
    /// track); the dial's own gestures are unchanged.
    var onTouch: () -> Void = {}
    /// False hides the L / R readout under the dial; it becomes the
    /// tooltip instead (the mixer column, which has no room for it).
    var showsLabel = true

    /// Maximum visual rotation off centre at full pan, in degrees. 135 is
    /// the standard knob convention -- leaves a 90-degree dead arc at the
    /// bottom so "up = centre" stays unambiguous.
    private let maxAngle: Double = 135

    @State private var dragStartPan: Float?
    @State private var touched = false
    @GestureState private var pressed = false

    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                // Background ring -- the visible travel arc
                Circle()
                    .trim(from: 0.125, to: 0.875)
                    .stroke(Color.secondary.opacity(0.25), lineWidth: 2)
                    .rotationEffect(.degrees(90))

                // Active arc from 12 o'clock to current pan position.
                // Positive pan grows the arc clockwise toward the right
                // side; negative pan grows it counter-clockwise toward
                // the left, so the fill direction follows the notch.
                if abs(pan) > 0.005 {
                    Circle()
                        .trim(from: arcTrim.lower, to: arcTrim.upper)
                        .stroke(trackColor.opacity(0.85), lineWidth: 2)
                        .rotationEffect(.degrees(90))
                }

                // Pointer notch -- small line from centre toward the edge,
                // rotated by the current pan angle.
                Capsule()
                    .fill(trackColor)
                    .frame(width: 2, height: 8)
                    .offset(y: -6)
                    .rotationEffect(.degrees(Double(pan) * maxAngle))
            }
            .frame(width: 26, height: 26)
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { drag in
                            if dragStartPan == nil { dragStartPan = pan }
                            // 200pt vertical drag = full -1...+1 sweep,
                            // matching KnobView's sensitivity.
                            let delta = Float(-drag.translation.height / 100)
                            pan = max(-1, min(1, (dragStartPan ?? pan) + delta))
                        }
                        .onEnded { _ in dragStartPan = nil },
                    TapGesture(count: 2).onEnded { pan = 0 }
                )
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .updating($pressed) { _, state, _ in state = true }
                    .onChanged { _ in
                        if !touched {
                            touched = true
                            onTouch()
                        }
                    }
            )
            .onChange(of: pressed) { _, isPressed in
                if !isPressed { touched = false }
            }

            if showsLabel {
                Text(panLabel)
                    .font(.mono(.callout))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
        }
        .tooltip(showsLabel ? nil : panLabel)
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

    /// Drawing the arc from 12 o'clock to the current pointer angle.
    /// SwiftUI's `Circle().trim` runs clockwise from 3 o'clock; with the
    /// +90 deg rotation applied in the body, trim 0.5 lands at 12 o'clock
    /// (centre). Positive pan extends the arc clockwise toward the right
    /// (trim 0.5 -> 0.5 + frac); negative pan extends it counter-clockwise
    /// toward the left (trim 0.5 - frac -> 0.5).
    private var arcTrim: (lower: CGFloat, upper: CGFloat) {
        let centre: CGFloat = 0.5
        let frac = CGFloat(abs(pan)) * CGFloat(maxAngle / 360)
        if pan >= 0 {
            return (centre, centre + frac)
        } else {
            return (centre - frac, centre)
        }
    }

    private var panLabel: String {
        if abs(pan) < 0.01 { return "C" }
        let pct = Int(abs(pan) * 100)
        return pan < 0 ? "L\(pct)" : "R\(pct)"
    }
}
