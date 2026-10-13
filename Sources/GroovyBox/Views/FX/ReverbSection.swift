import SwiftUI

/// Reverb section: enable pill + type chip + per-type knob bank.
/// Pure state editor -- FXPanel's onChange pushes reverbParams.
struct ReverbSection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    /// Click-to-bind enabled: false in the MASTER view (these knobs
    /// would edit the master bus, not a track).
    var assigning: Bool = true

    /// Last-active reverb type per track, so toggling the pill off and
    /// back on restores the previous type. Owned by FXPanel so it
    /// survives TRACK/MASTER toggles, which recreate this view.
    @Binding var lastReverbType: [String: Double]

    var body: some View {
        let active = Int(patternView.trackFX(track).reverbType) > 0
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                FXPillButton(label: "REVERB", isOn: active, color: color) {
                    toggleReverbBypass()
                }
                .tooltip(active ? "Bypass reverb" : "Enable reverb")

                if active {
                    reverbTypeChip
                }
            }

            if !active && engine.modAssign.isAssigning && assigning {
                Text("Turn on to map")
                    .font(.mono(.caption))
                    .foregroundStyle(Color.green)
            }

            if active {
                HStack(spacing: 12) {
                    reverbKnobs
                }
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var reverbTypeChip: some View {
        let rt = Int(patternView.trackFX(track).reverbType)
        let helpText = ["No reverb", "FDN reverb", "Spring reverb", "Diffusion reverb", "Granular reverb", "Plate reverb", "Modal reverb"][rt]
        Picker("Reverb type", selection: Binding<Double>(
            get: { patternView.trackFX(track).reverbType },
            set: { newValue in setReverbType(newValue) }
        )) {
            Text("FDN").tag(Double(1))
            Text("SPRING").tag(Double(2))
            Text("DIFF").tag(Double(3))
            Text("GRAIN").tag(Double(4))
            Text("PLATE").tag(Double(5))
            Text("MODAL").tag(Double(6))
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .tooltip(helpText)
    }

    private func toggleReverbBypass() {
        let current = patternView.trackFX(track).reverbType
        var st = patternView.trackFX(track)
        if Int(current) > 0 {
            lastReverbType[track] = current
            st.reverbType = 0
        } else {
            // Restore the user's last active type, or default to FDN.
            st.reverbType = lastReverbType[track] ?? 1
        }
        patternView.setTrackFX(track, st)
    }

    private func setReverbType(_ type: Double) {
        var st = patternView.trackFX(track)
        st.reverbType = type
        if type > 0 { lastReverbType[track] = type }
        patternView.setTrackFX(track, st)
    }

    @ViewBuilder
    private var reverbKnobs: some View {
        let rt = Int(patternView.trackFX(track).reverbType)
        switch rt {
        case 1: // FDN
            ModKnobView(label: "SIZE", target: .rvSize, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvSize, color: color, help: "Room size -- scale factor on delay line lengths", assigning: assigning)
            ModKnobView(label: "PREDLY", target: .rvPredelay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvPredelay, color: color, unit: "ms", help: "Pre-delay before reverb onset (ms)", assigning: assigning)
            ModKnobView(label: "DECAY", target: .rvDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDecay, color: color, help: "RT60 decay time target (s at 1 kHz)", assigning: assigning)
            ModKnobView(label: "DAMP", target: .rvDamping, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDamping, color: color, unit: "%", valueScale: 100, help: "High-frequency loss per round trip (0=bright, 100=dark)", assigning: assigning)
            ModKnobView(label: "DIFF", target: .rvDiffusion, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDiffusion, color: color, unit: "%", valueScale: 100, help: "Input diffusion allpass coefficient (%)", assigning: assigning)
            ModKnobView(label: "LOCUT", target: .rvLowCut, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvLowCut, color: color, unit: "Hz", help: "Highpass on output -- remove low rumble (Hz)", assigning: assigning)
            ModKnobView(label: "HICUT", target: .rvHighCut, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvHighCut, color: color, unit: "Hz", help: "Lowpass on output -- roll off highs (Hz)", assigning: assigning)
            ModKnobView(label: "MIX", target: .rvMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 2: // Spring
            ModKnobView(label: "TENS", target: .rvTension, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvTension, color: color, help: "Allpass dispersion amount -- sets spring chirp character", assigning: assigning)
            ModKnobView(label: "DECAY", target: .rvDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDecay, color: color, help: "Main feedback decay time (s)", assigning: assigning)
            ModKnobView(label: "BOUNCE", target: .rvBounce, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvBounce, color: color, help: "Inter-spring coupling -- energy-preserving rotation (0=independent, 1=full cross-mix)", assigning: assigning)
            ModKnobView(label: "TONE", target: .rvTone, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvTone, color: color, help: "Output tone tilt (0=dark, 1=bright)", assigning: assigning)
            ModKnobView(label: "DAMP", target: .rvDamping, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDamping, color: color, unit: "%", valueScale: 100, help: "High-frequency loss per pass (0=bright, 100=dark)", assigning: assigning)
            ModKnobView(label: "DRIVE", target: .rvDrive, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDrive, color: color, help: "Input drive into spring model (0.5–3)", assigning: assigning)
            ModKnobView(label: "MIX", target: .rvMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 3: // Diffusion
            ModKnobView(label: "SIZE", target: .rvSize, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvSize, color: color, help: "Room scale -- scales all comb/allpass delay lengths", assigning: assigning)
            ModKnobView(label: "DECAY", target: .rvDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDecay, color: color, help: "Comb filter feedback gain -- controls decay time", assigning: assigning)
            ModKnobView(label: "DIFF", target: .rvDiffusion, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDiffusion, color: color, unit: "%", valueScale: 100, help: "Allpass coefficient -- smooths tail into diffuse wash (%)", assigning: assigning)
            ModKnobView(label: "DAMP", target: .rvDamping, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDamping, color: color, unit: "%", valueScale: 100, help: "Loss filter depth per comb pass (0=bright, 100=dark)", assigning: assigning)
            ModKnobView(label: "MOD", target: .rvMod, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMod, color: color, help: "Delay line modulation depth -- reduces metallic coloration", assigning: assigning)
            ModKnobView(label: "LOCUT", target: .rvLowCut, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvLowCut, color: color, unit: "Hz", help: "Highpass on output (Hz)", assigning: assigning)
            ModKnobView(label: "HICUT", target: .rvHighCut, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvHighCut, color: color, unit: "Hz", help: "Lowpass on output (Hz)", assigning: assigning)
            ModKnobView(label: "MIX", target: .rvMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 4: // Granular
            ModKnobView(label: "SIZE", target: .rvSize, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvSize, color: color, help: "Reverb tail / scatter window length (scaled)", assigning: assigning)
            ModKnobView(label: "DENS", target: .rvDensity, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDensity, color: color, help: "Average simultaneous grain count (controls overlap)", assigning: assigning)
            ModKnobView(label: "GRAIN", target: .rvGrain, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvGrain, color: color, help: "Individual grain duration (ms)", assigning: assigning)
            ModKnobView(label: "DECAY", target: .rvDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDecay, color: color, help: "Grain-cloud feedback into the input buffer -- sets tail length (s)", assigning: assigning)
            ModKnobView(label: "PITCH", target: .rvPitch, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvPitch, color: color, help: "Grain transpose in semitones (+-12), with per-grain shimmer spread", assigning: assigning)
            ModKnobView(label: "SPRD", target: .rvSpread, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvSpread, color: color, help: "Stereo decorrelation -- continuous L/R scatter + pan spread (0=mono, 1=wide)", assigning: assigning)
            ModKnobView(label: "MIX", target: .rvMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 5: // Plate
            ModKnobView(label: "SIZE", target: .rvSize, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvSize, color: color, help: "Physical plate scale -- scales delay lengths", assigning: assigning)
            ModKnobView(label: "DECAY", target: .rvDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDecay, color: color, help: "RT60 decay time at 1 kHz (s)", assigning: assigning)
            ModKnobView(label: "DAMP", target: .rvDamping, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDamping, color: color, unit: "%", valueScale: 100, help: "High-frequency damping (0=bright, 100=dark)", assigning: assigning)
            ModKnobView(label: "DIFF", target: .rvDiffusion, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDiffusion, color: color, unit: "%", valueScale: 100, help: "Input diffusion allpass coefficient (%)", assigning: assigning)
            ModKnobView(label: "MOD", target: .rvMod, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMod, color: color, help: "Delay line modulation depth -- suppresses metallic resonances", assigning: assigning)
            ModKnobView(label: "LOCUT", target: .rvLowCut, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvLowCut, color: color, unit: "Hz", help: "Highpass on output (Hz)", assigning: assigning)
            ModKnobView(label: "MIX", target: .rvMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        case 6: // Modal
            ModKnobView(label: "DECAY", target: .rvDecay, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDecay, color: color, help: "Global decay time multiplier (s)", assigning: assigning)
            ModKnobView(label: "DAMP", target: .rvDamping, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDamping, color: color, unit: "%", valueScale: 100, help: "High-mode rolloff -- tilts amplitude away from upper modes (0=full bank, 100=dark)", assigning: assigning)
            ModKnobView(label: "TONE", target: .rvTone, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvModalTone, color: color, help: "Fundamental frequency for tuned/harmonic mode presets (Hz)", assigning: assigning)
            modesMenu
            ModKnobView(label: "INHRM", target: .rvInharm, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvInharm, color: color, help: "Inharmonicity -- quadratic per-mode frequency stretch (breaks harmonic periodicity)", assigning: assigning)
            ModKnobView(label: "DRIVE", target: .rvDrive, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvDrive, color: color, help: "Output saturation drive -- character not level (0.5–3)", assigning: assigning)
            ModKnobView(label: "MIX", target: .rvMix, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.rvMix, color: color, unit: "%", valueScale: 100, help: "Dry/wet mix (%)", assigning: assigning)
        default:
            EmptyView()
        }
    }

    private var modesMenu: some View {
        LabeledMenu(label: "MODES", selection: patternView.fxBinding(track, \.rvModes), options: [
            ("Bell", Double(0)), ("Bar", Double(1)), ("Plate", Double(2)),
            ("Cymbal", Double(3)), ("Custom", Double(4)),
        ])
        .notMappable()
    }
}
