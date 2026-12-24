import SwiftUI

/// Peak meter bar. Stereo renders two upright 3 pt bars with a 2 pt gap
/// (the control bar); horizontal fills left to right across its frame (the
/// main window's mixer column). Values are dB (-60 floor, 0 ceiling). A
/// peak-hold line sits at the held peak.
struct MeterView: View {
    enum Style {
        case horizontal(currentDb: Float, peakHoldDb: Float)
        case stereo(leftCurrentDb: Float, leftPeakHoldDb: Float,
                    rightCurrentDb: Float, rightPeakHoldDb: Float)
    }

    let style: Style

    var body: some View {
        Group {
            switch style {
            case .horizontal(let current, let hold):
                horizontalBar(currentDb: current, peakHoldDb: hold)
            case .stereo(let lCur, let lHold, let rCur, let rHold):
                HStack(spacing: 2) {
                    bar(currentDb: lCur, peakHoldDb: lHold, width: 3)
                    bar(currentDb: rCur, peakHoldDb: rHold, width: 3)
                }
            }
        }
        // Meter is decorative; VoiceOver users get the fader's dB value.
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func bar(currentDb: Float, peakHoldDb: Float, width: CGFloat) -> some View {
        GeometryReader { geom in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.08))

                // Current level fill
                if currentDb > Self.floor {
                    LinearGradient(
                        colors: [Color.green, Color.green, Color.yellow, Color.red],
                        startPoint: .bottom,
                        endPoint: .top
                    )
                    .mask(
                        Rectangle()
                            .frame(height: heightForDb(currentDb, totalHeight: geom.size.height))
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 1.5))
                }

                // Peak-hold marker
                if peakHoldDb > Self.floor && peakHoldDb > currentDb + 0.5 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.7))
                        .frame(height: 1)
                        .offset(y: -heightForDb(peakHoldDb, totalHeight: geom.size.height) + 0.5)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .frame(width: width)
    }

    /// The level bar on its side: fills from the leading edge, the
    /// peak-hold line is vertical.
    @ViewBuilder
    private func horizontalBar(currentDb: Float, peakHoldDb: Float) -> some View {
        GeometryReader { geom in
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.secondary.opacity(0.08))

                if currentDb > Self.floor {
                    LinearGradient(
                        colors: [Color.green, Color.green, Color.yellow, Color.red],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .mask(
                        Rectangle()
                            .frame(width: heightForDb(currentDb, totalHeight: geom.size.width))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 1.5))
                }

                if peakHoldDb > Self.floor && peakHoldDb > currentDb + 0.5 {
                    Rectangle()
                        .fill(Color.primary.opacity(0.7))
                        .frame(width: 1)
                        .offset(x: heightForDb(peakHoldDb, totalHeight: geom.size.width) - 0.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func heightForDb(_ db: Float, totalHeight: CGFloat) -> CGFloat {
        let clamped = max(Self.floor, min(0, db))
        let fraction = (clamped - Self.floor) / (0 - Self.floor)
        return CGFloat(fraction) * totalHeight
    }

    private static let floor: Float = -60
}
