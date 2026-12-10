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
