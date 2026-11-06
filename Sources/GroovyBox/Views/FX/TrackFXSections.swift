import SwiftUI

/// Filter section: enable pill + FREQ / RES / DRIVE knobs + TYPE menu.
/// Pure state editor -- engine pushes happen via FXPanel's onChange.
struct FilterSection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    /// True when FXPanel shows the MASTER view: these knobs then edit
    /// the master bus, so they are not LFO-assign targets.
    var isMasterView: Bool = false

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: "FILTER", isOn: patternView.trackFX(track).filterOn, color: color) {
                var st = patternView.trackFX(track)
                st.filterOn.toggle()
                patternView.setTrackFX(track, st)
            }
            .tooltip("Filter -- click to enable/bypass")

            // During LFO assign-mode the knobs render even when the
            // section is bypassed (dimmed) so the green-ring targets are
            // always reachable; committing a binding switches it on.
            let isOn = patternView.trackFX(track).filterOn
            let assigning = engine.modAssign.isAssigning && !isMasterView
            if isOn || assigning {
                HStack(spacing: 12) {
                    ModKnobView(label: "FREQ", target: .filterFreq, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.filterFreq, color: color, unit: "Hz", help: "Filter cutoff frequency (Hz)", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)
                    ModKnobView(label: "RES", target: .filterRes, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.filterRes, color: color, help: "Filter resonance (0.5-20); the top of the range self-oscillates", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)
                    ModKnobView(label: "DRIVE", target: .filterDrive, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.filterDrive, color: color, help: "Filter drive: pushes the signal into the filter's saturation", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)

                    if isOn {
                        LabeledMenu(label: "MODEL", selection: patternView.filterModelBinding(track), options: [
                            ("SVF", Double(0)), ("LADDER", Double(1)), ("SCREAM", Double(2)),
                        ])
                        .frame(width: KnobView.slotWidth)
                        .notMappable()
                        LabeledMenu(label: "SLOPE", selection: patternView.fxBinding(track, \.filterSlope), options: [
                            ("12", Double(0)), ("24", Double(1)),
                        ])
                        .frame(width: KnobView.slotWidth)
                        .notMappable()
                        .tooltip("12 / 24 dB; LADDER and DIODE are natively 24, CLIP 12")
                        LabeledMenu(label: "TYPE", selection: patternView.fxBinding(track, \.filterType), options: [
                            ("LP", Double(0)), ("HP", Double(1)), ("BP", Double(2)), ("NOTCH", Double(3)),
                        ])
                        .frame(width: KnobView.slotWidth)
                        .notMappable()
                    }

                    // Last in the row, so toggling MODEL never moves the menus.
                    if patternView.trackFX(track).filterModel >= 1 {
                        ModKnobView(label: "BASS", target: .filterBass, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.filterBass, color: color, help: "BASS: 1 keeps the low end under resonance, 0 thins it like the vintage circuit", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)
                    }
                    if isOn && patternView.trackFX(track).filterModel == 2 {
                        LabeledMenu(label: "VOICE", selection: patternView.filterVoiceBinding(track), options: [
                            ("CLIP", Double(0)), ("DIODE", Double(1)),
                        ])
                        .frame(width: KnobView.slotWidth)
                        .notMappable()
                        .tooltip("SCREAM voicing: CLIP clips the resonance like a Sallen-Key with diodes, DIODE is a diode ladder")
                    }
                }
            }
        }
    }
}

/// Bit crusher section: enable pill + RATE/BITS knobs.
/// Pure state editor -- engine pushes happen via FXPanel's onChange.
struct CrushSection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    /// True when FXPanel shows the MASTER view: these knobs then edit
    /// the master bus, so they are not LFO-assign targets.
    var isMasterView: Bool = false

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: "CRUSH", isOn: patternView.trackFX(track).crushOn, color: color) {
                var st = patternView.trackFX(track)
                st.crushOn.toggle()
                patternView.setTrackFX(track, st)
            }
            .tooltip("Bit crusher -- click to enable/bypass")

            // See FilterSection: knobs stay visible (dimmed) during
            // assign-mode so the click-to-bind targets are reachable.
            let isOn = patternView.trackFX(track).crushOn
            let assigning = engine.modAssign.isAssigning && !isMasterView
            if isOn || assigning {
                HStack(spacing: 12) {
                    ModKnobView(label: "RATE", target: .crushRate, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.crushRate, color: color, help: "Sample-rate reduction: holds each sample for RATE samples (1 = no reduction, 44 = about 1 kHz)", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)
                    ModKnobView(label: "BITS", target: .crushBits, track: track, trackIndex: trackIndex, patternView: patternView, engine: engine, keyPath: \.crushBits, color: color, unit: "bit", help: "Bit-depth reduction (1–16 bit)", assigning: assigning, knobOpacity: isOn ? 1 : 0.5, showsModulation: !isMasterView)
                }
            }
        }
    }
}

/// Stutter section: enable pill + musical-fraction LEN knob.
/// Pure state editor -- engine pushes happen via FXPanel's onChange.
struct StutterSection: View {
    let track: String
    let trackIndex: Int
    @Bindable var patternView: PatternView
    @Bindable var engine: SequencerEngine
    let color: Color
    /// True when FXPanel shows the MASTER view: not an LFO-assign target.
    var isMasterView: Bool = false

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: "STUTTER", isOn: patternView.trackFX(track).stutterOn, color: color) {
                var st = patternView.trackFX(track)
                st.stutterOn.toggle()
                patternView.setTrackFX(track, st)
            }
            .tooltip("Stutter -- click to enable/bypass")

            // See FilterSection: LEN stays visible (dimmed) during
            // assign-mode so the click-to-bind target is reachable.
            let isOn = patternView.trackFX(track).stutterOn
            let assigning = engine.modAssign.isAssigning && !isMasterView
            if isOn || assigning {
                ModKnobView(
                    label: "LEN",
                    displayLabel: stutterDivisionLabel(Int(patternView.trackFX(track).stutterLen)),
                    target: .stutterLen,
                    track: track,
                    trackIndex: trackIndex,
                    patternView: patternView,
                    engine: engine,
                    keyPath: \.stutterLen,
                    color: color,
                    help: "Stutter loop length: repeats the last LEN steps (shown as a fraction of 16 steps)",
                    assigning: assigning,
                    knobOpacity: isOn ? 1 : 0.5,
                    showsModulation: !isMasterView
                )
            }
        }
    }

    /// Musical-fraction label for the stutter length knob (1 step = 1/16, 2 = 1/8, etc.).
    /// Reduces N/16 to lowest terms via gcd.
    private func stutterDivisionLabel(_ len: Int) -> String {
        let n = max(1, min(16, len))
        let g = gcd(n, 16)
        return "\(n / g)/\(16 / g)"
    }

    private func gcd(_ a: Int, _ b: Int) -> Int {
        var x = a
        var y = b
        while y != 0 {
            (x, y) = (y, x % y)
        }
        return x
    }
}
