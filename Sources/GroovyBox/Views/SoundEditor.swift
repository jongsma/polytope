import SwiftUI

struct SoundEditor: View {
    @Bindable var patternView: PatternView
    let track: String
    var onParamsChanged: ((String, [String: Double]) -> Void)?

    private var trackColor: Color { GroovyTheme.trackColor(track) }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            if let params = patternView.params[track] {
                HStack(spacing: 12) {
                    let grouped = groupedParams(params)
                    ForEach(Array(grouped.enumerated()), id: \.offset) { _, group in
                        // Stage header
                        Text(group.label)
                            .font(GroovyTheme.mono(10, weight: .bold))
                            .foregroundStyle(trackColor.opacity(0.6))
                            .rotationEffect(.degrees(-90))
                            .fixedSize()
                            .frame(width: 14)

                        ForEach(group.keys, id: \.self) { key in
                            KnobView(
                                label: displayLabel(key),
                                value: Binding(
                                    get: { patternView.params[track]?[key] ?? 0 },
                                    set: { newValue in
                                        patternView.params[track]?[key] = newValue
                                        if let allParams = patternView.params[track] {
                                            onParamsChanged?(track, allParams)
                                        }
                                    }
                                ),
                                range: patternView.paramRanges[track]?[key] ?? 0...1,
                                color: trackColor
                            )
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
            } else {
                Text("Tap RAND to generate sounds")
                    .font(GroovyTheme.mono(14))
                    .foregroundStyle(GroovyTheme.overlay1)
                    .frame(maxWidth: .infinity)
                    .padding()
            }
        }
    }

    private struct ParamGroup {
        let label: String
        let keys: [String]
    }

    private func groupedParams(_ params: [String: Double]) -> [ParamGroup] {
        let sortedKeys = params.keys.sorted()
        var groups: [ParamGroup] = []
        var currentPrefix = ""
        var currentKeys: [String] = []

        for key in sortedKeys {
            let prefix = stagePrefix(key)
            if prefix != currentPrefix {
                if !currentKeys.isEmpty {
                    groups.append(ParamGroup(label: currentPrefix.uppercased(), keys: currentKeys))
                }
                currentPrefix = prefix
                currentKeys = [key]
            } else {
                currentKeys.append(key)
            }
        }
        if !currentKeys.isEmpty {
            groups.append(ParamGroup(label: currentPrefix.uppercased(), keys: currentKeys))
        }
        return groups
    }

    private func stagePrefix(_ key: String) -> String {
        if let idx = key.firstIndex(of: "_") {
            return String(key[key.startIndex..<idx])
        }
        return key
    }

    private func displayLabel(_ key: String) -> String {
        if let idx = key.firstIndex(of: "_") {
            let suffix = key[key.index(after: idx)...]
            return suffix.replacingOccurrences(of: "_", with: " ").uppercased()
        }
        return key.uppercased()
    }
}
