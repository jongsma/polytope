import SwiftUI

/// Temporary slice-C LFO control panel. Each LFO row exposes its
/// toggle / shape / rate (or sync division) / phase offset plus an
/// inline binding editor. Replaced in slice D by the
/// NavigationSplitView routing window.
struct ModPopover: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("LFOs")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            ForEach(0..<4, id: \.self) { i in
                lfoRow(index: i, lfo: engine.lfos[i])
                if i < 3 {
                    Divider()
                }
            }
        }
        .padding(16)
        .frame(width: 560)
    }

    @ViewBuilder
    private func lfoRow(index: Int, lfo: LFO) -> some View {
        @Bindable var lfo = lfo
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text("LFO \(index + 1)")
                    .font(.mono(.callout, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 60, alignment: .leading)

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
            }

            // Phase offset row, indented under the LFO row controls.
            HStack(spacing: 8) {
                Text("Phase offset")
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                Slider(value: $lfo.phaseOffset, in: 0...1)
                    .frame(width: 140)
                Text(String(format: "%.2f", lfo.phaseOffset))
                    .font(.mono(.footnote))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(width: 36, alignment: .trailing)
            }
            .padding(.leading, 72)

            // Bindings list, indented under the LFO row.
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(lfo.bindings.enumerated()), id: \.element.id) { offset, _ in
                    bindingRow(lfo: lfo, index: offset)
                }
                if lfo.bindings.count < 4 {
                    Button {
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
            .padding(.leading, 72)
        }
    }

    @ViewBuilder
    private func bindingRow(lfo: LFO, index: Int) -> some View {
        @Bindable var lfo = lfo
        // Guard against a stale render after the user removes a binding:
        // captured `index` may briefly outlive its slot before SwiftUI
        // tears down the row.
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
                    .frame(width: 120)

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
