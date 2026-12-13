import Foundation
import GroovyDSP

// The cross-check driver (post-migration clean-up A, ruling 8): a few C++
// renders (two delays, two reverbs, two master stages, the chain, pass 4)
// made with the plain C API and an own input generator, so the debug suite
// and the release Bench target render exactly the same thing. Copied byte
// for byte to Tests/GroovyBoxBench/CrossCheckRenders.swift (pinned by
// FixtureTests.benchCopiesAreIdentical). The debug suite records and
// checks the `crosscheck` family; the release suite replays it against the
// debug fixtures (tolerance only, the platform tags differ).

struct CrossCheckRender {
    var key: String
    var l: [Float]
    var r: [Float]
    var made: FixtureMade
}

enum CrossCheckRenders {
    static let sampleRate = 44100
    static let blockFrames = 512
    static let blocks = 64
    /// The second params are adopted at this block; the input is silent
    /// from `silentFrom` on (the tail).
    static let switchBlock = 24
    static let silentFrom = 40

    /// LCG noise at about -12 dBFS, a 220 Hz sine, and an impulse every
    /// 1000 frames; silent from block `silentFrom`.
    static func input() -> (l: [Float], r: [Float]) {
        let n = blocks * blockFrames
        var x: UInt32 = 0x1234_5678
        func next() -> Float {
            x = x &* 1_664_525 &+ 1_013_904_223
            return (Float(x >> 8) / 16_777_216 * 2 - 1) * 0.25
        }
        var l = [Float](repeating: 0, count: n)
        var r = [Float](repeating: 0, count: n)
        for i in 0..<(silentFrom * blockFrames) {
            let s = Float(0.3 * sin(2 * Double.pi * 220 * Double(i) / Double(sampleRate)))
            let imp: Float = i % 1000 == 0 ? 0.8 : 0
            l[i] = next() + s + imp
            r[i] = next() + s * 0.7 - imp
        }
        return (l, r)
    }

    // MARK: cases

    /// Delay cases: type, first params, second params (every key the type
    /// reads).
    static let delayCases: [(String, Int32, [String: Double], [String: Double])] = [
        ("delay-bbd", Int32(GDSP_DELAY_BBD),
         ["dl_mix": 0.5, "dl_feedback": 0.55, "dl_time": 180, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120,
          "dl_chip": 1, "dl_drive": 1.4, "dl_tone": 0.6, "dl_lfo_rate": 0.8, "dl_lfo_depth": 0.3],
         ["dl_mix": 0.6, "dl_feedback": 0.7, "dl_time": 90, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120,
          "dl_chip": 1, "dl_drive": 2.0, "dl_tone": 0.3, "dl_lfo_rate": 2.0, "dl_lfo_depth": 0.5]),
        ("delay-waveguide", Int32(GDSP_DELAY_WAVEGUIDE),
         ["dl_mix": 0.5, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_freq": 330, "dl_preset": 1,
          "dl_loss": 0.93, "dl_impedance": 2.0, "dl_drive": 1.0],
         ["dl_mix": 0.7, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_freq": 220, "dl_preset": 2,
          "dl_loss": 0.97, "dl_impedance": 3.0, "dl_drive": 1.5]),
    ]

    static let reverbCases: [(String, Int32, [String: Double], [String: Double])] = [
        ("reverb-fdn", Int32(GDSP_REVERB_FDN),
         ["rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5, "rv_damping": 0.4, "rv_diffusion": 0.65,
          "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3],
         ["rv_size": 1.4, "rv_predelay": 30, "rv_decay": 4.0, "rv_damping": 0.2, "rv_diffusion": 0.8,
          "rv_low_cut": 120, "rv_high_cut": 6000, "rv_mix": 0.5]),
        ("reverb-plate", Int32(GDSP_REVERB_PLATE),
         ["rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35, "rv_diffusion": 0.75, "rv_mod": 0.25,
          "rv_low_cut": 100, "rv_mix": 0.3],
         ["rv_size": 0.7, "rv_decay": 3.0, "rv_damping": 0.5, "rv_diffusion": 0.6, "rv_mod": 0.6,
          "rv_low_cut": 60, "rv_mix": 0.45]),
    ]

    /// Master stage cases: stage type, first and second params (key index
    /// `GDSP_MP_*`, value).
    static let stageCases: [(String, Int32, [(Int32, Double)], [(Int32, Double)])] = [
        ("stage-compressor", Int32(GDSP_MASTER_COMPRESSOR),
         [(Int32(GDSP_MP_COMP_THRESHOLD), -18), (Int32(GDSP_MP_COMP_RATIO), 4), (Int32(GDSP_MP_COMP_ATTACK), 10),
          (Int32(GDSP_MP_COMP_RELEASE), 100), (Int32(GDSP_MP_COMP_MAKEUP), 3), (Int32(GDSP_MP_COMP_MIX), 1)],
         [(Int32(GDSP_MP_COMP_THRESHOLD), -24), (Int32(GDSP_MP_COMP_RATIO), 8), (Int32(GDSP_MP_COMP_MIX), 0.5)]),
        ("stage-tape", Int32(GDSP_MASTER_TAPE),
         [(Int32(GDSP_MP_TAPE_DRIVE), 1.5), (Int32(GDSP_MP_TAPE_WOW), 0.3), (Int32(GDSP_MP_TAPE_FLUTTER), 0.2),
          (Int32(GDSP_MP_TAPE_NOISE), 0.1), (Int32(GDSP_MP_TAPE_MIX), 1)],
         [(Int32(GDSP_MP_TAPE_DRIVE), 2.5), (Int32(GDSP_MP_TAPE_SPEED), 1)]),
    ]

    /// The full chain in its fixed order.
    static let chainTypes: [Int32] = [Int32(GDSP_MASTER_COMPRESSOR), Int32(GDSP_MASTER_TAPE),
                                      Int32(GDSP_MASTER_TRANSFORMER), Int32(GDSP_MASTER_VALVE),
                                      Int32(GDSP_MASTER_CONSOLE), Int32(GDSP_MASTER_LIMITER)]
    static let chainParams: [(Int32, Double)] = [
        (Int32(GDSP_MP_COMP_THRESHOLD), -20), (Int32(GDSP_MP_COMP_RATIO), 3), (Int32(GDSP_MP_TAPE_DRIVE), 1.2),
        (Int32(GDSP_MP_XFORM_DRIVE), 1.3), (Int32(GDSP_MP_VALVE_DRIVE), 1.4), (Int32(GDSP_MP_BUS_DRIVE), 1.2),
        (Int32(GDSP_MP_LIM_CEILING), -1), (Int32(GDSP_MP_LIM_DRIVE), 2),
    ]

    // MARK: param structs

    static func delayParams(_ type: Int32, _ d: [String: Double]) -> GDSPDelayParams {
        var p = GDSPDelayParams()
        p.type = type
        p.hasParams = 1
        func v(_ k: String) -> Double { d[k] ?? 0 }
        p.mix = v("dl_mix"); p.feedback = v("dl_feedback"); p.time = v("dl_time"); p.sync = v("dl_sync")
        p.div = v("dl_div"); p.bpm = v("dl_bpm")
        p.chip = v("dl_chip"); p.drive = v("dl_drive"); p.tone = v("dl_tone")
        p.lfoRate = v("dl_lfo_rate"); p.lfoDepth = v("dl_lfo_depth")
        p.freq = v("dl_freq"); p.preset = v("dl_preset"); p.loss = v("dl_loss"); p.impedance = v("dl_impedance")
        return p
    }

    static func reverbParams(_ type: Int32, _ d: [String: Double]) -> GDSPReverbParams {
        var p = GDSPReverbParams()
        p.type = type
        p.hasParams = 1
        func v(_ k: String) -> Double { d[k] ?? 0 }
        p.mix = v("rv_mix"); p.decay = v("rv_decay"); p.size = v("rv_size"); p.predelay = v("rv_predelay")
        p.damping = v("rv_damping"); p.diffusion = v("rv_diffusion"); p.lowCut = v("rv_low_cut")
        p.highCut = v("rv_high_cut"); p.mod = v("rv_mod")
        return p
    }

    static func masterParams(_ pairs: [(Int32, Double)]) -> GDSPMasterParams {
        var p = GDSPMasterParams()
        withUnsafeMutableBytes(of: &p.v) { raw in
            let v = raw.bindMemory(to: Double.self)
            for (k, x) in pairs {
                v[Int(k)] = x
                p.present |= UInt64(1) << UInt64(k)
            }
        }
        return p
    }

    // MARK: renders

    static func made(_ key: String, type: Int32, canonical: String, input: (l: [Float], r: [Float])) -> FixtureMade {
        FixtureMade(unit: "crosscheck", type: Int(type), sampleRate: sampleRate, frames: blocks * blockFrames,
                    blocks: blocks, settings: [:],
                    notes: "\(key): first params at block 0, second at block \(switchBlock), silent input from "
                        + "block \(silentFrom)",
                    events: [0, switchBlock * blockFrames, silentFrom * blockFrames],
                    scheduleHash: FixtureIO.scheduleHash(canonical),
                    inputHash: FixtureIO.fnv(input.l + input.r))
    }

    static func sorted(_ d: [String: Double]) -> String {
        d.keys.sorted().map { "\($0)=\(d[$0]!)" }.joined(separator: ",")
    }

    /// Runs `process` over the input in blocks, calling `adopt` with the
    /// block index first.
    static func run(_ input: (l: [Float], r: [Float]), adopt: (Int) -> Void,
                    process: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int32) -> Void)
        -> (l: [Float], r: [Float]) {
        var l = input.l
        var r = input.r
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                for b in 0..<blocks {
                    adopt(b)
                    process(lp.baseAddress! + b * blockFrames, rp.baseAddress! + b * blockFrames, Int32(blockFrames))
                }
            }
        }
        return (l, r)
    }

    static func all() -> [CrossCheckRender] {
        let input = input()
        var out: [CrossCheckRender] = []
        for (key, type, a, b) in delayCases {
            let d = gdsp_delay_create(type, Int32(sampleRate))!
            defer { gdsp_delay_destroy(d) }
            var pa = delayParams(type, a), pb = delayParams(type, b)
            let o = run(input, adopt: { i in
                if i == 0 { gdsp_delay_update(d, &pa) }
                if i == switchBlock { gdsp_delay_update(d, &pb) }
            }, process: { gdsp_delay_process(d, $0, $1, $2) })
            out.append(CrossCheckRender(key: key, l: o.l, r: o.r,
                                        made: made(key, type: type, canonical: sorted(a) + "|" + sorted(b), input: input)))
        }
        for (key, type, a, b) in reverbCases {
            let u = gdsp_reverb_create(type, Int32(sampleRate))!
            defer { gdsp_reverb_destroy(u) }
            var pa = reverbParams(type, a), pb = reverbParams(type, b)
            let o = run(input, adopt: { i in
                if i == 0 { gdsp_reverb_update(u, &pa) }
                if i == switchBlock { gdsp_reverb_update(u, &pb) }
            }, process: { gdsp_reverb_process(u, $0, $1, $2) })
            out.append(CrossCheckRender(key: key, l: o.l, r: o.r,
                                        made: made(key, type: type, canonical: sorted(a) + "|" + sorted(b), input: input)))
        }
        for (key, type, a, b) in stageCases {
            var t = type
            let u = gdsp_master_unit_create(&t, 1, Int32(sampleRate))!
            defer { gdsp_master_unit_destroy(u) }
            var pa = masterParams(a), pb = masterParams(b)
            let o = run(input, adopt: { i in
                if i == 0 { gdsp_master_unit_update(u, 0, &pa) }
                if i == switchBlock { gdsp_master_unit_update(u, 0, &pb) }
            }, process: { gdsp_master_unit_process(u, 0, $0, $1, $2) })
            let canonical = a.map { "\($0.0)=\($0.1)" }.joined(separator: ",") + "|"
                + b.map { "\($0.0)=\($0.1)" }.joined(separator: ",")
            out.append(CrossCheckRender(key: key, l: o.l, r: o.r,
                                        made: made(key, type: type, canonical: canonical, input: input)))
        }
        // The chain and pass 4: every stage on, one adoption; pass 4 adds
        // the soft clip and the peaks (no master lane FX).
        for pass4 in [false, true] {
            let key = pass4 ? "pass4" : "chain"
            let u = gdsp_master_unit_create(chainTypes, Int32(chainTypes.count), Int32(sampleRate))!
            let bus = gdsp_master_bus_create()!
            defer { gdsp_master_bus_destroy(bus); gdsp_master_unit_destroy(u) }
            var c = GDSPMasterConfig()
            c.hasParams = 1
            c.chainGen = 1
            c.bypassCount = Int32(chainTypes.count)
            c.resetGenCount = Int32(chainTypes.count)
            c.params = masterParams(chainParams)
            gdsp_master_bus_adopt(bus, u, &c)
            let o = run(input, adopt: { _ in }, process: { l, r, n in
                if pass4 {
                    var blk = GDSPMasterBlock(frames: n, stepSamples: 5513, masterL: l, masterR: r,
                                              outL: nil, outR: nil, peaks: nil)
                    gdsp_master_process(bus, nil, &blk)
                } else {
                    gdsp_master_bus_process(bus, l, r, n)
                }
            })
            let canonical = chainTypes.map(String.init).joined(separator: ",") + "|"
                + chainParams.map { "\($0.0)=\($0.1)" }.joined(separator: ",") + (pass4 ? "|softclip" : "")
            var m = made(key, type: 0, canonical: canonical, input: input)
            m.notes = "\(key): the six stages, one adoption at block 0, silent input from block \(silentFrom)"
            m.events = [0, silentFrom * blockFrames]
            out.append(CrossCheckRender(key: key, l: o.l, r: o.r, made: m))
        }
        return out
    }
}
