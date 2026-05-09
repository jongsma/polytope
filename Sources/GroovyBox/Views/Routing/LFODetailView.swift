import SwiftUI

/// Detail panel for the selected LFO in the routing window. Same
/// controls as slice-C `ModPopover.lfoRow`: toggle / shape / sync
/// toggle / rate or division / phase offset slider / bindings list /
/// "+ Add binding" button.
///
/// Slice D Task 3 swaps the "+ Add binding" handler from a direct
/// `lfo.bindings.append(...)` to `engine.modAssign.begin(...)`. This
/// task lands the UI; Task 3 wires assign-mode.
struct LFODetailView: View {
    let lfoIndex: Int
    @Bindable var lfo: LFO
    @Bindable var engine: SequencerEngine

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("LFO \(lfoIndex + 1)")
                    .font(.mono(.title3, weight: .bold))
                    .foregroundStyle(.secondary)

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
                    if lfo.bindings.count < 4 {
                        Button {
                            // Slice D Task 2: direct append, matches slice-C behaviour.
                            // Task 3 replaces this with engine.modAssign.begin(...).
                            lfo.bindings.append(LFOBinding(
                                target: LFOTarget(trackIndex: 0, kind: .filterFreq),
                                depth: 0.5
                            ))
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

    @ViewBuilder
    private func bindingRow(index: Int) -> some View {
        if index < lfo.bindings.count {
            HStack(spacing: 8) {
                Picker("Track", selection: Binding(
                    get: { lfo.bindings[index].target.trackIndex },
                    set: { lfo.bindings[index].target.trackIndex = $0 }
                )) {
                    ForEach(Array(Const.tracks.enumerated()), id: \.offset) { idx, name in
                        Text(name.uppercased()).tag(idx)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 100)

                Picker("Param", selection: Binding(
                    get: { lfo.bindings[index].target.kind },
                    set: { lfo.bindings[index].target.kind = $0 }
                )) {
                    ForEach(LFOParamKind.allCases, id: \.self) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .frame(width: 120)

                Slider(value: Binding(
                    get: { lfo.bindings[index].depth },
                    set: { lfo.bindings[index].depth = $0 }
                ), in: 0...1)
                    .frame(width: 140)

                Text(String(format: "%.2f", lfo.bindings[index].depth))
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)

                Button {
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
