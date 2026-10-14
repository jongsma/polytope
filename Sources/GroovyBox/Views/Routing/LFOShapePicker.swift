import SwiftUI

/// One cycle of an LFO shape, drawn from the same evaluator the audio
/// thread uses (`LFOShape.output`). S&H draws the fixed example levels.
struct LFOShapeIcon: View {
    let shape: LFOShape

    var body: some View {
        Canvas { ctx, size in
            let n = 48
            var path = Path()
            for i in 0...n {
                let x = Double(i) / Double(n)
                let v: Double
                if shape == .sampleHold {
                    v = LFOPreview.sampleHoldExample(Int(x * 4 * 0.999))
                } else {
                    v = shape.output(phase: x, held: 0)
                }
                let pt = CGPoint(x: x * size.width,
                                 y: (1 - (v + 1) / 2) * (size.height - 2) + 1)
                if i == 0 { path.move(to: pt) } else { path.addLine(to: pt) }
            }
            ctx.stroke(path, with: .foreground, lineWidth: 1.5)
        }
        .frame(width: 26, height: 14)
        .accessibilityHidden(true)
    }
}

/// Five icon buttons replacing the shape menu. The selected one is
/// filled with the accent colour.
struct LFOShapePicker: View {
    @Binding var shape: LFOShape

    var body: some View {
        HStack(spacing: 4) {
            ForEach(LFOShape.allCases, id: \.self) { s in
                let on = s == shape
                Button {
                    shape = s
                } label: {
                    LFOShapeIcon(shape: s)
                        .foregroundStyle(on ? Color.white : Color.primary.opacity(0.75))
                        .frame(width: 38, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(on ? Color.accentColor : Color(nsColor: .controlBackgroundColor))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 6)
                                .stroke(on ? Color.accentColor : Color.secondary.opacity(0.35), lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .tooltip(s.displayName)
                .accessibilityLabel(s.displayName)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
