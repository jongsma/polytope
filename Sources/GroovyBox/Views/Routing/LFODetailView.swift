import SwiftUI

/// Detail panel for the selected LFO in the routing window. Hosts the
/// enable toggle, the live one-bar display (`LFOWaveDisplay`), the shape
/// buttons (`LFOShapePicker`), the polarity picker, the RATE knob with its
/// SYNC chip (a log Hz knob when free, an eight-detent note-value knob
/// when synced) and the PHASE knob, then the bindings list (each row:
/// on/off switch, track, target, amount, remove) and "+ Add binding"
/// button, which enters assign-mode via `engine.modAssign.begin(...)`. Controls bind directly to the observed
/// `LFO`, so edits redraw the display immediately.
struct LFODetailView: View {
    let lfoIndex: Int
    @Bindable var lfo: LFO
    @Bindable var engine: SequencerEngine
    @Environment(\.openWindow) private var openWindow

    /// Free: log Hz knob (0.05...20, middle 1 Hz). Sync: eight detents,
    /// 4 bars to 1/32. Each mode keeps its own value.
    @ViewBuilder
    private var rateKnob: some View {
        if lfo.rateMode == .sync {
            KnobView(
                label: "RATE",
                displayLabel: lfo.division.displayName,
                value: Binding(
                    get: { Double(LFORateMapping.index(of: lfo.division)) },
                    set: { lfo.division = LFORateMapping.division(atIndex: $0) }
                ),
                range: 0...Double(LFODivision.allCases.count - 1),
                color: .accentColor,
                detents: LFODivision.allCases.count,
                help: "LFO rate as a note value (synced to the tempo)",
                accessibilityUsesDisplayLabel: true,
                accessibilityLabelOverride: "Rate, synced"
            )
        } else {
            KnobView(
                label: "RATE",
                displayLabel: LFORateMapping.hzLabel(lfo.rateHz),
                value: Binding(
                    get: { LFORateMapping.norm(forHz: lfo.rateHz) },
                    set: { lfo.rateHz = LFORateMapping.hz(forNorm: $0) }
                ),
                range: 0...1,
                color: .accentColor,
                help: "LFO rate in Hz (free running)",
                accessibilityUsesDisplayLabel: true,
                accessibilityLabelOverride: "Rate, Hz"
            )
        }
    }

    private var syncChip: some View {
        let on = lfo.rateMode == .sync
        return Button {
            lfo.rateMode = on ? .free : .sync
        } label: {
            Text("SYNC")
                .font(.mono(.caption2, weight: .bold))
                .foregroundStyle(on ? Color.white : Color.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(on ? Color.accentColor : Color.clear)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(on ? Color.accentColor : Color.secondary.opacity(0.4), lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
        .tooltip("Sync the rate to the tempo")
        .accessibilityLabel("Sync to tempo")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 12) {
                    Toggle("", isOn: $lfo.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                    Spacer()
                }

                LFOWaveDisplay(lfoIndex: lfoIndex, lfo: lfo, engine: engine)

                HStack(alignment: .center, spacing: 14) {
                    LFOShapePicker(shape: $lfo.shape)

                    Picker("Polarity", selection: $lfo.polarity) {
                        ForEach(LFOPolarity.allCases, id: \.self) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                    .tooltip("Bipolar swings both ways around the knob; unipolar moves from the knob by each amount")

                    HStack(spacing: 6) {
                        rateKnob
                        syncChip
                    }

                    KnobView(
                        label: "PHASE",
                        displayLabel: String(format: "%.2f", lfo.phaseOffset),
                        value: $lfo.phaseOffset,
                        range: 0...1,
                        color: .accentColor,
                        help: "Where in its cycle the LFO starts"
                    )

                    Spacer(minLength: 0)
                }

                Divider()

                Text(LFOBindingRowText.heading(count: lfo.bindings.count))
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
                    } else if lfo.bindings.count < LFOBindingRowText.cap {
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
            (key: $0, title: StreamedEngines.fullTitle(for: $0))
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
            let rowEnabled = lfo.bindings[index].enabled
            HStack(spacing: 8) {
                Toggle(LFOBindingRowText.switchAccessibilityLabel, isOn: Binding<Bool>(
                    get: {
                        guard index < lfo.bindings.count else { return true }
                        return lfo.bindings[index].enabled
                    },
                    set: { newValue in
                        guard index < lfo.bindings.count else { return }
                        lfo.bindings[index].enabled = newValue
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tooltip(LFOBindingRowText.switchTooltip(enabled: rowEnabled))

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
                        Text(engine.patternView.displayName(for: name)).tag(idx)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 100)
                .opacity(rowEnabled ? 1 : 0.5)

                let rowTarget = index < lfo.bindings.count
                    ? lfo.bindings[index].target : LFOTarget(trackIndex: 0, kind: .filterFreq)
                let trackName = Const.tracks[max(0, min(Const.tracks.count - 1,
                    index < lfo.bindings.count ? lfo.bindings[index].target.trackIndex : 0))]
                let targetLabel = rowTarget.rowLabel(fx: engine.patternView.trackFX(trackName),
                                                     paramTitle: rowTarget.param.map(StreamedEngines.fullTitle(for:)))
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
                    .opacity(rowEnabled ? 1 : 0.5)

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
                    .opacity(rowEnabled ? 1 : 0.5)

                Button {
                    guard index < lfo.bindings.count else { return }
                    lfo.bindings.remove(at: index)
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
