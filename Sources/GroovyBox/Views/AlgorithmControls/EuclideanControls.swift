import SwiftUI

struct EuclideanControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k: Double = 3
    @State private var n: Double = 8
    @State private var rotate: Double = 0

    /// Seeds the @State from the model so a freshly created view (the
    /// editor re-creates it after a roll or Back) starts on the real
    /// values and its onChange handlers never see a load-time change.
    init(track: String, patternView: PatternView, color: Color) {
        self.track = track
        self.patternView = patternView
        self.color = color
        if case .euclidean(let gen) = patternView.rhythmMode(for: track) {
            _k = State(initialValue: Double(gen.k))
            _n = State(initialValue: Double(gen.n))
        }

        _rotate = State(initialValue: Double(patternView.patternOffset(for: track)))
    }

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                KnobView(label: "BEATS (K)", value: $k, range: 0...Double(patternView.length(for: track)), color: color)
                KnobView(label: "STEPS (N)", value: $n, range: 1...Double(Const.maxSteps), color: color)
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.length(for: track) - 1), color: color)
            }

            HStack(spacing: 6) {
                ForEach(EuclideanGenerator.presets, id: \.0) { name, preset in
                    Button(name) {
                        k = Double(preset.k)
                        n = Double(preset.n)
                        applyGenerator()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: k) { applyGenerator() }
        .onChange(of: n) { applyGenerator() }
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private func applyGenerator() {
        let gen = EuclideanGenerator(k: Int(k), n: Int(n))
        patternView.setRhythmMode(track: track, mode: .euclidean(gen))
    }

    private func loadFromMode() {
        if case .euclidean(let gen) = patternView.rhythmMode(for: track) {
            k = Double(gen.k)
            n = Double(gen.n)
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
