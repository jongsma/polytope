import Testing
import Foundation
import Accelerate
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 3, Task 9: pass 3 as one C++ call (`gdsp_fx_process_tracks`:
/// every track lane's FILTER -> CRUSH -> STUTTER -> gated DELAY -> gated
/// REVERB, the per-track peaks and the sum into the master buffers,
/// honouring `sumMask`) against the stored `pass3` fixtures: the master,
/// every lane's peak per block, and every lane as its exact hash.
@Suite("Pass 3 fixtures")
struct Pass3FixtureTests {
    typealias F = TrackFXRender

    static let step120 = 5513
    static let sr = 44100

    struct LaneSetup {
        var controls: FXControls
        var delay: Int = 0
        var reverb: Int = 0
    }

    struct Scenario {
        var lanes: [LaneSetup] = Pass3FixtureTests.sixLanes
        var trackCount = 6
        var modRows = 6
        var blocks = 60
        var frames: (Int) -> Int = { _ in 512 }
        var sumMask: [Bool]? = nil
        /// Reverb send changes: block -> [(lane, open)].
        var sends: [Int: [(Int, Bool)]] = [:]
        /// Lane input is silent from this block on.
        var silenceFrom: [Int: Int] = [:]
        /// A NaN in both channels of (lane, block, frame).
        var nan: (lane: Int, block: Int, frame: Int)? = nil
        /// One sample of `value` in both channels of (lane, block, frame).
        var spike: (lane: Int, block: Int, frame: Int, value: Float)? = nil
        /// No LFO rows at all.
        var noMod = false
    }

    /// One render: master and lane outputs, each lane's peak per block.
    struct Output {
        var masterL: [Float] = []
        var masterR: [Float] = []
        var laneL: [[Float]]
        var laneR: [[Float]]
        var peaks: [[Float]] = []   // [block][lane]
        init(lanes: Int) {
            laneL = Array(repeating: [], count: lanes)
            laneR = Array(repeating: [], count: lanes)
        }
    }

    static let sixLanes: [LaneSetup] = [
        LaneSetup(controls: F.controls { $0.filterOn = true; $0.filterFreq = 2500; $0.crushOn = true; $0.crushBits = 9 },
                  delay: 1, reverb: 1),
        LaneSetup(controls: F.controls { $0.stutterOn = true; $0.stutterLen = 2 }, delay: 2, reverb: 2),
        LaneSetup(controls: F.controls { $0.filterOn = true; $0.filterType = 1; $0.filterFreq = 400 },
                  delay: 0, reverb: 3),
        LaneSetup(controls: F.controls { $0.crushOn = true; $0.crushRate = 3 }, delay: 4, reverb: 4),
        LaneSetup(controls: F.controls { $0.filterOn = true; $0.filterRes = 4 }, delay: 5, reverb: 5),
        LaneSetup(controls: F.controls { $0.filterOn = true; $0.stutterOn = true; $0.stutterLen = 1 },
                  delay: 0, reverb: 6),
    ]

    static func delayParams(_ type: Int) -> [String: Double] { DelayLaneFixtureTests.params(type) }
    static func reverbParams(_ type: Int) -> [String: Double] { ReverbRender.defaults(type: type) }

    /// The block's LFO offsets for lane `t`.
    static func mod(block b: Int, lane t: Int) -> [ModTarget: Double] {
        let x = Double(b) * 0.37 + Double(t)
        return [.rvMix: 0.2 * sin(x), .rvSize: 0.1 * cos(x), .rvTension: 0.15 * sin(1.3 * x),
                .rvTone: 0.1 * sin(0.7 * x), .rvDensity: 0.2 * cos(0.5 * x), .rvDecay: 0.05 * sin(x),
                .dlMix: 0.1 * cos(x), .filterFreq: 0.1 * sin(0.9 * x)]
    }

    static func table(_ s: Scenario, block b: Int) -> ModOffsetTable {
        let table = ModOffsetTable(trackCount: s.modRows)
        if !s.noMod {
            for t in 0..<s.modRows {
                for (target, v) in mod(block: b, lane: t) { table.set(v, track: t, target: target) }
            }
        }
        return table
    }

    static func inputs(_ s: Scenario) -> [(l: [Float], r: [Float])] {
        let total = (0..<s.blocks).reduce(0) { $0 + s.frames($1) }
        var starts: [Int] = []
        var at = 0
        for b in 0..<s.blocks { starts.append(at); at += s.frames(b) }
        return (0..<s.lanes.count).map { t in
            var input = F.input(frames: total, seed: 0x9A55 + UInt64(t))
            if let from = s.silenceFrom[t], from < s.blocks {
                for i in starts[from]..<total { input.l[i] = 0; input.r[i] = 0 }
            }
            if let nan = s.nan, nan.lane == t {
                input.l[starts[nan.block] + nan.frame] = .nan
                input.r[starts[nan.block] + nan.frame] = .nan
            }
            if let sp = s.spike, sp.lane == t {
                input.l[starts[sp.block] + sp.frame] = sp.value
                input.r[starts[sp.block] + sp.frame] = sp.value
            }
            return input
        }
    }

    /// The C++ side: one GDSPTrackFX with every lane's controls, delay and
    /// reverb adopted, and one `gdsp_fx_process_tracks` per block.
    final class CppRig {
        let fx: OpaquePointer
        let lanes: Int
        let cap: Int
        var delayUnits: [OpaquePointer] = []
        var reverbUnits: [OpaquePointer] = []
        let bufL: [UnsafeMutablePointer<Float>]
        let bufR: [UnsafeMutablePointer<Float>]
        let tableL: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
        let tableR: UnsafeMutablePointer<UnsafeMutablePointer<Float>?>
        let masterL: UnsafeMutablePointer<Float>
        let masterR: UnsafeMutablePointer<Float>
        let peaks: UnsafeMutablePointer<Float>
        let mask: UnsafeMutablePointer<Bool>
        let maskCount: Int
        let block: UnsafeMutablePointer<GDSPFXTracksBlock>

        init(_ s: Scenario, cap: Int) {
            fx = gdsp_fx_create(Int32(Pass3FixtureTests.sr))!
            lanes = s.lanes.count
            self.cap = cap
            for (t, l) in s.lanes.enumerated() {
                var cc = l.controls.gdsp
                gdsp_fx_adopt_controls(fx, Int32(t), &cc)
                if l.delay > 0, let u = gdsp_delay_create(Int32(l.delay), Int32(Pass3FixtureTests.sr)) {
                    delayUnits.append(u)
                    var p = GDSPDelayParams(type: l.delay, params: Pass3FixtureTests.delayParams(l.delay), bank: nil)
                    gdsp_fx_adopt_delay(fx, Int32(t), u, &p)
                }
                if l.reverb > 0, let u = gdsp_reverb_create(Int32(l.reverb), Int32(Pass3FixtureTests.sr)) {
                    reverbUnits.append(u)
                    var p = GDSPReverbParams(type: l.reverb, params: Pass3FixtureTests.reverbParams(l.reverb))
                    gdsp_fx_adopt_reverb(fx, Int32(t), u, &p)
                }
            }
            bufL = (0..<lanes).map { _ in
                let p = UnsafeMutablePointer<Float>.allocate(capacity: cap); p.initialize(repeating: 0, count: cap); return p
            }
            bufR = (0..<lanes).map { _ in
                let p = UnsafeMutablePointer<Float>.allocate(capacity: cap); p.initialize(repeating: 0, count: cap); return p
            }
            tableL = .allocate(capacity: lanes)
            tableR = .allocate(capacity: lanes)
            for t in 0..<lanes { tableL[t] = bufL[t]; tableR[t] = bufR[t] }
            masterL = .allocate(capacity: cap)
            masterR = .allocate(capacity: cap)
            masterL.initialize(repeating: 0, count: cap)
            masterR.initialize(repeating: 0, count: cap)
            peaks = .allocate(capacity: Int(GDSP_MAX_TRACKS))
            peaks.initialize(repeating: -1, count: Int(GDSP_MAX_TRACKS))
            maskCount = s.sumMask?.count ?? 0
            mask = .allocate(capacity: max(1, maskCount))
            for (i, m) in (s.sumMask ?? []).enumerated() { mask[i] = m }
            block = .allocate(capacity: 1)
            block.initialize(to: GDSPFXTracksBlock())
            block.pointee.trackCount = Int32(s.trackCount)
            block.pointee.left = UnsafePointer(tableL)
            block.pointee.right = UnsafePointer(tableR)
            block.pointee.masterL = masterL
            block.pointee.masterR = masterR
            block.pointee.stepSamples = Int32(Pass3FixtureTests.step120)
            block.pointee.sumMask = s.sumMask == nil ? nil : UnsafePointer(mask)
            block.pointee.sumMaskCount = Int32(maskCount)
            block.pointee.peaks = peaks
        }

        deinit {
            gdsp_fx_destroy(fx)
            for u in delayUnits { gdsp_delay_destroy(u) }
            for u in reverbUnits { gdsp_reverb_destroy(u) }
            for p in bufL + bufR { p.deallocate() }
            tableL.deallocate(); tableR.deallocate()
            masterL.deallocate(); masterR.deallocate()
            peaks.deallocate(); mask.deallocate(); block.deallocate()
        }

        /// Audio side: one call (no allocation).
        func process(frames: Int, table: ModOffsetTable) {
            block.pointee.frames = Int32(frames)
            block.pointee.modBase = table.trackCount > 0 ? table.fxRow(track: 0) : nil
            block.pointee.modStride = Int32(table.stride)
            block.pointee.modRows = Int32(table.trackCount)
            gdsp_fx_process_tracks(fx, block)
        }
    }

    static func renderCpp(_ s: Scenario, inputs: [(l: [Float], r: [Float])]) -> (out: Output, rig: CppRig) {
        let cap = (0..<s.blocks).map(s.frames).max() ?? 0
        let rig = CppRig(s, cap: cap)
        var out = Output(lanes: s.lanes.count)
        var start = 0
        for b in 0..<s.blocks {
            for (t, open) in s.sends[b] ?? [] { gdsp_fx_reverb_set_send(rig.fx, Int32(t), open ? 1 : 0) }
            let n = s.frames(b)
            for t in 0..<rig.lanes {
                for i in 0..<n {
                    rig.bufL[t][i] = inputs[t].l[start + i]
                    rig.bufR[t][i] = inputs[t].r[start + i]
                }
            }
            let table = table(s, block: b)
            for t in 0..<Int(GDSP_MAX_TRACKS) { rig.peaks[t] = -1 }
            rig.process(frames: n, table: table)
            withExtendedLifetime(table) {}
            out.masterL += UnsafeBufferPointer(start: rig.masterL, count: n)
            out.masterR += UnsafeBufferPointer(start: rig.masterR, count: n)
            for t in 0..<rig.lanes {
                out.laneL[t] += UnsafeBufferPointer(start: rig.bufL[t], count: n)
                out.laneR[t] += UnsafeBufferPointer(start: rig.bufR[t], count: n)
            }
            out.peaks.append((0..<rig.lanes).map { rig.peaks[$0] })
            start += n
        }
        return (out, rig)
    }

    static func same(_ a: [Float], _ b: [Float]) -> Bool {
        guard a.count == b.count else { return false }
        for (x, y) in zip(a, b) where x.bitPattern != y.bitPattern && !(x.isNaN && y.isNaN) { return false }
        return true
    }

    static func peakDB(_ a: [Float], from: Int = 0) -> Double {
        var p: Float = 0
        for i in from..<a.count where !a[i].isNaN { p = max(p, abs(a[i])) }
        return p == 0 ? -.infinity : 20 * log10(Double(p))
    }

    /// `vDSP_maxmgv` over both channels of lane `t` in block `b` of `o`
    /// (`frames` per block): the peak the C++ writes for a block without a
    /// NaN.
    static func vdspPeak(_ o: Output, lane t: Int, block b: Int, frames: (Int) -> Int) -> Float {
        let start = (0..<b).reduce(0) { $0 + frames($1) }
        let n = frames(b)
        var l: Float = 0, r: Float = 0
        o.laneL[t].withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress! + start, 1, &l, vDSP_Length(n)) }
        o.laneR[t].withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress! + start, 1, &r, vDSP_Length(n)) }
        return max(l, r)
    }

    /// The master, the processed lanes and their peaks against the `pass3`
    /// fixture; every peak (but the NaN block's, `peaksToo` false) equal to
    /// `vDSP_maxmgv` over its lane's output; the render audible and the
    /// reverbs engaged (the render differs from the same blocks with no
    /// reverb).
    static func check(_ s: Scenario, _ label: String, peaksToo: Bool = true, function: String = #function,
                      sourceLocation: SourceLocation = #_sourceLocation) -> Output {
        let inputs = inputs(s)
        let (cp, rig) = renderCpp(s, inputs: inputs)
        expectFixture(s, inputs: inputs, cpp: cp, label,
                      skipPeak: peaksToo ? nil : s.nan.map { ($0.block, $0.lane) }, function: function,
                      sourceLocation: sourceLocation)
        #expect(peakDB(cp.masterL) > -40, "\(label): master inaudible", sourceLocation: sourceLocation)
        for t in 0..<min(s.trackCount, s.lanes.count) {
            if peaksToo {
                for b in 0..<s.blocks {
                    let want = vdspPeak(cp, lane: t, block: b, frames: s.frames)
                    #expect(want.bitPattern == cp.peaks[b][t].bitPattern,
                            "\(label): lane \(t) block \(b) peak \(cp.peaks[b][t]), vDSP_maxmgv \(want)",
                            sourceLocation: sourceLocation)
                }
            }
            var probe = GDSPReverbProbe()
            gdsp_fx_reverb_probe(rig.fx, Int32(t), &probe)
            if s.lanes[t].reverb > 0 {
                #expect(probe.processedFrames > 0, "\(label): lane \(t) C++ reverb never ran",
                        sourceLocation: sourceLocation)
            }
        }
        // Lanes past trackCount are untouched (still their last input).
        for t in min(s.trackCount, s.lanes.count)..<s.lanes.count {
            var probe = GDSPReverbProbe()
            gdsp_fx_reverb_probe(rig.fx, Int32(t), &probe)
            #expect(probe.processedFrames == 0, "\(label): lane \(t) beyond trackCount ran",
                    sourceLocation: sourceLocation)
        }
        var noReverb = s
        noReverb.lanes = s.lanes.map { var l = $0; l.reverb = 0; return l }
        let dry = renderCpp(noReverb, inputs: inputs).out
        #expect(!same(dry.masterL, cp.masterL), "\(label): reverbs not engaged", sourceLocation: sourceLocation)
        return cp
    }

    /// The scenario as the fixture schedule records it: the lanes, counts
    /// and mask at block 0; per block the LFO offsets (continuous), and the
    /// send changes, silence, NaN and spike as flags.
    static func schedule(_ s: Scenario) -> FixtureSchedule {
        var sched = FixtureSchedule()
        let lanes = s.lanes.map { "{" + FixtureCanon.controls($0.controls) + ";dl=\($0.delay);rv=\($0.reverb)}" }
        for b in 0..<s.blocks {
            var flags: [String] = []
            if let sends = s.sends[b] { flags += sends.map { "send \($0.0)=\($0.1)" } }
            for (lane, from) in s.silenceFrom.sorted(by: { $0.key < $1.key }) where from == b {
                flags.append("silence \(lane)")
            }
            if let n = s.nan, n.block == b { flags.append("nan \(n.lane)@\(n.frame)") }
            if let sp = s.spike, sp.block == b { flags.append("spike \(sp.lane)@\(sp.frame)=\(sp.value)") }
            let rows = s.noMod ? "" : (0..<s.modRows).map { FixtureCanon.mod(mod(block: b, lane: $0)) }
                .joined(separator: "|")
            sched.block(frames: s.frames(b),
                        adopts: b == 0 ? lanes.joined() + ";tracks=\(s.trackCount);rows=\(s.modRows);"
                            + "mask=\(s.sumMask.map { "\($0)" } ?? "nil");noMod=\(s.noMod)" : nil,
                        mod: rows, flags: flags.joined(separator: ","))
        }
        return sched
    }

    /// The master sum and every lane's peak per block against the `pass3`
    /// fixture; each lane is kept as its exact hash only (ruling 37: off the
    /// recording platform a change confined to a lane that the master does
    /// not hear, a masked one, is not seen).
    static func expectFixture(_ s: Scenario, inputs: [(l: [Float], r: [Float])], cpp: Output,
                              _ label: String, skipPeak: (block: Int, lane: Int)? = nil,
                              function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        // `skipPeak`: the NaN case, whose NaN-block peak of the NaN lane
        // differs from the vDSP peak by design and is not stored; every
        // other peak is (the test checks that one against the lane output
        // itself).
        func flat(_ p: [[Float]]) -> [Float] {
            p.enumerated().flatMap { b, row in
                row.prefix(s.trackCount).enumerated().filter { e in skipPeak.map { $0.block != b || $0.lane != e.offset } ?? true }
                    .map(\.element)
            }
        }
        var lanes: [(name: String, samples: [Float])] = []
        for t in 0..<min(s.trackCount, s.lanes.count) {
            lanes += [("lane\(t).l", cpp.laneL[t]), ("lane\(t).r", cpp.laneR[t])]
        }
        let input = (l: inputs.flatMap(\.l), r: inputs.flatMap(\.r))
        Fixture.expect("pass3", F.fixtureKey(function, label), l: cpp.masterL, r: cpp.masterR,
                       made: schedule(s).made(unit: "pass3", type: nil, sampleRate: sr, input: input, notes: label),
                       extra: [("peaks", flat(cpp.peaks))], hashOnly: lanes, sourceLocation: sourceLocation)
    }

    // MARK: fixture proofs (rulings 17 and 24)

    static func proofSeries() -> (l: [Float], r: [Float], made: FixtureMade, peaks: [Float],
                                  lanes: [(name: String, samples: [Float])]) {
        var s = Scenario()
        s.modRows = 3
        let inputs = inputs(s)
        let cp = renderCpp(s, inputs: inputs).out
        let input = (l: inputs.flatMap(\.l), r: inputs.flatMap(\.r))
        let lanes = (0..<s.trackCount).flatMap { t in [("lane\(t).l", cp.laneL[t]), ("lane\(t).r", cp.laneR[t])] }
        return (cp.masterL, cp.masterR, schedule(s).made(unit: "pass3", type: nil, sampleRate: sr, input: input),
                cp.peaks.flatMap { $0.prefix(s.trackCount) }, lanes)
    }

    @Test("pass3 fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func pass3PerturbationProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofSeries()
        FixtureProof.perturbation("pass3", "modRowsShort/modRows 3", l: p.l, r: p.r, made: p.made,
                                  extra: [("peaks", p.peaks)], hashOnly: p.lanes)
    }

    @Test("pass3 fixtures: one changed sample outside the capture fails here")
    func pass3SingleSampleProof() {
        guard !Fixture.recording else { return }
        let p = Self.proofSeries()
        FixtureProof.singleSample("pass3", "modRowsShort/modRows 3", l: p.l, r: p.r, made: p.made,
                                  extra: [("peaks", p.peaks)], hashOnly: p.lanes)
    }

    // MARK: tests

    @Test("processTracks against the pass 3 fixtures", arguments: [6, 4])
    func processTracksMatchesSwiftPass3(trackCount: Int) {
        var s = Scenario()
        s.trackCount = trackCount
        s.sends = [12: [(2, false), (5, false)], 13: [(2, true)], 30: [(5, true), (0, false)], 41: [(0, true)]]
        _ = Self.check(s, "trackCount \(trackCount)")

        // Odd block sizes, oversize included (chunked gates).
        var odd = s
        odd.blocks = 24
        odd.frames = { [100, 1, 4096, 333, 6000][$0 % 5] }
        odd.sends = [3: [(1, false)], 7: [(1, true), (3, false)], 11: [(3, true)]]
        _ = Self.check(odd, "odd sizes trackCount \(trackCount)")
    }

    @Test("rows past modRows are NULL")
    func modRowsShort() {
        var s = Scenario()
        s.modRows = 3
        _ = Self.check(s, "modRows 3")
        var none = s
        none.modRows = 0
        _ = Self.check(none, "modRows 0")
    }

    @Test("sumMask keeps masked tracks, their reverb tails too, out of the master")
    func sumMaskKeepsTailsOut() {
        let masks: [[Bool]?] = [nil, [true, false, true, false, true, true], [false, true, false]]
        var masters: [[Float]] = []
        for mask in masks {
            var s = Scenario()
            s.sumMask = mask
            // Lanes 1 and 3 go silent at block 20: from then on they carry
            // only their reverb (and delay) tails.
            s.silenceFrom = [1: 20, 3: 20]
            let cp = Self.check(s, "mask \(String(describing: mask))")
            let tailFrom = 30 * 512
            for t in [1, 3] {
                #expect(Self.peakDB(cp.laneL[t], from: tailFrom) > -80, "lane \(t) tail rings in its buffer")
            }
            // The master is the sum of the unmasked lanes only.
            var sumL = [Float](repeating: 0, count: cp.masterL.count)
            for t in 0..<6 where mask == nil || t >= mask!.count || mask![t] {
                for i in sumL.indices { sumL[i] = cp.laneL[t][i] + sumL[i] }
            }
            #expect(Self.same(sumL, cp.masterL), "master = sum of the unmasked lanes")
            masters.append(cp.masterL)
        }
        #expect(!Self.same(masters[0], masters[1]) && !Self.same(masters[1], masters[2]), "the masks matter")
    }

    @Test("a NaN block: that lane's peak ignores the NaN, the others equal vDSP_maxmgv")
    func peaksIgnoreNaN() {
        var s = Scenario()
        // Lane 2 plain (filter only, no delay, no reverb), so its output
        // holds the NaN alone and finite samples elsewhere.
        s.lanes[2] = LaneSetup(controls: F.controls())
        s.blocks = 12
        s.nan = (lane: 2, block: 5, frame: 100)
        let cp = Self.check(s, "NaN", peaksToo: false)
        for b in 0..<s.blocks {
            for t in 0..<6 where !(t == 2 && b == 5) {
                let want = Self.vdspPeak(cp, lane: t, block: b, frames: s.frames)
                #expect(want.bitPattern == cp.peaks[b][t].bitPattern,
                        "lane \(t) block \(b): \(cp.peaks[b][t]), vDSP_maxmgv \(want)")
            }
        }
        var expected: Float = 0
        for i in (5 * 512)..<(6 * 512) {
            for x in [cp.laneL[2][i], cp.laneR[2][i]] where !x.isNaN { expected = max(expected, abs(x)) }
        }
        #expect(cp.laneL[2][5 * 512 + 100].isNaN, "the NaN reached the lane output")
        #expect(cp.peaks[5][2] == expected && expected > 0, "NaN ignored: \(cp.peaks[5][2]) vs \(expected)")
    }

    @Test("an infinite sample: every peak equals vDSP_maxmgv", arguments: [Float.infinity, -Float.infinity])
    func peaksInfinite(value: Float) {
        var s = Scenario()
        s.lanes[2] = LaneSetup(controls: F.controls())
        s.blocks = 12
        s.spike = (lane: 2, block: 5, frame: 100, value: value)
        let cp = Self.check(s, "inf \(value)")
        #expect(cp.laneL[2][5 * 512 + 100] == value, "the infinity reached the lane output")
        #expect(cp.peaks[5][2] == .infinity)
    }

    /// trackCount past GDSP_MAX_TRACKS: 7-entry tables with a sentinel
    /// seventh buffer and 7 peaks; the seventh is never touched and the
    /// master equals the six-track render.
    @Test("trackCount is clamped to GDSP_MAX_TRACKS", arguments: [Int32(7), Int32.max])
    func trackCountClamped(count: Int32) {
        let s = Scenario()
        let inputs = Self.inputs(s)
        let six = Self.renderCpp(s, inputs: inputs).out
        let rig = CppRig(s, cap: 512)
        let tL = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 7)
        let tR = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 7)
        let extraL = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let extraR = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let peaks = UnsafeMutablePointer<Float>.allocate(capacity: 7)
        defer { tL.deallocate(); tR.deallocate(); extraL.deallocate(); extraR.deallocate(); peaks.deallocate() }
        extraL.initialize(repeating: 0.25, count: 512)
        extraR.initialize(repeating: -0.25, count: 512)
        for t in 0..<6 { tL[t] = rig.bufL[t]; tR[t] = rig.bufR[t] }
        tL[6] = extraL
        tR[6] = extraR
        rig.block.pointee.left = UnsafePointer(tL)
        rig.block.pointee.right = UnsafePointer(tR)
        rig.block.pointee.peaks = peaks
        rig.block.pointee.trackCount = count
        var masterL: [Float] = []
        var start = 0
        for b in 0..<s.blocks {
            for t in 0..<6 {
                for i in 0..<512 { rig.bufL[t][i] = inputs[t].l[start + i]; rig.bufR[t][i] = inputs[t].r[start + i] }
            }
            peaks[6] = 42
            let table = Self.table(s, block: b)
            rig.process(frames: 512, table: table)
            withExtendedLifetime(table) {}
            masterL += UnsafeBufferPointer(start: rig.masterL, count: 512)
            #expect(peaks[6] == 42, "block \(b): peaks[6] written")
            start += 512
        }
        #expect((0..<512).allSatisfy { extraL[$0] == 0.25 && extraR[$0] == -0.25 }, "seventh buffer touched")
        #expect(Self.same(masterL, six.masterL), "master differs from the six-track render")
        #expect(Self.peakDB(masterL) > -40)
    }

    @Test("bad blocks are no-ops")
    func badBlocks() {
        var s = Scenario()
        s.blocks = 1
        let rig = CppRig(s, cap: 512)
        for t in 0..<6 { rig.bufL[t][0] = 0.5 }
        rig.masterL[0] = 7
        let table = ModOffsetTable(trackCount: 6)
        rig.process(frames: 0, table: table)
        rig.process(frames: -3, table: table)
        gdsp_fx_process_tracks(rig.fx, nil)
        gdsp_fx_process_tracks(nil, rig.block)
        var b = rig.block.pointee
        b.frames = 512
        b.masterL = nil
        gdsp_fx_process_tracks(rig.fx, &b)
        #expect(rig.masterL[0] == 7 && rig.bufL[0][0] == 0.5, "nothing ran")

        // Nil lane tables: no-op.
        b = rig.block.pointee
        b.frames = 512
        b.left = nil
        gdsp_fx_process_tracks(rig.fx, &b)
        b = rig.block.pointee
        b.frames = 512
        b.right = nil
        gdsp_fx_process_tracks(rig.fx, &b)
        #expect(rig.masterL[0] == 7 && rig.bufL[0][0] == 0.5, "nil tables: nothing ran")

        // Negative trackCount: the master is cleared, no lane runs.
        b = rig.block.pointee
        b.frames = 512
        b.trackCount = -1
        for t in 0..<6 { rig.peaks[t] = -1 }
        gdsp_fx_process_tracks(rig.fx, &b)
        #expect(rig.masterL[0] == 0 && rig.bufL[0][0] == 0.5, "negative trackCount: master cleared only")
        #expect((0..<6).allSatisfy { rig.peaks[$0] == -1 }, "negative trackCount: no peak written")
        var probe = GDSPReverbProbe()
        gdsp_fx_reverb_probe(rig.fx, 0, &probe)
        #expect(probe.processedFrames == 0)

        // A nil lane entry: that lane is skipped with peak 0, the others run.
        let tL = UnsafeMutablePointer<UnsafeMutablePointer<Float>?>.allocate(capacity: 6)
        defer { tL.deallocate() }
        for t in 0..<6 { tL[t] = rig.bufL[t] }
        tL[1] = nil
        rig.bufL[1][0] = 0.5
        b = rig.block.pointee
        b.frames = 512
        b.left = UnsafePointer(tL)
        for t in 0..<6 { rig.peaks[t] = -1 }
        gdsp_fx_process_tracks(rig.fx, &b)
        #expect(rig.peaks[1] == 0 && rig.bufL[1][0] == 0.5, "nil lane: skipped, peak 0")
        #expect(rig.peaks[0] > 0 && rig.peaks[2] >= 0, "other lanes ran")
        gdsp_fx_reverb_probe(rig.fx, 1, &probe)
        #expect(probe.processedFrames == 0)
        gdsp_fx_reverb_probe(rig.fx, 0, &probe)
        #expect(probe.processedFrames == 512)

        // Nil peaks: runs, writes no peak.
        b = rig.block.pointee
        b.frames = 512
        b.peaks = nil
        for t in 0..<6 { rig.peaks[t] = -1 }
        gdsp_fx_process_tracks(rig.fx, &b)
        #expect((0..<6).allSatisfy { rig.peaks[$0] == -1 }, "nil peaks: none written")
        gdsp_fx_reverb_probe(rig.fx, 0, &probe)
        #expect(probe.processedFrames == 1024, "nil peaks: the lanes still ran")
        withExtendedLifetime(table) {}
    }

    @Test("processTracks does not allocate")
    func processTracksDoesNotAllocate() {
        var s = Scenario()
        s.sumMask = [true, false, true, true, false, true]
        let rig = CppRig(s, cap: 512)
        let input = F.input(frames: 512, seed: 11)
        let srcL = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let srcR = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { srcL.deallocate(); srcR.deallocate() }
        for k in 0..<512 { srcL[k] = input.l[k]; srcR[k] = input.r[k] }
        let lanes = UnsafeMutablePointer<UnsafeMutablePointer<Float>>.allocate(capacity: 12)
        defer { lanes.deallocate() }
        for t in 0..<6 { lanes[t] = rig.bufL[t]; lanes[6 + t] = rig.bufR[t] }
        let fx = rig.fx
        let block = rig.block
        let table = Self.table(s, block: 3)
        block.pointee.frames = 512
        block.pointee.modBase = table.fxRow(track: 0)
        block.pointee.modStride = Int32(table.stride)
        block.pointee.modRows = Int32(table.trackCount)
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for i in 0..<200 {
            if i % 7 == 0 { gdsp_fx_reverb_set_send(fx, Int32(i % 6), (i / 7) % 2 == 0 ? 0 : 1) }
            for t in 0..<6 {
                lanes[t].update(from: srcL, count: 512)
                lanes[6 + t].update(from: srcR, count: 512)
            }
            gdsp_fx_process_tracks(fx, block)
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
        #expect(Self.peakDB(Array(UnsafeBufferPointer(start: rig.masterL, count: 512))) > -40)
    }
}
