import SwiftUI

struct EuclideanControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k: Int = 3
    @State private var n: Int = 8
    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 8) {
                IntegerStepperRow(label: "BEATS (K)",
                                  value: $k,
                                  range: 0...patternView.stepCount)
                IntegerStepperRow(label: "STEPS (N)",
                                  value: $n,
                                  range: 1...Const.maxSteps)
                IntegerStepperRow(label: "ROTATE",
                                  value: $rotate,
                                  range: 0...(patternView.stepCount - 1))
            }

            HStack(spacing: 6) {
                ForEach(EuclideanGenerator.presets, id: \.0) { name, preset in
                    Button {
                        k = preset.k
                        n = preset.n
                        applyGenerator()
                    } label: {
                        Text(name)
                            .font(.mono(.footnote, weight: .semibold))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(theme.crust))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: k) { applyGenerator() }
        .onChange(of: n) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = EuclideanGenerator(k: k, n: n)
        patternView.setRhythmMode(track: track, mode: .euclidean(gen))
    }

    private func loadFromMode() {
        if case .euclidean(let gen) = patternView.rhythmMode(for: track) {
            k = gen.k
            n = gen.n
        }
        rotate = patternView.patternOffset(for: track)
    }
}
