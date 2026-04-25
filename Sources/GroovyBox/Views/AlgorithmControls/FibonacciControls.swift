import SwiftUI

struct FibonacciControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rotate: Double = 0

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text("Beats at Fibonacci positions: 0, 1, 2, 3, 5, 8, 13")
                .font(GroovyTheme.mono(13))
                .foregroundStyle(Color.secondary.opacity(0.6))

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { rotate = Double(patternView.patternOffset(for: track)) }
    }
}
