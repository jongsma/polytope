import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Per-engine streamed identity guard (v0.9 clean-ups, Task 1). Each case
/// renders three hits through the real voice pool (`StreamingVoices`) on
/// track 0, with a synth offset row on every target slot from block 45 on,
/// and hashes the left channel bit for bit. Recorded on the code before the
/// clean-ups and re-recorded once on purpose, in 054899aa (per-hit noise);
/// they pin the render from there on, so a CPU trim or refactor that is not bit-identical (also
/// under modulation, on either side of a branch, on the envelope sub-block
/// path or on a drifted stem-B hit) turns its case red. A deliberate sound
/// change must re-record the hashes (run the suite, copy the reported
/// values) after checking the new render is audible. The hashes depend on
/// the platform libm, so an OS or toolchain update can move them with no
/// code change.
@Suite("Streamed identity guard")
struct StreamedIdentityGuardTests {
    struct GuardCase: Sendable, CustomStringConvertible {
        let name: String
        let engine: String
        let params: [String: Double]
        /// Fixed normalised offsets added to the modulation row (by slot key).
        let offsets: [String: Double]
        /// Timbre drift of the setup (stem B uses the drifted params).
        var drift: Float = 0
        /// The block-30 hit plays as stem B (`stemB: 1`, `panRole: 1`).
        var stemBAt30 = false
        /// ENV 1 (triggered by track 0) routed to this slot key at 0.5.
        var envSlot: String? = nil

        init(name: String, engine: String, params: [String: Double] = [:], offsets: [String: Double] = [:],
             drift: Float = 0, stemBAt30: Bool = false, envSlot: String? = nil) {
            self.name = name
            self.engine = engine
            self.params = params
            self.offsets = offsets
            self.drift = drift
            self.stemBAt30 = stemBAt30
            self.envSlot = envSlot
        }

        var description: String { name }
    }

    static func engine(named name: String) -> any SynthEngine {
        guard let e = SynthEngines.named(name) else { fatalError("unknown engine \(name)") }
        return e
    }

    static let cases: [GuardCase] = {
        var list = StreamedEngines.registry.map { GuardCase(name: $0.name, engine: $0.name) }
        let scanned = ScannedEngine().defaultParams
        let modal = ModalEngine()
        list += [
            GuardCase(name: "MetallicPartials plate off", engine: "MetallicPartials",
                      params: ["plate_shimmer": 0]),
            GuardCase(name: "MetallicPartials plate crossing", engine: "MetallicPartials",
                      params: ["plate_shimmer": 0], offsets: ["plate_shimmer": 0.6]),
            GuardCase(name: "KarplusStrong bend 0", engine: "KarplusStrong", params: ["ks_bend": 0]),
            GuardCase(name: "KarplusStrong drive 0", engine: "KarplusStrong", params: ["ks_loop_drive": 0]),
            GuardCase(name: "Scanned nonlin 0", engine: "Scanned",
                      params: scanned.merging(["sc_masses": 128, "sc_nonlin": 0]) { $1 }),
            GuardCase(name: "Scanned nonlin 0.3", engine: "Scanned",
                      params: scanned.merging(["sc_masses": 128, "sc_nonlin": 0.3]) { $1 }),
            GuardCase(name: "VOSIM bright 0", engine: "VOSIM", params: ["vo_brightness": 0]),
            GuardCase(name: "Modal long strike", engine: "Modal",
                      params: ["strike_decay": modal.paramRanges["strike_decay"]!.upperBound]),
            GuardCase(name: "MetallicPartials ENV", engine: "MetallicPartials", envSlot: "plate_shimmer"),
            GuardCase(name: "Modal ENV", engine: "Modal", envSlot: "strike_decay"),
            GuardCase(name: "KarplusStrong ENV", engine: "KarplusStrong", envSlot: "ks_loop_drive"),
            GuardCase(name: "Scanned ENV", engine: "Scanned", envSlot: "sc_nonlin"),
            GuardCase(name: "FM2Op ENV", engine: "FM2Op", envSlot: "fm_hp"),
            GuardCase(name: "FM4Op ENV", engine: "FM4Op", envSlot: "fm_hp"),
            GuardCase(name: "PhaseDist ENV", engine: "PhaseDist", envSlot: "pd_hp"),
            GuardCase(name: "Waveguide drift stem B", engine: "Waveguide", drift: 0.15, stemBAt30: true),
        ]
        return list
    }()

    static let blocks = 90
    static let frames = 512
    /// (block, offset, tonal note index) of the three hits.
    static let hits: [(block: Int, offset: Int, note: Int)] = [(0, 0, 7), (30, 100, 14), (60, 300, 3)]
    static let modStart = 45

    /// Track 0 left channel, all blocks concatenated.
    static func render(_ c: GuardCase) -> [Float] {
        let engine = engine(named: c.engine)
        let kind = engine.streamKind
        let tonal = gdsp_engine_is_tonal(kind) != 0
        let voices = StreamingVoices(sampleRate: Const.sampleRate)
        let setup = StreamedEngines.setup(engine: engine, params: engine.defaultParams.merging(c.params) { $1 },
                                          drift: c.drift, trackName: "kick")
        voices.publish(track: 0, setup: setup)

        let keys = StreamedEngines.slotKeys(for: engine) ?? []
        if let envKey = c.envSlot {
            guard let slot = keys.firstIndex(of: envKey), gdsp_slot_is_target(kind, Int32(slot)) != 0 else {
                fatalError("\(c.name): \(envKey) is not a target slot")
            }
            var cfg = StreamingVoices.offConfig
            cfg.trigger = 0
            cfg.attackMs = 0; cfg.decayMs = 200; cfg.sustain = 0; cfg.releaseMs = 100
            cfg.gateSteps = 1; cfg.curve = 0
            cfg.routeCount = 1
            cfg.routes.0 = GDSPEnvRoute(dest: Int32(GDSP_ENV_DEST_SYNTH), track: 0, slot: Int32(slot),
                                        engine: kind, amount: 0.5)
            voices.publishEnvelopes([cfg])
        }

        let stride = Int(GDSP_SYNTH_SLOTS)
        var row = [Double](repeating: 0, count: stride * Int(GDSP_MAX_TRACKS))
        let tags = [Int32](repeating: kind, count: Int(GDSP_MAX_TRACKS))
        let targets = keys.indices.filter { gdsp_slot_is_target(kind, Int32($0)) != 0 }
        let stepSamples = 5512
        var out: [Float] = []
        out.reserveCapacity(blocks * frames)
        for b in 0..<blocks {
            voices.beginBlock()
            for hit in hits where hit.block == b {
                let stemB = c.stemBAt30 && b == 30
                voices.addTrigger(track: 0, offset: hit.offset, noteIndex: tonal ? hit.note : -1,
                                  velocity: 1, gain: 1, pan: 0,
                                  panRole: stemB ? 1 : 0, stemB: stemB ? 1 : 0)
                if c.envSlot != nil {
                    voices.addEnvTrigger(track: 0, step: 0, offset: hit.offset, velocity: 1, stepSamples: stepSamples,
                                         pattern: 0)
                }
            }
            if b >= modStart {
                for s in targets {
                    var v = 0.3 * sin(2 * Double.pi * Double(b - modStart) / 20 + Double(s))
                    v += c.offsets[keys[s]] ?? 0
                    row[s] = v
                }
                row.withUnsafeBufferPointer { rp in
                    tags.withUnsafeBufferPointer { tp in
                        voices.render(frames: frames, synthOffsets: rp.baseAddress, offsetStride: stride,
                                      offsetEngines: tp.baseAddress, ramps: [])
                    }
                }
            } else {
                voices.render(frames: frames, synthOffsets: nil, offsetStride: stride,
                              offsetEngines: nil, ramps: [])
            }
            out += UnsafeBufferPointer(start: voices.output(track: 0, channel: 0), count: frames)
        }
        return out
    }

    static let expected: [String: UInt64] = [
        "DualOscNoise": 0x0b5e_a013_6964_3701,
        "FM2Op ENV": 0xfe11_ac7a_c318_38da,
        "FM2Op": 0x0146_facd_e103_fca3,
        "FM4Op ENV": 0xb197_26b0_9b7b_5c34,
        "FM4Op": 0x3bd4_df0f_0d7d_ee87,
        "KarplusStrong bend 0": 0x8f86_51c7_5e4f_6522,
        "KarplusStrong drive 0": 0x1f18_b3dc_f7ef_8eff,
        "KarplusStrong ENV": 0x0c3f_8c56_7869_0a19,
        "KarplusStrong": 0xa65f_468c_e5a4_5b75,
        "LayeredTransient": 0xe200_4df5_0d6f_33e1,  // Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
        "MetallicPartials ENV": 0x55f6_0645_6b41_4f5a,
        "MetallicPartials plate crossing": 0x8ad9_745b_26bb_84cf,
        "MetallicPartials plate off": 0xca66_5f6a_a880_369f,
        "MetallicPartials": 0x4ccf_0651_bd71_f676,
        "Modal ENV": 0x710e_8d39_1a1e_6163,
        "Modal long strike": 0x4800_16b5_e9e6_7472,
        "Modal": 0xb7b1_b6a1_2e05_fde1,
        "PhaseDist ENV": 0x4177_539c_1d0c_081b,
        "PhaseDist": 0xecf7_eb17_3b84_990a,
        "PitchSweepDrum": 0xc686_eef1_a104_c857,
        "Pulsar": 0x0674_8876_683f_b1c2,
        "QuindarTone": 0xbc10_10bf_dc4e_e08c,
        "Scanned ENV": 0x844d_ae21_6cfd_434c,
        "Scanned nonlin 0.3": 0xe0c9_a5c9_dfaa_4c42,
        "Scanned nonlin 0": 0xa0f5_e03f_10c0_ccda,
        "Scanned": 0x4fe8_7319_ded3_0bc7,
        "Stochastic": 0xd5f1_7cff_4775_f71a,
        "VOSIM bright 0": 0xf233_98b6_8038_d032,
        "VOSIM": 0x2c84_7ef5_761b_0837,
        "Waveguide drift stem B": 0x0f00_9bbb_7d5e_de84,
        "Waveguide": 0x98a7_2a83_c064_c1b1,
    ]

    @Test("every case renders bit-identically to the recorded hash", arguments: Self.cases)
    func guardCase(_ c: GuardCase) {
        let x = Self.render(c)
        let peak = x.map(abs).max() ?? 0
        #expect(peak > 1e-3, "\(c.name): silent render (peak \(peak))")
        let h = fingerprint(x)
        #expect(h == Self.expected[c.name], "\(c.name): got 0x\(String(h, radix: 16))")
    }

    @Test("the case list covers every streamed engine")
    func coversRegistry() {
        let names = Set(Self.cases.map(\.engine))
        for e in StreamedEngines.registry { #expect(names.contains(e.name), "\(e.name)") }
        #expect(Set(Self.cases.map(\.name)).count == Self.cases.count, "case names are unique")
    }
}
