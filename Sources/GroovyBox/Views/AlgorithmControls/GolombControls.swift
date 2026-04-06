import SwiftUI

struct GolombControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var order: Double = 5

    var body: some View {
        HStack(spacing: 24) {
            KnobView(label: "ORDER", value: $order, range: 4...8, color: color)

            Text("Order \(Int(order)) Golomb ruler")
                .font(GroovyTheme.mono(12))
                .foregroundStyle(GroovyTheme.overlay1)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: order) { applyGenerator() }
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
    }
}
