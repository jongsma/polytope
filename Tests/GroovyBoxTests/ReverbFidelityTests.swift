import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 3: each C++ reverb unit (`gdsp_reverb_*`) against its
/// Swift `ReverbEffect`, driven as `ReverbProcessor` drives it. The reverbs
/// are plain float maths plus the same libm, so the bar is bit identity
/// (plan Global Constraints).
@Suite("Reverb fidelity")
struct ReverbFidelityTests {
    typealias R = ReverbFidelity
    typealias Block = ReverbFidelity.Block

    static let reverbTargets = ModTarget.allCases.filter { $0.group == .reverb }

    /// The params-struct field of each reverb key.
    nonisolated(unsafe) static let fields: [(String, KeyPath<GDSPReverbParams, Double>)] = [
        ("rv_mix", \.mix), ("rv_decay", \.decay), ("rv_size", \.size), ("rv_predelay", \.predelay),
        ("rv_damping", \.damping), ("rv_diffusion", \.diffusion), ("rv_low_cut", \.lowCut),
        ("rv_high_cut", \.highCut), ("rv_mod", \.mod), ("rv_density", \.density), ("rv_grain", \.grain),
        ("rv_pitch", \.pitch), ("rv_spread", \.spread), ("rv_drive", \.drive), ("rv_inharm", \.inharm),
        ("rv_tone", \.tone), ("rv_tension", \.tension), ("rv_bounce", \.bounce), ("rv_modes", \.modes),
    ]

    /// Each type's `?? default` per key, copied from its `updateParams`
    /// (FDNReverb, SpringReverb, DiffusionReverb, GranularReverb,
    /// PlateReverb, ModalReverb). A hand copy: `paramsRoundTrip` only
    /// checks the struct builder against it. The real pin is each type's
    /// `*DefaultsAndExtremes` cases (empty dict, nil params, each key
    /// missing alone) rendered against the Swift `updateParams`.
    static let swiftDefaults: [Int: [String: Double]] = [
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
            if t > 0 {
                let name = ModTarget.reverbTypeNames[t]
                let effect = ReverbProcessor.makeEffect(type: t, sampleRate: 44100)
                #expect(effect != nil, "\(name): Swift type \(t) exists")
            }
        }
        #expect(ReverbProcessor.makeEffect(type: 7, sampleRate: 44100) == nil)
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

    @Test("typed modulated matches ModTarget.modulated(reverbType:) bit for bit")
    func typedModulatedMatchesSwiftReverb() {
        var offsets = stride(from: -150, through: 150, by: 1).map { Double($0) / 100 }
        offsets += [0, 1e-9, -1e-9]
        var mismatches = 0
        var checked = 0
        for target in Self.reverbTargets {
            for rt in 1...6 {
                guard let k = target.knob(reverbType: rt) else { continue }
                let lo = k.range.lowerBound, hi = k.range.upperBound
                let bases = [lo, hi, (lo + hi) / 2, lo - 1, hi + 1, .nan, .infinity]
                for base in bases {
                    for off in offsets {
                        let c = gdsp_fx_modulated_typed(Int32(target.index), 0, Int32(rt), base, off)
                        let s = target.modulated(base, by: off, reverbType: rt)
                        checked += 1
                        if c.bitPattern != s.bitPattern && !(c.isNaN && s.isNaN) {
                            mismatches += 1
                            if mismatches < 5 { Issue.record("\(target) type \(rt) base \(base) off \(off): \(c) vs \(s)") }
                        }
                    }
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(checked)")
        #expect(checked > 40 * 7 * 304)
    }

    /// Checks the struct builder against the hand copy `swiftDefaults`; the
    /// real pin of the defaults is each type's `*DefaultsAndExtremes`
    /// cases against the Swift `updateParams`.
    @Test("GDSPReverbParams holds the dict, else each type's Swift defaults")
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
            let defaults = Self.swiftDefaults[type] ?? [:]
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
                let input = TrackFXFidelity.input(frames: 1024, seed: 0xC5)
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
        Self.expectIdentical(type: type, blocks, "type \(type) nil params mid-render")
    }

    /// The reverb types with a C++ unit so far.
    static let portedTypes = 6
}

// MARK: shared helpers for the per-type tests

extension ReverbFidelityTests {
    /// Renders `blocks` on both sides and expects bit identity of the audio
    /// and, where the Swift type has the hooks, of the slews and the
    /// ramped-targets flag per block; from frame `engagedFrom` (nil: no
    /// check) the wet output differs from the dry input by more than -40 dB.
    @discardableResult
    static func expectIdentical(type: Int, sampleRate: Int = 44100, _ blocks: [Block], engagedFrom: Int? = 0,
                                _ label: String, sourceLocation: SourceLocation = #_sourceLocation)
        -> (swift: R.SwiftRender, cpp: R.CppRender, input: (l: [Float], r: [Float])) {
        let input = R.input(for: blocks)
        let s = R.renderSwift(type: type, sampleRate: sampleRate, blocks, input: input)
        let c = R.renderCpp(type: type, sampleRate: sampleRate, blocks, input: input)
        let cmp = TrackFXFidelity.compare(s.render, c.render)
        #expect(cmp.bitIdentical, "\(label): peak diff \(cmp.peakDiffDB) dB", sourceLocation: sourceLocation)
        #expect(c.probes.count == blocks.count, "\(label): C++ unit exists", sourceLocation: sourceLocation)
        if !s.slewCurrents.isEmpty, c.probes.count == blocks.count {
            var bad = 0
            for (i, p) in c.probes.enumerated() {
                let cs = R.slews(p)
                if cs.currents.map(\.bitPattern) != s.slewCurrents[i].map(\.bitPattern)
                    || cs.targets.map(\.bitPattern) != s.slewTargets[i].map(\.bitPattern) {
                    bad += 1
                    if bad < 3 { Issue.record("\(label): slews differ at block \(i)", sourceLocation: sourceLocation) }
                }
            }
            #expect(bad == 0, "\(label): \(bad) blocks with differing slews", sourceLocation: sourceLocation)
        }
        if !s.ramped.isEmpty, c.probes.count == blocks.count {
            let cr = c.probes.map { $0.rampedTargets != 0 }
            #expect(cr == s.ramped, "\(label): rampedTargets differ", sourceLocation: sourceLocation)
        }
        if let from = engagedFrom {
            #expect(R.engaged(s.render, input, from: from), "\(label): Swift wet not engaged",
                    sourceLocation: sourceLocation)
            #expect(R.engaged(c.render, input, from: from), "\(label): C++ wet not engaged",
                    sourceLocation: sourceLocation)
        }
        return (s, c, input)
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
        for key in (swiftDefaults[type] ?? [:]).keys.sorted() {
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
                               sourceLocation: SourceLocation = #_sourceLocation) {
        let (blocks, wetFrom) = settled(c.params)
        let from = c.params?["rv_mix"] == 0 ? wetFrom : 0
        expectIdentical(type: type, blocks, engagedFrom: from, c.label, sourceLocation: sourceLocation)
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
    /// 10), then 40 blocks: bit identical, NaN in the NaN block, and both
    /// sides finite exactly from block `finiteFrom` (not from the block
    /// before), engaged there.
    static func expectNaNFlush(type: Int, _ params: [String: Double], finiteFrom: Int, _ label: String,
                               sourceLocation: SourceLocation = #_sourceLocation) {
        var blocks = [Block(frames: 512, params: .some(params))]
        blocks += (0..<9).map { _ in Block(frames: 512) }
        blocks.append(Block(frames: 512, nan: true))
        blocks += (0..<40).map { _ in Block(frames: 512) }
        let (s, c, input) = expectIdentical(type: type, blocks, label, sourceLocation: sourceLocation)
        let nanStart = R.frameOffset(blocks, block: 10)
        #expect(!R.finite(s.render, from: nanStart), "\(label): the NaN block is NaN", sourceLocation: sourceLocation)
        let after = R.frameOffset(blocks, block: finiteFrom)
        let before = R.frameOffset(blocks, block: finiteFrom - 1)
        #expect(R.finite(s.render, from: after) && R.finite(c.render, from: after), "\(label): finite after",
                sourceLocation: sourceLocation)
        #expect(!R.finite(s.render, from: before) && !R.finite(c.render, from: before),
                "\(label): not finite from block \(finiteFrom - 1)", sourceLocation: sourceLocation)
        #expect(R.engaged(s.render, input, from: after) && R.engaged(c.render, input, from: after),
                "\(label): engaged after", sourceLocation: sourceLocation)
    }

    static let hostileValues: [Double] = [.nan, .infinity, -.infinity, 0, -5, 1e300]

    /// Every hostile value of `key` on `type`: C++ finite wherever Swift is,
    /// and bit identical (NaN included).
    static func runHostile(type: Int, key: String, mod: [ModTarget: Double],
                           sourceLocation: SourceLocation = #_sourceLocation) {
        for v in hostileValues {
            var p = R.defaults(type: type)
            p[key] = v
            var blocks = [Block(frames: 512, params: .some(p))]
            blocks += (1..<16).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
            let input = R.input(for: blocks)
            let s = R.renderSwift(type: type, blocks, input: input)
            let c = R.renderCpp(type: type, blocks, input: input)
            if R.finite(s.render) {
                #expect(R.finite(c.render), "\(key) = \(v): C++ not finite", sourceLocation: sourceLocation)
            }
            let cmp = TrackFXFidelity.compare(s.render, c.render)
            #expect(cmp.bitIdentical, "\(key) = \(v): \(cmp.peakDiffDB) dB", sourceLocation: sourceLocation)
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
        let (srcL, srcR) = DelayFidelityTests.allocSource(frames: n, seed: 3)
        defer { srcL.deallocate(); srcR.deallocate() }
        let p = UnsafeMutablePointer<GDSPReverbParams>.allocate(capacity: 1)
        defer { p.deallocate() }
        p.initialize(to: GDSPReverbParams(type: type, params: R.defaults(type: type)))
        let table = TrackFXFidelity.table(mod)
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

extension ReverbFidelityTests {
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
        Self.expectIdentical(type: 1, blocks, "FDN modulation")
        // Each target alone.
        for t in Self.fdnTargets {
            let b = Self.modulatedBlocks(R.defaults(type: 1), targets: [t], n: 12, rest: 6)
            Self.expectIdentical(type: 1, b, "FDN \(t) alone")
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
        let (s, _, _) = Self.expectIdentical(type: 1, blocks, "FDN knob turn glide")
        #expect(s.slewCurrents[epochBlock] == s.slewTargets[epochBlock]
                && s.slewTargets[epochBlock] != s.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        // Non-vacuity: each knob turn is still gliding at the end of its
        // block (every step moves the longest line by more than 256
        // samples); the reset block's slews sit on their targets.
        #expect(s.slewCurrents[10] != s.slewTargets[10], "the knob turn glides")
        #expect(s.slewCurrents[27] != s.slewTargets[27], "glide after an offset")
        #expect(s.slewCurrents[resetBlock - 1] != s.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(s.slewCurrents[resetBlock] == s.slewTargets[resetBlock]
                && s.slewTargets[resetBlock] != s.slewTargets[resetBlock - 1], "a reset snaps")
        // PREDELAY: its slot (the last slew) glides into the reset, which
        // snaps it (`preTarget = 0`, the only PREDELAY snap path).
        #expect(s.slewCurrents[resetBlock - 1].last != s.slewTargets[resetBlock - 1].last, "PREDELAY gliding")
        #expect(s.slewCurrents[resetBlock].last == s.slewTargets[resetBlock].last
                && s.slewTargets[resetBlock].last != s.slewTargets[resetBlock - 1].last, "PREDELAY snaps on reset")
        // The pre-delay slot is the last slew: only it moves at `preBlock`.
        #expect(s.slewCurrents[preBlock].last != s.slewTargets[preBlock].last, "the PREDELAY turn glides")
        #expect(s.slewCurrents[preBlock].dropLast() == s.slewTargets[preBlock].dropLast())
        #expect(s.slewCurrents.last == s.slewTargets.last, "settled")
    }

    @Test("FDN: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func fdnBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 1), size: size, total: total, targets: Self.fdnTargets)
        Self.expectIdentical(type: 1, blocks, "FDN blocks of \(size)")
    }

    @Test("FDN: reset mid tail and a long tail")
    func fdnResetAndLongTail() {
        var reset = R.longTail(type: 1, params: R.defaults(type: 1), seconds: 2)
        reset[29].mod = [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.2, .rvPredelay: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[50].reset = true
        Self.expectIdentical(type: 1, reset, "FDN reset")
        var p = R.defaults(type: 1)
        p["rv_decay"] = 20
        p["rv_mix"] = 1
        let tail = R.longTail(type: 1, params: p, seconds: 10)
        let (s, c, _) = Self.expectIdentical(type: 1, tail, "FDN decay 20")
        let inputEnd = R.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        let tailFrom = s.render.l.count - 44100
        #expect(R.peakDB(s.render, from: tailFrom) > -80, "Swift tail audible")
        #expect(R.peakDB(c.render, from: tailFrom) > -80, "C++ tail audible")
        #expect(tailFrom > inputEnd)
    }

    @Test("FDN: a NaN in the input is flushed")
    func fdnNaNFlush() {
        // Swift's guard checks only lossStates[0] at a block start: the NaN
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
        Self.expectIdentical(type: 1, sampleRate: 96_000, blocks, "FDN 96k")
    }

    @Test("FDN: pre-delay samples match FDNReverb.predelaySamples")
    func fdnPredelaySamples() {
        var values = stride(from: 0.0, through: 100.0, by: 100.0 / 17).map { $0 }
        values += [.nan, .infinity, -3]
        #expect(values.count == 21)
        let u = gdsp_reverb_create(1, 44100)
        #expect(u != nil)
        guard let u else { return }
        defer { gdsp_reverb_destroy(u) }
        for v in values {
            var d = R.defaults(type: 1)
            d["rv_predelay"] = v
            let fdn = FDNReverb(sampleRate: 44100)
            fdn.updateParams(d)
            var p = GDSPReverbParams(type: 1, params: d)
            gdsp_reverb_update(u, &p)
            #expect(Int(gdsp_reverb_predelay_samples(u, 44100)) == fdn.predelaySamples, "predelay \(v)")
        }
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

extension ReverbFidelityTests {
    static let springTargets: [ModTarget] = [.rvTension, .rvDecay, .rvTone, .rvDrive, .rvBounce, .rvDamping, .rvMix]
    static let springCases = extremeCases(type: 2, ends: [
        ("rv_tension", 0, 1), ("rv_decay", 0.5, 8), ("rv_bounce", 0, 1), ("rv_tone", 0, 1),
        ("rv_damping", 0, 1), ("rv_drive", 0.5, 3), ("rv_mix", 0, 1),
    ])

    @Test("Spring: drive makeup matches SpringReverb.driveMakeup bit for bit")
    func springDriveMakeupPinned() {
        var drives = stride(from: 50, through: 300, by: 1).map { Float($0) / 100 }
        drives.append(.nan)
        for d in drives {
            let c = gdsp_reverb_spring_drive_makeup(d)
            let s = SpringReverb.driveMakeup(d)
            #expect(c.bitPattern == s.bitPattern || (c.isNaN && s.isNaN), "drive \(d): \(c) vs \(s)")
        }
        #expect(gdsp_reverb_spring_drive_makeup(1.2) == 1)
    }

    @Test("Spring: rotation coefficients match the Swift fused sin / cos bit for bit")
    func springRotationPinned() {
        var mismatches = 0
        for i in 0...1000 {
            let bounce = Float(i) / 1000
            var out: [Float] = [0, 0, 0]
            gdsp_reverb_spring_rotation(bounce, &out)
            let s = SpringReverb.rotationForTesting(bounce: bounce)
            if out[0].bitPattern != s.diag.bitPattern || out[1].bitPattern != s.fwd.bitPattern
                || out[2].bitPattern != s.bwd.bitPattern {
                mismatches += 1
                if mismatches < 5 { Issue.record("bounce \(bounce): \(out) vs \(s)") }
            }
        }
        #expect(mismatches == 0)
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
        let (s, _, _) = Self.expectIdentical(type: 2, blocks, "Spring modulation")
        #expect(s.ramped.contains(true) && s.ramped.contains(false), "ramps ran and settled")
        for t in Self.springTargets {
            let b = Self.modulatedBlocks(R.defaults(type: 2), targets: [t], n: 12, rest: 6)
            Self.expectIdentical(type: 2, b, "Spring \(t) alone")
        }
        // A tension glide with the stage step limit (a large offset).
        let g = Self.modulatedBlocks(R.defaults(type: 2), targets: [.rvTension], n: 8, rest: 12, amp: 1)
        let (gs, _, _) = Self.expectIdentical(type: 2, g, "Spring tension glide")
        #expect(gs.slewCurrents.indices.contains { gs.slewCurrents[$0] != gs.slewTargets[$0] }, "glided")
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
        Self.expectIdentical(type: 2, blocks, "Spring bounce sweep")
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
        let (s, _, _) = Self.expectIdentical(type: 2, blocks, "Spring knob turn glide")
        #expect(s.slewCurrents[epochBlock] == s.slewTargets[epochBlock]
                && s.slewTargets[epochBlock] != s.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        #expect(s.slewCurrents[10] != s.slewTargets[10], "the knob turn glides")
        #expect(s.slewCurrents[22] != s.slewTargets[22], "glide after an offset")
        #expect(s.slewCurrents[resetBlock - 1] != s.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(s.slewCurrents[resetBlock] == s.slewTargets[resetBlock]
                && s.slewTargets[resetBlock] != s.slewTargets[resetBlock - 1], "a reset snaps")
        #expect(s.slewCurrents.last == s.slewTargets.last, "settled")
    }

    @Test("Spring: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func springBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 2), size: size, total: total, targets: Self.springTargets)
        Self.expectIdentical(type: 2, blocks, "Spring blocks of \(size)")
    }

    @Test("Spring: reset mid tail and a long tail")
    func springResetAndLongTail() {
        var reset = R.longTail(type: 2, params: R.defaults(type: 2), seconds: 2)
        reset[29].mod = [.rvTension: 0.3, .rvDrive: 0.2, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvDrive: 0.3, .rvTension: 0.2]
        reset[50].reset = true
        Self.expectIdentical(type: 2, reset, "Spring reset")
        var p = R.defaults(type: 2)
        p["rv_decay"] = 8
        p["rv_mix"] = 1
        let tail = R.longTail(type: 2, params: p, seconds: 10)
        let (s, c, _) = Self.expectIdentical(type: 2, tail, "Spring decay 8")
        let tailFrom = s.render.l.count - 44100 * 5
        #expect(R.peakDB(s.render, from: tailFrom) > -80, "Swift tail audible")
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
        Self.expectIdentical(type: 2, sampleRate: 96_000, blocks, "Spring 96k")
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

extension ReverbFidelityTests {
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
        let (s, _, _) = Self.expectIdentical(type: 3, blocks, "Diffusion modulation")
        #expect(s.slewCurrents.indices.contains { s.slewCurrents[$0] != s.slewTargets[$0] }, "glided")
        #expect(s.slewCurrents.last == s.slewTargets.last, "settled after the offsets end")
        for t in Self.diffusionTargets {
            let b = Self.modulatedBlocks(p, targets: [t], n: 12, rest: 6)
            Self.expectIdentical(type: 3, b, "Diffusion \(t) alone")
        }
        // A large SIZE offset at MOD 1.
        p["rv_mod"] = 1
        let g = Self.modulatedBlocks(p, targets: [.rvSize, .rvMod], n: 8, rest: 12, amp: 1)
        Self.expectIdentical(type: 3, g, "Diffusion size glide at MOD 1")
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
        let (s, _, _) = Self.expectIdentical(type: 3, blocks, "Diffusion knob turn glide")
        #expect(s.slewCurrents[epochBlock] == s.slewTargets[epochBlock]
                && s.slewTargets[epochBlock] != s.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        #expect(s.slewCurrents[10] != s.slewTargets[10], "the knob turn glides")
        #expect(s.slewCurrents[22] != s.slewTargets[22], "glide after an offset")
        #expect(s.slewCurrents[resetBlock - 1] != s.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(s.slewCurrents[resetBlock] == s.slewTargets[resetBlock]
                && s.slewTargets[resetBlock] != s.slewTargets[resetBlock - 1], "a reset snaps")
        #expect(s.slewCurrents.last == s.slewTargets.last, "settled")
    }

    @Test("Diffusion: after a reset the four mod phases restart at 0, 0.25, 0.5, 0.75")
    func diffusionPhasesAfterReset() {
        var p = R.defaults(type: 3)
        p["rv_mod"] = 1
        var blocks = [Block(frames: 512, params: .some(p))]
        blocks += (1..<40).map { _ in Block(frames: 512) }
        blocks[23].reset = true
        let (s, c, input) = Self.expectIdentical(type: 3, blocks, "Diffusion reset at MOD 1")
        // From the reset on, both sides equal a fresh unit fed the same input
        // from that block (the phases restart, the tank is clear).
        var fresh = Array(blocks[23...])
        fresh[0].reset = false
        fresh[0].params = .some(p)
        let from = R.frameOffset(blocks, block: 23)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let fs = R.renderSwift(type: 3, fresh, input: tail)
        let fc = R.renderCpp(type: 3, fresh, input: tail)
        let sAfter = TrackFXFidelity.Render(l: Array(s.render.l[from...]), r: Array(s.render.r[from...]), probes: [])
        let cAfter = TrackFXFidelity.Render(l: Array(c.render.l[from...]), r: Array(c.render.r[from...]), probes: [])
        #expect(TrackFXFidelity.compare(sAfter, fs.render).bitIdentical, "Swift reset equals a fresh unit")
        #expect(TrackFXFidelity.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")
        // The Swift hook reads the restarted phases directly.
        let effect = DiffusionReverb(sampleRate: 44100)
        effect.updateParams(p)
        var l = Array(input.l[0..<4096]), r = Array(input.r[0..<4096])
        effect.process(left: &l, right: &r, frameCount: 4096, sampleRate: 44100)
        let want = (0..<4).map { Int(sin(2 * Float.pi * (Float($0) * 0.25)) * 4) }
        #expect(effect.testHook_combModOffsets(sampleRate: 44100) != want, "phases moved")
        effect.reset()
        effect.updateParams(p)
        #expect(effect.testHook_combModOffsets(sampleRate: 44100) == want)
    }

    @Test("Diffusion: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func diffusionBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 3), size: size, total: total,
                                      targets: Self.diffusionTargets)
        Self.expectIdentical(type: 3, blocks, "Diffusion blocks of \(size)")
    }

    @Test("Diffusion: reset mid tail and a long tail")
    func diffusionResetAndLongTail() {
        var reset = R.longTail(type: 3, params: R.defaults(type: 3), seconds: 2)
        reset[29].mod = [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvSize: 0.3, .rvMod: 0.2]
        reset[50].reset = true
        Self.expectIdentical(type: 3, reset, "Diffusion reset")
        var p = R.defaults(type: 3)
        p["rv_decay"] = 8
        p["rv_mix"] = 1
        let tail = R.longTail(type: 3, params: p, seconds: 10)
        let (s, c, _) = Self.expectIdentical(type: 3, tail, "Diffusion decay 8")
        let inputEnd = R.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        let tailFrom = s.render.l.count - 44100 * 5
        #expect(tailFrom > inputEnd)
        #expect(R.peakDB(s.render, from: tailFrom) > -80, "Swift tail audible")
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
        Self.expectIdentical(type: 3, sampleRate: 96_000, blocks, "Diffusion 96k")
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

extension ReverbFidelityTests {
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

    static func grainState(_ e: GranularReverb) -> GrainState {
        let s = e.debugGrainState
        return [UInt64(s.rng), UInt64(bitPattern: Int64(s.spawnCounter))] + s.active.map { $0 ? 1 : 0 }
            + s.readL.map { UInt64($0.bitPattern) } + s.readR.map { UInt64($0.bitPattern) }
            + s.phase.map { UInt64($0.bitPattern) }
    }

    /// Both sides on `input`: the render comparison and the grain state of
    /// each side after every block.
    static func grainRun(_ blocks: [Block], input: (l: [Float], r: [Float]))
        -> (swift: R.SwiftRender, cpp: R.CppRender, swiftStates: [GrainState], cppStates: [GrainState]) {
        var states: [GrainState] = []
        let s = R.renderSwift(type: 4, blocks, input: input) { e in
            if let g = e as? GranularReverb { states.append(grainState(g)) }
        }
        let c = R.renderCpp(type: 4, blocks, input: input)
        return (s, c, states, c.probes.map { grainState($0) })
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
            let run = Self.grainRun(blocks, input: input)
            #expect(run.swiftStates.count == blocks.count && run.cppStates.count == blocks.count, "\(label)")
            var bad = 0
            for (i, (a, b)) in zip(run.swiftStates, run.cppStates).enumerated() where a != b {
                bad += 1
                if bad < 3 { Issue.record("\(label): grain state differs at block \(i)") }
            }
            #expect(bad == 0, "\(label): \(bad) blocks with differing grain state")
            #expect(TrackFXFidelity.compare(run.swift.render, run.cpp.render).bitIdentical, "\(label) render")
            #expect(R.finite(run.swift.render) && R.finite(run.cpp.render), "\(label): finite throughout")
            sequences.append(run.swiftStates)
        }
        // The decisions depend on the LCG, counters and params only.
        #expect(sequences[0] == sequences[1] && sequences[1] == sequences[2], "input-independent")
        // Non-vacuity: grains spawned, moved and died.
        let actives = sequences[0].map { $0[2..<18].reduce(0, +) }
        #expect(actives.contains { $0 > 2 } && Set(sequences[0].map { $0[0] }).count > 10)
        #expect(R.engaged(Self.grainRun(blocks, input: square).swift.render, square), "square engaged")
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
        let (s, _, _) = Self.expectIdentical(type: 4, blocks, "Granular modulation")
        #expect(s.ramped.contains(true) && s.ramped.contains(false), "ramps ran and settled")
        for t in Self.granularTargets {
            let b = Self.modulatedBlocks(R.defaults(type: 4), targets: [t], n: 12, rest: 6)
            Self.expectIdentical(type: 4, b, "Granular \(t) alone")
        }
        // Large pitch steps (stepped target) and size swings.
        let g = Self.modulatedBlocks(R.defaults(type: 4), targets: [.rvPitch, .rvSize], n: 12, rest: 6, amp: 1)
        Self.expectIdentical(type: 4, g, "Granular pitch / size swings")
    }

    @Test("Granular: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func granularBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 4), size: size, total: total,
                                      targets: Self.granularTargets)
        Self.expectIdentical(type: 4, blocks, "Granular blocks of \(size)")
    }

    @Test("Granular: reset re-seeds the LCG, and a long tail")
    func granularResetAndLongTail() {
        var reset = R.longTail(type: 4, params: R.defaults(type: 4), seconds: 2)
        reset[29].mod = [.rvDensity: 0.3, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvDensity: 0.3, .rvDecay: 0.2]
        reset[50].reset = true
        let (s, c, input) = Self.expectIdentical(type: 4, reset, "Granular reset")
        // From the reset on, both sides equal a fresh unit (LCG at 1,
        // counters zero, no grains, buffers clear) fed the same input.
        var fresh = Array(reset[50...])
        fresh[0].reset = false
        fresh[0].params = .some(R.defaults(type: 4))
        let from = R.frameOffset(reset, block: 50)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let fs = R.renderSwift(type: 4, fresh, input: tail)
        let fc = R.renderCpp(type: 4, fresh, input: tail)
        let sAfter = TrackFXFidelity.Render(l: Array(s.render.l[from...]), r: Array(s.render.r[from...]), probes: [])
        let cAfter = TrackFXFidelity.Render(l: Array(c.render.l[from...]), r: Array(c.render.r[from...]), probes: [])
        #expect(TrackFXFidelity.compare(sAfter, fs.render).bitIdentical, "Swift reset equals a fresh unit")
        #expect(TrackFXFidelity.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")
        if c.probes.count == reset.count, !fc.probes.isEmpty {
            #expect(Self.grainState(c.probes[50]) == Self.grainState(fc.probes[0]), "C++ grain state as fresh")
        }

        var p = R.defaults(type: 4)
        p["rv_decay"] = 10
        p["rv_mix"] = 1
        let long = R.longTail(type: 4, params: p, seconds: 10)
        let (ls, lc, _) = Self.expectIdentical(type: 4, long, "Granular decay 10")
        let inputEnd = R.frameOffset(long, block: long.firstIndex { $0.silence } ?? 0)
        let tailFrom = inputEnd + 44100 * 2
        #expect(R.peakDB(ls.render, from: tailFrom) > -80, "Swift tail audible")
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
        let run = Self.grainRun(blocks, input: input)
        #expect(TrackFXFidelity.compare(run.swift.render, run.cpp.render).bitIdentical, "render")
        #expect(run.swiftStates == run.cppStates, "grain state")
        // The flush block: the last block with a NaN in the output (a grain
        // read the NaN, the feedback went NaN, the end-of-block guard ran).
        // Here it is the NaN block itself: a grain whose R read was clamped
        // to offset 1 (`min(max(offsetL + scatter, 1), maxOffset)`) taps the
        // newest sample at PITCH 0, so it reads the NaN in the same frame.
        let starts = (0...blocks.count).map { R.frameOffset(blocks, block: $0) }
        let nanBlocks = (0..<blocks.count).filter { b in
            (starts[b]..<starts[b + 1]).contains { run.swift.render.l[$0].isNaN || run.swift.render.r[$0].isNaN }
        }
        guard let flush = nanBlocks.last else { Issue.record("no NaN block"); return }
        guard run.cppStates.count == blocks.count else { Issue.record("no C++ unit"); return }
        #expect(nanBlocks.first == 10 && flush >= 10)
        #expect(flush < blocks.count - 10)
        #expect(run.swiftStates[flush - 1][2..<18].contains(1), "grains were active before the flush")
        // Every grain dropped at the flush, on both sides.
        #expect(run.swiftStates[flush][2..<18].allSatisfy { $0 == 0 }, "Swift grains dropped")
        #expect(run.cppStates[flush][2..<18].allSatisfy { $0 == 0 }, "C++ grains dropped")
        let after = starts[flush + 1]
        #expect(R.finite(run.swift.render, from: after) && R.finite(run.cpp.render, from: after), "finite after")
        #expect(R.engaged(run.swift.render, input, from: after) && R.engaged(run.cpp.render, input, from: after),
                "engaged after")
    }

    @Test("Granular: at 96 kHz")
    func granularAt96k() {
        let blocks = Self.modulatedBlocks(R.defaults(type: 4), targets: Self.granularTargets, n: 30, rest: 20)
        Self.expectIdentical(type: 4, sampleRate: 96_000, blocks, "Granular 96k")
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

extension ReverbFidelityTests {
    static let plateTargets: [ModTarget] = [.rvMix, .rvDecay, .rvDamping, .rvDiffusion, .rvMod, .rvLowCut, .rvSize]
    static let plateCases: [(label: String, params: [String: Double]?)] = {
        var cases = extremeCases(type: 5, ends: [
            ("rv_size", 0.3, 2), ("rv_decay", 0.3, 10), ("rv_damping", 0, 1), ("rv_diffusion", 0, 1),
            ("rv_mod", 0, 1), ("rv_low_cut", 20, 500), ("rv_mix", 0, 1),
        ])
        // Size 2 with MOD 1: the largest tank read. Its clamps mirror
        // Swift's, though the upper one (capacity - 1) is unreachable.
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
        let (s, _, _) = Self.expectIdentical(type: 5, blocks, "Plate modulation")
        #expect(s.slewCurrents.indices.contains { s.slewCurrents[$0] != s.slewTargets[$0] }, "glided")
        #expect(s.slewCurrents.last == s.slewTargets.last, "settled after the offsets end")
        #expect(s.ramped.contains(true) && s.ramped.contains(false), "the feedback ramp ran and settled")
        for t in Self.plateTargets {
            let b = Self.modulatedBlocks(p, targets: [t], n: 12, rest: 6)
            Self.expectIdentical(type: 5, b, "Plate \(t) alone")
        }
        // A large SIZE offset at MOD 1 (the glided tank read clamps).
        p["rv_mod"] = 1
        p["rv_size"] = 1.8
        let g = Self.modulatedBlocks(p, targets: [.rvSize, .rvMod], n: 8, rest: 12, amp: 1)
        Self.expectIdentical(type: 5, g, "Plate size glide at MOD 1")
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
        let (s, _, _) = Self.expectIdentical(type: 5, blocks, "Plate knob turn glide")
        #expect(s.slewCurrents[epochBlock] == s.slewTargets[epochBlock]
                && s.slewTargets[epochBlock] != s.slewTargets[epochBlock - 1], "a new snap epoch snaps")
        #expect(s.slewCurrents[10] != s.slewTargets[10], "the knob turn glides")
        #expect(s.slewCurrents[22] != s.slewTargets[22], "glide after an offset")
        #expect(s.slewCurrents[resetBlock - 1] != s.slewTargets[resetBlock - 1], "gliding before the reset")
        #expect(s.slewCurrents[resetBlock] == s.slewTargets[resetBlock]
                && s.slewTargets[resetBlock] != s.slewTargets[resetBlock - 1], "a reset snaps")
        #expect(s.slewCurrents.last == s.slewTargets.last, "settled")
    }

    @Test("Plate: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func plateBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(R.defaults(type: 5), size: size, total: total, targets: Self.plateTargets)
        Self.expectIdentical(type: 5, blocks, "Plate blocks of \(size)")
    }

    @Test("Plate: reset mid tail and a long tail")
    func plateResetAndLongTail() {
        var reset = R.longTail(type: 5, params: R.defaults(type: 5), seconds: 2)
        reset[29].mod = [.rvSize: 0.3, .rvDecay: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvSize: 0.3, .rvDecay: 0.2]
        reset[50].reset = true
        let (rs, rc, input) = Self.expectIdentical(type: 5, reset, "Plate reset")
        // From the reset on, both sides equal a fresh unit fed the same input
        // (the mod phase restarts at 0, the tank is clear, the ramps unprimed).
        var fresh = Array(reset[30...])
        fresh[0].reset = false
        fresh[0].params = .some(R.defaults(type: 5))
        let from = R.frameOffset(reset, block: 30)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let freshBlocks = Array(fresh.prefix(20))
        let fs = R.renderSwift(type: 5, freshBlocks, input: tail)
        let fc = R.renderCpp(type: 5, freshBlocks, input: tail)
        let n = R.frameOffset(freshBlocks, block: freshBlocks.count)
        let sAfter = TrackFXFidelity.Render(l: Array(rs.render.l[from..<(from + n)]),
                                            r: Array(rs.render.r[from..<(from + n)]), probes: [])
        let cAfter = TrackFXFidelity.Render(l: Array(rc.render.l[from..<(from + n)]),
                                            r: Array(rc.render.r[from..<(from + n)]), probes: [])
        #expect(TrackFXFidelity.compare(sAfter, fs.render).bitIdentical, "Swift reset equals a fresh unit")
        #expect(TrackFXFidelity.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")

        var p = R.defaults(type: 5)
        p["rv_decay"] = 10
        p["rv_mix"] = 1
        let long = R.longTail(type: 5, params: p, seconds: 10)
        let (s, c, _) = Self.expectIdentical(type: 5, long, "Plate decay 10")
        let inputEnd = R.frameOffset(long, block: long.firstIndex { $0.silence } ?? 0)
        let tailFrom = s.render.l.count - 44100 * 5
        #expect(tailFrom > inputEnd)
        #expect(R.peakDB(s.render, from: tailFrom) > -80, "Swift tail audible")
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
        Self.expectIdentical(type: 5, sampleRate: 96_000, blocks, "Plate 96k")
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

extension ReverbFidelityTests {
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

    @Test("Modal: the mode ratios match ModalReverb.modeSets bit for bit")
    func modalRatiosPinned() {
        let sets = ModalReverb.modeSetsForTesting
        #expect(sets.count == 5)
        for (preset, ratios) in sets.enumerated() {
            var out = [Float](repeating: -1, count: 12)
            let n = gdsp_reverb_modal_ratios(Int32(preset), &out)
            #expect(Int(n) == ratios.count, "preset \(preset) count")
            #expect(Array(out.prefix(ratios.count)).map(\.bitPattern) == ratios.map(\.bitPattern),
                    "preset \(preset) ratios")
        }
        var out = [Float](repeating: 0, count: 12)
        #expect(gdsp_reverb_modal_ratios(5, &out) == 0)
        #expect(gdsp_reverb_modal_ratios(-1, &out) == 0)
    }

    @Test("Modal: the bandpass coefficients match BiquadFilter.bandpass bit for bit", arguments: [44100, 96000])
    func modalBandpassPinned(sampleRate: Int) {
        // Every integer tone 20...4000 times every preset's ratios and
        // stretch at INHARM 0 and 1, with the q and bandwidth rebuildBank
        // computes (DECAY 0.3, 2 and 10).
        let sr = Float(sampleRate)
        var mismatches = 0
        var checked = 0
        var out = [Float](repeating: 0, count: 5)
        for ratios in ModalReverb.modeSetsForTesting {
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
                            let s = BiquadFilter.bandpass(center: freq, bandwidth: bw, sampleRate: sr)
                                .coefficientsForTesting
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
        // Out-of-range arguments pin the clamps: max(bandwidth, 0.1),
        // max(q, 0.1) and min(center, 0.49 x sr).
        let edges: [(Float, Float)] = [(1000, 0.01), (500, 0.05), (0.05, 1), (0.01, 0.2), (0.02, 0.01),
                                       (sr * 0.495, 50), (sr * 0.6, 200), (sr * 0.49, 0.01), (100, 5000)]
        for (center, bw) in edges {
            let s = BiquadFilter.bandpass(center: center, bandwidth: bw, sampleRate: sr).coefficientsForTesting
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

    @Test("Modal: the mode gains match ModalReverb's bank bit for bit", arguments: [44100, 96000])
    func modalModeGainsPinned(sampleRate: Int) {
        // The bank's second sin(w0) (the impulse makeup) is a lone sinf in
        // Swift; C++ must not fold it into the bandpass's fused sin / cos.
        // Every integer tone 20...4000 on every preset at INHARM 0 and 1 and
        // DECAY 0.3, 2 and 10, both sides rebuilt in place by a 1-frame
        // process, gains compared by bit pattern. Today alpha stays below
        // 1/80 over the whole range (DECAY >= 0.3 s), so the makeup is the
        // 80 cap and a one-ulp sin cannot reach the gain; maxAlpha pins
        // that, so a wider range that exposes the sin fails here first.
        let sr = Float(sampleRate)
        var mismatches = 0, checked = 0, fusedDiffers = 0
        var maxAlpha: Float = 0
        var out = [Float](repeating: 0, count: 12)
        var l: [Float] = [0], r: [Float] = [0]
        for (preset, ratios) in ModalReverb.modeSetsForTesting.enumerated() {
            let sw = ModalReverb(sampleRate: sampleRate)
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
                        sw.updateParams(p)
                        var cp = GDSPReverbParams(type: 6, params: p)
                        gdsp_reverb_update(cu, &cp)
                        l[0] = 0; r[0] = 0
                        sw.process(left: &l, right: &r, frameCount: 1, sampleRate: sampleRate)
                        l[0] = 0; r[0] = 0
                        l.withUnsafeMutableBufferPointer { a in r.withUnsafeMutableBufferPointer { b in
                            gdsp_reverb_process(cu, a.baseAddress, b.baseAddress, 1) } }
                        let s = sw.modeGainsForTesting
                        let n = Int(gdsp_reverb_modal_mode_gains(cu, &out))
                        checked += 1
                        if n != s.count || zip(s, out.prefix(n)).contains(where: { $0.bitPattern != $1.bitPattern }) {
                            mismatches += 1
                            if mismatches < 5 { Issue.record("preset \(preset) tone \(tone): \(out.prefix(n)) vs \(s)") }
                        }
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
        #expect(mismatches == 0)
        #expect(fusedDiffers > 0, "the sweep reaches arguments where the fused sin differs")
        #expect(maxAlpha < 1.0 / 80, "alpha \(maxAlpha) passes the makeup cap: the lone sin now reaches the gain")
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
                            Self.expectIdentical(type: 6, blocks,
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
        Self.expectIdentical(type: 6, blocks, "Modal modulation")
        for t in Self.modalTargets {
            let b = Self.modulatedBlocks(p, targets: [t], n: 12, rest: 6)
            Self.expectIdentical(type: 6, b, "Modal \(t) alone")
        }
        let g = Self.modulatedBlocks(p, targets: Self.modalBankTargets, n: 8, rest: 12, amp: 1)
        Self.expectIdentical(type: 6, g, "Modal large bank swings")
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
        let (_, c, _) = Self.expectIdentical(type: 6, blocks, "Modal preset switches")
        let counts = c.probes.map { Int($0.modeCount) }
        let want = presets.flatMap { [Int](repeating: ModalReverb.modeSetsForTesting[$0].count, count: 10) }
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
        let (_, c, _) = Self.expectIdentical(type: 6, blocks, "Modal bank ramp, blocks of \(size)")
        if c.probes.count == blocks.count {
            #expect(c.probes.first?.modeCount == 12 && c.probes.last?.modeCount == 6, "preset change landed")
        }
    }

    @Test("Modal: drive ramps per sample")
    func modalDriveRamp() {
        let blocks = Self.modulatedBlocks(Self.modal(), targets: [.rvDrive], amp: 0.8)
        let (s, _, _) = Self.expectIdentical(type: 6, blocks, "Modal drive ramp")
        #expect(s.ramped.contains(true) && s.ramped.contains(false), "the drive ramp ran and settled")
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
        Self.expectIdentical(type: 6, blocks, "Modal knob turns")
    }

    @Test("Modal: block sizes", arguments: [1, 64, 221, 512, 4096, 10_000])
    func modalBlockSizes(size: Int) {
        let total = size == 1 ? 3000 : max(30_000, 3 * size)
        let blocks = Self.sizedBlocks(Self.modal { $0["rv_modes"] = 3 }, size: size, total: total,
                                      targets: Self.modalTargets)
        Self.expectIdentical(type: 6, blocks, "Modal blocks of \(size)")
    }

    @Test("Modal: reset mid tail and a long tail")
    func modalResetAndLongTail() {
        var reset = R.longTail(type: 6, params: Self.modal { $0["rv_modes"] = 3 }, seconds: 2)
        reset[29].mod = [.rvTone: 0.3, .rvDrive: 0.2, .rvMix: 0.2]  // ramps moving into the reset
        reset[30].reset = true
        reset[31].mod = [.rvTone: 0.3, .rvDrive: 0.2]
        reset[50].reset = true
        let (rs, rc, input) = Self.expectIdentical(type: 6, reset, "Modal reset")
        // From the reset on, both sides equal a fresh unit fed the same input.
        var fresh = Array(reset[30..<50])
        fresh[0].reset = false
        fresh[0].params = .some(Self.modal { $0["rv_modes"] = 3 })
        let from = R.frameOffset(reset, block: 30)
        let tail = (l: Array(input.l[from...]), r: Array(input.r[from...]))
        let fs = R.renderSwift(type: 6, fresh, input: tail)
        let fc = R.renderCpp(type: 6, fresh, input: tail)
        let n = R.frameOffset(fresh, block: fresh.count)
        let sAfter = TrackFXFidelity.Render(l: Array(rs.render.l[from..<(from + n)]),
                                            r: Array(rs.render.r[from..<(from + n)]), probes: [])
        let cAfter = TrackFXFidelity.Render(l: Array(rc.render.l[from..<(from + n)]),
                                            r: Array(rc.render.r[from..<(from + n)]), probes: [])
        #expect(TrackFXFidelity.compare(sAfter, fs.render).bitIdentical, "Swift reset equals a fresh unit")
        #expect(TrackFXFidelity.compare(cAfter, fc.render).bitIdentical, "C++ reset equals a fresh unit")

        let p = Self.modal { $0["rv_modes"] = 3; $0["rv_decay"] = 10; $0["rv_mix"] = 1 }
        let long = R.longTail(type: 6, params: p, seconds: 10)
        let (s, c, _) = Self.expectIdentical(type: 6, long, "Modal decay 10")
        let inputEnd = R.frameOffset(long, block: long.firstIndex { $0.silence } ?? 0)
        let tailFrom = s.render.l.count - 44100 * 5
        #expect(tailFrom > inputEnd)
        #expect(R.peakDB(s.render, from: tailFrom) > -80, "Swift tail audible")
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
        Self.expectIdentical(type: 6, sampleRate: 96_000, blocks, "Modal 96k")
    }

    @Test("hostile params: Modal", arguments: ["rv_decay", "rv_damping", "rv_tone", "rv_inharm", "rv_drive", "rv_mix"])
    func hostileParamsModal(key: String) {
        Self.runHostile(type: 6, key: key, mod: [.rvTone: 0.2, .rvDecay: -0.3, .rvMix: 0.1, .rvDrive: 0.3,
                                                 .rvInharm: 0.2])
    }

    /// `rv_modes` where Swift's `Int(_:)` traps (NaN, inf, 1e300): C++ stays
    /// finite and equals the saturated preset (0 or 4); where it is defined
    /// (-5, 4.9, -0.5) C++ equals Swift bit for bit.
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
            #expect(TrackFXFidelity.compare(c.render, want.render).bitIdentical, "rv_modes \(v) = preset \(saturated)")
        }
        for v in [-5.0, 4.9, -0.5, 2.7] {
            Self.expectIdentical(type: 6, blocks(v), "rv_modes \(v)")
        }
    }

    @Test("a Modal unit does not allocate")
    func modalUnitDoesNotAllocate() {
        Self.expectNoAllocation(type: 6, mod: [.rvTone: 0.3, .rvDecay: 0.2, .rvMix: 0.1, .rvInharm: 0.4,
                                               .rvDamping: 0.2, .rvDrive: 0.3])
    }
}

// MARK: review fixes (Diffusion and Granular test gaps)

extension ReverbFidelityTests {
    /// Grain state and render both bit identical; returns the Swift states.
    @discardableResult
    static func expectGrainIdentical(_ blocks: [Block], _ label: String,
                                     sourceLocation: SourceLocation = #_sourceLocation) -> [GrainState] {
        let input = R.input(for: blocks)
        let run = grainRun(blocks, input: input)
        #expect(TrackFXFidelity.compare(run.swift.render, run.cpp.render).bitIdentical, "\(label): render",
                sourceLocation: sourceLocation)
        #expect(run.swiftStates.count == blocks.count && run.swiftStates == run.cppStates,
                "\(label): grain state", sourceLocation: sourceLocation)
        #expect(R.engaged(run.cpp.render, input), "\(label): engaged", sourceLocation: sourceLocation)
        return run.swiftStates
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
        Self.expectGrainIdentical(blocks, "pitch sweep")
    }

    @Test("hostile params: Granular at size 0.1, grain state compared",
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
            let run = Self.grainRun(blocks, input: input)
            if R.finite(run.swift.render) {
                #expect(R.finite(run.cpp.render), "\(key) = \(v): C++ not finite")
            }
            #expect(TrackFXFidelity.compare(run.swift.render, run.cpp.render).bitIdentical, "\(key) = \(v): render")
            #expect(run.swiftStates == run.cppStates, "\(key) = \(v): grain state")
        }
    }

    @Test("Granular: every slot busy steals a slot as Swift does")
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
        let states = Self.expectGrainIdentical(blocks, "steal")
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
        Self.expectGrainIdentical(blocks, "phase 1")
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
        Self.expectIdentical(type: 3, blocks, "Diffusion fresh ramp")
        var reset = blocks
        reset[5].reset = true
        Self.expectIdentical(type: 3, reset, "Diffusion ramp after reset")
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
        Self.expectIdentical(type: 3, blocks, "Diffusion cut sweep")
    }

    @Test("Diffusion: the MOD sine matches Swift bit for bit")
    func diffusionModSinPinned() {
        var mismatches = 0
        for i in 0...200_000 {
            let phase = Float(i) / 200_000
            let c = gdsp_reverb_diffusion_mod_sin(phase)
            let s = DiffusionReverb.modSinForTesting(phase: phase)
            if c.bitPattern != s.bitPattern {
                mismatches += 1
                if mismatches < 5 { Issue.record("phase \(phase): \(c) vs \(s)") }
            }
        }
        // Phases as process steps them: += 0.3 / 44100 from 0, wrapped.
        var phase: Float = 0
        for _ in 0..<200_000 {
            phase += Float(0.3) / Float(44100)
            if phase >= 1 { phase -= 1 }
            if gdsp_reverb_diffusion_mod_sin(phase).bitPattern
                != DiffusionReverb.modSinForTesting(phase: phase).bitPattern { mismatches += 1 }
        }
        #expect(mismatches == 0)
    }
}
