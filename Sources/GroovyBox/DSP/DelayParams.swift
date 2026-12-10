import Foundation
import GroovyDSP

/// The C delay config (FX to C++ item 2, ruling 3): every key the delay of
/// `type` reads, as the dictionary's Double, a missing key replaced by that
/// type's Swift `?? default` (the `updateParams` of each `DelayEffect`), so
/// C++ never sees "missing"; the C++ unit applies the clamps. `params ==
/// nil` publishes `hasParams = 0` (nothing applied, as `DelayConfig.params
/// == nil`). For Euclidean the struct carries the tap pattern of the clamped
/// steps / taps (`EuclideanDelay.layoutKey`), built here on the UI thread
/// (ruling 4). Built off the audio thread only (it allocates).
extension GDSPDelayParams {
    init(type: Int, params: [String: Double]?, bank: OpaquePointer? = nil) {
        self.init()
        self.type = Int32(clamping: type)
        hasParams = params == nil ? 0 : 1
        let d = params ?? [:]
        func v(_ key: String, _ fallback: Double) -> Double { d[key] ?? fallback }
        // Shared keys (each type's own default).
        mix = v("dl_mix", 0.5)
        sync = v("dl_sync", 0)
        div = v("dl_div", 5)
        bpm = v("dl_bpm", 120)
        switch type {
        case 1:  // EuclideanDelay.readParams
            feedback = v("dl_feedback", 0.4)
            time = v("dl_time", 60)
            steps = v("dl_steps", 16)
            taps = v("dl_taps", 5)
            decay = v("dl_decay", 0.75)
            filter = v("dl_filter", 6000)
        case 2:  // BBDDelay.updateParams
            feedback = v("dl_feedback", 0.5)
            time = v("dl_time", 200)
            chip = v("dl_chip", 0)
            drive = v("dl_drive", 1.0)
            tone = v("dl_tone", 0.5)
            lfoRate = v("dl_lfo_rate", 0)
            lfoDepth = v("dl_lfo_depth", 0)
        case 3:  // PerBandDelay.updateParams
            feedback = v("dl_feedback", 0.4)
            bands = v("dl_bands", 3)
            base = v("dl_base", 80)
            spread = v("dl_spread", 120)
            tilt = v("dl_tilt", 0.85)
            filter = v("dl_filter", 5000)
        case 4:  // PitchShiftDelay.updateParams
            feedback = v("dl_feedback", 0.5)
            time = v("dl_time", 200)
            shift = v("dl_shift", 0)
            grain = v("dl_grain", 60)
            filter = v("dl_filter", 12000)
        case 5:  // WaveguideDelay.updateParams (it never reads dl_feedback)
            freq = v("dl_freq", 440)
            preset = v("dl_preset", 1)
            loss = v("dl_loss", 0.93)
            impedance = v("dl_impedance", 2.0)
            drive = v("dl_drive", 1.0)
        default:
            break
        }
        if type == 1 {
            // `EuclideanDelay.layoutKey` without its trap: a NaN or huge
            // steps / taps (a corrupt preset) clamps here, where Swift's
            // `Int(_:)` would trap (C++ clamps the same way).
            let s = max(4, min(32, Self.saturatingInt(steps)))
            let t = max(1, min(16, Self.saturatingInt(taps)))
            let generated = EuclideanGenerator(k: t, n: s).generate()
            withUnsafeMutableBytes(of: &pattern) { raw in
                for i in 0..<min(raw.count, generated.count) { raw[i] = generated[i] ? 1 : 0 }
            }
            patternSteps = Int32(s)
            patternTaps = Int32(t)
        }
        self.bank = bank
    }

    /// Swift `Int(x)` where it is defined; NaN gives 0, out-of-range values
    /// saturate (gdsp::swiftInt).
    static func saturatingInt(_ x: Double) -> Int {
        if x.isNaN { return 0 }
        if x >= 9.223372036854775807e18 { return Int.max }
        if x <= -9.223372036854775808e18 { return Int.min }
        return Int(x)
    }
}
