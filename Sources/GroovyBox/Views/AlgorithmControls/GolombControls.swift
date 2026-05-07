import SwiftUI

struct GolombControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var order: Int = 5
    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 16) {
            IntegerStepperRow(label: "ORDER",
                              value: $order,
                              range: 4...8)

            Text("Order \(order) Golomb ruler")
                .font(.mono(.body))
                .foregroundStyle(Color.secondary.opacity(0.6))

            IntegerStepperRow(label: "ROTATE",
                              value: $rotate,
                              range: 0...(patternView.stepCount - 1))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: order) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = GolombGenerator(order: order, totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .golomb(gen))
    }

    private func loadFromMode() {
        if case .golomb(let gen) = patternView.rhythmMode(for: track) {
            order = gen.order
        }
        rotate = patternView.patternOffset(for: track)
    }
}
