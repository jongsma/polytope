import SwiftUI

// Shared look for a bypassed FX lane (spec 2026-10-31): light diagonal
// stripes over the area and a small balloon marking it, used by the FX
// panel, the grid and the mixer column.

/// Button tooltips and balloon accessibility labels.
enum FXBypassText {
    static func buttonTooltip(_ scope: FXBypassScope, displayName: String, bypassed: Bool) -> String {
        switch scope {
        case .master:
            return bypassed
                ? "Enable the master FILTER, CRUSH and STUTTER"
                : "Bypass the master FILTER, CRUSH and STUTTER"
        case .track:
            return bypassed ? "Enable all \(displayName) FX" : "Bypass all \(displayName) FX"
        }
    }

    /// `displayName` is ignored for `.master`.
    static func balloonLabel(_ scope: FXBypassScope, displayName: String) -> String {
        switch scope {
        case .master: return "Master FX bypassed"
        case .track: return "\(displayName) FX bypassed"
        }
    }
}

enum BypassedMark {
    case master, track

    static let masterText = "M"
    static let trackSymbol = "nosign"
}

/// How strongly the stripes show. `.light` is for large areas such as a
/// whole mixer column, where the standard stripes overpower the controls.
enum BypassStripeWeight {
    case standard, light

    var spacing: CGFloat { self == .standard ? 6 : 8 }
    var lineWidth: CGFloat { self == .standard ? 1.5 : 1 }
    var opacity: Double { self == .standard ? 0.22 : 0.12 }
}

/// Parallel 45-degree lines across the rect.
struct BypassStripes: Shape {
    var spacing: CGFloat = 6

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard spacing > 0, rect.width > 0, rect.height > 0 else { return path }
        // Lines run bottom-left to top-right; x0 is where each meets the bottom edge.
        var x0 = rect.minX - rect.height
        while x0 < rect.maxX {
            path.move(to: CGPoint(x: x0, y: rect.maxY))
            path.addLine(to: CGPoint(x: x0 + rect.height, y: rect.minY))
            x0 += spacing
        }
        return path
    }
}

extension View {
    /// Steps past a track's end (R16): the bypass stripes at standard
    /// weight in neutral `Color.primary`, not the destructive red, since a
    /// short track is not an error. Grid, mini lane and PITCH editor.
    func pastEndStripes(cornerRadius: CGFloat) -> some View {
        let weight = BypassStripeWeight.standard
        return overlay {
            BypassStripes(spacing: weight.spacing)
                .stroke(Color.primary.opacity(weight.opacity), lineWidth: weight.lineWidth)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}

struct BypassedBalloon: View {
    let mark: BypassedMark
    @Environment(\.theme) private var theme

    var body: some View {
        ZStack {
            Circle().fill(theme.destructive)
            switch mark {
            case .master:
                Text(BypassedMark.masterText)
                    .font(.mono(.caption2, weight: .bold))
                    .foregroundStyle(.black)
            case .track:
                Image(systemName: BypassedMark.trackSymbol)
                    .font(.mono(.caption2, weight: .bold))
                    .foregroundStyle(.black)
            }
        }
        .frame(width: 16, height: 16)
    }
}

private struct BypassedLookModifier: ViewModifier {
    let isBypassed: Bool
    let mark: BypassedMark
    let accessibilityLabel: String
    let dims: Bool
    let cornerRadius: CGFloat
    let stripes: BypassStripeWeight
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .opacity(dims && isBypassed ? 0.45 : 1)
            .overlay {
                BypassStripes(spacing: stripes.spacing)
                    .stroke(theme.destructive.opacity(stripes.opacity), lineWidth: stripes.lineWidth)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
                    .opacity(isBypassed ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay(alignment: .topTrailing) {
                BypassedBalloon(mark: mark)
                    .offset(x: 6, y: -6)
                    .opacity(isBypassed ? 1 : 0)
                    .allowsHitTesting(false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityLabel)
                    .accessibilityHidden(!isBypassed)
            }
    }
}

extension View {
    /// Content dims to 0.45 when `dims && isBypassed`. The overlays are always
    /// present (opacity switched) so toggling never rebuilds the content.
    func bypassedLook(
        _ isBypassed: Bool,
        mark: BypassedMark,
        accessibilityLabel: String,
        dims: Bool = false,
        cornerRadius: CGFloat = 8,
        stripes: BypassStripeWeight = .standard
    ) -> some View {
        modifier(BypassedLookModifier(
            isBypassed: isBypassed, mark: mark, accessibilityLabel: accessibilityLabel,
            dims: dims, cornerRadius: cornerRadius, stripes: stripes))
    }
}

#Preview("Bypassed look") {
    HStack(spacing: 24) {
        ForEach([true, false], id: \.self) { on in
            VStack(spacing: 24) {
                RoundedRectangle(cornerRadius: 8).fill(.gray.opacity(0.3))
                    .frame(width: 120, height: 60)
                    .bypassedLook(on, mark: .master, accessibilityLabel: "Master FX bypassed", dims: true)
                RoundedRectangle(cornerRadius: 8).fill(.gray.opacity(0.3))
                    .frame(width: 120, height: 60)
                    .bypassedLook(on, mark: .track, accessibilityLabel: "KICK FX bypassed")
            }
        }
    }
    .padding(40)
}
