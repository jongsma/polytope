import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Each C++ delay unit (`gdsp_delay_*`) against its stored `delay` fixtures
/// (post-migration clean-up A): exact on the recording platform, within
/// -120 dB elsewhere.
@Suite("Delay fixtures")
struct DelayFixtureTests {
    typealias D = DelayRender
    typealias Block = DelayRender.Block

    /// Renders `blocks` through the C++ unit, checks the render against its
    /// fixture and (from frame `engagedFrom`, nil: no check) that the wet
    /// output differs from the dry input by more than -40 dB.
    @discardableResult
    static func expectUnit(type: Int, sampleRate: Int = 44100, _ blocks: [Block], engagedFrom: Int? = 0,
                           _ label: String, capture: FixtureCapture = .standard, allow: FixtureAllow? = nil,
                           function: String = #function, sourceLocation: SourceLocation = #_sourceLocation)
        -> (cpp: D.CppRender, input: (l: [Float], r: [Float])) {
        let input = D.input(for: blocks)
        let c = D.renderCpp(type: type, sampleRate: sampleRate, blocks, input: input)
        D.expectFixture(type: type, sampleRate: sampleRate, blocks, input: input, cpp: c.render, label,
                        capture: capture, allow: allow, function: function, sourceLocation: sourceLocation)
        if let from = engagedFrom {
            #expect(D.engaged(c.render, input, from: from), "\(label): C++ wet not engaged",
                    sourceLocation: sourceLocation)
        }
        return (c, input)
    }

    /// `n` blocks of 512 adopting `params` on the first, then 10 blocks at
    /// MIX 1 (so MIX 0 or a quiet setting still compares the lines' contents);
    /// returns the blocks and the first frame of the MIX 1 part.
    static func settled(_ params: [String: Double]?, blocks n: Int = 40) -> ([Block], Int) {
        var blocks = [Block(frames: 512, params: .some(params))]
        blocks += (1..<n).map { _ in Block(frames: 512) }
        var wet = params ?? [:]
        wet["dl_mix"] = 1
        blocks.append(Block(frames: 512, params: .some(wet)))
        blocks += (1..<10).map { _ in Block(frames: 512) }
        return (blocks, n * 512)
    }

    /// The UI's params dict for `delayType` at its defaults.
    static func uiParams(delayType: Int, bpm: Double = 120, _ edit: (inout TrackFXUIState) -> Void = { _ in })
        -> [String: Double] {
        var fx = TrackFXUIState()
        fx.delayType = Double(delayType)
        edit(&fx)
        return fx.delayParams(bpm: bpm)
    }

    static let delayTargets = ModTarget.allCases.filter { $0.group == .delay }

    // MARK: frame

    @Test("delay ModTarget indices are pinned")
    func delayModTargetIndicesPinned() {
        let pins: [(Int32, ModTarget)] = [
            (Int32(GDSP_MODTARGET_DL_MIX), .dlMix), (Int32(GDSP_MODTARGET_DL_FEEDBACK), .dlFeedback),
            (Int32(GDSP_MODTARGET_DL_TIME), .dlTime), (Int32(GDSP_MODTARGET_DL_DIV_EUCLID), .dlDivEuclid),
            (Int32(GDSP_MODTARGET_DL_DIV_BBD), .dlDivBBD), (Int32(GDSP_MODTARGET_DL_DIV_PITCH), .dlDivPitch),
            (Int32(GDSP_MODTARGET_DL_DECAY), .dlDecay), (Int32(GDSP_MODTARGET_DL_FILTER), .dlFilter),
            (Int32(GDSP_MODTARGET_DL_DRIVE), .dlDrive), (Int32(GDSP_MODTARGET_DL_TONE), .dlTone),
            (Int32(GDSP_MODTARGET_DL_LFO_RATE), .dlLfoRate), (Int32(GDSP_MODTARGET_DL_LFO_DEPTH), .dlLfoDepth),
            (Int32(GDSP_MODTARGET_DL_BASE), .dlBase), (Int32(GDSP_MODTARGET_DL_SPREAD), .dlSpread),
            (Int32(GDSP_MODTARGET_DL_TILT), .dlTilt), (Int32(GDSP_MODTARGET_DL_SHIFT), .dlShift),
            (Int32(GDSP_MODTARGET_DL_GRAIN), .dlGrain), (Int32(GDSP_MODTARGET_DL_FREQ), .dlFreq),
            (Int32(GDSP_MODTARGET_DL_LOSS), .dlLoss), (Int32(GDSP_MODTARGET_DL_IMPEDANCE), .dlImpedance),
        ]
        for (c, t) in pins { #expect(Int(c) == t.index, "\(t)") }
        #expect(Set(pins.map(\.1)) == Set(Self.delayTargets), "every delay target is pinned")
        let reverb = ModTarget.allCases.filter { $0.group == .reverb }.map(\.index)
        #expect(Int(GDSP_MODTARGET_RV_FIRST) == reverb.min() && Int(GDSP_MODTARGET_RV_LAST) == reverb.max())
        #expect(reverb.count == Int(GDSP_MODTARGET_RV_LAST - GDSP_MODTARGET_RV_FIRST) + 1, "reverb is contiguous")
        #expect(Int(GDSP_MODTARGET_COUNT) == ModTarget.count)
    }

    @Test("typed knob table matches ModTarget.knob(delayType:)")
    func typedKnobTableMatchesModTarget() {
        for target in ModTarget.allCases {
            for dt in -1...6 {
                var lo = 0.0, hi = 0.0, curve = 0.0
                var stepped: Int32 = -1
                let has = gdsp_fx_knob_typed(Int32(target.index), Int32(dt), 0, &lo, &hi, &curve, &stepped)
                switch target.group {
                case .delay:
                    let k = target.knob(delayType: dt)
                    #expect((has == 1) == (k != nil), "\(target) type \(dt)")
                    if let k, has == 1 {
                        #expect(lo.bitPattern == k.range.lowerBound.bitPattern, "\(target) \(dt) lo")
                        #expect(hi.bitPattern == k.range.upperBound.bitPattern, "\(target) \(dt) hi")
                        #expect(curve.bitPattern == k.curve.bitPattern, "\(target) \(dt) curve")
                        #expect((stepped == 1) == (target.behaviour == .stepped), "\(target) \(dt) stepped")
                    }
                case .reverb:
                    #expect(has == 0, "\(target): reverb type 0 has no reverb knob")
                default:
                    var lo1 = 0.0, hi1 = 0.0, curve1 = 0.0
                    var stepped1: Int32 = -1
                    let has1 = gdsp_fx_knob(Int32(target.index), &lo1, &hi1, &curve1, &stepped1)
                    #expect(has == has1, "\(target) type \(dt) agrees with gdsp_fx_knob")
                    if has == 1 {
                        #expect(lo == lo1 && hi == hi1 && curve == curve1 && stepped == stepped1, "\(target)")
                    }
                }
            }
        }
    }

    /// Portable libm follow-up, ruling 8 (R-1): bit for bit against
    /// `PortableKnob`, within 1 float ulp of the Foundation model
    /// (`ModTarget.modulated`, display only); the count that differs is
    /// printed.
    @Test("typed modulated matches PortableKnob bit for bit, ModTarget.modulated within a float ulp")
    func typedModulatedMatchesSwift() {
        var offsets = stride(from: -150, through: 150, by: 1).map { Double($0) / 100 }
        offsets += [0, 1e-9, -1e-9]
        var mismatches = 0
        var differing = 0
        var checked = 0
        for target in Self.delayTargets {
            for dt in 1...5 {
                guard let k = target.knob(delayType: dt) else { continue }
                let lo = k.range.lowerBound, hi = k.range.upperBound
                let bases = [lo, hi, (lo + hi) / 2, lo - 1, hi + 1, .nan, .infinity]
                for base in bases {
                    for off in offsets {
                        let c = gdsp_fx_modulated_typed(Int32(target.index), Int32(dt), 0, base, off)
                        let p = PortableKnob.modulated(target, base, by: off, delayType: dt)
                        let s = target.modulated(base, by: off, delayType: dt)
                        checked += 1
                        if c.bitPattern != p.bitPattern && !(c.isNaN && p.isNaN) {
                            mismatches += 1
                            if mismatches < 5 { Issue.record("\(target) type \(dt) base \(base) off \(off): \(c) vs \(p)") }
                        }
                        if c.bitPattern != s.bitPattern && !(c.isNaN && s.isNaN) { differing += 1 }
                        #expect(PortableKnob.withinFloatUlp(c, s), "\(target) type \(dt) base \(base) off \(off): \(c) vs Swift \(s)")
                    }
                }
            }
        }
        #expect(mismatches == 0, "\(mismatches) of \(checked)")
        #expect(checked > 10_000)
        print("KNOBPIN delay: \(differing) of \(checked) differ from ModTarget.modulated (within a float ulp)")
    }

    /// The division table is exact; modulated ms is pinned bit for bit
    /// against `PortableKnob.modulatedMs` and within 1 float ulp of the
    /// Foundation model (ruling 8).
    @Test("division ms matches DelayDivision, modulated ms matches PortableKnob bit for bit")
    func divisionMsMatchesSwift() {
        for index in -3...20 {
            for bpm in [0.5, 1, 0, -5, 60, 97, 120, 300] {
                let c = gdsp_delay_division_ms(Int64(index), bpm)
                let s = DelayDivision.msAt(index: index, bpm: bpm)
                #expect(c.bitPattern == s.bitPattern, "index \(index) bpm \(bpm): \(c) vs \(s)")
            }
        }
        let divTargets: [Int: ModTarget] = [1: .dlDivEuclid, 2: .dlDivBBD, 4: .dlDivPitch]
        let offs = [-1, -0.3, 0, 0.2, 1]
        var checked = 0
        for (dt, divTarget) in divTargets {
            for sync in [false, true] {
                for div in [0.0, 5, 16] {
                    for timeOff in offs {
                        for divOff in offs {
                            for (baseMs, bpm) in [(60.0, 120.0), (200.0, 97.0), (1500.0, 60.0)] {
                                let c = gdsp_delay_modulated_ms(baseMs, sync ? 1 : 0, div, bpm, timeOff, divOff,
                                                                Int32(dt), Int32(divTarget.index))
                                let p = PortableKnob.modulatedMs(baseMs: baseMs, sync: sync, div: div, bpm: bpm,
                                                                 timeOffset: timeOff, divOffset: divOff,
                                                                 delayType: dt, divTarget: divTarget)
                                let s = DelayDivision.modulatedMs(baseMs: baseMs, sync: sync, div: div, bpm: bpm,
                                                                  timeOffset: timeOff, divOffset: divOff,
                                                                  delayType: dt, divTarget: divTarget)
                                checked += 1
                                #expect(c.bitPattern == p.bitPattern,
                                        "type \(dt) sync \(sync) div \(div) offs \(timeOff)/\(divOff): \(c) vs \(p)")
                                #expect(PortableKnob.withinFloatUlp(c, s),
                                        "type \(dt) sync \(sync) div \(div) offs \(timeOff)/\(divOff): \(c) vs Swift \(s)")
                            }
                        }
                    }
                }
            }
        }
        #expect(checked == 3 * 2 * 3 * 25 * 3)
    }

    @Test("the default Euclidean layout matches EuclideanGenerator")
    func defaultPatternMatchesGenerator() {
        var out = [UInt8](repeating: 9, count: 32)
        out.withUnsafeMutableBufferPointer { gdsp_delay_default_pattern($0.baseAddress) }
        let gen = EuclideanGenerator(k: 5, n: 16).generate()
        #expect(out.prefix(16).map { $0 == 1 } == gen)
        #expect(out.dropFirst(16).allSatisfy { $0 == 0 })
    }

    @Test("GDSPDelayParams holds each type's defaults")
    func paramsDefaults() {
        let p = GDSPDelayParams(type: 4, params: [:])
        #expect(p.hasParams == 1 && p.time == 200 && p.feedback == 0.5 && p.filter == 12000 && p.grain == 60)
        let e = GDSPDelayParams(type: 1, params: ["dl_steps": 8, "dl_taps": 3])
        #expect(e.patternSteps == 8 && e.patternTaps == 3)
        let gen = EuclideanGenerator(k: 3, n: 8).generate()
        let pattern = withUnsafeBytes(of: e.pattern) { Array($0) }
        #expect(pattern.prefix(8).map { $0 == 1 } == gen)
        #expect(GDSPDelayParams(type: 4, params: nil).hasParams == 0)
        // A hostile steps / taps clamps instead of trapping.
        let h = GDSPDelayParams(type: 1, params: ["dl_steps": .nan, "dl_taps": .infinity])
        #expect(h.patternSteps == 4 && h.patternTaps == 16)
    }

    // MARK: Pitch-Shift

    static let pitchCases: [(String, [String: Double]?)] = {
        let ui = uiParams(delayType: 4)
        var cases: [(String, [String: Double]?)] = [("ui defaults", ui), ("empty", [:]), ("nil", nil)]
        let ends: [(String, [Double])] = [
            ("dl_time", [10, 2000]), ("dl_feedback", [0, 1.2]), ("dl_grain", [20, 120]),
            ("dl_filter", [1000, 20000]), ("dl_mix", [0, 1]), ("dl_shift", [-24, 0, 7, 24]),
        ]
        for (key, values) in ends {
            for v in values {
                var p = ui
                p[key] = v
                cases.append(("\(key) \(v)", p))
            }
        }
        return cases
    }()

    @Test("Pitch: defaults and extremes", arguments: 0..<17)
    func pitchDefaultsAndExtremes(index: Int) {
        let (label, params) = Self.pitchCases[index]
        let (blocks, wetFrom) = Self.settled(params)
        Self.expectUnit(type: 4, blocks, engagedFrom: wetFrom, "Pitch \(label)")
    }

    @Test("Pitch: the case list covers every extreme")
    func pitchCaseCount() { #expect(Self.pitchCases.count == 17) }

    /// Offsets for every Pitch target, changing per block; MIX offset back to
    /// 0 from block 40 (the trailing glide block).
    static func pitchMod(_ i: Int) -> [ModTarget: Double] {
        let x = Double(i)
        return [.dlMix: i < 40 ? 0.3 * sin(x * 0.7) : 0,
                .dlFeedback: 0.2 * sin(x * 0.3), .dlFilter: -0.4 * sin(x * 0.5),
                .dlGrain: 0.3 * cos(x * 0.4), .dlShift: 0.2 * sin(x * 0.9),
                .dlTime: 0.25 * sin(x * 0.2), .dlDivPitch: 0.3 * cos(x * 0.6)]
    }

    @Test("Pitch: modulation of every target, synced and unsynced", arguments: [false, true])
    func pitchModulation(synced: Bool) {
        let params = Self.uiParams(delayType: 4) { $0.dlSyncPitch = synced }
        var blocks = [Block(frames: 512, params: .some(params), mod: Self.pitchMod(0))]
        blocks += (1..<60).map { Block(frames: 512, mod: Self.pitchMod($0)) }
        Self.expectUnit(type: 4, blocks, "Pitch modulation synced \(synced)")
    }

    @Test("Pitch: modulation over mixed block sizes (1, 64, 1000)", arguments: [false, true])
    func pitchMixedBlockSizes(synced: Bool) {
        let params = Self.uiParams(delayType: 4) { $0.dlSyncPitch = synced }
        let sizes = [1, 64, 1000]
        var blocks: [Block] = []
        var frames = 0
        var i = 0
        while frames < 40_000 {
            let n = sizes[i % 3]
            // The offsets follow elapsed time in 512-frame units, so the MIX
            // offset returns to 0 (the trailing glide) as in pitchModulation.
            blocks.append(Block(frames: n, mod: Self.pitchMod(frames / 512)))
            frames += n
            i += 1
        }
        blocks[0].params = .some(params)
        Self.expectUnit(type: 4, blocks, "Pitch mixed blocks synced \(synced)")
    }

    @Test("Pitch: BPM change mid glide")
    func pitchBpmChangeMidGlide() {
        let p120 = Self.uiParams(delayType: 4, bpm: 120) { $0.dlSyncPitch = true; $0.dlDivPitch = 5 }
        let p97 = Self.uiParams(delayType: 4, bpm: 97) { $0.dlSyncPitch = true; $0.dlDivPitch = 5 }
        #expect(p97["dl_time"] == DelayDivision.msAt(index: 5, bpm: 97))
        var blocks: [Block] = []
        for i in 0..<40 {
            var b = Block(frames: 512, mod: [.dlDivPitch: i < 30 ? 0.2 : 0])
            if i == 0 { b.params = .some(p120) }
            if i == 10 { b.params = .some(p97) }
            blocks.append(b)
        }
        Self.expectUnit(type: 4, blocks, "Pitch BPM change")
    }

    @Test("Pitch: reset mid tail and a long tail")
    func pitchResetAndLongTail() {
        let ui = Self.uiParams(delayType: 4)
        var blocks = [Block(frames: 512, params: .some(ui))]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks += (0..<10).map { i in Block(frames: 512, reset: i == 5, silence: true) }
        blocks += (0..<10).map { _ in Block(frames: 512) }
        Self.expectUnit(type: 4, blocks, "Pitch reset")

        var fb = ui
        fb["dl_feedback"] = 1.0
        let tail = D.longTail(type: 4, params: fb)
        let r = Self.expectUnit(type: 4, tail, "Pitch long tail")
        let silentFrom = D.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        #expect(D.peakDB(r.cpp.render, from: silentFrom + 44100) > -80, "C++ tail audible")
    }

    /// Hostile values for one key: C++ stays finite and matches its fixture.
    static let hostile: [Double] = [.nan, .infinity, -.infinity, 0, -5, 1e300]

    /// The hostile cases whose C++ render is the dry input or silence
    /// today (post-migration clean-up A, ruling 28); pinned in
    /// `FixtureBudgetTests.allowed`.
    static func hostileAllow(_ type: String, _ key: String, _ v: Double, _ flag: Bool) -> FixtureAllow? {
        guard key == "dl_mix" else { return nil }
        let dry = FixtureAllow.equalsInput("MIX at or below 0 is dry")
        switch type {
        case "BBD":
            if v <= 0 { return dry }
            if flag && (v.isNaN || v > 1) { return .silent("synced BBD with a NaN or huge MIX renders silence") }
            return nil
        case "Waveguide": return v <= 0 ? dry : nil
        default: return v == 0 ? dry : nil
        }
    }

    @Test("hostile params: frame and Pitch", arguments: ["dl_time", "dl_grain", "dl_filter", "dl_bpm", "dl_div"])
    func hostileParamsPitch(key: String) {
        for synced in [false, true] {
            for v in Self.hostile {
                var p = Self.uiParams(delayType: 4) { $0.dlSyncPitch = synced }
                p[key] = v
                let mod: [ModTarget: Double] = [.dlTime: 0.2, .dlDivPitch: 0.3, .dlGrain: 0.1]
                var blocks = [Block(frames: 512, params: .some(p))]
                blocks += (1..<12).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
                let input = D.input(for: blocks)
                let c = D.renderCpp(type: 4, blocks, input: input)
                #expect(D.finite(c.render), "\(key) = \(v) synced \(synced): C++ not finite")
                D.expectFixture(type: 4, blocks, input: input, cpp: c.render, "\(key) = \(v) synced \(synced)", capture: .small)
            }
        }
    }

    @Test("a Pitch unit does not allocate")
    func unitDoesNotAllocate() {
        let d = gdsp_delay_create(4, 44100)!
        defer { gdsp_delay_destroy(d) }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let (srcL, srcR) = Self.allocSource(frames: n, seed: 3)
        defer { srcL.deallocate(); srcR.deallocate() }
        let p = UnsafeMutablePointer<GDSPDelayParams>.allocate(capacity: 1)
        defer { p.deallocate() }
        p.initialize(to: GDSPDelayParams(type: 4, params: Self.uiParams(delayType: 4)))
        let table = TrackFXRender.table([.dlMix: 0.2, .dlTime: 0.1, .dlShift: 0.3])
        let row = table.fxRow(track: 0)
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<100 {
            if i % 10 == 0 { gdsp_delay_update(d, p) }
            gdsp_delay_modulate(d, i % 2 == 0 ? row : nil)
            l.update(from: srcL, count: n)
            r.update(from: srcR, count: n)
            gdsp_delay_process(d, l, r, Int32(n))
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
    }
}

// MARK: - Euclidean (Task 3)

extension DelayFixtureTests {
    static let euclidCases: [(String, [String: Double]?)] = {
        let ui = uiParams(delayType: 1)
        var cases: [(String, [String: Double]?)] = [("ui defaults", ui), ("empty", [:]), ("nil", nil)]
        let ends: [(String, [Double])] = [
            ("dl_steps", [4, 32]), ("dl_taps", [1, 16]), ("dl_time", [10, 250]), ("dl_decay", [0.3, 1]),
            ("dl_filter", [500, 18000]), ("dl_feedback", [0, 0.9]), ("dl_mix", [0, 1]),
        ]
        for (key, values) in ends {
            for v in values {
                var p = ui
                p[key] = v
                cases.append(("\(key) \(v)", p))
            }
        }
        return cases
    }()

    @Test("Euclidean: defaults and extremes", arguments: 0..<17)
    func euclidDefaultsAndExtremes(index: Int) {
        let (label, params) = Self.euclidCases[index]
        let (blocks, wetFrom) = Self.settled(params)
        Self.expectUnit(type: 1, blocks, engagedFrom: wetFrom, "Euclid \(label)")
    }

    @Test("Euclidean: the case list covers every extreme")
    func euclidCaseCount() { #expect(Self.euclidCases.count == 17) }

    @Test("Euclidean: layout changes crossfade across blocks", arguments: [128, 512, 1000])
    func euclidLayoutCrossfade(blockSize: Int) {
        let ui = Self.uiParams(delayType: 1)
        var steps = ui; steps["dl_steps"] = 12
        var taps = steps; taps["dl_taps"] = 7
        var time = taps; time["dl_time"] = 90
        var during = time; during["dl_steps"] = 20
        let n = 30_000 / blockSize
        var blocks = (0..<n).map { _ in Block(frames: blockSize) }
        blocks[0].params = .some(ui)
        let changes: [(Int, [String: Double])] = [(n / 5, steps), (2 * n / 5, taps), (3 * n / 5, time),
                                                  (3 * n / 5 + 1, during)]
        for (i, p) in changes { blocks[i].params = .some(p) }
        let r = Self.expectUnit(type: 1, blocks, "Euclid crossfade \(blockSize)")
        // The probe after a change counts 512 down by the block size to 0
        // (the last change restarts it mid-crossfade).
        for (i, _) in changes.dropLast(2) {
            var expected = 512
            for k in i..<min(i + 6, n) {
                expected = max(0, expected - blockSize)
                #expect(Int(r.cpp.probes[k].crossfadeRemain) == expected, "block \(k) after change at \(i)")
            }
        }
        let last = changes.last!.0
        #expect(Int(r.cpp.probes[last].crossfadeRemain) == max(0, 512 - blockSize))
    }

    static func euclidMod(_ i: Int, synced: Bool) -> [ModTarget: Double] {
        let x = Double(i)
        // Time offsets end at block 45 so the glide settles back.
        let time = i < 45 ? 0.3 * sin(x * 0.25) : 0
        return [.dlMix: i < 40 ? 0.3 * sin(x * 0.7) : 0,
                .dlFeedback: 0.2 * sin(x * 0.3), .dlFilter: -0.4 * sin(x * 0.5),
                .dlDecay: 0.3 * cos(x * 0.4),
                synced ? .dlDivEuclid : .dlTime: time]
    }

    @Test("Euclidean: modulation, a steps change in the glide, the glide settling",
          arguments: [false, true], [128, 512, 1000])
    func euclidModulation(synced: Bool, blockSize: Int) {
        let params = Self.uiParams(delayType: 1) { $0.dlSyncEuclid = synced }
        var stepsChange = params
        stepsChange["dl_steps"] = 11
        // 90 x 512 frames; the offsets follow elapsed time in 512-frame
        // units, so 128 and 1000 put the steps change's 512-sample
        // crossfade and the glide across block boundaries.
        let n = 90 * 512 / blockSize
        var blocks = (0..<n).map { Block(frames: blockSize, mod: Self.euclidMod($0 * blockSize / 512, synced: synced)) }
        blocks[0].params = .some(params)
        blocks[20 * 512 / blockSize].params = .some(stepsChange)
        let input = D.input(for: blocks)
        let c = D.renderCpp(type: 1, blocks, input: input)
        D.expectFixture(type: 1, blocks, input: input, cpp: c.render, "Euclid modulation synced \(synced) blocks \(blockSize)")
        #expect(D.engaged(c.render, input))
        let gliding = c.probes.map { $0.gliding != 0 }
        #expect(gliding.contains(true) && gliding.last == false, "the glide ran and settled")
    }

    @Test("Euclidean: BPM change mid glide")
    func euclidBpmChangeMidGlide() {
        Self.expectUnit(type: 1, Self.euclidBpmBlocks(), "Euclid BPM change")
    }

    static func euclidBpmBlocks() -> [Block] {
        let p120 = Self.uiParams(delayType: 1, bpm: 120) { $0.dlSyncEuclid = true; $0.dlDivEuclid = 2 }
        let p97 = Self.uiParams(delayType: 1, bpm: 97) { $0.dlSyncEuclid = true; $0.dlDivEuclid = 2 }
        var blocks: [Block] = []
        for i in 0..<60 {
            var b = Block(frames: 512, mod: [.dlDivEuclid: i < 40 ? 0.2 : 0])
            if i == 0 { b.params = .some(p120) }
            if i == 10 { b.params = .some(p97) }
            blocks.append(b)
        }
        return blocks
    }

    // MARK: fixture proofs (rulings 17 and 24)

    static func proofRender() -> (blocks: [Block], input: (l: [Float], r: [Float]), cpp: D.Render, made: FixtureMade) {
        let blocks = euclidBpmBlocks()
        let input = D.input(for: blocks)
        let c = D.renderCpp(type: 1, blocks, input: input)
        return (blocks, input, c.render,
                TrackFXRender.made(unit: "delay", type: 1, sampleRate: 44100, blocks: blocks, input: input))
    }

    @Test("delay fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func delayPerturbationProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofRender()
        FixtureProof.perturbation("delay", "euclidBpmChangeMidGlide/Euclid BPM change", l: p.cpp.l, r: p.cpp.r,
                                  made: p.made)
    }

    @Test("delay fixtures: one changed sample outside the capture fails here")
    func delaySingleSampleProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofRender()
        FixtureProof.singleSample("delay", "euclidBpmChangeMidGlide/Euclid BPM change", l: p.cpp.l, r: p.cpp.r,
                                  made: p.made)
    }

    @Test("Euclidean: a synced step longer than the buffer allows clamps the grid")
    func euclidSyncClampsToBuffer() {
        // 1000 ms per step (1/4 at 60 BPM) x 32 steps: past the 8 s line.
        var p = Self.uiParams(delayType: 1, bpm: 60) { $0.dlSyncEuclid = true; $0.dlDivEuclid = 8 }
        p["dl_steps"] = 32
        p["dl_taps"] = 16
        #expect(p["dl_time"] == 1000)
        var blocks = (0..<80).map { i in Block(frames: 512, mod: i >= 40 && i < 60 ? [.dlDivEuclid: 0.3] : [:]) }
        blocks[0].params = .some(p)
        Self.expectUnit(type: 1, blocks, "Euclid spp clamp")
    }

    @Test("Euclidean: reset mid tail and a long tail")
    func euclidResetAndLongTail() {
        let ui = Self.uiParams(delayType: 1)
        var blocks = [Block(frames: 512, params: .some(ui))]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks += (0..<10).map { i in Block(frames: 512, reset: i == 5, silence: true) }
        blocks += (0..<10).map { _ in Block(frames: 512) }
        Self.expectUnit(type: 1, blocks, "Euclid reset")

        var fb = ui
        fb["dl_feedback"] = 0.9
        fb["dl_taps"] = 1
        let tail = D.longTail(type: 1, params: fb)
        let r = Self.expectUnit(type: 1, tail, "Euclid long tail")
        let silentFrom = D.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        #expect(D.peakDB(r.cpp.render, from: silentFrom + 44100) > -80, "C++ tail audible")
    }


    @Test("Euclidean: at 96 kHz")
    func euclidAt96k() {
        let ui = Self.uiParams(delayType: 1)
        var blocks = (0..<60).map { i in Block(frames: 512, mod: i > 20 && i < 40 ? [.dlTime: 0.2, .dlMix: 0.1] : [:]) }
        blocks[0].params = .some(ui)
        var t = ui
        t["dl_time"] = 140
        blocks[45].params = .some(t)
        Self.expectUnit(type: 1, sampleRate: 96000, blocks, "Euclid 96k")
    }

    @Test("Euclidean: a NaN in the input is flushed")
    func euclidNaNFlush() {
        var blocks = (0..<40).map { _ in Block(frames: 512) }
        blocks[0].params = .some(Self.uiParams(delayType: 1))
        blocks[10].nan = true
        let r = Self.expectUnit(type: 1, blocks, engagedFrom: D.frameOffset(blocks, block: 11), "Euclid NaN")
        let after = D.frameOffset(blocks, block: 11)
        #expect(D.finite(r.cpp.render, from: after), "finite after the NaN block")
        #expect(!D.finite(r.cpp.render, from: D.frameOffset(blocks, block: 10)), "the NaN reached the output")
    }

    @Test("Euclidean: a C-API pattern with more than 16 set steps keeps 16 taps")
    func euclidOverfullPattern() {
        // C++ only: the app never publishes more than `taps` (<= 16) set
        // steps. 32 ones must not write past the 16-tap arrays: the first
        // 16 set steps after slot 0 become the taps, so it renders exactly
        // as a pattern with only steps 1...16 set.
        func render(_ set: (Int) -> Bool) -> D.Render {
            var cp = GDSPDelayParams(type: 1, params: Self.uiParams(delayType: 1) { $0.dlTime = 20 })
            cp.steps = 32
            cp.taps = 16
            withUnsafeMutableBytes(of: &cp.pattern) { for i in 0..<32 { $0[i] = set(i) ? 1 : 0 } }
            cp.patternSteps = 32
            cp.patternTaps = 16
            let d = gdsp_delay_create(1, 44100)!
            defer { gdsp_delay_destroy(d) }
            gdsp_delay_update(d, &cp)
            let input = TrackFXRender.input(frames: 40 * 512, seed: 0xD1)
            var out = D.Render(l: [], r: [], probes: [])
            for b in 0..<40 {
                var l = Array(input.l[(b * 512)..<((b + 1) * 512)])
                var r = Array(input.r[(b * 512)..<((b + 1) * 512)])
                gdsp_delay_modulate(d, nil)
                l.withUnsafeMutableBufferPointer { lp in
                    r.withUnsafeMutableBufferPointer { rp in
                        gdsp_delay_process(d, lp.baseAddress, rp.baseAddress, 512)
                    }
                }
                out.l += l
                out.r += r
            }
            return out
        }
        let full = render { _ in true }
        let first16 = render { $0 >= 1 && $0 <= 16 }
        let input = TrackFXRender.input(frames: 40 * 512, seed: 0xD1)
        #expect(D.finite(full), "finite")
        #expect(D.engaged(full, input), "wet engaged")
        #expect(TrackFXRender.compare(full, first16).bitIdentical, "32 ones play as steps 1...16")
    }

    /// The cases with no fixture, only a finiteness check: those the Swift
    /// reference trapped on when the fixtures were recorded (an `Int(_:)`
    /// of NaN, infinity or an out-of-range value; a NaN BPM under a synced
    /// division offset reads a NaN offset).
    static func euclidUnpinned(_ key: String, _ v: Double, synced: Bool) -> Bool {
        let bad = v.isNaN || v.isInfinite || abs(v) >= 9.2e18
        switch key {
        case "dl_steps", "dl_taps": return bad
        case "dl_time": return bad || !Float(v * 44.1).isFinite
        case "dl_bpm": return v.isNaN && synced
        default: return false
        }
    }

    @Test("hostile params: Euclidean",
          arguments: ["dl_steps", "dl_taps", "dl_time", "dl_decay", "dl_filter", "dl_bpm", "dl_div",
                      "dl_feedback", "dl_mix"])
    func hostileParamsEuclid(key: String) {
        // -1e20 ms: a large finite negative TIME that saturates Int() and
        // reaches gridSpp's floor (unpinned: the Swift reference trapped).
        let values = Self.hostile + (key == "dl_time" ? [-1e20] : [])
        for synced in [false, true] {
            for v in values {
                var p = Self.uiParams(delayType: 1) { $0.dlSyncEuclid = synced }
                p[key] = v
                let mod: [ModTarget: Double] = [.dlTime: 0.2, .dlDivEuclid: 0.3, .dlDecay: 0.1]
                var blocks = [Block(frames: 512, params: .some(p))]
                blocks += (1..<12).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
                let input = D.input(for: blocks)
                let c = D.renderCpp(type: 1, blocks, input: input)
                if Self.euclidUnpinned(key, v, synced: synced) {
                    #expect(D.finite(c.render), "\(key) = \(v) synced \(synced): C++ not finite")
                    continue
                }
                D.expectFixture(type: 1, blocks, input: input, cpp: c.render, "\(key) = \(v) synced \(synced)", capture: .small,
                                allow: Self.hostileAllow("Euclid", key, v, synced))
            }
        }
    }
}

// MARK: - BBD (Task 4)

extension DelayFixtureTests {
    /// The BBD case grid for one chip: time x drive x tone x LFO depth (0, or
    /// 0.5 at 10 Hz).
    static func bbdCases(chip: Int) -> [(String, [String: Double])] {
        var cases: [(String, [String: Double])] = []
        for time in [10.0, 200, 1365] {
            for drive in [0.5, 3] {
                for tone in [0.0, 1] {
                    for depth in [0.0, 0.5] {
                        let p = uiParams(delayType: 2) {
                            $0.dlChip = Double(chip)
                            $0.dlTime = time
                            $0.dlDrive = drive
                            $0.dlTone = tone
                            $0.dlLfoDepth = depth
                            $0.dlLfoRate = 10
                        }
                        cases.append(("chip \(chip) time \(time) drive \(drive) tone \(tone) depth \(depth)", p))
                    }
                }
            }
        }
        return cases
    }

    @Test("BBD: every chip across time, drive, tone and LFO depth", arguments: 0..<4)
    func bbdEveryChip(chip: Int) {
        let cases = Self.bbdCases(chip: chip)
        #expect(cases.count == 24)
        for (label, p) in cases {
            #expect(p["dl_chip"] == Double(chip) && p["dl_time"] != nil, "\(label): the UI dict carries the knobs")
            let (blocks, wetFrom) = Self.settled(p, blocks: 30)
            Self.expectUnit(type: 2, blocks, engagedFrom: wetFrom, "BBD \(label)")
        }
    }

    @Test("BBD: defaults, empty and nil params")
    func bbdDefaults() {
        for (label, p) in [("ui", Self.uiParams(delayType: 2)), ("empty", [:]), ("nil", nil)] as [(String, [String: Double]?)] {
            let (blocks, wetFrom) = Self.settled(p)
            Self.expectUnit(type: 2, blocks, engagedFrom: wetFrom, "BBD \(label)")
        }
    }

    @Test("BBD: a chip switch by adoption mid tail clears the register")
    func bbdChipSwitch() {
        let ui = Self.uiParams(delayType: 2) { $0.dlFeedback = 0.8 }
        var blocks = (0..<80).map { i in Block(frames: 512, silence: i >= 15) }
        blocks[0].params = .some(ui)
        for (i, chip) in [(20, 1.0), (35, 3), (50, 2), (65, 0)] {
            var p = ui
            p["dl_chip"] = chip
            blocks[i].params = .some(p)
        }
        let r = Self.expectUnit(type: 2, blocks, "BBD chip switch")
        // The register is cleared at the switch: the tail before it rang.
        #expect(D.peakDB(r.cpp.render, from: D.frameOffset(blocks, block: 16)) > -80)
    }

    static func bbdMod(_ i: Int, synced: Bool) -> [ModTarget: Double] {
        let x = Double(i)
        // Time offsets end at block 45 so the glide settles back; MIX at 40
        // (the trailing ramp block).
        let time = i < 45 ? 0.3 * sin(x * 0.25) : 0
        return [.dlMix: i < 40 ? 0.3 * sin(x * 0.7) : 0,
                .dlFeedback: 0.2 * sin(x * 0.3), .dlDrive: 0.3 * cos(x * 0.45),
                .dlTone: -0.4 * sin(x * 0.5), .dlLfoRate: 0.2 * sin(x * 0.35),
                .dlLfoDepth: 0.25 * cos(x * 0.4),
                synced ? .dlDivBBD : .dlTime: time]
    }

    @Test("BBD: modulation of every target, the glide settling", arguments: [false, true])
    func bbdModulation(synced: Bool) {
        let params = Self.uiParams(delayType: 2) { $0.dlSyncBBD = synced; $0.dlLfoDepth = 0.1; $0.dlLfoRate = 2 }
        var blocks = (0..<90).map { Block(frames: 512, mod: Self.bbdMod($0, synced: synced)) }
        blocks[0].params = .some(params)
        var chip3 = params
        chip3["dl_chip"] = 3
        blocks[60].params = .some(chip3)
        Self.expectUnit(type: 2, blocks, "BBD modulation synced \(synced)")
    }

    @Test("BBD: BPM change mid glide")
    func bbdBpmChangeMidGlide() {
        let p120 = Self.uiParams(delayType: 2, bpm: 120) { $0.dlSyncBBD = true; $0.dlDivBBD = 5 }
        let p97 = Self.uiParams(delayType: 2, bpm: 97) { $0.dlSyncBBD = true; $0.dlDivBBD = 5 }
        #expect(p97["dl_time"] == DelayDivision.msAt(index: 5, bpm: 97))
        var blocks: [Block] = []
        for i in 0..<60 {
            var b = Block(frames: 512, mod: [.dlDivBBD: i < 40 ? 0.2 : 0])
            if i == 0 { b.params = .some(p120) }
            if i == 10 { b.params = .some(p97) }
            blocks.append(b)
        }
        Self.expectUnit(type: 2, blocks, "BBD BPM change")
    }

    @Test("BBD: reset mid tail and a long tail")
    func bbdResetAndLongTail() {
        let ui = Self.uiParams(delayType: 2)
        var blocks = [Block(frames: 512, params: .some(ui))]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks += (0..<10).map { i in Block(frames: 512, reset: i == 5, silence: true) }
        blocks += (0..<10).map { _ in Block(frames: 512) }
        Self.expectUnit(type: 2, blocks, "BBD reset")

        var fb = ui
        fb["dl_feedback"] = 0.9
        let tail = D.longTail(type: 2, params: fb)
        let r = Self.expectUnit(type: 2, tail, "BBD long tail")
        let silentFrom = D.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        #expect(D.peakDB(r.cpp.render, from: silentFrom + 44100) > -80, "C++ tail audible")
    }


    @Test("BBD: at 96 kHz")
    func bbdAt96k() {
        let ui = Self.uiParams(delayType: 2) { $0.dlLfoDepth = 0.3; $0.dlLfoRate = 4 }
        var blocks = (0..<60).map { i in Block(frames: 512, mod: i > 20 && i < 40 ? [.dlTime: 0.2, .dlMix: 0.1] : [:]) }
        blocks[0].params = .some(ui)
        var t = ui
        t["dl_time"] = 140
        blocks[45].params = .some(t)
        Self.expectUnit(type: 2, sampleRate: 96000, blocks, "BBD 96k")
    }

    @Test("BBD: a NaN in the input is flushed", arguments: [0, 3])
    func bbdNaNFlush(chip: Int) {
        var blocks = (0..<40).map { _ in Block(frames: 512) }
        blocks[0].params = .some(Self.uiParams(delayType: 2) { $0.dlChip = Double(chip) })
        blocks[10].nan = true
        let r = Self.expectUnit(type: 2, blocks, engagedFrom: D.frameOffset(blocks, block: 11),
                                     "BBD NaN chip \(chip)")
        let after = D.frameOffset(blocks, block: 11)
        #expect(D.finite(r.cpp.render, from: after), "finite after the NaN block")
        #expect(!D.finite(r.cpp.render, from: D.frameOffset(blocks, block: 10)), "the NaN reached the output")
    }

    /// The cases with no fixture (the Swift reference trapped on `Int(_:)`
    /// of the chip when the fixtures were recorded).
    static func bbdUnpinned(_ key: String, _ v: Double) -> Bool {
        key == "dl_chip" && (v.isNaN || v.isInfinite || abs(v) >= 9.2e18)
    }

    @Test("hostile params: BBD",
          arguments: ["dl_chip", "dl_time", "dl_feedback", "dl_drive", "dl_tone", "dl_lfo_rate", "dl_lfo_depth",
                      "dl_mix", "dl_bpm", "dl_div"])
    func hostileParamsBBD(key: String) {
        for synced in [false, true] {
            for v in Self.hostile {
                var p = Self.uiParams(delayType: 2) { $0.dlSyncBBD = synced; $0.dlLfoDepth = 0.2; $0.dlLfoRate = 3 }
                p[key] = v
                let mod: [ModTarget: Double] = [.dlTime: 0.2, .dlDivBBD: 0.3, .dlDrive: 0.1, .dlLfoRate: 0.1]
                var blocks = [Block(frames: 512, params: .some(p))]
                blocks += (1..<12).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
                let input = D.input(for: blocks)
                let c = D.renderCpp(type: 2, blocks, input: input)
                if Self.bbdUnpinned(key, v) {
                    #expect(D.finite(c.render), "\(key) = \(v) synced \(synced): C++ not finite")
                    continue
                }
                D.expectFixture(type: 2, blocks, input: input, cpp: c.render, "\(key) = \(v) synced \(synced)", capture: .small,
                                allow: Self.hostileAllow("BBD", key, v, synced))
            }
        }
    }

    @Test("BBD: the C++ longest delay stays defined for a hostile time")
    func bbdLongestHostile() {
        for v in Self.hostile {
            let d = gdsp_delay_create(2, 44100)!
            defer { gdsp_delay_destroy(d) }
            var cp = GDSPDelayParams(type: 2, params: ["dl_time": v])
            gdsp_delay_update(d, &cp)
            #expect(gdsp_delay_longest_samples(d, 44100) >= 0, "dl_time \(v)")
        }
    }
}

// MARK: - Per-Band (Task 5)

extension DelayFixtureTests {
    /// The Per-Band case grid for one band count: base x spread x tilt x
    /// filter, feedback 0.85.
    static func perBandCases(bands: Int) -> [(String, [String: Double])] {
        var cases: [(String, [String: Double])] = []
        for base in [10.0, 1000] {
            for spread in [0.0, 500] {
                for tilt in [0.5, 1.5] {
                    for filter in [500.0, 18000] {
                        let p = uiParams(delayType: 3) {
                            $0.dlBands = Double(bands)
                            $0.dlBase = base
                            $0.dlSpread = spread
                            $0.dlTilt = tilt
                            $0.dlFilter = filter
                            $0.dlFeedback = 0.85
                        }
                        cases.append(("bands \(bands) base \(base) spread \(spread) tilt \(tilt) filter \(filter)", p))
                    }
                }
            }
        }
        return cases
    }

    @Test("Per-Band: every band count across base, spread, tilt and filter", arguments: [2, 3, 4])
    func perBandEveryCount(bands: Int) {
        let cases = Self.perBandCases(bands: bands)
        #expect(cases.count == 16)
        for (label, p) in cases {
            #expect(p["dl_bands"] == Double(bands) && p["dl_feedback"] == 0.85, "\(label): the UI dict carries the knobs")
            // 1000 + 500 ms reaches past 40 blocks: run 140 before MIX 1.
            let (blocks, wetFrom) = Self.settled(p, blocks: (p["dl_base"] ?? 0) > 500 ? 140 : 30)
            Self.expectUnit(type: 3, blocks, engagedFrom: wetFrom, "Per-Band \(label)")
        }
    }

    @Test("Per-Band: defaults, empty and nil params")
    func perBandDefaults() {
        for (label, p) in [("ui", Self.uiParams(delayType: 3)), ("empty", [:]), ("nil", nil)] as [(String, [String: Double]?)] {
            let (blocks, wetFrom) = Self.settled(p)
            Self.expectUnit(type: 3, blocks, engagedFrom: wetFrom, "Per-Band \(label)")
        }
    }

    /// Renders the C++ unit against its fixture, also returning the active
    /// band count after every block.
    static func perBandRender(_ blocks: [Block], label: String, function: String = #function,
                              sourceLocation: SourceLocation = #_sourceLocation) -> (D.CppRender, [Int]) {
        let input = D.input(for: blocks)
        let c = D.renderCpp(type: 3, blocks, input: input)
        D.expectFixture(type: 3, blocks, input: input, cpp: c.render, label, function: function,
                        sourceLocation: sourceLocation)
        #expect(D.engaged(c.render, input), "\(label): engaged", sourceLocation: sourceLocation)
        return (c, c.probes.map { Int($0.bandCount) })
    }

    @Test("Per-Band: band count changes by adoption mid tail, each with a fresh bank")
    func perBandCountChange() {
        let ui = Self.uiParams(delayType: 3) { $0.dlFeedback = 0.8 }
        var blocks = (0..<80).map { i in Block(frames: 512, silence: i % 20 >= 12) }
        blocks[0].params = .some(ui)
        for (i, bands) in [(16, 4.0), (36, 2), (56, 3)] {
            var p = ui
            p["dl_bands"] = bands
            blocks[i].params = .some(p)
        }
        let (c, counts) = Self.perBandRender(blocks, label: "Per-Band count change")
        #expect(counts[15] == 3 && counts[16] == 4 && counts[36] == 2 && counts[56] == 3)
        // Every change borrowed a different bank.
        #expect(c.probes[15].bank != c.probes[16].bank && c.probes[35].bank != c.probes[36].bank
                && c.probes[55].bank != c.probes[56].bank)
    }

    @Test("Per-Band: a band-count flurry between two blocks adopts only the last")
    func bandCountFlurry() {
        let ui = Self.uiParams(delayType: 3) { $0.dlFeedback = 0.8 }
        var b2 = ui; b2["dl_bands"] = 2
        var b4 = ui; b4["dl_bands"] = 4
        var b3 = ui; b3["dl_base"] = 120
        var blocks = (0..<60).map { _ in Block(frames: 512) }
        blocks[0].params = .some(ui)
        blocks[20].flurry = [b2, b4]
        blocks[20].params = .some(b3)
        var c4 = ui; c4["dl_bands"] = 4
        blocks[40].flurry = [b2, ui]
        blocks[40].params = .some(c4)
        let (c, counts) = Self.perBandRender(blocks, label: "Per-Band flurry")
        #expect(counts[19] == 3 && counts[20] == 3 && counts[40] == 4)
        // 3 -> (2 -> 4) -> 3 built a fresh 3-band bank, not the initial one.
        #expect(c.probes[19].bank != c.probes[20].bank)
    }

    static func perBandMod(_ i: Int) -> [ModTarget: Double] {
        let x = Double(i)
        // Length offsets end at block 45 so the glides settle back; MIX at 40.
        return [.dlMix: i < 40 ? 0.3 * sin(x * 0.7) : 0,
                .dlFeedback: 0.2 * sin(x * 0.3), .dlTilt: 0.3 * cos(x * 0.45),
                .dlFilter: -0.4 * sin(x * 0.5),
                .dlBase: i < 45 ? 0.3 * sin(x * 0.25) : 0,
                .dlSpread: i < 30 ? 0.25 * cos(x * 0.2) : 0]
    }

    @Test("Per-Band: modulation of every target, the glides settling", arguments: [2, 3, 4])
    func perBandModulation(bands: Int) {
        let params = Self.uiParams(delayType: 3) { $0.dlBands = Double(bands) }
        var blocks = (0..<90).map { Block(frames: 512, mod: Self.perBandMod($0)) }
        blocks[0].params = .some(params)
        let (c, _) = Self.perBandRender(blocks, label: "Per-Band modulation \(bands)")
        #expect(c.probes.contains { $0.gliding != 0 } && c.probes.last?.gliding == 0, "the glide ran and settled")
    }

    /// Knob length glide (plan 2026-12-11): unmodulated BASE / SPREAD turns
    /// glide; a band change (fresh bank) and a reset still
    /// snap. Every step moves a band by more than 256 samples, so a glide
    /// is still running at the end of its block (ruling 8).
    @Test("Per-Band: unmodulated BASE / SPREAD changes glide, a band change still snaps")
    func perBandKnobTurnGlides() {
        let ui = Self.uiParams(delayType: 3)
        var blocks = (0..<100).map { _ in Block(frames: 512) }
        var p = ui
        p["dl_base"] = 80; p["dl_spread"] = 120
        blocks[0].params = .some(p)
        func set(_ i: Int, _ edit: [String: Double], reset: Bool = false) {
            for (k, v) in edit { p[k] = v }
            blocks[i].params = .some(p)
            blocks[i].reset = reset
        }
        set(10, ["dl_base": 250])
        set(30, ["dl_spread": 300])
        set(32, ["dl_base": 80])                       // back down mid-glide
        set(50, ["dl_bands": 4, "dl_base": 150])       // fresh bank
        set(70, ["dl_base": 400])
        set(71, ["dl_base": 80], reset: true)          // reset snaps
        set(85, ["dl_base": 300])                      // a new snap epoch snaps
        blocks[85].snapEpoch = 1
        let (c, _) = Self.perBandRender(blocks, label: "Per-Band knob turns")
        func slews(_ q: GDSPDelayProbe) -> [Float] { [q.slew.0, q.slew.1, q.slew.2, q.slew.3] }
        // The integer band lengths process computes (4 bands, SPREAD 300).
        func lengths(base: Float) -> [Float] {
            (0..<4).map { i in Float(Int((base + Float(300) * Float(i) / Float(3)) * Float(44100) / 1000)) }
        }
        #expect(c.probes[10].gliding != 0 && c.probes[32].gliding != 0, "knob turns glide")
        #expect(slews(c.probes[10])[0] != Float(Int(Float(250) * Float(44100) / 1000)),
                "still gliding at the end of the change block")
        #expect(c.probes[50].gliding == 0 && slews(c.probes[50]) == lengths(base: 150), "a fresh bank snaps")
        #expect(c.probes[70].gliding != 0)
        #expect(c.probes[71].gliding == 0 && slews(c.probes[71]) == lengths(base: 80), "a reset snaps")
        #expect(c.probes[85].gliding == 0 && slews(c.probes[85]) == lengths(base: 300), "a new snap epoch snaps")
        #expect(c.probes.last?.gliding == 0)
    }

    @Test("Per-Band: reset mid tail and a long tail")
    func perBandResetAndLongTail() {
        let ui = Self.uiParams(delayType: 3)
        var blocks = [Block(frames: 512, params: .some(ui))]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks += (0..<10).map { i in Block(frames: 512, reset: i == 5, silence: true) }
        blocks += (0..<10).map { _ in Block(frames: 512) }
        Self.expectUnit(type: 3, blocks, "Per-Band reset")

        var fb = ui
        fb["dl_feedback"] = 0.85
        fb["dl_tilt"] = 1.5
        fb["dl_filter"] = 18000
        let tail = D.longTail(type: 3, params: fb)
        let r = Self.expectUnit(type: 3, tail, "Per-Band long tail")
        let silentFrom = D.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        #expect(D.peakDB(r.cpp.render, from: silentFrom + 44100) > -80, "C++ tail audible")
    }


    @Test("Per-Band: at 96 kHz")
    func perBandAt96k() {
        let ui = Self.uiParams(delayType: 3) { $0.dlBands = 4 }
        var blocks = (0..<60).map { i in Block(frames: 512, mod: i > 20 && i < 40 ? [.dlBase: 0.2, .dlMix: 0.1] : [:]) }
        blocks[0].params = .some(ui)
        var t = ui
        t["dl_bands"] = 2
        blocks[45].params = .some(t)
        Self.expectUnit(type: 3, sampleRate: 96000, blocks, "Per-Band 96k")
    }

    @Test("Per-Band: a NaN in the input is flushed")
    func perBandNaNFlush() {
        var blocks = (0..<60).map { _ in Block(frames: 512) }
        blocks[0].params = .some(Self.uiParams(delayType: 3))
        blocks[10].nan = true
        // The poisoned crossovers keep writing NaN until the first band's
        // read reaches it (80 ms) and the block flush runs: finite from
        // block 20 on.
        let after = D.frameOffset(blocks, block: 20)
        let r = Self.expectUnit(type: 3, blocks, engagedFrom: after, "Per-Band NaN")
        #expect(D.finite(r.cpp.render, from: after), "finite after the flush")
        #expect(!D.finite(r.cpp.render, from: D.frameOffset(blocks, block: 10)), "the NaN reached the output")
    }

    /// The cases with no fixture (the Swift reference trapped on `Int(_:)`
    /// of the band count, or of a non-finite band length, when the
    /// fixtures were recorded).
    static func perBandUnpinned(_ key: String, _ v: Double) -> Bool {
        let bad = v.isNaN || v.isInfinite || abs(v) >= 9.2e18
        switch key {
        case "dl_bands": return bad
        case "dl_base", "dl_spread": return bad || !Float(v * 44.1).isFinite
        default: return false
        }
    }

    @Test("hostile params: Per-Band",
          arguments: ["dl_bands", "dl_base", "dl_spread", "dl_tilt", "dl_filter", "dl_feedback", "dl_mix"])
    func hostileParamsPerBand(key: String) {
        for modulated in [false, true] {
            for v in Self.hostile {
                var p = Self.uiParams(delayType: 3)
                p[key] = v
                let mod: [ModTarget: Double] = modulated ? [.dlBase: 0.2, .dlSpread: 0.3, .dlTilt: 0.1] : [:]
                var blocks = [Block(frames: 512, params: .some(p))]
                blocks += (1..<12).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
                let input = D.input(for: blocks)
                let c = D.renderCpp(type: 3, blocks, input: input)
                if Self.perBandUnpinned(key, v) {
                    #expect(D.finite(c.render), "\(key) = \(v) modulated \(modulated): C++ not finite")
                    continue
                }
                D.expectFixture(type: 3, blocks, input: input, cpp: c.render, "\(key) = \(v) modulated \(modulated)", capture: .small,
                                allow: Self.hostileAllow("PerBand", key, v, modulated))
            }
        }
    }

    @Test("Per-Band: a bank built for another sample rate is refused")
    func perBandRefusesForeignRateBank() {
        let d = gdsp_delay_create(3, 44100)!
        defer { gdsp_delay_destroy(d) }
        let foreign = gdsp_delay_bank_create(4, 48000)!
        defer { gdsp_delay_bank_destroy(foreign) }
        let own = gdsp_delay_bank_create(4, 44100)!
        defer { gdsp_delay_bank_destroy(own) }
        var p = Self.uiParams(delayType: 3)
        p["dl_bands"] = 4
        var probe = GDSPDelayProbe()
        var cp = GDSPDelayParams(type: 3, params: p, bank: foreign)
        gdsp_delay_update(d, &cp)
        gdsp_delay_probe(d, &probe)
        #expect(probe.bank != UnsafeRawPointer(foreign) && probe.bandCount == 3, "the initial bank plays")
        cp = GDSPDelayParams(type: 3, params: p, bank: own)
        gdsp_delay_update(d, &cp)
        gdsp_delay_probe(d, &probe)
        #expect(probe.bank == UnsafeRawPointer(own) && probe.bandCount == 4)
    }

    @Test("Per-Band: a unit with band changes does not allocate")
    func perBandUnitDoesNotAllocate() {
        let d = gdsp_delay_create(3, 44100)!
        defer { gdsp_delay_destroy(d) }
        let banks = [2, 4, 3].map { gdsp_delay_bank_create(Int32($0), 44100)! }
        defer { for b in banks { gdsp_delay_bank_destroy(b) } }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let (srcL, srcR) = Self.allocSource(frames: n, seed: 5)
        defer { srcL.deallocate(); srcR.deallocate() }
        let ps = UnsafeMutablePointer<GDSPDelayParams>.allocate(capacity: 3)
        defer { ps.deallocate() }
        for (i, bands) in [2.0, 4, 3].enumerated() {
            (ps + i).initialize(to: GDSPDelayParams(type: 3, params: Self.uiParams(delayType: 3) { $0.dlBands = bands },
                                                    bank: banks[i]))
        }
        let table = TrackFXRender.table([.dlMix: 0.2, .dlBase: 0.1, .dlSpread: 0.3])
        let row = table.fxRow(track: 0)
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<100 {
            if i % 10 == 0 { gdsp_delay_update(d, ps + (i / 10) % 3) }
            gdsp_delay_modulate(d, i % 2 == 0 ? row : nil)
            l.update(from: srcL, count: n)
            r.update(from: srcR, count: n)
            gdsp_delay_process(d, l, r, Int32(n))
            if i == 50 { gdsp_delay_reset(d) }
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
    }
}

// MARK: - Waveguide (Task 6)

extension DelayFixtureTests {
    /// The Waveguide preset ratios, as the pin test walks them.
    static let waveguideRatios: [[Double]] = [
        [1.0, 1.003, 0.997, 1.006], [1.0, 1.5, 2.0, 3.0],
        [1.0, 1.4142135623730951, 1.7320508075688772, 2.23606797749979], [1.0, 1.003, 1.5, 2.001],
    ]

    @Test("Waveguide: pairRoot matches its table fixture")
    func pairRootMatchesSwift() {
        var checked = 0
        var cHi: [Float] = [], cLo: [Float] = []
        for ratios in Self.waveguideRatios {
            for (a, b) in [(ratios[0], ratios[3]), (ratios[1], ratios[2])] {
                for step in 0...60 {
                    let z = 1.0 + Double(step) * 0.05
                    let c = gdsp_delay_waveguide_pair_root(z, a, b)
                    cHi.append(Float(c)); cLo.append(Float(c - Double(Float(c))))
                    checked += 1
                }
            }
        }
        #expect(checked == 4 * 2 * 61)
        // The table as a `.whole` fixture: the Double as its Float and the
        // residual (`l` / `r`), pinned exactly by the hash here.
        var sched = FixtureSchedule()
        sched.block(frames: cHi.count, adopts: "pairRoot over the preset ratios, z 1...4 by 0.05")
        Fixture.expect("delay", "pairRootMatchesSwift/table", l: cHi, r: cLo,
                       made: sched.made(unit: "table", type: 5, sampleRate: 0, input: ([], [])),
                       capture: .whole)
        // Equal ratios short-circuit to 0.5.
        #expect(gdsp_delay_waveguide_pair_root(2, 1.5, 1.5) == 0.5)
    }

    /// The BBD clock LFO's portable sine at the delay's own arguments (left
    /// at the phase, right a quarter ahead). The BBD renders do not pin it:
    /// the LFO enters as `fClock * (1 + lfo)` and no clock tick moved in
    /// any fixture when the sine's last bit changed, so this table (exact
    /// hash) is what turns red if the site moves.
    @Test("BBD: the clock LFO sine matches its table fixture")
    func bbdLfoSinPinned() {
        var ls: [Float] = [], rs: [Float] = []
        defer {
            TrackFXRender.expectTable("delay", "bbdLfoSinPinned/table", cpp: ls, cppRight: rs,
                                      description: "phase 0...1 by 1/200000, then 100000 stepped phases at 0.5 / 44100 and at 10 / 48000",
                                      type: 2, capture: .standard)
        }
        for i in 0...200_000 {
            let phase = Float(i) / 200_000
            ls.append(gdsp_delay_bbd_lfo_sin(phase, 0))
            rs.append(gdsp_delay_bbd_lfo_sin(phase, 1))
        }
        // Phases as process steps them: += rate / sampleRate from 0, wrapped.
        for (rate, sr) in [(Float(0.5), Float(44100)), (Float(10), Float(48000))] {
            var phase: Float = 0
            for _ in 0..<100_000 {
                phase += rate / sr
                if phase >= 1 { phase -= 1 }
                ls.append(gdsp_delay_bbd_lfo_sin(phase, 0))
                rs.append(gdsp_delay_bbd_lfo_sin(phase, 1))
            }
        }
    }

    /// The Waveguide case grid for one preset: freq x loss x impedance x drive.
    static func waveguideCases(preset: Int) -> [(String, [String: Double])] {
        var cases: [(String, [String: Double])] = []
        for freq in [40.0, 440, 2000] {
            for loss in [0.8, 0.9999] {
                for imp in [1.0, 4] {
                    for drive in [0.5, 3] {
                        let p = uiParams(delayType: 5) {
                            $0.dlPreset = Double(preset)
                            $0.dlFreq = freq
                            $0.dlLoss = loss
                            $0.dlImpedance = imp
                            $0.dlDrive = drive
                        }
                        cases.append(("preset \(preset) freq \(freq) loss \(loss) imp \(imp) drive \(drive)", p))
                    }
                }
            }
        }
        return cases
    }

    @Test("Waveguide: every preset across freq, loss, impedance and drive", arguments: 0..<4)
    func waveguideEveryPreset(preset: Int) {
        let cases = Self.waveguideCases(preset: preset)
        #expect(cases.count == 24)
        for (label, p) in cases {
            #expect(p["dl_preset"] == Double(preset) && p["dl_impedance"] != nil, "\(label): the UI dict carries the knobs")
            let (blocks, wetFrom) = Self.settled(p, blocks: 30)
            Self.expectUnit(type: 5, blocks, engagedFrom: wetFrom, "Waveguide \(label)")
        }
    }

    @Test("Waveguide: defaults, empty and nil params")
    func waveguideDefaults() {
        for (label, p) in [("ui", Self.uiParams(delayType: 5)), ("empty", [:]), ("nil", nil)] as [(String, [String: Double]?)] {
            let (blocks, wetFrom) = Self.settled(p)
            Self.expectUnit(type: 5, blocks, engagedFrom: wetFrom, "Waveguide \(label)")
        }
    }

    @Test("Waveguide: preset and freq changes by adoption mid tail chirp without a clear")
    func waveguidePresetAndFreqChange() {
        let ui = Self.uiParams(delayType: 5) { $0.dlLoss = 0.99 }
        var blocks = (0..<80).map { i in Block(frames: 512, silence: i >= 10) }
        blocks[0].params = .some(ui)
        for (i, key, v) in [(15, "dl_preset", 2.0), (25, "dl_freq", 220), (35, "dl_preset", 0),
                            (45, "dl_freq", 1200), (55, "dl_impedance", 3.5), (56, "dl_preset", 3)] {
            var p = blocks[..<i].reversed().compactMap { b -> [String: Double]? in
                if case .some(let d) = b.params { return d } else { return nil }
            }.first ?? ui
            p[key] = v
            blocks[i].params = .some(p)
        }
        let r = Self.expectUnit(type: 5, blocks, "Waveguide preset / freq change")
        // The changes glide (knob length glide): not snapped.
        #expect(r.cpp.probes[15...].contains { $0.gliding != 0 }, "a knob change glides")
        // No clear: the tail still rings after the last change.
        #expect(D.peakDB(r.cpp.render, from: D.frameOffset(blocks, block: 60)) > -80)
    }

    /// Knob length glide (plan 2026-12-11): unmodulated FREQ / IMPED /
    /// preset changes glide; a reset snaps. The FREQ step starts
    /// at 80 Hz so line 0 moves 356 samples (80 -> 45 Hz) and is still
    /// gliding at the end of its block (ruling 8); IMPED and preset move the
    /// lines by far less (at most 2205 samples long, the lines are short),
    /// so those are checked by the per-block `gliding` flag.
    @Test("Waveguide: unmodulated FREQ / IMPED / preset changes glide")
    func waveguideKnobTurnGlides() {
        var p = Self.uiParams(delayType: 5)
        p["dl_freq"] = 80; p["dl_impedance"] = 2; p["dl_preset"] = 1
        var blocks = (0..<60).map { _ in Block(frames: 512) }
        blocks[0].params = .some(p)
        // FREQ back up at 39 (still gliding at 40), then a new FREQ with a
        // reset at 40: the reset snaps over a running glide.
        for (i, key, v) in [(10, "dl_freq", 45.0), (20, "dl_impedance", 3.5), (22, "dl_preset", 2),
                            (39, "dl_freq", 80), (40, "dl_freq", 60), (50, "dl_freq", 100)] {
            p[key] = v
            blocks[i].params = .some(p)
        }
        blocks[40].reset = true
        blocks[50].snapEpoch = 1  // a new snap epoch snaps
        let input = D.input(for: blocks)
        let c = D.renderCpp(type: 5, blocks, input: input)
        D.expectFixture(type: 5, blocks, input: input, cpp: c.render, "Waveguide knob turns")
        #expect(D.engaged(c.render, input))
        func four(_ t: (Float, Float, Float, Float)) -> [Float] { [t.0, t.1, t.2, t.3] }
        let slews = c.probes.map { four($0.slew) }
        #expect(c.probes[10].gliding != 0 && c.probes[20].gliding != 0 && c.probes[22].gliding != 0,
                "knob turns glide")
        let before = slews[9][0], mid = slews[10][0], settled = slews[19][0]
        #expect(before < mid && mid < settled, "line 0 still gliding at the end of block 10: \(before) \(mid) \(settled)")
        #expect(c.probes[39].gliding != 0 && slews[39][0] > slews[38][0] - 400 && slews[39][0] < slews[38][0],
                "FREQ 45 -> 80 still gliding at the end of block 39")
        // The reset snaps onto the targets over that glide: no glide, the
        // slews where the settled end lands.
        #expect(c.probes[40].gliding == 0 && slews[40] == slews[49], "a reset snaps")
        #expect(c.probes[50].gliding == 0 && slews[50] == slews[59] && slews[50] != slews[49],
                "a new snap epoch snaps")
        #expect(c.probes.last?.gliding == 0)
    }

    static func waveguideMod(_ i: Int) -> [ModTarget: Double] {
        let x = Double(i)
        // Freq / impedance offsets end at block 45 so the glides settle; MIX at 40.
        return [.dlMix: i < 40 ? 0.3 * sin(x * 0.7) : 0,
                .dlFreq: i < 45 ? 0.2 * sin(x * 0.25) : 0,
                .dlImpedance: i < 35 ? 0.3 * cos(x * 0.3) : 0,
                .dlLoss: 0.2 * sin(x * 0.4), .dlDrive: 0.3 * cos(x * 0.45)]
    }

    @Test("Waveguide: modulation with slews, line gains and decay per block", arguments: [0, 1, 2, 3])
    func waveguideModulation(preset: Int) {
        let params = Self.uiParams(delayType: 5) { $0.dlPreset = Double(preset) }
        var blocks = (0..<90).map { Block(frames: 512, mod: Self.waveguideMod($0)) }
        blocks[0].params = .some(params)
        let input = D.input(for: blocks)
        let c = D.renderCpp(type: 5, blocks, input: input)
        D.expectFixture(type: 5, blocks, input: input, cpp: c.render, "Waveguide modulation preset \(preset)")
        #expect(D.engaged(c.render, input))
        #expect(c.probes.contains { $0.gliding != 0 } && c.probes.last?.gliding == 0, "the glide ran and settled")
    }

    @Test("Waveguide: reset mid tail and a 10 s tail")
    func waveguideResetAndLongTail() {
        let ui = Self.uiParams(delayType: 5)
        var blocks = [Block(frames: 512, params: .some(ui))]
        blocks += (1..<20).map { _ in Block(frames: 512) }
        blocks += (0..<10).map { i in Block(frames: 512, reset: i == 5, silence: true) }
        blocks += (0..<10).map { _ in Block(frames: 512) }
        Self.expectUnit(type: 5, blocks, "Waveguide reset")

        var long = ui
        long["dl_loss"] = 0.9999
        let tail = D.longTail(type: 5, params: long, seconds: 20)
        let r = Self.expectUnit(type: 5, tail, "Waveguide long tail")
        let silentFrom = D.frameOffset(tail, block: tail.firstIndex { $0.silence } ?? 0)
        #expect(D.peakDB(r.cpp.render, from: silentFrom + 44100) > -80, "C++ tail audible")
    }


    @Test("Waveguide: at 96 kHz")
    func waveguideAt96k() {
        let ui = Self.uiParams(delayType: 5) { $0.dlFreq = 60 }
        var blocks = (0..<60).map { i in Block(frames: 512, mod: i > 20 && i < 40 ? [.dlFreq: 0.2, .dlMix: 0.1] : [:]) }
        blocks[0].params = .some(ui)
        var t = ui
        t["dl_freq"] = 30_000
        blocks[45].params = .some(t)
        Self.expectUnit(type: 5, sampleRate: 96000, blocks, "Waveguide 96k")
    }

    @Test("Waveguide: a NaN in the input is flushed")
    func waveguideNaNFlush() {
        var blocks = (0..<40).map { _ in Block(frames: 512) }
        blocks[0].params = .some(Self.uiParams(delayType: 5))
        blocks[10].nan = true
        let r = Self.expectUnit(type: 5, blocks, engagedFrom: D.frameOffset(blocks, block: 11), "Waveguide NaN")
        let after = D.frameOffset(blocks, block: 11)
        #expect(D.finite(r.cpp.render, from: after), "finite after the NaN block")
        #expect(!D.finite(r.cpp.render, from: D.frameOffset(blocks, block: 10)), "the NaN reached the output")
    }

    /// The cases with no fixture (the Swift reference trapped on `Int(_:)`
    /// of the preset when the fixtures were recorded).
    static func waveguideUnpinned(_ key: String, _ v: Double) -> Bool {
        key == "dl_preset" && (v.isNaN || v.isInfinite || abs(v) >= 9.2e18)
    }

    @Test("hostile params: Waveguide",
          arguments: ["dl_freq", "dl_preset", "dl_loss", "dl_impedance", "dl_drive", "dl_mix"])
    func hostileParamsWaveguide(key: String) {
        for modulated in [false, true] {
            for v in Self.hostile {
                var p = Self.uiParams(delayType: 5)
                p[key] = v
                let mod: [ModTarget: Double] = modulated ? [.dlFreq: 0.2, .dlImpedance: 0.3, .dlLoss: 0.1] : [:]
                var blocks = [Block(frames: 512, params: .some(p))]
                blocks += (1..<12).map { i in Block(frames: 512, mod: i % 3 == 0 ? [:] : mod) }
                let input = D.input(for: blocks)
                let c = D.renderCpp(type: 5, blocks, input: input)
                if Self.waveguideUnpinned(key, v) {
                    #expect(D.finite(c.render), "\(key) = \(v) modulated \(modulated): C++ not finite")
                    continue
                }
                D.expectFixture(type: 5, blocks, input: input, cpp: c.render, "\(key) = \(v) modulated \(modulated)", capture: .small,
                                allow: Self.hostileAllow("Waveguide", key, v, modulated))
            }
        }
    }

    @Test("Waveguide: the C++ longest delay stays defined for a hostile freq")
    func waveguideLongestHostile() {
        for v in Self.hostile {
            let d = gdsp_delay_create(5, 44100)!
            defer { gdsp_delay_destroy(d) }
            var cp = GDSPDelayParams(type: 5, params: ["dl_freq": v])
            gdsp_delay_update(d, &cp)
            #expect(gdsp_delay_longest_samples(d, 44100) >= 0, "dl_freq \(v)")
        }
    }

    @Test("BBD and Waveguide units do not allocate", arguments: [2, 5])
    func unitsDoNotAllocate(type: Int) {
        let d = gdsp_delay_create(Int32(type), 44100)!
        defer { gdsp_delay_destroy(d) }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let (srcL, srcR) = Self.allocSource(frames: n, seed: 7)
        defer { srcL.deallocate(); srcR.deallocate() }
        let p = UnsafeMutablePointer<GDSPDelayParams>.allocate(capacity: 1)
        defer { p.deallocate() }
        p.initialize(to: GDSPDelayParams(type: type, params: Self.uiParams(delayType: type)))
        let table = TrackFXRender.table([.dlMix: 0.2, .dlTime: 0.1, .dlFreq: 0.3, .dlImpedance: 0.2,
                                           .dlLfoDepth: 0.2])
        let row = table.fxRow(track: 0)
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<100 {
            if i % 10 == 0 { gdsp_delay_update(d, p) }
            gdsp_delay_modulate(d, i % 2 == 0 ? row : nil)
            l.update(from: srcL, count: n)
            r.update(from: srcR, count: n)
            gdsp_delay_process(d, l, r, Int32(n))
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
    }

    /// Block sizes other than 512 (the MIX ramp, glides and per-block
    /// slews see each block size): every size alone and a mixed run, with
    /// modulation and a param change mid-run.
    @Test("BBD, Per-Band and Waveguide at block sizes 1, 64, 221 and 4096", arguments: [2, 3, 5])
    func otherBlockSizes(type: Int) {
        let p = Self.uiParams(delayType: type) {
            $0.dlFeedback = 0.7
            if type == 3 { $0.dlBands = 4 }
            if type == 2 { $0.dlLfoDepth = 0.4; $0.dlLfoRate = 2 }
        }
        var changed = p
        changed["dl_mix"] = 0.8
        if type == 3 { changed["dl_bands"] = 2 }
        if type == 5 { changed["dl_freq"] = 220 }
        if type == 2 { changed["dl_chip"] = 2 }
        let mod: [ModTarget: Double] = [.dlMix: 0.2, .dlTime: 0.1, .dlFeedback: -0.1, .dlBase: 0.15,
                                        .dlSpread: 0.1, .dlFreq: 0.2, .dlImpedance: 0.2, .dlLfoDepth: 0.2]
        let runs: [(String, [Int])] = [
            ("1", Array(repeating: 1, count: 3000)),
            ("64", Array(repeating: 64, count: 240)),
            ("221", Array(repeating: 221, count: 80)),
            ("4096", Array(repeating: 4096, count: 8)),
            ("mixed", (0..<60).map { [1, 64, 221, 4096][$0 % 4] }),
        ]
        for (label, sizes) in runs {
            let n = sizes.count
            var blocks = sizes.enumerated().map { i, f in
                Block(frames: f, mod: i > n / 5 && i < n / 2 ? mod : [:])
            }
            blocks[0].params = .some(p)
            blocks[n / 3].params = .some(changed)
            Self.expectUnit(type: type, blocks, "type \(type) blocks \(label)")
        }
    }

    /// Pre-built input for the allocation tests: allocated and filled
    /// before the malloc counter starts, copied into the work buffers
    /// before every counted block (the copy allocates nothing).
    static func allocSource(frames n: Int, seed: UInt64)
        -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) {
        let input = TrackFXRender.input(frames: n, seed: seed)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        for i in 0..<n { l[i] = input.l[i]; r[i] = input.r[i] }
        return (l, r)
    }
}

// The longest-delay pins: each type's `gdsp_delay_longest_samples` for 20
// seeded parameter sets, pinned to the values the Swift reference gave
// (C++ equalled Swift bit for bit until the reference was dropped; ruling 48).
extension DelayFixtureTests {
    static func longest(type: Int32, seed: UInt64, _ make: (Int, () -> Double) -> [String: Double]) -> [Int] {
        var rng = SplitMix64(seed: seed)
        func u() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        var out: [Int] = []
        for i in 0..<20 {
            let p = make(i, u)
            let d = gdsp_delay_create(type, 44100)!
            defer { gdsp_delay_destroy(d) }
            var cp = GDSPDelayParams(type: Int(type), params: p)
            gdsp_delay_update(d, &cp)
            out.append(Int(gdsp_delay_longest_samples(d, 44100)))
        }
        return out
    }

    @Test("Pitch: longest delay pinned")
    func pitchLongest() {
        let got = Self.longest(type: 4, seed: 44) { _, u in
            ["dl_time": 10 + u() * 1990, "dl_shift": (u() * 48 - 24).rounded(), "dl_grain": 20 + u() * 100, "dl_mix": 0.5]
        }
        #expect(got == Self.pitchLongestPin)
    }

    @Test("Euclidean: longest delay pinned")
    func euclidLongest() {
        let got = Self.longest(type: 1, seed: 45) { i, u in
            var p = Self.uiParams(delayType: 1)
            p["dl_time"] = i == 0 ? 2000 : 10 + u() * 240
            p["dl_steps"] = (4 + u() * 28).rounded()
            p["dl_taps"] = (1 + u() * 15).rounded()
            return p
        }
        #expect(got == Self.euclidLongestPin)
    }

    @Test("BBD: longest delay pinned")
    func bbdLongest() {
        let got = Self.longest(type: 2, seed: 46) { i, u in
            var p = Self.uiParams(delayType: 2)
            p["dl_time"] = i == 0 ? 0.5 : 10 + u() * 1355
            return p
        }
        #expect(got == Self.bbdLongestPin)
    }

    @Test("Per-Band: longest delay pinned")
    func perBandLongest() {
        let got = Self.longest(type: 3, seed: 47) { _, u in
            var p = Self.uiParams(delayType: 3)
            p["dl_base"] = 10 + u() * 990
            p["dl_spread"] = u() * 500
            return p
        }
        #expect(got == Self.perBandLongestPin)
    }

    @Test("Waveguide: longest delay pinned")
    func waveguideLongest() {
        let got = Self.longest(type: 5, seed: 48) { i, u in
            var p = Self.uiParams(delayType: 5)
            p["dl_freq"] = i == 0 ? 5 : 40 + u() * 1960
            return p
        }
        #expect(got == Self.waveguideLongestPin)
    }

    static let pitchLongestPin: [Int] = [
        87265, 69910, 80480, 88584, 48010, 17106, 46400, 84503, 13564, 16206,
        67073, 3750, 27921, 40464, 23299, 23840, 87355, 64784, 54072, 20638,
    ]
    static let euclidLongestPin: [Int] = [
        352780, 169764, 106560, 15048, 40770, 51220, 44744, 76548, 42520, 147342,
        61684, 75021, 153600, 65196, 165965, 22428, 131491, 19532, 175491, 118740,
    ]
    static let bbdLongestPin: [Int] = [
        44, 44074, 11040, 46427, 10773, 5949, 26976, 33436, 31425, 12504,
        6308, 52856, 37478, 38865, 1514, 51254, 37621, 50980, 48828, 56423,
    ]
    static let perBandLongestPin: [Int] = [
        27916, 17441, 13983, 23013, 37239, 41723, 37959, 20260, 19294, 32761,
        32524, 40618, 24577, 51540, 6924, 23463, 24235, 39478, 18704, 55628,
    ]
    static let waveguideLongestPin: [Int] = [
        2205, 621, 32, 40, 49, 84, 205, 35, 42, 97,
        112, 66, 48, 81, 23, 47, 45, 25, 42, 80,
    ]
}
