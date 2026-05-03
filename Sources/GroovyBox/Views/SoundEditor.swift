import SwiftUI

struct SoundEditor: View {
    @Bindable var patternView: PatternView
    let track: String
    var onParamsChanged: ((String, [String: Double]) -> Void)?
    var onEngineChanged: ((String, any SynthEngine) -> Void)?

    @Environment(\.theme) private var theme

    @State private var editingName = false
    @State private var renameHovering = false
    @State private var nameText = ""
    @FocusState private var nameFieldFocused: Bool

    private var trackColor: Color {
        theme.trackColor(track, custom: patternView.customColor(for: track))
    }

    var body: some View {
        VStack(spacing: 12) {
            // Engine picker + track name
            HStack(spacing: 16) {
                TrackColorPicker(patternView: patternView, track: track)

                // Track name field
                if editingName {
                    TextField("Name", text: $nameText)
                        .font(.mono(14, weight: .bold))
                        .foregroundStyle(trackColor)
                        .frame(width: 100)
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFieldFocused)
                        .onSubmit {
                            patternView.setDisplayName(track: track, name: nameText)
                            editingName = false
                        }
                        .onKeyPress(.escape) {
                            // Cancel rename without saving. .handled blocks the
                            // window-level escape cascade in ContentView so it
                            // doesn't also close the editor panel.
                            editingName = false
                            return .handled
                        }
                        .onExitCommand {
                            editingName = false
                        }
                        .onChange(of: nameFieldFocused) { _, focused in
                            // Commit on focus loss (click outside) -- only if
                            // we're still in edit mode (i.e., not already
                            // cancelled by Escape or submitted by Return).
                            if !focused && editingName {
                                patternView.setDisplayName(track: track, name: nameText)
                                editingName = false
                            }
                        }
                        .onAppear {
                            nameFieldFocused = true
                        }
                } else {
                    Button {
                        nameText = patternView.displayName(for: track)
                        editingName = true
                        renameHovering = false
                    } label: {
                        HStack(spacing: 6) {
                            Text(patternView.displayName(for: track))
                                .font(.mono(14, weight: .bold))
                                .foregroundStyle(trackColor)
                            Image(systemName: "pencil")
                                .font(.system(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(renameHovering ? Color.primary.opacity(0.08) : Color.clear)
                                .animation(.easeInOut(duration: 0.12), value: renameHovering)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rename track")
                    .onHover { renameHovering = $0 }
                }

                Spacer()
            }
            .padding(.horizontal, 24)

            // Parameter knobs + level
            HStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    if let params = patternView.params[track] {
                        HStack(spacing: 12) {
                            let grouped = groupedParams(params)
                            ForEach(Array(grouped.enumerated()), id: \.offset) { _, group in
                                Text(group.label)
                                    .font(.mono(10, weight: .bold))
                                    .foregroundStyle(trackColor.opacity(0.6))
                                    .rotationEffect(.degrees(-90))
                                    .fixedSize()
                                    .frame(width: 14)

                                let discrete = patternView.discreteParams(for: track)
                                ForEach(group.keys, id: \.self) { key in
                                    if let labels = discrete[key] {
                                        discreteParamMenu(key: key, labels: labels)
                                    } else {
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
                        }
                        .padding(.leading, 24)
                        .padding(.trailing, 32)
                        .padding(.vertical, 16)
                    } else {
                        Text("No parameters")
                            .font(.mono(14))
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
                KnobView(
                    label: "LEVEL",
                    value: Binding(
                        get: { Double(patternView.gain(for: track)) },
                        set: { patternView.setGain(track: track, gain: Float($0)) }
                    ),
                    range: 0...1.5,
                    color: trackColor
                )
                .padding(.trailing, 24)
            }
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

    private func displayLabel(_ key: String) -> String {
        if let idx = key.firstIndex(of: "_") {
            let suffix = key[key.index(after: idx)...]
            return suffix.replacingOccurrences(of: "_", with: " ").uppercased()
        }
        return key.uppercased()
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
                    .font(.mono(11, weight: .semibold))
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

            Text(displayLabel(key))
                .font(.mono(11, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineLimit(1)
        }
        .frame(width: KnobView.slotWidth)
    }

    private func curveForParam(_ key: String) -> Double {
        if key.contains("decay") || key.contains("time") {
            return 2.0
        }
        if key.contains("pitch") || key.contains("freq") {
            return 2.0
        }
        return 1.0
    }
}
