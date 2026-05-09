import SwiftUI

/// Temporary slice-A LFO control panel. 4 rows, one per LFO:
/// enable toggle, shape picker, rate field. Replaced in slice D by
/// the full NavigationSplitView modulation routing window.
struct ModPopover: View {
    @Bindable var engine: SequencerEngine

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("LFOs")
                .font(.mono(.headline, weight: .bold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)

            ForEach(0..<4, id: \.self) { i in
                HStack(spacing: 12) {
                    Text("LFO \(i + 1)")
                        .font(.mono(.callout, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .leading)

                    Toggle("", isOn: $engine.lfos[i].enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)

                    Picker("Shape", selection: $engine.lfos[i].shape) {
                        ForEach(LFOShape.allCases, id: \.self) { shape in
                            Text(shape.displayName).tag(shape)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(width: 110)

                    HStack(spacing: 4) {
                        TextField("", value: $engine.lfos[i].rateHz, format: .number.precision(.fractionLength(2)))
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 64)
                            .multilineTextAlignment(.trailing)
                            .monospacedDigit()
                            .onChange(of: engine.lfos[i].rateHz) {
                                engine.lfos[i].rateHz = min(20, max(0.05, engine.lfos[i].rateHz))
                            }
                        Text("Hz")
                            .font(.mono(.callout))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: 460)
    }
}
