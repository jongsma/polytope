import SwiftUI

/// Temporary slice-A LFO control panel. 4 rows, one per LFO:
/// enable toggle, shape picker, rate field. Replaced in slice D by
/// the full NavigationSplitView modulation routing window.
///
/// Uses explicit `Binding(get:set:)` rather than `@Bindable` because
/// `engine.lfos` is `@ObservationIgnored` -- the audio thread mutates
/// `phase` ~800x/sec and observation churn would hammer the main
/// thread and glitch audio. See `SequencerEngine.lfos` doc comment.
struct ModPopover: View {
    let engine: SequencerEngine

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

                    Toggle("", isOn: Binding(
                        get: { engine.lfos[i].enabled },
                        set: { engine.lfos[i].enabled = $0 }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)

                    Picker("Shape", selection: Binding(
                        get: { engine.lfos[i].shape },
                        set: { engine.lfos[i].shape = $0 }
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
                            get: { engine.lfos[i].rateHz },
                            set: { engine.lfos[i].rateHz = min(20, max(0.05, $0)) }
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
        .padding(16)
        .frame(width: 460)
    }
}
