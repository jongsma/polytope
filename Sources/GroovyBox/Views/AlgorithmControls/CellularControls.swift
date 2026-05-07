import SwiftUI

struct CellularControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rule: Int = 90
    @State private var rotate: Int = 0

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 16) {
                RuleStepperRow(value: $rule, range: 0...255)
                IntegerStepperRow(label: "ROTATE",
                                  value: $rotate,
                                  range: 0...(patternView.stepCount - 1))
            }

            HStack(spacing: 6) {
                ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
                    Button(name) {
                        rule = ruleNum
                        applyGenerator()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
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
