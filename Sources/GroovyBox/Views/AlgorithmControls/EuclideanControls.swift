import SwiftUI

struct EuclideanControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var k: Double = 3
    @State private var n: Double = 8
    @State private var rotate: Double = 0

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 24) {
                KnobView(label: "BEATS (K)", value: $k, range: 0...Double(patternView.stepCount), color: color)
                KnobView(label: "STEPS (N)", value: $n, range: 1...Double(Const.maxSteps), color: color)
                KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.stepCount - 1), color: color)
            }

            HStack(spacing: 6) {
                ForEach(EuclideanGenerator.presets, id: \.0) { name, preset in
                    Button {
                        k = Double(preset.k)
                        n = Double(preset.n)
                        applyGenerator()
                    } label: {
                        Text(name)
                            .font(GroovyTheme.mono(10, weight: .semibold))
                            .foregroundStyle(GroovyTheme.overlay1)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(GroovyTheme.surface0))
                    }
                    .buttonStyle(.plain)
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
