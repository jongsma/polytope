import SwiftUI

struct CellularControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rule: Int = 90
    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                RuleStepperRow(value: $rule, range: 0...255)
                IntegerStepperRow(label: "ROTATE",
                                  value: $rotate,
                                  range: 0...(patternView.stepCount - 1))
            }

            HStack(spacing: 6) {
                ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
                    Button {
                        rule = ruleNum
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
        .onChange(of: rule) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = CellularGenerator(rule: rule, totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .cellular(gen))
    }

    private func loadFromMode() {
        if case .cellular(let gen) = patternView.rhythmMode(for: track) {
            rule = gen.rule
        }
        rotate = patternView.patternOffset(for: track)
    }
}
