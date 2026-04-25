import SwiftUI

struct CellularControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rule: Double = 90
    @State private var rotate: Double = 0

    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                KnobView(label: "RULE \(Int(rule))", value: $rule, range: 0...255, color: color)
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
            }

            HStack(spacing: 6) {
                ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
                    Button {
                        rule = Double(ruleNum)
                        applyGenerator()
                    } label: {
                        Text(name)
                            .font(GroovyTheme.mono(10, weight: .semibold))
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
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = CellularGenerator(rule: Int(rule), totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .cellular(gen))
    }

    private func loadFromMode() {
        if case .cellular(let gen) = patternView.rhythmMode(for: track) {
            rule = Double(gen.rule)
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
