import SwiftUI

struct AksakControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var groups: [Int] = [3, 2, 2]
    @State private var rotate: Double = 0

    /// Seeds the @State from the model so a freshly created view (the
    /// editor re-creates it after a roll or Back) starts on the real
    /// values and its onChange handlers never see a load-time change.
    init(track: String, patternView: PatternView, color: Color) {
        self.track = track
        self.patternView = patternView
        self.color = color
        if case .aksak(let gen) = patternView.rhythmMode(for: track) {
            _groups = State(initialValue: gen.groups)
        }

        _rotate = State(initialValue: Double(patternView.patternOffset(for: track)))
    }

    var body: some View {
        VStack(spacing: 12) {
            Text(formula)
                .font(.mono(.title3, weight: .bold))
                .foregroundStyle(color)

            HStack(spacing: 4) {
                ForEach(Array(groups.enumerated()), id: \.offset) { idx, g in
                    Button {
                        groups.remove(at: idx)
                        applyGenerator()
                    } label: {
                        Text("\(g)")
                            .font(.mono(.headline, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 32, height: 32)
                            .background(RoundedRectangle(cornerRadius: 6).fill(color))
                    }
                    .buttonStyle(.plain)
                }
            }

            HStack(spacing: 6) {
                Button("+2") {
                    groups.append(2)
                    applyGenerator()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("+3") {
                    groups.append(3)
                    applyGenerator()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            HStack(spacing: 6) {
                ForEach(AksakGenerator.presets, id: \.0) { name, preset in
                    Button(name) {
                        groups = preset.groups
                        applyGenerator()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

            KnobView(label: "ROTATE", value: $rotate, range: 0...Double(patternView.length(for: track) - 1), color: color)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: Int(rotate)) }
        .onAppear { loadFromMode() }
    }

    private var formula: String {
        guard !groups.isEmpty else { return "0" }
        return groups.map(String.init).joined(separator: " + ") + " = \(groups.reduce(0, +))"
    }

    private func applyGenerator() {
        let gen = AksakGenerator(groups: groups, totalSteps: patternView.length(for: track))
        patternView.setRhythmMode(track: track, mode: .aksak(gen))
    }

    private func loadFromMode() {
        if case .aksak(let gen) = patternView.rhythmMode(for: track) {
            groups = gen.groups
        }
        rotate = Double(patternView.patternOffset(for: track))
    }
}
