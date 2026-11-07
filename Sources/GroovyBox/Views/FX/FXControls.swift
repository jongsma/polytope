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

    /// MODEL menu binding: writes through `TrackFXUIState.selectingModel`, so
    /// the SLOPE jump fires from the user's menu choice only.
    func filterModelBinding(_ track: String) -> Binding<Double> {
        Binding(
            get: { self.trackFX(track).filterModel },
            set: { self.setTrackFX(track, self.trackFX(track).selectingModel($0)) }
        )
    }

    /// VOICE menu binding (see `filterModelBinding`).
    func filterVoiceBinding(_ track: String) -> Binding<Double> {
        Binding(
            get: { self.trackFX(track).filterVoice },
            set: { self.setTrackFX(track, self.trackFX(track).selectingVoice($0)) }
        )
    }
}

extension SequencerEngine {
    /// `ModulationLookup` closure for KnobView halos: live per-block
    /// offset from `modMonitor` plus a bound flag (any LFO or envelope binding on
    /// the target, regardless of amount -- drives the static affordance)
    /// and the reach below / above (see `ModulationLookup.reach`) that
    /// drives the range band.
    func modulationLookup(trackIndex: Int, kind: ModTarget) -> () -> ModulationLookup? {
        return {
            let target = LFOTarget(trackIndex: trackIndex, kind: kind)
            let r = ModulationLookup.reach(lfos: self.lfos, envelopes: self.envelopes) { $0.target == target }
            return ModulationLookup(
                offset: self.modMonitor.read(trackIndex: trackIndex, kind: kind),
                bound: r.bound,
                reachDown: r.down,
                reachUp: r.up,
                sourceCanFire: r.live
            )
        }
    }

    /// `ModulationLookup` closure for a synth-parameter knob: matches
    /// `.synth` bindings on `trackIndex` by key, and reads the live offset
    /// from the monitor slot the key resolves to on the track's current
    /// engine (0 when the engine lacks the key).
    func modulationLookup(trackIndex: Int, synthParam key: String) -> () -> ModulationLookup? {
        return {
            var slot = -1
            let r = ModulationLookup.reach(lfos: self.lfos, envelopes: self.envelopes) { binding in
                let hit = binding.target.kind == .synth && binding.target.trackIndex == trackIndex
                    && binding.target.param == key
                if hit { slot = binding.target.synthSlot }
                return hit
            }
            return ModulationLookup(
                offset: self.modMonitor.read(trackIndex: trackIndex, synthSlot: slot),
                bound: r.bound,
                reachDown: r.down,
                reachUp: r.up,
                sourceCanFire: r.live
            )
        }
    }
}

/// KnobView for a modulatable track-FX control: range and curve come from
/// `ModTarget.knob(...)` (so the knob, its halo and the audio path share
/// one table), and it carries the live halo plus the assign-mode ring.
struct ModKnobView: View {
    let label: String
    var displayLabel: String? = nil
    let target: ModTarget
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    let engine: SequencerEngine
    let keyPath: WritableKeyPath<TrackFXUIState, Double> & Sendable
    let color: Color
    var unit: String? = nil
    var valueScale: Double = 1
    var help: String? = nil
    var assigning: Bool = true
    /// Dims the knob only; the assign ring stays full strength.
    var knobOpacity: Double = 1
    /// False hides the LFO halo (the master view has no LFO targets).
    var showsModulation: Bool = true
    /// Colour of the value readout (nil: the default `.primary`).
    var valueColor: Color? = nil

    var body: some View {
        let fx = patternView.trackFX(track)
        let knob = target.knob(delayType: Int(fx.delayType), reverbType: Int(fx.reverbType))
            ?? ModKnob(0...1)
        KnobView(label: label, displayLabel: displayLabel,
                 value: patternView.fxBinding(track, keyPath),
                 range: knob.range, color: color, curve: knob.curve,
                 unit: unit, valueScale: valueScale, help: help,
                 modulationLookup: showsModulation ? engine.modulationLookup(trackIndex: trackIndex, kind: target) : nil,
                 valueColor: valueColor)
            .opacity(knobOpacity)
            .assignableTarget(LFOTarget(trackIndex: trackIndex, kind: target),
                              engine: engine, enabled: assigning)
    }
}
