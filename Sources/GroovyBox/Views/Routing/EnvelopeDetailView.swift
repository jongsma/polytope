import SwiftUI

/// The envelope panel's controls, in display order: ATTACK CURVE leads
/// (batch feedback 2, ruling 21).
enum EnvelopeControl: CaseIterable, Hashable {
    case attackCurve, attack, decay, sustain, release, gate

    var label: String {
        switch self {
        case .attackCurve: return "ATTACK CURVE"
        case .attack: return "ATTACK"
        case .decay: return "DECAY"
        case .sustain: return "SUSTAIN"
        case .release: return "RELEASE"
        case .gate: return "GATE"
        }
    }
}

/// Knob laws and readouts of the envelope panel (plan ruling 21).
enum EnvelopeKnobs {
    /// The controls in display order.
    static let controls: [EnvelopeControl] = EnvelopeControl.allCases

    /// ATTACK 0...2000 ms, curve 3: fine control at the short end.
    static let attackRange = TriggerEnvelope.attackRange
    static let attackCurve = 3.0
    /// DECAY and RELEASE 1...4000 ms, exponential.
    static let decayRange = TriggerEnvelope.decayRange
    static let releaseRange = TriggerEnvelope.releaseRange
    static let timeCurve = ParamCurve.exponential
    /// SUSTAIN 0...1, shown as %, linear.
    static let sustainRange = TriggerEnvelope.sustainRange
    /// GATE 1...16 steps, one detent per step.
    static let gateRange = 1.0...16
    static let gateDetents = 16
    /// ATTACK CURVE -1 (slow) ... 1 (fast), linear, resets to 0.
    static let curveRange = TriggerEnvelope.curveRange

    /// "0 ms", "0.4 ms", "12 ms", "1.2 s" (1000 ms and up).
    static func msLabel(_ ms: Double) -> String {
        if ms >= 1000 { return String(format: "%.1f s", ms / 1000) }
        if ms < 10, ms.rounded() != ms { return String(format: "%.1f ms", ms) }
        return String(format: "%.0f ms", ms)
    }

    /// "40%".
    static func sustainLabel(_ s: Double) -> String { String(format: "%.0f%%", s * 100) }

    /// "1 step", "3 steps".
    static func gateLabel(_ steps: Int) -> String { steps == 1 ? "1 step" : "\(steps) steps" }

    /// "SLOW" at -1, "LIN" at 0, "FAST" at 1, else the signed value.
    static func curveLabel(_ c: Double) -> String {
        switch c {
        case -1: return "SLOW"
        case 0: return "LIN"
        case 1: return "FAST"
        default: return String(format: "%+.2f", c)
        }
    }
}

/// Detail panel for the selected envelope in the routing window: the
/// FIRES ON menu (None, the tracks, "Custom hits..."; was TRIGGER), the
/// custom-hits summary, the drawn shape (`EnvelopeShapeView`), one row of six
/// knobs in `EnvelopeKnobs.controls` order (ATTACK CURVE, ATTACK, DECAY,
/// SUSTAIN, RELEASE, GATE; accent colour, as envelopes have no colour of
/// their own) and the MODULATES list (the bindings), which
/// works exactly as an LFO's (`ModBindingList`).
struct EnvelopeDetailView: View {
    let envIndex: Int
    @Bindable var envelope: TriggerEnvelope
    @Bindable var engine: SequencerEngine

    @Environment(\.openWindow) private var openWindow

    /// The FIRES ON menu's "Custom hits..." action (ruling 16): set the
    /// source and open the hit-picking overlay. Returns true when the main
    /// window (where the overlay lives) is closed and must be opened; an
    /// open one brings itself forward (`ContentView`).
    @MainActor
    static func chooseSelectedHits(env: Int, engine: SequencerEngine) -> Bool {
        engine.setTriggerSource(envelope: env, .selectedHits)
        engine.modAssign.beginHitPicking(env)
        return !WeakWindowRef.main.isOpen
    }

    private func displayName(_ t: Int) -> String {
        engine.patternView.displayName(for: Const.tracks[t])
    }

    /// The FIRES ON row (0.9.1 addendum, goal 9): what starts the
    /// envelope. On custom hits, a summary of the picked hits per track
    /// and a note sit under it; clicking them reopens the picker.
    private var triggerPicker: some View {
        let hits = envelope.playableHitsPerTrack(in: engine.patternView.pending,
                                                 pattern: engine.patternView.pending.selectedPattern)
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(EnvelopeTriggerText.rowTitle)
                    .font(.mono(.footnote, weight: .semibold))
                    .foregroundStyle(.secondary)
                Menu {
                    Button("None") { engine.setTriggerSource(envelope: envIndex, .none) }
                    ForEach(Array(Const.tracks.indices), id: \.self) { i in
                        Button(displayName(i)) { engine.setTriggerSource(envelope: envIndex, .track(i)) }
                    }
                    Divider()
                    Button(EnvelopeTriggerText.customHitsItem) { pickHits() }
                } label: {
                    Text(EnvelopeTriggerText.menuLabel(source: envelope.source, displayName: displayName))
                        .font(.mono(.footnote))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .frame(minWidth: 140, alignment: .leading)
                .tooltip(EnvelopeTriggerText.menuTooltip)
                .accessibilityLabel("Fires on")
                Spacer()
            }
            if let summary = EnvelopeTriggerText.customHitsSummary(source: envelope.source, hits: hits,
                                                                   hasStoredHits: !envelope.selectedHits.isEmpty,
                                                                   displayName: displayName) {
                Button { pickHits() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summary)
                            .font(.mono(.footnote, weight: .semibold))
                            .foregroundStyle(.primary)
                        Text(EnvelopeTriggerText.customHitsNote)
                            .font(.mono(.caption))
                            .foregroundStyle(.secondary)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tooltip(EnvelopeTriggerText.summaryHint)
                .accessibilityElement(children: .combine)
                .accessibilityHint(EnvelopeTriggerText.summaryHint)
            }
        }
    }

    /// Switch to custom hits (if not already) and open the hit picker.
    private func pickHits() {
        if Self.chooseSelectedHits(env: envIndex, engine: engine) {
            openWindow(id: "main")
        }
    }

    private var knobs: some View {
        HStack(alignment: .center, spacing: 14) {
            ForEach(EnvelopeKnobs.controls, id: \.self) { control in
                knob(control)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func knob(_ control: EnvelopeControl) -> some View {
        switch control {
        case .attackCurve:
            KnobView(label: control.label, displayLabel: EnvelopeKnobs.curveLabel(envelope.curve),
                     value: $envelope.curve, range: EnvelopeKnobs.curveRange, color: .accentColor,
                     help: "Attack shape: slow (starts gently), linear, or fast (punchy)", resetValue: 0,
                     labelMinimumScale: 0.6)
        case .attack:
            KnobView(label: control.label, displayLabel: EnvelopeKnobs.msLabel(envelope.attackMs),
                     value: $envelope.attackMs, range: EnvelopeKnobs.attackRange, color: .accentColor,
                     curve: EnvelopeKnobs.attackCurve,
                     help: "Time from the hit to the peak", resetValue: 0)
        case .decay:
            KnobView(label: control.label, displayLabel: EnvelopeKnobs.msLabel(envelope.decayMs),
                     value: $envelope.decayMs, range: EnvelopeKnobs.decayRange, color: .accentColor,
                     curve: EnvelopeKnobs.timeCurve,
                     help: "Time from the peak down to the sustain level", resetValue: 200)
        case .sustain:
            KnobView(label: control.label, displayLabel: EnvelopeKnobs.sustainLabel(envelope.sustain),
                     value: $envelope.sustain, range: EnvelopeKnobs.sustainRange, color: .accentColor,
                     help: "Level held until GATE ends, as a share of the peak", resetValue: 0)
        case .release:
            KnobView(label: control.label, displayLabel: EnvelopeKnobs.msLabel(envelope.releaseMs),
                     value: $envelope.releaseMs, range: EnvelopeKnobs.releaseRange, color: .accentColor,
                     curve: EnvelopeKnobs.timeCurve,
                     help: "Time from the end of GATE down to 0", resetValue: 100)
        case .gate:
            KnobView(label: control.label, displayLabel: EnvelopeKnobs.gateLabel(envelope.gateSteps),
                     value: Binding(get: { Double(envelope.gateSteps) },
                                    set: { envelope.gateSteps = Int($0.rounded()) }),
                     range: EnvelopeKnobs.gateRange, color: .accentColor,
                     detents: EnvelopeKnobs.gateDetents,
                     help: "Steps from the hit to the release", resetValue: 1)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                triggerPicker
                EnvelopeShapeView(envelope: envelope, bpm: engine.patternView.bpm)
                knobs
                Divider()
                ModBindingList(source: .env(envIndex), bindings: $envelope.bindings, engine: engine)
                Spacer()
            }
            .padding(20)
        }
    }
}
