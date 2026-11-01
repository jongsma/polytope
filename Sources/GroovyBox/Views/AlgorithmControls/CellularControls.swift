import SwiftUI

struct CellularControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var rule: Double = 90
    @State private var rotate: Double = 0

    /// Seeds the @State from the model so a freshly created view (the
    /// editor re-creates it after a roll or Back) starts on the real
    /// values and its onChange handlers never see a load-time change.
    init(track: String, patternView: PatternView, color: Color) {
        self.track = track
        self.patternView = patternView
        self.color = color
        if case .cellular(let gen) = patternView.rhythmMode(for: track) {
            _rule = State(initialValue: Double(gen.rule))
        }

        _rotate = State(initialValue: Double(patternView.patternOffset(for: track)))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                KnobView(label: "RULE \(Int(rule))", value: $rule, range: 0...255, color: color)
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.length(for: track) - 1), color: color)
            }

            HStack(spacing: 6) {
                ForEach(CellularGenerator.presets, id: \.1) { name, ruleNum in
                    Button(name) {
                        rule = Double(ruleNum)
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
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = CellularGenerator(rule: Int(rule), totalSteps: patternView.length(for: track))
        patternView.setRhythmMode(track: track, mode: .cellular(gen))
    }

    private func loadFromMode() {
        if case .cellular(let gen) = patternView.rhythmMode(for: track) {
            rule = Double(gen.rule)
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
