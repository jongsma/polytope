import Foundation
import GroovyDSP

/// The master params as the C++ master bus reads them (FX to C++ item 4,
/// ruling 4): one `Double` per master key in a flat `GDSPMasterParams`, in
/// the order of `keys`, with a presence mask so a stage applies only the
/// keys the dictionary holds (Swift's keep-current-on-missing rule). Built
/// on the writer at every publish; the audio thread never touches the
/// dictionary in C++ mode.
enum MasterParams {
    /// Every master effect's param key, in the C index order (`GDSP_MP_*`):
    /// Compressor, Tape, Transformer, Valve, Console Bus, Limiter.
    static let keys: [String] = [
        "comp_threshold", "comp_ratio", "comp_attack", "comp_release", "comp_makeup", "comp_mix",
        "tape_drive", "tape_sat_a", "tape_sat_k", "tape_head_bump", "tape_wow", "tape_flutter",
        "tape_noise", "tape_mix", "tape_speed",
        "xform_drive", "xform_sat", "xform_hp", "xform_resonance", "xform_harmonic", "xform_flux_leak",
        "xform_mix", "xform_core",
        "valve_drive", "valve_bias", "valve_sag_amt", "valve_sag_atk", "valve_sag_rel", "valve_even",
        "valve_out_gain", "valve_mix", "valve_tube",
        "bus_slew", "bus_channels", "bus_drive", "bus_asym", "bus_density", "bus_air_freq",
        "bus_air_gain", "bus_mix",
        "lim_ceiling", "lim_drive",
    ]
}

extension GDSPMasterParams {
    /// Each key of `MasterParams.keys` found in `dict`: its present bit and
    /// value; every other slot 0 and absent. Other keys (the `*_bypass`
    /// keys, anything unknown) are ignored.
    init(_ dict: [String: Double]) {
        self.init()
        var present: UInt64 = 0
        withUnsafeMutableBytes(of: &v) { raw in
            let v = raw.bindMemory(to: Double.self)
            for (k, key) in MasterParams.keys.enumerated() {
                guard let value = dict[key] else { continue }
                v[k] = value
                present |= UInt64(1) << UInt64(k)
            }
        }
        self.present = present
    }
}

extension GDSPMasterConfig {
    /// One published chain config as the C++ bus adopts it: `hasParams` is
    /// Swift's `!params.isEmpty` (the bypass keys count), the bypass and
    /// reset arrays with their lengths (at most `maxStages`), the params.
    init(_ c: MasterBusChain.Config) {
        self.init()
        hasParams = c.params.isEmpty ? 0 : 1
        chainGen = c.chainGen
        let maxStages = MasterBusChain.maxStages
        bypassCount = Int32(min(c.bypass.count, maxStages))
        resetGenCount = Int32(min(c.resetGen.count, maxStages))
        withUnsafeMutableBytes(of: &bypass) { raw in
            let b = raw.bindMemory(to: Int32.self)
            for i in 0..<Int(bypassCount) { b[i] = c.bypass[i] ? 1 : 0 }
        }
        withUnsafeMutableBytes(of: &resetGen) { raw in
            let g = raw.bindMemory(to: UInt32.self)
            for i in 0..<Int(resetGenCount) { g[i] = c.resetGen[i] }
        }
        params = GDSPMasterParams(c.params)
    }
}
