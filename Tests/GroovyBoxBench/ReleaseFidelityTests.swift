import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Release fidelity tripwire (FX to C++ item 3 review): every fidelity
/// suite in GroovyBoxTests runs in debug, where Swift inlines differently
/// from the shipped build (fused sin / cos, libcall rewrites). This target
/// builds with `-c release`, so here the Swift reference is the release
/// build, compared bit for bit against the C++ units at 44.1, 48 and
/// 96 kHz. Gated like the benchmark: runs only with GROOVY_BENCH=1, in the
/// release benchmark step (`GROOVY_BENCH=1 swift test -c release
/// -Xswiftc -enable-testing --filter "StreamingBenchmark|ReleaseFidelity"`).
/// It drives each unit's updateParams / applyModulation / process (no lane
/// or send gate; those are proven in debug) and takes its audibility peak
/// from the left channel. The unmodulated cases sweep params; the
/// modulated cases (Modal and Spring, where the fused sin / cos sites are:
/// Modal's bank rebuild under a TONE / INHARM offset, through its 32-sample
/// bank ramp on blocks that are not a multiple of 32, and Spring's BOUNCE
/// rotation) drive a non-zero offset row through `gdsp_reverb_modulate`
/// against the Swift `applyModulation`, and prove the offsets changed the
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

    static func make(_ type: Int, _ sr: Int) -> ReverbEffect {
        switch type {
        case 1: return FDNReverb(sampleRate: sr)
        case 2: return SpringReverb(sampleRate: sr)
        case 3: return DiffusionReverb(sampleRate: sr)
        case 4: return GranularReverb(sampleRate: sr)
        case 5: return PlateReverb(sampleRate: sr)
        default: return ModalReverb(sampleRate: sr)
        }
    }

    /// Returns (blocks, blocks differing, samples differing, peak |diff|, peak level).
    static func run(type: Int, sr: Int, blocks: Int, frames: Int, params: (Int, inout LCG) -> [String: Double])
        -> (Int, Int, Int, Float, Float) {
        let m = runModulated(type: type, sr: sr, blocks: blocks, frames: frames, params: { b, g in params(b, &g) },
                             mod: nil)
        return (m.blocks, m.badBlocks, m.badSamples, m.peakDiff, m.peak)
    }

    struct Result: CustomStringConvertible {
        var blocks = 0, badBlocks = 0, badSamples = 0
        var peakDiff: Float = 0, peak: Float = 0
        /// Samples where the modulated C++ output differs from an
        /// unmodulated C++ unit (0 without `mod`).
        var modChanged = 0
        var description: String {
            "(\(blocks), \(badBlocks), \(badSamples), \(peakDiff), \(peak)) modChanged \(modChanged)"
        }
    }

    /// Per block: `params` (nil: no update), then the `mod` offsets (nil
    /// closure: no modulation at all) on both sides, then process; Swift
    /// and C++ compared by bit pattern.
    static func runModulated(type: Int, sr: Int, blocks: Int, frames: Int,
                             params: (Int, inout LCG) -> [String: Double]?,
                             mod: ((Int, inout LCG) -> [ModTarget: Double])?) -> Result {
        let sw = make(type, sr)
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
        for b in 0..<blocks {
            if let p = params(b, &prng) {
                sw.updateParams(p)
                var cp = GDSPReverbParams(type: type, params: p)
                gdsp_reverb_update(cu, &cp)
                gdsp_reverb_update(plain, &cp)
            }
            if let mod {
                row.initialize(repeating: 0, count: ModTarget.count)
                for (t, v) in mod(b, &mrng) { row[t.index] = v }
                sw.applyModulation(FXModulation(storage: UnsafePointer(row)))
                gdsp_reverb_modulate(cu, row)
                gdsp_reverb_modulate(plain, nil)
            }
            for i in 0..<frames {
                // bursts: input for 3 of 4 blocks
                let on: Float = b % 4 == 3 ? 0 : 1
                l[i] = rng.next() * on; r[i] = rng.next() * on
            }
            cl = l; cr = r; pl = l; pr = r
            sw.process(left: &l, right: &r, frameCount: frames, sampleRate: sr)
            cl.withUnsafeMutableBufferPointer { a in cr.withUnsafeMutableBufferPointer { c in
                gdsp_reverb_process(cu, a.baseAddress, c.baseAddress, Int32(frames)) } }
            if mod != nil {
                pl.withUnsafeMutableBufferPointer { a in pr.withUnsafeMutableBufferPointer { c in
                    gdsp_reverb_process(plain, a.baseAddress, c.baseAddress, Int32(frames)) } }
            }
            var bad = 0
            for i in 0..<frames {
                if l[i].bitPattern != cl[i].bitPattern { bad += 1; res.peakDiff = max(res.peakDiff, abs(l[i] - cl[i])) }
                if r[i].bitPattern != cr[i].bitPattern { bad += 1; res.peakDiff = max(res.peakDiff, abs(r[i] - cr[i])) }
                res.peak = max(res.peak, abs(l[i]))
                if mod != nil, cl[i].bitPattern != pl[i].bitPattern || cr[i].bitPattern != pr[i].bitPattern {
                    res.modChanged += 1
                }
            }
            if bad > 0 { res.badBlocks += 1; res.badSamples += bad }
        }
        return res
    }

    @Test("release Swift vs C++", arguments: [44100, 48000, 96000])
    func reverbs(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        // Modal: every integer tone 20...4000, presets cycling, inharm / decay / damping / drive random.
        let modal = Self.run(type: 6, sr: sr, blocks: 3981 * 5, frames: 64) { b, g in
            ["rv_tone": Double(20 + b / 5), "rv_modes": Double(b % 5), "rv_inharm": g.unit(),
             "rv_decay": 0.3 + g.unit() * 9.7, "rv_damping": g.unit(), "rv_drive": 0.5 + g.unit() * 2.5, "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Modal: \(modal)")
        #expect(modal.1 == 0 && modal.4 > 0.01)
        let spring = Self.run(type: 2, sr: sr, blocks: 4004, frames: 128) { b, g in
            ["rv_bounce": Double(b % 1001) / 1000, "rv_tension": 0.1 + g.unit() * 0.8, "rv_drive": 0.5 + g.unit() * 2.5,
             "rv_decay": 0.5 + g.unit() * 5, "rv_tone": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Spring: \(spring)")
        #expect(spring.1 == 0 && spring.4 > 0.01)
        let plate = Self.run(type: 5, sr: sr, blocks: 3000, frames: 128) { b, g in
            ["rv_size": 0.3 + g.unit() * 1.7, "rv_mod": g.unit(), "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_low_cut": 20 + g.unit() * 480, "rv_diffusion": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Plate: \(plate)")
        #expect(plate.1 == 0 && plate.4 > 0.01)
        let gran = Self.run(type: 4, sr: sr, blocks: 3000, frames: 128) { b, g in
            ["rv_pitch": -12 + g.unit() * 24, "rv_size": 0.3 + g.unit() * 1.7, "rv_decay": 0.3 + g.unit() * 9,
             "rv_density": g.unit(), "rv_spread": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Granular: \(gran)")
        #expect(gran.1 == 0 && gran.4 > 0.01)
        let fdn = Self.run(type: 1, sr: sr, blocks: 3000, frames: 128) { b, g in
            ["rv_size": 0.3 + g.unit() * 2.5, "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_predelay": g.unit() * 100, "rv_low_cut": 20 + g.unit() * 480, "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) FDN: \(fdn)")
        #expect(fdn.1 == 0 && fdn.4 > 0.01)
        let diff = Self.run(type: 3, sr: sr, blocks: 3000, frames: 128) { b, g in
            ["rv_size": 0.3 + g.unit() * 1.7, "rv_decay": 0.3 + g.unit() * 9, "rv_damping": g.unit(),
             "rv_mod": g.unit(), "rv_diffusion": g.unit(), "rv_mix": 1]
        }
        print("RELEASE FIDELITY sr \(sr) Diffusion: \(diff)")
        #expect(diff.1 == 0 && diff.4 > 0.01)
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

    @Test("release Swift vs C++ under modulation", arguments: [44100, 48000, 96000])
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
            }, mod: { b, g in Self.offsets(modalTargets, b, &g) })
            print("RELEASE FIDELITY sr \(sr) Modal modulated, blocks of \(frames): \(modal)")
            #expect(modal.badBlocks == 0 && modal.peak > 0.01 && modal.modChanged > 0)
        }
        // Modal TONE / INHARM alone (the bank rebuild's sin(w0) sites), so
        // modChanged cannot come from the MIX or DRIVE offsets.
        let bank = Self.runModulated(type: 6, sr: sr, blocks: 4000, frames: 100, params: { b, g in
            guard b % 40 == 0 else { return nil }
            return ["rv_tone": 20 + g.unit() * 3980, "rv_modes": Double((b / 40) % 5), "rv_inharm": g.unit(),
                    "rv_decay": 0.3 + g.unit() * 9.7, "rv_mix": 1]
        }, mod: { b, g in Self.offsets([.rvTone, .rvInharm], b, &g) })
        print("RELEASE FIDELITY sr \(sr) Modal TONE / INHARM modulated: \(bank)")
        #expect(bank.badBlocks == 0 && bank.peak > 0.01 && bank.modChanged > 0)
        // Spring: BOUNCE offsets over the whole base sweep, plus every
        // other Spring target.
        let springTargets: [ModTarget] = [.rvBounce, .rvTension, .rvDecay, .rvTone, .rvDrive, .rvDamping, .rvMix]
        let spring = Self.runModulated(type: 2, sr: sr, blocks: 4000, frames: 128, params: { b, g in
            guard b % 40 == 0 else { return nil }
            return ["rv_bounce": g.unit(), "rv_tension": 0.1 + g.unit() * 0.8, "rv_drive": 0.5 + g.unit() * 2.5,
                    "rv_decay": 0.5 + g.unit() * 5, "rv_tone": g.unit(), "rv_damping": g.unit(),
                    "rv_mix": 0.5 + g.unit() * 0.5]
        }, mod: { b, g in Self.offsets(springTargets, b, &g) })
        print("RELEASE FIDELITY sr \(sr) Spring modulated: \(spring)")
        #expect(spring.badBlocks == 0 && spring.peak > 0.01 && spring.modChanged > 0)
        // Spring BOUNCE alone, a fine offset sweep on a mid base.
        let bounce = Self.runModulated(type: 2, sr: sr, blocks: 2002, frames: 128, params: { b, _ in
            b == 0 ? ["rv_bounce": 0.5, "rv_mix": 1] : nil
        }, mod: { b, _ in [.rvBounce: Double(b % 1001) / 500 - 1] })
        print("RELEASE FIDELITY sr \(sr) Spring BOUNCE modulated: \(bounce)")
        #expect(bounce.badBlocks == 0 && bounce.peak > 0.01 && bounce.modChanged > 0)
    }

    @Test("release Swift vs C++: Per-Band delay", arguments: [44100, 48000, 96000])
    func perBand(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        for bands in 2...4 {
            let p: [String: Double] = ["dl_bands": Double(bands), "dl_mix": 1, "dl_feedback": 0.6]
            let sw = PerBandDelay(sampleRate: sr)
            sw.updateParams(p)
            let cu = gdsp_delay_create(3, Int32(sr))!
            let bank = gdsp_delay_bank_create(Int32(bands), Int32(sr))!
            defer { gdsp_delay_destroy(cu); gdsp_delay_bank_destroy(bank) }
            var cp = GDSPDelayParams(type: 3, params: p, bank: bank)
            gdsp_delay_update(cu, &cp)
            var rng = LCG(s: 99)
            var bad = 0
            var peak: Float = 0
            let frames = 256
            var l = [Float](repeating: 0, count: frames), r = l
            for _ in 0..<400 {
                for i in 0..<frames { l[i] = rng.next(); r[i] = rng.next() }
                var cl = l, cr = r
                sw.process(left: &l, right: &r, frameCount: frames, sampleRate: sr)
                cl.withUnsafeMutableBufferPointer { a in cr.withUnsafeMutableBufferPointer { c in
                    gdsp_delay_process(cu, a.baseAddress, c.baseAddress, Int32(frames)) } }
                for i in 0..<frames {
                    if l[i].bitPattern != cl[i].bitPattern || r[i].bitPattern != cr[i].bitPattern { bad += 1 }
                    peak = max(peak, abs(l[i]))
                }
            }
            print("RELEASE FIDELITY sr \(sr) PerBand \(bands): bad \(bad) peak \(peak)")
            #expect(bad == 0 && peak > 0.01)
        }
    }
}

// MARK: - The master bus (FX to C++ item 4, Task 15)

/// The master stages, the full chain and pass 4 in the release build:
/// every Swift master effect against its one-stage C++ unit, the six-stage
/// `MasterBusChain` in `referenceMode` against the C++ bus (and through
/// `processPass4`, with the master lane, the soft clip and the peaks), and
/// the portable tanh, whose soft-clip loops are vectorised here. Every
/// comparison is by bit pattern; every case asserts it engaged.
extension ReleaseFidelityTests {
    typealias Signal = (l: [Float], r: [Float])

    static let masterStageNames: [(type: Int32, name: String)] = [
        (Int32(GDSP_MASTER_COMPRESSOR), "Compressor"), (Int32(GDSP_MASTER_TAPE), "Tape"),
        (Int32(GDSP_MASTER_TRANSFORMER), "Transformer"), (Int32(GDSP_MASTER_VALVE), "Valve"),
        (Int32(GDSP_MASTER_CONSOLE), "Console"), (Int32(GDSP_MASTER_LIMITER), "Limiter"),
    ]

    static func masterEffect(_ type: Int32, _ sr: Int) -> MasterBusEffect {
        switch Int(type) {
        case Int(GDSP_MASTER_COMPRESSOR): return BusCompressor()
        case Int(GDSP_MASTER_TAPE): return TapeMachine(sampleRate: sr)
        case Int(GDSP_MASTER_TRANSFORMER): return TransformerSaturation(sampleRate: sr)
        case Int(GDSP_MASTER_VALVE): return ValveAmplifier(sampleRate: sr)
        case Int(GDSP_MASTER_CONSOLE): return ConsoleBusAccumulation(sampleRate: sr)
        default: return BusLimiter()
        }
    }

    /// Each key's range (GroovyPreset's, the Swift clamps; as
    /// `MasterFidelityTests.*Ends`, which this target cannot import).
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

    /// Each stage's hot settings (as `MasterFidelityTests.*Hot`).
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
        var blocks = 0, badBlocks = 0, badSamples = 0
        var meterBad = 0
        /// Non-finite samples in the C++ output.
        var nonFinite = 0
        var peakDiff: Float = 0, peak: Float = 0
        /// Peak |out - input delayed by the latency|, in dB.
        var engagedDB = -Double.infinity
        /// The largest gain reduction either side reported.
        var maxGR: Float = 0
        var engaged: Bool { engagedDB > -40 }
        var description: String {
            "\(blocks) blocks, \(badSamples) differing samples in \(badBlocks) blocks, meters differ in \(meterBad), "
                + "peak \(peak), engaged \(engagedDB) dB, max GR \(maxGR)"
        }
    }

    /// `input` in `blocks` blocks of `frames` through the Swift effect of
    /// `type` and a one-stage C++ unit: per block `params` (nil: no
    /// update), a reset when `reset(b)`, then process; samples compared by
    /// bit pattern, the Compressor's and Limiter's meters too where
    /// `meters(b)`.
    static func runMasterStage(type: Int32, sr: Int, blocks: Int, frames: Int, input: Signal,
                               params: (Int, inout LCG) -> [String: Double]?,
                               reset: (Int) -> Bool = { _ in false },
                               meters: (Int) -> Bool = { _ in true }) -> MasterResult {
        let sw = masterEffect(type, sr)
        var t = type
        let cu = gdsp_master_unit_create(&t, 1, Int32(sr))!
        defer { gdsp_master_unit_destroy(cu) }
        var prng = LCG(s: 0x3A57 + UInt64(type) * 131 + UInt64(sr))
        var res = MasterResult(blocks: blocks)
        let lat = masterLatency(type)
        var engaged: Float = 0
        for b in 0..<blocks {
            if let p = params(b, &prng) {
                sw.updateParams(p)
                var cp = GDSPMasterParams(p)
                gdsp_master_unit_update(cu, 0, &cp)
            }
            if reset(b) {
                sw.reset()
                gdsp_master_unit_reset(cu, 0)
            }
            let start = b * frames
            var l = Array(input.l[start..<(start + frames)]), r = Array(input.r[start..<(start + frames)])
            var cl = l, cr = r
            sw.process(left: &l, right: &r, frameCount: frames, sampleRate: sr)
            cl.withUnsafeMutableBufferPointer { a in cr.withUnsafeMutableBufferPointer { c in
                gdsp_master_unit_process(cu, 0, a.baseAddress, c.baseAddress, Int32(frames)) } }
            var bad = 0
            for i in 0..<frames {
                if l[i].bitPattern != cl[i].bitPattern { bad += 1; res.peakDiff = max(res.peakDiff, abs(l[i] - cl[i])) }
                if r[i].bitPattern != cr[i].bitPattern { bad += 1; res.peakDiff = max(res.peakDiff, abs(r[i] - cr[i])) }
                if cl[i].isFinite { res.peak = max(res.peak, abs(cl[i])) } else { res.nonFinite += 1 }
                if !cr[i].isFinite { res.nonFinite += 1 }
                let j = start + i - lat
                let x: Float = j >= 0 ? input.l[j] : 0
                if cl[i].isFinite && x.isFinite { engaged = max(engaged, abs(cl[i] - x)) }
            }
            if bad > 0 { res.badBlocks += 1; res.badSamples += bad }
            if masterMeters(type) {
                let s: Float = (sw as? BusCompressor)?.gainReductionDb ?? (sw as? BusLimiter)?.gainReductionDb ?? 0
                let c = gdsp_master_unit_gain_reduction(cu, type)
                if meters(b) && s.bitPattern != c.bitPattern { res.meterBad += 1 }
                if s.isFinite { res.maxGR = max(res.maxGR, s) }
                if c.isFinite { res.maxGR = max(res.maxGR, c) }
            }
        }
        res.engagedDB = engaged == 0 ? -.infinity : 20 * log10(Double(engaged))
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

    @Test("release Swift vs C++: every master stage", arguments: [44100, 48000, 96000])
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
                                        reset: { $0 % 500 == 250 })
            print("RELEASE FIDELITY master \(name) \(sr): \(r.blocks) blocks, \(r.badSamples) differing (\(r))")
            #expect(r.badSamples == 0 && r.meterBad == 0, "\(name) \(sr): \(r)")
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
        })
        print("RELEASE FIDELITY master Valve BIAS / TUBE sweep \(sr): \(v.blocks) blocks, \(v.badSamples) differing (\(v))")
        #expect(v.badSamples == 0, "Valve sweep \(sr): \(v)")
        Self.expectStageEngaged(valve, v, "Valve sweep \(sr)")
    }

    /// The non-finite input values: NaN, a payload NaN, -NaN, +inf, -inf.
    static let masterNonFinite: [Float] = [.nan, Float(bitPattern: 0x7FC0_1234), -.nan, .infinity, -.infinity]

    /// As `MasterFidelity.runNonFiniteInput`, in release (the NaN payload's
    /// operand order is build-config sensitive): 30 blocks of 512 of hot
    /// input with the stage's hot params, block 5 seeded with non-finite
    /// samples on both channels, each value alone and three mixed orders;
    /// bit for bit, NaN payloads included. The meters are compared only
    /// before the non-finite block (a NaN meter reading differs by design,
    /// ruling 16).
    @Test("release Swift vs C++: non-finite input through every master stage", arguments: [44100, 48000, 96000])
    func masterNonFiniteInput(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let v = Self.masterNonFinite
        let orders: [(String, [Float])] = v.map { ("\($0) (0x\(String($0.bitPattern, radix: 16))) alone", [$0]) }
            + [("NaN first", v), ("inf first", [v[3], v[4], v[0], v[1], v[2]]),
               ("payload first", [v[1], v[3], v[2], v[4], v[0]])]
        for (type, name) in Self.masterStageNames {
            var total = 0, nonFinite = 0
            for (label, values) in orders {
                var input = Self.masterHot(frames: 30 * 512, sr: sr, seed: 0xC0 + UInt64(type))
                for (k, i) in stride(from: 5 * 512, to: 5 * 512 + 40, by: 3).enumerated() {
                    input.l[i] = values[k % values.count]
                    input.r[i] = values[(k + 1) % values.count]
                }
                let hot = Self.masterHotParams[type]!
                let r = Self.runMasterStage(type: type, sr: sr, blocks: 30, frames: 512, input: input,
                                            params: { b, _ in b == 0 ? hot : nil }, meters: { $0 < 5 })
                #expect(r.badSamples == 0 && r.meterBad == 0, "\(name) \(sr) \(label): \(r)")
                #expect(r.peak > 0.01, "\(name) \(sr) \(label): silent")
                total += r.badSamples
                nonFinite += r.nonFinite
            }
            print("RELEASE FIDELITY master \(name) non-finite input \(sr): \(orders.count) renders of 30 blocks, "
                  + "\(total) differing, \(nonFinite) non-finite output samples")
            // Only the Limiter sanitises: its brickwall clamp
            // (`max(-c, min(c, x))`, Swift's operand order) maps NaN and
            // +-inf to the ceiling. Every other stage passes the non-finite
            // values on, so the comparison above covered NaN payloads and
            // infinities in their output.
            if type == Int32(GDSP_MASTER_LIMITER) {
                #expect(nonFinite == 0, "\(name) \(sr): the brickwall clamp let \(nonFinite) non-finite samples out")
            } else {
                #expect(nonFinite > 0, "\(name) \(sr): no non-finite output, the NaN comparison is vacuous")
            }
        }
    }
}

// MARK: - The full chain and pass 4 in release

extension ReleaseFidelityTests {
    /// The six stages in `makeMasterBusChain` order.
    static func sixStages(_ sr: Int) -> [MasterBusEffect] {
        [BusCompressor(), TapeMachine(sampleRate: sr), TransformerSaturation(sampleRate: sr),
         ValveAmplifier(sampleRate: sr), ConsoleBusAccumulation(sampleRate: sr), BusLimiter()]
    }

    /// Every master key drawn inside its range.
    static func drawAllMaster(_ g: inout LCG, log: DrawLog? = nil) -> [String: Double] {
        var p: [String: Double] = [:]
        for (type, _) in masterStageNames { p.merge(drawMaster(type, &g)) { $1 } }
        log?.record(p)
        return p
    }

    static func masterChain(_ sr: Int, reference: Bool) -> MasterBusChain {
        let c = MasterBusChain(sampleRate: sr)
        c.referenceMode = reference
        c.effects = sixStages(sr)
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
                ? [BusLimiter(), ValveAmplifier(sampleRate: sr), BusCompressor(), TapeMachine(sampleRate: sr)]
                : sixStages(sr)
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

    @Test("release reference vs C++: the six-stage master chain", arguments: [44100, 48000, 96000])
    func masterFullChain(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let blocks = 2000, frames = 512
        let input = Self.masterHot(frames: blocks * frames, sr: sr, seed: 0xF00 + UInt64(sr))
        let ref = Self.masterChain(sr, reference: true), cpp = Self.masterChain(sr, reference: false)
        var gr = LCG(s: 0xCAFE), gc = LCG(s: 0xCAFE)
        let draws = DrawLog()
        var res = MasterResult(blocks: blocks)
        var engaged: Float = 0
        var compGR = false, limGR = false
        for b in 0..<blocks {
            Self.chainPublish(b, ref, sr: sr, &gr)
            Self.chainPublish(b, cpp, sr: sr, &gc, log: draws)
            let start = b * frames
            var l = Array(input.l[start..<(start + frames)]), r = Array(input.r[start..<(start + frames)])
            var cl = l, cr = r
            ref.process(left: &l, right: &r, frameCount: frames, sampleRate: sr)
            cpp.process(left: &cl, right: &cr, frameCount: frames, sampleRate: sr)
            var bad = 0
            for i in 0..<frames {
                if l[i].bitPattern != cl[i].bitPattern { bad += 1; res.peakDiff = max(res.peakDiff, abs(l[i] - cl[i])) }
                if r[i].bitPattern != cr[i].bitPattern { bad += 1; res.peakDiff = max(res.peakDiff, abs(r[i] - cr[i])) }
                res.peak = max(res.peak, abs(cl[i]))
                engaged = max(engaged, abs(cl[i] - input.l[start + i]))
            }
            if bad > 0 { res.badBlocks += 1; res.badSamples += bad }
            let m = Self.chainMeters(cpp)
            if Self.chainMeters(ref) != m { res.meterBad += 1 }
            if Float(bitPattern: m[0]) > 0 { compGR = true }
            if Float(bitPattern: m[1]) > 0 { limGR = true }
            res.maxGR = max(res.maxGR, Float(bitPattern: m[0]), Float(bitPattern: m[1]))
        }
        res.engagedDB = engaged == 0 ? -.infinity : 20 * log10(Double(engaged))
        print("RELEASE FIDELITY master full chain \(sr): \(res.blocks) blocks, \(res.badSamples) differing (\(res))")
        #expect(res.badSamples == 0 && res.meterBad == 0, "full chain \(sr): \(res)")
        #expect(res.peak > 0.01 && res.engaged, "full chain \(sr): not engaged (\(res))")
        #expect(compGR && limGR, "full chain \(sr): compressor \(compGR), limiter \(limGR) meters never moved")
        draws.expectCovered("full chain \(sr)")
        // Non-vacuity: the reference's C++ bus never ran, the C++ one ran
        // every frame.
        #expect(ref.busProbe().processedFrames == 0, "full chain \(sr): the reference's C++ bus ran")
        #expect(cpp.busProbe().processedFrames == Int64(blocks * frames), "full chain \(sr): C++ bus frames")
    }

    /// One side of pass 4: a master chain, a track-FX chain with the
    /// master lane's filter, crush and stutter on, buffers and a meter.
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

        init(sr: Int, reference: Bool) {
            chain = ReleaseFidelityTests.masterChain(sr, reference: reference)
            fx = TrackFXChain(sampleRate: sr)
            fx.referenceMode = reference
            var s = FXState()
            s.filterOn = true; s.filterFreq = 3200; s.filterRes = 3
            s.crushOn = true; s.crushBits = 10; s.crushRate = 2
            s.stutterOn = true; s.stutterLen = 1
            fx.adopt(lane: TrackFXChain.masterLane, s.controls)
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
    /// soft clip, the peaks, the copy) against the Swift reference pass 4,
    /// in release, with the chain's publishes, odd block sizes and a BPM
    /// change on the master stutter's grid.
    @Test("release reference vs C++: pass 4", arguments: [44100, 48000, 96000])
    func masterPass4(sr: Int) {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        let sizes = [512, 333, 64, 1, 4096, 17]
        let blocks = 1200
        let frames = (0..<blocks).map { sizes[$0 % sizes.count] }
        let input = Self.masterHot(frames: frames.reduce(0, +), sr: sr, seed: 0x9A55 + UInt64(sr))
        let ref = Pass4Side(sr: sr, reference: true), cpp = Pass4Side(sr: sr, reference: false)
        var gr = LCG(s: 0xBEEF), gc = LCG(s: 0xBEEF)
        let draws = DrawLog()
        var start = 0
        for b in 0..<blocks {
            Self.chainPublish(b, ref.chain, sr: sr, &gr)
            Self.chainPublish(b, cpp.chain, sr: sr, &gc, log: draws)
            let n = frames[b]
            let step = b < blocks / 2 ? 700 : 911
            ref.block(input.l[start..<(start + n)], input.r[start..<(start + n)], stepSamples: step)
            cpp.block(input.l[start..<(start + n)], input.r[start..<(start + n)], stepSamples: step)
            start += n
        }
        let masterBad = Self.countDiffering(ref.masterOut, cpp.masterOut)
        let outBad = Self.countDiffering(ref.out, cpp.out)
        let peakBad = zip(ref.peaks, cpp.peaks).filter { $0 != $1 }.count
        let meterBad = zip(ref.meters, cpp.meters).filter { $0 != $1 }.count
        let peak = cpp.out.l.reduce(Float(0)) { max($0, abs($1)) }
        print("RELEASE FIDELITY master pass 4 \(sr): \(blocks) blocks, \(masterBad + outBad) differing "
              + "(master \(masterBad), device \(outBad), peaks \(peakBad), meters \(meterBad), peak \(peak))")
        #expect(masterBad == 0 && outBad == 0 && peakBad == 0 && meterBad == 0, "pass 4 \(sr)")
        #expect(Self.countDiffering(cpp.out, cpp.masterOut) == 0, "pass 4 \(sr): device buffers hold the master")
        #expect(peak > 0.01, "pass 4 \(sr): silent")
        draws.expectCovered("pass 4 \(sr)")
        #expect(ref.chain.busProbe().processedFrames == 0, "pass 4 \(sr): the reference's C++ bus ran")
        #expect(cpp.chain.busProbe().processedFrames == Int64(start), "pass 4 \(sr): C++ bus frames")
        let cl = cpp.fx.cppProbe(lane: TrackFXChain.masterLane)
        let rl = ref.fx.cppProbe(lane: TrackFXChain.masterLane)
        #expect(cl.stutterCaptured || cl.stutterCaptureCount > 0 || cl.crushCounter != 0,
                "pass 4 \(sr): the C++ master lane never ran")
        #expect(!rl.stutterCaptured && rl.stutterCaptureCount == 0 && rl.crushCounter == 0,
                "pass 4 \(sr): the reference's C++ master lane ran")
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
    /// pattern in [-10, 10] and every 31st in [0, 18] (exp), the specials,
    /// and the soft-clip loops (vectorised here) at lengths 1, 3, 7, 513,
    /// 4096 and offsets 0...3: `gdsp_soft_clip`, `PortableTanh.softClip`
    /// and the scalar `PortableTanh.tanh(x) * Const.softClipCeiling` all
    /// bit-equal.
    @Test("release Swift vs C++: the portable tanh and the soft-clip loops")
    func portableTanhRelease() {
        guard ProcessInfo.processInfo.environment["GROOVY_BENCH"] == "1" else { return }
        var goldenBad = 0
        for (inBits, outBits) in Self.tanhGolden {
            let x = Float(bitPattern: inBits)
            if PortableTanh.tanh(x).bitPattern != outBits { goldenBad += 1 }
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
        var tanhBad = 0
        for x in sweep + Self.tanhSpecials where PortableTanh.tanh(x).bitPattern != gdsp_portable_tanh(x).bitPattern {
            tanhBad += 1
        }
        var expBad = 0, expCount = 0
        b = 0
        while b <= Float(18).bitPattern {
            let x = Float(bitPattern: b)
            if PortableTanh.exp(x).bitPattern != gdsp_portable_exp(x).bitPattern { expBad += 1 }
            expCount += 1
            b &+= 31
        }
        print("RELEASE FIDELITY portable tanh scalar: \(sweep.count + Self.tanhSpecials.count) values, \(tanhBad) differing; "
              + "exp: \(expCount) values, \(expBad) differing")
        #expect(tanhBad == 0 && expBad == 0)
        // Specials behave in release as in debug.
        let payload = Float(bitPattern: 0x7FC0_1234)
        #expect(PortableTanh.tanh(payload).bitPattern == payload.bitPattern)
        #expect(PortableTanh.tanh(-0.0).bitPattern == (-0.0 as Float).bitPattern)
        #expect(PortableTanh.tanh(.infinity) == 1 && PortableTanh.tanh(-.infinity) == -1)

        let values = sweep + Self.tanhSpecials
        let ceiling = Const.softClipCeiling
        let expected = values.map { PortableTanh.tanh($0) * ceiling }
        let capacity = 4096 + 8
        let swiftBuf = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        let cppBuf = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
        defer { swiftBuf.deallocate(); cppBuf.deallocate() }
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
                        for i in 0..<n {
                            swiftBuf[offset + i] = values[start + i]
                            cppBuf[offset + i] = values[start + i]
                        }
                        PortableTanh.softClip(swiftBuf + offset, count: n)
                        gdsp_soft_clip(cppBuf + offset, Int32(n))
                        for i in 0..<n {
                            let e = expected[start + i].bitPattern
                            if swiftBuf[offset + i].bitPattern != e || cppBuf[offset + i].bitPattern != e {
                                mismatches += 1
                            }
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
