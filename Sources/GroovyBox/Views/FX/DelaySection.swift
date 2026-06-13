import SwiftUI

/// Delay section: enable pill + type chip + per-type knob bank.
/// Pure state editor -- FXPanel's onChange pushes delayParams.
struct DelaySection: View {
    let track: String
    @Bindable var patternView: PatternView
    let color: Color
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
            KnobView(label: "TAPS", value: patternView.fxBinding(track, \.dlTaps), range: 1...16, color: color,
                     help: "Active taps distributed via Euclidean pattern (1–16)")
            euclidTimeControl
            KnobView(label: "FDBK", value: patternView.fxBinding(track, \.dlFeedback), range: 0...0.9, color: color,
                     help: "Global feedback coefficient (0–0.9)")
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.dlDecay), range: 0.3...1, color: color,
                     help: "Per-tap amplitude rolloff (decay ^ tap index)")
            KnobView(label: "FILTER", value: patternView.fxBinding(track, \.dlFilter), range: 500...18000, color: color, curve: 2.0, unit: "Hz",
                     help: "Lowpass on feedback path (Hz)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 2: // BBD
            bbdTimeControl
            KnobView(label: "FDBK", value: patternView.fxBinding(track, \.dlFeedback), range: 0...0.9, color: color,
                     help: "Feedback coefficient (0–0.9)")
            KnobView(label: "DRIVE", value: patternView.fxBinding(track, \.dlDrive), range: 0.5...3, color: color,
                     help: "Input saturation drive -- tanh softclip (0.5–3)")
            KnobView(label: "TONE", value: patternView.fxBinding(track, \.dlTone), range: 0...1, color: color,
                     help: "Output tone: 0 = dark (strong anti-alias), 1 = open")
            KnobView(label: "LFO RT", value: patternView.fxBinding(track, \.dlLfoRate), range: 0...10, color: color,
                     help: "Clock modulation LFO rate (Hz; 0 = static delay)")
            KnobView(label: "LFO DP", value: patternView.fxBinding(track, \.dlLfoDepth), range: 0...0.5, color: color,
                     help: "Clock modulation depth (0.1 = ±10% delay swing)")
            chipMenu
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 3: // Per-Band
            bandsMenu
            KnobView(label: "BASE", value: patternView.fxBinding(track, \.dlBase), range: 10...1000, color: color, curve: 2.0,
                     help: "Shortest band delay time (ms)")
            KnobView(label: "SPREAD", value: patternView.fxBinding(track, \.dlSpread), range: 0...500, color: color,
                     help: "Additional delay range across bands (ms)")
            KnobView(label: "FDBK", value: patternView.fxBinding(track, \.dlFeedback), range: 0...0.85, color: color,
                     help: "Base feedback coefficient (0–0.85)")
            KnobView(label: "TILT", value: patternView.fxBinding(track, \.dlTilt), range: 0.5...1.5, color: color,
                     help: "Per-band feedback multiplier -- high-band rolloff (0.5–1.5)")
            KnobView(label: "FILTER", value: patternView.fxBinding(track, \.dlFilter), range: 500...18000, color: color, curve: 2.0, unit: "Hz",
                     help: "Lowpass on all feedback paths (Hz)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 4: // Pitch-Shift
            pitchTimeControl
            shiftMenu
            KnobView(label: "FDBK", value: patternView.fxBinding(track, \.dlFeedback), range: 0...0.85, color: color,
                     help: "Overall feedback coefficient (0–0.85)")
            KnobView(label: "GRAIN", value: patternView.fxBinding(track, \.dlGrain), range: 20...120, color: color,
                     help: "Granular read head window size (ms)")
            KnobView(label: "FILTER", value: patternView.fxBinding(track, \.dlFilter), range: 1000...20000, color: color, curve: 2.0, unit: "Hz",
                     help: "Lowpass cutoff on feedback path (Hz)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 5: // Waveguide
            KnobView(label: "FREQ", value: patternView.fxBinding(track, \.dlFreq), range: 40...2000, color: color, curve: 2.0, unit: "Hz",
                     help: "Fundamental resonant pitch (Hz)")
            presetMenu
            KnobView(label: "DECAY",
                     displayLabel: waveguideDecayLabel(patternView.trackFX(track).dlLoss),
                     value: patternView.fxBinding(track, \.dlLoss), range: 0.8...0.9999, color: color,
                     help: "Resonator decay time (T60). 0.8–0.9999 maps exponentially to 0.1–10 s.")
            KnobView(label: "IMPED", value: patternView.fxBinding(track, \.dlImpedance), range: 1...4, color: color,
                     help: "Junction impedance ratio WG1/WG2 -- scattering mix")
            KnobView(label: "DRIVE", value: patternView.fxBinding(track, \.dlDrive), range: 0.5...3, color: color,
                     help: "Output saturation drive (0.5–3)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.dlMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        default:
            EmptyView()
        }
    }

    /// Format the Waveguide DECAY knob as a T60 in seconds. Mirrors the
    /// exponential mapping in WaveguideDelay.process:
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
    }

    private var euclidTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncEuclid {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivEuclid), bpm: patternView.bpm),
                    value: patternView.fxBinding(track, \.dlDivEuclid),
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color,
                    help: "Delay grid step duration (BPM-synced division)"
                )
            } else {
                KnobView(label: "TIME", value: patternView.fxBinding(track, \.dlTime), range: 10...250, color: color, unit: "ms",
                         help: "Delay grid step duration (ms)")
            }
            syncToggle(isOn: patternView.fxBinding(track, \.dlSyncEuclid))
        }
    }

    private var bbdTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncBBD {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivBBD), bpm: patternView.bpm),
                    value: patternView.fxBinding(track, \.dlDivBBD),
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color,
                    help: "BBD delay time (BPM-synced division)"
                )
            } else {
                KnobView(label: "TIME", value: patternView.fxBinding(track, \.dlTime), range: 10...1365, color: color, curve: 2.0, unit: "ms",
                         help: "BBD delay time (ms); sets clock frequency internally")
            }
            syncToggle(isOn: patternView.fxBinding(track, \.dlSyncBBD))
        }
    }

    private var pitchTimeControl: some View {
        HStack(spacing: 4) {
            if patternView.trackFX(track).dlSyncPitch {
                KnobView(
                    label: "TIME",
                    displayLabel: DelayDivision.label(index: Int(patternView.trackFX(track).dlDivPitch), bpm: patternView.bpm),
                    value: patternView.fxBinding(track, \.dlDivPitch),
                    range: 0...Double(DelayDivision.all.count - 1),
                    color: color,
                    help: "Base delay time (BPM-synced division)"
                )
            } else {
                KnobView(label: "TIME", value: patternView.fxBinding(track, \.dlTime), range: 10...2000, color: color, curve: 2.0, unit: "ms",
                         help: "Base delay time (ms)")
            }
            syncToggle(isOn: patternView.fxBinding(track, \.dlSyncPitch))
        }
    }

    private var chipMenu: some View {
        LabeledMenu(label: "CHIP", selection: patternView.fxBinding(track, \.dlChip), options: [
            ("MN3005", Double(0)), ("MN3205", Double(1)), ("SAD1024", Double(2)), ("PT2399", Double(3)),
        ])
    }

    private var bandsMenu: some View {
        LabeledMenu(label: "BANDS", selection: patternView.fxBinding(track, \.dlBands),
                    options: (2...4).map { ("\($0)", Double($0)) })
    }

    private var shiftMenu: some View {
        LabeledMenu(label: "SHIFT", selection: patternView.fxBinding(track, \.dlShift),
                    options: (-24...24).map { ("\($0 > 0 ? "+" : "")\($0) st", Double($0)) })
    }

    private var presetMenu: some View {
        LabeledMenu(label: "PRESET", selection: patternView.fxBinding(track, \.dlPreset), options: [
            ("Unison", Double(0)), ("Fifth", Double(1)), ("Metal", Double(2)), ("Custom", Double(3)),
        ])
    }
}
