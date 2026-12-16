import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Release fidelity tripwire (FX to C++ item 3 review): every fixture
/// suite in GroovyBoxTests runs in debug, and the shipped build may
/// compile the C++ differently (vectorised loops, libcall rewrites). This
/// target builds with `-c release` and checks the release C++ units at
/// 44.1, 48 and 96 kHz against their release fixtures (the `release-*`
/// families, recorded while the release Swift reference still existed and
/// matched them bit for bit). Gated like the benchmark: runs only with
/// GROOVY_BENCH=1, in the release benchmark step (`GROOVY_BENCH=1 swift
/// test -c release -Xswiftc -enable-testing --filter
/// "StreamingBenchmark|ReleaseFidelity"`). It drives each unit's update /
/// modulate / process (no lane or send gate; those are proven in debug)
/// and takes its audibility peak from the left channel. The unmodulated
/// cases sweep params; the modulated cases (Modal and Spring, where the
/// sin / cos sites are, portable since post-migration clean-up B: Modal's bank rebuild under a TONE / INHARM
/// offset, through its 32-sample bank ramp on blocks that are not a
/// multiple of 32, and Spring's BOUNCE rotation) drive a non-zero offset
/// row through `gdsp_reverb_modulate`, and prove the offsets changed the
/// output against an unmodulated C++ unit.
@Suite("Release fidelity", .serialized)
struct ReleaseFidelityTests {
    struct LCG {
        var s: UInt64
        /// Seeded, signed, in -0.5...0.5.
        mutating func next() -> Float {
            s = s &* 6364136223846793005 &+ 1442695040888963407
            return Float(Int32(truncatingIfNeeded: s >> 32)) / Float(Int32.max) * 0.5
        }
        mutating func unit() -> Double { Double(abs(next()) * 2) }
    }

    static func run(type: Int, sr: Int, blocks: Int, frames: Int, fixture: String? = nil,
                    params: (Int, inout LCG) -> [String: Double]) -> Result {
        runModulated(type: type, sr: sr, blocks: blocks, frames: frames, params: { b, g in params(b, &g) },
                     mod: nil, fixture: fixture)
    }

    struct Result: CustomStringConvertible {
        var blocks = 0
        var peak: Float = 0
        /// Samples where the modulated C++ output differs from an
        /// unmodulated C++ unit (0 without `mod`).
        var modChanged = 0
        /// The C++ render and how it was made, when it was fixtured.
        var cpp: Signal = ([], [])
        var made: FixtureMade?
        var description: String {
            "(\(blocks) blocks, peak \(peak)) modChanged \(modChanged)"
        }
    }

    /// Per block: `params` (nil: no update), then the `mod` offsets (nil
    /// closure: no modulation at all), then process.
    static func runModulated(type: Int, sr: Int, blocks: Int, frames: Int,
                             params: (Int, inout LCG) -> [String: Double]?,
                             mod: ((Int, inout LCG) -> [ModTarget: Double])?, fixture: String? = nil,
                             store: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) -> Result {
        let cu = gdsp_reverb_create(Int32(type), Int32(sr))!
        // The unmodulated twin: same params and input, no offsets.
        let plain = gdsp_reverb_create(Int32(type), Int32(sr))!
        defer { gdsp_reverb_destroy(cu); gdsp_reverb_destroy(plain) }
        let row = UnsafeMutablePointer<Double>.allocate(capacity: ModTarget.count)
        defer { row.deallocate() }
        var rng = LCG(s: UInt64(type) * 77 + UInt64(sr))
        var prng = LCG(s: 0xABCDEF + UInt64(type))
        var mrng = LCG(s: 0x5EED + UInt64(type) * 31 + UInt64(sr))
        var res = Result(blocks: blocks)
        var l = [Float](repeating: 0, count: frames), r = l
        var cl = l, cr = l, pl = l, pr = l
        let schedule = ReleaseSchedule()
        var fed: Signal = ([], [])
        for b in 0..<blocks {
            var applied: [String: Double]?
            var offsets: [ModTarget: Double] = [:]
            if let p = params(b, &prng) {
                applied = p
                var cp = GDSPReverbParams(type: type, params: p)
                gdsp_reverb_update(cu, &cp)
                gdsp_reverb_update(plain, &cp)
            }
            if let mod {
                row.initialize(repeating: 0, count: ModTarget.count)
                offsets = mod(b, &mrng)
                for (t, v) in offsets { row[t.index] = v }
                gdsp_reverb_modulate(cu, row)
                gdsp_reverb_modulate(plain, nil)
            }
            for i in 0..<frames {
                // bursts: input for 3 of 4 blocks
                let on: Float = b % 4 == 3 ? 0 : 1
                l[i] = rng.next() * on; r[i] = rng.next() * on
            }
            cl = l; cr = r; pl = l; pr = r
            if fixture != nil {
                schedule.block(frames, params: applied, mod: offsets, flags: mod == nil ? "" : "modulate")
                fed.l += l; fed.r += r
            }
            cl.withUnsafeMutableBufferPointer { a in cr.withUnsafeMutableBufferPointer { c in
                gdsp_reverb_process(cu, a.baseAddress, c.baseAddress, Int32(frames)) } }
            if mod != nil {
                pl.withUnsafeMutableBufferPointer { a in pr.withUnsafeMutableBufferPointer { c in
                    gdsp_reverb_process(plain, a.baseAddress, c.baseAddress, Int32(frames)) } }
            }
            for i in 0..<frames {
                res.peak = max(res.peak, abs(cl[i]))
                if mod != nil, cl[i].bitPattern != pl[i].bitPattern || cr[i].bitPattern != pr[i].bitPattern {
                    res.modChanged += 1
                }
            }
            if fixture != nil {
                res.cpp.l += cl; res.cpp.r += cr
            }
        }
        if let fixture {
            let made = releaseMade(unit: "reverb", type: type, sr: sr, schedule: schedule, input: fed,
                                   notes: fixture)
            res.made = made
            if store {
                releaseFixture("release-reverb", fixture, cpp: res.cpp, made: made, input: fed,
                               sourceLocation: sourceLocation)
            }
        }
        return res
    }

    @Test("release reverbs against their fixtures", arguments: [44100, 48000, 96000])
    func reverbs(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        // Modal: every integer tone 20...4000, presets cycling, inharm / decay / damping / drive random.
        let modal = Self.run(type: 6, sr: sr, blocks: 3981 * 5, frames: 64, fixture: "reverbs/\(sr)/Modal") { b, g in
            ["rv_tone": Double(20 + b / 5), "rv_modes": Double(b % 5), "rv_inharm": g.unit(),
             "rv_decay": 0.3 + g.unit() * 9.7, "rv_damping": g.unit(), "rv_drive": 0.5 + g.unit() * 2.5, "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Modal: \(modal)")
        #expect(modal.peak > 0.01)
        let spring = Self.run(type: 2, sr: sr, blocks: 4004, frames: 128, fixture: "reverbs/\(sr)/Spring") { b, g in
            ["rv_bounce": Double(b % 1001) / 1000, "rv_tension": 0.1 + g.unit() * 0.8, "rv_drive": 0.5 + g.unit() * 2.5,
             "rv_decay": 0.5 + g.unit() * 5, "rv_tone": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Spring: \(spring)")
        #expect(spring.peak > 0.01)
        let plate = Self.run(type: 5, sr: sr, blocks: 3000, frames: 128, fixture: "reverbs/\(sr)/Plate") { b, g in
            ["rv_size": 0.3 + g.unit() * 1.7, "rv_mod": g.unit(), "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_low_cut": 20 + g.unit() * 480, "rv_diffusion": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Plate: \(plate)")
        #expect(plate.peak > 0.01)
        let gran = Self.run(type: 4, sr: sr, blocks: 3000, frames: 128, fixture: "reverbs/\(sr)/Granular") { b, g in
            ["rv_pitch": -12 + g.unit() * 24, "rv_size": 0.3 + g.unit() * 1.7, "rv_decay": 0.3 + g.unit() * 9,
             "rv_density": g.unit(), "rv_spread": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Granular: \(gran)")
        #expect(gran.peak > 0.01)
        let fdn = Self.run(type: 1, sr: sr, blocks: 3000, frames: 128, fixture: "reverbs/\(sr)/FDN") { b, g in
            ["rv_size": 0.3 + g.unit() * 2.5, "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_predelay": g.unit() * 100, "rv_low_cut": 20 + g.unit() * 480, "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) FDN: \(fdn)")
        #expect(fdn.peak > 0.01)
        let diff = Self.run(type: 3, sr: sr, blocks: 3000, frames: 128, fixture: "reverbs/\(sr)/Diffusion") { b, g in
            ["rv_size": 0.3 + g.unit() * 1.7, "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_mod": g.unit(), "rv_diffusion": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Diffusion: \(diff)")
        #expect(diff.peak > 0.01)
    }

    /// Offsets in -0.8...0.8 on `targets` for three blocks of four, all 0
    /// on the fourth (back to rest), a fresh random draw per block.
    static func offsets(_ targets: [ModTarget], _ b: Int, _ g: inout LCG) -> [ModTarget: Double] {
        var m: [ModTarget: Double] = [:]
        for t in targets {
            let v = Double(g.next()) * 1.6
            if b % 4 != 2 { m[t] = v }
        }
        return m
    }

    @Test("release reverbs under modulation against their fixtures", arguments: [44100, 48000, 96000])
    func modulated(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        // Modal: blocks of 100 (not a multiple of 32, so the 32-sample bank
        // ramp straddles block edges), base params redrawn every 40 blocks
        // over every preset, every Modal target modulated.
        let modalTargets: [ModTarget] = [.rvTone, .rvInharm, .rvDecay, .rvDamping, .rvDrive, .rvMix]
        for frames in [100, 33] {
            let modal = Self.runModulated(type: 6, sr: sr, blocks: 4000, frames: frames, params: { b, g in
                guard b % 40 == 0 else { return nil }
                return ["rv_tone": 20 + g.unit() * 3980, "rv_modes": Double((b / 40) % 5), "rv_inharm": g.unit(),
                        "rv_decay": 0.3 + g.unit() * 9.7, "rv_damping": g.unit(), "rv_drive": 0.5 + g.unit() * 2.5,
                        "rv_mix": 0.5 + g.unit() * 0.5]
            }, mod: { b, g in Self.offsets(modalTargets, b, &g) }, fixture: "modulated/\(sr)/Modal blocks \(frames)")
            print("RELEASE FIDELITY sr \(sr) Modal modulated, blocks of \(frames): \(modal)")
            #expect(modal.peak > 0.01 && modal.modChanged > 0)
        }
        // Modal TONE / INHARM alone (the bank rebuild's sin(w0) sites), so
        // modChanged cannot come from the MIX or DRIVE offsets.
        let bank = Self.runModulated(type: 6, sr: sr, blocks: 4000, frames: 100, params: { b, g in
            guard b % 40 == 0 else { return nil }
            return ["rv_tone": 20 + g.unit() * 3980, "rv_modes": Double((b / 40) % 5), "rv_inharm": g.unit(),
                    "rv_decay": 0.3 + g.unit() * 9.7, "rv_mix": 1]
        }, mod: { b, g in Self.offsets([.rvTone, .rvInharm], b, &g) }, fixture: "modulated/\(sr)/Modal TONE INHARM")
        print("RELEASE FIDELITY sr \(sr) Modal TONE / INHARM modulated: \(bank)")
        #expect(bank.peak > 0.01 && bank.modChanged > 0)
        // Spring: BOUNCE offsets over the whole base sweep, plus every
        // other Spring target.
        let springTargets: [ModTarget] = [.rvBounce, .rvTension, .rvDecay, .rvTone, .rvDrive, .rvDamping, .rvMix]
        let spring = Self.runModulated(type: 2, sr: sr, blocks: 4000, frames: 128, params: { b, g in
            guard b % 40 == 0 else { return nil }
            return ["rv_bounce": g.unit(), "rv_tension": 0.1 + g.unit() * 0.8, "rv_drive": 0.5 + g.unit() * 2.5,
                    "rv_decay": 0.5 + g.unit() * 5, "rv_tone": g.unit(), "rv_damping": g.unit(),
                    "rv_mix": 0.5 + g.unit() * 0.5]
        }, mod: { b, g in Self.offsets(springTargets, b, &g) }, fixture: "modulated/\(sr)/Spring")
        print("RELEASE FIDELITY sr \(sr) Spring modulated: \(spring)")
        #expect(spring.peak > 0.01 && spring.modChanged > 0)
        // Spring BOUNCE alone, a fine offset sweep on a mid base.
        let bounce = Self.runModulated(type: 2, sr: sr, blocks: 2002, frames: 128, params: { b, _ in
            b == 0 ? ["rv_bounce": 0.5, "rv_mix": 1] : nil
        }, mod: { b, _ in [.rvBounce: Double(b % 1001) / 500 - 1] }, fixture: "modulated/\(sr)/Spring BOUNCE")
        print("RELEASE FIDELITY sr \(sr) Spring BOUNCE modulated: \(bounce)")
        #expect(bounce.peak > 0.01 && bounce.modChanged > 0)
    }

    @Test("release Per-Band delay against its fixtures", arguments: [44100, 48000, 96000])
    func perBand(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        for bands in 2...4 {
            let p: [String: Double] = ["dl_bands": Double(bands), "dl_mix": 1, "dl_feedback": 0.6]
            let cu = gdsp_delay_create(3, Int32(sr))!
            let bank = gdsp_delay_bank_create(Int32(bands), Int32(sr))!
            defer { gdsp_delay_destroy(cu); gdsp_delay_bank_destroy(bank) }
            var cp = GDSPDelayParams(type: 3, params: p, bank: bank)
            gdsp_delay_update(cu, &cp)
            var rng = LCG(s: 99)
            var peak: Float = 0
            let frames = 256
            var l = [Float](repeating: 0, count: frames), r = l
            let schedule = ReleaseSchedule()
            var fed: Signal = ([], []), cpp: Signal = ([], [])
            for k in 0..<400 {
                for i in 0..<frames { l[i] = rng.next(); r[i] = rng.next() }
                schedule.block(frames, params: k == 0 ? p : nil)
                fed.l += l; fed.r += r
                var cl = l, cr = r
                cl.withUnsafeMutableBufferPointer { a in cr.withUnsafeMutableBufferPointer { c in
                    gdsp_delay_process(cu, a.baseAddress, c.baseAddress, Int32(frames)) } }
                for i in 0..<frames { peak = max(peak, abs(cl[i])) }
                cpp.l += cl; cpp.r += cr
            }
            print("RELEASE FIDELITY sr \(sr) PerBand \(bands): peak \(peak)")
            #expect(peak > 0.01)
            let key = "perBand/\(sr)/bands \(bands)"
            Self.releaseFixture("release-perband", key, cpp: cpp,
                                made: Self.releaseMade(unit: "delay", type: 3, sr: sr, schedule: schedule, input: fed,
                                                       notes: key),
                                input: fed)
        }
    }
}

// MARK: - The master bus (FX to C++ item 4, Task 15)

/// The master stages, the full chain and pass 4 in the release build:
/// every one-stage C++ unit, the six-stage C++ bus (and through
/// `processPass4`, with the master lane, the soft clip and the peaks), and
/// the portable tanh, whose soft-clip loops are vectorised here, each
/// against its release fixture; every case asserts it engaged.
extension ReleaseFidelityTests {
    typealias Signal = (l: [Float], r: [Float])

    static let masterStageNames: [(type: Int32, name: String)] = [
        (Int32(GDSP_MASTER_COMPRESSOR), "Compressor"), (Int32(GDSP_MASTER_TAPE), "Tape"),
        (Int32(GDSP_MASTER_TRANSFORMER), "Transformer"), (Int32(GDSP_MASTER_VALVE), "Valve"),
        (Int32(GDSP_MASTER_CONSOLE), "Console"), (Int32(GDSP_MASTER_LIMITER), "Limiter"),
    ]

    /// Each key's range (GroovyPreset's, the Swift clamps; as
    /// `MasterFixtureTests.*Ends`, which this target cannot import).
    static let masterRanges: [Int32: [(String, Double, Double)]] = [
        Int32(GDSP_MASTER_COMPRESSOR): [
            ("comp_threshold", -40, 0), ("comp_ratio", 1, 20), ("comp_attack", 0.1, 30),
            ("comp_release", 0, 1200), ("comp_makeup", 0, 24), ("comp_mix", 0, 1)],
        Int32(GDSP_MASTER_TAPE): [
            ("tape_drive", 0.5, 4), ("tape_sat_a", 0.1, 2), ("tape_sat_k", 0.1, 5),
            ("tape_head_bump", 0, 8), ("tape_wow", 0, 0.02), ("tape_flutter", 0, 0.01),
            ("tape_noise", 0, 0.05), ("tape_mix", 0, 1), ("tape_speed", 0, 2)],
        Int32(GDSP_MASTER_TRANSFORMER): [
            ("xform_drive", 0.5, 4), ("xform_sat", 0, 1), ("xform_hp", 10, 120),
            ("xform_resonance", 0, 0.3), ("xform_harmonic", 0, 1), ("xform_flux_leak", 0, 0.05),
            ("xform_mix", 0, 1), ("xform_core", 0, 3)],
        Int32(GDSP_MASTER_VALVE): [
            ("valve_drive", 0.5, 6), ("valve_bias", 0.3, 0.8), ("valve_sag_amt", 0, 1),
            ("valve_sag_atk", 1, 50), ("valve_sag_rel", 50, 1000), ("valve_even", 0, 1),
            ("valve_out_gain", 0.1, 2), ("valve_mix", 0, 1), ("valve_tube", 0, 4)],
        Int32(GDSP_MASTER_CONSOLE): [
            ("bus_slew", 0.85, 1), ("bus_channels", 8, 64), ("bus_drive", 1, 1.3), ("bus_asym", 0, 0.3),
            ("bus_density", 0, 0.02), ("bus_air_freq", 8000, 20000), ("bus_air_gain", -3, 6), ("bus_mix", 0, 1)],
        Int32(GDSP_MASTER_LIMITER): [("lim_ceiling", -3, 0), ("lim_drive", 0, 12)],
    ]

    /// Drift guard (Task 15 review): the draw ranges cover exactly the
    /// keys the C++ bus reads and equal the preset's control ranges, except
    /// `comp_makeup`, drawn to 24 dB (the Swift clamp) above the knob's 20.
    @Test("the master draw ranges match MasterParams.keys and the preset ranges")
    func masterRangesMatchPreset() {
        let all = Self.masterRanges.values.flatMap { $0 }
        #expect(all.count == MasterParams.keys.count)
        #expect(Set(all.map(\.0)) == Set(MasterParams.keys))
        let preset = MasterBusPreset.dynamicsRanges.merging(MasterBusPreset.analogRanges) { a, _ in a }
        for (key, lo, hi) in all {
            if key == "comp_makeup" {
                #expect(lo == 0 && hi == 24 && preset[key] == 0...20, "comp_makeup: the named exception moved")
                continue
            }
            #expect(preset[key] == lo...hi, "\(key): drawn over \(lo)...\(hi), preset \(String(describing: preset[key]))")
        }
    }

    /// Each stage's hot settings (as `MasterFixtureTests.*Hot`).
    static let masterHotParams: [Int32: [String: Double]] = [
        Int32(GDSP_MASTER_COMPRESSOR): ["comp_threshold": -24, "comp_ratio": 6, "comp_attack": 1,
                                        "comp_release": 0, "comp_makeup": 4, "comp_mix": 0.6],
        Int32(GDSP_MASTER_TAPE): ["tape_drive": 3, "tape_sat_a": 0.3, "tape_sat_k": 2, "tape_head_bump": 6,
                                  "tape_wow": 0.015, "tape_flutter": 0.008, "tape_noise": 0.03, "tape_mix": 1,
                                  "tape_speed": 0],
        Int32(GDSP_MASTER_TRANSFORMER): ["xform_drive": 3.5, "xform_sat": 0.9, "xform_hp": 15,
                                         "xform_resonance": 0.25, "xform_harmonic": 0.8,
                                         "xform_flux_leak": 0.0005, "xform_mix": 1, "xform_core": 2],
        Int32(GDSP_MASTER_VALVE): ["valve_drive": 5, "valve_bias": 0.35, "valve_sag_amt": 0.8, "valve_sag_atk": 3,
                                   "valve_sag_rel": 600, "valve_even": 0.4, "valve_out_gain": 1.2, "valve_mix": 1,
                                   "valve_tube": 2],
        Int32(GDSP_MASTER_CONSOLE): ["bus_slew": 0.88, "bus_channels": 64, "bus_drive": 1.25, "bus_asym": 0.25,
                                     "bus_density": 0.015, "bus_air_freq": 10000, "bus_air_gain": 5,
                                     "bus_mix": 0.8],
        Int32(GDSP_MASTER_LIMITER): ["lim_ceiling": -1, "lim_drive": 6],
    ]

    /// The menu selectors (Swift reads them with `Int(v)`): drawn as
    /// whole numbers over the inclusive range, so the top preset is hit
    /// (a continuous draw truncated by `Int` almost never reached it).
    static let masterDiscrete: Set<String> = ["tape_speed", "xform_core", "valve_tube", "bus_channels"]

    /// Which discrete values and how many automatic releases the draws
    /// produced (Task 15 review: every preset must be reached).
    final class DrawLog {
        var hits: [String: Set<Int>] = [:]
        var autoRelease = 0
        var compressorDraws = 0
        var draws = 0

        func record(_ p: [String: Double]) {
            draws += 1
            if p["comp_release"] != nil { compressorDraws += 1 }
            for key in ReleaseFidelityTests.masterDiscrete { if let v = p[key] { hits[key, default: []].insert(Int(v)) } }
            if p["comp_release"] == 0 { autoRelease += 1 }
        }

        /// Every value of the small selectors, both ends of `bus_channels`,
        /// and an automatic release whenever the compressor was drawn.
        func expectCovered(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) {
            let summary = hits.keys.sorted().map { k in "\(k) \(hits[k]!.sorted())" }.joined(separator: ", ")
            print("RELEASE FIDELITY draws \(label): \(draws) draws, comp_release 0 in \(autoRelease); \(summary)")
            for ranges in ReleaseFidelityTests.masterRanges.values {
                for (key, lo, hi) in ranges where ReleaseFidelityTests.masterDiscrete.contains(key) {
                    guard let got = hits[key] else { continue }
                    let want: Set<Int> = key == "bus_channels" ? [Int(lo), Int(hi)] : Set(Int(lo)...Int(hi))
                    #expect(want.isSubset(of: got), "\(label): \(key) never drew \(want.subtracting(got).sorted())",
                            sourceLocation: sourceLocation)
                }
            }
            #expect(draws > 0, "\(label): nothing drawn", sourceLocation: sourceLocation)
            if compressorDraws > 0 {
                #expect(autoRelease > 0, "\(label): comp_release 0 (auto) never drawn", sourceLocation: sourceLocation)
            }
        }
    }

    /// Every key of `type` drawn inside its range: the discrete keys as
    /// whole numbers (each end one draw in eight), `comp_release` 0 (auto)
    /// one draw in four.
    static func drawMaster(_ type: Int32, _ g: inout LCG) -> [String: Double] {
        var p: [String: Double] = [:]
        for (key, lo, hi) in masterRanges[type]! {
            if masterDiscrete.contains(key) {
                let r = g.unit()
                if r < 0.125 {
                    p[key] = lo
                } else if r < 0.25 {
                    p[key] = hi
                } else {
                    p[key] = min(hi, lo + (g.unit() * (hi - lo + 1)).rounded(.down))
                }
            } else if key == "comp_release" && g.unit() < 0.25 {
                p[key] = 0
            } else {
                p[key] = lo + (hi - lo) * g.unit()
            }
        }
        return p
    }

    /// Seeded noise (peak 0.5) plus a 55 Hz sine at 0.9 (and -0.72 on the
    /// right): drives every stage into its nonlinearity.
    static func masterHot(frames: Int, sr: Int, seed: UInt64) -> Signal {
        var g = LCG(s: seed)
        var l = [Float](repeating: 0, count: frames), r = l
        for i in 0..<frames {
            let s = Float(0.9 * sin(2 * Double.pi * 55 * Double(i) / Double(sr)))
            l[i] = g.next() + s
            r[i] = g.next() - s * 0.8
        }
        return (l, r)
    }

    /// The stage's aligned dry delay (Valve's 4x oversampler, Tape's dry
    /// read), so a passthrough of that latency does not read as engaged.
    static func masterLatency(_ type: Int32) -> Int {
        switch Int(type) {
        case Int(GDSP_MASTER_VALVE): return 31
        case Int(GDSP_MASTER_TAPE): return 255
        default: return 0
        }
    }

    static func masterMeters(_ type: Int32) -> Bool {
        type == Int32(GDSP_MASTER_COMPRESSOR) || type == Int32(GDSP_MASTER_LIMITER)
    }

    struct MasterResult: CustomStringConvertible {
        var blocks = 0
        /// Non-finite samples in the C++ output.
        var nonFinite = 0
        var peak: Float = 0
        /// Peak |out - input delayed by the latency|, in dB.
        var engagedDB = -Double.infinity
        /// The largest gain reduction the C++ unit reported.
        var maxGR: Float = 0
        /// The C++ render and how it was made, when it was fixtured.
        var cpp: Signal = ([], [])
        var made: FixtureMade?
        var engaged: Bool { engagedDB > -40 }
        var description: String {
            "\(blocks) blocks, peak \(peak), engaged \(engagedDB) dB, max GR \(maxGR)"
        }
    }

    /// `input` in `blocks` blocks of `frames` through a one-stage C++ unit
    /// of `type`: per block `params` (nil: no update), a reset when
    /// `reset(b)`, then process; the Compressor's and Limiter's meters are
    /// read after each block.
    static func runMasterStage(type: Int32, sr: Int, blocks: Int, frames: Int, input: Signal,
                               params: (Int, inout LCG) -> [String: Double]?,
                               reset: (Int) -> Bool = { _ in false }, fixture: String? = nil,
                               fixtureMeters: Bool = true,
                               sourceLocation: SourceLocation = #_sourceLocation) -> MasterResult {
        var t = type
        let cu = gdsp_master_unit_create(&t, 1, Int32(sr))!
        defer { gdsp_master_unit_destroy(cu) }
        var prng = LCG(s: 0x3A57 + UInt64(type) * 131 + UInt64(sr))
        var res = MasterResult(blocks: blocks)
        let lat = masterLatency(type)
        var engaged: Float = 0
        let schedule = ReleaseSchedule()
        var cppGR: [Float] = []
        for b in 0..<blocks {
            var applied: [String: Double]?
            if let p = params(b, &prng) {
                applied = p
                var cp = GDSPMasterParams(p)
                gdsp_master_unit_update(cu, 0, &cp)
            }
            let resetHere = reset(b)
            if resetHere {
                gdsp_master_unit_reset(cu, 0)
            }
            if fixture != nil { schedule.block(frames, params: applied, flags: resetHere ? "reset" : "") }
            let start = b * frames
            var cl = Array(input.l[start..<(start + frames)]), cr = Array(input.r[start..<(start + frames)])
            cl.withUnsafeMutableBufferPointer { a in cr.withUnsafeMutableBufferPointer { c in
                gdsp_master_unit_process(cu, 0, a.baseAddress, c.baseAddress, Int32(frames)) } }
            for i in 0..<frames {
                if cl[i].isFinite { res.peak = max(res.peak, abs(cl[i])) } else { res.nonFinite += 1 }
                if !cr[i].isFinite { res.nonFinite += 1 }
                let j = start + i - lat
                let x: Float = j >= 0 ? input.l[j] : 0
                if cl[i].isFinite && x.isFinite { engaged = max(engaged, abs(cl[i] - x)) }
            }
            if masterMeters(type) {
                let c = gdsp_master_unit_gain_reduction(cu, type)
                if c.isFinite { res.maxGR = max(res.maxGR, c) }
                cppGR.append(c)
            }
            if fixture != nil {
                res.cpp.l += cl; res.cpp.r += cr
            }
        }
        res.engagedDB = engaged == 0 ? -.infinity : 20 * log10(Double(engaged))
        if let fixture {
            let fed: Signal = (Array(input.l.prefix(blocks * frames)), Array(input.r.prefix(blocks * frames)))
            let made = releaseMade(unit: "master-stage", type: Int(type), sr: sr, schedule: schedule, input: fed,
                                   notes: fixture)
            res.made = made
            let gr = fixtureMeters && masterMeters(type)
            releaseFixture("release-master", fixture, cpp: res.cpp, made: made, input: fed,
                           extra: gr ? [("gr", cppGR)] : [], sourceLocation: sourceLocation)
        }
        return res
    }

    static func expectStageEngaged(_ type: Int32, _ r: MasterResult, _ label: String,
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(r.peak > 0.01, "\(label): silent", sourceLocation: sourceLocation)
        if masterMeters(type) {
            #expect(r.maxGR > 0, "\(label): no gain reduction", sourceLocation: sourceLocation)
        } else {
            #expect(r.engaged, "\(label): stage not engaged (\(r.engagedDB) dB)", sourceLocation: sourceLocation)
        }
    }

    @Test("release master stages against their fixtures", arguments: [44100, 48000, 96000])
    func masterStages(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let blocks = 3000, frames = 512
        for (type, name) in Self.masterStageNames {
            let input = Self.masterHot(frames: blocks * frames, sr: sr, seed: 0xB0 + UInt64(type))
            let draws = DrawLog()
            let r = Self.runMasterStage(type: type, sr: sr, blocks: blocks, frames: frames, input: input,
                                        params: { b, g in
                                            guard b % 50 == 0 else { return nil }
                                            let p = Self.drawMaster(type, &g)
                                            draws.record(p)
                                            return p
                                        },
                                        reset: { $0 % 500 == 250 }, fixture: "masterStages/\(sr)/\(name)")
            print("RELEASE FIDELITY master \(name) \(sr): \(r)")
            Self.expectStageEngaged(type, r, "\(name) \(sr)")
            draws.expectCovered("\(name) \(sr)")
        }
        // Valve's per-block exp2f (BIAS) and powf(mu / 100, 0.25) (TUBE)
        // are release-sensitive libm rewrites (review of Tasks 8-9): a
        // fine BIAS sweep over its whole range with the tube cycling,
        // a new dict every block of 64.
        let valve = Int32(GDSP_MASTER_VALVE)
        let vb = 2500
        let vin = Self.masterHot(frames: vb * 64, sr: sr, seed: 0x7A1)
        let v = Self.runMasterStage(type: valve, sr: sr, blocks: vb, frames: 64, input: vin, params: { b, g in
            ["valve_bias": 0.3 + 0.5 * Double(b) / Double(vb - 1), "valve_tube": Double(b % 5),
             "valve_drive": 0.5 + 5.5 * g.unit(), "valve_mix": 1, "valve_even": g.unit()]
        }, fixture: "masterStages/\(sr)/Valve BIAS TUBE sweep")
        print("RELEASE FIDELITY master Valve BIAS / TUBE sweep \(sr): \(v)")
        Self.expectStageEngaged(valve, v, "Valve sweep \(sr)")
    }

    /// The non-finite input values: NaN, a payload NaN, -NaN, +inf, -inf.
    static let masterNonFinite: [Float] = [.nan, Float(bitPattern: 0x7FC0_1234), -.nan, .infinity, -.infinity]

    /// As `MasterRender.runNonFiniteInput`, in release (the NaN payload's
    /// operand order is build-config sensitive): 30 blocks of 512 of hot
    /// input with the stage's hot params, block 5 seeded with non-finite
    /// samples on both channels, each value alone and three mixed orders;
    /// against the fixtures, NaN payloads included. The meters are not
    /// stored (a NaN meter reading differs by design, ruling 16).
    @Test("release non-finite input through every master stage", arguments: [44100, 48000, 96000])
    func masterNonFiniteInput(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let v = Self.masterNonFinite
        let orders: [(String, [Float])] = v.map { ("\($0) (0x\(String($0.bitPattern, radix: 16))) alone", [$0]) }
            + [("NaN first", v), ("inf first", [v[3], v[4], v[0], v[1], v[2]]),
               ("payload first", [v[1], v[3], v[2], v[4], v[0]])]
        for (type, name) in Self.masterStageNames {
            var nonFinite = 0
            var lateNonFinite = 0
            var latePeak: Float = 0
            for (label, values) in orders {
                var input = Self.masterHot(frames: 30 * 512, sr: sr, seed: 0xC0 + UInt64(type))
                for (k, i) in stride(from: 5 * 512, to: 5 * 512 + 40, by: 3).enumerated() {
                    input.l[i] = values[k % values.count]
                    input.r[i] = values[(k + 1) % values.count]
                }
                let hot = Self.masterHotParams[type]!
                let r = Self.runMasterStage(type: type, sr: sr, blocks: 30, frames: 512, input: input,
                                            params: { b, _ in b == 0 ? hot : nil },
                                            fixture: "masterNonFiniteInput/\(sr)/\(name)/\(label)",
                                            fixtureMeters: false)
                #expect(r.peak > 0.01, "\(name) \(sr) \(label): silent")
                nonFinite += r.nonFinite
                // From the block after the bad one on (blocks 6...29).
                var late = 0
                var peak: Float = 0
                for i in (6 * 512)..<(30 * 512) {
                    if r.cpp.l[i].isFinite && r.cpp.r[i].isFinite {
                        peak = max(peak, abs(r.cpp.l[i]), abs(r.cpp.r[i]))
                    } else {
                        late += 1
                    }
                }
                lateNonFinite += late
                latePeak = max(latePeak, peak)
                #expect(late == 0, "\(name) \(sr) \(label): \(late) non-finite frames after the bad block")
                #expect(peak > 0.01, "\(name) \(sr) \(label): silent after the bad block (peak \(peak))")
            }
            print("RELEASE FIDELITY master \(name) non-finite input \(sr): \(orders.count) renders of 30 blocks, "
                  + "\(nonFinite) non-finite output samples, \(lateNonFinite) after the bad block "
                  + "(peak there \(latePeak))")
            // The Limiter sanitises every sample: its brickwall clamp
            // (`max(-c, min(c, x))`) maps NaN and +-inf to the ceiling. The
            // other five stages pass the bad samples on inside block 5 (the
            // fixtures hold those NaN payloads and infinities) and flush at
            // its end (post-migration clean-up B, quirk 3), so every render
            // is finite and audible from block 6 on, checked per render
            // above. One stage puts out no bad sample at all: Tape at
            // 96 kHz and above holds the NaN in its wow line (557 samples
            // nominal at 96 kHz) past block 5, and the flush clears it
            // first. Every other flushing render shows bad samples in
            // block 5, so the fixtures do hold the non-finite classes.
            if type == Int32(GDSP_MASTER_LIMITER) {
                #expect(nonFinite == 0, "\(name) \(sr): the brickwall clamp let \(nonFinite) non-finite samples out")
            } else if !(type == Int32(GDSP_MASTER_TAPE) && sr >= 96000) {
                #expect(nonFinite > 0, "\(name) \(sr): no non-finite sample reached the output")
            }
        }
    }
}

// MARK: - The full chain and pass 4 in release

extension ReleaseFidelityTests {
    /// The six stages in `makeMasterBusChain` order (chain descriptors).
    static func sixStages() -> [MasterStage] {
        [.compressor(), .tape(), .transformer(), .valve(), .console(), .limiter()]
    }

    /// Every master key drawn inside its range.
    static func drawAllMaster(_ g: inout LCG, log: DrawLog? = nil) -> [String: Double] {
        var p: [String: Double] = [:]
        for (type, _) in masterStageNames { p.merge(drawMaster(type, &g)) { $1 } }
        log?.record(p)
        return p
    }

    static func masterChain(_ sr: Int) -> MasterBusChain {
        let c = MasterBusChain(sampleRate: sr)
        c.effects = sixStages()
        return c
    }

    /// The publishes before block `b`, the same on every chain given the
    /// same `g`: all stages on with drawn params at 0; new params every
    /// 50 blocks; a bypass toggle every 37 (with and without the reset on
    /// enable); two publishes between two blocks (off, then on with a
    /// reset) every 250; a rebuild (`install`) every 500, the one at 1499
    /// in another order with four stages.
    static func chainPublish(_ b: Int, _ c: MasterBusChain, sr: Int, _ g: inout LCG, log: DrawLog? = nil) {
        func allOn(_ chain: MasterBusChain) {
            chain.edit { cfg in for i in cfg.bypass.indices { cfg.setBypass(false, at: i, resetOnEnable: true) } }
        }
        if b == 0 {
            c.updateParams(drawAllMaster(&g, log: log))
            allOn(c)
            return
        }
        if b % 500 == 499 {
            let o = MasterBusChain(sampleRate: sr)
            o.effects = b == 1499
                ? [.limiter(), .valve(), .compressor(), .tape()]
                : sixStages()
            o.updateParams(drawAllMaster(&g, log: log))
            allOn(o)
            c.install(from: o)
        }
        if b % 50 == 0 { c.updateParams(drawAllMaster(&g, log: log)) }
        if b % 37 == 0 {
            c.edit { cfg in
                guard !cfg.bypass.isEmpty else { return }
                let i = (b / 37) % cfg.bypass.count
                cfg.setBypass(!cfg.bypass[i], at: i, resetOnEnable: (b / 37) % 2 == 0)
            }
        }
        if b % 250 == 125 {
            c.edit { cfg in cfg.setBypass(true, at: min(3, cfg.bypass.count - 1), resetOnEnable: true) }
            c.edit { cfg in cfg.setBypass(false, at: min(3, cfg.bypass.count - 1), resetOnEnable: true) }
        }
    }

    static func chainMeters(_ c: MasterBusChain) -> [UInt32] {
        [c.gainReductionDb.bitPattern, c.limiterGainReductionDb.bitPattern]
    }

    @Test("release six-stage master chain against its fixtures", arguments: [44100, 48000, 96000])
    func masterFullChain(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let blocks = 2000, frames = 512
        let input = Self.masterHot(frames: blocks * frames, sr: sr, seed: 0xF00 + UInt64(sr))
        let cpp = Self.masterChain(sr)
        var gc = LCG(s: 0xCAFE)
        let draws = DrawLog()
        var res = MasterResult(blocks: blocks)
        var engaged: Float = 0
        var compGR = false, limGR = false
        let schedule = ReleaseSchedule()
        var lastConfig = ""
        var cppOut: Signal = ([], [])
        var cppMeters: [Float] = []
        for b in 0..<blocks {
            Self.chainPublish(b, cpp, sr: sr, &gc, log: draws)
            let config = Self.canonical(cpp.latestConfigForTesting)
            schedule.block(frames, flags: config == lastConfig ? "" : config)
            lastConfig = config
            let start = b * frames
            var cl = Array(input.l[start..<(start + frames)]), cr = Array(input.r[start..<(start + frames)])
            cpp.process(left: &cl, right: &cr, frameCount: frames, sampleRate: sr)
            for i in 0..<frames {
                res.peak = max(res.peak, abs(cl[i]))
                engaged = max(engaged, abs(cl[i] - input.l[start + i]))
            }
            let m = Self.chainMeters(cpp)
            cppOut.l += cl; cppOut.r += cr
            cppMeters += m.map { Float(bitPattern: $0) }
            if Float(bitPattern: m[0]) > 0 { compGR = true }
            if Float(bitPattern: m[1]) > 0 { limGR = true }
            res.maxGR = max(res.maxGR, Float(bitPattern: m[0]), Float(bitPattern: m[1]))
        }
        res.engagedDB = engaged == 0 ? -.infinity : 20 * log10(Double(engaged))
        print("RELEASE FIDELITY master full chain \(sr): \(res)")
        #expect(res.peak > 0.01 && res.engaged, "full chain \(sr): not engaged (\(res))")
        #expect(compGR && limGR, "full chain \(sr): compressor \(compGR), limiter \(limGR) meters never moved")
        draws.expectCovered("full chain \(sr)")
        let key = "masterFullChain/\(sr)/six stages"
        Self.releaseFixture("release-chain", key, cpp: cppOut,
                            made: Self.releaseMade(unit: "master-chain", type: nil, sr: sr, schedule: schedule,
                                                   input: input, notes: key),
                            input: input, extra: [("gr", cppMeters)])
        // Non-vacuity: the C++ bus ran every frame.
        #expect(cpp.busProbe().processedFrames == Int64(blocks * frames), "full chain \(sr): C++ bus frames")
    }

    /// Pass 4: a master chain, a track-FX chain with the master lane's
    /// filter (DRIVE 0.5, so the vectorised ADAA chunk runs in release),
    /// crush and stutter on, buffers and a meter.
    final class Pass4Side {
        let chain: MasterBusChain
        let fx: TrackFXChain
        let master = TrackBuffers(tracks: 1, capacity: Int(GDSP_MAX_FRAMES))
        let meter = MeterState()
        let outL = UnsafeMutablePointer<Float>.allocate(capacity: Int(GDSP_MAX_FRAMES))
        let outR = UnsafeMutablePointer<Float>.allocate(capacity: Int(GDSP_MAX_FRAMES))
        var masterOut: Signal = ([], [])
        var out: Signal = ([], [])
        var peaks: [UInt32] = []
        var meters: [[UInt32]] = []
        var state = FXState()

        init(sr: Int) {
            chain = ReleaseFidelityTests.masterChain(sr)
            fx = TrackFXChain(sampleRate: sr)
            state.filterOn = true; state.filterFreq = 3200; state.filterRes = 3; state.filterDrive = 0.5
            state.crushOn = true; state.crushBits = 10; state.crushRate = 2
            state.stutterOn = true; state.stutterLen = 1
            fx.adopt(lane: TrackFXChain.masterLane, state.controls)
        }

        /// Moves the master filter's DRIVE (the filter ramps to it over
        /// the next block).
        func setDrive(_ d: Float) {
            state.filterDrive = d
            fx.adopt(lane: TrackFXChain.masterLane, state.controls)
        }

        deinit { outL.deallocate(); outR.deallocate() }

        func block(_ l: ArraySlice<Float>, _ r: ArraySlice<Float>, stepSamples: Int) {
            let n = l.count
            let ml = master.left(0).baseAddress!, mr = master.right(0).baseAddress!
            for (i, v) in l.enumerated() { ml[i] = v }
            for (i, v) in r.enumerated() { mr[i] = v }
            outL.update(repeating: 7, count: n)
            outR.update(repeating: 7, count: n)
            chain.processPass4(master: master, frames: n, stepSamples: stepSamples, fxChain: fx,
                               outLeft: outL, outRight: outR, meter: meter)
            masterOut.l += UnsafeBufferPointer(start: ml, count: n)
            masterOut.r += UnsafeBufferPointer(start: mr, count: n)
            out.l += UnsafeBufferPointer(start: outL, count: n)
            out.r += UnsafeBufferPointer(start: outR, count: n)
            peaks += [meter.readPeak(index: MeterState.masterLeftIndex).bitPattern,
                      meter.readPeak(index: MeterState.masterRightIndex).bitPattern]
            meters.append(ReleaseFidelityTests.chainMeters(chain))
        }
    }

    static func countDiffering(_ a: Signal, _ b: Signal) -> Int {
        guard a.l.count == b.l.count, a.r.count == b.r.count else { return Int.max }
        var n = 0
        for i in a.l.indices where a.l[i].bitPattern != b.l[i].bitPattern { n += 1 }
        for i in a.r.indices where a.r[i].bitPattern != b.r[i].bitPattern { n += 1 }
        return n
    }

    /// Pass 4 as one call (`processPass4`: master lane FX, the bus, the
    /// soft clip, the peaks, the copy) against its release fixtures, with
    /// the chain's publishes, odd block sizes and a BPM change on the
    /// master stutter's grid.
    @Test("release pass 4 against its fixtures", arguments: [44100, 48000, 96000])
    func masterPass4(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let sizes = [512, 333, 64, 1, 4096, 17]
        let blocks = 1200
        let frames = (0..<blocks).map { sizes[$0 % sizes.count] }
        let input = Self.masterHot(frames: frames.reduce(0, +), sr: sr, seed: 0x9A55 + UInt64(sr))
        let cpp = Pass4Side(sr: sr)
        var gc = LCG(s: 0xBEEF)
        let draws = DrawLog()
        var start = 0
        let schedule = ReleaseSchedule()
        var lastConfig = ""
        for b in 0..<blocks {
            Self.chainPublish(b, cpp.chain, sr: sr, &gc, log: draws)
            let n = frames[b]
            let step = b < blocks / 2 ? 700 : 911
            // A DRIVE ramp 0.5 -> 0.9 -> 0.5 over blocks 300...700 (the
            // filter's per-block drive ramps through the ADAA chunk).
            var driveFlag = ""
            if b >= 300 && b <= 700 {
                let d = 0.5 + 0.4 * (1 - abs(Float(b - 500)) / 200)
                cpp.setDrive(d)
                driveFlag = ";drive=\(d)"
            }
            let config = Self.canonical(cpp.chain.latestConfigForTesting)
            schedule.block(n, flags: "step=\(step)" + driveFlag + (config == lastConfig ? "" : ";" + config))
            lastConfig = config
            cpp.block(input.l[start..<(start + n)], input.r[start..<(start + n)], stepSamples: step)
            start += n
        }
        let peak = cpp.out.l.reduce(Float(0)) { max($0, abs($1)) }
        print("RELEASE FIDELITY master pass 4 \(sr): \(blocks) blocks, peak \(peak)")
        #expect(Self.countDiffering(cpp.out, cpp.masterOut) == 0, "pass 4 \(sr): device buffers hold the master")
        #expect(peak > 0.01, "pass 4 \(sr): silent")
        draws.expectCovered("pass 4 \(sr)")
        // The device output (equal to the master buffers, checked above),
        // the peaks and the meters per block.
        let key = "masterPass4/\(sr)/pass 4"
        let floats = { (x: [UInt32]) in x.map { Float(bitPattern: $0) } }
        Self.releaseFixture("release-pass4", key, cpp: cpp.out,
                            made: Self.releaseMade(unit: "pass4", type: nil, sr: sr, schedule: schedule, input: input,
                                                   notes: key),
                            input: input,
                            extra: [("peaks", floats(cpp.peaks)), ("gr", floats(cpp.meters.flatMap { $0 }))])
        #expect(cpp.chain.busProbe().processedFrames == Int64(start), "pass 4 \(sr): C++ bus frames")
        let cl = cpp.fx.cppProbe(lane: TrackFXChain.masterLane)
        #expect(cl.stutterCaptured || cl.stutterCaptureCount > 0 || cl.crushCounter != 0,
                "pass 4 \(sr): the C++ master lane never ran")
    }

    // MARK: The portable tanh in release

    /// (input bits, output bits): `PortableTanhTests.golden`, generated
    /// from the Swift implementation in debug (2026-12-10).
    static let tanhGolden: [(UInt32, UInt32)] = [
        (0x00000000, 0x00000000), (0x80000000, 0x80000000), (0x0DA24260, 0x0DA24260),
        (0x8DA24260, 0x8DA24260), (0x322BCC77, 0x322BCC77), (0xB22BCC77, 0xB22BCC77),
        (0x3DCCCCCD, 0x3DCC1EBC), (0xBDCCCCCD, 0xBDCC1EBC), (0x3F000000, 0x3EEC9A9F),
        (0xBF000000, 0xBEEC9A9F), (0x3F1FFFFE, 0x3F0DFA3E), (0xBF1FFFFE, 0xBF0DFA3E),
        (0x3F200000, 0x3F0DFA40), (0xBF200000, 0xBF0DFA40), (0x3F200002, 0x3F0DFA41),
        (0xBF200002, 0xBF0DFA41), (0x3F800000, 0x3F42F7D6), (0xBF800000, 0xBF42F7D6),
        (0x40000000, 0x3F76CA83), (0xC0000000, 0xBF76CA83), (0x40400000, 0x3F7EBBE9),
        (0xC0400000, 0xBF7EBBE9), (0x40A00000, 0x3F7FFA0D), (0xC0A00000, 0xBF7FFA0D),
        (0x410FFFFF, 0x3F7FFFFF), (0xC10FFFFF, 0xBF7FFFFF), (0x41100000, 0x3F800000),
        (0xC1100000, 0xBF800000), (0x41100001, 0x3F800000), (0xC1100001, 0xBF800000),
        (0x41A00000, 0x3F800000), (0xC1A00000, 0xBF800000), (0x7149F2CA, 0x3F800000),
        (0xF149F2CA, 0xBF800000), (0x7F800000, 0x3F800000), (0xFF800000, 0xBF800000),
        (0x7FC00000, 0x7FC00000), (0x41346C9F, 0x3F800000), (0xBFA6721C, 0xBF5C9FEA),
        (0xC10ADDE0, 0xBF7FFFFF), (0x4087FEA0, 0x3F7FE554), (0xC0A5E4F5, 0xBF7FFBE2),
        (0xC0DBBD71, 0xBF7FFFDC), (0xC13D57D2, 0xBF800000), (0x3FD453B1, 0x3F6E1825),
        (0x40BA28B0, 0x3F7FFED7), (0xC06196B6, 0xBF7F8E5E), (0xC0E858B9, 0xBF7FFFEF),
        (0x400062B4, 0x3F76E63E), (0xC0B0721B, 0xBF7FFDDF), (0xBF2D9ABB, 0xBF171E94),
        (0xC0913548, 0xBF7FF101), (0xC11D195C, 0xBF800000), (0xBCC7153F, 0xBCC70B37),
        (0xC0DF88AF, 0xBF7FFFE3), (0xC007CC43, 0xBF78C123), (0x40D95BF8, 0x3F7FFFD6),
        (0xC0C365CD, 0xBF7FFF59), (0xC0A40D17, 0xBF7FFB61), (0x4133DEC4, 0x3F800000),
        (0x3F374AE3, 0x3F1D4A70), (0xBFC177BC, 0xBF683E31), (0x4116866E, 0x3F800000),
        (0x4015D239, 0x3F7B4D3E),
    ]

    /// As `PortableTanhTests.specials`.
    static let tanhSpecials: [Float] = [
        .nan, -.nan, Float(bitPattern: 0x7FC0_1234), .infinity, -.infinity, 0, -0.0,
        .leastNonzeroMagnitude, -.leastNonzeroMagnitude, Float(bitPattern: 0x0040_0000),
        -Float(bitPattern: 0x0040_0000), .leastNormalMagnitude, 8.9, -8.9, 9, -9, 9.1, -9.1,
        0.625, -0.625, Float(0.625).nextDown, Float(-0.625).nextUp, Float(0.625).nextUp, .greatestFiniteMagnitude,
        -.greatestFiniteMagnitude,
    ]

    /// The Task 2 sweep in release: the golden table, every 97th bit
    /// pattern in [-10, 10] and every 31st in [0, 18] (exp), the specials
    /// (against the `release-tanh` fixtures), and the soft-clip loops
    /// (vectorised here) at lengths 1, 3, 7, 513, 4096 and offsets 0...3:
    /// `gdsp_soft_clip` and the scalar `gdsp_portable_tanh(x) *
    /// Const.softClipCeiling` bit-equal.
    @Test("release portable tanh and soft-clip loops against their fixtures")
    func portableTanhRelease() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        var goldenBad = 0
        for (inBits, outBits) in Self.tanhGolden {
            let x = Float(bitPattern: inBits)
            if gdsp_portable_tanh(x).bitPattern != outBits { goldenBad += 1 }
        }
        print("RELEASE FIDELITY portable tanh golden: \(Self.tanhGolden.count) values, \(goldenBad) differing")
        #expect(goldenBad == 0)

        var sweep: [Float] = []
        var b: UInt32 = 0
        while b <= Float(10).bitPattern {
            let v = Float(bitPattern: b)
            sweep.append(v); sweep.append(-v)
            b &+= 97
        }
        print("RELEASE FIDELITY portable tanh scalar: \(sweep.count + Self.tanhSpecials.count) values")
        Self.tanhFixtures(sweep: sweep)
        // Specials behave in release as in debug.
        let payload = Float(bitPattern: 0x7FC0_1234)
        #expect(gdsp_portable_tanh(payload).bitPattern == payload.bitPattern)
        #expect(gdsp_portable_tanh(-0.0).bitPattern == (-0.0 as Float).bitPattern)
        #expect(gdsp_portable_tanh(.infinity) == 1 && gdsp_portable_tanh(-.infinity) == -1)

        let values = sweep + Self.tanhSpecials
        let ceiling = Const.softClipCeiling
        let expected = values.map { gdsp_portable_tanh($0) * ceiling }
        let capacity = 4096 + 8
        let cppBuf = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        defer { cppBuf.deallocate() }
        var total = 0, checked = 0
        for length in [1, 3, 7, 513, 4096] {
            for offset in 0...3 {
                var mismatches = 0
                let stride = length < 513 ? 11 : 1
                var start = 0
                while start < values.count {
                    let n = min(length, values.count - start)
                    let take = (start / length) % stride == 0 || start + n > values.count - Self.tanhSpecials.count
                    if take {
                        for i in 0..<n { cppBuf[offset + i] = values[start + i] }
                        gdsp_soft_clip(cppBuf + offset, Int32(n))
                        for i in 0..<n where cppBuf[offset + i].bitPattern != expected[start + i].bitPattern {
                            mismatches += 1
                        }
                        checked += n
                    }
                    start += n
                }
                #expect(mismatches == 0, "length \(length) offset \(offset): \(mismatches) mismatches")
                total += mismatches
            }
        }
        print("RELEASE FIDELITY portable tanh soft-clip loops: lengths 1 3 7 513 4096 x offsets 0-3, "
              + "\(checked) samples, \(total) differing")
        #expect(checked > 0)
    }
}

// MARK: - Release fixtures (post-migration clean-up A, Task 7)

/// The release families of ruling 8: each case above checks its C++
/// render (`.long`; `release-tanh` golden and specials `.whole`) against
/// the stored fixture, recorded while the release Swift reference still
/// matched it bit for bit (the fixtures are frozen). Events
/// are not listed (ruling 44): the per-block draws would make the windows
/// the whole store; the stride, the block peaks and the exact hash cover
/// them.
extension ReleaseFidelityTests {
    /// The canonical schedule of a release render: one part per block.
    final class ReleaseSchedule {
        private(set) var parts: [String] = []
        private(set) var frames = 0

        func block(_ n: Int, params: [String: Double]? = nil, mod: [ModTarget: Double] = [:], flags: String = "") {
            var s = "\(n)"
            if let params {
                s += ";p{" + params.keys.sorted().map { "\($0)=\(params[$0]!)" }.joined(separator: ",") + "}"
            }
            if !mod.isEmpty {
                s += ";m{" + mod.map { "\($0.key.index)=\($0.value)" }.sorted().joined(separator: ",") + "}"
            }
            if !flags.isEmpty { s += ";" + flags }
            parts.append(s)
            frames += n
        }

        var blocks: Int { parts.count }
        var canonical: String { parts.joined(separator: "|") }
    }

    static func canonical(_ c: MasterBusChain.Config) -> String {
        "types=\(c.effects.map(\.stageType));bypass=\(c.bypass);reset=\(c.resetGen);gen=\(c.chainGen);"
            + c.params.keys.sorted().map { "\($0)=\(c.params[$0]!)" }.joined(separator: ",")
    }

    static func releaseMade(unit: String, type: Int?, sr: Int, schedule: ReleaseSchedule, input: Signal,
                            notes: String) -> FixtureMade {
        FixtureMade(unit: unit, type: type, sampleRate: sr, frames: schedule.frames, blocks: schedule.blocks,
                    settings: [:], notes: notes, events: [], scheduleHash: FixtureIO.scheduleHash(schedule.canonical),
                    inputHash: FixtureIO.fnv(input.l + input.r))
    }

    /// Records or checks one release fixture and prints
    /// `RELEASE FIXTURE <family>/<key>: <dB>` (ruling 8). A missing
    /// fixture fails.
    static func releaseFixture(_ family: String, _ key: String, cpp: Signal, made: FixtureMade,
                               input: Signal, capture: FixtureCapture = .long,
                               extra: [(name: String, samples: [Float])] = [],
                               sourceLocation: SourceLocation = #_sourceLocation) {
        let k = FixtureIO.sanitise(key)
        let problems = Fixture.evaluate(family, key, l: cpp.l, r: cpp.r, made: made, capture: capture, extra: extra,
                                        input: input)
        for p in problems { Issue.record(Comment(rawValue: p), sourceLocation: sourceLocation) }
        if Fixture.recording {
            print("RELEASE FIXTURE \(family)/\(k): recorded")
            return
        }
        let r = FixtureIO.check(family: family, key: k, series: FixtureIO.channels(l: cpp.l, r: cpp.r) + extra,
                                made: made, capture: capture)
        print("RELEASE FIXTURE \(family)/\(k): \(r.peakDiffDB) dB, exact \(r.exactMatch.map(String.init) ?? "n/a")")
    }

    /// `release-tanh`: the golden inputs and the specials whole, the sweeps
    /// (about 22 M values, 90 MB whole) `.long` with their exact hash
    /// (ruling 44). Left: `gdsp_portable_tanh`; right: `gdsp_soft_clip` of
    /// the same values (the exp sweep is mono).
    static func tanhFixtures(sweep: [Float]) {
        func run(_ key: String, _ values: [Float], capture: FixtureCapture) {
            let cl = values.map { gdsp_portable_tanh($0) }
            var cr = values
            cr.withUnsafeMutableBufferPointer { gdsp_soft_clip($0.baseAddress!, Int32($0.count)) }
            let schedule = ReleaseSchedule()
            schedule.block(values.count, flags: key)
            Self.releaseFixture("release-tanh", "portableTanhRelease/\(key)", cpp: (cl, cr),
                                made: releaseMade(unit: "table", type: nil, sr: 0, schedule: schedule,
                                                  input: (values, values), notes: key),
                                input: (values, values), capture: capture)
        }
        run("golden", Self.tanhGolden.map { Float(bitPattern: $0.0) }, capture: .whole)
        run("specials", Self.tanhSpecials, capture: .whole)
        run("sweep", sweep, capture: .long)
        var exps: [Float] = []
        var b: UInt32 = 0
        while b <= Float(18).bitPattern {
            exps.append(Float(bitPattern: b))
            b &+= 31
        }
        let ce = exps.map { gdsp_portable_exp($0) }
        let schedule = ReleaseSchedule()
        schedule.block(exps.count, flags: "exp")
        Self.releaseFixture("release-tanh", "portableTanhRelease/exp", cpp: (ce, ce),
                            made: releaseMade(unit: "table", type: nil, sr: 0, schedule: schedule,
                                              input: (exps, exps), notes: "exp"),
                            input: (exps, exps), capture: .long)
    }

    /// Ruling 8: the debug `crosscheck` family replayed by the release
    /// build (tolerance only, the platform tags differ; prints whether the
    /// exact hash matched too).
    @Test("release replays the debug cross-check fixtures")
    func releaseReplaysDebugFixtures() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let renders = CrossCheckRenders.all()
        #expect(renders.count == 8)
        for c in renders {
            let r = FixtureIO.check(family: "crosscheck", key: c.key, series: FixtureIO.channels(l: c.l, r: c.r),
                                    made: c.made, capture: .standard)
            let exact = FixtureIO.channels(l: c.l, r: c.r).map { FixtureIO.fnv($0.samples) }
                == (FixtureIO.entry(family: "crosscheck", key: c.key)?.series.map(\.exactHash) ?? [])
            print("RELEASE FIXTURE crosscheck/\(c.key): \(r.peakDiffDB) dB, exact hash \(exact ? "matches" : "differs")")
            #expect(r.passes, "\(r.message)")
        }
    }

    /// `reverbs(sr:)`'s Plate case at 44.1 kHz again, unstored: the C++
    /// render and its `made` for the proofs.
    static func plateProofRender() -> Result {
        runModulated(type: 5, sr: 44100, blocks: 3000, frames: 128, params: { _, g in
            ["rv_size": 0.3 + g.unit() * 1.7, "rv_mod": g.unit(), "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_low_cut": 20 + g.unit() * 480, "rv_diffusion": g.unit(), "rv_mix": 1]
        }, mod: nil, fixture: "reverbs/44100/Plate", store: false)
    }

    @Test("release fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func releasePerturbationProof() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1", !Fixture.recording else { return }
        let r = Self.plateProofRender()
        guard let made = r.made else { Issue.record("no made"); return }
        FixtureProof.perturbation("release-reverb", "reverbs/44100/Plate", l: r.cpp.l, r: r.cpp.r, made: made,
                                  capture: .long)
    }

    @Test("release fixtures: one changed sample outside the capture fails here")
    func releaseSingleSampleProof() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1", !Fixture.recording else { return }
        let r = Self.plateProofRender()
        guard let made = r.made else { Issue.record("no made"); return }
        FixtureProof.singleSample("release-reverb", "reverbs/44100/Plate", l: r.cpp.l, r: r.cpp.r, made: made,
                                  capture: .long)
    }
}

/// Ruling 29 for the release families: after
/// `GROOVY_FIXTURE_AUDIT=<file> GROOVY_BENCH=1 swift test -c release ...`,
/// `GROOVY_FIXTURE_AUDIT_CHECK=<file> GROOVY_BENCH=1` (release) with `--filter FixtureOrphan` fails on
/// every `release-*` key no release test asked for.
@Suite("Release fixture orphans")
struct ReleaseFixtureOrphanTests {
    /// Release builds with the benchmark on only: a debug audit never
    /// touches the release families.
    static let auditFile = ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1"
        ? ProcessInfo.processInfo.environment["GROOVY_FIXTURE_AUDIT_CHECK"] : nil

    @Test("every release manifest key is asked for by a release test", .enabled(if: auditFile != nil))
    func noOrphans() throws {
        let file = try #require(Self.auditFile)
        let touched = Set(try String(contentsOfFile: file, encoding: .utf8).split(separator: "\n").map(String.init))
        var orphans: [String] = []
        for family in FixtureIO.families() where family.hasPrefix("release-") {
            for e in FixtureIO.manifest(family: family)?.entries ?? [] where !touched.contains("\(family)/\(e.key)") {
                orphans.append("\(family)/\(e.key)")
            }
        }
        #expect(orphans.isEmpty, "\(orphans.count) orphan release fixtures: \(orphans.prefix(20))")
    }
}
