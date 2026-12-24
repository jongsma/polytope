import SwiftUI

/// Horizontal gain fader for the main window's mixer column. A click
/// jumps the handle to the pointer and the drag is absolute from there;
/// a drag that lands strictly within
/// `unityDetent` of unity snaps to it. A dB readout floats over the
/// fader while it is hovered or dragged and takes no layout width.
///
/// `value` is linear gain; the fader is linear in gain.
struct HorizontalFader: View {
    @Binding var value: Float
    let range: ClosedRange<Float>
    /// Gain that is 0 dB: the tick, the double-click reset and the detent.
    let unityGain: Float
    let accessibilityLabel: String
    /// Called once per press, at its first event.
    let onTouch: () -> Void

    /// A drag snaps to unity when `abs(value - unity) < unityDetent`.
    static let unityDetent: Float = 0.02

    @State private var hovered = false
    /// True from a press's first event to its end, so `onTouch` fires
    /// once per press.
    @State private var touched = false
    /// Reset by SwiftUI on both end and cancel of the drag.
    @GestureState private var dragging = false

    init(value: Binding<Float>, range: ClosedRange<Float> = 0...1.5, unityGain: Float = 1.0,
         accessibilityLabel: String, onTouch: @escaping () -> Void = {}) {
        self._value = value
        self.range = range
        self.unityGain = unityGain
        self.accessibilityLabel = accessibilityLabel
        self.onTouch = onTouch
    }

    /// The gain at `x` along a fader `width` wide: linear, clamped to
    /// `range`, and `unity` when strictly within `unityDetent` of it.
    /// Drags only; double-click and VoiceOver steps never snap.
    static func value(forX x: CGFloat, width: CGFloat, range: ClosedRange<Float>, unity: Float) -> Float {
        guard width > 0 else { return range.lowerBound }
        let fraction = min(max(0, x / width), 1)
        let span = Double(range.upperBound - range.lowerBound)
        let v = Float(Double(range.lowerBound) + Double(fraction) * span)
        let clamped = min(range.upperBound, max(range.lowerBound, v))
        return abs(clamped - unity) < unityDetent ? unity : clamped
    }

    /// "-inf dB" at 0, "%+.1f dB" otherwise (the old strip's readout).
    static func dbLabel(_ gain: Float) -> String {
        guard gain > 0 else { return "-inf dB" }
        return String(format: "%+.1f dB", 20 * log10f(gain))
    }

    var body: some View {
        GeometryReader { geom in
            let width = geom.size.width
            ZStack(alignment: .leading) {
                // Groove
                Capsule()
                    .fill(Color.secondary.opacity(0.12))
                    .frame(height: 4)
                // Filled part, up to the handle
                Capsule()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: x(of: value, width: width), height: 4)
                // Unity tick
                Rectangle()
                    .fill(Color.secondary.opacity(0.5))
                    .frame(width: 1, height: 12)
                    .offset(x: x(of: unityGain, width: width) - 0.5)
                // Handle
                RoundedRectangle(cornerRadius: 2)
                    .fill(Color.primary.opacity(0.9))
                    .frame(width: 8, height: 18)
                    .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
                    .offset(x: x(of: value, width: width) - 4)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .local)
                        .updating($dragging) { _, state, _ in state = true }
                        .onChanged { drag in
                            if !touched {
                                touched = true
                                onTouch()
                            }
                            value = Self.value(forX: drag.location.x, width: width,
                                               range: range, unity: unityGain)
                        },
                    TapGesture(count: 2).onEnded {
                        guard Preferences.shared.doubleClickResetEnabled else { return }
                        value = unityGain
                    }
                )
            )
        }
        .onChange(of: dragging) { _, isDragging in
            if !isDragging { touched = false }
        }
        .onHover { hovered = $0 }
        // Always present, shown by opacity: hover and press never change
        // the view tree mid-click.
        .overlay {
            Text(Self.dbLabel(value))
                    .font(.mono(.caption))
                    .monospacedDigit()
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(.regularMaterial, in: Capsule())
                    .offset(y: -14)
                    .opacity(hovered || dragging ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
        }
        .tooltip(Self.dbLabel(value))
        .accessibilityElement()
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(Self.dbLabel(value))
        .accessibilityAdjustableAction { direction in
            let step: Float = 0.02
            switch direction {
            case .increment: value = min(range.upperBound, value + step)
            case .decrement: value = max(range.lowerBound, value - step)
            default: break
            }
        }
    }

    private func x(of gain: Float, width: CGFloat) -> CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        let fraction = (min(range.upperBound, max(range.lowerBound, gain)) - range.lowerBound) / span
        return CGFloat(fraction) * width
    }
}
