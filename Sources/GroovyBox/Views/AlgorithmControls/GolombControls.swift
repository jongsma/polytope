import SwiftUI

struct GolombControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var order: Double = 5
    @State private var rotate: Double = 0

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 12) {
            KnobView(label: "ORDER", value: $order, range: 4...8, color: color)

            Text("Order \(Int(order)) Golomb ruler")
                .font(GroovyTheme.mono(12))
                .foregroundStyle(Color.secondary.opacity(0.6))

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: order) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = GolombGenerator(order: Int(order), totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .golomb(gen))
    }

    private func loadFromMode() {
        if case .golomb(let gen) = patternView.rhythmMode(for: track) {
            order = Double(gen.order)
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
