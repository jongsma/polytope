import SwiftUI

/// Reverb section: enable pill + type chip + per-type knob bank.
/// Pure state editor -- FXPanel's onChange pushes reverbParams.
struct ReverbSection: View {
    let track: String
    @Bindable var patternView: PatternView
    let color: Color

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
            KnobView(label: "SIZE", value: patternView.fxBinding(track, \.rvSize), range: 0.1...3.0, color: color,
                     help: "Room size -- scale factor on delay line lengths")
            KnobView(label: "PREDLY", value: patternView.fxBinding(track, \.rvPredelay), range: 0...100, color: color, unit: "ms",
                     help: "Pre-delay before reverb onset (ms)")
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.rvDecay), range: 0.1...20, color: color, curve: 2.0,
                     help: "RT60 decay time target (s at 1 kHz)")
            KnobView(label: "DAMP", value: patternView.fxBinding(track, \.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "High-frequency loss per round trip (0=bright, 100=dark)")
            KnobView(label: "DIFF", value: patternView.fxBinding(track, \.rvDiffusion), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Input diffusion allpass coefficient (%)")
            KnobView(label: "LOCUT", value: patternView.fxBinding(track, \.rvLowCut), range: 20...500, color: color, curve: 2.0, unit: "Hz",
                     help: "Highpass on output -- remove low rumble (Hz)")
            KnobView(label: "HICUT", value: patternView.fxBinding(track, \.rvHighCut), range: 1000...20000, color: color, curve: 2.0, unit: "Hz",
                     help: "Lowpass on output -- roll off highs (Hz)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 2: // Spring
            KnobView(label: "TENS", value: patternView.fxBinding(track, \.rvTension), range: 0...1, color: color,
                     help: "Allpass dispersion amount -- sets spring chirp character")
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.rvDecay), range: 0.5...8, color: color, curve: 2.0,
                     help: "Main feedback decay time (s)")
            KnobView(label: "BOUNCE", value: patternView.fxBinding(track, \.rvBounce), range: 0...1, color: color,
                     help: "Inter-spring coupling -- energy-preserving rotation (0=independent, 1=full cross-mix)")
            KnobView(label: "TONE", value: patternView.fxBinding(track, \.rvTone), range: 0...1, color: color,
                     help: "Output tone tilt (0=dark, 1=bright)")
            KnobView(label: "DAMP", value: patternView.fxBinding(track, \.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "High-frequency loss per pass (0=bright, 100=dark)")
            KnobView(label: "DRIVE", value: patternView.fxBinding(track, \.rvDrive), range: 0.5...3, color: color,
                     help: "Input drive into spring model (0.5–3)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 3: // Diffusion
            KnobView(label: "SIZE", value: patternView.fxBinding(track, \.rvSize), range: 0.2...2.0, color: color,
                     help: "Room scale -- scales all comb/allpass delay lengths")
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.rvDecay), range: 0.3...8, color: color, curve: 2.0,
                     help: "Comb filter feedback gain -- controls decay time")
            KnobView(label: "DIFF", value: patternView.fxBinding(track, \.rvDiffusion), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Allpass coefficient -- smooths tail into diffuse wash (%)")
            KnobView(label: "DAMP", value: patternView.fxBinding(track, \.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Loss filter depth per comb pass (0=bright, 100=dark)")
            KnobView(label: "MOD", value: patternView.fxBinding(track, \.rvMod), range: 0...1, color: color,
                     help: "Delay line modulation depth -- reduces metallic coloration")
            KnobView(label: "LOCUT", value: patternView.fxBinding(track, \.rvLowCut), range: 20...500, color: color, curve: 2.0, unit: "Hz",
                     help: "Highpass on output (Hz)")
            KnobView(label: "HICUT", value: patternView.fxBinding(track, \.rvHighCut), range: 1000...20000, color: color, curve: 2.0, unit: "Hz",
                     help: "Lowpass on output (Hz)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 4: // Granular
            KnobView(label: "SIZE", value: patternView.fxBinding(track, \.rvSize), range: 0.1...4.0, color: color,
                     help: "Reverb tail / scatter window length (scaled)")
            KnobView(label: "DENS", value: patternView.fxBinding(track, \.rvDensity), range: 0...1, color: color,
                     help: "Average simultaneous grain count (controls overlap)")
            KnobView(label: "GRAIN", value: patternView.fxBinding(track, \.rvGrain), range: 20...500, color: color,
                     help: "Individual grain duration (ms)")
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.rvDecay), range: 0.5...10, color: color, curve: 2.0,
                     help: "Grain-cloud feedback into the input buffer -- sets tail length (s)")
            KnobView(label: "PITCH", value: patternView.fxBinding(track, \.rvPitch), range: -12...12, color: color,
                     help: "Grain transpose in semitones (+-12), with per-grain shimmer spread")
            KnobView(label: "SPRD", value: patternView.fxBinding(track, \.rvSpread), range: 0...1, color: color,
                     help: "Stereo decorrelation -- continuous L/R scatter + pan spread (0=mono, 1=wide)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 5: // Plate
            KnobView(label: "SIZE", value: patternView.fxBinding(track, \.rvSize), range: 0.3...2.0, color: color,
                     help: "Physical plate scale -- scales delay lengths")
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.rvDecay), range: 0.3...10, color: color, curve: 2.0,
                     help: "RT60 decay time at 1 kHz (s)")
            KnobView(label: "DAMP", value: patternView.fxBinding(track, \.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "High-frequency damping (0=bright, 100=dark)")
            KnobView(label: "DIFF", value: patternView.fxBinding(track, \.rvDiffusion), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Input diffusion allpass coefficient (%)")
            KnobView(label: "MOD", value: patternView.fxBinding(track, \.rvMod), range: 0...1, color: color,
                     help: "Delay line modulation depth -- suppresses metallic resonances")
            KnobView(label: "LOCUT", value: patternView.fxBinding(track, \.rvLowCut), range: 20...500, color: color, curve: 2.0, unit: "Hz",
                     help: "Highpass on output (Hz)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        case 6: // Modal
            KnobView(label: "DECAY", value: patternView.fxBinding(track, \.rvDecay), range: 0.3...10, color: color, curve: 2.0,
                     help: "Global decay time multiplier (s)")
            KnobView(label: "DAMP", value: patternView.fxBinding(track, \.rvDamping), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "High-mode rolloff -- tilts amplitude away from upper modes (0=full bank, 100=dark)")
            KnobView(label: "TONE", value: patternView.fxBinding(track, \.rvTone), range: 20...4000, color: color, curve: 2.0,
                     help: "Fundamental frequency for tuned/harmonic mode presets (Hz)")
            modesMenu
            KnobView(label: "INHRM", value: patternView.fxBinding(track, \.rvInharm), range: 0...1, color: color,
                     help: "Inharmonicity -- quadratic per-mode frequency stretch (breaks harmonic periodicity)")
            KnobView(label: "DRIVE", value: patternView.fxBinding(track, \.rvDrive), range: 0.5...3, color: color,
                     help: "Output saturation drive -- character not level (0.5–3)")
            KnobView(label: "MIX", value: patternView.fxBinding(track, \.rvMix), range: 0...1, color: color, unit: "%", valueScale: 100,
                     help: "Dry/wet mix (%)")
        default:
            EmptyView()
        }
    }

    private var modesMenu: some View {
        LabeledMenu(label: "MODES", selection: patternView.fxBinding(track, \.rvModes), options: [
            ("Bell", Double(0)), ("Bar", Double(1)), ("Plate", Double(2)),
            ("Cymbal", Double(3)), ("Custom", Double(4)),
        ])
    }
}
