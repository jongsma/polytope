import SwiftUI

struct ManualControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rotate: Double = 0

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(max(patternView.stepCount - 1, 1)), color: color)

            Text("Tap steps to toggle")
                .font(GroovyTheme.mono(13))
                .foregroundStyle(Color.secondary.opacity(0.6))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { applyRotation(Int(rotate)) }
        .onAppear { rotate = Double(patternView.patternOffset(for: track)) }
    }

    private func applyRotation(_ offset: Int) {
        patternView.rotateManualSteps(track: track, offset: offset)
    }
}
