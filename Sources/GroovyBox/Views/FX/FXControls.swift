import SwiftUI

/// Pill-style toggle used as the header of every FX section
/// (FILTER / CRUSH / DELAY / TAPE / ...). Shows `label` on `color`
/// when active, muted on `theme.crust` when inactive. Text is
/// hard-coded .black on the active fill -- see UI_GUIDELINES.md.
struct FXPillButton: View {
    let label: String
    let isOn: Bool
    let color: Color
    let action: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.mono(.callout, weight: .bold))
                .foregroundStyle(isOn ? .black : Color.secondary.opacity(0.6))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(isOn ? color : theme.crust))
        }
        .buttonStyle(.plain)
    }
}

/// Menu picker with the FX panel's uppercase caption underneath.
/// `options` pairs display text with the Double tag stored in state.
/// Pure state editor: pushes happen via the owner's onChange.
struct LabeledMenu: View {
    let label: String
    @Binding var selection: Double
    let options: [(name: String, tag: Double)]

    var body: some View {
        VStack(spacing: 6) {
            Picker(label, selection: $selection) {
                ForEach(options, id: \.tag) { option in
                    Text(option.name).tag(option.tag)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()

            Text(label)
                .font(.mono(.callout, weight: .semibold))
                .foregroundStyle(Color.secondary.opacity(0.6))
                .lineLimit(1)
        }
    }
}

extension PatternView {
    /// Two-way binding into one field of a track's `TrackFXUIState`.
    /// Reads and writes re-resolve the track on every access, so a
    /// section view keeps working when the selected track changes.
    func fxBinding<T>(_ track: String, _ keyPath: WritableKeyPath<TrackFXUIState, T> & Sendable) -> Binding<T> {
        Binding(
            get: { self.trackFX(track)[keyPath: keyPath] },
            set: { newValue in
                var state = self.trackFX(track)
                state[keyPath: keyPath] = newValue
                self.setTrackFX(track, state)
            }
        )
    }
}

extension SequencerEngine {
    /// `ModulationLookup` closure for KnobView halos: live per-block
    /// offset from `modMonitor` plus a bound flag (any LFO binding on
    /// the target, regardless of depth -- drives the static affordance)
    /// and the swing range (sum of `abs(depth)` over enabled LFOs --
    /// drives the range band).
    func modulationLookup(trackIndex: Int, kind: LFOParamKind) -> () -> ModulationLookup? {
        return {
            let target = LFOTarget(trackIndex: trackIndex, kind: kind)
            var bound = false
            var range = 0.0
            for lfo in self.lfos {
                for binding in lfo.bindings where binding.target == target {
                    bound = true
                    if lfo.enabled { range += abs(binding.depth) }
                }
            }
            return ModulationLookup(
                offset: self.modMonitor.read(trackIndex: trackIndex, kind: kind),
                bound: bound,
                range: range
            )
        }
    }
}
