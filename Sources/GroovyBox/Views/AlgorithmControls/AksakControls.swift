import SwiftUI

struct AksakControls: View {
    let track: String
    let patternView: PatternView
    let color: Color

    @State private var groups: [Int] = [3, 2, 2]
    @State private var rotate: Int = 0

    @Environment(\.theme) private var theme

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
                Button {
                    groups.append(2)
                    applyGenerator()
                } label: {
                    Text("+2")
                        .font(.mono(.subheadline, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)

                Button {
                    groups.append(3)
                    applyGenerator()
                } label: {
                    Text("+3")
                        .font(.mono(.subheadline, weight: .bold))
                        .foregroundStyle(Color.secondary)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 6) {
                ForEach(AksakGenerator.presets, id: \.0) { name, preset in
                    Button {
                        groups = preset.groups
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

            IntegerStepperRow(label: "ROTATE",
                              value: $rotate,
                              range: 0...(patternView.stepCount - 1))
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
        .onChange(of: rotate) { patternView.setPatternOffset(track: track, offset: rotate) }
        .onAppear { loadFromMode() }
    }

    private var formula: String {
        guard !groups.isEmpty else { return "0" }
        return groups.map(String.init).joined(separator: " + ") + " = \(groups.reduce(0, +))"
    }

    private func applyGenerator() {
        let gen = AksakGenerator(groups: groups, totalSteps: patternView.stepCount)
        patternView.setRhythmMode(track: track, mode: .aksak(gen))
    }

    private func loadFromMode() {
        if case .aksak(let gen) = patternView.rhythmMode(for: track) {
            groups = gen.groups
        }
        rotate = patternView.patternOffset(for: track)
    }
}
