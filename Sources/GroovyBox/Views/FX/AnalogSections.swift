import SwiftUI

/// Tape machine section (master bus). Edits MasterAnalogUIState;
/// FXPanel's onChange(of: analog) pushes toParams() to the engine.
struct TapeSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: analog.tapeBypass ? "TAPE OFF" : "TAPE",
                         isOn: !analog.tapeBypass, color: theme.accent) {
                analog.tapeBypass.toggle()
            }
            .tooltip("Tape machine saturation -- click to enable/bypass")

            if !analog.tapeBypass {
                HStack(spacing: 12) {
                    KnobView(label: "DRIVE", value: $analog.tapeDrive, range: 0.5...4, color: theme.accent,
                             help: "Input level into hysteresis model (0.5–4)")
                    tapeSpeedMenu
                    KnobView(label: "SAT A", value: $analog.tapeSatA, range: 0.1...2, color: theme.accent, curve: 2.0,
                             help: "JA thermal shape (wide = soft, narrow = hard)")
                    KnobView(label: "SAT K", value: $analog.tapeSatK, range: 0.1...5, color: theme.accent, curve: 2.0,
                             help: "JA coercivity -- hysteresis width (0.1–5)")
                    KnobView(label: "HEAD", value: $analog.tapeHeadBump, range: 0...8, color: theme.accent,
                             help: "Head bump peak gain -- low-mid resonance (dB)")
                    KnobView(label: "WOW", value: $analog.tapeWow, range: 0...0.02, color: theme.accent,
                             help: "Wow modulation depth -- slow pitch drift")
                    KnobView(label: "FLUT", value: $analog.tapeFlutter, range: 0...0.01, color: theme.accent,
                             help: "Flutter modulation depth -- fast pitch wobble")
                    KnobView(label: "NOISE", value: $analog.tapeNoise, range: 0...0.05, color: theme.accent,
                             help: "Pink noise floor level")
                    KnobView(label: "MIX", value: $analog.tapeMix, range: 0...1, color: theme.accent,
                             help: "Dry/wet mix (tape typically near full wet)")
                }
            }
        }
        .fixedSize()
    }

    private var tapeSpeedMenu: some View {
        LabeledMenu(label: "SPEED", selection: $analog.tapeSpeed, options: [
            ("7.5", Double(0)), ("15", Double(1)), ("30", Double(2)),
        ])
    }
}

/// Transformer saturation section (master bus). Edits MasterAnalogUIState;
/// FXPanel's onChange(of: analog) pushes toParams() to the engine.
struct XformSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: analog.xformBypass ? "SAT OFF" : "SAT",
                         isOn: !analog.xformBypass, color: theme.accent) {
                analog.xformBypass.toggle()
            }
            .tooltip("Transformer saturation -- click to enable/bypass")

            if !analog.xformBypass {
                HStack(spacing: 12) {
                    KnobView(label: "DRIVE", value: $analog.xformDrive, range: 0.5...4, color: theme.accent,
                             help: "Input level before flux stage (0.5–4)")
                    xformCoreMenu
                    KnobView(label: "AMOUNT", value: $analog.xformSat, range: 0...1, color: theme.accent,
                             help: "Core B-H curve nonlinearity depth (0–1)")
                    KnobView(label: "HP", value: $analog.xformHP, range: 10...120, color: theme.accent,
                             help: "LF highpass -- transformer coupling rolloff (Hz)")
                    KnobView(label: "RESO", value: $analog.xformResonance, range: 0...0.3, color: theme.accent,
                             help: "Self-resonance injection level (0–0.3)")
                    KnobView(label: "HARM", value: $analog.xformHarmonic, range: 0...1, color: theme.accent,
                             help: "2nd-harmonic amount (core asymmetry)")
                    KnobView(label: "LEAK", value: $analog.xformFluxLeak, range: 0...0.05, color: theme.accent,
                             help: "LF memory loss -- high values audibly thin bass")
                    KnobView(label: "MIX", value: $analog.xformMix, range: 0...1, color: theme.accent,
                             help: "Dry/wet mix (0–1)")
                }
            }
        }
        .fixedSize()
    }

    private var xformCoreMenu: some View {
        LabeledMenu(label: "CORE", selection: $analog.xformCore, options: [
            ("Neve", Double(0)), ("API", Double(1)), ("Vintage", Double(2)), ("Custom", Double(3)),
        ])
    }
}

/// Valve amplifier section (master bus). Edits MasterAnalogUIState;
/// FXPanel's onChange(of: analog) pushes toParams() to the engine.
struct ValveSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: analog.valveBypass ? "VALVE OFF" : "VALVE",
                         isOn: !analog.valveBypass, color: theme.accent) {
                analog.valveBypass.toggle()
            }
            .tooltip("Valve amplifier -- click to enable/bypass")

            if !analog.valveBypass {
                HStack(spacing: 12) {
                    KnobView(label: "DRIVE", value: $analog.valveDrive, range: 0.5...6, color: theme.accent,
                             help: "Grid drive level -- input gain into triode curve (0.5–6)")
                    tubeMenu
                    KnobView(label: "BIAS", value: $analog.valveBias, range: 0.3...0.8, color: theme.accent,
                             help: "Operating point (0.5 = class A, lower = more saturation)")
                    KnobView(label: "SAG", value: $analog.valveSagAmt, range: 0...1, color: theme.accent,
                             help: "Plate sag depth -- power supply compression (0–1)")
                    KnobView(label: "SAG ATK", value: $analog.valveSagAtk, range: 1...50, color: theme.accent,
                             help: "Plate sag charge time (ms)")
                    KnobView(label: "SAG REL", value: $analog.valveSagRel, range: 50...1000, color: theme.accent,
                             help: "Plate sag recovery time (ms)")
                    KnobView(label: "EVEN", value: $analog.valveEven, range: 0...1, color: theme.accent,
                             help: "Boost even harmonics (2nd/4th) post-curve (0–1)")
                    KnobView(label: "OUT", value: $analog.valveOutGain, range: 0.1...2, color: theme.accent,
                             help: "Output level trim -- triode adds gain (0.1–2)")
                    KnobView(label: "MIX", value: $analog.valveMix, range: 0...1, color: theme.accent,
                             help: "Dry/wet mix (0–1)")
                }
            }
        }
        .fixedSize()
    }

    /// Tube types, in the order of the C++ Valve stage's tube table
    /// (`MasterStage.valveTubeCount` entries).
    static let tubeOptions: [(name: String, tag: Double)] = [
        ("12AX7", 0), ("12AU7", 1), ("EF86", 2), ("6SL7", 3), ("Custom", 4),
    ]

    private var tubeMenu: some View {
        LabeledMenu(label: "TUBE", selection: $analog.valveTube, options: Self.tubeOptions)
            .tooltip("Valve type -- gain and matching of the tube pair")
    }
}

/// Console bus section (master bus). Edits MasterAnalogUIState;
/// FXPanel's onChange(of: analog) pushes toParams() to the engine.
struct BusSection: View {
    @Binding var analog: MasterAnalogUIState
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(spacing: 8) {
            FXPillButton(label: analog.busBypass ? "BUS OFF" : "BUS",
                         isOn: !analog.busBypass, color: theme.accent) {
                analog.busBypass.toggle()
            }
            .tooltip("Console bus -- click to enable/bypass")

            if !analog.busBypass {
                HStack(spacing: 12) {
                    KnobView(label: "SLEW", value: $analog.busSlew, range: 0.85...1, color: theme.accent,
                             help: "Max sample-to-sample change -- 1.0 = transparent (0.85–1)")
                    KnobView(label: "CH", value: $analog.busChannels, range: 8...64, color: theme.accent,
                             help: "Simulated channel count -- scales slew and coupling (8–64)")
                    KnobView(label: "DRIVE", value: $analog.busDrive, range: 1...1.3, color: theme.accent,
                             help: "Summing bus saturation drive (1.0–1.3)")
                    KnobView(label: "ASYM", value: $analog.busAsym, range: 0...0.3, color: theme.accent,
                             help: "Saturation asymmetry -- 2nd harmonic, vanishes on quiet material (0–0.3)")
                    KnobView(label: "DENS", value: $analog.busDensity, range: 0...0.02, color: theme.accent,
                             help: "Low-end density -- feedback through a 120 Hz lowpass (0–0.02)")
                    KnobView(label: "AIR FQ", value: $analog.busAirFreq, range: 8000...20000, color: theme.accent,
                             help: "Air shelf frequency -- high-end presence boost (Hz)")
                    KnobView(label: "AIR DB", value: $analog.busAirGain, range: -3...6, color: theme.accent,
                             help: "Air shelf gain (dB; +1.5 typical for console character)")
                    KnobView(label: "MIX", value: $analog.busMix, range: 0...1, color: theme.accent,
                             help: "Dry/wet mix (console usually full wet)")
                }
            }
        }
        .fixedSize()
    }
}
