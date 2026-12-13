import Foundation
import GroovyDSP

/// One stage of the master bus chain, as a descriptor (cleanup A ruling 13):
/// what the UI and `MasterBusChain` need to know about a stage. The sound
/// is the C++ stage of the same kind (`GDSP_MASTER_*`), built into the
/// chain's `MasterChainUnit`; this class renders nothing.
///
/// `bypass` mirrors the bypass the audio side last adopted: written by
/// `MasterBusChain.applyAdoptedBypass` on the audio thread, read by the UI
/// (a known data race, deferred by ruling 13). Change it
/// only through `MasterBusChain` once the chain has adopted the stage.
final class MasterStage {
    /// The stage ids of the C++ master bus (`GDSP_MASTER_*`).
    enum Kind: Int32 {
        /// `GDSP_MASTER_NONE`: a passthrough stage (tests).
        case none = 0, compressor, tape, transformer, valve, console, limiter
    }

    let kind: Kind
    let name: String

    /// Param-dict key controlling this stage's bypass, or nil when the
    /// stage must never be bypassed (the safety limiter).
    let bypassParamKey: String?

    /// Bypass state a freshly built chain uses before any UI push.
    /// Analog colour stages default bypassed (matches MasterAnalogUIState);
    /// dynamics default active.
    let defaultBypassed: Bool

    /// The stage's factory settings, keyed as the UI pushes them.
    let defaultParams: [String: Double]

    var bypass = false

    /// The C++ stage id (`kind.rawValue`).
    var stageType: Int32 { kind.rawValue }

    /// The Valve stage's tube presets (the UI's TUBE menu).
    static let valveTubeCount = 5

    private init(kind: Kind, name: String, bypassParamKey: String?, defaultBypassed: Bool,
                 defaultParams: [String: Double]) {
        self.kind = kind
        self.name = name
        self.bypassParamKey = bypassParamKey
        self.defaultBypassed = defaultBypassed
        self.defaultParams = defaultParams
    }

    static func compressor() -> MasterStage {
        MasterStage(kind: .compressor, name: "Compressor", bypassParamKey: "comp_bypass", defaultBypassed: false,
                    defaultParams: [
                        "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
                        "comp_release": 0, "comp_makeup": 0, "comp_mix": 1.0
                    ])
    }

    static func tape() -> MasterStage {
        MasterStage(kind: .tape, name: "Tape", bypassParamKey: "tape_bypass", defaultBypassed: true,
                    defaultParams: [
                        "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
                        "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
                        "tape_noise": 0.004, "tape_mix": 0.85, "tape_speed": 1
                    ])
    }

    static func transformer() -> MasterStage {
        MasterStage(kind: .transformer, name: "Transformer", bypassParamKey: "xform_bypass", defaultBypassed: true,
                    defaultParams: [
                        "xform_drive": 1.8, "xform_sat": 0.4, "xform_hp": 30,
                        "xform_resonance": 0.05, "xform_harmonic": 0.3,
                        "xform_flux_leak": 0.001, "xform_mix": 0.7, "xform_core": 0
                    ])
    }

    static func valve() -> MasterStage {
        MasterStage(kind: .valve, name: "Valve", bypassParamKey: "valve_bypass", defaultBypassed: true,
                    defaultParams: [
                        "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 0.3,
                        "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0.0,
                        "valve_out_gain": 0.7, "valve_mix": 0.6, "valve_tube": 0
                    ])
    }

    static func console() -> MasterStage {
        MasterStage(kind: .console, name: "Console Bus", bypassParamKey: "bus_bypass", defaultBypassed: true,
                    defaultParams: [
                        "bus_slew": 0.97, "bus_channels": 32, "bus_drive": 1.06,
                        "bus_asym": 0.08, "bus_density": 0.005,
                        "bus_air_freq": 14000, "bus_air_gain": 1.5, "bus_mix": 1.0
                    ])
    }

    /// The safety ceiling: never bypassed (no bypass key).
    static func limiter() -> MasterStage {
        MasterStage(kind: .limiter, name: "Limiter", bypassParamKey: nil, defaultBypassed: false,
                    defaultParams: ["lim_ceiling": -0.3, "lim_drive": 0])
    }

    /// A stage that passes the signal through unchanged (`GDSP_MASTER_NONE`):
    /// no params, no bypass key, active by default. Tests.
    static func passthrough(name: String) -> MasterStage {
        MasterStage(kind: .none, name: name, bypassParamKey: nil, defaultBypassed: false, defaultParams: [:])
    }
}
