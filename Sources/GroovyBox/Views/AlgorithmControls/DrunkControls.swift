import SwiftUI

struct DrunkControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var density: Double = 0.4
    @State private var rotate: Double = 0

    var body: some View {
        HStack(spacing: 24) {
            KnobView(label: "DENSITY", value: $density, range: 0...1, color: color)

            Button {
                applyGenerator()
            } label: {
                Text("REROLL")
                    .font(GroovyTheme.mono(13, weight: .bold))
                    .foregroundStyle(GroovyTheme.base)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 8).fill(color))
            }
            .buttonStyle(.plain)

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: density) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = DrunkGenerator(density: Float(density), totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .drunk(gen))
    }

    private func loadFromMode() {
        if case .drunk(let gen) = patternView.rhythmMode(for: track) {
            density = Double(gen.density)
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
