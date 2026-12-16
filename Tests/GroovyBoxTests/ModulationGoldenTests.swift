import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Bit-identical guard for the LFO-all-targets migration, on the C++ units:
/// each unit given an all-zero modulation row every block must render
/// bit for bit like the same unit given a NULL row (no modulation), and
/// both must match the fingerprint captured from the pre-migration code.
/// The rows go straight to `gdsp_*_modulate` (the adapters map an
/// all-zero row to NULL). See the plan's "golden procedure". Never edit
/// an `expected` value to make a failing case pass after the effect
/// changed -- that hides a regression.
@Suite("Modulation golden")
struct ModulationGoldenTests {

    struct Case: Sendable, CustomTestStringConvertible {
        let name: String
        let make: @Sendable () -> CppDelay
        let params: [String: Double]
        let expected: UInt64
        var testDescription: String { name }
    }

    static let delayCases: [Case] = [
        Case(name: "euclid-default", make: { CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: 44100) },
             params: ["dl_steps": 16, "dl_taps": 5, "dl_time": 60, "dl_feedback": 0.4,
                      "dl_decay": 0.75, "dl_filter": 6000, "dl_mix": 0.5], expected: 263970395410638759),
        Case(name: "euclid-wide", make: { CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: 44100) },
             params: ["dl_steps": 8, "dl_taps": 3, "dl_time": 180, "dl_feedback": 0.8,
                      "dl_decay": 0.95, "dl_filter": 2000, "dl_mix": 1], expected: 10029899044008643821),
        Case(name: "bbd-default", make: { CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100) },
             params: ["dl_time": 200, "dl_feedback": 0.5, "dl_drive": 1.2, "dl_tone": 0.5,
                      "dl_lfo_rate": 0, "dl_lfo_depth": 0, "dl_chip": 0, "dl_mix": 0.5], expected: 7098218179111709310),
        Case(name: "bbd-pt2399-lfo", make: { CppDelay(type: Int(GDSP_DELAY_BBD), sampleRate: 44100) },
             params: ["dl_time": 600, "dl_feedback": 0.85, "dl_drive": 2.5, "dl_tone": 0.2,
                      "dl_lfo_rate": 3, "dl_lfo_depth": 0.3, "dl_chip": 3, "dl_mix": 0.8], expected: 4814359090114684714),
        Case(name: "pitch-default", make: { CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100) },
             params: ["dl_time": 200, "dl_shift": 7, "dl_feedback": 0.5, "dl_grain": 60,
                      "dl_filter": 12000, "dl_mix": 0.5], expected: 1574794191570557349),
        Case(name: "pitch-down", make: { CppDelay(type: Int(GDSP_DELAY_PITCH), sampleRate: 44100) },
             params: ["dl_time": 900, "dl_shift": -12, "dl_feedback": 0.8, "dl_grain": 110,
                      "dl_filter": 3000, "dl_mix": 1], expected: 17377122714950576071),
        Case(name: "perband-default", make: { CppDelay(type: Int(GDSP_DELAY_PERBAND), sampleRate: 44100) },
             params: ["dl_bands": 3, "dl_base": 80, "dl_spread": 120, "dl_feedback": 0.4,
                      "dl_tilt": 0.85, "dl_filter": 6000, "dl_mix": 0.5], expected: 2625860577099408175),
        Case(name: "perband-4", make: { CppDelay(type: Int(GDSP_DELAY_PERBAND), sampleRate: 44100) },
             params: ["dl_bands": 4, "dl_base": 300, "dl_spread": 400, "dl_feedback": 0.8,
                      "dl_tilt": 1.3, "dl_filter": 1500, "dl_mix": 1], expected: 7994244300140292681),
        Case(name: "waveguide-default", make: { CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100) },
             params: ["dl_freq": 440, "dl_preset": 1, "dl_loss": 0.93, "dl_impedance": 2,
                      "dl_drive": 1.2, "dl_mix": 0.5], expected: 12595346148216215624),
        Case(name: "waveguide-metal", make: { CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100) },
             params: ["dl_freq": 90, "dl_preset": 2, "dl_loss": 0.995, "dl_impedance": 3.5,
                      "dl_drive": 2.8, "dl_mix": 1], expected: 16582888229733607305),
    ]

    /// Renders `signal` block by block (512 frames), handing the unit
    /// `modulate(row)` before every block: an all-zero row when `zeroRow`,
    /// else NULL. Returns the left channel.
    static func render(_ signal: [Float], zeroRow: Bool,
                       modulate: (UnsafePointer<Double>?) -> Void,
                       process: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int32) -> Void) -> [Float] {
        let row = UnsafeMutablePointer<Double>.allocate(capacity: ModTarget.count)
        row.initialize(repeating: 0, count: ModTarget.count)
        defer { row.deallocate() }
        var out = [Float](repeating: 0, count: signal.count)
        var pos = 0
        while pos < signal.count {
            let end = min(pos + 512, signal.count)
            var l = Array(signal[pos..<end]); var r = l
            modulate(zeroRow ? UnsafePointer(row) : nil)
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    process(lp.baseAddress!, rp.baseAddress!, Int32(end - pos))
                }
            }
            out.replaceSubrange(pos..<end, with: l)
            pos = end
        }
        return out
    }

    static func renderDelay(_ c: Case, zeroRow: Bool) -> [Float] {
        let e = c.make()
        e.updateParams(c.params)
        return render(goldenProbeSignal(), zeroRow: zeroRow,
                      modulate: { gdsp_delay_modulate(e.handle, $0) },
                      process: { gdsp_delay_process(e.handle, $0, $1, $2) })
    }

    static func renderReverb(_ c: RvCase, zeroRow: Bool) -> [Float] {
        let e = c.make()
        e.updateParams(c.params)
        return render(goldenProbeSignal(), zeroRow: zeroRow,
                      modulate: { gdsp_reverb_modulate(e.handle, $0) },
                      process: { gdsp_reverb_process(e.handle, $0, $1, $2) })
    }

    @Test("delay: zero offsets equal a NULL row, bit-identical to pre-migration", arguments: delayCases)
    func delayGolden(_ c: Case) {
        let zero = Self.renderDelay(c, zeroRow: true)
        let none = Self.renderDelay(c, zeroRow: false)
        let fp = fingerprint(zero)
        #expect(fp == c.expected, "\(c.name): actual fingerprint \(fp)")
        #expect(fingerprint(none) == fp, "\(c.name): an all-zero row differs from a NULL row")
    }

    struct RvCase: Sendable, CustomTestStringConvertible {
        let name: String
        let make: @Sendable () -> CppReverb
        let params: [String: Double]
        let expected: UInt64
        var testDescription: String { name }
    }

    static let reverbCases: [RvCase] = [
        RvCase(name: "fdn-default", make: { CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100) },
               params: ["rv_size": 1, "rv_predelay": 12, "rv_decay": 2.5, "rv_damping": 0.4,
                        "rv_diffusion": 0.65, "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3], expected: 8353363291460456185),
        RvCase(name: "fdn-big", make: { CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100) },
               params: ["rv_size": 2.7, "rv_predelay": 80, "rv_decay": 12, "rv_damping": 0.1,
                        "rv_diffusion": 0.9, "rv_low_cut": 300, "rv_high_cut": 3000, "rv_mix": 1], expected: 760602861510713254),
        RvCase(name: "diffusion-default", make: { CppReverb(type: Int(GDSP_REVERB_DIFFUSION), sampleRate: 44100) },
               params: ["rv_size": 1, "rv_decay": 2.5, "rv_diffusion": 0.65, "rv_damping": 0.4,
                        "rv_mod": 0.2, "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3], expected: 15513700146272437634),
        // diffusion-mod re-pinned in portable libm follow-up Task 4 (reverb per-block exps).
        RvCase(name: "diffusion-mod", make: { CppReverb(type: Int(GDSP_REVERB_DIFFUSION), sampleRate: 44100) },
               params: ["rv_size": 1.8, "rv_decay": 6, "rv_diffusion": 1, "rv_damping": 0.8,
                        "rv_mod": 1, "rv_low_cut": 200, "rv_high_cut": 15000, "rv_mix": 1], expected: 4297823118093357422),
        RvCase(name: "plate-default", make: { CppReverb(type: Int(GDSP_REVERB_PLATE), sampleRate: 44100) },
               params: ["rv_size": 1, "rv_decay": 2.5, "rv_damping": 0.4, "rv_diffusion": 0.65,
                        "rv_mod": 0.2, "rv_low_cut": 80, "rv_mix": 0.3], expected: 7808501840869135983),
        RvCase(name: "plate-small", make: { CppReverb(type: Int(GDSP_REVERB_PLATE), sampleRate: 44100) },
               params: ["rv_size": 0.35, "rv_decay": 0.6, "rv_damping": 0.9, "rv_diffusion": 0.2,
                        "rv_mod": 0.9, "rv_low_cut": 450, "rv_mix": 1], expected: 16831283524257114931),
        RvCase(name: "spring-default", make: { CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100) },
               params: ["rv_tension": 0.5, "rv_decay": 2.5, "rv_bounce": 0.3, "rv_tone": 0.55,
                        "rv_damping": 0.4, "rv_drive": 1.2, "rv_mix": 0.3], expected: 16565828894599460243),
        RvCase(name: "spring-tight", make: { CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100) },
               params: ["rv_tension": 0.95, "rv_decay": 6, "rv_bounce": 0.9, "rv_tone": 0.1,
                        "rv_damping": 0.1, "rv_drive": 2.7, "rv_mix": 1], expected: 2827188984946217293),
        RvCase(name: "granular-default", make: { CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100) },
               params: ["rv_size": 1, "rv_density": 0.6, "rv_grain": 120, "rv_decay": 2.5,
                        "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 0.3], expected: 763006728843947808),
        RvCase(name: "modal-default", make: { CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100) },
               params: ["rv_decay": 2.5, "rv_damping": 0.4, "rv_tone": 0.55, "rv_modes": 0,
                        "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 0.3], expected: 3244104915186147160),
        RvCase(name: "modal-cymbal", make: { CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100) },
               params: ["rv_decay": 7, "rv_damping": 0.1, "rv_tone": 900, "rv_modes": 3,
                        "rv_inharm": 0.9, "rv_drive": 2.5, "rv_mix": 1], expected: 6556066647233184484),
    ]

    @Test("reverb: zero offsets equal a NULL row, bit-identical to pre-migration", arguments: reverbCases)
    func reverbGolden(_ c: RvCase) {
        let zero = Self.renderReverb(c, zeroRow: true)
        let none = Self.renderReverb(c, zeroRow: false)
        let fp = fingerprint(zero)
        #expect(fp == c.expected, "\(c.name): actual fingerprint \(fp)")
        #expect(fingerprint(none) == fp, "\(c.name): an all-zero row differs from a NULL row")
    }
}
