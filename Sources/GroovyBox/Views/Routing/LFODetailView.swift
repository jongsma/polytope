import SwiftUI

/// Detail panel for the selected LFO in the routing window. Hosts the
/// per-LFO controls (toggle / shape / sync / rate or division / phase
/// offset slider) plus the bindings list and "+ Add binding" button,
/// which enters assign-mode via `engine.modAssign.begin(...)`.
struct LFODetailView: View {
    let lfoIndex: Int
    @Bindable var lfo: LFO
    @Bindable var engine: SequencerEngine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Toggle("", isOn: $lfo.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)

                    Picker("Shape", selection: $lfo.shape) {
                        ForEach(LFOShape.allCases, id: \.self) { shape in
                            Text(shape.displayName).tag(shape)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 110)

                    Picker("Polarity", selection: $lfo.polarity) {
                        ForEach(LFOPolarity.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                    .tooltip("Bipolar swings both ways around the knob; unipolar moves from the knob by each amount")

                    Toggle("Sync", isOn: Binding(
                        get: { lfo.rateMode == .sync },
                        set: { lfo.rateMode = $0 ? .sync : .free }
                    ))
                    .toggleStyle(.checkbox)
                    .font(.mono(.footnote))

                    if lfo.rateMode == .sync {
                        Picker("Division", selection: $lfo.division) {
                            ForEach(LFODivision.allCases, id: \.self) { div in
                                Text(div.displayName).tag(div)
                            }
                        }
                        .pickerStyle(.menu)
                        .labelsHidden()
                        .frame(width: 80)
                    } else {
                        HStack(spacing: 4) {
                            TextField("", value: Binding(
                                get: { lfo.rateHz },
                                set: { lfo.rateHz = min(20, max(0.05, $0)) }
                            ), format: .number.precision(.fractionLength(2)))
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 64)
                                .multilineTextAlignment(.trailing)
                                .monospacedDigit()
                            Text("Hz")
                                .font(.mono(.callout))
                                .foregroundStyle(.secondary)
                        }
                    }

                    Spacer()
                }

                HStack(spacing: 8) {
                    Text("Phase offset")
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                    Slider(value: $lfo.phaseOffset, in: 0...1)
                        .frame(width: 200)
                    Text(String(format: "%.2f", lfo.phaseOffset))
                        .font(.mono(.footnote))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                        .frame(width: 36, alignment: .trailing)
                }

                Divider()

                Text("Bindings")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.secondary)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(lfo.bindings.enumerated()), id: \.element.id) { offset, _ in
                        bindingRow(index: offset)
                    }
                    if engine.modAssign.assigningLFO == lfoIndex {
                        // Assign-mode for this LFO: the targets live in
                        // the main window (which ContentView raises),
                        // so say where to click instead of a button
                        // that appears to do nothing.
                        HStack(spacing: 8) {
                            Text("Click a knob with a green ring in the main window or the mixer")
                                .font(.mono(.footnote))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Cancel") {
                                engine.modAssign.cancel()
                            }
                            .font(.mono(.footnote))
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    } else if lfo.bindings.count < 4 {
                        Button {
                            engine.modAssign.begin(forLFOIndex: lfoIndex)
                            // The targets live in the main window. If the
                            // user closed it, reopen it; its ContentView
                            // then opens the editor and raises itself.
                            if !WeakWindowRef.main.isOpen {
                                openWindow(id: "main")
                            }
                        } label: {
                            Text("+ Add binding")
                                .font(.mono(.footnote))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Spacer()
            }
            .padding(20)
        }
    }

    private func setKind(_ kind: ModTarget, param: String? = nil, at index: Int) {
        guard index < lfo.bindings.count else { return }
        lfo.bindings[index].target.setKind(kind, param: param)
        engine.resolveSynthSlots()
    }

    /// The Sound menu for `trackName`'s current engine.
    private func soundMenu(for trackName: String) -> ModTargetMenuModel.SoundMenu {
        guard let i = engine.patternView.pending.trackIndex(for: trackName) else {
            return .init(engineName: "", params: nil)
        }
        let synth = engine.patternView.pending.tracks[i].engine
        let params = StreamedEngines.targetKeys(for: synth)?.map {
            (key: $0, title: StreamedEngines.displayTitle(for: $0))
        }
        return .init(engineName: synth.name, params: params)
    }

    @ViewBuilder
    private func bindingRow(index: Int) -> some View {
        // SwiftUI keeps a row's `Binding(get:set:)` closures alive in
        // its dependency graph briefly after the row is removed; those
        // closures fire one more time with the stale `index`, which on
        // an emptied array crashes with "Index out of range". Each
        // get/set pair below bounds-guards itself rather than relying
        // on the outer `if` -- the outer guard only controls whether
        // the body is rendered, not whether captured closures fire.
        if index < lfo.bindings.count {
            HStack(spacing: 8) {
                Picker("Track", selection: Binding<Int>(
                    get: {
                        guard index < lfo.bindings.count else { return 0 }
                        return lfo.bindings[index].target.trackIndex
                    },
                    set: { newValue in
                        guard index < lfo.bindings.count else { return }
                        lfo.bindings[index].target.trackIndex = newValue
                        // A synth binding's slot follows the new track's engine.
                        engine.resolveSynthSlots()
                    }
                )) {
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, name in
                        Text(name.uppercased()).tag(idx)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 100)

                let rowTarget = index < lfo.bindings.count
                    ? lfo.bindings[index].target : LFOTarget(trackIndex: 0, kind: .filterFreq)
                let trackName = Const.tracks[max(0, min(Const.tracks.count - 1,
                    index < lfo.bindings.count ? lfo.bindings[index].target.trackIndex : 0))]
                Menu {
                    ForEach(ModTargetMenuModel.sections(for: engine.patternView.trackFX(trackName),
                                                    sound: soundMenu(for: trackName)),
                            id: \.title) { section in
                        if section.submenus.isEmpty {
                            Menu(section.title) {
                                ForEach(section.entries, id: \.self) { entry in
                                    Button(entry.title) { setKind(entry.target, param: entry.param, at: index) }
                                        .disabled(!entry.isEnabled)
                                }
                            }
                        } else {
                            Menu(section.title) {
                                ForEach(section.submenus, id: \.title) { sub in
                                    Menu(sub.title) {
                                        ForEach(sub.entries, id: \.self) { entry in
                                            Button(entry.title) { setKind(entry.target, at: index) }
                                        }
                                    }
                                }
                            }
                        }
                    }
                } label: {
                    Text(rowTarget.rowLabel(fx: engine.patternView.trackFX(trackName),
                                            paramTitle: rowTarget.param.map(StreamedEngines.displayTitle(for:))))
                        .font(.mono(.footnote))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .frame(width: 150, alignment: .leading)

                Slider(value: Binding<Double>(
                    get: {
                        guard index < lfo.bindings.count else { return 0 }
                        return lfo.bindings[index].amount
                    },
                    set: { newValue in
                        guard index < lfo.bindings.count else { return }
                        lfo.bindings[index].amount = newValue
                    }
                ), in: -1...1)
                    .frame(width: 140)
                    .background {
                        // Centre mark: zero amount (behind the thumb).
                        Rectangle()
                            .fill(Color.secondary.opacity(0.4))
                            .frame(width: 1, height: 8)
                            .allowsHitTesting(false)
                    }
                    .tooltip("LFO amount: negative goes below the knob (unipolar) or flips the swing (bipolar)")

                Text(String(format: "%+.2f", lfo.bindings[index].amount))
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard Preferences.shared.doubleClickResetEnabled,
                              index < lfo.bindings.count else { return }
                        lfo.bindings[index].amount = LFOBinding.defaultAmount
                    }
                    .tooltip("Double-click to reset to \(String(format: "%+.2f", LFOBinding.defaultAmount))")

                Button {
                    guard index < lfo.bindings.count else { return }
                    lfo.bindings.remove(at: index)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
