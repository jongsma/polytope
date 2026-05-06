import SwiftUI

struct FibonacciControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            Text("Beats at Fibonacci positions: 0, 1, 2, 3, 5, 8, 13")
                .font(.mono(.subheadline))
                .foregroundStyle(Color.secondary.opacity(0.6))

            IntegerStepperRow(label: "ROTATE",
                              value: $rotate,
                              range: 0...(patternView.stepCount - 1))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
        .onAppear { rotate = patternView.patternOffset(for: track) }
    }
}
