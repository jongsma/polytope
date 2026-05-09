import SwiftUI

/// Temporary slice-A LFO control panel. 4 rows, one per LFO:
/// enable toggle, shape picker, rate field. Replaced in slice D by
/// the full NavigationSplitView modulation routing window.
///
/// `LFO` is a plain class (not `@Observable`) -- routing audio-thread
/// reads through Observation-macro getters added per-block overhead
/// that glitched audio. Plain stored-property loads are pure memory
/// reads. The popover is non-observing: parent toolbar re-renders
/// (e.g. from meter updates) re-evaluate the popover body, which
/// re-reads class state via the bindings' get closures, keeping
/// controls in sync without needing `@Observable` or `@State`.
struct ModPopover: View {
    let engine: SequencerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LFOs")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            ForEach(0..<4, id: \.self) { i in
                lfoRow(index: i)
            }
        }
        .padding(16)
        .frame(width: 460)
    }

    @ViewBuilder
    private func lfoRow(index i: Int) -> some View {
        let lfo = engine.lfos[i]
        HStack(spacing: 12) {
            Text("LFO \(i + 1)")
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 60, alignment: .leading)

            Toggle("", isOn: Binding(
                get: { lfo.enabled },
                set: { lfo.enabled = $0 }
            ))
            .labelsHidden()
            .toggleStyle(.switch)

            Picker("Shape", selection: Binding(
                get: { lfo.shape },
                set: { lfo.shape = $0 }
            )) {
                ForEach(LFOShape.allCases, id: \.self) { shape in
                    Text(shape.displayName).tag(shape)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .frame(width: 110)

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
}
