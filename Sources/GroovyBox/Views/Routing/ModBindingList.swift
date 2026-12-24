import SwiftUI

/// The bindings section of a modulation source's detail panel (LFO or
/// envelope): the "MODULATES n/4" heading, one row per binding (on/off
/// switch, track, target, amount, remove) and "+ Add binding", which
/// enters assign-mode for `source`, or the "click a knob" hint while it
/// is assigning. Taken out of `LFODetailView` unchanged; `bindings` is
/// the source's observed array, so each edit publishes once. While the
/// source cannot fire, a pink hint ("LFO is off", "No trigger: this
/// envelope never fires") sits over the rows and the rows dim to 0.45
/// (`ModSourceStatus.dimsBindings`).
struct ModBindingList: View {
    let source: ModSource
    @Binding var bindings: [LFOBinding]
    @Bindable var engine: SequencerEngine
    @Environment(\.openWindow) private var openWindow

    /// The amount slider's tooltip for this kind of source.
    static func amountTooltip(for source: ModSource) -> String {
        switch source {
        case .lfo: return "LFO amount: negative goes below the knob (unipolar) or flips the swing (bipolar)"
        case .env: return "Envelope amount: how far each hit moves the knob; negative moves it down"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(LFOBindingRowText.heading(count: bindings.count))
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 4) {
                // A source that cannot fire (LFO off, envelope without a
                // trigger): the hint says why, and the rows dim but stay
                // editable (0.9.1).
                let canFire = ModSourceStatus.canFire(source, in: engine)
                let dims = ModSourceStatus.dimsBindings(canFire: canFire, bindingCount: bindings.count)
                if dims, let hint = ModSourceStatus.hint(for: source, canFire: canFire) {
                    Label(hint, systemImage: "exclamationmark.circle")
                        .font(.mono(.footnote, weight: .semibold))
                        .foregroundStyle(Color.pink)
                        .accessibilityElement(children: .combine)
                }
                ForEach(Array(bindings.enumerated()), id: \.element.id) { offset, _ in
                    bindingRow(index: offset)
                        .opacity(dims ? 0.45 : 1)
                }
                if engine.modAssign.assigning == source {
                    // Assign-mode for this source: the targets live in
                    // the main window (which ContentView raises),
                    // so say where to click instead of a button
                    // that appears to do nothing.
                    HStack(spacing: 8) {
                        Text("Click a knob or a mixer control with a green ring in the main window")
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
                } else if bindings.count < engine.maxBindings(of: source) {
                    Button {
                        engine.modAssign.begin(source)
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
        }
    }

    private func setKind(_ kind: ModTarget, param: String? = nil, at index: Int) {
        Self.setKind(kind, param: param, at: index, bindings: $bindings, engine: engine)
    }

    /// Change binding `index`'s target kind. One publish, with the synth
    /// slot already resolved (`modBatch`, as `ModulationAssignState.bind`).
    static func setKind(_ kind: ModTarget, param: String?, at index: Int,
                        bindings: Binding<[LFOBinding]>, engine: SequencerEngine) {
        guard index < bindings.wrappedValue.count else { return }
        engine.modBatch {
            bindings.wrappedValue[index].target.setKind(kind, param: param)
            engine.resolveSynthSlots()
        }
    }

    /// Move binding `index` to another track; a synth binding's slot
    /// follows the new track's engine. One publish, as `setKind`.
    static func setTrack(_ trackIndex: Int, at index: Int,
                         bindings: Binding<[LFOBinding]>, engine: SequencerEngine) {
        guard index < bindings.wrappedValue.count else { return }
        engine.modBatch {
            bindings.wrappedValue[index].target.trackIndex = trackIndex
            engine.resolveSynthSlots()
        }
    }

    /// The Sound menu for `trackName`'s current engine.
    private func soundMenu(for trackName: String) -> ModTargetMenuModel.SoundMenu {
        guard let i = engine.patternView.pending.trackIndex(for: trackName) else {
            return .init(engineName: "", params: nil)
        }
        let synth = engine.patternView.pending.tracks[i].engine
        let params = StreamedEngines.targetKeys(for: synth)?.map {
            (key: $0, title: StreamedEngines.fullTitle(for: $0))
        }
        return .init(engineName: synth.name, params: params)
    }

    /// True when `trackName` plays two stems (A12: Pan spread is audible,
    /// Pan is not; the reverse on a single-stem track).
    private func isMultiStem(_ trackName: String) -> Bool {
        guard let i = engine.patternView.pending.trackIndex(for: trackName) else { return false }
        let track = engine.patternView.pending.tracks[i]
        return track.stemA != nil && track.stemB != nil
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
        if index < bindings.count {
            let rowEnabled = bindings[index].enabled
            HStack(spacing: 8) {
                Toggle(LFOBindingRowText.switchAccessibilityLabel, isOn: Binding<Bool>(
                    get: {
                        guard index < bindings.count else { return true }
                        return bindings[index].enabled
                    },
                    set: { newValue in
                        guard index < bindings.count else { return }
                        bindings[index].enabled = newValue
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tooltip(LFOBindingRowText.switchTooltip(enabled: rowEnabled))

                Picker("Track", selection: Binding<Int>(
                    get: {
                        guard index < bindings.count else { return 0 }
                        return bindings[index].target.trackIndex
                    },
                    set: { newValue in
                        Self.setTrack(newValue, at: index, bindings: $bindings, engine: engine)
                    }
                )) {
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, name in
                        Text(engine.patternView.displayName(for: name)).tag(idx)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 100)
                .opacity(rowEnabled ? 1 : 0.5)

                let rowTarget = index < bindings.count
                    ? bindings[index].target : LFOTarget(trackIndex: 0, kind: .filterFreq)
                let trackName = Const.tracks[max(0, min(Const.tracks.count - 1,
                    index < bindings.count ? bindings[index].target.trackIndex : 0))]
                let targetLabel = rowTarget.rowLabel(fx: engine.patternView.trackFX(trackName),
                                                     paramTitle: rowTarget.param.map(StreamedEngines.fullTitle(for:)))
                Menu {
                    ForEach(ModTargetMenuModel.sections(for: engine.patternView.trackFX(trackName),
                                                    sound: soundMenu(for: trackName),
                                                    multiStem: isMultiStem(trackName)),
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
                    Text(targetLabel)
                        .font(.mono(.footnote))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .menuStyle(.borderlessButton)
                .frame(width: 150, alignment: .leading)
                .clipped()
                .tooltip(targetLabel)
                .opacity(rowEnabled ? 1 : 0.5)

                Slider(value: Binding<Double>(
                    get: {
                        guard index < bindings.count else { return 0 }
                        return bindings[index].amount
                    },
                    set: { newValue in
                        guard index < bindings.count else { return }
                        bindings[index].amount = newValue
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
                    .tooltip(ModBindingList.amountTooltip(for: source))
                    .opacity(rowEnabled ? 1 : 0.5)

                Text(String(format: "%+.2f", bindings[index].amount))
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        guard Preferences.shared.doubleClickResetEnabled,
                              index < bindings.count else { return }
                        bindings[index].amount = LFOBinding.defaultAmount
                    }
                    .tooltip("Double-click to reset to \(String(format: "%+.2f", LFOBinding.defaultAmount))")
                    .opacity(rowEnabled ? 1 : 0.5)

                Button {
                    guard index < bindings.count else { return }
                    bindings.remove(at: index)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .tooltip(LFOBindingRowText.removeTooltip)
                .accessibilityLabel(LFOBindingRowText.removeAccessibilityLabel)
            }
        }
    }
}
