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

                ModBindingList(source: .lfo(lfoIndex), bindings: $lfo.bindings, engine: engine)

                Spacer()
            }
            .padding(20)
        }
    }
}
