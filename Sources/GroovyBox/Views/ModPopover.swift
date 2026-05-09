import SwiftUI

/// Temporary slice-A LFO control panel. 4 rows, one per LFO:
/// enable toggle, shape picker, rate field. Replaced in slice D by
/// the full NavigationSplitView modulation routing window.
///
/// `LFO` is a plain class (not `@Observable`) -- routing audio-thread
/// reads of `enabled` / `rateHz` / `shape` through the Observation
/// macro's tracking-context getters added per-block overhead that
/// glitched audio when the popover was open. Plain stored-property
/// loads are pure memory reads.
///
/// To still re-render after user writes (since SwiftUI has nothing
/// to observe), every binding's `set` bumps a local `@State version`
/// counter. The body re-evaluates on each bump, the bindings'
/// `get` closures read fresh class state, and the controls stay in
/// sync with the underlying values.
struct ModPopover: View {
    let engine: SequencerEngine
    @State private var version: Int = 0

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
                set: { lfo.enabled = $0; version &+= 1 }
            ))
            .labelsHidden()
            .toggleStyle(.switch)

            Picker("Shape", selection: Binding(
                get: { lfo.shape },
                set: { lfo.shape = $0; version &+= 1 }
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
                    set: { lfo.rateHz = min(20, max(0.05, $0)); version &+= 1 }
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
