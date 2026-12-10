import Foundation
import GroovyDSP

/// The C reverb config (FX to C++ item 3, ruling 3): every key the reverb
/// of `type` reads, as the dictionary's Double, a missing key replaced by
/// that type's Swift `?? default` (the `updateParams` of each
/// `ReverbEffect`), so C++ never sees "missing"; the C++ unit applies the
/// clamps and conversions. A key another type reads keeps its dict value
/// or 0 (that type ignores it). `rv_tone` is one field (Spring 0...1, Modal
/// Hz); `rv_modes` stays a Double, which C++ saturates where Swift's
/// `Int(_:)` would trap. `params == nil` publishes `hasParams = 0` (nothing
/// applied, as `ReverbConfig.params == nil`). Built off the audio thread
/// only (it reads a dictionary).
extension GDSPReverbParams {
    init(type: Int, params: [String: Double]?) {
        self.init()
        self.type = Int32(clamping: type)
        hasParams = params == nil ? 0 : 1
        let d = params ?? [:]
        let fallback: [String: Double]
        switch type {
        case 1:  // FDNReverb.updateParams
            fallback = ["rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5, "rv_damping": 0.4,
                        "rv_diffusion": 0.65, "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3]
        case 2:  // SpringReverb.updateParams
            fallback = ["rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3, "rv_tone": 0.55,
                        "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 0.35]
        case 3:  // DiffusionReverb.updateParams
            fallback = ["rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7, "rv_damping": 0.4,
                        "rv_mod": 0.2, "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 0.3]
        case 4:  // GranularReverb.updateParams
            fallback = ["rv_size": 1.5, "rv_density": 0.6, "rv_grain": 120, "rv_decay": 3.0,
                        "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 0.4]
        case 5:  // PlateReverb.updateParams
            fallback = ["rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35, "rv_diffusion": 0.75,
                        "rv_mod": 0.25, "rv_low_cut": 100, "rv_mix": 0.3]
        case 6:  // ModalReverb.updateParams
            fallback = ["rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200, "rv_modes": 0,
                        "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 0.3]
        default:
            fallback = [:]
        }
        func v(_ key: String) -> Double { d[key] ?? fallback[key] ?? 0 }
        mix = v("rv_mix")
        decay = v("rv_decay")
        size = v("rv_size")
        predelay = v("rv_predelay")
        damping = v("rv_damping")
        diffusion = v("rv_diffusion")
        lowCut = v("rv_low_cut")
        highCut = v("rv_high_cut")
        mod = v("rv_mod")
        density = v("rv_density")
        grain = v("rv_grain")
        pitch = v("rv_pitch")
        spread = v("rv_spread")
        drive = v("rv_drive")
        inharm = v("rv_inharm")
        tone = v("rv_tone")
        tension = v("rv_tension")
        bounce = v("rv_bounce")
        modes = v("rv_modes")
    }
}
