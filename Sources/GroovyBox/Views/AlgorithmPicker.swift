import SwiftUI

struct AlgorithmPicker: View {
    let selectedTrack: String
    let patternView: PatternView
    let trackColor: Color

    private var currentMode: RhythmMode {
        patternView.rhythmMode(for: selectedTrack)
    }

    private struct AlgorithmOption: Identifiable {
        let id: String
        let label: String
        let mode: RhythmMode
    }

    private var options: [AlgorithmOption] {
        let steps = patternView.stepCount
        return [
            AlgorithmOption(id: "manual", label: "Manual", mode: .manual),
            AlgorithmOption(id: "euclidean", label: "Euclidean",
                            mode: .euclidean(EuclideanGenerator(k: 3, n: steps))),
            AlgorithmOption(id: "aksak", label: "Aksak",
                            mode: .aksak(AksakGenerator(groups: [3, 2, 2], totalSteps: steps))),
            AlgorithmOption(id: "phase", label: "Phase",
                            mode: .phase(PhaseGenerator(
                                source: patternView.steps(for: selectedTrack),
                                offset: 0))),
            AlgorithmOption(id: "poly", label: "Poly",
                            mode: .polyrhythm(PolyrhythmGenerator(
                                k1: 3, n1: steps, k2: 4, n2: steps))),
            AlgorithmOption(id: "drunk", label: "Drunk",
                            mode: .drunk(DrunkGenerator(density: 0.4, totalSteps: steps))),
            AlgorithmOption(id: "golomb", label: "Golomb",
                            mode: .golomb(GolombGenerator(order: 5, totalSteps: steps))),
            AlgorithmOption(id: "fib", label: "Fib",
                            mode: .fibonacci),
            AlgorithmOption(id: "cell", label: "Cell",
                            mode: .cellular(CellularGenerator(rule: 90, totalSteps: steps))),
        ]
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { opt in
                let isSelected = modeId(currentMode) == opt.id
                Button {
                    patternView.setRhythmMode(track: selectedTrack, mode: opt.mode)
                } label: {
                    Text(opt.label.uppercased())
                        .font(GroovyTheme.mono(11, weight: .bold))
                        .foregroundStyle(isSelected ? GroovyTheme.base : GroovyTheme.overlay1)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(isSelected ? trackColor : Color.clear)
                        )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func modeId(_ mode: RhythmMode) -> String {
        switch mode {
        case .manual: return "manual"
        case .euclidean: return "euclidean"
        case .aksak: return "aksak"
        case .phase: return "phase"
        case .polyrhythm: return "poly"
        case .drunk: return "drunk"
        case .golomb: return "golomb"
        case .fibonacci: return "fib"
        case .cellular: return "cell"
        }
    }
}
