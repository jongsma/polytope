import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 4: the C++ master stages against their stored
/// `master-stage` fixtures (post-migration clean-up A). The frame (params,
/// stage types, the shared Swift-exact biquad, the unit's create guards);
/// then one section per stage on the shared pattern (`MasterRender`).
@Suite("Master stage fixtures")
struct MasterFixtureTests {

    // MARK: Frame

    /// The six effects in chain order.
    static func allEffects() -> [MasterStage] {
        [.compressor(), .tape(), .transformer(), .valve(), .console(), .limiter()]
    }

    @Test("The key table covers every master effect's params, in the C index order")
    func paramKeysCoverEveryEffect() {
        let union = Self.allEffects().reduce(into: Set<String>()) { $0.formUnion($1.defaultParams.keys) }
        #expect(Set(MasterParams.keys) == union)
        #expect(MasterParams.keys.count == Int(GDSP_MASTER_PARAM_COUNT))
        #expect(Set(MasterParams.keys).count == MasterParams.keys.count)
        #expect(GDSP_MP_COMP_THRESHOLD == 0)
        #expect(GDSP_MP_LIM_DRIVE == 41)
        // Every GDSP_MP_* enumerator against its key (the full table).
        let table: [(Int, String)] = [
            (Int(GDSP_MP_COMP_THRESHOLD), "comp_threshold"), (Int(GDSP_MP_COMP_RATIO), "comp_ratio"),
            (Int(GDSP_MP_COMP_ATTACK), "comp_attack"), (Int(GDSP_MP_COMP_RELEASE), "comp_release"),
            (Int(GDSP_MP_COMP_MAKEUP), "comp_makeup"), (Int(GDSP_MP_COMP_MIX), "comp_mix"),
            (Int(GDSP_MP_TAPE_DRIVE), "tape_drive"), (Int(GDSP_MP_TAPE_SAT_A), "tape_sat_a"),
            (Int(GDSP_MP_TAPE_SAT_K), "tape_sat_k"), (Int(GDSP_MP_TAPE_HEAD_BUMP), "tape_head_bump"),
            (Int(GDSP_MP_TAPE_WOW), "tape_wow"), (Int(GDSP_MP_TAPE_FLUTTER), "tape_flutter"),
            (Int(GDSP_MP_TAPE_NOISE), "tape_noise"), (Int(GDSP_MP_TAPE_MIX), "tape_mix"),
            (Int(GDSP_MP_TAPE_SPEED), "tape_speed"),
            (Int(GDSP_MP_XFORM_DRIVE), "xform_drive"), (Int(GDSP_MP_XFORM_SAT), "xform_sat"),
            (Int(GDSP_MP_XFORM_HP), "xform_hp"), (Int(GDSP_MP_XFORM_RESONANCE), "xform_resonance"),
            (Int(GDSP_MP_XFORM_HARMONIC), "xform_harmonic"), (Int(GDSP_MP_XFORM_FLUX_LEAK), "xform_flux_leak"),
            (Int(GDSP_MP_XFORM_MIX), "xform_mix"), (Int(GDSP_MP_XFORM_CORE), "xform_core"),
            (Int(GDSP_MP_VALVE_DRIVE), "valve_drive"), (Int(GDSP_MP_VALVE_BIAS), "valve_bias"),
            (Int(GDSP_MP_VALVE_SAG_AMT), "valve_sag_amt"), (Int(GDSP_MP_VALVE_SAG_ATK), "valve_sag_atk"),
            (Int(GDSP_MP_VALVE_SAG_REL), "valve_sag_rel"), (Int(GDSP_MP_VALVE_EVEN), "valve_even"),
            (Int(GDSP_MP_VALVE_OUT_GAIN), "valve_out_gain"), (Int(GDSP_MP_VALVE_MIX), "valve_mix"),
            (Int(GDSP_MP_VALVE_TUBE), "valve_tube"),
            (Int(GDSP_MP_BUS_SLEW), "bus_slew"), (Int(GDSP_MP_BUS_CHANNELS), "bus_channels"),
            (Int(GDSP_MP_BUS_DRIVE), "bus_drive"), (Int(GDSP_MP_BUS_ASYM), "bus_asym"),
            (Int(GDSP_MP_BUS_DENSITY), "bus_density"), (Int(GDSP_MP_BUS_AIR_FREQ), "bus_air_freq"),
            (Int(GDSP_MP_BUS_AIR_GAIN), "bus_air_gain"), (Int(GDSP_MP_BUS_MIX), "bus_mix"),
            (Int(GDSP_MP_LIM_CEILING), "lim_ceiling"), (Int(GDSP_MP_LIM_DRIVE), "lim_drive"),
        ]
        #expect(table.count == Int(GDSP_MASTER_PARAM_COUNT))
        #expect(table.map(\.0) == Array(0..<Int(GDSP_MASTER_PARAM_COUNT)))
        for (i, key) in table { #expect(MasterParams.keys[i] == key, "GDSP_MP index \(i)") }
    }

    @Test("GDSPMasterParams holds every key with its present bit; others are absent")
    func paramsRoundTrip() {
        var full: [String: Double] = [:]
        for (k, key) in MasterParams.keys.enumerated() { full[key] = Double(k) * 1.5 - 7.25 }
        let p = GDSPMasterParams(full)
        #expect(p.present == (UInt64(1) << 42) - 1)
        withUnsafeBytes(of: p.v) { raw in
            let v = raw.bindMemory(to: Double.self)
            for k in 0..<MasterParams.keys.count {
                #expect(v[k].bitPattern == (Double(k) * 1.5 - 7.25).bitPattern)
            }
        }

        let empty = GDSPMasterParams([:])
        #expect(empty.present == 0)
        withUnsafeBytes(of: empty.v) { raw in
            #expect(raw.bindMemory(to: Double.self).allSatisfy { $0 == 0 })
        }

        let junk = GDSPMasterParams(["comp_bypass": 1, "tape_bypass": 0, "valve_bypass": 1,
                                     "rv_mix": 0.5, "nonsense": .nan])
        #expect(junk.present == 0)

        let some = GDSPMasterParams(["lim_drive": 6, "comp_threshold": -24, "comp_bypass": 1])
        #expect(some.present == (UInt64(1) << 41) | 1)
        withUnsafeBytes(of: some.v) { raw in
            let v = raw.bindMemory(to: Double.self)
            #expect(v[0] == -24)
            #expect(v[41] == 6)
            #expect(v[1] == 0)
        }
    }

    @Test("GDSPMasterConfig carries a chain config's flags, bypass, reset counts and params")
    func configFromChain() {
        var c = MasterBusChain.Config()
        c.effects = Self.allEffects()
        c.bypass = [false, true, true, false, true, false]
        c.resetGen = [0, 3, 0, 7, 0, 1]
        c.chainGen = 9
        let empty = GDSPMasterConfig(c)
        #expect(empty.hasParams == 0)
        #expect(empty.chainGen == 9)
        #expect(empty.bypassCount == 6)
        #expect(empty.resetGenCount == 6)
        withUnsafeBytes(of: empty.bypass) { raw in
            #expect(Array(raw.bindMemory(to: Int32.self).prefix(6)) == [0, 1, 1, 0, 1, 0])
        }
        withUnsafeBytes(of: empty.resetGen) { raw in
            #expect(Array(raw.bindMemory(to: UInt32.self).prefix(6)) == [0, 3, 0, 7, 0, 1])
        }
        #expect(empty.params.present == 0)

        c.params = ["comp_bypass": 1]
        let bypassOnly = GDSPMasterConfig(c)
        #expect(bypassOnly.hasParams == 1)  // Swift !params.isEmpty, the bypass keys included
        #expect(bypassOnly.params.present == 0)

        c.params = ["tape_speed": 2]
        #expect(GDSPMasterConfig(c).params.present == UInt64(1) << UInt64(GDSP_MP_TAPE_SPEED))
    }

    // MARK: Shared Swift-exact biquad

    /// The C++ coefficients of `kind`, as bit patterns.
    private static func cpp(_ kind: Int32, _ f: Float, _ g: Float, _ q: Float, _ sr: Float) -> [UInt32] {
        var out = [Float](repeating: .nan, count: 5)
        gdsp_master_biquad(kind, f, g, q, sr, &out)
        return out.map(\.bitPattern)
    }

    private static func bits(_ b: BiquadFilter) -> [UInt32] {
        let c = b.coefficientsForTesting
        return [c.b0, c.b1, c.b2, c.a1, c.a2].map(\.bitPattern)
    }

    /// Since post-migration clean-up B the factories take the portable sin
    /// and cos (PortableMath.h); `PortableBiquad` (test support) is the same
    /// formula in Swift, so this pins the arithmetic around them.
    @Test("The shared biquad's factories equal the BiquadFilter formulas bit for bit (portable sin / cos)")
    func biquadCoefficientsPinned() {
        var mismatches: [String] = []
        func check(_ name: String, _ a: [UInt32], _ b: [UInt32]) {
            if a != b && mismatches.count < 10 { mismatches.append(name) }
        }
        let rates: [Float] = [44100, 48000, 96000]
        let q = Const.butterworthQ
        // highpass: 10...120 Hz step 0.5, 20 and 30 Hz, at each rate.
        for sr in rates {
            for i in 0...220 {
                let f = 10 + Float(i) * 0.5
                check("hp \(f) @\(sr)", Self.cpp(1, f, 0, q, sr),
                      Self.bits(PortableBiquad.highpass(cutoff: f, sampleRate: sr)))
            }
            for f: Float in [20, 30] {
                check("hp \(f) @\(sr)", Self.cpp(1, f, 0, q, sr),
                      Self.bits(PortableBiquad.highpass(cutoff: f, sampleRate: sr)))
            }
        }
        // peak: 60 / 120 / 240 Hz x 0...8 dB step 0.01, q 1, at each rate.
        for sr in rates {
            for f: Float in [60, 120, 240] {
                for i in 0...800 {
                    let g = Float(Double(i) * 0.01)
                    check("peak \(f) \(g) @\(sr)", Self.cpp(3, f, g, 1, sr),
                          Self.bits(PortableBiquad.peak(freq: f, gain_dB: g, q: 1, sampleRate: sr)))
                }
            }
        }
        // bandpass: 7 / 9 / 10 / 12 kHz, bandwidth 6000.
        for sr in rates {
            for f: Float in [7000, 9000, 10000, 12000] {
                check("bp \(f) @\(sr)", Self.cpp(2, f, 6000, 0, sr),
                      Self.bits(PortableBiquad.bandpass(center: f, bandwidth: 6000, sampleRate: sr)))
            }
        }
        // highShelf: 8000...20000 Hz step 10 x -3...6 dB step 0.05, q 0.707,
        // at each rate.
        for sr in rates {
            for fi in 0...1200 {
                let f = 8000 + Float(fi) * 10
                for gi in 0...180 {
                    let g = Float(-3 + Double(gi) * 0.05)
                    check("shelf \(f) \(g) @\(sr)", Self.cpp(4, f, g, 0.707, sr),
                          Self.bits(PortableBiquad.highShelf(freq: f, gain_dB: g, q: 0.707, sampleRate: sr)))
                }
            }
        }
        // lowpass: 20...20000 Hz step 1 (below the 0.49 Nyquist safety at
        // 44.1 kHz, 21609 Hz; the clamp is pinned just below).
        for f in 20...20000 {
            let ff = Float(f)
            check("lp \(f)", Self.cpp(0, ff, 0, q, 44100),
                  Self.bits(PortableBiquad.lowpass(cutoff: ff, sampleRate: 44100)))
        }
        // Every kind above the Nyquist safety (22 and 30 kHz: the swiftMin
        // clamp at 44.1 and 48 kHz) and at a NaN frequency (swiftMin keeps
        // the NaN as Swift's min does), at each rate.
        for sr in rates {
            for f: Float in [22000, 30000, .nan] {
                check("lp \(f) @\(sr)", Self.cpp(0, f, 0, q, sr),
                      Self.bits(PortableBiquad.lowpass(cutoff: f, sampleRate: sr)))
                check("hp \(f) @\(sr)", Self.cpp(1, f, 0, q, sr),
                      Self.bits(PortableBiquad.highpass(cutoff: f, sampleRate: sr)))
                check("bp \(f) @\(sr)", Self.cpp(2, f, 6000, 0, sr),
                      Self.bits(PortableBiquad.bandpass(center: f, bandwidth: 6000, sampleRate: sr)))
                check("peak \(f) @\(sr)", Self.cpp(3, f, 4, 1, sr),
                      Self.bits(PortableBiquad.peak(freq: f, gain_dB: 4, q: 1, sampleRate: sr)))
                check("shelf \(f) @\(sr)", Self.cpp(4, f, 3, 0.707, sr),
                      Self.bits(PortableBiquad.highShelf(freq: f, gain_dB: 3, q: 0.707, sampleRate: sr)))
            }
        }
        #expect(mismatches.isEmpty, "\(mismatches)")
        // An unknown kind writes zeros.
        #expect(Self.cpp(99, 1000, 0, q, 44100) == [0, 0, 0, 0, 0])
    }

    @Test("Modal's bandpass still matches the BiquadFilter formula after the move to SwiftBiquad")
    func modalStillIdentical() {
        // The whole Modal render is pinned by ReverbFixtureTests; this pins
        // its bandpass pin path through the shared header.
        for f: Float in [50, 200, 1000, 5000, 15000, 30000] {
            for bw: Float in [0, 0.05, 3, 80, 2000] {
                var out = [Float](repeating: .nan, count: 5)
                gdsp_reverb_modal_bandpass(f, bw, 44100, &out)
                #expect(out.map(\.bitPattern)
                        == Self.bits(PortableBiquad.bandpass(center: f, bandwidth: bw, sampleRate: 44100)))
                #expect(out.map(\.bitPattern) == Self.cpp(2, f, bw, 0, 44100))
            }
        }
    }

    // MARK: Unit create guards (ruling 25)

    @Test("Unit create clamps count and rate; NONE and unknown stages pass audio through")
    func unitCreateGuards() {
        let input = MasterRender.hot(frames: 1500)

        // count 0: a unit with no stages; processing a stage is a no-op.
        let empty = gdsp_master_unit_create(nil, 0, 44100)!
        #expect(gdsp_master_unit_count(empty) == 0)
        var l = input.l, r = input.r
        gdsp_master_unit_process(empty, 0, &l, &r, Int32(l.count))
        #expect(l == input.l && r == input.r)
        gdsp_master_unit_destroy(empty)

        // Negative count clamps to 0.
        let negative = gdsp_master_unit_create(nil, -3, 44100)!
        #expect(gdsp_master_unit_count(negative) == 0)
        gdsp_master_unit_destroy(negative)

        // count 9 clamps to 8.
        var nine = [Int32](repeating: 0, count: 9)
        let big = gdsp_master_unit_create(&nine, 9, 44100)!
        #expect(gdsp_master_unit_count(big) == 8)
        gdsp_master_unit_destroy(big)

        // Type 99, NONE and a negative type: passthrough, bit for bit, and
        // the stage reports NONE and counts its frames.
        for type: Int32 in [99, Int32(GDSP_MASTER_NONE), -1] {
            let blocks = [MasterRender.Block(frames: 512, params: ["comp_threshold": -24]),
                          MasterRender.Block(frames: 1, reset: true),
                          MasterRender.Block(frames: 0),
                          MasterRender.Block(frames: 987)]
            let out = MasterRender.renderCpp(stage: type, blocks, input: input)
            let cmp = TrackFXRender.compare(out.render, MasterRender.Render(l: input.l, r: input.r, probes: []))
            #expect(cmp.bitIdentical, "type \(type)")
            #expect(out.probes.last?.type == Int32(GDSP_MASTER_NONE))
            #expect(out.probes.last?.processedFrames == 1500)
            #expect(out.probes.last?.gainReductionDb == 0)
        }

        // Negative frames: a no-op that counts no frames; NULL buffers: a
        // no-op too.
        do {
            var none: Int32 = Int32(GDSP_MASTER_NONE)
            let unit = gdsp_master_unit_create(&none, 1, 44100)!
            var l = input.l, r = input.r
            gdsp_master_unit_process(unit, 0, &l, &r, -5)
            #expect(l == input.l && r == input.r)
            gdsp_master_unit_process(unit, 0, nil, &r, 64)
            gdsp_master_unit_process(unit, 0, &l, nil, 64)
            gdsp_master_unit_process(unit, 0, nil, nil, 64)
            #expect(l == input.l && r == input.r)
            var probe = GDSPMasterStageProbe()
            gdsp_master_unit_probe(unit, 0, &probe)
            #expect(probe.processedFrames == 0)
            gdsp_master_unit_probe(unit, 0, nil)
            gdsp_master_unit_update(unit, 0, nil)
            gdsp_master_unit_destroy(unit)
        }
        // A NULL unit: count and rate read 0; every call is a no-op.
        #expect(gdsp_master_unit_count(nil) == 0)
        #expect(gdsp_master_unit_rate(nil) == 0)
        do {
            var l = input.l, r = input.r
            var p = GDSPMasterParams([:])
            gdsp_master_unit_update(nil, 0, &p)
            gdsp_master_unit_reset(nil, 0)
            gdsp_master_unit_process(nil, 0, &l, &r, Int32(l.count))
            #expect(l == input.l && r == input.r)
            var probe = GDSPMasterStageProbe()
            probe.processedFrames = 9
            gdsp_master_unit_probe(nil, 0, &probe)
            #expect(probe.processedFrames == 0)
        }

        // NaN, inf and -0 pass a NONE stage untouched.
        var nanType: Int32 = 99
        let u = gdsp_master_unit_create(&nanType, 1, 44100)!
        var specials: [Float] = [.nan, .infinity, -.infinity, -0.0, .leastNonzeroMagnitude]
        var specialsR = specials
        let before = specials.map(\.bitPattern)
        gdsp_master_unit_process(u, 0, &specials, &specialsR, Int32(specials.count))
        #expect(specials.map(\.bitPattern) == before)
        #expect(specialsR.map(\.bitPattern) == before)
        // Out-of-range stage indices are no-ops; the probe reads zeros.
        var probe = GDSPMasterStageProbe()
        probe.processedFrames = 77
        gdsp_master_unit_probe(u, 5, &probe)
        #expect(probe.processedFrames == 0 && probe.type == 0)
        gdsp_master_unit_reset(u, -1)
        var p = GDSPMasterParams([:])
        gdsp_master_unit_update(u, 3, &p)
        #expect(gdsp_master_unit_gain_reduction(u, Int32(GDSP_MASTER_COMPRESSOR)) == 0)
        #expect(gdsp_master_unit_gain_reduction(nil, Int32(GDSP_MASTER_LIMITER)) == 0)
        gdsp_master_unit_destroy(u)
        gdsp_master_unit_destroy(nil)

        // Rate: gdsp_reverb_create's rule.
        for (asked, got) in [(0, 44100), (-5, 44100), (44100, 44100), (48000, 48000),
                             (96000, 96000), (192000, 192000), (400000, 192000)] {
            let unit = gdsp_master_unit_create(nil, 0, Int32(asked))!
            #expect(gdsp_master_unit_rate(unit) == Int32(got), "rate \(asked)")
            gdsp_master_unit_destroy(unit)
        }
    }

    @Test("Unit create, update, reset and process of NONE stages allocate nothing on the audio side")
    func unitFrameDoesNotAllocate() {
        var types: [Int32] = [0, 99, 0]
        let u = gdsp_master_unit_create(&types, 3, 44100)!
        defer { gdsp_master_unit_destroy(u) }
        var l = [Float](repeating: 0.5, count: 512)
        var r = l
        var p = GDSPMasterParams(["comp_threshold": -24, "lim_drive": 6])
        let counted: Int = l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                gdsp_malloc_counter_begin()
                for block in 0..<200 {
                    for s: Int32 in 0..<3 {
                        if block % 3 == 0 { gdsp_master_unit_update(u, s, &p) }
                        if block % 50 == 0 { gdsp_master_unit_reset(u, s) }
                        gdsp_master_unit_process(u, s, lp.baseAddress, rp.baseAddress, 512)
                    }
                    _ = gdsp_master_unit_gain_reduction(u, Int32(GDSP_MASTER_COMPRESSOR))
                }
                return Int(gdsp_malloc_counter_end())
            }
        }
        #expect(counted == 0)
    }
}

// MARK: Compressor (type 1)

extension MasterFixtureTests {
    typealias M = MasterRender
    typealias Block = MasterRender.Block
    static let comp = Int32(GDSP_MASTER_COMPRESSOR)
    static let compDefaults = MasterStage.compressor().defaultParams
    /// The clamp ends (GroovyPreset's ranges; makeup to the Swift clamp, 24).
    static let compEnds: [(String, Double, Double)] = [
        ("comp_threshold", -40, 0), ("comp_ratio", 1, 20), ("comp_attack", 0.1, 30),
        ("comp_release", 0, 1200), ("comp_makeup", 0, 24), ("comp_mix", 0, 1),
    ]
    /// The NY mix engaged, a heavy setting for the block and rate cases.
    static let compHot: [String: Double] = ["comp_threshold": -24, "comp_ratio": 6, "comp_attack": 1,
                                            "comp_release": 0, "comp_makeup": 4, "comp_mix": 0.6]
    /// compHot with a manual release: every key off its default.
    static let compAlt: [String: Double] = compHot.merging(["comp_release": 80]) { $1 }
    static let compCases = M.extremeCases(defaults: compDefaults, ends: compEnds, alt: compAlt,
                                          identity: ["comp_ratio=1.0", "comp_mix=0.0"])

    @Test("Compressor: defaults and extremes", arguments: 0..<21)
    func compressorDefaultsAndExtremes(index: Int) {
        // At 2x hot (peak about 2.4, +7.6 dB) a 0 dB threshold engages too.
        M.runExtremeCase(stage: Self.comp, Self.compCases[index], inputGain: 2)
    }

    @Test("Compressor: the case list covers every case")
    func compressorCaseCount() { #expect(Self.compCases.count == 21) }

    @Test("Compressor: a new dict every 5 blocks walks every key")
    func compressorParamChangesMidRender() {
        M.expectStage(stage: Self.comp, M.walkBlocks(base: Self.compDefaults, ends: Self.compEnds),
                      "compressor walk")
        M.expectStage(stage: Self.comp, M.walkBlocks(base: Self.compHot, ends: Self.compEnds),
                      "compressor walk, hot base")
    }

    @Test("Compressor: block sizes", arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func compressorBlockSizes(size: Int) {
        var change = Self.compHot
        change["comp_mix"] = 0.9
        change["comp_release"] = 80
        M.expectStage(stage: Self.comp, M.sizedBlocks(size: size, params: Self.compHot, change: change),
                      "compressor blocks of \(size)")
    }

    @Test("Compressor: reset mid-render while ringing")
    func compressorReset() {
        var blocks = [Block(frames: 512, params: Self.compHot)]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 333, params: Self.compDefaults, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let c = M.expectStage(stage: Self.comp, blocks, "compressor reset")
        #expect(c.probes[19].gainReductionDb > 0, "ringing into the reset")
    }

    @Test("Compressor: at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func compressorRates(rate: Int) {
        var blocks = M.walkBlocks(base: Self.compHot, ends: Self.compEnds)
        blocks[0].params = Self.compHot
        M.expectStage(stage: Self.comp, sampleRate: rate, blocks, "compressor @\(rate)")
    }

    @Test("hostile params: Compressor", arguments: ["comp_threshold", "comp_ratio", "comp_attack",
                                                    "comp_release", "comp_makeup", "comp_mix"])
    func hostileParamsCompressor(key: String) {
        M.runHostile(stage: Self.comp, defaults: Self.compHot, key: key)
        // And with the NY mix off (mix 1: the fully wet branch).
        M.runHostile(stage: Self.comp, defaults: Self.compHot.merging(["comp_mix": 1]) { $1 }, key: key,
                     tag: "mix 1")
    }

    @Test("a Compressor unit does not allocate")
    func compressorDoesNotAllocate() {
        M.expectNoAllocation(stage: Self.comp, Self.compHot, Self.compDefaults)
    }

    @Test("a Compressor unit's destroy frees what its create allocated")
    func compressorCreateDestroyBalanced() {
        M.expectCreateDestroyBalanced(stage: Self.comp)
    }

    @Test("Compressor: the NY mix on both sides of the 0.999 branch",
          arguments: [0, 0.5, 0.9, 0.9989, 0.999, 1])
    func compressorNYMix(mix: Double) {
        var p = Self.compHot
        p["comp_mix"] = mix
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<30).map { _ in Block(frames: 512) }
        let s = M.expectStage(stage: Self.comp, blocks, "mix \(mix)",
                              allow: mix == 0 ? .equalsInput("NY mix 0 is the dry signal") : nil).render
        // Mix 0 is the dry signal; below 0.999 the mix differs from the
        // fully wet render.
        let input = M.hot(frames: M.frames(blocks))
        if mix == 0 { #expect(s.l == input.l && s.r == input.r) }
        if mix > 0 && mix < 0.999 {
            p["comp_mix"] = 1
            var wet = blocks
            wet[0].params = p
            let w = M.renderCpp(stage: Self.comp, wet, input: input).render
            #expect(w.l != s.l, "mix \(mix) differs from wet")
        }
    }

    @Test("Compressor: auto and manual release", arguments: [0, 0.99, 1, 50, 500])
    func compressorAutoAndManualRelease(release: Double) {
        var p = Self.compHot
        p["comp_release"] = release
        p["comp_mix"] = 1
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<40).map { _ in Block(frames: 512) }
        M.expectStage(stage: Self.comp, blocks, "release \(release)")
    }

    @Test("Compressor: the probe's and the unit's gain reduction per block against the fixtures")
    func compressorGainReductionMatches() {
        let blocks = M.walkBlocks(base: Self.compHot, ends: Self.compEnds)
        // The probe's meter per block is the fixture's `gr` series.
        let c = M.expectStage(stage: Self.comp, blocks, "compressor meter")
        #expect(c.probes.count == blocks.count)
        #expect(c.probes.contains { $0.gainReductionDb > 0 })

        // gdsp_master_unit_gain_reduction reads the first Compressor stage
        // of a unit (here behind a NONE stage): its probe's meter.
        var types: [Int32] = [Int32(GDSP_MASTER_NONE), Self.comp, Self.comp]
        let u = gdsp_master_unit_create(&types, 3, 44100)!
        defer { gdsp_master_unit_destroy(u) }
        var cp = GDSPMasterParams(Self.compHot)
        gdsp_master_unit_update(u, 1, &cp)
        let input = M.hot(frames: 512 * 8)
        // The fixture (review of Tasks 5-6): the 8 blocks and the unit's
        // readout per block as `gr`.
        let log = ScheduleLog()
        log.adopt("types=NONE,COMP,COMP;stage 1 " + FixtureCanon.params(Self.compHot), settings: Self.compHot)
        var cpp: (l: [Float], r: [Float]) = ([], [])
        var unitGR: [Float] = []
        for b in 0..<8 {
            log.block(frames: 512)
            var l = Array(input.l[(b * 512)..<((b + 1) * 512)]), r = Array(input.r[(b * 512)..<((b + 1) * 512)])
            gdsp_master_unit_process(u, 1, &l, &r, 512)
            var probe = GDSPMasterStageProbe()
            gdsp_master_unit_probe(u, 1, &probe)
            #expect(gdsp_master_unit_gain_reduction(u, Self.comp).bitPattern == probe.gainReductionDb.bitPattern)
            cpp.l += l; cpp.r += r
            unitGR.append(gdsp_master_unit_gain_reduction(u, Self.comp))
        }
        Fixture.expect("master-stage", TrackFXRender.fixtureKey(#function, "unit readout"), l: cpp.l, r: cpp.r,
                       made: log.schedule.made(unit: "master-stage", type: Int(Self.comp), sampleRate: 44100,
                                               input: input),
                       extra: [("gr", unitGR)], input: input)
        #expect((unitGR.last ?? 0) > 0)
        #expect(gdsp_master_unit_gain_reduction(u, Int32(GDSP_MASTER_LIMITER)) == 0)
        // A reset zeroes the meter.
        gdsp_master_unit_reset(u, 1)
        #expect(gdsp_master_unit_gain_reduction(u, Self.comp) == 0)
    }
}

// MARK: Limiter (type 6)

extension MasterFixtureTests {
    static let lim = Int32(GDSP_MASTER_LIMITER)
    static let limDefaults = MasterStage.limiter().defaultParams
    /// GroovyPreset's ranges.
    static let limEnds: [(String, Double, Double)] = [("lim_ceiling", -3, 0), ("lim_drive", 0, 12)]
    static let limHot: [String: Double] = ["lim_ceiling": -1, "lim_drive": 6]
    static let limCases = M.extremeCases(defaults: limDefaults, ends: limEnds, alt: limHot)

    /// The brickwall's linear ceiling as the limiter stage computes it.
    static func ceilingLinear(_ db: Float) -> Float { pow(10, db / 20) }

    @Test("Limiter: defaults and extremes", arguments: 0..<9)
    func limiterDefaultsAndExtremes(index: Int) {
        M.runExtremeCase(stage: Self.lim, Self.limCases[index])
    }

    @Test("Limiter: the case list covers every case")
    func limiterCaseCount() { #expect(Self.limCases.count == 9) }

    @Test("Limiter: a new dict every 5 blocks walks every key")
    func limiterParamChangesMidRender() {
        M.expectStage(stage: Self.lim, M.walkBlocks(base: Self.limDefaults, ends: Self.limEnds),
                      "limiter walk")
        M.expectStage(stage: Self.lim, M.walkBlocks(base: Self.limHot, ends: Self.limEnds),
                      "limiter walk, hot base")
    }

    @Test("Limiter: block sizes", arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func limiterBlockSizes(size: Int) {
        M.expectStage(stage: Self.lim,
                      M.sizedBlocks(size: size, params: Self.limHot, change: ["lim_ceiling": -3, "lim_drive": 9]),
                      "limiter blocks of \(size)")
    }

    @Test("Limiter: reset mid-render while ringing")
    func limiterReset() {
        var blocks = [Block(frames: 512, params: Self.limHot)]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 64, params: ["lim_ceiling": -3]))  // a ramp in flight
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<20).map { _ in Block(frames: 512) }
        let c = M.expectStage(stage: Self.lim, blocks, "limiter reset")
        #expect(c.probes[19].gainReductionDb > 0, "ringing into the reset")
    }

    @Test("Limiter: at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func limiterRates(rate: Int) {
        M.expectStage(stage: Self.lim, sampleRate: rate,
                      M.walkBlocks(base: Self.limHot, ends: Self.limEnds), "limiter @\(rate)")
    }

    @Test("hostile params: Limiter", arguments: ["lim_ceiling", "lim_drive"])
    func hostileParamsLimiter(key: String) {
        M.runHostile(stage: Self.lim, defaults: Self.limHot, key: key)
        // Hostile from the very first update (the NaN sentinel snaps to it).
        for v in M.hostileValues {
            var p = Self.limHot
            p[key] = v
            var blocks = [Block(frames: 512, params: p)]
            blocks += (1..<6).map { _ in Block(frames: 512) }
            blocks.append(Block(frames: 512, params: Self.limHot))
            blocks += (1..<6).map { _ in Block(frames: 512) }
            M.expectStage(stage: Self.lim, blocks, check: .none, "first \(key) = \(v)")
        }
    }

    @Test("a Limiter unit does not allocate")
    func limiterDoesNotAllocate() {
        M.expectNoAllocation(stage: Self.lim, Self.limHot, ["lim_ceiling": -3, "lim_drive": 0])
    }

    @Test("a Limiter unit's destroy frees what its create allocated")
    func limiterCreateDestroyBalanced() {
        M.expectCreateDestroyBalanced(stage: Self.lim)
    }

    @Test("Limiter: ceiling and drive ramps, the 1e-4 snap and the moved-only linear forms")
    func limiterSmoothing() {
        // Blocks of 128, so each ~5 ms ramp spans several blocks.
        var blocks = [Block(frames: 128, params: Self.limDefaults)]
        func hold(_ n: Int) { blocks += (0..<n).map { _ in Block(frames: 128) } }
        hold(20)
        blocks.append(Block(frames: 128, params: ["lim_ceiling": -6])); hold(30)
        blocks.append(Block(frames: 128, params: ["lim_ceiling": 0])); hold(30)
        blocks.append(Block(frames: 128, params: ["lim_drive": 12])); hold(30)
        blocks.append(Block(frames: 128, params: ["lim_drive": 0])); hold(30)
        // Both at once, and a reversal mid-ramp.
        blocks.append(Block(frames: 128, params: ["lim_ceiling": -6, "lim_drive": 12])); hold(2)
        blocks.append(Block(frames: 128, params: ["lim_ceiling": -0.3, "lim_drive": 0])); hold(30)
        let s = M.expectStage(stage: Self.lim, blocks, "limiter smoothing").render
        // Settled at -6 dB (block 50, 30 blocks after the change): the
        // brickwall holds the ceiling.
        let c6 = Self.ceilingLinear(-6)
        let from = 50 * 128
        #expect(s.l[from..<(from + 128)].allSatisfy { abs($0) <= c6 })
        // Mid-ramp (the first block after the change) the ceiling has not
        // reached -6 dB yet: the ramp is real, not a jump.
        let ramp = 21 * 128
        #expect(s.l[ramp..<(ramp + 128)].contains { abs($0) > c6 })
    }

    @Test("Limiter: the first process snaps to the targets, with or without an update first")
    func limiterFirstProcessSnap() {
        // No update before the first block: the defaults' -0.3 dB at once.
        var none = [Block(frames: 512)]
        none += (1..<10).map { _ in Block(frames: 512) }
        let a = M.expectStage(stage: Self.lim, none, "no update first").render
        let c03 = Self.ceilingLinear(-0.3)
        #expect(a.l.allSatisfy { abs($0) <= c03 })

        // An update before the first block: its -6 dB at once (no ramp from
        // -0.3, which a 1.2-peak input would show in the first samples).
        var upd = [Block(frames: 512, params: ["lim_ceiling": -6, "lim_drive": 3])]
        upd += (1..<10).map { _ in Block(frames: 512) }
        let b = M.expectStage(stage: Self.lim, upd, "update first").render
        let c6 = Self.ceilingLinear(-6)
        #expect(b.l.allSatisfy { abs($0) <= c6 })

        // A partial first update (drive only) snaps the ceiling to its
        // default target.
        var partial = [Block(frames: 512, params: ["lim_drive": 9])]
        partial += (1..<10).map { _ in Block(frames: 512) }
        M.expectStage(stage: Self.lim, partial, "partial update first")
    }

    @Test("Limiter: NaN and inf input samples, then recovery")
    func limiterNonFiniteInput() {
        var blocks = [Block(frames: 512, params: Self.limHot)]
        blocks += (1..<30).map { _ in Block(frames: 512) }
        blocks[5].nan = true
        var input = M.hot(frames: M.frames(blocks))
        for (k, i) in stride(from: 5 * 512, to: 5 * 512 + 40, by: 3).enumerated() {
            input.l[i] = [Float.nan, .infinity, -.infinity, Float(bitPattern: 0x7FC0_1234)][k % 4]
            input.r[i + 1] = [Float.infinity, .nan, -.nan, -.infinity][k % 4]
        }
        let c = M.expectStage(stage: Self.lim, blocks, input: input, "non-finite input")
        let s = c.render
        // The brickwall maps every sample into the ceiling (NaN included,
        // through Swift's min); the 8.0 sidechain clamp lets the envelope
        // recover: the meter falls back within the 50 ms release.
        let hotMeter = c.probes[3].gainReductionDb
        #expect(s.l.allSatisfy { $0.isFinite } && s.r.allSatisfy { $0.isFinite })
        #expect(c.probes[5].gainReductionDb > hotMeter)
        #expect(abs(c.probes[29].gainReductionDb - hotMeter) < 3, "recovered")
    }

    @Test("Limiter: a reset snaps the smoothers to their targets")
    func limiterResetSnapsSmoothers() {
        var blocks = [Block(frames: 512, params: Self.limDefaults)]
        blocks += (1..<10).map { _ in Block(frames: 512) }
        // A new target and a reset in the same block: no ramp.
        blocks.append(Block(frames: 512, params: ["lim_ceiling": -6, "lim_drive": 6], reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        // A reset mid-ramp: the ramp is cut to its target.
        blocks.append(Block(frames: 32, params: ["lim_ceiling": -1, "lim_drive": 0]))
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let s = M.expectStage(stage: Self.lim, blocks, "limiter reset snap").render
        let c6 = Self.ceilingLinear(-6)
        let snapped = 10 * 512
        #expect(s.l[snapped..<(snapped + 512)].allSatisfy { abs($0) <= c6 })
    }
}

// MARK: Tape (type 2)

extension MasterFixtureTests {
    static let tape = Int32(GDSP_MASTER_TAPE)
    static let tapeDefaults = MasterStage.tape().defaultParams
    /// GroovyPreset's ranges (the Swift clamps).
    static let tapeEnds: [(String, Double, Double)] = [
        ("tape_drive", 0.5, 4), ("tape_sat_a", 0.1, 2), ("tape_sat_k", 0.1, 5),
        ("tape_head_bump", 0, 8), ("tape_wow", 0, 0.02), ("tape_flutter", 0, 0.01),
        ("tape_noise", 0, 0.05), ("tape_mix", 0, 1), ("tape_speed", 0, 2),
    ]
    /// Everything moving: deep wow and flutter, loud noise, a hot drive.
    static let tapeHot: [String: Double] = [
        "tape_drive": 3, "tape_sat_a": 0.3, "tape_sat_k": 2, "tape_head_bump": 6,
        "tape_wow": 0.015, "tape_flutter": 0.008, "tape_noise": 0.03, "tape_mix": 1, "tape_speed": 0,
    ]
    /// The dry is aligned to the wet read, so at MIX 0 the output is the
    /// input 255 samples late: neutral, not identity (tapeMixZeroIsDelayedDry).
    static let tapeCases = M.extremeCases(defaults: tapeDefaults, ends: tapeEnds, alt: tapeHot,
                                          neutral: ["tape_mix=0.0"])

    /// The Swift LCG (Knuth) advanced `n` times from `seed`.
    static func lcg(_ seed: UInt32, _ n: Int) -> UInt32 {
        var s = seed
        for _ in 0..<n { s = s &* 1664525 &+ 1013904223 }
        return s
    }

    @Test("Tape: defaults and extremes", arguments: 0..<30)
    func tapeDefaultsAndExtremes(index: Int) {
        M.runExtremeCase(stage: Self.tape, Self.tapeCases[index])
    }

    @Test("Tape: the case list covers every case")
    func tapeCaseCount() { #expect(Self.tapeCases.count == 30) }

    @Test("Tape: a fresh stage with no params at all (the literal init filters, F1)")
    func tapeFreshNoParams() {
        // No update ever: the init's literal 20 / 30 Hz high-passes and the
        // head bump rebuilt from the field defaults, at every rate.
        for rate in [44100, 48000, 96000] {
            M.expectStage(stage: Self.tape, sampleRate: rate,
                          (0..<20).map { _ in Block(frames: 512) }, "fresh @\(rate)")
        }
    }

    @Test("Tape: a new dict every 5 blocks walks every key")
    func tapeParamChangesMidRender() {
        M.expectStage(stage: Self.tape, M.walkBlocks(base: Self.tapeDefaults, ends: Self.tapeEnds),
                      "tape walk")
        M.expectStage(stage: Self.tape, M.walkBlocks(base: Self.tapeHot, ends: Self.tapeEnds),
                      "tape walk, hot base")
    }

    @Test("Tape: the dry path is 255 samples late (MasterRender.latency)")
    func tapeLatencyImpulse() {
        // MIX 0, no noise: the output is the aligned dry path alone, so an
        // impulse comes out at the latency the engaged checks assume.
        var p = Self.tapeDefaults
        p["tape_mix"] = 0
        p["tape_noise"] = 0
        var impulse = [Float](repeating: 0, count: 1024)
        impulse[0] = 1
        let blocks = [Block(frames: 512, params: p), Block(frames: 512)]
        let cr = M.renderCpp(stage: Self.tape, blocks, input: (impulse, impulse))
        let c = cr.render
        M.expectFixture(stage: Self.tape, blocks, input: (impulse, impulse), cpp: cr, meter: false, "impulse")
        let latency = M.latency(Self.tape)
        #expect(latency == 255)
        for out in [c.l, c.r] {
            let peak = out.indices.max { abs(out[$0]) < abs(out[$1]) }
            #expect(peak == latency, "impulse peak at \(String(describing: peak))")
            #expect(out[..<latency].allSatisfy { $0 == 0 }, "nothing before the latency")
        }
    }

    @Test("Tape: block sizes", arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func tapeBlockSizes(size: Int) {
        var change = Self.tapeHot
        change["tape_speed"] = 2
        change["tape_head_bump"] = 1
        M.expectStage(stage: Self.tape, M.sizedBlocks(size: size, params: Self.tapeHot, change: change),
                      "tape blocks of \(size)")
    }

    @Test("Tape: reset mid-render while ringing")
    func tapeReset() {
        var blocks = [Block(frames: 512, params: Self.tapeHot)]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 333, params: Self.tapeDefaults, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let c = M.expectStage(stage: Self.tape, blocks, "tape reset")
        // The reset re-seeds both LCGs: after the 512-frame block that
        // follows it, each stands where a fresh stage's would.
        #expect(c.probes[20].rng.0 == Self.lcg(0x9E37_79B9, 512))
        #expect(c.probes[20].rng.1 == Self.lcg(0x1234_5678, 3 * 512))
    }

    @Test("Tape: at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func tapeRates(rate: Int) {
        var blocks = M.walkBlocks(base: Self.tapeHot, ends: Self.tapeEnds)
        blocks[0].params = Self.tapeHot
        M.expectStage(stage: Self.tape, sampleRate: rate, blocks, "tape @\(rate)")
    }

    @Test("hostile params: Tape", arguments: ["tape_drive", "tape_sat_a", "tape_sat_k", "tape_head_bump",
                                              "tape_wow", "tape_flutter", "tape_noise", "tape_mix"])
    func hostileParamsTape(key: String) {
        M.runHostile(stage: Self.tape, defaults: Self.tapeHot, key: key)
    }

    @Test("hostile params: Tape speed (Swift traps on NaN, inf and 1e300)")
    func hostileParamsTapeSpeed() {
        // tapeHot's speed is 0, so recovery reads 0; start from speed 1 too.
        M.runHostileTrapping(stage: Self.tape, defaults: Self.tapeHot, key: "tape_speed", lo: 0, hi: 2)
        var base = Self.tapeHot
        base["tape_speed"] = 1
        M.runHostileTrapping(stage: Self.tape, defaults: base, key: "tape_speed", lo: 0, hi: 2,
                             tag: "from speed 1")
    }

    @Test("a Tape unit does not allocate")
    func tapeDoesNotAllocate() {
        M.expectNoAllocation(stage: Self.tape, Self.tapeHot, Self.tapeDefaults)
    }

    @Test("a Tape unit's destroy frees what its create allocated")
    func tapeCreateDestroyBalanced() {
        M.expectCreateDestroyBalanced(stage: Self.tape)
        M.expectCreateDestroyBalanced(stage: Self.tape, sampleRate: 96000)
    }

    @Test("Tape: every speed, and a speed switch mid-render keeps the head bump's state",
          arguments: [0, 1, 2])
    func tapeEverySpeed(speed: Int) {
        var p = Self.tapeDefaults
        p["tape_speed"] = Double(speed)
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<30).map { _ in Block(frames: 512) }
        let c = M.expectStage(stage: Self.tape, blocks, "speed \(speed)")
        #expect(c.probes.allSatisfy { $0.preset == Int32(speed) })

        // Every switch away from this speed, up and down (all six ordered
        // pairs over the three arguments) mid-render: a coefficient swap,
        // no reset.
        for to in [(speed + 1) % 3, (speed + 2) % 3] {
            var q = p
            q["tape_speed"] = Double(to)
            var sw = [Block(frames: 512, params: p)]
            sw += (1..<15).map { _ in Block(frames: 512) }
            sw.append(Block(frames: 100, params: q))
            sw += (0..<15).map { _ in Block(frames: 512) }
            let d = M.expectStage(stage: Self.tape, sw, "speed \(speed) -> \(to)")
            #expect(d.probes[14].preset == Int32(speed) && d.probes[15].preset == Int32(to))
        }
    }

    @Test("Tape: the noise floor on silence is deterministic, and both LCGs follow the Knuth LCG")
    func tapeNoiseDeterminism() {
        var p = Self.tapeDefaults
        p["tape_noise"] = 0.05
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<20).map { _ in Block(frames: 333) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let input = M.silence(frames: M.frames(blocks))
        let c = M.expectStage(stage: Self.tape, blocks, input: input, check: .none, "noise")
        let s = c.render
        #expect(s.l.contains { $0 != 0 }, "the noise floor is audible")
        var done = 0
        // Ruling 40: the LCG words as their 16-bit halves (exact integers
        // in a Float), so the fixture compare is exact on every platform.
        func halves(_ w: [UInt32]) -> [Float] { w.flatMap { [Float($0 >> 16), Float($0 & 0xFFFF)] } }
        defer {
            TrackFXRender.expectTable("master-stage", "tapeNoiseDeterminism/lcg",
                                      cpp: halves(c.probes.map(\.rng.0)),
                                      cppRight: halves(c.probes.map(\.rng.1)),
                                      description: "the jitter (m/l) and pink (r) LCG words after each block, hi/lo",
                                      type: Int(Self.tape))
        }
        for (k, b) in blocks.enumerated() {
            // A reset re-seeds both LCGs before its block.
            if b.reset { done = 0 }
            done += b.frames
            #expect(c.probes[k].rng.0 == Self.lcg(0x9E37_79B9, done), "jitter LCG after block \(k)")
            #expect(c.probes[k].rng.1 == Self.lcg(0x1234_5678, 3 * done), "pink LCG after block \(k)")
        }
    }

    static func wowFlutterBlocks() -> [Block] {
        var p = Self.tapeDefaults
        p["tape_wow"] = 0.02
        p["tape_flutter"] = 0.01
        p["tape_speed"] = 0
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<80).map { _ in Block(frames: 512) }
        return blocks
    }

    static func proofRender() -> (cpp: M.CppRender, made: FixtureMade) {
        let blocks = wowFlutterBlocks()
        let input = M.hot(frames: M.frames(blocks))
        return (M.renderCpp(stage: Self.tape, blocks, input: input),
                TrackFXRender.made(unit: "master-stage", type: Int(Self.tape), sampleRate: 44100, blocks: blocks,
                                     input: input))
    }

    @Test("master-stage fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func masterStagePerturbationProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofRender()
        FixtureProof.perturbation("master-stage", "tapeWowFlutterExtremes/wow and flutter extremes",
                                  l: p.cpp.render.l, r: p.cpp.render.r, made: p.made)
    }

    @Test("master-stage fixtures: one changed sample outside the capture fails here")
    func masterStageSingleSampleProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofRender()
        FixtureProof.singleSample("master-stage", "tapeWowFlutterExtremes/wow and flutter extremes",
                                  l: p.cpp.render.l, r: p.cpp.render.r, made: p.made)
    }

    @Test("Tape: the deepest wow and flutter at 7.5 IPS")
    func tapeWowFlutterExtremes() {
        let blocks = Self.wowFlutterBlocks()
        M.expectStage(stage: Self.tape, blocks, "wow and flutter extremes")
        M.expectStage(stage: Self.tape, sampleRate: 96000, blocks, "wow and flutter extremes @96k")
    }

    @Test("Tape: a head-bump sweep, one value per block")
    func tapeHeadBumpSweep() {
        for speed in [0.0, 1, 2] {
            var p = Self.tapeDefaults
            p["tape_speed"] = speed
            let blocks = (0...64).map { j -> Block in
                var q = p
                q["tape_head_bump"] = 8 * Double(j) / 64
                return Block(frames: 256, params: q)
            }
            M.expectStage(stage: Self.tape, blocks, "head bump sweep, speed \(speed)")
        }
    }
}

extension MasterFixtureTests {
    @Test("Tape: at MIX 0 the output is the input 255 samples late (the aligned dry)")
    func tapeMixZeroIsDelayedDry() {
        var p = Self.tapeHot
        p["tape_mix"] = 0
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<10).map { _ in Block(frames: 512) }
        let input = M.hot(frames: M.frames(blocks))
        let s = M.expectStage(stage: Self.tape, blocks, input: input, check: .neutral, "mix 0").render
        for i in s.l.indices {
            let want: (Float, Float) = i >= 255 ? (input.l[i - 255], input.r[i - 255]) : (0, 0)
            if s.l[i] != want.0 || s.r[i] != want.1 { Issue.record("sample \(i)"); break }
        }
    }
}

// MARK: Transformer (type 3)

extension MasterFixtureTests {
    static let xform = Int32(GDSP_MASTER_TRANSFORMER)
    static let xformDefaults = MasterStage.transformer().defaultParams
    /// GroovyPreset's ranges (the Swift clamps).
    static let xformEnds: [(String, Double, Double)] = [
        ("xform_drive", 0.5, 4), ("xform_sat", 0, 1), ("xform_hp", 10, 120),
        ("xform_resonance", 0, 0.3), ("xform_harmonic", 0, 1), ("xform_flux_leak", 0, 0.05),
        ("xform_mix", 0, 1), ("xform_core", 0, 3),
    ]
    /// Every key off its default: a hot drive into the flux knee, the
    /// resonance gate open, Vintage.
    static let xformHot: [String: Double] = [
        "xform_drive": 3.5, "xform_sat": 0.9, "xform_hp": 15, "xform_resonance": 0.25,
        "xform_harmonic": 0.8, "xform_flux_leak": 0.0005, "xform_mix": 1, "xform_core": 2,
    ]
    static let xformCases = M.extremeCases(defaults: xformDefaults, ends: xformEnds, alt: xformHot,
                                           identity: ["xform_mix=0.0"])

    @Test("Transformer: defaults and extremes", arguments: 0..<27)
    func transformerDefaultsAndExtremes(index: Int) {
        M.runExtremeCase(stage: Self.xform, Self.xformCases[index])
    }

    @Test("Transformer: the case list covers every case")
    func transformerCaseCount() { #expect(Self.xformCases.count == 27) }

    @Test("Transformer: a fresh stage with no params at all")
    func transformerFreshNoParams() {
        for rate in [44100, 48000, 96000] {
            M.expectStage(stage: Self.xform, sampleRate: rate,
                          (0..<20).map { _ in Block(frames: 512) }, "fresh @\(rate)")
        }
    }

    @Test("Transformer: a new dict every 5 blocks walks every key")
    func transformerParamChangesMidRender() {
        M.expectStage(stage: Self.xform, M.walkBlocks(base: Self.xformDefaults, ends: Self.xformEnds),
                      "transformer walk")
        M.expectStage(stage: Self.xform, M.walkBlocks(base: Self.xformHot, ends: Self.xformEnds),
                      "transformer walk, hot base")
    }

    @Test("Transformer: block sizes", arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func transformerBlockSizes(size: Int) {
        var change = Self.xformHot
        change["xform_core"] = 1
        change["xform_hp"] = 80
        M.expectStage(stage: Self.xform, M.sizedBlocks(size: size, params: Self.xformHot, change: change),
                      "transformer blocks of \(size)")
    }

    @Test("Transformer: reset mid-render while ringing")
    func transformerReset() {
        var blocks = [Block(frames: 512, params: Self.xformHot)]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 333, params: Self.xformDefaults, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        M.expectStage(stage: Self.xform, blocks, "transformer reset")
    }

    @Test("Transformer: at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func transformerRates(rate: Int) {
        var blocks = M.walkBlocks(base: Self.xformHot, ends: Self.xformEnds)
        blocks[0].params = Self.xformHot
        M.expectStage(stage: Self.xform, sampleRate: rate, blocks, "transformer @\(rate)")
    }

    @Test("hostile params: Transformer", arguments: ["xform_drive", "xform_sat", "xform_hp",
                                                     "xform_resonance", "xform_harmonic",
                                                     "xform_flux_leak", "xform_mix"])
    func hostileParamsTransformer(key: String) {
        M.runHostile(stage: Self.xform, defaults: Self.xformHot, key: key)
    }

    @Test("hostile params: Transformer core (Swift traps on NaN, inf and 1e300)")
    func hostileParamsTransformerCore() {
        M.runHostileTrapping(stage: Self.xform, defaults: Self.xformHot, key: "xform_core", lo: 0, hi: 3)
        M.runHostileTrapping(stage: Self.xform, defaults: Self.xformDefaults, key: "xform_core", lo: 0, hi: 3,
                             tag: "from defaults")
    }

    @Test("a Transformer unit does not allocate")
    func transformerDoesNotAllocate() {
        M.expectNoAllocation(stage: Self.xform, Self.xformHot, Self.xformDefaults)
    }

    @Test("a Transformer unit's destroy frees what its create allocated")
    func transformerCreateDestroyBalanced() {
        M.expectCreateDestroyBalanced(stage: Self.xform)
    }

    @Test("Transformer: every core, and a core switch mid-render keeps the bandpass state",
          arguments: [0, 1, 2, 3])
    func transformerEveryCore(core: Int) {
        var p = Self.xformDefaults
        p["xform_core"] = Double(core)
        p["xform_resonance"] = 0.3
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<30).map { _ in Block(frames: 512) }
        let c = M.expectStage(stage: Self.xform, blocks, "core \(core)")
        #expect(c.probes.allSatisfy { $0.preset == Int32(core) })

        var q = p
        q["xform_core"] = Double((core + 1) % 4)
        var sw = [Block(frames: 512, params: p)]
        sw += (1..<15).map { _ in Block(frames: 512) }
        sw.append(Block(frames: 100, params: q))
        sw += (0..<15).map { _ in Block(frames: 512) }
        let d = M.expectStage(stage: Self.xform, sw, "core \(core) -> \((core + 1) % 4)")
        #expect(d.probes[14].preset == Int32(core) && d.probes[15].preset == Int32((core + 1) % 4))
    }

    @Test("Transformer: 2 s of full-scale 40 Hz at the extremes, every core, blocks of 1 and 4096",
          arguments: [0, 1, 2, 3])
    func transformerSustainedBass(core: Int) {
        // sustainedBassStableAtExtremes (sat 1) stays under the flux knee:
        // the cubic pulls |raw| back to about 0.3. With sat 0 the curve is
        // linear and the flux of 2 s of 40 Hz runs into the soft ceiling.
        let total = 2 * 44100
        let input = M.bass(frames: total)
        let cases: [(String, [String: Double])] = [
            ("sat 1", ["xform_drive": 4, "xform_sat": 1, "xform_harmonic": 1, "xform_hp": 10,
                       "xform_core": Double(core)]),
            ("sat 0", ["xform_drive": 4, "xform_sat": 0, "xform_harmonic": 0, "xform_hp": 10,
                       "xform_core": Double(core)]),
        ]
        for (name, p) in cases {
            for size in [1, 4096] {
                var blocks: [Block] = []
                var left = total
                while left > 0 {
                    let n = min(size, left)
                    blocks.append(Block(frames: n, params: blocks.isEmpty ? p : nil))
                    left -= n
                }
                let s = M.expectStage(stage: Self.xform, blocks, input: input,
                                      "sustained bass, \(name), core \(core), blocks of \(size)").render
                #expect(s.l.allSatisfy { $0.isFinite } && s.r.allSatisfy { $0.isFinite })
            }
        }
    }

    @Test("Transformer: a high-pass sweep, one value per block")
    func transformerHpSweep() {
        let blocks = (0...110).map { j -> Block in
            var q = Self.xformDefaults
            q["xform_hp"] = 10 + Double(j)
            return Block(frames: 128, params: q)
        }
        M.expectStage(stage: Self.xform, blocks, "hp sweep")
        // Fractional steps, and back down.
        let fine = (0...220).map { j -> Block in
            var q = Self.xformHot
            q["xform_hp"] = 120 - Double(j) * 0.5
            return Block(frames: 64, params: q)
        }
        M.expectStage(stage: Self.xform, fine, "hp sweep, half steps down")
    }
}

// MARK: Oversampler and Valve (type 4)

extension MasterFixtureTests {
    static let valve = Int32(GDSP_MASTER_VALVE)
    static let valveDefaults = MasterStage.valve().defaultParams
    /// GroovyPreset's ranges (the Swift clamps).
    static let valveEnds: [(String, Double, Double)] = [
        ("valve_drive", 0.5, 6), ("valve_bias", 0.3, 0.8), ("valve_sag_amt", 0, 1),
        ("valve_sag_atk", 1, 50), ("valve_sag_rel", 50, 1000), ("valve_even", 0, 1),
        ("valve_out_gain", 0.1, 2), ("valve_mix", 0, 1), ("valve_tube", 0, 4),
    ]
    /// Every key off its default: a hot EF86 into the headroom tanh, deep
    /// sag, the even trim on, full wet.
    static let valveHot: [String: Double] = [
        "valve_drive": 5, "valve_bias": 0.35, "valve_sag_amt": 0.8, "valve_sag_atk": 3,
        "valve_sag_rel": 600, "valve_even": 0.4, "valve_out_gain": 1.2, "valve_mix": 1, "valve_tube": 2,
    ]
    /// The dry is aligned to the oversampler's 31-sample group delay, so at
    /// MIX 0 the output is the input 31 samples late: neutral, not identity
    /// (valveDryDelayAcrossReset).
    static let valveCases = M.extremeCases(defaults: valveDefaults, ends: valveEnds, alt: valveHot,
                                           neutral: ["valve_mix=0.0"])

    /// The C++ 4x cascade over `input`, fresh, with the pin's curve:
    /// 0 identity, 1 `2 * portableTanhScalar(x * drive / 2)`.
    static func cppOS4x(curve: Int32, drive: Float, _ input: [Float]) -> [Float] {
        var out = [Float](repeating: 0, count: input.count)
        input.withUnsafeBufferPointer { ip in
            out.withUnsafeMutableBufferPointer { op in
                gdsp_master_os4x_run(curve, drive, ip.baseAddress, op.baseAddress, Int32(input.count))
            }
        }
        return out
    }

    @Test("Oversampler: the 43 halfband taps against their fixture")
    func oversamplerTapsPinned() {
        var taps = [Float](repeating: 0, count: 43)
        let n = taps.withUnsafeMutableBufferPointer { gdsp_master_os_taps($0.baseAddress) }
        TrackFXRender.expectTable("master-stage", "oversamplerTapsPinned/table", cpp: taps,
                                  description: "the 43 halfband taps", type: Int(Self.valve))
        #expect(n == 43)
    }

    @Test("Oversampler: the 4x cascade against its fixtures")
    func oversampler4xMatchesSwift() {
        let n = 8192
        var impulse = [Float](repeating: 0, count: 256)
        impulse[0] = 1
        let inputs: [(String, [Float])] = [("hot", M.hot(frames: n).l), ("12 kHz", M.nearNyquist(frames: n).l),
                                            ("impulse", impulse)]
        for (name, input) in inputs {
            for (curve, drive) in [(Int32(0), Float(1)), (1, 1), (1, 4), (1, 12)] {
                let c = Self.cppOS4x(curve: curve, drive: drive, input)
                // Ruling 39: an 8192-frame cascade output is captured .standard.
                TrackFXRender.expectTable("master-stage", "oversampler4xMatchesSwift/\(name)/\(curve)/\(drive)",
                                          cpp: c,
                                          description: "4x cascade, \(name), curve \(curve), drive \(drive)",
                                          type: Int(Self.valve), capture: c.count > 1024 ? .standard : .whole)
                #expect(c.contains { $0 != 0 }, "\(name): audible")
            }
        }
        // The identity round trip is a 31-sample delay: the impulse peaks there.
        let out = Self.cppOS4x(curve: 0, drive: 1, impulse)
        let peak = out.indices.max { abs(out[$0]) < abs(out[$1]) }
        #expect(peak == 31)
    }

    @Test("Valve: defaults and extremes", arguments: 0..<30)
    func valveDefaultsAndExtremes(index: Int) {
        M.runExtremeCase(stage: Self.valve, Self.valveCases[index])
    }

    @Test("Valve: the case list covers every case")
    func valveCaseCount() { #expect(Self.valveCases.count == 30) }

    @Test("Valve: a fresh stage with no params at all (the literal init filters)")
    func valveFreshNoParams() {
        for rate in [44100, 48000, 96000] {
            M.expectStage(stage: Self.valve, sampleRate: rate,
                          (0..<20).map { _ in Block(frames: 512) }, "fresh @\(rate)")
        }
    }

    @Test("Valve: a new dict every 5 blocks walks every key")
    func valveParamChangesMidRender() {
        M.expectStage(stage: Self.valve, M.walkBlocks(base: Self.valveDefaults, ends: Self.valveEnds),
                      "valve walk")
        M.expectStage(stage: Self.valve, M.walkBlocks(base: Self.valveHot, ends: Self.valveEnds),
                      "valve walk, hot base")
    }

    @Test("Valve: block sizes", arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func valveBlockSizes(size: Int) {
        var change = Self.valveHot
        change["valve_tube"] = 0
        change["valve_bias"] = 0.7
        M.expectStage(stage: Self.valve, M.sizedBlocks(size: size, params: Self.valveHot, change: change),
                      "valve blocks of \(size)")
    }

    @Test("Valve: reset mid-render while ringing")
    func valveReset() {
        var blocks = [Block(frames: 512, params: Self.valveHot)]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 333, params: Self.valveDefaults, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        M.expectStage(stage: Self.valve, blocks, "valve reset")
    }

    @Test("Valve: at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func valveRates(rate: Int) {
        var blocks = M.walkBlocks(base: Self.valveHot, ends: Self.valveEnds)
        blocks[0].params = Self.valveHot
        M.expectStage(stage: Self.valve, sampleRate: rate, blocks, "valve @\(rate)")
    }

    @Test("hostile params: Valve", arguments: ["valve_drive", "valve_bias", "valve_sag_amt", "valve_sag_atk",
                                               "valve_sag_rel", "valve_even", "valve_out_gain", "valve_mix"])
    func hostileParamsValve(key: String) {
        M.runHostile(stage: Self.valve, defaults: Self.valveHot, key: key)
    }

    @Test("hostile params: Valve tube (Swift traps on NaN, inf and 1e300)")
    func hostileParamsValveTube() {
        M.runHostileTrapping(stage: Self.valve, defaults: Self.valveHot, key: "valve_tube", lo: 0, hi: 4)
        M.runHostileTrapping(stage: Self.valve, defaults: Self.valveDefaults, key: "valve_tube", lo: 0, hi: 4,
                             tag: "from defaults")
    }

    @Test("a Valve unit does not allocate")
    func valveDoesNotAllocate() {
        M.expectNoAllocation(stage: Self.valve, Self.valveHot, Self.valveDefaults)
    }

    @Test("a Valve unit's destroy frees what its create allocated")
    func valveCreateDestroyBalanced() {
        M.expectCreateDestroyBalanced(stage: Self.valve)
        M.expectCreateDestroyBalanced(stage: Self.valve, sampleRate: 96000)
    }

    @Test("Valve: every tube x bias x drive on 12 kHz and 40 Hz, blocks of 1, 33 and 4096",
          arguments: [0, 1, 2, 3, 4])
    func valveEveryTubeOddBlocks(tube: Int) {
        let total = 8192
        let inputs = [("12 kHz", M.nearNyquist(frames: total)), ("40 Hz", M.bass(frames: total))]
        for bias in [0.3, 0.5, 0.8] {
            for drive in [0.5, 2, 6] {
                var p = Self.valveDefaults
                p["valve_tube"] = Double(tube)
                p["valve_bias"] = bias
                p["valve_drive"] = drive
                for (name, input) in inputs {
                    for size in [1, 33, 4096] {
                        var blocks: [Block] = []
                        var left = total
                        while left > 0 {
                            let n = min(size, left)
                            blocks.append(Block(frames: n, params: blocks.isEmpty ? p : nil))
                            left -= n
                        }
                        let c = M.expectStage(
                            stage: Self.valve, blocks, input: input,
                            "tube \(tube), bias \(bias), drive \(drive), \(name), blocks of \(size)")
                        let s = c.render
                        #expect(s.l.allSatisfy { $0.isFinite })
                        #expect(c.probes.allSatisfy { $0.preset == Int32(tube) })
                    }
                }
            }
        }
        // A tube switch mid-render: the curve constants change, no state reset.
        var p = Self.valveHot
        p["valve_tube"] = Double(tube)
        var q = p
        q["valve_tube"] = Double((tube + 1) % 5)
        var sw = [Block(frames: 512, params: p)]
        sw += (1..<10).map { _ in Block(frames: 512) }
        sw.append(Block(frames: 100, params: q))
        sw += (0..<10).map { _ in Block(frames: 512) }
        let d = M.expectStage(stage: Self.valve, sw, input: M.nearNyquist(frames: M.frames(sw)),
                                      "tube \(tube) -> \((tube + 1) % 5)")
        #expect(d.probes[9].preset == Int32(tube) && d.probes[10].preset == Int32((tube + 1) % 5))
    }

    @Test("Valve: the even trim around its 0.01 gate, and the sag at its ends")
    func valveEvenAndSag() {
        for even in [0, 0.009, 0.01, 0.011, 1] {
            var p = Self.valveDefaults
            p["valve_even"] = even
            p["valve_drive"] = 4
            var blocks = [Block(frames: 512, params: p)]
            blocks += (1..<20).map { _ in Block(frames: 512) }
            M.expectStage(stage: Self.valve, blocks, "even \(even)")
        }
        for amt in [0.0, 1] {
            for atk in [1.0, 50] {
                for rel in [50.0, 1000] {
                    var p = Self.valveDefaults
                    p["valve_sag_amt"] = amt
                    p["valve_sag_atk"] = atk
                    p["valve_sag_rel"] = rel
                    var blocks = [Block(frames: 512, params: p)]
                    blocks += (1..<30).map { _ in Block(frames: 512) }
                    M.expectStage(stage: Self.valve, blocks, input: M.bass(frames: M.frames(blocks)),
                                  "sag \(amt), attack \(atk), release \(rel)")
                }
            }
        }
    }

    @Test("Valve: a reset clears the 31-sample dry line; at MIX 0 the output is the input 31 samples late")
    func valveDryDelayAcrossReset() {
        var p = Self.valveHot
        p["valve_mix"] = 0
        var blocks = [Block(frames: 512, params: p)]
        blocks += (1..<10).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let input = M.hot(frames: M.frames(blocks))
        let out = M.expectStage(stage: Self.valve, blocks, input: input, check: .neutral, "mix 0").render
        let resetAt = 10 * 512
        for i in out.l.indices {
            let fresh = i < 31 || (i >= resetAt && i < resetAt + 31)
            let want: (Float, Float) = fresh ? (0, 0) : (input.l[i - 31], input.r[i - 31])
            if out.l[i] != want.0 || out.r[i] != want.1 { Issue.record("sample \(i)"); break }
        }
    }
}

// MARK: Non-finite input samples (Tasks 6-9 review)

extension MasterFixtureTests {
    @Test("Tape: NaN and inf input samples, bit for bit")
    func tapeNonFiniteInput() { M.runNonFiniteInput(stage: Self.tape, params: Self.tapeHot) }

    @Test("Transformer: NaN and inf input samples, bit for bit")
    func transformerNonFiniteInput() { M.runNonFiniteInput(stage: Self.xform, params: Self.xformHot) }

    @Test("Valve: NaN and inf input samples, bit for bit")
    func valveNonFiniteInput() { M.runNonFiniteInput(stage: Self.valve, params: Self.valveHot) }

    @Test("swiftFloat equals Swift's Float(Double) across the band past FLT_MAX")
    func swiftFloatBoundaryPinned() {
        let fmax = Double(Float.greatestFiniteMagnitude)
        let half = Double(sign: .plus, exponent: 127, significand: 0x1.ffffffp0)  // FLT_MAX + half an ulp
        var values: [Double] = [fmax, half, .infinity, .nan, 1e300, Double.greatestFiniteMagnitude, 0, 1.5]
        var d = fmax
        for _ in 0..<64 { d = d.nextUp; values.append(d) }
        d = half
        for _ in 0..<64 { d = d.nextDown; values.append(d) }
        d = half
        for _ in 0..<64 { d = d.nextUp; values.append(d) }
        for k in 1..<64 { values.append(fmax + (half - fmax) * Double(k) / 64) }
        values += values.map { -$0 }
        TrackFXRender.expectTable("master-stage", "swiftFloatBoundaryPinned/table",
                                  cpp: values.map { gdsp_master_swift_float($0) },
                                  description: "Float(Double) past FLT_MAX: " + FixtureIO.fnv(values.map {
                                      Float(bitPattern: UInt32(truncatingIfNeeded: $0.bitPattern >> 32)) }),
                                  type: 0)
        for v in values {
            #expect(gdsp_master_swift_float(v).bitPattern == Float(v).bitPattern, "\(v)")
        }
        #expect(gdsp_master_swift_float(half.nextDown) == .greatestFiniteMagnitude)
        #expect(gdsp_master_swift_float(half) == .infinity)
    }
}

// MARK: Console Bus (type 5)

extension MasterFixtureTests {
    static let console = Int32(GDSP_MASTER_CONSOLE)
    static let consoleDefaults = MasterStage.console().defaultParams
    /// GroovyPreset's ranges (the Swift clamps).
    static let consoleEnds: [(String, Double, Double)] = [
        ("bus_slew", 0.85, 1), ("bus_channels", 8, 64), ("bus_drive", 1, 1.3), ("bus_asym", 0, 0.3),
        ("bus_density", 0, 0.02), ("bus_air_freq", 8000, 20000), ("bus_air_gain", -3, 6), ("bus_mix", 0, 1),
    ]
    /// Every key off its default: the slew knee engaged, 64 channels, a
    /// hot drive with asymmetry, dense low end, a bright shelf.
    static let consoleHot: [String: Double] = [
        "bus_slew": 0.88, "bus_channels": 64, "bus_drive": 1.25, "bus_asym": 0.25,
        "bus_density": 0.015, "bus_air_freq": 10000, "bus_air_gain": 5, "bus_mix": 0.8,
    ]
    /// At MIX 0 the output is the dry input exactly.
    static let consoleCases = M.extremeCases(defaults: consoleDefaults, ends: consoleEnds, alt: consoleHot,
                                             identity: ["bus_mix=0.0"])

    /// `hot` plus a 12 kHz tone at 0.6: deltas past the slew knee.
    static func bright(frames: Int) -> (l: [Float], r: [Float]) {
        let h = M.hot(frames: frames)
        let t = M.nearNyquist(frames: frames)
        return (zip(h.l, t.l).map { $0 + $1 * 0.6 / 0.9 }, zip(h.r, t.r).map { $0 - $1 * 0.6 / 0.9 })
    }

    @Test("Console: defaults and extremes", arguments: 0..<27)
    func consoleDefaultsAndExtremes(index: Int) {
        M.runExtremeCase(stage: Self.console, Self.consoleCases[index])
    }

    @Test("Console: the case list covers every case")
    func consoleCaseCount() { #expect(Self.consoleCases.count == 27) }

    @Test("Console: a fresh stage with no params at all (the literal init shelf, F1)")
    func consoleFreshNoParams() {
        // No update ever: the init's literal highShelf(14000, 1.5, 0.707)
        // and the shelf rebuilt from the Double field defaults, at every rate.
        for rate in [44100, 48000, 96000] {
            M.expectStage(stage: Self.console, sampleRate: rate,
                          (0..<20).map { _ in Block(frames: 512) }, "fresh @\(rate)")
            // The literal shelf itself (constant-folded on the Swift side)
            // against the C++ factory at runtime arguments.
            let sr = Float(rate)
            let swift = PortableBiquad.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
                .coefficientsForTesting
            var out = [Float](repeating: .nan, count: 5)
            gdsp_master_biquad(4, 14000, 1.5, 0.707, sr, &out)
            #expect(out.map(\.bitPattern) == [swift.b0, swift.b1, swift.b2, swift.a1, swift.a2].map(\.bitPattern),
                    "literal shelf @\(rate)")
        }
    }

    @Test("Console: a new dict every 5 blocks walks every key")
    func consoleParamChangesMidRender() {
        M.expectStage(stage: Self.console, M.walkBlocks(base: Self.consoleDefaults, ends: Self.consoleEnds),
                      "console walk")
        M.expectStage(stage: Self.console, M.walkBlocks(base: Self.consoleHot, ends: Self.consoleEnds),
                      "console walk, hot base")
    }

    @Test("Console: block sizes", arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func consoleBlockSizes(size: Int) {
        var change = Self.consoleHot
        change["bus_air_freq"] = 16000
        change["bus_channels"] = 8
        M.expectStage(stage: Self.console, M.sizedBlocks(size: size, params: Self.consoleHot, change: change),
                      "console blocks of \(size)")
    }

    @Test("Console: reset mid-render while ringing")
    func consoleReset() {
        var blocks = [Block(frames: 512, params: Self.consoleHot)]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, reset: true))
        blocks += (0..<20).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 333, params: Self.consoleDefaults, reset: true))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        M.expectStage(stage: Self.console, blocks, "console reset")
    }

    @Test("Console: at 44.1, 48 and 96 kHz", arguments: [44100, 48000, 96000])
    func consoleRates(rate: Int) {
        var blocks = M.walkBlocks(base: Self.consoleHot, ends: Self.consoleEnds)
        blocks[0].params = Self.consoleHot
        M.expectStage(stage: Self.console, sampleRate: rate, blocks, "console @\(rate)")
    }

    @Test("hostile params: Console", arguments: ["bus_slew", "bus_drive", "bus_asym", "bus_density",
                                                 "bus_air_freq", "bus_air_gain", "bus_mix"])
    func hostileParamsConsole(key: String) {
        M.runHostile(stage: Self.console, defaults: Self.consoleHot, key: key)
    }

    @Test("hostile params: Console channels (Swift traps on NaN, inf and 1e300)")
    func hostileParamsConsoleChannels() {
        M.runHostileTrapping(stage: Self.console, defaults: Self.consoleHot, key: "bus_channels", lo: 8, hi: 64)
        M.runHostileTrapping(stage: Self.console, defaults: Self.consoleDefaults, key: "bus_channels", lo: 8, hi: 64,
                             tag: "from defaults")
    }

    @Test("a Console unit does not allocate")
    func consoleDoesNotAllocate() {
        M.expectNoAllocation(stage: Self.console, Self.consoleHot, Self.consoleDefaults)
    }

    @Test("a Console unit's destroy frees what its create allocated")
    func consoleCreateDestroyBalanced() {
        M.expectCreateDestroyBalanced(stage: Self.console)
    }

    @Test("Console: NaN and inf input samples, bit for bit")
    func consoleNonFiniteInput() { M.runNonFiniteInput(stage: Self.console, params: Self.consoleHot) }

    @Test("Console: the slew knee at 0.85, 0.97 and 0.9999; 1.0 skips the slew")
    func consoleSlewKnee() {
        var blocks = [Block(frames: 512)]
        blocks += (1..<40).map { _ in Block(frames: 512) }
        let input = Self.bright(frames: M.frames(blocks))
        func run(_ slew: Double) -> MasterRender.Render {
            var p = Self.consoleDefaults
            p["bus_slew"] = slew
            var b = blocks
            b[0].params = p
            return M.expectStage(stage: Self.console, b, input: input, "slew \(slew)",
                                 function: "consoleSlewKnee()").render
        }
        let open = run(1.0)
        for slew in [0.85, 0.97, 0.9999] {
            let r = run(slew)
            let diff = M.diffFromInputDB(r, (open.l, open.r))
            if slew < 0.99 {
                // 0.85 and 0.97 round the bright deltas.
                #expect(diff > -40, "slew \(slew): knee engaged, \(diff) dB from slew 1")
            } else {
                // 0.9999's knee (54 FS per sample) is never reached: only
                // the rounding of prev + (x - prev) separates it from open
                // (measured -114.3 dB, the rounding carried through the
                // density loop and the DC blocker).
                print("CONSOLE slew 0.9999 against 1.0: \(diff) dB")
                #expect(diff < -100, "slew \(slew): stays open, \(diff) dB from slew 1")
            }
        }
    }

    @Test("Console: channels 8 / 32 / 64 x density 0 / 0.02 on 40 Hz", arguments: [8, 32, 64])
    func consoleChannelsAndDensity(channels: Int) {
        for density in [0.0, 0.02] {
            var p = Self.consoleDefaults
            p["bus_channels"] = Double(channels)
            p["bus_density"] = density
            var blocks = [Block(frames: 512, params: p)]
            blocks += (1..<40).map { _ in Block(frames: 512) }
            let c = M.expectStage(stage: Self.console, blocks, input: M.bass(frames: M.frames(blocks)),
                                          "channels \(channels), density \(density)")
            #expect(c.probes.allSatisfy { $0.preset == Int32(channels) })
        }
    }

    @Test("Console: an air sweep, one freq and gain per block")
    func consoleAirSweep() {
        let blocks = (0...120).map { j -> Block in
            var q = Self.consoleDefaults
            q["bus_air_freq"] = 8000 + 100 * Double(j)
            q["bus_air_gain"] = -3 + 9 * Double(j) / 120
            return Block(frames: 128, params: q)
        }
        M.expectStage(stage: Self.console, blocks, input: Self.bright(frames: M.frames(blocks)), "air sweep")
        // Fractional steps back down, and a gain-only change.
        let fine = (0...200).map { j -> Block in
            var q = Self.consoleHot
            q["bus_air_freq"] = 20000 - Double(j) * 57.3
            q["bus_air_gain"] = j % 2 == 0 ? 6 : 5.95
            return Block(frames: 64, params: q)
        }
        M.expectStage(stage: Self.console, fine, input: Self.bright(frames: M.frames(fine)), "air sweep, down")
    }
}
