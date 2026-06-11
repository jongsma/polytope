import Foundation

/// UI state for the master-bus analog sections (tape, transformer,
/// valve, console bus). One field per control; defaults MUST match the
/// engine-side defaults that FXPanel's historical @State vars used, so
/// startup behaviour is unchanged.
struct MasterAnalogUIState: Equatable {
    // Tape
    var tapeBypass = true
    var tapeDrive: Double = 1.5
    var tapeSatA: Double = 0.5
    var tapeSatK: Double = 1.2
    var tapeHeadBump: Double = 3.0
    var tapeWow: Double = 0.003
    var tapeFlutter: Double = 0.001
    var tapeNoise: Double = 0.004
    var tapeMix: Double = 0.85
    var tapeSpeed: Double = 1

    // Transformer
    var xformBypass = true
    var xformDrive: Double = 1.8
    var xformSat: Double = 0.4
    var xformHP: Double = 30
    var xformResonance: Double = 0.05
    var xformHarmonic: Double = 0.3
    var xformFluxLeak: Double = 0.001
    var xformMix: Double = 0.7
    var xformCore: Double = 0

    // Valve
    var valveBypass = true
    var valveDrive: Double = 2.0
    var valveBias: Double = 0.5
    var valveSagAmt: Double = 0.3
    var valveSagAtk: Double = 10
    var valveSagRel: Double = 250
    var valveEven: Double = 0
    var valveOutGain: Double = 0.7
    var valveMix: Double = 0.6
    // No UI control yet -- reserved tube-type selector; "valve_tube" is
    // already part of the engine params contract, do not remove.
    var valveTube: Double = 0

    // Console Bus
    var busBypass = true
    var busSlew: Double = 0.97
    var busChannels: Double = 32
    var busDrive: Double = 1.06
    var busAsym: Double = 0.08
    var busDensity: Double = 0.005
    var busAirFreq: Double = 14000
    var busAirGain: Double = 1.5
    var busMix: Double = 1.0

    /// Flat params dict consumed by `MasterBusChain` via `onAnalogChanged`.
    /// Key names are the engine-facing contract -- do not rename.
    func toParams() -> [String: Double] {
        [
            "tape_drive": tapeDrive, "tape_sat_a": tapeSatA, "tape_sat_k": tapeSatK,
            "tape_head_bump": tapeHeadBump, "tape_wow": tapeWow,
            "tape_flutter": tapeFlutter, "tape_noise": tapeNoise,
            "tape_mix": tapeMix, "tape_speed": tapeSpeed,
            "tape_bypass": tapeBypass ? 1 : 0,

            "xform_drive": xformDrive, "xform_sat": xformSat, "xform_hp": xformHP,
            "xform_resonance": xformResonance, "xform_harmonic": xformHarmonic,
            "xform_flux_leak": xformFluxLeak, "xform_mix": xformMix,
            "xform_core": xformCore,
            "xform_bypass": xformBypass ? 1 : 0,

            "valve_drive": valveDrive, "valve_bias": valveBias,
            "valve_sag_amt": valveSagAmt, "valve_sag_atk": valveSagAtk,
            "valve_sag_rel": valveSagRel, "valve_even": valveEven,
            "valve_out_gain": valveOutGain, "valve_mix": valveMix,
            "valve_tube": valveTube,
            "valve_bypass": valveBypass ? 1 : 0,

            "bus_slew": busSlew, "bus_channels": busChannels,
            "bus_drive": busDrive, "bus_asym": busAsym,
            "bus_density": busDensity,
            "bus_air_freq": busAirFreq, "bus_air_gain": busAirGain,
            "bus_mix": busMix,
            "bus_bypass": busBypass ? 1 : 0,
        ]
    }
}
