import SwiftUI

/// Delay section: enable pill + type chip + per-type knob bank.
/// Pure state editor -- FXPanel's onChange pushes delayParams.
struct DelaySection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    /// Click-to-bind enabled: false in the MASTER view (these knobs
    /// would edit the master bus, not a track).
    var assigning: Bool = true
    @Environment(\.theme) private var theme

    /// Last-active delay type per track, so toggling the pill off and
    /// back on restores the previous type. Owned by FXPanel so it
    /// survives TRACK/MASTER toggles, which recreate this view.
    @Binding var lastDelayType: [String: Double]

    var body: some View {
        let active = Int(patternView.trackFX(track).delayType) > 0
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                FXPillButton(label: "DELAY", isOn: active, color: color) {
                    toggleDelayBypass()
                }
                .tooltip(active ? "Bypass delay" : "Enable delay")

                if active {
                    delayTypeChip
                }
            }

            if !active && engine.modAssign.isAssigning && assigning {
                Text("Turn on to map")
                    .font(.mono(.caption))
                    .foregroundStyle(Color.green)
            }

            if active {
                HStack(spacing: 12) {
                    delayKnobs
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var delayTypeChip: some View {
        let dt = Int(patternView.trackFX(track).delayType)
        let helpText = ["No delay", "Euclidean delay", "BBD / PT2399 bucket-brigade", "Per-band delay", "Pitch-shift delay", "Waveguide network delay"][dt]
        Picker("Delay type", selection: Binding<Double>(
            get: { patternView.trackFX(track).delayType },
            set: { newValue in setDelayType(newValue) }
        )) {
            Text("EUCLID").tag(Double(1))
            Text("BBD").tag(Double(2))
            Text("BAND").tag(Double(3))
            Text("PITCH").tag(Double(4))
            Text("WGUIDE").tag(Double(5))
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .tooltip(helpText)
    }

    private func toggleDelayBypass() {
        let current = patternView.trackFX(track).delayType
        var st = patternView.trackFX(track)
        if Int(current) > 0 {
            lastDelayType[track] = current
            st.delayType = 0
        } else {
            // Restore the user's last active type, or default to Euclidean.
            st.delayType = lastDelayType[track] ?? 1
        }
        patternView.setTrackFX(track, st)
    }

    private func setDelayType(_ type: Double) {
        var st = patternView.trackFX(track)
        st.delayType = type
        if type > 0 { lastDelayType[track] = type }
        patternView.setTrackFX(track, st)
    }

    @ViewBuilder
    private var delayKnobs: some View {
        let dt = Int(patternView.trackFX(track).delayType)
        switch dt {
        case 1: // Euclidean
            KnobView(label: "STEPS", value: patternView.fxBinding(track, \.dlSteps), range: 4...32, color: color,
                     help: "Grid length -- number of delay slots (4–32)")
                .notMappable()
            KnobView(label: "TAPS", value: patternView.fxBinding(track, \.dlTaps), range: 1...16, color: color,
                     help: "Active taps distributed via Euclidean pattern (1–16)")
                .notMappable()
            euclidTimeControl
            ModKnobView(label: "FDBK", target: .dlFeedback, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFeedback, color: color, help: "Global feedback coefficient (0–0.9)", assigning: assigning)
            ModKnobView(label: "DECAY", target: .dlDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlDecay, color: color, help: "Per-tap amplitude rolloff (decay ^ tap index)", assigning: assigning)
            ModKnobView(label: "FILTER", target: .dlFilter, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFilter, color: color, unit: "Hz", help: "Lowpass on feedback path (Hz)", assigning: assigning)
            ModKnobView(label: "MIX", target: .dlMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 2: // BBD
            bbdTimeControl
            ModKnobView(label: "FDBK", target: .dlFeedback, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFeedback, color: color, help: "Feedback coefficient (0–0.9)", assigning: assigning)
            ModKnobView(label: "DRIVE", target: .dlDrive, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlDrive, color: color, help: "Input saturation drive -- tanh softclip (0.5–3)", assigning: assigning)
            ModKnobView(label: "TONE", target: .dlTone, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlTone, color: color, help: "Output tone: 0 = dark (strong anti-alias), 1 = open", assigning: assigning)
            ModKnobView(label: "LFO RT", target: .dlLfoRate, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlLfoRate, color: color, help: "Clock modulation LFO rate (Hz; 0 = static delay)", assigning: assigning)
            ModKnobView(label: "LFO DP", target: .dlLfoDepth, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlLfoDepth, color: color, help: "Clock modulation depth (0.1 = ±10% delay swing)", assigning: assigning)
            chipMenu
            ModKnobView(label: "MIX", target: .dlMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 3: // Per-Band
            bandsMenu
            ModKnobView(label: "BASE", target: .dlBase, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlBase, color: color, help: "Shortest band delay time (ms)", assigning: assigning)
            ModKnobView(label: "SPREAD", target: .dlSpread, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlSpread, color: color, help: "Additional delay range across bands (ms)", assigning: assigning)
            ModKnobView(label: "FDBK", target: .dlFeedback, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFeedback, color: color, help: "Base feedback coefficient (0–0.85)", assigning: assigning)
            ModKnobView(label: "TILT", target: .dlTilt, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlTilt, color: color, help: "Per-band feedback multiplier -- high-band rolloff (0.5–1.5)", assigning: assigning)
            ModKnobView(label: "FILTER", target: .dlFilter, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFilter, color: color, unit: "Hz", help: "Lowpass on all feedback paths (Hz)", assigning: assigning)
            ModKnobView(label: "MIX", target: .dlMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 4: // Pitch-Shift
            pitchTimeControl
            shiftMenu
            ModKnobView(label: "FDBK", target: .dlFeedback, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFeedback, color: color, help: "Feedback (0–1.2). Above 1 the shifted echoes keep stacking into an endless wash until you turn it down", assigning: assigning,
                        valueColor: DelayKnobs.feedbackRunsAway(patternView.trackFX(track).dlFeedback) ? Color.pink : nil)
            ModKnobView(label: "GRAIN", target: .dlGrain, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlGrain, color: color, help: "Granular read head window size (ms)", assigning: assigning)
            ModKnobView(label: "FILTER", target: .dlFilter, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFilter, color: color, unit: "Hz", help: "Lowpass cutoff on feedback path (Hz)", assigning: assigning)
            ModKnobView(label: "MIX", target: .dlMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 5: // Waveguide
            ModKnobView(label: "FREQ", target: .dlFreq, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlFreq, color: color, unit: "Hz", help: "Fundamental resonant pitch (Hz)", assigning: assigning)
            presetMenu
            ModKnobView(label: "DECAY", displayLabel: waveguideDecayLabel(patternView.trackFX(track).dlLoss), target: .dlLoss, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlLoss, color: color, help: "Resonator decay time (T60). 0.8–0.9999 maps exponentially to 0.1–10 s.", assigning: assigning)
            ModKnobView(label: "IMPED", target: .dlImpedance, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlImpedance, color: color, help: "Junction impedance ratio WG1/WG2 -- scattering mix", assigning: assigning)
            ModKnobView(label: "DRIVE", target: .dlDrive, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlDrive, color: color, help: "Output saturation drive (0.5–3)", assigning: assigning)
            ModKnobView(label: "MIX", target: .dlMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        default:
            EmptyView()
        }
    }

    /// Format the Waveguide DECAY knob as a T60 in seconds. Mirrors the
    /// exponential mapping of the C++ Waveguide delay (`DelayWaveguide.cpp`):
    ///   position = (loss - 0.8) / 0.1999 ; decay = 0.1 * 100^position.
    /// Surfaces the honest decay time instead of the raw 0.8–0.9999 coefficient.
    private func waveguideDecayLabel(_ loss: Double) -> String {
        let position = (loss - 0.8) / 0.1999
        let seconds = 0.1 * pow(100.0, position)
        if seconds < 1 {
            return String(format: "%.0f ms", seconds * 1000)
        }
        return String(format: "%.2f s", seconds)
    }

    private func syncToggle(isOn: Binding<Bool>) -> some View {
        Button {
            isOn.wrappedValue.toggle()
        } label: {
            Text("SYNC")
                .font(.mono(.caption, weight: .bold))
                .foregroundStyle(isOn.wrappedValue ? .black : Color.secondary.opacity(0.6))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(isOn.wrappedValue ? color : theme.crust))
        }
        .buttonStyle(.plain)
        .notMappable()
    }

    private var euclidTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncEuclid {
                ModKnobView(label: "TIME", displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivEuclid), bpm: patternView.bpm), target: .dlDivEuclid, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlDivEuclid, color: color, help: "Delay grid step duration (BPM-synced division)", assigning: assigning)
            } else {
                ModKnobView(label: "TIME", target: .dlTime, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlTime, color: color, unit: "ms", help: "Delay grid step duration (ms)", assigning: assigning)
            }
            syncToggle(isOn: patternView.fxBinding(track, \.dlSyncEuclid))
        }
    }

    private var bbdTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncBBD {
                ModKnobView(label: "TIME", displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivBBD), bpm: patternView.bpm), target: .dlDivBBD, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlDivBBD, color: color, help: "BBD delay time (BPM-synced division)", assigning: assigning)
            } else {
                ModKnobView(label: "TIME", target: .dlTime, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlTime, color: color, unit: "ms", help: "BBD delay time (ms); sets clock frequency internally", assigning: assigning)
            }
            syncToggle(isOn: patternView.fxBinding(track, \.dlSyncBBD))
        }
    }

    private var pitchTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncPitch {
                ModKnobView(label: "TIME", displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivPitch), bpm: patternView.bpm), target: .dlDivPitch, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlDivPitch, color: color, help: "Base delay time (BPM-synced division)", assigning: assigning)
            } else {
                ModKnobView(label: "TIME", target: .dlTime, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.dlTime, color: color, unit: "ms", help: "Base delay time (ms)", assigning: assigning)
            }
            syncToggle(isOn: patternView.fxBinding(track, \.dlSyncPitch))
        }
    }

    private var chipMenu: some View {
        LabeledMenu(label: "CHIP", selection: patternView.fxBinding(track, \.dlChip), options: [
            ("MN3005", Double(0)), ("MN3205", Double(1)), ("SAD1024", Double(2)), ("PT2399", Double(3)),
        ])
        .notMappable()
    }

    private var bandsMenu: some View {
        LabeledMenu(label: "BANDS", selection: patternView.fxBinding(track, \.dlBands),
                    options: (2...4).map { ("\($0)", Double($0)) })
            .notMappable()
    }

    private var shiftMenu: some View {
        LabeledMenu(label: "SHIFT", selection: patternView.fxBinding(track, \.dlShift),
                    options: (-24...24).map { ("\($0 > 0 ? "+" : "")\($0) st", Double($0)) })
            .notMappable()
    }

    private var presetMenu: some View {
        LabeledMenu(label: "PRESET", selection: patternView.fxBinding(track, \.dlPreset), options: [
            ("Unison", Double(0)), ("Fifth", Double(1)), ("Metal", Double(2)), ("Custom", Double(3)),
        ])
        .notMappable()
    }
}

/// Pure helpers for the delay knobs.
enum DelayKnobs {
    /// True when the PITCH FDBK is past 1, where the loop runs away into an
    /// endless wash; the FDBK readout is tinted `Color.pink` then.
    static func feedbackRunsAway(_ v: Double) -> Bool { v > 1 }
}
