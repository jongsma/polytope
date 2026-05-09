import SwiftUI

/// Temporary slice-A LFO control panel. 4 rows, one per LFO:
/// enable toggle, shape picker, rate field. Replaced in slice D by
/// the full NavigationSplitView modulation routing window.
///
/// `@Bindable` flows through the `@Observable` `LFO` class -- the
/// user-facing fields (`enabled` / `rateHz` / `shape`) are observed
/// per-instance; `phase` and `sampleHoldValue` are
/// `@ObservationIgnored` so the audio thread can mutate them without
/// firing SwiftUI invalidation.
struct ModPopover: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LFOs")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            ForEach(0..<4, id: \.self) { i in
                lfoRow(index: i, lfo: engine.lfos[i])
            }
        }
        .padding(16)
        .frame(width: 460)
    }

    @ViewBuilder
    private func lfoRow(index: Int, lfo: LFO) -> some View {
        @Bindable var lfo = lfo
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
