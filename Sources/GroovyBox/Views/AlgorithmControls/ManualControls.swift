import SwiftUI

struct ManualControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            IntegerStepperRow(label: "ROTATE",
                              value: $rotate,
                              range: 0...max(patternView.stepCount - 1, 1))

            Text("Tap steps to toggle")
                .font(.mono(.subheadline))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { applyRotation(rotate) }
        .onAppear { rotate = patternView.patternOffset(for: track) }
    }

    private func applyRotation(_ offset: Int) {
        patternView.rotateManualSteps(track: track, offset: offset)
    }
}
