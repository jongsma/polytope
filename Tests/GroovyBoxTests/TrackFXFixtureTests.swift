import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ track-FX lane (`gdsp_fx_*`) against its stored `trackfx`
/// fixtures (post-migration clean-up A): exact on the recording platform,
/// within -120 dB elsewhere.
@Suite("Track FX fixtures")
struct TrackFXFixtureTests {
    typealias F = TrackFXRender
    typealias Block = TrackFXRender.Block

    static let chainTargets: [ModTarget] = [.filterFreq, .filterRes, .crushRate, .crushBits,
                                            .stutterLen, .filterDrive, .filterBass]
    static let step120 = 5513

    /// Renders `blocks` through the C++ lane, checks the render against its
    /// fixture (and, when `audible`, that the lane changed the signal) and
    /// returns it.
    @discardableResult
    static func expectLane(lane: Int, _ blocks: [Block], audible: Bool = true,
                           _ label: String, capture: FixtureCapture = .standard,
                           allow: FixtureAllow? = nil, function: String = #function,
                           sourceLocation: SourceLocation = #_sourceLocation) -> TrackFXRender.Render {
        let input = F.input(for: blocks)
        let c = F.renderCpp(lane: lane, blocks, input: input)
        Self.expectFixture(lane: lane, blocks, input: input, cpp: c, label, capture: capture,
                           allow: allow, function: function, sourceLocation: sourceLocation)
        if audible {
            #expect(F.differsFromInput(c, input), "\(label) lane \(lane): the lane did nothing",
                    sourceLocation: sourceLocation)
        }
        return c
    }

    /// The C++ render against its `trackfx` fixture (post-migration
    /// clean-up A).
    static func expectFixture(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float]),
                              cpp c: TrackFXRender.Render, _ label: String,
                              capture: FixtureCapture = .standard, allow: FixtureAllow? = nil,
                              function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        Fixture.expect("trackfx", F.fixtureKey(function, "\(label)/lane\(lane)"), l: c.l, r: c.r,
                       made: F.made(unit: "trackfx-lane", type: lane, sampleRate: F.sr, blocks: blocks, input: input,
                                    notes: label),
                       capture: capture, input: input, allow: allow,
                       sourceLocation: sourceLocation)
    }

    // MARK: fixture proofs (rulings 17 and 24)

    /// The proof case: crush 4 / 8 on lane 0, 20 blocks.
    static func proofCase() -> (key: String, blocks: [Block], input: (l: [Float], r: [Float]), cpp: TrackFXRender.Render) {
        var blocks = [Block(frames: 512, stepSamples: step120, controls: crush(rate: 4, bits: 8))]
        blocks += (1..<20).map { _ in Block(frames: 512, stepSamples: step120) }
        let input = F.input(for: blocks)
        return ("crushDefaultsAndExtremes/crush 4 / 8/lane0", blocks, input, F.renderCpp(lane: 0, blocks, input: input))
    }

    @Test("trackfx fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func trackfxPerturbationProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofCase()
        FixtureProof.perturbation("trackfx", p.key, l: p.cpp.l, r: p.cpp.r,
                                  made: F.made(unit: "trackfx-lane", type: 0, sampleRate: F.sr, blocks: p.blocks,
                                               input: p.input))
    }

    @Test("trackfx fixtures: one changed sample outside the capture fails here")
    func trackfxSingleSampleProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofCase()
        FixtureProof.singleSample("trackfx", p.key, l: p.cpp.l, r: p.cpp.r,
                                  made: F.made(unit: "trackfx-lane", type: 0, sampleRate: F.sr, blocks: p.blocks,
                                               input: p.input))
    }

    // MARK: knob table

    @Test("knob table matches ModTarget")
    func knobTableMatchesModTarget() throws {
        for target in Self.chainTargets {
            var lo = 0.0, hi = 0.0, curve = 0.0
            var stepped: Int32 = -1
            #expect(gdsp_fx_knob(Int32(target.index), &lo, &hi, &curve, &stepped) == 1, "\(target)")
            let k = try #require(target.knob())
            #expect(lo.bitPattern == k.range.lowerBound.bitPattern, "\(target) lo")
            #expect(hi.bitPattern == k.range.upperBound.bitPattern, "\(target) hi")
            #expect(curve.bitPattern == k.curve.bitPattern, "\(target) curve")
            #expect((stepped == 1) == (target.behaviour == .stepped), "\(target) stepped")
        }
        var lo = 0.0, hi = 0.0, curve = 0.0
        var stepped: Int32 = 0
        #expect(gdsp_fx_knob(Int32(ModTarget.dlMix.index), &lo, &hi, &curve, &stepped) == 0)
        #expect(gdsp_fx_knob(-1, &lo, &hi, &curve, &stepped) == 0)
        #expect(gdsp_fx_knob(Int32(ModTarget.count), &lo, &hi, &curve, &stepped) == 0)
        #expect(Int(GDSP_MODTARGET_CRUSH_RATE) == ModTarget.crushRate.index)
        #expect(Int(GDSP_MODTARGET_CRUSH_BITS) == ModTarget.crushBits.index)
        #expect(Int(GDSP_MODTARGET_STUTTER_LEN) == ModTarget.stutterLen.index)
        #expect(Int(GDSP_MODTARGET_COUNT) == ModTarget.count)
    }

    @Test("modulated matches ModTarget.modulated bit for bit")
    func modulatedMatchesSwiftBitForBit() throws {
        var offsets = stride(from: -150, through: 150, by: 1).map { Double($0) / 100 }
        offsets += [0, 1e-9, -1e-9]
        for target in Self.chainTargets {
            let k = try #require(target.knob())
            let lo = k.range.lowerBound, hi = k.range.upperBound
            var bases = [lo, hi, (lo + hi) / 2, lo - 1, hi + 1]
            if target == .filterFreq { bases += [20, 1000, 20000] }
            var mismatches = 0
            for base in bases {
                for off in offsets {
                    let c = gdsp_fx_modulated(Int32(target.index), base, off)
                    let s = target.modulated(base, by: off)
                    if c.bitPattern != s.bitPattern {
                        mismatches += 1
                        if mismatches <= 3 {
                            Issue.record("\(target) base \(base) offset \(off): C++ \(c) Swift \(s)")
                        }
                    }
                }
            }
            #expect(mismatches == 0, "\(target): \(mismatches) mismatches")
        }
        // An unknown target leaves the base alone.
        #expect(gdsp_fx_modulated(Int32(ModTarget.dlMix.index), 0.3, 0.5) == 0.3)
    }

    // MARK: filter targets

    static func expectTargets(_ c: FXControls, _ mod: [ModTarget: Double]?, _ label: String,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        var state = FXState()
        state.applyControls(c)
        let table = F.table(mod ?? [:])
        let swiftMod: FXModulation? = mod == nil ? nil : table.modulation(track: 0)
        let sp = FXProcessor.filterParams(state: state, modulation: swiftMod)
        let sn = FXProcessor.filterNorms(state: state, modulation: swiftMod)
        var cc = F.cControls(c)
        var cp = GDSPFilterParams()
        var cn = [Float](repeating: -99, count: 4)
        cn.withUnsafeMutableBufferPointer { np in
            gdsp_fx_filter_targets(&cc, mod == nil ? nil : table.fxRow(track: 0), &cp, np.baseAddress)
        }
        func same(_ a: Float, _ b: Float) -> Bool { a.bitPattern == b.bitPattern || (a.isNaN && b.isNaN) }
        let ok = cp.on == sp.on && cp.model == sp.model && cp.type == sp.type
            && same(cp.cutoffHz, sp.cutoffHz) && same(cp.res, sp.res) && same(cp.drive, sp.drive)
            && cp.slope == sp.slope && same(cp.bass, sp.bass) && cp.voice == sp.voice
            && same(cn[0], sn.0) && same(cn[1], sn.1) && same(cn[2], sn.2) && same(cn[3], sn.3)
        #expect(ok, "\(label): C++ \(cp) \(cn) Swift \(sp) \(sn)", sourceLocation: sourceLocation)
    }

    @Test("filter targets match FXProcessor.filterParams and filterNorms")
    func filterTargetsMatchSwift() {
        var rng = SplitMix64(seed: 0xF17E)
        func unit() -> Double { Double(rng.next() >> 11) / Double(1 << 53) }
        for i in 0..<500 {
            let c = F.controls { s in
                s.filterOn = i % 3 != 0
                s.filterType = i % 4
                s.filterModel = (i / 4) % 3
                s.filterSlope = (i / 12) % 2
                s.filterVoice = (i / 24) % 2
                s.filterFreq = Float(20 * pow(1000, unit()))
                s.filterRes = Float(0.5 + 19.5 * unit())
                s.filterDrive = Float(unit())
                s.filterBass = Float(unit())
            }
            let mod: [ModTarget: Double] = [.filterFreq: unit() * 2 - 1, .filterRes: unit() * 2 - 1,
                                            .filterDrive: unit() * 2 - 1, .filterBass: unit() * 2 - 1]
            Self.expectTargets(c, mod, "random \(i)")
            Self.expectTargets(c, [:], "random \(i) zero row")
            Self.expectTargets(c, nil, "random \(i) nil row")
        }
        // Hostile bases (Review Focus).
        let hostile: [Float] = [.nan, .infinity, -.infinity, 0, -3]
        let paths: [WritableKeyPath<FXState, Float>] = [\.filterFreq, \.filterRes, \.filterDrive, \.filterBass]
        for path in paths {
            for v in hostile {
                let c = F.controls { s in s.filterOn = true; s[keyPath: path] = v }
                Self.expectTargets(c, nil, "\(path) = \(v) nil")
                Self.expectTargets(c, [.filterFreq: 0.3, .filterRes: -0.2, .filterDrive: 0.1, .filterBass: -0.4],
                                   "\(path) = \(v) offsets")
            }
        }
    }

    // MARK: crush

    static func crush(rate: Int, bits: Int, on: Bool = true) -> FXControls {
        F.controls { s in s.crushOn = on; s.crushRate = rate; s.crushBits = bits }
    }

    @Test("crush defaults and extremes", arguments: [(1, 16), (1, 1), (44, 16), (44, 1), (4, 8), (3, 5)])
    func crushDefaultsAndExtremes(rate: Int, bits: Int) {
        for lane in [0, F.masterLane] {
            var blocks = [Block(frames: 512, stepSamples: Self.step120, controls: Self.crush(rate: rate, bits: bits))]
            blocks += (1..<20).map { _ in Block(frames: 512, stepSamples: Self.step120) }
            Self.expectLane(lane: lane, blocks, "crush \(rate) / \(bits)")
        }
    }

    @Test("crush bypass and setting changes")
    func crushBypassAndSettingChanges() {
        let sizes = [1, 37, 512, 4096]
        var blocks: [Block] = []
        func add(_ n: Int, _ c: FXControls? = nil) {
            for i in 0..<n {
                blocks.append(Block(frames: sizes[blocks.count % sizes.count], stepSamples: Self.step120,
                                    controls: i == 0 ? c : nil))
            }
        }
        add(3, Self.crush(rate: 44, bits: 16))
        add(2, Self.crush(rate: 44, bits: 16, on: false))  // counter and hold kept
        add(1, Self.crush(rate: 44, bits: 16))
        // A 37-frame block leaves the counter past 2, then RATE drops to 2.
        blocks.append(Block(frames: 37, stepSamples: Self.step120))
        add(2, Self.crush(rate: 2, bits: 16))
        add(2, Self.crush(rate: 2, bits: 3))
        add(2, Self.crush(rate: 2, bits: 12))
        for lane in [0, F.masterLane] {
            Self.expectLane(lane: lane, blocks, "crush changes")
        }
    }

    @Test("crush modulation")
    func crushModulation() {
        let offsets: [Double] = [-1, -0.3, 0, 0.25, 1]
        for (rate, bits) in [(1, 1), (1, 16), (44, 1), (44, 16)] {
            var blocks: [Block] = []
            for i in 0..<25 {
                let mod: [ModTarget: Double] = [.crushRate: offsets[i % 5], .crushBits: offsets[(i / 5) % 5]]
                blocks.append(Block(frames: 300, stepSamples: Self.step120,
                                    controls: i == 0 ? Self.crush(rate: rate, bits: bits) : nil, mod: mod))
            }
            Self.expectLane(lane: 0, blocks, "crush mod \(rate) / \(bits)")
        }
    }

    @Test("the frame runs the filter, then crush")
    func frameRunsFilterThenCrush() {
        let setups: [(String, FXControls)] = [
            ("SVF LP 800", F.controls { s in
                s.filterOn = true; s.filterFreq = 800; s.crushOn = true; s.crushRate = 4; s.crushBits = 8 }),
            ("ladder 24 res 12 drive 0.3", F.controls { s in
                s.filterOn = true; s.filterModel = 1; s.filterSlope = 1; s.filterRes = 12; s.filterDrive = 0.3
                s.crushOn = true; s.crushRate = 4; s.crushBits = 8 }),
            ("scream DIODE", F.controls { s in
                s.filterOn = true; s.filterModel = 2; s.filterVoice = 1; s.filterFreq = 2000
                s.crushOn = true; s.crushRate = 4; s.crushBits = 8 }),
        ]
        for (label, c) in setups {
            for lane in [2, F.masterLane] {
                let blocks = (0..<16).map { i in
                    Block(frames: 512, stepSamples: Self.step120, controls: i == 0 ? c : nil,
                          mod: [.filterFreq: sin(Double(i)) * 0.4, .filterRes: cos(Double(i)) * 0.3])
                }
                Self.expectLane(lane: lane, blocks, label)
            }
        }
    }

    @Test("hostile crush controls stay finite and match their fixtures where defined")
    func hostileControls() {
        for bits in [0, 30, 40, -3] {
            for rate in [0, -5, 1, 3] {
                let blocks = (0..<6).map { i in
                    Block(frames: 512, stepSamples: Self.step120,
                          controls: i == 0 ? Self.crush(rate: rate, bits: bits) : nil)
                }
                let input = F.input(for: blocks)
                let c = F.renderCpp(lane: 0, blocks, input: input)
                #expect((c.l + c.r).allSatisfy { $0.isFinite }, "bits \(bits) rate \(rate): not finite")
                if (0...30).contains(bits) {
                    Self.expectFixture(lane: 0, blocks, input: input, cpp: c,
                                       "bits \(bits) rate \(rate)", capture: .small,
                                       allow: bits == 30 && rate <= 1
                                           ? .equalsInput("crush at 30 bits and RATE <= 1 is a no-op") : nil)
                }
            }
        }
    }

    @Test("process_lane does not allocate")
    func processLaneDoesNotAllocate() {
        let fx = gdsp_fx_create(Int32(F.sr))!
        defer { gdsp_fx_destroy(fx) }
        var c = F.cControls(F.controls { s in
            s.filterOn = true; s.filterModel = 1; s.crushOn = true; s.crushRate = 3; s.crushBits = 6
            s.stutterOn = true; s.stutterLen = 1 })
        gdsp_fx_adopt_controls(fx, 0, &c)
        let table = F.table([.filterFreq: 0.2, .crushRate: 0.1, .stutterLen: 0.3])
        let row = table.fxRow(track: 0)
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let input = F.input(frames: n, seed: 7)
        let block = UnsafeMutablePointer<GDSPFXBlock>.allocate(capacity: 1)
        defer { block.deallocate() }
        block.initialize(to: GDSPFXBlock(frames: Int32(n), stepSamples: 2000, modRow: row, voices: nil))
        for i in 0..<n { l[i] = input.l[i]; r[i] = input.r[i] }
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for _ in 0..<50 {
            gdsp_fx_process_lane(fx, 0, l, r, block)
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
    }

    // MARK: stutter

    static func stut(len: Int, on: Bool = true) -> FXControls {
        F.controls { s in s.stutterOn = on; s.stutterLen = len }
    }

    /// `count` blocks of `frames`, the first adopting `first`.
    static func blocks(_ count: Int, frames: Int = 512, step: Int = step120, first: FXControls? = nil,
                       mod: [ModTarget: Double] = [:]) -> [Block] {
        (0..<count).map { i in Block(frames: frames, stepSamples: step, controls: i == 0 ? first : nil, mod: mod) }
    }

    @Test("stutter defaults and extremes", arguments: [1, 4, 16], [5513, 2756, 11025])
    func stutterDefaultsAndExtremes(len: Int, step: Int) {
        // At least 60 blocks, and long enough to capture and play the loop
        // back once (so the render is audibly stuttered).
        let count = max(60, (2 * min(step * len, Const.maxStutterSamples) + 1023) / 512)
        for lane in [0, F.masterLane] {
            Self.expectLane(lane: lane, Self.blocks(count, step: step, first: Self.stut(len: len)),
                            "stutter LEN \(len) step \(step)")
        }
    }

    @Test("stutter capture starts and ends mid-block")
    func stutterCaptureBoundaries() {
        // LEN 3 at 5513: a 16 539-sample loop, not a multiple of any block.
        let sizes = [1, 37, 500, 4096, 5000]
        var blocks: [Block] = []
        for i in 0..<40 {
            blocks.append(Block(frames: sizes[i % sizes.count], stepSamples: Self.step120,
                                controls: i == 0 ? Self.stut(len: 3) : nil))
        }
        Self.expectLane(lane: 0, blocks, "capture boundaries")
        Self.expectLane(lane: F.masterLane, blocks, "capture boundaries")
    }

    @Test("stutter short-loop crossfade")
    func stutterShortLoopCrossfade() {
        for step in [10, 100] {
            Self.expectLane(lane: 0, Self.blocks(20, step: step, first: Self.stut(len: 1)),
                            "short loop step \(step)")
        }
    }

    @Test("stutter clamps the loop at the buffer capacity")
    func stutterClampsAtCapacity() {
        // 40 BPM, LEN 16: 264 608 samples, over the 176 400 capacity.
        Self.expectLane(lane: 0, Self.blocks(800, step: 16538, first: Self.stut(len: 16)),
                        "capacity clamp")
        let a = gdsp_fx_create(44100)!
        let b = gdsp_fx_create(96000)!
        defer { gdsp_fx_destroy(a); gdsp_fx_destroy(b) }
        #expect(Int(gdsp_fx_stutter_capacity(a)) == Const.maxStutterSamples)
        #expect(gdsp_fx_stutter_capacity(b) == 384_000)
    }

    @Test("the loop shrinking mid-playback recaptures")
    func stutterLoopShrinksMidPlayback() {
        // LEN 4 at 5513: 22 052 samples. Capture (44 blocks), then halfway
        // through playback the BPM doubles: pos is past the new end.
        var bpm = Self.blocks(65, first: Self.stut(len: 4))
        for i in 65..<120 { bpm.append(Block(frames: 512, stepSamples: 2756, controls: nil)); _ = i }
        Self.expectLane(lane: 0, bpm, "BPM change mid-playback")
        // LEN 8 (44 104 samples); mid-playback a LEN offset of -0.4 takes it
        // to 2 (normalise(8) = 7/15; 7/15 - 0.4 -> 2).
        var lfo = Self.blocks(125, first: Self.stut(len: 8))
        lfo += Self.blocks(60, mod: [.stutterLen: -0.4])
        let r = Self.expectLane(lane: 0, lfo, "LEN offset mid-playback")
        #expect(ModTarget.stutterLen.modulated(8, by: -0.4) == 2)
        #expect(r.probes[124].stutterCaptured, "playing back when the offset lands")
    }

    @Test("stutter setting changes")
    func stutterSettingChanges() {
        var blocks = Self.blocks(20, first: Self.stut(len: 4))       // mid-capture (22 052)
        blocks += Self.blocks(70, first: Self.stut(len: 2))          // LEN change mid-capture
        blocks += Self.blocks(10, first: Self.stut(len: 4))          // LEN change mid-playback
        blocks += Self.blocks(50)
        blocks += Self.blocks(3, first: Self.stut(len: 4, on: false))  // off, state kept
        blocks += Self.blocks(30, first: Self.stut(len: 4))
        blocks.append(Block(frames: 512, stepSamples: Self.step120, clearTails: true))
        blocks += Self.blocks(60)
        Self.expectLane(lane: 0, blocks, "stutter changes")
        Self.expectLane(lane: F.masterLane, blocks, "stutter changes")
    }

    @Test("stutter modulation")
    func stutterModulation() {
        let offsets: [Double] = [-1, -0.2, 0, 0.1, 1]
        for base in [1, 16] {
            var blocks: [Block] = []
            for i in 0..<150 {
                blocks.append(Block(frames: 512, stepSamples: 2756, controls: i == 0 ? Self.stut(len: base) : nil,
                                    mod: [.stutterLen: offsets[(i / 7) % offsets.count]]))
            }
            Self.expectLane(lane: 0, blocks, "stutter mod base \(base)")
        }
    }

    @Test("full chain with discontinuities")
    func fullChainDiscontinuities() {
        for model in 0..<3 {
            let on = F.controls { s in
                s.filterOn = true; s.filterModel = model; s.filterSlope = 1; s.filterRes = 8
                s.filterDrive = 0.4; s.filterFreq = 1500; s.filterVoice = model == 2 ? 1 : 0
                s.crushOn = true; s.crushRate = 3; s.crushBits = 7
                s.stutterOn = true; s.stutterLen = 2
            }
            var state = FXState()
            state.applyControls(on)
            let bypassed = state.bypassed().controls
            var switched = state
            switched.filterModel = (model + 1) % 3
            switched.filterType = 2
            switched.filterSlope = 0
            switched.filterVoice = 1 - switched.filterVoice
            var blocks: [Block] = []
            for i in 0..<160 {
                var c: FXControls?
                switch i {
                case 0: c = on
                case 40: c = bypassed
                case 55: c = on
                case 90: c = switched.controls
                case 130: c = on
                default: c = nil
                }
                let mod: [ModTarget: Double] = [
                    .filterFreq: sin(Double(i) * 0.3) * 0.5, .filterRes: cos(Double(i) * 0.2) * 0.2,
                    .filterDrive: sin(Double(i) * 0.7) * 0.3, .filterBass: -0.2,
                    .crushRate: i % 3 == 0 ? 0 : 0.2, .crushBits: i % 4 == 0 ? -0.3 : 0,
                    .stutterLen: i % 5 == 0 ? 0.15 : 0]
                blocks.append(Block(frames: 512, stepSamples: 2756, controls: c, mod: mod))
            }
            for lane in [0, 5, F.masterLane] {
                Self.expectLane(lane: lane, blocks, "full chain model \(model)")
            }
        }
    }

    @Test("block sizes match their fixtures")
    func blockSizesMatchReference() {
        let c = F.controls { s in
            s.filterOn = true; s.filterModel = 1; s.filterFreq = 900
            s.crushOn = true; s.crushRate = 2; s.crushBits = 9
            s.stutterOn = true; s.stutterLen = 1
        }
        let sizes = [1, 4096, 5000, 3, 512]
        var blocks: [Block] = []
        for i in 0..<25 {
            blocks.append(Block(frames: sizes[i % sizes.count], stepSamples: 2756, controls: i == 0 ? c : nil,
                                mod: [.filterFreq: Double(i % 7) * 0.05]))
        }
        Self.expectLane(lane: 0, blocks, "block sizes", capture: .small)
        Self.expectLane(lane: F.masterLane, blocks, "block sizes", capture: .small)
    }

    @Test("hostile stutter controls stay finite and match their fixtures")
    func hostileStutterControls() {
        for len in [0, -3, 1000] {
            for step in [Self.step120, 0, -1] {
                let blocks = Self.blocks(30, step: step, first: Self.stut(len: len))
                let input = F.input(for: blocks)
                let c = F.renderCpp(lane: 0, blocks, input: input)
                #expect((c.l + c.r).allSatisfy { $0.isFinite }, "LEN \(len) step \(step): not finite")
                let allow: FixtureAllow? = len == 1000 && step > 0
                    ? .equalsInput("LEN 1000 is still capturing after 30 blocks")
                    : (len * step <= 0 ? .equalsInput("a loop of LEN x step <= 0 switches the stutter off") : nil)
                Self.expectFixture(lane: 0, blocks, input: input, cpp: c, "LEN \(len) step \(step)",
                                   capture: .small, allow: allow)
            }
        }
        // LEN 2 000 000 at 5513: the product (about 1.1e10) wraps a 32-bit
        // int (negative: the stutter would switch off); in 64-bit it clamps
        // to the 176 400 capacity, captured over 345 blocks, then played back.
        do {
            let blocks = Self.blocks(420, step: Self.step120, first: Self.stut(len: 2_000_000))
            let input = F.input(for: blocks)
            let c = F.renderCpp(lane: 0, blocks, input: input)
            #expect(c.probes.last?.stutterCaptured == true, "LEN 2e6: the clamped loop plays back")
            Self.expectFixture(lane: 0, blocks, input: input, cpp: c, "LEN 2e6", capture: .small)
        }
        // With a LEN offset on a hostile base.
        // normalise(-3) = 0, + 0.3 -> LEN 6 (33 078 samples): 100 blocks play it back.
        let blocks = Self.blocks(100, first: Self.stut(len: -3), mod: [.stutterLen: 0.3])
        Self.expectLane(lane: 0, blocks, "LEN -3 with offset", capture: .small)
    }
}
