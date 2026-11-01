import SwiftUI

struct GolombControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var order: Double = 5
    @State private var rotate: Double = 0

    /// Seeds the @State from the model so a freshly created view (the
    /// editor re-creates it after a roll or Back) starts on the real
    /// values and its onChange handlers never see a load-time change.
    init(track: String, patternView: PatternView, color: Color) {
        self.track = track
        self.patternView = patternView
        self.color = color
        if case .golomb(let gen) = patternView.rhythmMode(for: track) {
            _order = State(initialValue: Double(gen.order))
        }

        _rotate = State(initialValue: Double(patternView.patternOffset(for: track)))
    }

    var body: some View {
        HStack(spacing: 12) {
            KnobView(label: "ORDER", value: $order, range: 4...8, color: color)

            Text("Order \(Int(order)) Golomb ruler")
                .font(.mono(.body))
                .foregroundStyle(Color.secondary.opacity(0.6))

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.length(for: track) - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: order) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = GolombGenerator(order: Int(order), totalSteps: patternView.length(for: track))
        patternView.setRhythmMode(track: track, mode: .golomb(gen))
    }

    private func loadFromMode() {
        if case .golomb(let gen) = patternView.rhythmMode(for: track) {
            order = Double(gen.order)
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
