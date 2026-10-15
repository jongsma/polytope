import SwiftUI

struct SoundEditor: View {
    @Bindable var patternView: PatternView
    let track: String
    /// Optional: enables the LEVEL knob's modulation halo and click-to-bind ring.
    var engine: SequencerEngine? = nil
    var onParamsChanged: ((String, [String: Double]) -> Void)?
    var onEngineChanged: ((String, any SynthEngine) -> Void)?

    @Environment(\.theme) private var theme

    private var trackColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }

    var body: some View {
        VStack(spacing: 12) {
            // Parameter knobs + level
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    if let params = patternView.params[track] {
                        HStack(spacing: 12) {
                            let grouped = groupedParams(params)
                            ForEach(Array(grouped.enumerated()), id: \.offset) { _, group in
                                Text(group.label)
                                    .font(.mono(.footnote, weight: .bold))
                                    .foregroundStyle(trackColor.opacity(0.6))
                                    .rotationEffect(.degrees(-90))
                                    .fixedSize()
                                    .frame(width: 14)

                                let discrete = patternView.discreteParams(for: track)
                                ForEach(group.keys, id: \.self) { key in
                                    if let labels = discrete[key] {
                                        discreteParamMenu(key: key, labels: labels)
                                            .notMappable()
                                    } else {
                                        soundKnob(key: key)
                                    }
                                }
                            }
                        }
                        .padding(.leading, 24)
                        .padding(.trailing, 32)
                        .padding(.vertical, 16)
                        .modifier(NotMappableUnlessStreamed(streamed: isStreamed))
                    } else {
                        Text("No parameters")
                            .font(.mono(.headline))
                            .foregroundStyle(Color.secondary.opacity(0.6))
                            .frame(maxWidth: .infinity)
                            .padding()
                    }
                }
                // Right-edge fade hints "more →" when knobs overflow the
                // viewport. Mask cuts the ScrollView's alpha directly so the
                // last knob fades out smoothly regardless of theme background
                // colour (theme.mantle is near-transparent on the System
                // theme, so an overlay-gradient barely shows there).
                .mask(
                    HStack(spacing: 0) {
                        Rectangle().fill(Color.black)
                        LinearGradient(
                            colors: [Color.black, Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 48)
                    }
                )

                // Level knob -- always visible, pinned right
                Divider()
                    .frame(height: 50)
                    .padding(.horizontal, 8)
                levelKnob
                    .padding(.trailing, 24)
            }
        }
    }

    private var trackIndex: Int { Const.tracks.firstIndex(of: track) ?? 0 }

    /// True when the track's current engine renders through the C++ voice
    /// pool, so its continuous knobs can take an LFO.
    private var isStreamed: Bool {
        guard let e = pendingEngine else { return false }
        return StreamedEngines.slotKeys(for: e) != nil
    }

    /// The track's engine in the pending pattern (nil when the sequencer
    /// engine is absent or the track unknown).
    private var pendingEngine: (any SynthEngine)? {
        guard engine != nil,
              let i = patternView.pending.trackIndex(for: track) else { return nil }
        return patternView.pending.tracks[i].engine
    }

    @ViewBuilder
    private func soundKnob(key: String) -> some View {
        let target = pendingEngine.map { StreamedEngines.isTarget(key, engine: $0) } ?? false
        let isTune = TuneFormat.isTuneKey(key)
        let knob = KnobView(
            label: StreamedEngines.displayTitle(for: key),
            displayLabel: isTune ? TuneFormat.label(patternView.params[track]?[key] ?? 0) : nil,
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
            curve: curveForParam(key),
            help: patternView.engineParamHelp(track: track, key: key),
            modulationLookup: target ? engine?.modulationLookup(trackIndex: trackIndex, synthParam: key) : nil,
            accessibilityUsesDisplayLabel: isTune
        )
        if target, let engine {
            knob.assignableTarget(LFOTarget(trackIndex: trackIndex, kind: .synth, param: key), engine: engine)
        } else {
            knob
        }
    }

    @ViewBuilder
    private var levelKnob: some View {
        let idx = Const.tracks.firstIndex(of: track) ?? 0
        let knob = KnobView(
            label: "LEVEL",
            value: Binding(
                get: { Double(patternView.gain(for: track)) },
                set: { patternView.setGain(track: track, gain: Float($0)) }
            ),
            range: ModTarget.gain.knob()?.range ?? 0...1.5,
            color: trackColor,
            modulationLookup: engine?.modulationLookup(trackIndex: idx, kind: .gain)
        )
        if let engine {
            knob.assignableTarget(LFOTarget(trackIndex: idx, kind: .gain), engine: engine)
        } else {
            knob
        }
    }

    private struct ParamGroup {
        let label: String
        let keys: [String]
    }

    private static let stageOrder = ["smack", "head", "body", "wire", "tone", "air",
                                     "fm", "op1", "op2", "op3", "op4", "wg", "vo", "pu", "st", "pd", "sc",
                                     "click", "sub", "pitch", "ks", "lp",
                                     "drive", "fold", "asym", "hp"]

    private func groupedParams(_ params: [String: Double]) -> [ParamGroup] {
        var buckets: [String: [String]] = [:]
        for key in params.keys {
            let prefix = stagePrefix(key)
            buckets[prefix, default: []].append(key)
        }
        for prefix in buckets.keys {
            buckets[prefix]?.sort()
        }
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

    private func discreteParamMenu(key: String, labels: [String]) -> some View {
        let range = patternView.paramRanges[track]?[key] ?? 0...1
        let minVal = Int(range.lowerBound)
        let currentVal = Int(patternView.params[track]?[key] ?? range.lowerBound)
        let selectedIdx = currentVal - minVal
        let selectedLabel = selectedIdx >= 0 && selectedIdx < labels.count ? labels[selectedIdx] : "\(currentVal)"

        return VStack(spacing: 6) {
            Menu {
                ForEach(Array(labels.enumerated()), id: \.offset) { idx, label in
                    Button {
                        patternView.params[track]?[key] = Double(minVal + idx)
                        if let allParams = patternView.params[track] {
                            onParamsChanged?(track, allParams)
                        }
                    } label: {
                        if idx == selectedIdx {
                            Label(label, systemImage: "checkmark")
                        } else {
                            Text(label)
                        }
                    }
                }
            } label: {
                Text(selectedLabel)
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .truncationMode(.tail)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity)
                    .background(theme.crust)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)

            Text(StreamedEngines.displayTitle(for: key))
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineLimit(1)
        }
        .frame(width: KnobView.slotWidth)
    }

    private func curveForParam(_ key: String) -> Double {
        ParamCurve.knobCurve(for: key)
    }
}

/// Applies `.notMappable()` unless the engine is streamed (whose continuous
/// knobs are LFO targets and whose discrete menus are wrapped individually).
private struct NotMappableUnlessStreamed: ViewModifier {
    let streamed: Bool
    func body(content: Content) -> some View {
        if streamed { content } else { content.notMappable() }
    }
}

/// Value text for a Tune knob: signed semitones, one decimal (ruling R10).
enum TuneFormat {
    static func isTuneKey(_ key: String) -> Bool { key.hasSuffix("_tune") }
    static func label(_ semitones: Double) -> String {
        let r = (semitones * 10).rounded() / 10
        if r == 0 { return "0.0 st" }
        return String(format: "%+.1f st", r)
    }
}
