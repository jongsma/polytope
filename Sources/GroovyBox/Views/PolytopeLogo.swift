import SwiftUI

/// Polytope mark: triangle (kick), square (hi-hat) and pentagon (clap)
/// inscribed in one circle, sharing the downbeat vertex. Three cycles of
/// different length starting together is the polyrhythm the app generates,
/// drawn as a polytope. Colours follow the active theme's track palette,
/// so the mark re-tints with every Catppuccin variant.
struct PolytopeMark: View {
    @Environment(\.theme) private var theme
    var size: CGFloat = 22

    private static let square:   [CGPoint] = [.init(x: 24, y: 7), .init(x: 42, y: 25), .init(x: 24, y: 43), .init(x: 6, y: 25)]
    private static let triangle: [CGPoint] = [.init(x: 24, y: 7), .init(x: 39.59, y: 34), .init(x: 8.41, y: 34)]
    private static let pentagon: [CGPoint] = [.init(x: 24, y: 7), .init(x: 41.12, y: 19.44), .init(x: 34.58, y: 39.56), .init(x: 13.42, y: 39.56), .init(x: 6.88, y: 19.44)]

    var body: some View {
        Canvas { ctx, canvasSize in
            let s = canvasSize.width / 48
            let small = canvasSize.width <= 24
            let lineWidth = (small ? 4.2 : canvasSize.width <= 40 ? 3.36 : 2.8) * s
            let style = StrokeStyle(lineWidth: lineWidth, lineJoin: .round)
            func polygon(_ pts: [CGPoint]) -> Path {
                var p = Path()
                p.addLines(pts.map { CGPoint(x: $0.x * s, y: $0.y * s) })
                p.closeSubpath()
                return p
            }
            ctx.stroke(polygon(Self.square), with: .color(theme.hihat), style: style)
            if !small { ctx.stroke(polygon(Self.pentagon), with: .color(theme.clap), style: style) }
            ctx.stroke(polygon(Self.triangle), with: .color(theme.kick), style: style)
            let r = (small ? 4.6 : 3.6) * s
            ctx.fill(Path(ellipseIn: CGRect(x: 24 * s - r, y: 7 * s - r, width: r * 2, height: r * 2)), with: .color(.primary))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Mark + wordmark for the leading edge of the toolbar.
struct PolytopeLogo: View {
    var markSize: CGFloat = 22

    var body: some View {
        HStack(spacing: markSize * 0.28) {
            PolytopeMark(size: markSize)
            Text("Polytope")
                .font(.system(size: markSize * 0.68, weight: .heavy, design: .monospaced))
                .tracking(-markSize * 0.03)
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Polytope")
    }
}

#Preview {
    PolytopeLogo().padding()
}
