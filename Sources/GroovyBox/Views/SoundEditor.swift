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
                                color: trackColor,
                                curve: curveForParam(key)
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

    /// Stage ordering: signal flow from attack to tail, output last.
    /// Prefixes not in this list sort alphabetically after the known ones.
    private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                     "click", "sub", "pitch", "ks", "lp",
                                     "drive", "fold", "asym", "hp"]

    private func groupedParams(_ params: [String: Double]) -> [ParamGroup] {
        // Group keys by prefix
        var buckets: [String: [String]] = [:]
        for key in params.keys {
            let prefix = stagePrefix(key)
            buckets[prefix, default: []].append(key)
        }
        // Sort keys within each bucket
        for prefix in buckets.keys {
            buckets[prefix]?.sort()
        }
        // Order buckets by stage order, then alphabetically for unknown prefixes
        let knownSet = Set(Self.stageOrder)
        let ordered = buckets.keys.sorted { a, b in
            let idxA = Self.stageOrder.firstIndex(of: a)
            let idxB = Self.stageOrder.firstIndex(of: b)
            switch (idxA, idxB) {
            case (.some(let ia), .some(let ib)): return ia < ib
            case (.some, .none): return true
            case (.none, .some): return false
            case (.none, .none): return a < b
            }
        }
        return ordered.compactMap { prefix in
            guard let keys = buckets[prefix] else { return nil }
            return ParamGroup(label: prefix.uppercased(), keys: keys)
        }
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

    /// Decay and time params get exponential curve for fine control at short values.
    private func curveForParam(_ key: String) -> Double {
        if key.contains("decay") || key.contains("time") {
            return 2.0
        }
        return 1.0
    }
}
