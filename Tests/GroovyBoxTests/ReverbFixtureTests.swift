import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Each C++ reverb unit (`gdsp_reverb_*`) against its stored `reverb`
/// fixtures (post-migration clean-up A): exact on the recording platform,
/// within -120 dB elsewhere.
@Suite("Reverb fixtures")
struct ReverbFixtureTests {
    typealias R = ReverbRender
    typealias Block = ReverbRender.Block

    static let reverbTargets = ModTarget.allCases.filter { $0.group == .reverb }

    /// The params-struct field of each reverb key.
    nonisolated(unsafe) static let fields: [(String, KeyPath<GDSPReverbParams, Double>)] = [
        ("rv_mix", \.mix), ("rv_decay", \.decay), ("rv_size", \.size), ("rv_predelay", \.predelay),
        ("rv_damping", \.damping), ("rv_diffusion", \.diffusion), ("rv_low_cut", \.lowCut),
        ("rv_high_cut", \.highCut), ("rv_mod", \.mod), ("rv_density", \.density), ("rv_grain", \.grain),
        ("rv_pitch", \.pitch), ("rv_spread", \.spread), ("rv_drive", \.drive), ("rv_inharm", \.inharm),
        ("rv_tone", \.tone), ("rv_tension", \.tension), ("rv_bounce", \.bounce), ("rv_modes", \.modes),
    ]

    /// Each type's default per key when the dict lacks it. A hand copy:
    /// `paramsRoundTrip` only checks the struct builder against it. The
    /// real pin is each type's `*DefaultsAndExtremes` cases (empty dict,
    /// nil params, each key missing alone) against their fixtures.
    static let typeDefaults: [Int: [String: Double]] = [
        1: ["rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5, "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.3],
        2: ["rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3, "rv_tone": 0.55, "rv_damping": 0.3,
            "rv_drive": 1.2, "rv_mix": 0.35],
        3: ["rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7, "rv_damping": 0.4, "rv_mod": 0.2,
            "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 0.3],
        4: ["rv_size": 1.5, "rv_density": 0.6, "rv_grain": 120, "rv_decay": 3.0, "rv_pitch": 0,
            "rv_spread": 0.7, "rv_mix": 0.4],
        5: ["rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35, "rv_diffusion": 0.75, "rv_mod": 0.25,
            "rv_low_cut": 100, "rv_mix": 0.3],
        6: ["rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200, "rv_modes": 0, "rv_inharm": 0.3,
            "rv_drive": 1.2, "rv_mix": 0.3],
    ]

    /// A unit probe's fields as bit patterns (no struct padding).
    static func probeFields(_ p: GDSPReverbProbe) -> [UInt64] {
        func floats<T>(_ t: T) -> [UInt64] {
            withUnsafeBytes(of: t) { $0.bindMemory(to: Float.self).map { UInt64($0.bitPattern) } }
        }
        var out: [UInt64] = [UInt64(bitPattern: Int64(p.type)), UInt64(bitPattern: Int64(p.slewCount))]
        out += floats(p.slewCurrent) + floats(p.slewTarget)
        out += [UInt64(bitPattern: Int64(p.rampedTargets)), UInt64(bitPattern: Int64(p.modeCount)),
                UInt64(p.rng), UInt64(bitPattern: Int64(p.spawnCounter)), UInt64(p.activeMask)]
        out += floats(p.grainReadL) + floats(p.grainReadR) + floats(p.grainPhase)
        out += [UInt64(bitPattern: p.processedFrames), UInt64(p.sendTarget.bitPattern), UInt64(p.sendCurrent.bitPattern)]
        return out
    }

    // MARK: frame

    @Test("reverb ModTarget indices are pinned")
    func reverbModTargetIndicesPinned() {
        let pins: [(Int32, ModTarget)] = [
            (Int32(GDSP_MODTARGET_RV_MIX), .rvMix), (Int32(GDSP_MODTARGET_RV_DECAY), .rvDecay),
            (Int32(GDSP_MODTARGET_RV_SIZE), .rvSize), (Int32(GDSP_MODTARGET_RV_PREDELAY), .rvPredelay),
            (Int32(GDSP_MODTARGET_RV_DAMPING), .rvDamping), (Int32(GDSP_MODTARGET_RV_DIFFUSION), .rvDiffusion),
            (Int32(GDSP_MODTARGET_RV_LOW_CUT), .rvLowCut), (Int32(GDSP_MODTARGET_RV_HIGH_CUT), .rvHighCut),
            (Int32(GDSP_MODTARGET_RV_MOD), .rvMod), (Int32(GDSP_MODTARGET_RV_DENSITY), .rvDensity),
            (Int32(GDSP_MODTARGET_RV_GRAIN), .rvGrain), (Int32(GDSP_MODTARGET_RV_PITCH), .rvPitch),
            (Int32(GDSP_MODTARGET_RV_SPREAD), .rvSpread), (Int32(GDSP_MODTARGET_RV_DRIVE), .rvDrive),
            (Int32(GDSP_MODTARGET_RV_INHARM), .rvInharm), (Int32(GDSP_MODTARGET_RV_TONE), .rvTone),
            (Int32(GDSP_MODTARGET_RV_TENSION), .rvTension), (Int32(GDSP_MODTARGET_RV_BOUNCE), .rvBounce),
        ]
        for (c, t) in pins { #expect(Int(c) == t.index, "\(t)") }
        #expect(Set(pins.map(\.1)) == Set(Self.reverbTargets), "every reverb target is pinned")
        #expect(Int(GDSP_MODTARGET_COUNT) == ModTarget.count)
        let types: [(Int32, Int)] = [
            (Int32(GDSP_REVERB_OFF), 0), (Int32(GDSP_REVERB_FDN), 1), (Int32(GDSP_REVERB_SPRING), 2),
            (Int32(GDSP_REVERB_DIFFUSION), 3), (Int32(GDSP_REVERB_GRANULAR), 4), (Int32(GDSP_REVERB_PLATE), 5),
            (Int32(GDSP_REVERB_MODAL), 6),
        ]
        for (c, t) in types {
            #expect(Int(c) == t)
        }
    }

    @Test("typed knob table matches ModTarget.knob(reverbType:)")
    func typedKnobTableMatchesModTargetReverb() {
        var reverbRows = 0
        for target in ModTarget.allCases {
            for rt in -1...7 {
                for dt in -1...6 {
                    var lo = 0.0, hi = 0.0, curve = 0.0
                    var stepped: Int32 = -1
                    let has = gdsp_fx_knob_typed(Int32(target.index), Int32(dt), Int32(rt),
                                                 &lo, &hi, &curve, &stepped)
                    if target.group == .reverb {
                        let k = target.knob(delayType: dt, reverbType: rt)
                        #expect((has == 1) == (k != nil), "\(target) reverb type \(rt) delay type \(dt)")
                        if let k, has == 1 {
                            reverbRows += 1
                            #expect(lo.bitPattern == k.range.lowerBound.bitPattern, "\(target) \(rt) lo")
                            #expect(hi.bitPattern == k.range.upperBound.bitPattern, "\(target) \(rt) hi")
                            #expect(curve.bitPattern == k.curve.bitPattern, "\(target) \(rt) curve")
                            #expect((stepped == 1) == (target.behaviour == .stepped), "\(target) \(rt) stepped")
                        }
                    } else {
                        // Delay and non-FX rows ignore the reverb type.
                        var lo0 = 0.0, hi0 = 0.0, curve0 = 0.0
                        var stepped0: Int32 = -1
                        let has0 = gdsp_fx_knob_typed(Int32(target.index), Int32(dt), 0,
                                                      &lo0, &hi0, &curve0, &stepped0)
                        #expect(has == has0, "\(target) delay type \(dt) reverb type \(rt)")
                        if has == 1 {
                            #expect(lo == lo0 && hi == hi0 && curve == curve0 && stepped == stepped0, "\(target)")
                        }
                    }
                }
            }
        }
        // 18 targets: every (target, type) pair with a knob, times 8 delay types.
        let pairs = Self.reverbTargets.reduce(0) { n, t in
            n + (1...6).filter { t.knob(reverbType: $0) != nil }.count
        }
        #expect(reverbRows == pairs * 8)
        #expect(pairs > 40)
    }

    /// Portable libm follow-up, ruling 8 (R-1): bit for bit against
    /// `PortableKnob`, within 1 float ulp of the Foundation model
    /// (`ModTarget.modulated`, display only); the count that differs is
    /// printed.
    @Test("typed modulated matches PortableKnob bit for bit, ModTarget.modulated(reverbType:) within a float ulp")
    func typedModulatedMatchesSwiftReverb() {
        var offsets = stride(from: -150, through: 150, by: 1).map { Double($0) / 100 }
        offsets += [0, 1e-9, -1e-9]
        var mismatches = 0
        var differing = 0
        var checked = 0
        for target in Self.reverbTargets {
            for rt in 1...6 {
                guard let k = target.knob(reverbType: rt) else { continue }
                let lo = k.range.lowerBound, hi = k.range.upperBound
                let bases = [lo, hi, (lo + hi) / 2, lo - 1, hi + 1, .nan, .infinity]
                for base in bases {
                    for off in offsets {
                        let c = gdsp_fx_modulated_typed(Int32(target.index), 0, Int32(rt), base, off)
                        let p = PortableKnob.modulated(target, base, by: off, reverbType: rt)
                        let s = target.modulated(base, by: off, reverbType: rt)
                        checked += 1
                        if c.bitPattern != p.bitPattern && !(c.isNaN && p.isNaN) {
                            mismatches += 1
                            if mismatches < 5 { Issue.record("\(target) type \(rt) base \(base) off \(off): \(c) vs \(p)") }
                        }
                        if c.bitPattern != s.bitPattern && !(c.isNaN && s.isNaN) { differing += 1 }
                        #expect(PortableKnob.withinFloatUlp(c, s), "\(target) type \(rt) base \(base) off \(off): \(c) vs Swift \(s)")
                    }
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(checked)")
        #expect(checked > 40 * 7 * 304)
        print("KNOBPIN reverb: \(differing) of \(checked) differ from ModTarget.modulated (within a float ulp)")
    }

    /// Checks the struct builder against the hand copy `typeDefaults`; the
    /// real pin of the defaults is each type's `*DefaultsAndExtremes`
    /// fixtures.
    @Test("GDSPReverbParams holds the dict, else each type's defaults")
    func paramsRoundTrip() {
        for type in 1...6 {
            let ui = R.defaults(type: type)
            let p = GDSPReverbParams(type: type, params: ui)
            #expect(p.type == Int32(type) && p.hasParams == 1, "type \(type)")
            for (key, value) in ui {
                let field = Self.fields.first { $0.0 == key }
                #expect(field != nil, "\(key) has a field")
                if let field { #expect(p[keyPath: field.1].bitPattern == value.bitPattern, "type \(type) \(key)") }
            }
            let empty = GDSPReverbParams(type: type, params: [:])
            #expect(empty.hasParams == 1)
            let defaults = Self.typeDefaults[type] ?? [:]
            for (key, path) in Self.fields {
                let want = defaults[key] ?? 0
                #expect(empty[keyPath: path].bitPattern == want.bitPattern, "type \(type) empty \(key)")
            }
            // Each key the type reads, missing alone, takes that type's default.
            for key in defaults.keys {
                var d = ui
                d[key] = nil
                let m = GDSPReverbParams(type: type, params: d)
                if let path = Self.fields.first(where: { $0.0 == key })?.1 {
                    #expect(m[keyPath: path].bitPattern == defaults[key]!.bitPattern, "type \(type) missing \(key)")
                }
            }
            let none = GDSPReverbParams(type: type, params: nil)
            #expect(none.hasParams == 0 && none.type == Int32(type))
        }
        // Hostile values pass through as published (C++ clamps; rv_modes
        // stays a Double, ruling 3).
        let h = GDSPReverbParams(type: 6, params: ["rv_modes": .nan, "rv_decay": .infinity])
        #expect(h.modes.isNaN && h.decay == .infinity)
        // Every key the UI publishes has a field.
        let uiKeys = Set((1...6).flatMap { R.defaults(type: $0).keys })
        #expect(uiKeys.isSubset(of: Set(Self.fields.map(\.0))))
    }

    @Test("create and type guards")
    func createAndTypeGuards() {
        #expect(gdsp_reverb_create(Int32(GDSP_REVERB_OFF), 44100) == nil)
        #expect(gdsp_reverb_create(7, 44100) == nil)
        #expect(gdsp_reverb_create(-1, 44100) == nil)
        // NULL units are no-ops.
        #expect(gdsp_reverb_type(nil) == Int32(GDSP_REVERB_OFF))
        var p = GDSPReverbParams(type: 1, params: [:])
        gdsp_reverb_update(nil, &p)
        gdsp_reverb_modulate(nil, nil)
        gdsp_reverb_process(nil, nil, nil, 64)
        gdsp_reverb_reset(nil)
        #expect(gdsp_reverb_predelay_samples(nil, 44100) == 0)
        var probe = GDSPReverbProbe()
        probe.type = 99
        gdsp_reverb_probe(nil, &probe)
        #expect(probe.type == 0 && probe.slewCount == 0)
        // A unit ignores another type's struct: two units of the type with
        // the same defaults and input, one also given another type's struct,
        // render and probe bit identically; the same values in the unit's
        // own type (the positive control) change the render.
        let hostileish: [String: Double] = ["rv_mix": 1, "rv_decay": 0.3, "rv_size": 0.3, "rv_tension": 1,
                                            "rv_tone": 1, "rv_density": 1, "rv_damping": 1, "rv_modes": 3]
        var created = 0
        for type in 1...6 {
            guard let a = gdsp_reverb_create(Int32(type), 44100),
                  let b = gdsp_reverb_create(Int32(type), 44100),
                  let c = gdsp_reverb_create(Int32(type), 44100) else { continue }
            created += 1
            defer { gdsp_reverb_destroy(a); gdsp_reverb_destroy(b); gdsp_reverb_destroy(c) }
            #expect(gdsp_reverb_type(a) == Int32(type))
            var own = GDSPReverbParams(type: type, params: R.defaults(type: type))
            for u in [a, b, c] { gdsp_reverb_update(u, &own) }
            let other = type == 6 ? 1 : type + 1
            var op = GDSPReverbParams(type: other, params: hostileish)
            gdsp_reverb_update(a, &op)
            var same = GDSPReverbParams(type: type, params: hostileish)
            gdsp_reverb_update(c, &same)
            func render(_ u: OpaquePointer) -> (out: [Float], probe: [UInt64]) {
                let input = TrackFXRender.input(frames: 1024, seed: 0xC5)
                var l = input.l, r = input.r
                for blk in 0..<2 {
                    l.withUnsafeMutableBufferPointer { lp in
                        r.withUnsafeMutableBufferPointer { rp in
                            gdsp_reverb_process(u, lp.baseAddress! + blk * 512, rp.baseAddress! + blk * 512, 512)
                        }
                    }
                }
                var probe = GDSPReverbProbe()
                gdsp_reverb_probe(u, &probe)
                return ((l + r), Self.probeFields(probe))
            }
            let ra = render(a), rb = render(b), rc = render(c)
            #expect(ra.out.map(\.bitPattern) == rb.out.map(\.bitPattern), "type \(type) ignores a type \(other) struct")
            #expect(ra.probe == rb.probe, "type \(type): probe unchanged by a type \(other) struct")
            #expect(rc.out.map(\.bitPattern) != rb.out.map(\.bitPattern), "type \(type): its own struct changes the render")
        }
        // Raise as types land (Task 3: 2, ... Task 7: all 6).
        #expect(created == Self.portedTypes, "C++ units exist for the ported types")
    }

    /// Non-default params per ported type for `nilParamsKeepsLastParams`.
    static let nonDefaults: [Int: [String: Double]] = [
        1: ["rv_size": 2.2, "rv_decay": 8, "rv_mix": 1],
        2: ["rv_tension": 0.9, "rv_drive": 3, "rv_mix": 1],
        3: ["rv_size": 1.8, "rv_decay": 6, "rv_mix": 1],
        4: ["rv_size": 3, "rv_density": 0.9, "rv_decay": 8, "rv_mix": 1],
        5: ["rv_size": 1.7, "rv_decay": 7, "rv_mod": 0.9, "rv_mix": 1],
        6: ["rv_modes": 3, "rv_tone": 400, "rv_decay": 6, "rv_mix": 1],
    ]

    /// A nil-params adoption mid-render applies nothing: the unit keeps the
    /// params adopted before (pins `hasParams == 0` in `gdsp_reverb_update`;
    /// the "nil params" extreme case adopts nil on a fresh unit, a no-op).
    @Test("a nil-params adoption mid-render keeps the last params", arguments: 1...6)
    func nilParamsKeepsLastParams(type: Int) {
        var p = R.defaults(type: type)
        for (k, v) in Self.nonDefaults[type] ?? [:] { p[k] = v }
        var blocks = [Block(frames: 512, params: .some(p))]
        blocks += (1..<30).map { _ in Block(frames: 512) }
        blocks[5].params = .some(nil)
        Self.expectUnit(type: type, blocks, "type \(type) nil params mid-render")
    }

    /// The reverb types with a C++ unit so far.
    static let portedTypes = 6
}

// MARK: shared helpers for the per-type tests

extension ReverbFixtureTests {
    /// Renders `blocks` through the C++ unit and checks the render against
    /// its fixture; from frame `engagedFrom` (nil: no check) the wet output
    /// differs from the dry input by more than -40 dB. The returned render
    /// carries the unit's probe per block (slews, ramped targets).
    @discardableResult
    static func expectUnit(type: Int, sampleRate: Int = 44100, _ blocks: [Block], engagedFrom: Int? = 0,
                           _ label: String, capture: FixtureCapture = .standard, allow: FixtureAllow? = nil,
                           function: String = #function, sourceLocation: SourceLocation = #_sourceLocation)
        -> (cpp: R.CppRender, input: (l: [Float], r: [Float])) {
        let input = R.input(for: blocks)
        let c = R.renderCpp(type: type, sampleRate: sampleRate, blocks, input: input)
        R.expectFixture(type: type, sampleRate: sampleRate, blocks, input: input, cpp: c.render,
                        label, capture: capture, allow: allow, function: function, sourceLocation: sourceLocation)
        #expect(c.probes.count == blocks.count, "\(label): C++ unit exists", sourceLocation: sourceLocation)
        if let from = engagedFrom {
            #expect(R.engaged(c.render, input, from: from), "\(label): C++ wet not engaged",
                    sourceLocation: sourceLocation)
        }
        return (c, input)
    }

    /// `n` blocks of 512 adopting `params` on the first, then 10 blocks at
    /// MIX 1 (so MIX 0 still compares the tank); returns the blocks and the
    /// first frame of the MIX 1 part.
    static func settled(_ params: [String: Double]?, blocks n: Int = 40) -> ([Block], Int) {
        var blocks = [Block(frames: 512, params: .some(params))]
        blocks += (1..<n).map { _ in Block(frames: 512) }
        var wet = params ?? [:]
        wet["rv_mix"] = 1
        blocks.append(Block(frames: 512, params: .some(wet)))
        blocks += (1..<10).map { _ in Block(frames: 512) }
        return (blocks, n * 512)
    }

    /// The defaults-and-extremes cases of `type`: the UI defaults, the
    /// three `updateParams` cases (empty dict, nil params on a fresh unit,
    /// each key missing alone) and each knob at both clamp ends.
    static func extremeCases(type: Int, ends: [(String, Double, Double)])
        -> [(label: String, params: [String: Double]?)] {
        let d = R.defaults(type: type)
        var out: [(label: String, params: [String: Double]?)] = [("defaults", d), ("empty dict", [:]),
                                                                 ("nil params", nil)]
        for key in (typeDefaults[type] ?? [:]).keys.sorted() {
            var m = d
            m[key] = nil
            out.append(("missing \(key)", m))
        }
        for (key, lo, hi) in ends {
            var a = d
            a[key] = lo
            out.append(("\(key) = \(lo)", a))
            var b = d
            b[key] = hi
            out.append(("\(key) = \(hi)", b))
        }
        return out
    }

    /// Runs one defaults-and-extremes case (engaged checked on the MIX 1
    /// part where the case runs MIX 0).
    static func runExtremeCase(type: Int, _ c: (label: String, params: [String: Double]?),
                               function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        let (blocks, wetFrom) = settled(c.params)
        let from = c.params?["rv_mix"] == 0 ? wetFrom : 0
        expectUnit(type: type, blocks, engagedFrom: from, c.label, function: function,
                   sourceLocation: sourceLocation)
    }

    /// A deterministic per-block offset in -amp...amp.
    static func wobble(_ block: Int, _ phase: Double, amp: Double = 0.4) -> Double {
        sin(Double(block) * 0.7 + phase) * amp
    }

    /// `n` modulated blocks of `frames` (every target in `targets`, phases
    /// spread), then `rest` blocks with every offset back to 0.
    static func modulatedBlocks(_ params: [String: Double], targets: [ModTarget], n: Int = 30, rest: Int = 10,
                                frames: Int = 512, amp: Double = 0.4) -> [Block] {
        var blocks: [Block] = []
        for i in 0..<n {
            var mod: [ModTarget: Double] = [:]
            for (k, t) in targets.enumerated() { mod[t] = wobble(i, Double(k) * 1.3, amp: amp) }
            blocks.append(Block(frames: frames, params: i == 0 ? .some(params) : .none, mod: mod))
        }
        blocks += (0..<rest).map { _ in Block(frames: frames) }
        return blocks
    }

    /// Blocks of `size` frames covering about `total` frames, the middle
    /// third modulated on `targets`.
    /// Two 0-frame blocks pin that a 0-frame call still runs the block-rate
    /// work: one modulated in the middle third, and one at two thirds that
    /// adopts changed params (MIX, DECAY and SIZE where the type has them).
    static func sizedBlocks(_ params: [String: Double], size: Int, total: Int, targets: [ModTarget]) -> [Block] {
        let n = max(3, (total + size - 1) / size)
        var blocks = (0..<n).map { i in
            var mod: [ModTarget: Double] = [:]
            if i >= n / 3 && i < 2 * n / 3 {
                for (k, t) in targets.enumerated() { mod[t] = wobble(i * size / 512, Double(k), amp: 0.3) }
            }
            return Block(frames: size, params: i == 0 ? .some(params) : .none, mod: mod)
        }
        var changed = params
        changed["rv_mix"] = 0.8
        if let d = params["rv_decay"] { changed["rv_decay"] = d * 1.5 }
        if let sz = params["rv_size"] { changed["rv_size"] = sz * 0.8 }
        if let t = params["rv_tension"] { changed["rv_tension"] = t * 0.5 }
        blocks.insert(Block(frames: 0, params: .some(changed)), at: 2 * n / 3)
        var zero = Block(frames: 0)
        zero.mod = blocks[n / 2].mod
        blocks.insert(zero, at: n / 2)
        return blocks
    }

    /// 10 blocks of `params`, a block with a NaN at its last frame (block
    /// 10), then 40 blocks: the fixture, NaN in the NaN block, and finite
    /// exactly from block `finiteFrom` (not from the block before),
    /// engaged there.
    static func expectNaNFlush(type: Int, _ params: [String: Double], finiteFrom: Int, _ label: String,
                               function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        var blocks = [Block(frames: 512, params: .some(params))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, nan: true))
        blocks += (0..<40).map { _ in Block(frames: 512) }
        let (c, input) = expectUnit(type: type, blocks, label, function: function,
                                    sourceLocation: sourceLocation)
        let nanStart = R.frameOffset(blocks, block: 10)
        #expect(!R.finite(c.render, from: nanStart), "\(label): the NaN block is NaN", sourceLocation: sourceLocation)
        let after = R.frameOffset(blocks, block: finiteFrom)
        let before = R.frameOffset(blocks, block: finiteFrom - 1)
        #expect(R.finite(c.render, from: after), "\(label): finite after", sourceLocation: sourceLocation)
        #expect(!R.finite(c.render, from: before),
                "\(label): not finite from block \(finiteFrom - 1)", sourceLocation: sourceLocation)
        #expect(R.engaged(c.render, input, from: after), "\(label): engaged after", sourceLocation: sourceLocation)
    }

    static let hostileValues: [Double] = [.nan, .infinity, -.infinity, 0, -5, 1e300]

    /// Every hostile value of `key` on `type` against its fixture (NaN
    /// included).
    static func runHostile(type: Int, key: String, mod: [ModTarget: Double], function: String = #function,
                           sourceLocation: SourceLocation = #_sourceLocation) {
        for v in hostileValues {
            var p = R.defaults(type: type)
            p[key] = v
            var blocks = [Block(frames: 512, params: .some(p))]
            blocks += (1..<16).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
            let input = R.input(for: blocks)
            let c = R.renderCpp(type: type, blocks, input: input)
            R.expectFixture(type: type, blocks, input: input, cpp: c.render, "\(key) = \(v)",
                            capture: .small,
                            function: function, sourceLocation: sourceLocation)
        }
    }

    /// 100 blocks of update / modulate / process on one unit of `type`
    /// under modulation: no malloc and no operator new.
    static func expectNoAllocation(type: Int, mod: [ModTarget: Double],
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        guard let u = gdsp_reverb_create(Int32(type), 44100) else {
            Issue.record("type \(type): no C++ unit", sourceLocation: sourceLocation)
            return
        }
        defer { gdsp_reverb_destroy(u) }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let (srcL, srcR) = DelayFixtureTests.allocSource(frames: n, seed: 3)
        defer { srcL.deallocate(); srcR.deallocate() }
        let p = UnsafeMutablePointer<GDSPReverbParams>.allocate(capacity: 1)
        defer { p.deallocate() }
        p.initialize(to: GDSPReverbParams(type: type, params: R.defaults(type: type)))
        let table = TrackFXRender.table(mod)
        let row = table.fxRow(track: 0)
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<100 {
            if i % 10 == 0 { gdsp_reverb_update(u, p) }
            gdsp_reverb_modulate(u, i % 2 == 0 ? row : nil)
            l.update(from: srcL, count: n)
            r.update(from: srcR, count: n)
            gdsp_reverb_process(u, l, r, Int32(n))
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)", sourceLocation: sourceLocation)
        #expect(news == 0, "operator new counter \(news)", sourceLocation: sourceLocation)
    }
}

// MARK: FDN (type 1)

extension ReverbFixtureTests {
    static let fdnTargets: [ModTarget] = [.rvMix, .rvDecay, .rvDamping, .rvDiffusion, .rvLowCut, .rvHighCut,
                                          .rvSize, .rvPredelay]
    static let fdnCases = extremeCases(type: 1, ends: [
        ("rv_size", 0.1, 3), ("rv_predelay", 0, 100), ("rv_decay", 0.1, 20), ("rv_damping", 0, 1),
        ("rv_diffusion", 0, 1), ("rv_low_cut", 20, 500), ("rv_high_cut", 1000, 20000), ("rv_mix", 0, 1),
    ])

    @Test("FDN: defaults and extremes", arguments: 0..<27)
    func fdnDefaultsAndExtremes(index: Int) {
        Self.runExtremeCase(type: 1, Self.fdnCases[index])
    }

    @Test("FDN: the case list covers every case")
    func fdnCaseCount() { #expect(Self.fdnCases.count == 27) }

    @Test("FDN: modulation of every target, then back to 0")
    func fdnModulation() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 1), targets: Self.fdnTargets)
        Self.expectUnit(type: 1, blocks, "FDN modulation")
        // Each target alone.
        for t in Self.fdnTargets {
            let b = Self.modulatedBlocks(R.defaults(type: 1), targets: [t], n: 12, rest: 6)
            Self.expectUnit(type: 1, b, "FDN \(t) alone")
        }
    }

    @Test("FDN: an unmodulated size change glides, also one after a size offset")
    func fdnKnobTurnGlides() {
        let d = R.defaults(type: 1)
        var big = d
        big["rv_size"] = 2.2
        var small = d
        small["rv_size"] = 0.6
        var blocks = [Block(frames: 512, params: .some(d))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, params: .some(big)))  // glide
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks += (0..<4).map { _ in Block(frames: 512, mod: [.rvSize: -0.35, .rvPredelay: 0.3]) }
        blocks += (0..<3).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, params: .some(small)))  // glide (slews not settled)
        blocks += (0..<8).map { _ in Block(frames: 512) }
        // A turn one block before the reset, still gliding when the reset
        // lands with a new value: the reset snaps over a running glide.
        var turn = small
        turn["rv_size"] = 1.5
        turn["rv_predelay"] = 40
        blocks.append(Block(frames: 512, params: .some(turn)))
        let resetBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(small), reset: true))  // a reset snaps
        blocks += (0..<2).map { _ in Block(frames: 512) }
        // PREDELAY 12 -> 60 ms on its own block: 2117 samples, about 8 blocks
        // of glide.
        var pre = small
        pre["rv_predelay"] = 60
        let preBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(pre)))
        blocks += (0..<12).map { _ in Block(frames: 512) }
        // A new snap epoch with a changed length snaps (Play, a load).
        var fresh = pre
        fresh["rv_size"] = 2.0
        fresh["rv_predelay"] = 30  // pins markFresh's preTarget = 0 on both sides
        let epochBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(fresh), snapEpoch: 1))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let (c, _) = Self.expectUnit(type: 1, blocks, "FDN knob turn glide")
        #expect(c.slewCurrents[epochBlock] == c.slewTargets[epochBlock]
                && c.slewTargets[epochBlock] != c.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        // Non-vacuity: each knob turn is still gliding at the end of its
        // block (every step moves the longest line by more than 256
        // samples); the reset block's slews sit on their targets.
        #expect(c.slewCurrents[10] != c.slewTargets[10], "the knob turn glides")
        #expect(c.slewCurrents[27] != c.slewTargets[27], "glide after an offset")
        #expect(c.slewCurrents[resetBlock - 1] != c.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(c.slewCurrents[resetBlock] == c.slewTargets[resetBlock]
                && c.slewTargets[resetBlock] != c.slewTargets[resetBlock - 1], "a reset snaps")
        // PREDELAY: its slot (the last slew) glides into the reset, which
        // snaps it (`preTarget = 0`, the only PREDELAY snap path).
        #expect(c.slewCurrents[resetBlock - 1].last != c.slewTargets[resetBlock - 1].last, "PREDELAY gliding")
        #expect(c.slewCurrents[resetBlock].last == c.slewTargets[resetBlock].last
                && c.slewTargets[resetBlock].last != c.slewTargets[resetBlock - 1].last, "PREDELAY snaps on reset")
        // The pre-delay slot is the last slew: only it moves at `preBlock`.
        #expect(c.slewCurrents[preBlock].last != c.slewTargets[preBlock].last, "the PREDELAY turn glides")
        #expect(c.slewCurrents[preBlock].dropLast() == c.slewTargets[preBlock].dropLast())
        #expect(c.slewCurrents.last == c.slewTargets.last, "settled")
    }

    @Test("FDN: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func fdnBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 1), size: size, total: total, targets: Self.fdnTargets)
        Self.expectUnit(type: 1, blocks, "FDN blocks of \(size)")
    }

    @Test("FDN: reset mid tail and a long tail")
    func fdnResetAndLongTail() {
        var reset = R.longTail(type: 1, params: R.defaults(type: 1), seconds: 2)
        reset[29].mod = [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.2, .rvPredelay: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[50].reset = true
        Self.expectUnit(type: 1, reset, "FDN reset")
        var p = R.defaults(type: 1)
        p["rv_decay"] = 20
        p["rv_mix"] = 1
        let tail = R.longTail(type: 1, params: p, seconds: 10)
        let (c, _) = Self.expectUnit(type: 1, tail, "FDN decay 20")
        let inputEnd = R.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        let tailFrom = c.render.l.count - 44100
        #expect(R.peakDB(c.render, from: tailFrom) > -80, "C++ tail audible")
        #expect(tailFrom > inputEnd)
    }

    @Test("FDN: a NaN in the input is flushed")
    func fdnNaNFlush() {
        // The guard checks only lossStates[0] at a block start: the NaN
        // passes the pre-delay into every line, the taps (L / 3) output it
        // first, and line 0's feedback read poisons lossStates[0] some blocks
        // later; the next block flushes. So the output is finite once the
        // guard state is poisoned and the next block flushes, not from the
        // block after the NaN: from block 16 at the defaults (12 ms, line 0
        // 1559 samples), from block 29 at size 3 / pre-delay 100 ms.
        Self.expectNaNFlush(type: 1, R.defaults(type: 1), finiteFrom: 16, "FDN NaN")
        var big = R.defaults(type: 1)
        big["rv_size"] = 3
        big["rv_predelay"] = 100
        Self.expectNaNFlush(type: 1, big, finiteFrom: 29, "FDN NaN size 3, pre-delay 100")
    }

    @Test("FDN: at 96 kHz")
    func fdnAt96k() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 1), targets: Self.fdnTargets, n: 30, rest: 20)
        Self.expectUnit(type: 1, sampleRate: 96_000, blocks, "FDN 96k")
    }


    @Test("hostile params: FDN", arguments: ["rv_size", "rv_predelay", "rv_decay", "rv_damping", "rv_diffusion",
                                             "rv_low_cut", "rv_high_cut", "rv_mix"])
    func hostileParamsFDN(key: String) {
        Self.runHostile(type: 1, key: key, mod: [.rvSize: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvPredelay: 0.2])
    }

    @Test("an FDN unit does not allocate")
    func fdnUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 1, mod: [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvPredelay: 0.4,
                                               .rvDamping: 0.2, .rvLowCut: 0.1, .rvHighCut: -0.1, .rvDiffusion: 0.2])
    }
}

// MARK: Spring (type 2)

extension ReverbFixtureTests {
    static let springTargets: [ModTarget] = [.rvTension, .rvDecay, .rvTone, .rvDrive, .rvBounce, .rvDamping, .rvMix]
    static let springCases = extremeCases(type: 2, ends: [
        ("rv_tension", 0, 1), ("rv_decay", 0.5, 8), ("rv_bounce", 0, 1), ("rv_tone", 0, 1),
        ("rv_damping", 0, 1), ("rv_drive", 0.5, 3), ("rv_mix", 0, 1),
    ])

    @Test("Spring: drive makeup matches its table fixture")
    func springDriveMakeupPinned() {
        var drives = stride(from: 50, through: 300, by: 1).map { Float($0) / 100 }
        drives.append(.nan)
        let cs = drives.map { gdsp_reverb_spring_drive_makeup($0) }
        R.expectTable("springDriveMakeupPinned/table", cpp: cs,
                      description: "drive 0.50...3.00 by 0.01, then NaN", type: 2)
        #expect(gdsp_reverb_spring_drive_makeup(1.2) == 1)
    }

    @Test("Spring: rotation coefficients match their table fixture")
    func springRotationPinned() {
        var cs: [Float] = []
        for i in 0...1000 {
            let bounce = Float(i) / 1000
            var out: [Float] = [0, 0, 0]
            gdsp_reverb_spring_rotation(bounce, &out)
            cs += out
        }
        R.expectTable("springRotationPinned/table", cpp: cs,
                      description: "bounce 0...1 by 0.001: diag, fwd, bwd", type: 2)
    }

    @Test("Spring: defaults and extremes", arguments: 0..<24)
    func springDefaultsAndExtremes(index: Int) {
        Self.runExtremeCase(type: 2, Self.springCases[index])
    }

    @Test("Spring: the case list covers every case")
    func springCaseCount() { #expect(Self.springCases.count == 24) }

    @Test("Spring: modulation of every target, then back to 0")
    func springModulation() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 2), targets: Self.springTargets)
        let (c, _) = Self.expectUnit(type: 2, blocks, "Spring modulation")
        #expect(c.ramped.contains(true) && c.ramped.contains(false), "ramps ran and settled")
        for t in Self.springTargets {
            let b = Self.modulatedBlocks(R.defaults(type: 2), targets: [t], n: 12, rest: 6)
            Self.expectUnit(type: 2, b, "Spring \(t) alone")
        }
        // A tension glide with the stage step limit (a large offset).
        let g = Self.modulatedBlocks(R.defaults(type: 2), targets: [.rvTension], n: 8, rest: 12, amp: 1)
        let (gc, _) = Self.expectUnit(type: 2, g, "Spring tension glide")
        #expect(gc.slewCurrents.indices.contains { gc.slewCurrents[$0] != gc.slewTargets[$0] }, "glided")
    }

    @Test("Spring: a BOUNCE sweep 0...1 step 0.001 through process")
    func springBounceSweepThroughProcess() {
        var p = R.defaults(type: 2)
        p["rv_mix"] = 1
        let blocks = (0...1000).map { i in
            var q = p
            q["rv_bounce"] = Double(i) / 1000
            return Block(frames: 96, params: .some(q))
        }
        Self.expectUnit(type: 2, blocks, "Spring bounce sweep")
    }

    @Test("Spring: an unmodulated tension change glides, also one after a tension offset")
    func springKnobTurnGlides() {
        let d = R.defaults(type: 2)
        var hi = d
        hi["rv_tension"] = 0.9
        var lo = d
        lo["rv_tension"] = 0.1
        var blocks = [Block(frames: 512, params: .some(d))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, params: .some(hi)))  // glide
        blocks += (0..<9).map { _ in Block(frames: 512) }
        // Two offset blocks: the longest stage glides 64 samples per block,
        // so the slews have not settled when the knob turns at block 22.
        blocks += (0..<2).map { _ in Block(frames: 512, mod: [.rvTension: -0.6]) }
        blocks.append(Block(frames: 512, params: .some(lo)))  // glide
        blocks += (0..<8).map { _ in Block(frames: 512) }
        // A turn one block before the reset, still gliding when the reset
        // lands with a new value: the reset snaps over a running glide.
        var turn = lo
        turn["rv_tension"] = 0.9
        blocks.append(Block(frames: 512, params: .some(turn)))
        let resetBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(lo), reset: true))  // a reset snaps
        blocks += (0..<10).map { _ in Block(frames: 512) }
        // A new snap epoch with a changed length snaps (Play, a load).
        var fresh = lo
        fresh["rv_tension"] = 0.8
        let epochBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(fresh), snapEpoch: 1))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let (c, _) = Self.expectUnit(type: 2, blocks, "Spring knob turn glide")
        #expect(c.slewCurrents[epochBlock] == c.slewTargets[epochBlock]
                && c.slewTargets[epochBlock] != c.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        #expect(c.slewCurrents[10] != c.slewTargets[10], "the knob turn glides")
        #expect(c.slewCurrents[22] != c.slewTargets[22], "glide after an offset")
        #expect(c.slewCurrents[resetBlock - 1] != c.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(c.slewCurrents[resetBlock] == c.slewTargets[resetBlock]
                && c.slewTargets[resetBlock] != c.slewTargets[resetBlock - 1], "a reset snaps")
        #expect(c.slewCurrents.last == c.slewTargets.last, "settled")
    }

    @Test("Spring: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func springBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 2), size: size, total: total, targets: Self.springTargets)
        Self.expectUnit(type: 2, blocks, "Spring blocks of \(size)")
    }

    @Test("Spring: reset mid tail and a long tail")
    func springResetAndLongTail() {
        var reset = R.longTail(type: 2, params: R.defaults(type: 2), seconds: 2)
        reset[29].mod = [.rvTension: 0.3, .rvDrive: 0.2, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvDrive: 0.3, .rvTension: 0.2]
        reset[50].reset = true
        Self.expectUnit(type: 2, reset, "Spring reset")
        var p = R.defaults(type: 2)
        p["rv_decay"] = 8
        p["rv_mix"] = 1
        let tail = R.longTail(type: 2, params: p, seconds: 10)
        let (c, _) = Self.expectUnit(type: 2, tail, "Spring decay 8")
        let tailFrom = c.render.l.count - 44100 * 5
        #expect(R.peakDB(c.render, from: tailFrom) > -80, "C++ tail audible")
    }

    @Test("Spring: a NaN in the input is flushed")
    func springNaNFlush() {
        // springState[0] is NaN at the end of the NaN block (the guard state
        // is poisoned in the NaN block itself): the next block flushes.
        Self.expectNaNFlush(type: 2, R.defaults(type: 2), finiteFrom: 11, "Spring NaN")
    }

    @Test("Spring: at 96 kHz")
    func springAt96k() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 2), targets: Self.springTargets, n: 30, rest: 20)
        Self.expectUnit(type: 2, sampleRate: 96_000, blocks, "Spring 96k")
    }

    @Test("hostile params: Spring", arguments: ["rv_tension", "rv_decay", "rv_bounce", "rv_tone", "rv_damping",
                                                "rv_drive", "rv_mix"])
    func hostileParamsSpring(key: String) {
        Self.runHostile(type: 2, key: key, mod: [.rvTension: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvDrive: 0.2])
    }

    @Test("a Spring unit does not allocate")
    func springUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 2, mod: [.rvTension: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvTone: 0.4,
                                               .rvDamping: 0.2, .rvDrive: 0.3, .rvBounce: -0.1])
    }
}

// MARK: Diffusion (type 3)

extension ReverbFixtureTests {
    static let diffusionTargets: [ModTarget] = [.rvMix, .rvDecay, .rvDiffusion, .rvDamping, .rvMod, .rvLowCut,
                                                .rvHighCut, .rvSize]
    static let diffusionCases: [(label: String, params: [String: Double]?)] = {
        var cases = extremeCases(type: 3, ends: [
            ("rv_size", 0.2, 2), ("rv_decay", 0.3, 8), ("rv_diffusion", 0, 1), ("rv_damping", 0, 1),
            ("rv_mod", 0, 1), ("rv_low_cut", 20, 500), ("rv_high_cut", 1000, 20000), ("rv_mix", 0, 1),
        ])
        // Size 2 with MOD 1: a comb read reaches its length + 4.
        var big = R.defaults(type: 3)
        big["rv_size"] = 2
        big["rv_mod"] = 1
        cases.append(("size 2, mod 1", big))
        return cases
    }()

    @Test("Diffusion: defaults and extremes", arguments: 0..<28)
    func diffusionDefaultsAndExtremes(index: Int) {
        Self.runExtremeCase(type: 3, Self.diffusionCases[index])
    }

    @Test("Diffusion: the case list covers every case")
    func diffusionCaseCount() { #expect(Self.diffusionCases.count == 28) }

    @Test("Diffusion: modulation of every target, then back to 0")
    func diffusionModulation() {
        var p = R.defaults(type: 3)
        p["rv_mod"] = 0.8
        // SIZE moves with MOD > 0, so the integer sin offsets land on gliding reads.
        let blocks = Self.modulatedBlocks(p, targets: Self.diffusionTargets)
        let (c, _) = Self.expectUnit(type: 3, blocks, "Diffusion modulation")
        #expect(c.slewCurrents.indices.contains { c.slewCurrents[$0] != c.slewTargets[$0] }, "glided")
        #expect(c.slewCurrents.last == c.slewTargets.last, "settled after the offsets end")
        for t in Self.diffusionTargets {
            let b = Self.modulatedBlocks(p, targets: [t], n: 12, rest: 6)
            Self.expectUnit(type: 3, b, "Diffusion \(t) alone")
        }
        // A large SIZE offset at MOD 1.
        p["rv_mod"] = 1
        let g = Self.modulatedBlocks(p, targets: [.rvSize, .rvMod], n: 8, rest: 12, amp: 1)
        Self.expectUnit(type: 3, g, "Diffusion size glide at MOD 1")
    }

    @Test("Diffusion: an unmodulated size change glides, also one after a size offset")
    func diffusionKnobTurnGlides() {
        let d = R.defaults(type: 3)
        var big = d
        big["rv_size"] = 1.8
        var small = d
        small["rv_size"] = 0.4
        var blocks = [Block(frames: 512, params: .some(d))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, params: .some(big)))  // glide
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks += (0..<2).map { _ in Block(frames: 512, mod: [.rvSize: -0.6]) }
        blocks.append(Block(frames: 512, params: .some(small)))  // glide
        blocks += (0..<8).map { _ in Block(frames: 512) }
        // A turn one block before the reset, still gliding when the reset
        // lands with a new value: the reset snaps over a running glide.
        var turn = small
        turn["rv_size"] = 1.2
        blocks.append(Block(frames: 512, params: .some(turn)))
        let resetBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(small), reset: true))  // a reset snaps
        blocks += (0..<10).map { _ in Block(frames: 512) }
        // A new snap epoch with a changed length snaps (Play, a load).
        var fresh = small
        fresh["rv_size"] = 1.6
        let epochBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(fresh), snapEpoch: 1))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let (c, _) = Self.expectUnit(type: 3, blocks, "Diffusion knob turn glide")
        #expect(c.slewCurrents[epochBlock] == c.slewTargets[epochBlock]
                && c.slewTargets[epochBlock] != c.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        #expect(c.slewCurrents[10] != c.slewTargets[10], "the knob turn glides")
        #expect(c.slewCurrents[22] != c.slewTargets[22], "glide after an offset")
        #expect(c.slewCurrents[resetBlock - 1] != c.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(c.slewCurrents[resetBlock] == c.slewTargets[resetBlock]
                && c.slewTargets[resetBlock] != c.slewTargets[resetBlock - 1], "a reset snaps")
        #expect(c.slewCurrents.last == c.slewTargets.last, "settled")
    }

    @Test("Diffusion: after a reset the four mod phases restart at 0, 0.25, 0.5, 0.75")
    func diffusionPhasesAfterReset() {
        let blocks = Self.diffusionResetBlocks()
        let p = blocks[0].fixtureSettings ?? [:]
        let (c, input) = Self.expectUnit(type: 3, blocks, "Diffusion reset at MOD 1")
        // From the reset on, the unit equals a fresh unit fed the same input
        // from that block (the phases restart, the tank is clear).
        var fresh = Array(blocks[23...])
        fresh[0].reset = false
        fresh[0].params = .some(p)
        let from = R.frameOffset(blocks, block: 23)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let fc = R.renderCpp(type: 3, fresh, input: tail)
        let cAfter = TrackFXRender.Render(l: Array(c.render.l[from...]), r: Array(c.render.r[from...]), probes: [])
        #expect(TrackFXRender.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")
    }

    @Test("Diffusion: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func diffusionBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 3), size: size, total: total,
                                      targets: Self.diffusionTargets)
        Self.expectUnit(type: 3, blocks, "Diffusion blocks of \(size)")
    }

    @Test("Diffusion: reset mid tail and a long tail")
    func diffusionResetAndLongTail() {
        var reset = R.longTail(type: 3, params: R.defaults(type: 3), seconds: 2)
        reset[29].mod = [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvSize: 0.3, .rvMod: 0.2]
        reset[50].reset = true
        Self.expectUnit(type: 3, reset, "Diffusion reset")
        var p = R.defaults(type: 3)
        p["rv_decay"] = 8
        p["rv_mix"] = 1
        let tail = R.longTail(type: 3, params: p, seconds: 10)
        let (c, _) = Self.expectUnit(type: 3, tail, "Diffusion decay 8")
        let inputEnd = R.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        let tailFrom = c.render.l.count - 44100 * 5
        #expect(tailFrom > inputEnd)
        #expect(R.peakDB(c.render, from: tailFrom) > -80, "C++ tail audible")
    }

    @Test("Diffusion: a NaN in the input is flushed")
    func diffusionNaNFlush() {
        // The guard checks combStates[0] at a block start. The NaN (last
        // frame of block 10) comes back out of comb 0 1687 samples later, in
        // block 14, poisoning combStates[0]; block 15's guard flushes. Finite
        // once the guard state is poisoned and the next block flushes.
        Self.expectNaNFlush(type: 3, R.defaults(type: 3), finiteFrom: 15, "Diffusion NaN")
    }

    @Test("Diffusion: at 96 kHz")
    func diffusionAt96k() {
        var p = R.defaults(type: 3)
        p["rv_mod"] = 0.7
        let blocks = Self.modulatedBlocks(p, targets: Self.diffusionTargets, n: 30, rest: 20)
        Self.expectUnit(type: 3, sampleRate: 96_000, blocks, "Diffusion 96k")
    }

    @Test("hostile params: Diffusion", arguments: ["rv_size", "rv_decay", "rv_diffusion", "rv_damping", "rv_mod",
                                                   "rv_low_cut", "rv_high_cut", "rv_mix"])
    func hostileParamsDiffusion(key: String) {
        Self.runHostile(type: 3, key: key, mod: [.rvSize: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvMod: 0.3])
    }

    @Test("a Diffusion unit does not allocate")
    func diffusionUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 3, mod: [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvMod: 0.4,
                                               .rvDamping: 0.2, .rvLowCut: 0.1, .rvHighCut: -0.1, .rvDiffusion: 0.2])
    }
}

// MARK: Granular (type 4)

extension ReverbFixtureTests {
    static let granularTargets: [ModTarget] = [.rvDensity, .rvDecay, .rvGrain, .rvPitch, .rvSize, .rvSpread, .rvMix]
    static let granularCases: [(label: String, params: [String: Double]?)] = {
        var cases = extremeCases(type: 4, ends: [
            ("rv_size", 0.1, 4), ("rv_density", 0, 1), ("rv_grain", 20, 500), ("rv_decay", 0.5, 10),
            ("rv_pitch", -12, 12), ("rv_spread", 0, 1), ("rv_mix", 0, 1),
        ])
        var unison = R.defaults(type: 4)
        unison["rv_pitch"] = 0
        unison["rv_spread"] = 0
        cases.append(("pitch 0, spread 0", unison))
        // Grain 500 ms with size 0.1 s: maxOffset is small against the grain.
        var small = R.defaults(type: 4)
        small["rv_grain"] = 500
        small["rv_size"] = 0.1
        cases.append(("grain 500, size 0.1", small))
        return cases
    }()

    /// One grain state as bit patterns: rng, spawn counter, active flags,
    /// then the 16 read positions L, R and phases.
    typealias GrainState = [UInt64]

    static func grainState(_ p: GDSPReverbProbe) -> GrainState {
        func floats<T>(_ t: T) -> [UInt64] {
            withUnsafeBytes(of: t) { $0.bindMemory(to: Float.self).map { UInt64($0.bitPattern) } }
        }
        let active = (0..<16).map { UInt64((p.activeMask >> UInt32($0)) & 1) }
        return [UInt64(p.rng), UInt64(bitPattern: Int64(p.spawnCounter))] + active
            + floats(p.grainReadL) + floats(p.grainReadR) + floats(p.grainPhase)
    }

    /// The C++ unit on `input` (against its fixture when `label` is set) and
    /// its grain state after every block.
    static func grainRun(_ blocks: [Block], input: (l: [Float], r: [Float]), fixture label: String?,
                         capture: FixtureCapture = .standard, allow: FixtureAllow? = nil,
                         function: String = #function, sourceLocation: SourceLocation = #_sourceLocation)
        -> (cpp: R.CppRender, cppStates: [GrainState]) {
        let c = R.renderCpp(type: 4, blocks, input: input)
        if let label {
            R.expectFixture(type: 4, blocks, input: input, cpp: c.render, label, capture: capture,
                            allow: allow, function: function, sourceLocation: sourceLocation)
        }
        return (c, c.probes.map { grainState($0) })
    }

    @Test("Granular: the grain decisions alone, on silence, noise and a -12 dBFS square")
    func granularGrainStateAlone() {
        var p = R.defaults(type: 4)
        p["rv_pitch"] = 5
        let blocks = Self.modulatedBlocks(p, targets: Self.granularTargets, n: 40, rest: 20)
        let frames = blocks.reduce(0) { $0 + $1.frames }
        let silence = (l: [Float](repeating: 0, count: frames), r: [Float](repeating: 0, count: frames))
        let noise = R.input(for: blocks)
        let amp = Float(pow(10.0, -12.0 / 20))
        let square = (l: (0..<frames).map { ($0 / 50) % 2 == 0 ? amp : -amp },
                      r: (0..<frames).map { ($0 / 73) % 2 == 0 ? amp : -amp })
        var sequences: [[GrainState]] = []
        for (label, input) in [("silence", silence), ("noise", noise), ("square", square)] {
            let run = Self.grainRun(blocks, input: input, fixture: label,
                                    allow: label == "silence" ? .silent("Granular on silent input") : nil)
            #expect(run.cppStates.count == blocks.count, "\(label)")
            #expect(R.finite(run.cpp.render), "\(label): finite throughout")
            sequences.append(run.cppStates)
        }
        // The decisions depend on the LCG, counters and params only.
        #expect(sequences[0] == sequences[1] && sequences[1] == sequences[2], "input-independent")
        // Non-vacuity: grains spawned, moved and died.
        let actives = sequences[0].map { $0[2..<18].reduce(0, +) }
        #expect(actives.contains { $0 > 2 } && Set(sequences[0].map { $0[0] }).count > 10)
        #expect(R.engaged(Self.grainRun(blocks, input: square, fixture: nil).cpp.render, square), "square engaged")
    }

    @Test("Granular: defaults and extremes", arguments: 0..<26)
    func granularDefaultsAndExtremes(index: Int) {
        Self.runExtremeCase(type: 4, Self.granularCases[index])
    }

    @Test("Granular: the case list covers every case")
    func granularCaseCount() { #expect(Self.granularCases.count == 26) }

    @Test("Granular: modulation of every target, then back to 0")
    func granularModulation() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 4), targets: Self.granularTargets)
        let (c, _) = Self.expectUnit(type: 4, blocks, "Granular modulation")
        #expect(c.ramped.contains(true) && c.ramped.contains(false), "ramps ran and settled")
        for t in Self.granularTargets {
            let b = Self.modulatedBlocks(R.defaults(type: 4), targets: [t], n: 12, rest: 6)
            Self.expectUnit(type: 4, b, "Granular \(t) alone")
        }
        // Large pitch steps (stepped target) and size swings.
        let g = Self.modulatedBlocks(R.defaults(type: 4), targets: [.rvPitch, .rvSize], n: 12, rest: 6, amp: 1)
        Self.expectUnit(type: 4, g, "Granular pitch / size swings")
    }

    @Test("Granular: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func granularBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 4), size: size, total: total,
                                      targets: Self.granularTargets)
        Self.expectUnit(type: 4, blocks, "Granular blocks of \(size)")
    }

    @Test("Granular: reset re-seeds the LCG, and a long tail")
    func granularResetAndLongTail() {
        var reset = R.longTail(type: 4, params: R.defaults(type: 4), seconds: 2)
        reset[29].mod = [.rvDensity: 0.3, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvDensity: 0.3, .rvDecay: 0.2]
        reset[50].reset = true
        let (c, input) = Self.expectUnit(type: 4, reset, "Granular reset")
        // From the reset on, the unit equals a fresh unit (LCG at 1,
        // counters zero, no grains, buffers clear) fed the same input.
        var fresh = Array(reset[50...])
        fresh[0].reset = false
        fresh[0].params = .some(R.defaults(type: 4))
        let from = R.frameOffset(reset, block: 50)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let fc = R.renderCpp(type: 4, fresh, input: tail)
        let cAfter = TrackFXRender.Render(l: Array(c.render.l[from...]), r: Array(c.render.r[from...]), probes: [])
        #expect(TrackFXRender.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")
        if c.probes.count == reset.count, !fc.probes.isEmpty {
            #expect(Self.grainState(c.probes[50]) == Self.grainState(fc.probes[0]), "C++ grain state as fresh")
        }

        var p = R.defaults(type: 4)
        p["rv_decay"] = 10
        p["rv_mix"] = 1
        let long = R.longTail(type: 4, params: p, seconds: 10)
        let (lc, _) = Self.expectUnit(type: 4, long, "Granular decay 10")
        let inputEnd = R.frameOffset(long, block: long.firstIndex { $0.silence } ?? 0)
        let tailFrom = inputEnd + 44100 * 2
        #expect(R.peakDB(lc.render, from: tailFrom) > -80, "C++ tail audible")
    }

    @Test("Granular: a NaN in the input flushes the feedback, the buffers and every grain")
    func granularNaNFlush() {
        var p = R.defaults(type: 4)
        p["rv_size"] = 0.3
        var blocks = [Block(frames: 512, params: .some(p))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, nan: true))
        blocks += (0..<60).map { _ in Block(frames: 512) }
        let input = R.input(for: blocks)
        let run = Self.grainRun(blocks, input: input, fixture: "NaN flush")
        // The flush block: the last block with a NaN in the output (a grain
        // read the NaN, the feedback went NaN, the end-of-block guard ran).
        // Here it is the NaN block itself: a grain whose R read was clamped
        // to offset 1 (`min(max(offsetL + scatter, 1), maxOffset)`) taps the
        // newest sample at PITCH 0, so it reads the NaN in the same frame.
        let starts = (0...blocks.count).map { R.frameOffset(blocks, block: $0) }
        let nanBlocks = (0..<blocks.count).filter { b in
            (starts[b]..<starts[b + 1]).contains { run.cpp.render.l[$0].isNaN || run.cpp.render.r[$0].isNaN }
        }
        guard let flush = nanBlocks.last else { Issue.record("no NaN block"); return }
        guard run.cppStates.count == blocks.count else { Issue.record("no C++ unit"); return }
        #expect(nanBlocks.first == 10 && flush >= 10)
        #expect(flush < blocks.count - 10)
        #expect(run.cppStates[flush - 1][2..<18].contains(1), "grains were active before the flush")
        // Every grain dropped at the flush.
        #expect(run.cppStates[flush][2..<18].allSatisfy { $0 == 0 }, "C++ grains dropped")
        let after = starts[flush + 1]
        #expect(R.finite(run.cpp.render, from: after), "finite after")
        #expect(R.engaged(run.cpp.render, input, from: after), "engaged after")
    }

    @Test("Granular: at 96 kHz")
    func granularAt96k() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 4), targets: Self.granularTargets, n: 30, rest: 20)
        Self.expectUnit(type: 4, sampleRate: 96_000, blocks, "Granular 96k")
    }

    @Test("hostile params: Granular", arguments: ["rv_size", "rv_density", "rv_grain", "rv_decay", "rv_pitch",
                                                  "rv_spread", "rv_mix"])
    func hostileParamsGranular(key: String) {
        Self.runHostile(type: 4, key: key, mod: [.rvSize: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvPitch: 0.3,
                                                 .rvDensity: 0.2])
    }

    @Test("a Granular unit does not allocate")
    func granularUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 4, mod: [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvDensity: 0.4,
                                               .rvGrain: 0.2, .rvPitch: 0.3, .rvSpread: -0.1])
    }
}

// MARK: Plate (type 5)

extension ReverbFixtureTests {
    static let plateTargets: [ModTarget] = [.rvMix, .rvDecay, .rvDamping, .rvDiffusion, .rvMod, .rvLowCut, .rvSize]
    static let plateCases: [(label: String, params: [String: Double]?)] = {
        var cases = extremeCases(type: 5, ends: [
            ("rv_size", 0.3, 2), ("rv_decay", 0.3, 10), ("rv_damping", 0, 1), ("rv_diffusion", 0, 1),
            ("rv_mod", 0, 1), ("rv_low_cut", 20, 500), ("rv_mix", 0, 1),
        ])
        // Size 2 with MOD 1: the largest tank read (the upper clamp,
        // capacity - 1, is unreachable).
        var big = R.defaults(type: 5)
        big["rv_size"] = 2
        big["rv_mod"] = 1
        cases.append(("size 2, mod 1", big))
        return cases
    }()

    @Test("Plate: defaults and extremes", arguments: 0..<25)
    func plateDefaultsAndExtremes(index: Int) {
        Self.runExtremeCase(type: 5, Self.plateCases[index])
    }

    @Test("Plate: the case list covers every case")
    func plateCaseCount() { #expect(Self.plateCases.count == 25) }

    @Test("Plate: modulation of every target, then back to 0")
    func plateModulation() {
        var p = R.defaults(type: 5)
        p["rv_mod"] = 0.8
        // SIZE glides with MOD > 0, so the integer sin offsets land on gliding reads.
        let blocks = Self.modulatedBlocks(p, targets: Self.plateTargets)
        let (c, _) = Self.expectUnit(type: 5, blocks, "Plate modulation")
        #expect(c.slewCurrents.indices.contains { c.slewCurrents[$0] != c.slewTargets[$0] }, "glided")
        #expect(c.slewCurrents.last == c.slewTargets.last, "settled after the offsets end")
        #expect(c.ramped.contains(true) && c.ramped.contains(false), "the feedback ramp ran and settled")
        for t in Self.plateTargets {
            let b = Self.modulatedBlocks(p, targets: [t], n: 12, rest: 6)
            Self.expectUnit(type: 5, b, "Plate \(t) alone")
        }
        // A large SIZE offset at MOD 1 (the glided tank read clamps).
        p["rv_mod"] = 1
        p["rv_size"] = 1.8
        let g = Self.modulatedBlocks(p, targets: [.rvSize, .rvMod], n: 8, rest: 12, amp: 1)
        Self.expectUnit(type: 5, g, "Plate size glide at MOD 1")
    }

    @Test("Plate: an unmodulated size change glides, also one after a size offset")
    func plateKnobTurnGlides() {
        let d = R.defaults(type: 5)
        var big = d
        big["rv_size"] = 1.8
        var small = d
        small["rv_size"] = 0.4
        var blocks = [Block(frames: 512, params: .some(d))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, params: .some(big)))  // glide
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks += (0..<2).map { _ in Block(frames: 512, mod: [.rvSize: -0.6]) }
        blocks.append(Block(frames: 512, params: .some(small)))  // glide
        blocks += (0..<8).map { _ in Block(frames: 512) }
        // A turn one block before the reset, still gliding when the reset
        // lands with a new value: the reset snaps over a running glide.
        var turn = small
        turn["rv_size"] = 1.2
        blocks.append(Block(frames: 512, params: .some(turn)))
        let resetBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(small), reset: true))  // a reset snaps
        blocks += (0..<10).map { _ in Block(frames: 512) }
        // A new snap epoch with a changed length snaps (Play, a load).
        var fresh = small
        fresh["rv_size"] = 1.6
        let epochBlock = blocks.count
        blocks.append(Block(frames: 512, params: .some(fresh), snapEpoch: 1))
        blocks += (0..<5).map { _ in Block(frames: 512) }
        let (c, _) = Self.expectUnit(type: 5, blocks, "Plate knob turn glide")
        #expect(c.slewCurrents[epochBlock] == c.slewTargets[epochBlock]
                && c.slewTargets[epochBlock] != c.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        #expect(c.slewCurrents[10] != c.slewTargets[10], "the knob turn glides")
        #expect(c.slewCurrents[22] != c.slewTargets[22], "glide after an offset")
        #expect(c.slewCurrents[resetBlock - 1] != c.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(c.slewCurrents[resetBlock] == c.slewTargets[resetBlock]
                && c.slewTargets[resetBlock] != c.slewTargets[resetBlock - 1], "a reset snaps")
        #expect(c.slewCurrents.last == c.slewTargets.last, "settled")
    }

    @Test("Plate: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func plateBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 5), size: size, total: total, targets: Self.plateTargets)
        Self.expectUnit(type: 5, blocks, "Plate blocks of \(size)")
    }

    @Test("Plate: reset mid tail and a long tail")
    func plateResetAndLongTail() {
        var reset = R.longTail(type: 5, params: R.defaults(type: 5), seconds: 2)
        reset[29].mod = [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvSize: 0.3, .rvDecay: 0.2]
        reset[50].reset = true
        let (rc, input) = Self.expectUnit(type: 5, reset, "Plate reset")
        // From the reset on, the unit equals a fresh unit fed the same input
        // (the mod phase restarts at 0, the tank is clear, the ramps unprimed).
        var fresh = Array(reset[30...])
        fresh[0].reset = false
        fresh[0].params = .some(R.defaults(type: 5))
        let from = R.frameOffset(reset, block: 30)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let freshBlocks = Array(fresh.prefix(20))
        let fc = R.renderCpp(type: 5, freshBlocks, input: tail)
        let n = R.frameOffset(freshBlocks, block: freshBlocks.count)
        let cAfter = TrackFXRender.Render(l: Array(rc.render.l[from..<(from + n)]),
                                            r: Array(rc.render.r[from..<(from + n)]), probes: [])
        #expect(TrackFXRender.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")

        var p = R.defaults(type: 5)
        p["rv_decay"] = 10
        p["rv_mix"] = 1
        let long = R.longTail(type: 5, params: p, seconds: 10)
        let (c, _) = Self.expectUnit(type: 5, long, "Plate decay 10")
        let inputEnd = R.frameOffset(long, block: long.firstIndex { $0.silence } ?? 0)
        let tailFrom = c.render.l.count - 44100 * 5
        #expect(tailFrom > inputEnd)
        #expect(R.peakDB(c.render, from: tailFrom) > -80, "C++ tail audible")
    }

    @Test("Plate: a NaN in the input is flushed")
    func plateNaNFlush() {
        // The guard checks prevTankL at a block start. The NaN (last frame of
        // block 10) passes the input allpasses at once and enters the tank;
        // it comes back out of tank L (4000 samples) in block 18, poisoning
        // prevTankL; block 19's guard flushes.
        Self.expectNaNFlush(type: 5, R.defaults(type: 5), finiteFrom: 19, "Plate NaN")
    }

    @Test("Plate: at 96 kHz")
    func plateAt96k() {
        var p = R.defaults(type: 5)
        p["rv_mod"] = 0.7
        let blocks = Self.modulatedBlocks(p, targets: Self.plateTargets, n: 30, rest: 20)
        Self.expectUnit(type: 5, sampleRate: 96_000, blocks, "Plate 96k")
    }

    @Test("hostile params: Plate", arguments: ["rv_size", "rv_decay", "rv_damping", "rv_diffusion", "rv_mod",
                                               "rv_low_cut", "rv_mix"])
    func hostileParamsPlate(key: String) {
        Self.runHostile(type: 5, key: key, mod: [.rvSize: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvMod: 0.3])
    }

    @Test("a Plate unit does not allocate")
    func plateUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 5, mod: [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvMod: 0.4,
                                               .rvDamping: 0.2, .rvLowCut: 0.1, .rvDiffusion: 0.2])
    }
}

// MARK: Modal (type 6)

extension ReverbFixtureTests {
    static let modalTargets: [ModTarget] = [.rvMix, .rvDecay, .rvDamping, .rvTone, .rvInharm, .rvDrive]
    static let modalBankTargets: [ModTarget] = [.rvTone, .rvInharm, .rvDecay, .rvDamping]
    static let modalCases = extremeCases(type: 6, ends: [
        ("rv_decay", 0.3, 10), ("rv_damping", 0, 1), ("rv_tone", 20, 4000), ("rv_modes", 0, 4),
        ("rv_inharm", 0, 1), ("rv_drive", 0.5, 3), ("rv_mix", 0, 1),
    ])

    static func modal(_ edit: (inout [String: Double]) -> Void = { _ in }) -> [String: Double] {
        var p = R.defaults(type: 6)
        edit(&p)
        return p
    }

    /// The mode ratios of each preset, as the C++ bank holds them.
    static var modeSets: [[Float]] {
        (0..<5).map { preset in
            var out = [Float](repeating: -1, count: 12)
            let n = gdsp_reverb_modal_ratios(Int32(preset), &out)
            return Array(out.prefix(Int(n)))
        }
    }

    @Test("Modal: the mode ratios match their table fixture")
    func modalRatiosPinned() {
        let sets = Self.modeSets
        #expect(sets.allSatisfy { !$0.isEmpty }, "five presets")
        R.expectTable("modalRatiosPinned/table", cpp: sets.flatMap { $0 }, description: "the five mode sets", type: 6)
        var out = [Float](repeating: 0, count: 12)
        #expect(gdsp_reverb_modal_ratios(5, &out) == 0)
        #expect(gdsp_reverb_modal_ratios(-1, &out) == 0)
    }

    /// Since post-migration clean-up B the bandpass takes the portable sin
    /// and cos; `PortableBiquad.bandpass` (test support) is the same formula
    /// in Swift. The count that differs from the source `BiquadFilter`
    /// (Darwin's fused sin / cos) is printed, not asserted.
    @Test("Modal: the bandpass coefficients match the BiquadFilter.bandpass formula bit for bit", arguments: [44100, 96000])
    func modalBandpassPinned(sampleRate: Int) {
        // Every integer tone 20...4000 times every preset's ratios and
        // stretch at INHARM 0 and 1, with the q and bandwidth rebuildBank
        // computes (DECAY 0.3, 2 and 10).
        let sr = Float(sampleRate)
        var mismatches = 0
        var checked = 0
        var darwinDiffers = 0
        var out = [Float](repeating: 0, count: 5)
        for ratios in Self.modeSets {
            for inharm: Float in [0, 1] {
                for decayS: Double in [0.3, 2, 10] {
                    for tone in 20...4000 {
                        for (idx, ratio) in ratios.enumerated() {
                            let stretch = 1.0 + inharm * 0.02 * Float(idx * idx)
                            let freq = min(Float(tone) * ratio * stretch, sr * 0.45)
                            let idxF = Float(idx + 1)
                            let decayPerMode = Float(decayS) / idxF
                            let q = max(Float.pi * freq * decayPerMode / 6.908, 0.5)
                            let bw = freq / q
                            let s = PortableBiquad.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                                .coefficientsForTesting
                            let d = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                                .coefficientsForTesting
                            if d.b0.bitPattern != s.b0.bitPattern || d.a1.bitPattern != s.a1.bitPattern
                                || d.a2.bitPattern != s.a2.bitPattern { darwinDiffers += 1 }
                            gdsp_reverb_modal_bandpass(freq, bw, sr, &out)
                            checked += 1
                            if out[0].bitPattern != s.b0.bitPattern || out[1].bitPattern != s.b1.bitPattern
                                || out[2].bitPattern != s.b2.bitPattern || out[3].bitPattern != s.a1.bitPattern
                                || out[4].bitPattern != s.a2.bitPattern {
                                mismatches += 1
                                if mismatches < 5 { Issue.record("freq \(freq) bw \(bw): \(out) vs \(s)") }
                            }
                        }
                    }
                }
            }
        }
        #expect(checked == 3981 * 36 * 6)
        print("PORTABLEMATH modal bandpass at \(sampleRate): \(darwinDiffers) of \(checked) differ from the Darwin BiquadFilter")
        // Out-of-range arguments pin the clamps: max(bandwidth, 0.1),
        // max(q, 0.1) and min(center, 0.49 x sr).
        let edges: [(Float, Float)] = [(1000, 0.01), (500, 0.05), (0.05, 1), (0.01, 0.2), (0.02, 0.01),
                                       (sr * 0.495, 50), (sr * 0.6, 200), (sr * 0.49, 0.01), (100, 5000)]
        for (center, bw) in edges {
            let s = PortableBiquad.bandpass(center: center, bandwidth: bw, sampleRate: sr).coefficientsForTesting
            gdsp_reverb_modal_bandpass(center, bw, sr, &out)
            if out[0].bitPattern != s.b0.bitPattern || out[1].bitPattern != s.b1.bitPattern
                || out[2].bitPattern != s.b2.bitPattern || out[3].bitPattern != s.a1.bitPattern
                || out[4].bitPattern != s.a2.bitPattern {
                mismatches += 1
                Issue.record("edge center \(center) bw \(bw): \(out) vs \(s)")
            }
        }
        #expect(mismatches == 0)
    }

    @Test("Modal: the mode gains match their table fixture", arguments: [44100, 96000])
    func modalModeGainsPinned(sampleRate: Int) {
        // The bank's second sin(w0) (the impulse makeup), the portable sin
        // since post-migration clean-up B (before: a lone sinf beside the
        // bandpass's fused sin / cos). Every integer
        // tone 20...4000 on every preset at INHARM 0 and 1 and DECAY 0.3, 2
        // and 10, the unit rebuilt in place by a 1-frame process, the gains
        // pinned by the table fixture. Today alpha stays below
        // 1/80 over the whole range (DECAY >= 0.3 s), so the makeup is the
        // 80 cap and a one-ulp sin cannot reach the gain; maxAlpha pins
        // that, so a wider range that exposes the sin fails here first.
        let sr = Float(sampleRate)
        var checked = 0, fusedDiffers = 0
        var maxAlpha: Float = 0
        var out = [Float](repeating: 0, count: 12)
        var l: [Float] = [0], r: [Float] = [0]
        // Ruling 39: a table this long is captured as .standard; the exact
        // hash pins every gain on the recording platform.
        var gainsC: [Float] = []
        defer {
            R.expectTable("modalModeGainsPinned/\(sampleRate)", cpp: gainsC,
                          description: "mode gains, presets x INHARM 0 1 x DECAY 0.3 2 10 x tone 20...4000 at \(sampleRate)",
                          type: 6, capture: .standard)
        }
        for (preset, ratios) in Self.modeSets.enumerated() {
            guard let cu = gdsp_reverb_create(6, Int32(sampleRate)) else {
                Issue.record("no C++ Modal unit")
                return
            }
            defer { gdsp_reverb_destroy(cu) }
            for inharm: Double in [0, 1] {
                for decayS: Double in [0.3, 2, 10] {
                    for tone in 20...4000 {
                        let p = Self.modal {
                            $0["rv_modes"] = Double(preset); $0["rv_tone"] = Double(tone)
                            $0["rv_inharm"] = inharm; $0["rv_decay"] = decayS
                        }
                        var cp = GDSPReverbParams(type: 6, params: p)
                        gdsp_reverb_update(cu, &cp)
                        l[0] = 0; r[0] = 0
                        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in
                            gdsp_reverb_process(cu, a.baseAddress, b.baseAddress, 1) } }
                        let n = Int(gdsp_reverb_modal_mode_gains(cu, &out))
                        gainsC += out.prefix(n)
                        checked += 1
                        // The w0 the makeup takes (as rebuildBank computes it):
                        // count the arguments where the fused sin differs.
                        for (idx, ratio) in ratios.enumerated() {
                            let stretch = 1.0 + Float(inharm) * 0.02 * Float(idx * idx)
                            let freq = min(Float(tone) * ratio * stretch, sr * 0.45)
                            let w0 = 2 * Float.pi * min(freq, sr * 0.45) / sr
                            let q = max(Float.pi * freq * (Float(decayS) / Float(idx + 1)) / 6.908, 0.5)
                            maxAlpha = max(maxAlpha, sinf(w0) / (2 * q))
                            if __sincosf_stret(w0).__sinval.bitPattern != sinf(w0).bitPattern { fusedDiffers += 1 }
                        }
                    }
                }
            }
        }
        #expect(checked == 3981 * 6 * 5)
        // History: the sweep reaches arguments where Darwin's fused sin and
        // its sinf differ, which is why the site is portable now.
        #expect(fusedDiffers > 0, "the sweep reaches arguments where the fused sin differs")
        #expect(maxAlpha < 1.0 / 80, "alpha \(maxAlpha) passes the makeup cap: the sin now reaches the gain")
        print("Modal mode gains sr \(sampleRate): \(checked) rebuilds, \(fusedDiffers) fused-differing w0, "
              + "max alpha \(maxAlpha)")
    }

    @Test("Modal: every preset over tone, inharm, decay, damping and drive", arguments: 0...4)
    func modalEveryPreset(preset: Int) {
        for tone in [20.0, 200, 4000] {
            for inharm in [0.0, 1] {
                for decay in [0.3, 10] {
                    for damping in [0.0, 1] {
                        for drive in [0.5, 3] {
                            let p = Self.modal {
                                $0["rv_modes"] = Double(preset)
                                $0["rv_tone"] = tone
                                $0["rv_inharm"] = inharm
                                $0["rv_decay"] = decay
                                $0["rv_damping"] = damping
                                $0["rv_drive"] = drive
                            }
                            let blocks = [Block(frames: 512, params: .some(p))] + (1..<8).map { _ in Block(frames: 512) }
                            Self.expectUnit(type: 6, blocks,
                                                 "preset \(preset) tone \(tone) inharm \(inharm) decay \(decay) "
                                                 + "damp \(damping) drive \(drive)")
                        }
                    }
                }
            }
        }
    }

    @Test("Modal: defaults and extremes", arguments: 0..<24)
    func modalDefaultsAndExtremes(index: Int) {
        Self.runExtremeCase(type: 6, Self.modalCases[index])
    }

    @Test("Modal: the case list covers every case")
    func modalCaseCount() { #expect(Self.modalCases.count == 24) }

    @Test("Modal: modulation of every target, then back to 0")
    func modalModulation() {
        let p = Self.modal { $0["rv_modes"] = 3 }
        let blocks = Self.modulatedBlocks(p, targets: Self.modalTargets)
        Self.expectUnit(type: 6, blocks, "Modal modulation")
        for t in Self.modalTargets {
            let b = Self.modulatedBlocks(p, targets: [t], n: 12, rest: 6)
            Self.expectUnit(type: 6, b, "Modal \(t) alone")
        }
        let g = Self.modulatedBlocks(p, targets: Self.modalBankTargets, n: 8, rest: 12, amp: 1)
        Self.expectUnit(type: 6, g, "Modal large bank swings")
    }

    @Test("Modal: preset switches mid tail shrink and grow the bank")
    func modalPresetSwitch() {
        let presets = [3, 0, 3, 1]
        var blocks: [Block] = []
        for (k, preset) in presets.enumerated() {
            let p = Self.modal { $0["rv_modes"] = Double(preset); $0["rv_decay"] = 6 }
            blocks.append(Block(frames: 512, params: .some(p)))
            // Input for a few blocks, then the tail rings into the next switch.
            blocks += (1..<10).map { i in Block(frames: 512, silence: k > 0 && i > 3) }
        }
        let (c, _) = Self.expectUnit(type: 6, blocks, "Modal preset switches")
        let counts = c.probes.map { Int($0.modeCount) }
        let sets = Self.modeSets
        let want = presets.flatMap { [Int](repeating: sets[$0].count, count: 10) }
        #expect(counts == want, "modeCount per block")
    }

    /// Blocks of `size` for about `total` frames: preset 3 settled, then the
    /// bank targets modulated (a preset change to Bar on a modulated block
    /// in the middle), then the offsets back to 0.
    static func modalRampBlocks(size: Int, total: Int) -> [Block] {
        let n = max(12, (total + size - 1) / size)
        var blocks: [Block] = []
        for i in 0..<n {
            var mod: [ModTarget: Double] = [:]
            if i >= n / 4 && i < 3 * n / 4 {
                for (k, t) in Self.modalBankTargets.enumerated() {
                    mod[t] = wobble(i * size / 32, Double(k) * 1.1, amp: 0.5)
                }
            }
            blocks.append(Block(frames: size, params: i == 0 ? .some(modal { $0["rv_modes"] = 3 }) : .none,
                                mod: mod))
        }
        blocks[n / 2].params = .some(modal { $0["rv_modes"] = 1 })
        return blocks
    }

    @Test("Modal: the bank ramp on blocks that are not a multiple of 32",
          arguments: [1, 31, 32, 33, 100, 512, 1000])
    func modalBankRampOddBlocks(size: Int) {
        let blocks = Self.modalRampBlocks(size: size, total: size == 1 ? 3000 : 24_000)
        let (c, _) = Self.expectUnit(type: 6, blocks, "Modal bank ramp, blocks of \(size)")
        if c.probes.count == blocks.count {
            #expect(c.probes.first?.modeCount == 12 && c.probes.last?.modeCount == 6, "preset change landed")
        }
    }

    @Test("Modal: drive ramps per sample")
    func modalDriveRamp() {
        let blocks = Self.modulatedBlocks(Self.modal(), targets: [.rvDrive], amp: 0.8)
        let (c, _) = Self.expectUnit(type: 6, blocks, "Modal drive ramp")
        #expect(c.ramped.contains(true) && c.ramped.contains(false), "the drive ramp ran and settled")
    }

    @Test("Modal: an unmodulated knob turn rebuilds at once, one after an offset glides")
    func modalKnobTurnRebuildsAtOnce() {
        let d = Self.modal { $0["rv_modes"] = 3 }
        var blocks = [Block(frames: 512, params: .some(d))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        for (k, key, v) in [(0, "rv_tone", 900.0), (1, "rv_decay", 7), (2, "rv_damping", 0.9), (3, "rv_inharm", 1)] {
            var p = d
            p[key] = v
            // At once (no offset before), then back after a modulated block.
            blocks.append(Block(frames: 512, params: .some(p)))
            blocks += (0..<3).map { _ in Block(frames: 512) }
            blocks.append(Block(frames: 512, mod: [Self.modalBankTargets[k]: 0.3]))
            blocks.append(Block(frames: 512, params: .some(d)))
            blocks += (0..<3).map { _ in Block(frames: 512) }
        }
        Self.expectUnit(type: 6, blocks, "Modal knob turns")
    }

    @Test("Modal: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func modalBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(Self.modal { $0["rv_modes"] = 3 }, size: size, total: total,
                                      targets: Self.modalTargets)
        Self.expectUnit(type: 6, blocks, "Modal blocks of \(size)")
    }

    @Test("Modal: reset mid tail and a long tail")
    func modalResetAndLongTail() {
        var reset = R.longTail(type: 6, params: Self.modal { $0["rv_modes"] = 3 }, seconds: 2)
        reset[29].mod = [.rvTone: 0.3, .rvDrive: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvTone: 0.3, .rvDrive: 0.2]
        reset[50].reset = true
        let (rc, input) = Self.expectUnit(type: 6, reset, "Modal reset")
        // From the reset on, the unit equals a fresh unit fed the same input.
        var fresh = Array(reset[30..<50])
        fresh[0].reset = false
        fresh[0].params = .some(Self.modal { $0["rv_modes"] = 3 })
        let from = R.frameOffset(reset, block: 30)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let fc = R.renderCpp(type: 6, fresh, input: tail)
        let n = R.frameOffset(fresh, block: fresh.count)
        let cAfter = TrackFXRender.Render(l: Array(rc.render.l[from..<(from + n)]),
                                            r: Array(rc.render.r[from..<(from + n)]), probes: [])
        #expect(TrackFXRender.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")

        let p = Self.modal { $0["rv_modes"] = 3; $0["rv_decay"] = 10; $0["rv_mix"] = 1 }
        let long = R.longTail(type: 6, params: p, seconds: 10)
        let (c, _) = Self.expectUnit(type: 6, long, "Modal decay 10")
        let inputEnd = R.frameOffset(long, block: long.firstIndex { $0.silence } ?? 0)
        let tailFrom = c.render.l.count - 44100 * 5
        #expect(tailFrom > inputEnd)
        #expect(R.peakDB(c.render, from: tailFrom) > -80, "C++ tail audible")
    }

    @Test("Modal: a NaN in the input is flushed")
    func modalNaNFlush() {
        // nanProbe carries the last wet L sample, NaN at the end of the NaN
        // block itself (the NaN is its last frame): the next block flushes.
        Self.expectNaNFlush(type: 6, Self.modal { $0["rv_modes"] = 3 }, finiteFrom: 11, "Modal NaN")
    }

    @Test("Modal: at 96 kHz")
    func modalAt96k() {
        let blocks = Self.modulatedBlocks(Self.modal { $0["rv_modes"] = 3 }, targets: Self.modalTargets,
                                          n: 30, rest: 20)
        Self.expectUnit(type: 6, sampleRate: 96_000, blocks, "Modal 96k")
    }

    @Test("hostile params: Modal", arguments: ["rv_decay", "rv_damping", "rv_tone", "rv_inharm", "rv_drive", "rv_mix"])
    func hostileParamsModal(key: String) {
        Self.runHostile(type: 6, key: key, mod: [.rvTone: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvDrive: 0.3,
                                                 .rvInharm: 0.2])
    }

    /// `rv_modes` where an `Int(_:)` would trap (NaN, inf, 1e300): C++
    /// stays finite and equals the saturated preset (0 or 4); where it is
    /// defined (-5, 4.9, -0.5, 2.7) the render matches its fixture.
    @Test("hostile params: Modal rv_modes")
    func hostileParamsModalModes() {
        func blocks(_ modes: Double) -> [Block] {
            var p = Self.modal()
            p["rv_modes"] = modes
            return [Block(frames: 512, params: .some(p))]
                + (1..<16).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : [.rvTone: 0.2, .rvDecay: -0.3]) }
        }
        for (v, saturated) in [(Double.nan, 0.0), (.infinity, 4), (-.infinity, 0), (1e300, 4), (-1e300, 0)] {
            let input = R.input(for: blocks(v))
            let c = R.renderCpp(type: 6, blocks(v), input: input)
            let want = R.renderCpp(type: 6, blocks(saturated), input: input)
            #expect(c.probes.count == 16, "\(v): C++ unit exists")
            #expect(R.finite(c.render), "rv_modes \(v): C++ finite")
            #expect(TrackFXRender.compare(c.render, want.render).bitIdentical, "rv_modes \(v) = preset \(saturated)")
        }
        for v in [-5.0, 4.9, -0.5, 2.7] {
            Self.expectUnit(type: 6, blocks(v), "rv_modes \(v)")
        }
    }

    @Test("a Modal unit does not allocate")
    func modalUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 6, mod: [.rvTone: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvInharm: 0.4,
                                               .rvDamping: 0.2, .rvDrive: 0.3])
    }
}

// MARK: fixture proofs (rulings 17 and 24)

extension ReverbFixtureTests {
    static func diffusionResetBlocks() -> [Block] {
        var p = R.defaults(type: 3)
        p["rv_mod"] = 1
        var blocks = [Block(frames: 512, params: .some(p))]
        blocks += (1..<40).map { _ in Block(frames: 512) }
        blocks[23].reset = true
        return blocks
    }

    static func proofRender() -> (cpp: R.Render, made: FixtureMade) {
        let blocks = diffusionResetBlocks()
        let input = R.input(for: blocks)
        return (R.renderCpp(type: 3, blocks, input: input).render,
                TrackFXRender.made(unit: "reverb", type: 3, sampleRate: 44100, blocks: blocks, input: input))
    }

    @Test("reverb fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func reverbPerturbationProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofRender()
        FixtureProof.perturbation("reverb", "diffusionPhasesAfterReset/Diffusion reset at MOD 1", l: p.cpp.l,
                                  r: p.cpp.r, made: p.made)
    }

    @Test("reverb fixtures: one changed sample outside the capture fails here")
    func reverbSingleSampleProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofRender()
        FixtureProof.singleSample("reverb", "diffusionPhasesAfterReset/Diffusion reset at MOD 1", l: p.cpp.l,
                                  r: p.cpp.r, made: p.made)
    }
}

// MARK: review fixes (Diffusion and Granular test gaps)

extension ReverbFixtureTests {
    /// The render against its fixture, engaged; returns the grain states.
    @discardableResult
    static func expectGrainRun(_ blocks: [Block], _ label: String, function: String = #function,
                                     sourceLocation: SourceLocation = #_sourceLocation) -> [GrainState] {
        let input = R.input(for: blocks)
        let run = grainRun(blocks, input: input, fixture: label, function: function, sourceLocation: sourceLocation)
        #expect(run.cppStates.count == blocks.count, "\(label): grain state", sourceLocation: sourceLocation)
        #expect(R.engaged(run.cpp.render, input), "\(label): engaged", sourceLocation: sourceLocation)
        return run.cppStates
    }

    @Test("Granular: a fractional pitch sweep through process pins pow(2, x)")
    func granularFractionalPitchSweep() {
        let blocks = (0...2400).map { i -> Block in
            var p = R.defaults(type: 4)
            p["rv_pitch"] = -12 + Double(i) * 0.01
            p["rv_density"] = 1
            p["rv_grain"] = 40
            p["rv_size"] = 0.1
            return Block(frames: 256, params: .some(p))
        }
        Self.expectGrainRun(blocks, "pitch sweep")
    }

    @Test("hostile params: Granular at size 0.1",
          arguments: ["rv_density", "rv_grain", "rv_decay", "rv_pitch", "rv_spread", "rv_mix"])
    func hostileParamsGranularSmallSize(key: String) {
        for v in Self.hostileValues {
            var p = R.defaults(type: 4)
            p["rv_size"] = 0.1
            p[key] = v
            var blocks = [Block(frames: 512, params: .some(p))]
            let mod: [ModTarget: Double] = [.rvDecay: -0.3, .rvMix: 0.1, .rvPitch: 0.3, .rvDensity: 0.2]
            blocks += (1..<16).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
            let input = R.input(for: blocks)
            let run = Self.grainRun(blocks, input: input, fixture: "\(key) = \(v)", capture: .small)
            #expect(run.cppStates.count == blocks.count, "\(key) = \(v): grain state")
        }
    }

    @Test("Granular: every slot busy steals a slot")
    func granularStealPath() {
        var p = R.defaults(type: 4)
        p["rv_density"] = 1
        p["rv_pitch"] = 0
        p["rv_size"] = 0.3
        var blocks: [Block] = []
        for (grain, count) in [(500.0, 60), (100.0, 9), (20.0, 20)] {
            var q = p
            q["rv_grain"] = grain
            blocks.append(Block(frames: 512, params: .some(q)))
            blocks += (1..<count).map { _ in Block(frames: 512) }
        }
        let states = Self.expectGrainRun(blocks, "steal")
        let maxActive = states.map { $0[2..<18].reduce(0, +) }.max() ?? 0
        #expect(maxActive >= 15, "slots fill up: \(maxActive)")
    }

    @Test("Granular: a grain ends at phase exactly 1")
    func granularGrainEndsAtPhaseOne() {
        var p = R.defaults(type: 4)
        p["rv_grain"] = 46.45   // 2048 samples: 1 / 2048 sums to exactly 1
        p["rv_size"] = 0.1
        var blocks = [Block(frames: 512, params: .some(p))]
        blocks += (1..<40).map { _ in Block(frames: 512) }
        Self.expectGrainRun(blocks, "phase 1")
    }

    @Test("Diffusion: a NaN flush at size 1.25")
    func diffusionNaNFlushSize125() {
        var p = R.defaults(type: 3)
        p["rv_size"] = 1.25
        Self.expectNaNFlush(type: 3, p, finiteFrom: 16, "Diffusion NaN size 1.25")
    }

    @Test("Diffusion: a fresh start under decay and size modulation, and after a reset")
    func diffusionFreshStartRamp() {
        var p = R.defaults(type: 3)
        p["rv_size"] = 0.2
        p["rv_mix"] = 1
        let blocks = Self.modulatedBlocks(p, targets: [.rvDecay, .rvSize], n: 10, rest: 6, frames: 4096)
        Self.expectUnit(type: 3, blocks, "Diffusion fresh ramp")
        var reset = blocks
        reset[5].reset = true
        Self.expectUnit(type: 3, reset, "Diffusion ramp after reset")
    }

    @Test("Diffusion: a low / high cut sweep at MIX 1")
    func diffusionCutSweep() {
        let blocks = (0...4000).map { i -> Block in
            var p = R.defaults(type: 3)
            p["rv_mix"] = 1
            p["rv_low_cut"] = 20 + Double(i) * 0.12
            p["rv_high_cut"] = 1000 + Double(i) * 4.75
            return Block(frames: 16, params: .some(p))
        }
        Self.expectUnit(type: 3, blocks, "Diffusion cut sweep")
    }

    @Test("Diffusion: the MOD sine matches its table fixture")
    func diffusionModSinPinned() {
        var cs: [Float] = []
        defer {
            // Ruling 39: captured as .standard; the exact hash pins it here.
            R.expectTable("diffusionModSinPinned/table", cpp: cs,
                          description: "phase 0...1 by 1/200000, then 200000 stepped phases at 0.3 / 44100",
                          type: 3, capture: .standard)
        }
        for i in 0...200_000 {
            let phase = Float(i) / 200_000
            cs.append(gdsp_reverb_diffusion_mod_sin(phase))
        }
        // Phases as process steps them: += 0.3 / 44100 from 0, wrapped.
        var phase: Float = 0
        for _ in 0..<200_000 {
            phase += Float(0.3) / Float(44100)
            if phase >= 1 { phase -= 1 }
            cs.append(gdsp_reverb_diffusion_mod_sin(phase))
        }
    }
}

// The FDN pre-delay pin: `gdsp_reverb_predelay_samples` over 0...100 ms and
// three hostile values, pinned to what the Swift reference gave (C++ equalled
// Swift bit for bit until the reference was dropped; ruling 48).
extension ReverbFixtureTests {
    @Test("FDN: pre-delay samples pinned")
    func fdnPredelaySamples() {
        var values = stride(from: 0.0, through: 100.0, by: 100.0 / 17).map { $0 }
        values += [.nan, .infinity, -3]
        #expect(values.count == 21)
        let u = gdsp_reverb_create(1, 44100)
        #expect(u != nil)
        guard let u else { return }
        defer { gdsp_reverb_destroy(u) }
        var got: [Int] = []
        for v in values {
            var d = R.defaults(type: 1)
            d["rv_predelay"] = v
            var p = GDSPReverbParams(type: 1, params: d)
            gdsp_reverb_update(u, &p)
            got.append(Int(gdsp_reverb_predelay_samples(u, 44100)))
        }
        #expect(got == Self.fdnPredelayPin)
    }

    static let fdnPredelayPin: [Int] = [
        0, 259, 518, 778, 1037, 1297, 1556, 1815, 2075, 2334, 2594,
        2853, 3112, 3372, 3631, 3891, 4150, 4410, 4410, 4410, 0,
    ]
}
