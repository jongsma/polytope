import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 3, Task 8: the reverb stage and its send gate inside a
/// C++ track-FX lane (`gdsp_fx_process_lane` after the delay, adopted with
/// `gdsp_fx_adopt_reverb`) against the Swift lane (`FXState` +
/// `FXProcessor`, `DelayProcessor`, then `ReverbProcessor`, as pass 3 runs
/// them). Every case is bit identical, the gate ramping or closed included.
@Suite("Reverb lane fidelity")
struct ReverbLaneFidelityTests {
    typealias F = TrackFXFidelity

    static let step120 = 5513
    static let sr = 44100

    /// One block of one lane. `delay` / `reverb` (type, params) are
    /// published before the block (`configure` with the current send);
    /// `send` sets the reverb send target; `reset` resets the reverb after
    /// the adoption (`ReverbProcessor.reset`); `mod` is the block's offsets.
    struct Block {
        var frames: Int
        var controls: FXControls? = nil
        var delay: (type: Int, params: [String: Double])? = nil
        var reverb: (type: Int, params: [String: Double])? = nil
        var send: Bool? = nil
        var reset = false
        var mod: [ModTarget: Double] = [:]
    }

    struct Result {
        var swift: F.Render
        var cpp: F.Render
        /// The same blocks with every reverb off (C++ lane, delays kept).
        var dry: F.Render
        var swiftGain: [Float]
        var cppProbes: [GDSPReverbProbe]
        var starts: [Int]
    }

    static let filterCrush: FXControls = DelayLaneFidelityTests.filterCrush

    static func reverbParams(_ type: Int, _ edit: (inout TrackFXUIState) -> Void = { _ in }) -> [String: Double] {
        ReverbFidelity.defaults(type: type, edit)
    }

    static func delayParams(_ type: Int) -> [String: Double] { DelayLaneFidelityTests.params(type) }

    /// The Swift lane: FXProcessor, DelayProcessor, then ReverbProcessor.
    static func renderSwift(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float]))
        -> (render: F.Render, gain: [Float]) {
        var state = FXState()
        let bank = FilterBank(sampleRate: sr)
        let dp = DelayProcessor()
        let rp = ReverbProcessor()
        var sendOpen = true
        var out = F.Render(l: [], r: [], probes: [])
        var gains: [Float] = []
        var start = 0
        for b in blocks {
            if let c = b.controls { state.applyControls(c) }
            if let d = b.delay { dp.configure(type: d.type, params: d.params, sendOpen: true) }
            if let s = b.send { sendOpen = s }
            if let cfg = b.reverb {
                rp.configure(type: cfg.type, params: cfg.params, sendOpen: sendOpen)
            } else if b.send != nil {
                rp.setSendOpen(sendOpen)
            }
            if b.reset { rp.reset() }
            let n = b.frames
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = F.table(b.mod)
            let row = table.modulation(track: 0)
            FXProcessor.process(left: &l, right: &r, count: n, state: &state, stepSamples: step120,
                                filter: bank, channel: lane, modulation: row.hasAnyOffset ? row : nil,
                                envelopes: nil, track: lane)
            dp.applyModulation(row)
            dp.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            rp.applyModulation(row)
            rp.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            withExtendedLifetime(table) {}
            out.l += l
            out.r += r
            gains.append(rp.sendGain)
            start += n
        }
        return (out, gains)
    }

    /// The C++ lane: units published by `ReverbProcessor`'s rules (a new
    /// unit on a type change, params when they change), adopted right
    /// before the lane call. `reverbs: false` adopts no reverb (the dry
    /// render; delays still run).
    static func renderCpp(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float]),
                          reverbs: Bool = true) -> (render: F.Render, probes: [GDSPReverbProbe]) {
        let fx = gdsp_fx_create(Int32(sr))!
        var reverbUnits: [OpaquePointer] = []
        var delayUnits: [OpaquePointer] = []
        defer {
            gdsp_fx_destroy(fx)
            for u in reverbUnits { gdsp_reverb_destroy(u) }
            for u in delayUnits { gdsp_delay_destroy(u) }
        }
        var dType = 0
        var dPrevious: [String: Double]?
        var dUnit: OpaquePointer?
        var type = 0
        var unit: OpaquePointer?
        var previous: [String: Double]?
        var sendOpen = true
        var out = F.Render(l: [], r: [], probes: [])
        var probes: [GDSPReverbProbe] = []
        var start = 0
        for b in blocks {
            if let c = b.controls {
                var cc = c.gdsp
                gdsp_fx_adopt_controls(fx, Int32(lane), &cc)
            }
            if let d = b.delay, d.type != dType || d.params != dPrevious {
                if d.type != dType {
                    dType = d.type
                    dUnit = gdsp_delay_create(Int32(dType), Int32(sr))
                    if let dUnit { delayUnits.append(dUnit) }
                }
                dPrevious = d.params
                var cp = GDSPDelayParams(type: dType, params: d.params, bank: nil)
                gdsp_fx_adopt_delay(fx, Int32(lane), dUnit, &cp)
            }
            if let s = b.send { sendOpen = s }
            if reverbs, let cfg = b.reverb {
                var publish = false
                if cfg.type != type {
                    type = cfg.type
                    unit = gdsp_reverb_create(Int32(type), Int32(sr))
                    if let unit { reverbUnits.append(unit) }
                    publish = true
                } else if cfg.params != previous {
                    publish = true
                }
                previous = cfg.params
                if publish {
                    var cp = GDSPReverbParams(type: type, params: cfg.params)
                    gdsp_fx_adopt_reverb(fx, Int32(lane), unit, &cp)
                }
            }
            if b.send != nil || b.reverb != nil {
                gdsp_fx_reverb_set_send(fx, Int32(lane), sendOpen ? 1 : 0)
            }
            if b.reset { gdsp_fx_reverb_reset(fx, Int32(lane)) }
            let n = b.frames
            var l = Array(input.l[start..<(start + n)])
            var r = Array(input.r[start..<(start + n)])
            let table = F.table(b.mod)
            let row: UnsafePointer<Double>? = table.modulation(track: 0).hasAnyOffset ? table.fxRow(track: 0) : nil
            var block = GDSPFXBlock(frames: Int32(n), stepSamples: Int32(step120), modRow: row, voices: nil)
            l.withUnsafeMutableBufferPointer { lp in
                r.withUnsafeMutableBufferPointer { rp in
                    gdsp_fx_process_lane(fx, Int32(lane), lp.baseAddress, rp.baseAddress, &block)
                }
            }
            withExtendedLifetime(table) {}
            out.l += l
            out.r += r
            var p = GDSPReverbProbe()
            gdsp_fx_reverb_probe(fx, Int32(lane), &p)
            probes.append(p)
            start += n
        }
        return (out, probes)
    }

    static func run(lane: Int = 0, _ blocks: [Block], seed: UInt64 = 0xBE7B) -> Result {
        let total = blocks.reduce(0) { $0 + $1.frames }
        let input = F.input(frames: total, seed: seed)
        let s = renderSwift(lane: lane, blocks, input: input)
        let c = renderCpp(lane: lane, blocks, input: input)
        let dry = renderCpp(lane: lane, blocks, input: input, reverbs: false)
        var starts: [Int] = []
        var at = 0
        for b in blocks { starts.append(at); at += b.frames }
        return Result(swift: s.render, cpp: c.render, dry: dry.render,
                      swiftGain: s.gain, cppProbes: c.probes, starts: starts)
    }

    static func diffDB(_ a: F.Render, _ b: F.Render, _ range: Range<Int>) -> Double {
        DelayLaneFidelityTests.diffDB(a, b, range)
    }

    /// Bit identity, non-vacuity (the C++ stage ran, the render differs
    /// from the reverbs-off one) and the send gain per block.
    static func check(_ r: Result, _ label: String,
                      sourceLocation: SourceLocation = #_sourceLocation) {
        let cmp = F.compare(r.swift, r.cpp)
        #expect(cmp.bitIdentical, "\(label): peak diff \(cmp.peakDiffDB) dB", sourceLocation: sourceLocation)
        let all = 0..<r.cpp.l.count
        #expect(diffDB(r.cpp, r.dry, all) > -40, "\(label): C++ reverb not engaged", sourceLocation: sourceLocation)
        #expect(diffDB(r.swift, r.dry, all) > -40, "\(label): Swift reverb not engaged", sourceLocation: sourceLocation)
        #expect((r.cppProbes.last?.processedFrames ?? 0) > 0, "\(label): the C++ stage never ran",
                sourceLocation: sourceLocation)
        for (i, p) in r.cppProbes.enumerated() {
            let s = r.swiftGain[i], c = p.sendCurrent
            #expect((s.isNaN && c.isNaN) || s.bitPattern == c.bitPattern,
                    "\(label) block \(i): send gain \(s) vs \(c)", sourceLocation: sourceLocation)
        }
    }

    // MARK: tests

    @Test("every type with the send open, behind filter, crush and a Euclidean delay", arguments: 1...6)
    func everyTypeOpenSend(type: Int) {
        var blocks = (0..<60).map { _ in Block(frames: 512) }
        blocks[0].controls = Self.filterCrush
        blocks[0].delay = (1, Self.delayParams(1))
        blocks[0].reverb = (type, Self.reverbParams(type))
        let r = Self.run(blocks)
        Self.check(r, "type \(type)")
        #expect(r.cppProbes.last?.type == Int32(type))
        #expect(r.cppProbes.last?.processedFrames == Int64(60 * 512))
    }

    @Test("type switches by adoption keep the gate; Off settles it")
    func typeSwitchKeepsGate() {
        var blocks = (0..<100).map { _ in Block(frames: 512) }
        blocks[0].controls = Self.filterCrush
        for (i, t) in [(0, 1), (20, 4), (40, 6), (60, 0), (80, 2)] {
            blocks[i].reverb = (t, Self.reverbParams(t))
        }
        let r = Self.run(blocks)
        Self.check(r, "switches")
        #expect(r.cppProbes[20].type == 4 && r.cppProbes[40].type == 6)
        #expect(r.cppProbes[60].type == 0 && r.cppProbes[79].type == 0)
        #expect(r.cppProbes[99].type == 2)
        #expect(r.cppProbes[79].processedFrames == r.cppProbes[59].processedFrames, "Off runs no stage")

        // Closed 64 samples before the switch to Off: Off settles the ramp.
        var closing = (0..<100).map { _ in Block(frames: 64) }
        closing[0].controls = Self.filterCrush
        closing[0].reverb = (2, Self.reverbParams(2))
        closing[49].send = false
        closing[50].reverb = (0, Self.reverbParams(0))
        closing[70].send = true
        closing[80].reverb = (5, Self.reverbParams(5))
        let c = Self.run(closing)
        Self.check(c, "close then Off")
        #expect(c.swiftGain[50] == 0 && c.cppProbes[50].sendCurrent == 0, "Off settled the closing ramp")
        #expect(c.cppProbes[70].sendCurrent == 1, "Off settles the reopened send at once")
    }

    static let sizes = [64, 221, 1, 4096]

    @Test("bypass: the send closes and reopens over mixed block sizes", arguments: 1...6)
    func bypassOpenClose(type: Int) {
        var blocks = (0..<40).map { Block(frames: Self.sizes[$0 % 4]) }
        blocks[0].controls = Self.filterCrush
        blocks[0].reverb = (type, Self.reverbParams(type))
        blocks[3].send = false
        blocks[20].send = true
        let r = Self.run(blocks)
        Self.check(r, "bypass type \(type)")
        // While closed (after the 5 ms ramp) the tail still rings.
        let closed = r.starts[5]..<r.starts[20]
        #expect(Self.diffDB(r.cpp, r.dry, closed) > -80, "type \(type): C++ tail rings while closed")
        #expect(Self.diffDB(r.swift, r.dry, closed) > -80, "type \(type): Swift tail rings while closed")
        #expect(r.cppProbes[10].sendCurrent == 0 && r.cppProbes[10].sendTarget == 0)
        #expect(r.cppProbes[39].sendCurrent == 1)
    }

    @Test("a type switch inside the gate ramp", arguments: 1...6)
    func typeSwitchDuringGateRamp(type: Int) {
        let next = type % 6 + 1
        var blocks = (0..<80).map { _ in Block(frames: 100) }
        blocks[0].controls = Self.filterCrush
        blocks[0].reverb = (type, Self.reverbParams(type))
        blocks[30].send = false                                 // 221-sample ramp
        blocks[31].reverb = (next, Self.reverbParams(next))     // 100 samples into it
        blocks[50].send = true
        blocks[51].reverb = (type, Self.reverbParams(type))     // and on the way back up
        let r = Self.run(blocks)
        Self.check(r, "switch \(type) -> \(next) in ramp")
        #expect(r.cppProbes[31].sendCurrent > 0 && r.cppProbes[31].sendCurrent < 1, "the switch landed mid-ramp")
        #expect(r.cppProbes[31].type == Int32(next))
        #expect(r.cppProbes[51].sendCurrent > 0 && r.cppProbes[51].sendCurrent < 1)
    }

    @Test("an oversize call: one unit call open, chunked while ramping", arguments: 1...6)
    func oversizeCallsMatch(type: Int) {
        var open = [Block(frames: 512), Block(frames: 10_000), Block(frames: 10_000)]
        open[0].controls = Self.filterCrush
        open[0].reverb = (type, Self.reverbParams(type))
        open[1].mod = [.rvMix: 0.2]
        let o = Self.run(open)
        Self.check(o, "oversize open type \(type)")

        var gated = open
        gated[1].send = false
        gated[2].send = true
        let g = Self.run(gated)
        Self.check(g, "oversize gated type \(type)")
        #expect(g.cppProbes[1].sendCurrent == 0 && g.cppProbes[2].sendCurrent == 1)
    }

    @Test("reset settles the gate as ReverbProcessor.reset", arguments: 1...6)
    func resetSettles(type: Int) {
        var blocks = (0..<40).map { _ in Block(frames: 64) }
        blocks[0].controls = Self.filterCrush
        blocks[0].reverb = (type, Self.reverbParams(type))
        blocks[20].send = false
        blocks[21].reset = true     // mid-ramp
        blocks[30].send = true
        blocks[30].reset = true
        let r = Self.run(blocks)
        Self.check(r, "reset type \(type)")
        #expect(r.swiftGain[21] == 0 && r.cppProbes[21].sendCurrent == 0)
        #expect(r.cppProbes[30].sendCurrent == 1)
    }

    @Test("pre-delay follows the send as ReverbProcessor.predelaySamples", arguments: 0...6)
    func predelayFollowsSend(type: Int) {
        let fx = gdsp_fx_create(Int32(Self.sr))!
        defer { gdsp_fx_destroy(fx) }
        let p = Self.reverbParams(type) { $0.rvPredelay = 80 }
        let unit = gdsp_reverb_create(Int32(type), Int32(Self.sr))
        defer { if let unit { gdsp_reverb_destroy(unit) } }
        var cp = GDSPReverbParams(type: type, params: p)
        #expect(gdsp_fx_reverb_predelay(fx, 0, Int32(Self.sr)) == 0, "no unit: 0")
        gdsp_fx_adopt_reverb(fx, 0, unit, &cp)
        for open in [true, false] {
            let rp = ReverbProcessor()
            rp.configure(type: type, params: p, sendOpen: open)
            rp.adoptPending()
            gdsp_fx_reverb_set_send(fx, 0, open ? 1 : 0)
            let c = Int(gdsp_fx_reverb_predelay(fx, 0, Int32(Const.sampleRate)))
            #expect(c == rp.predelaySamples, "type \(type) open \(open)")
            if open && type == 1 { #expect(c == Int(80.0 * Double(Self.sr) / 1000)) }
        }
    }

    @Test("the master lane has no reverb")
    func masterLaneHasNoReverb() {
        let lane = Int(GDSP_FX_MASTER_LANE)
        var blocks = (0..<20).map { _ in Block(frames: 512) }
        blocks[0].controls = Self.filterCrush
        blocks[0].reverb = (1, Self.reverbParams(1))
        let input = F.input(frames: 20 * 512, seed: 7)
        let with = Self.renderCpp(lane: lane, blocks, input: input)
        let without = Self.renderCpp(lane: lane, blocks, input: input, reverbs: false)
        #expect(F.compare(with.render, without.render).bitIdentical)
        #expect(with.probes.allSatisfy { $0.processedFrames == 0 && $0.type == 0 })
        let fx = gdsp_fx_create(44100)!
        defer { gdsp_fx_destroy(fx) }
        #expect(gdsp_fx_reverb_predelay(fx, Int32(lane), 44100) == 0)
    }

    @Test("the lane stays compact: the reverb hangs off a pointer")
    func laneIsCompact() {
        // The static_assert in TrackFX.h is the guard; this pins the C++
        // stage's frame counter per lane: lanes are independent.
        var blocks = (0..<4).map { _ in Block(frames: 128) }
        blocks[0].reverb = (5, Self.reverbParams(5))
        let input = F.input(frames: 512, seed: 3)
        let a = Self.renderCpp(lane: 3, blocks, input: input)
        #expect(a.probes.last?.processedFrames == 512)
    }

    @Test("a lane with a reverb does not allocate")
    func laneWithReverbDoesNotAllocate() {
        let fx = gdsp_fx_create(Int32(Self.sr))!
        defer { gdsp_fx_destroy(fx) }
        var cc = Self.filterCrush.gdsp
        gdsp_fx_adopt_controls(fx, 0, &cc)
        let delay = gdsp_delay_create(1, Int32(Self.sr))!
        defer { gdsp_delay_destroy(delay) }
        var dp = GDSPDelayParams(type: 1, params: Self.delayParams(1), bank: nil)
        gdsp_fx_adopt_delay(fx, 0, delay, &dp)
        let units = (1...6).map { gdsp_reverb_create(Int32($0), Int32(Self.sr))! }
        defer { for u in units { gdsp_reverb_destroy(u) } }
        let params = UnsafeMutablePointer<GDSPReverbParams>.allocate(capacity: 7)
        defer { params.deallocate() }
        for t in 0...6 {
            (params + t).initialize(to: GDSPReverbParams(type: t, params: Self.reverbParams(t)))
        }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let input = F.input(frames: n, seed: 9)
        let srcL = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let srcR = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { srcL.deallocate(); srcR.deallocate() }
        for k in 0..<n { srcL[k] = input.l[k]; srcR[k] = input.r[k] }
        let table = F.table([.rvMix: 0.2, .rvSize: 0.1, .rvDecay: -0.1, .rvTension: 0.2, .rvTone: 0.1,
                             .rvDensity: 0.2])
        let row = table.fxRow(track: 0)
        let block = UnsafeMutablePointer<GDSPFXBlock>.allocate(capacity: 1)
        defer { block.deallocate() }
        block.initialize(to: GDSPFXBlock(frames: Int32(n), stepSamples: Int32(Self.step120), modRow: row, voices: nil))
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<200 {
            if i % 15 == 0 {
                let t = (i / 15) % 7   // 0 (Off) ... 6
                gdsp_fx_adopt_reverb(fx, 0, t == 0 ? nil : units[t - 1], params + t)
            }
            if i % 7 == 0 { gdsp_fx_reverb_set_send(fx, 0, (i / 7) % 2 == 0 ? 0 : 1) }
            l.update(from: srcL, count: n)
            r.update(from: srcR, count: n)
            gdsp_fx_process_lane(fx, 0, l, r, block)
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
        var p = GDSPReverbProbe()
        gdsp_fx_reverb_probe(fx, 0, &p)
        #expect(p.processedFrames > 0)
    }
}
