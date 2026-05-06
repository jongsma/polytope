import SwiftUI

struct DrunkControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var density: Double = 0.4
    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                KnobView(label: "DENSITY", value: $density, range: 0...1, color: color)

                Button {
                    applyGenerator()
                } label: {
                    Text("REROLL")
                        .font(.mono(.subheadline, weight: .bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(color))
                }
                .buttonStyle(.plain)
            }

            IntegerStepperRow(label: "ROTATE",
                              value: $rotate,
                              range: 0...(patternView.stepCount - 1))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: density) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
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
        rotate = patternView.patternOffset(for: track)
    }
}
