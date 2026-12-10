import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 2, Task 7: the delay stage and its send gate inside a
/// C++ track-FX lane (`gdsp_fx_process_lane` after STUTTER, adopted with
/// `gdsp_fx_adopt_delay`) against the Swift lane (`FXState` +
/// `FXProcessor`, then `DelayProcessor`). Every case is bit identical,
/// the gate ramping or closed included: the Swift gate's fade and add-back
/// are the portable loops `SendGate.cpp` repeats (design "Apple routines
/// the C++ cannot match"; `FXSendGatePortableRampTests`).
@Suite("Delay lane fidelity")
struct DelayLaneFidelityTests {
    typealias F = TrackFXFidelity
    typealias D = DelayFidelity

    static let step120 = 5513
    static let sr = 44100

    /// One block of one lane: `config` (type, params) is published before
    /// the block (`DelayProcessor.configure` with the current send);
    /// `send` sets the send target; `reset` resets the delay after the
    /// adoption (`DelayProcessor.reset`); `mod` is the block's offsets.
    struct Block {
        var frames: Int
        var controls: FXControls? = nil
        var config: (type: Int, params: [String: Double])? = nil
        var send: Bool? = nil
        var reset = false
        var mod: [ModTarget: Double] = [:]
    }

    struct Result {
        var swift: F.Render
        var cpp: F.Render
        /// The same blocks with every delay off (C++ FX only).
        var dry: F.Render
        var input: (l: [Float], r: [Float])
        var swiftGain: [Float]
        var cppProbes: [GDSPDelayProbe]
        var starts: [Int]
    }

    /// Filter on + crush, the "behind filter + crush" controls.
    static let filterCrush: FXControls = {
        var c = FXState().controls
        c.filterOn = true
        c.filterFreq = 3000
        c.filterRes = 1.5
        c.crushOn = true
        c.crushBits = 10
        c.crushRate = 2
        return c
    }()

    static func params(_ type: Int, _ edit: (inout TrackFXUIState) -> Void = { _ in }) -> [String: Double] {
        var fx = TrackFXUIState()
        fx.delayType = Double(type)
        edit(&fx)
        return fx.delayParams(bpm: 120)
    }

    /// The Swift lane: FXProcessor, then DelayProcessor as pass 3 runs it.
    static func renderSwift(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float]))
        -> (render: F.Render, gain: [Float]) {
        var state = FXState()
        let bank = FilterBank(sampleRate: sr)
        let dp = DelayProcessor()
        var sendOpen = true
        var out = F.Render(l: [], r: [], probes: [])
        var gains: [Float] = []
        var start = 0
        for b in blocks {
            if let c = b.controls { state.applyControls(c) }
            if let s = b.send { sendOpen = s }
            if let cfg = b.config {
                dp.configure(type: cfg.type, params: cfg.params, sendOpen: sendOpen)
            } else if b.send != nil {
                dp.setSendOpen(sendOpen)
            }
            if b.reset { dp.reset() }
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
            withExtendedLifetime(table) {}
            out.l += l
            out.r += r
            gains.append(dp.sendGain)
            start += n
        }
        return (out, gains)
    }

    /// The C++ lane: units published by `DelayProcessor`'s rules (a new
    /// unit on a type change, a bank when `prepare` would build one, else
    /// carried), adopted right before the lane call. `delays: false`
    /// adopts nothing (the dry render).
    static func renderCpp(lane: Int, _ blocks: [Block], input: (l: [Float], r: [Float]),
                          delays: Bool = true) -> (render: F.Render, probes: [GDSPDelayProbe]) {
        let fx = gdsp_fx_create(Int32(sr))!
        var units: [OpaquePointer] = []
        var banks: [OpaquePointer] = []
        defer {
            gdsp_fx_destroy(fx)
            for u in units { gdsp_delay_destroy(u) }
            for b in banks { gdsp_delay_bank_destroy(b) }
        }
        var type = 0
        var unit: OpaquePointer?
        var bank: OpaquePointer?
        var previous: [String: Double]?
        var sendOpen = true
        var out = F.Render(l: [], r: [], probes: [])
        var probes: [GDSPDelayProbe] = []
        var start = 0
        for b in blocks {
            if let c = b.controls {
                var cc = c.gdsp
                gdsp_fx_adopt_controls(fx, Int32(lane), &cc)
            }
            if let s = b.send { sendOpen = s }
            if delays, let cfg = b.config {
                var publish = false
                if cfg.type != type {
                    type = cfg.type
                    unit = gdsp_delay_create(Int32(type), Int32(sr))
                    if let unit { units.append(unit) }
                    bank = D.bank(type: type, cfg.params, previous: nil, sampleRate: sr)
                    if let bank { banks.append(bank) }
                    publish = true
                } else if cfg.params != previous {
                    if let fresh = D.bank(type: type, cfg.params, previous: previous, sampleRate: sr) {
                        banks.append(fresh)
                        bank = fresh
                    }
                    publish = true
                }
                previous = cfg.params
                if publish {
                    var cp = GDSPDelayParams(type: type, params: cfg.params, bank: bank)
                    gdsp_fx_adopt_delay(fx, Int32(lane), unit, &cp)
                }
            }
            if b.send != nil || b.config != nil {
                gdsp_fx_delay_set_send(fx, Int32(lane), sendOpen ? 1 : 0)
            }
            if b.reset { gdsp_fx_delay_reset(fx, Int32(lane)) }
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
            var p = GDSPDelayProbe()
            gdsp_fx_delay_probe(fx, Int32(lane), &p)
            probes.append(p)
            start += n
        }
        return (out, probes)
    }

    static func run(lane: Int = 0, _ blocks: [Block]) -> Result {
        let total = blocks.reduce(0) { $0 + $1.frames }
        let input = F.input(frames: total, seed: 0xDE1A)
        let s = renderSwift(lane: lane, blocks, input: input)
        let c = renderCpp(lane: lane, blocks, input: input)
        let dry = renderCpp(lane: lane, blocks, input: input, delays: false)
        var starts: [Int] = []
        var at = 0
        for b in blocks { starts.append(at); at += b.frames }
        return Result(swift: s.render, cpp: c.render, dry: dry.render, input: input,
                      swiftGain: s.gain, cppProbes: c.probes, starts: starts)
    }

    /// Peak |a - b| in dB over frames `range` of both channels.
    static func diffDB(_ a: F.Render, _ b: F.Render, _ range: Range<Int>) -> Double {
        var peak: Double = 0
        for i in range {
            peak = max(peak, abs(Double(a.l[i]) - Double(b.l[i])), abs(Double(a.r[i]) - Double(b.r[i])))
        }
        return peak == 0 ? -.infinity : 20 * log10(peak)
    }

    /// The common checks: bit identity, non-vacuity (the C++ stage ran,
    /// the render differs from the delays-off one) and the send gain per
    /// block.
    static func check(_ r: Result, _ label: String,
                      sourceLocation: SourceLocation = #_sourceLocation) {
        let cmp = F.compare(r.swift, r.cpp)
        #expect(cmp.bitIdentical, "\(label): peak diff \(cmp.peakDiffDB) dB", sourceLocation: sourceLocation)
        let all = 0..<r.cpp.l.count
        #expect(diffDB(r.cpp, r.dry, all) > -40, "\(label): C++ delay not engaged", sourceLocation: sourceLocation)
        #expect(diffDB(r.swift, r.dry, all) > -40, "\(label): Swift delay not engaged", sourceLocation: sourceLocation)
        #expect((r.cppProbes.last?.processedFrames ?? 0) > 0, "\(label): the C++ stage never ran",
                sourceLocation: sourceLocation)
        for (i, p) in r.cppProbes.enumerated() {
            let s = r.swiftGain[i], c = p.sendCurrent
            #expect((s.isNaN && c.isNaN) || s.bitPattern == c.bitPattern,
                    "\(label) block \(i): send gain \(s) vs \(c)",
                    sourceLocation: sourceLocation)
        }
    }

    // MARK: tests

    @Test("every type with the send open, behind filter and crush", arguments: 1...5)
    func everyTypeOpenSend(type: Int) {
        var blocks = (0..<60).map { _ in Block(frames: 512) }
        blocks[0].controls = Self.filterCrush
        blocks[0].config = (type, Self.params(type))
        let r = Self.run(blocks)
        Self.check(r, "type \(type)")
        #expect(r.cppProbes.last?.type == Int32(type))
        #expect(r.cppProbes.last?.processedFrames == Int64(60 * 512))
    }

    @Test("type switches by adoption keep the gate; Off settles it")
    func typeSwitchKeepsGate() {
        // Send open throughout.
        var blocks = (0..<100).map { _ in Block(frames: 512) }
        blocks[0].controls = Self.filterCrush
        for (i, t) in [(0, 1), (20, 2), (40, 5), (60, 0), (80, 3)] {
            blocks[i].config = (t, Self.params(t))
        }
        let r = Self.run(blocks)
        Self.check(r, "switches")
        #expect(r.cppProbes[60].type == 0 && r.cppProbes[79].type == 0)
        #expect(r.cppProbes[99].type == 3)
        // Off renders nothing: processed frames stay put while Off.
        #expect(r.cppProbes[79].processedFrames == r.cppProbes[59].processedFrames)

        // Send closed 64 samples before the switch to Off: Off settles the
        // ramp mid-way, on both sides.
        var closing = (0..<100).map { _ in Block(frames: 64) }
        closing[0].controls = Self.filterCrush
        closing[0].config = (2, Self.params(2))
        closing[49].send = false
        closing[50].config = (0, Self.params(0))
        closing[70].send = true
        closing[80].config = (5, Self.params(5))
        let c = Self.run(closing)
        Self.check(c, "close then Off")
        #expect(c.swiftGain[50] == 0 && c.cppProbes[50].sendCurrent == 0, "Off settled the closing ramp")
        #expect(c.cppProbes[70].sendCurrent == 1, "Off settles the reopened send at once")
    }

    static let sizes = [64, 221, 1, 4096]

    @Test("bypass: the send closes and reopens over mixed block sizes", arguments: 1...5)
    func bypassOpenClose(type: Int) {
        var blocks = (0..<40).map { Block(frames: Self.sizes[$0 % 4]) }
        blocks[0].controls = Self.filterCrush
        var p = Self.params(type)
        p["dl_feedback"] = type == 4 ? 0.8 : 0.7
        blocks[0].config = (type, p)
        blocks[3].send = false
        blocks[20].send = true
        let r = Self.run(blocks)
        Self.check(r, "bypass type \(type)")
        // While closed (after the 5 ms ramp) the tail still rings: the
        // output differs from the dry lane.
        let closed = r.starts[5]..<r.starts[20]
        #expect(Self.diffDB(r.cpp, r.dry, closed) > -80, "type \(type): C++ tail rings while closed")
        #expect(Self.diffDB(r.swift, r.dry, closed) > -80, "type \(type): Swift tail rings while closed")
        #expect(r.cppProbes[10].sendCurrent == 0 && r.cppProbes[10].sendTarget == 0)
        #expect(r.cppProbes[39].sendCurrent == 1)
    }

    @Test("a type switch inside the gate ramp", arguments: 1...5)
    func typeSwitchDuringGateRamp(type: Int) {
        let next = type % 5 + 1
        var blocks = (0..<80).map { _ in Block(frames: 100) }
        blocks[0].controls = Self.filterCrush
        blocks[0].config = (type, Self.params(type))
        blocks[30].send = false                          // bypass: 221-sample ramp
        blocks[31].config = (next, Self.params(next))    // 100 samples into it
        blocks[50].send = true
        blocks[51].config = (type, Self.params(type))    // and on the way back up
        let r = Self.run(blocks)
        Self.check(r, "switch \(type) -> \(next) in ramp")
        #expect(r.cppProbes[31].sendCurrent > 0 && r.cppProbes[31].sendCurrent < 1, "the switch landed mid-ramp")
        #expect(r.cppProbes[31].type == Int32(next))
    }

    @Test("an oversize call: one unit call open, chunked while ramping", arguments: 1...5)
    func oversizeCallsMatch(type: Int) {
        // Settled open: one 10 000-frame unit call (MIX ramp and crossfades
        // see that block size).
        var open = [Block(frames: 512), Block(frames: 10_000), Block(frames: 10_000)]
        open[0].controls = Self.filterCrush
        open[0].config = (type, Self.params(type))
        open[1].mod = [.dlMix: 0.2]
        let o = Self.run(open)
        Self.check(o, "oversize open type \(type)")

        // Ramping: chunked by GDSP_MAX_FRAMES, gate per chunk.
        var gated = open
        gated[1].send = false
        gated[2].send = true
        let g = Self.run(gated)
        Self.check(g, "oversize gated type \(type)")
        #expect(g.cppProbes[1].sendCurrent == 0 && g.cppProbes[2].sendCurrent == 1)
    }

    @Test("reset settles the gate as DelayProcessor.reset", arguments: 1...5)
    func resetSettles(type: Int) {
        var blocks = (0..<40).map { _ in Block(frames: 64) }
        blocks[0].controls = Self.filterCrush
        blocks[0].config = (type, Self.params(type))
        blocks[20].send = false
        blocks[21].reset = true     // mid-ramp
        blocks[30].send = true
        blocks[30].reset = true
        let r = Self.run(blocks)
        Self.check(r, "reset type \(type)")
        #expect(r.swiftGain[21] == 0 && r.cppProbes[21].sendCurrent == 0)
        #expect(r.cppProbes[30].sendCurrent == 1)
    }

    /// The pitch shifter alone (Swift `PitchShiftDelay` against the C++
    /// type-4 unit) on one identical gated input: the signal a Swift
    /// `FXSendGate` hands the effect over a close / open with mixed block
    /// sizes and a reversal mid-ramp. Its splice choice depends on the
    /// input, so a gate difference must never be read as a shifter one.
    @Test("the pitch shifter alone on identical gated input")
    func pitchShifterOnGatedInput() {
        let sizes = (0..<48).map { [64, 221, 1, 4096, 100][$0 % 5] }
        let targets: [Int: Float] = [3: 0, 12: 1, 13: 0, 14: 1, 30: 0, 40: 1]
        let raw = F.input(frames: sizes.reduce(0, +), seed: 0x5A11)
        // The effect's input is what `beginBlock` leaves in the buffers
        // (g * x, zeros when settled closed); `endBlock` changes no gate
        // state, so it is not needed here.
        let gate = FXSendGate()
        var input = (l: [Float](), r: [Float]())
        var closedBlocks = 0, rampBlocks = 0
        var start = 0
        for (b, n) in sizes.enumerated() {
            if let t = targets[b] { gate.target = t }
            var l = Array(raw.l[start..<(start + n)])
            var r = Array(raw.r[start..<(start + n)])
            let before = gate.current
            if gate.beginBlock(left: &l, right: &r, frameCount: n) {
                if before == 0 && gate.current == 0 { closedBlocks += 1 } else { rampBlocks += 1 }
            }
            input.l += l
            input.r += r
            start += n
        }
        #expect(closedBlocks > 0 && rampBlocks >= 4, "the input really ramps and closes")

        var p = Self.params(4)
        p["dl_feedback"] = 0.8
        var blocks = sizes.map { D.Block(frames: $0) }
        blocks[0].params = .some(p)
        let s = D.renderSwift(type: 4, blocks, input: input)
        let c = D.renderCpp(type: 4, blocks, input: input)
        let cmp = F.compare(s, c.render)
        #expect(cmp.bitIdentical, "pitch shifter on gated input: peak diff \(cmp.peakDiffDB) dB")
        #expect(D.engaged(c.render, input), "the shifter's wet output is engaged")
    }

    @Test("longest delay follows the send as DelayProcessor.longestDelaySamples", arguments: 0...5)
    func longestFollowsSend(type: Int) {
        let fx = gdsp_fx_create(Int32(Self.sr))!
        defer { gdsp_fx_destroy(fx) }
        let p = Self.params(type) { $0.dlTime = 333 }
        let unit = gdsp_delay_create(Int32(type), Int32(Self.sr))
        defer { if let unit { gdsp_delay_destroy(unit) } }
        let bank = DelayFidelity.bank(type: type, p, previous: nil, sampleRate: Self.sr)
        defer { if let bank { gdsp_delay_bank_destroy(bank) } }
        var cp = GDSPDelayParams(type: type, params: p, bank: bank)
        #expect(gdsp_fx_delay_longest(fx, 0, Int32(Self.sr)) == 0, "no unit: 0")
        gdsp_fx_adopt_delay(fx, 0, unit, &cp)
        for open in [true, false] {
            let dp = DelayProcessor()
            dp.configure(type: type, params: p, sendOpen: open)
            dp.adoptPending()
            gdsp_fx_delay_set_send(fx, 0, open ? 1 : 0)
            let c = Int(gdsp_fx_delay_longest(fx, 0, Int32(Const.sampleRate)))
            #expect(c == dp.longestDelaySamples, "type \(type) open \(open)")
            if open && type > 0 { #expect(c > 0) }
        }
    }

    /// The lane's Off branch (`delayStage`: no unit, or a unit whose own
    /// type is Off). `gdsp_delay_create` never builds a unit of type Off
    /// (or of an unknown type), so Off reaches a lane only as a NULL unit
    /// with Off params; that adoption, made while the gate ramps, must
    /// settle the gate and pass the lane through as `DelayProcessor` with
    /// type 0 does, bit for bit, with the stage not running.
    @Test("Off: no unit of type Off exists; adopting none mid-ramp settles and passes through")
    func offUnitAndOffAdoption() {
        for t: Int32 in [0, -1, 6, 99] {
            #expect(gdsp_delay_create(t, Int32(Self.sr)) == nil, "type \(t) builds no unit")
        }
        #expect(gdsp_delay_type(nil) == 0)

        var blocks = (0..<30).map { _ in Block(frames: 64) }
        blocks[0].controls = Self.filterCrush
        blocks[0].config = (1, Self.params(1))
        blocks[10].send = false
        blocks[11].config = (0, Self.params(0))   // 64 samples into the ramp
        blocks[20].send = true
        let r = Self.run(blocks)
        #expect(F.compare(r.swift, r.cpp).bitIdentical, "Off mid-ramp: Swift and C++ differ")
        #expect(r.cppProbes[11].type == 0 && r.cppProbes[11].sendCurrent == 0 && r.swiftGain[11] == 0,
                "Off settled the closing ramp")
        #expect(r.cppProbes[20].sendCurrent == 1)
        #expect(r.cppProbes[29].processedFrames == r.cppProbes[10].processedFrames, "Off runs no stage")
        // Off passes the lane through: from block 11 on, equal to the dry lane.
        let off = r.starts[11]..<r.cpp.l.count
        #expect(Array(r.cpp.l[off]).map(\.bitPattern) == Array(r.dry.l[off]).map(\.bitPattern))
        #expect(Array(r.cpp.r[off]).map(\.bitPattern) == Array(r.dry.r[off]).map(\.bitPattern))
    }

    @Test("the master lane has no delay")
    func masterLaneHasNoDelay() {
        let lane = Int(GDSP_FX_MASTER_LANE)
        var blocks = (0..<20).map { _ in Block(frames: 512) }
        blocks[0].controls = Self.filterCrush
        blocks[0].config = (1, Self.params(1))
        let input = F.input(frames: 20 * 512, seed: 7)
        let with = Self.renderCpp(lane: lane, blocks, input: input)
        let without = Self.renderCpp(lane: lane, blocks, input: input, delays: false)
        #expect(F.compare(with.render, without.render).bitIdentical)
        #expect(with.probes.allSatisfy { $0.processedFrames == 0 && $0.type == 0 })
        let fx = gdsp_fx_create(44100)!
        defer { gdsp_fx_destroy(fx) }
        #expect(gdsp_fx_delay_longest(fx, Int32(lane), 44100) == 0)
    }

    @Test("a lane with a delay does not allocate")
    func laneWithDelayDoesNotAllocate() {
        let fx = gdsp_fx_create(Int32(Self.sr))!
        defer { gdsp_fx_destroy(fx) }
        var cc = Self.filterCrush.gdsp
        gdsp_fx_adopt_controls(fx, 0, &cc)
        let units = (1...5).map { gdsp_delay_create(Int32($0), Int32(Self.sr))! }
        defer { for u in units { gdsp_delay_destroy(u) } }
        let bank = gdsp_delay_bank_create(4, Int32(Self.sr))!
        defer { gdsp_delay_bank_destroy(bank) }
        let params = UnsafeMutablePointer<GDSPDelayParams>.allocate(capacity: 6)
        defer { params.deallocate() }
        for t in 0...5 {
            var p = Self.params(t)
            if t == 3 { p["dl_bands"] = 4 }
            (params + t).initialize(to: GDSPDelayParams(type: t, params: p, bank: t == 3 ? bank : nil))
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
        let table = F.table([.dlMix: 0.2, .dlTime: 0.1, .dlFeedback: -0.1])
        let row = table.fxRow(track: 0)
        let block = UnsafeMutablePointer<GDSPFXBlock>.allocate(capacity: 1)
        defer { block.deallocate() }
        block.initialize(to: GDSPFXBlock(frames: Int32(n), stepSamples: Int32(Self.step120), modRow: row, voices: nil))
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<200 {
            if i % 20 == 0 {
                let t = (i / 20) % 6   // 0 (Off) ... 5
                gdsp_fx_adopt_delay(fx, 0, t == 0 ? nil : units[t - 1], params + t)
            }
            if i % 7 == 0 { gdsp_fx_delay_set_send(fx, 0, (i / 7) % 2 == 0 ? 0 : 1) }
            l.update(from: srcL, count: n)
            r.update(from: srcR, count: n)
            gdsp_fx_process_lane(fx, 0, l, r, block)
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
        var p = GDSPDelayProbe()
        gdsp_fx_delay_probe(fx, 0, &p)
        #expect(p.processedFrames > 0)
    }
}
