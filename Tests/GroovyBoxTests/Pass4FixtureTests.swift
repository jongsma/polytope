import Testing
import Foundation
import Accelerate
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 4, Task 11: pass 4 as one C++ call (`gdsp_master_process`:
/// the master lane's FILTER -> CRUSH -> STUTTER, the master bus, the
/// portable soft clip, the master peaks and the copy to the device buffers)
/// against the stored `pass4` fixtures: the device output, the meter peaks
/// and the gain-reduction meters per block. The device buffers hold the
/// master, and each peak equals `vDSP_maxmgv` over its block of the master,
/// except on a block with a NaN, where the C++ peak ignores the NaN (ruling
/// 16, `peaksIgnoreNaN`).
@Suite("Pass 4 fixtures")
struct Pass4FixtureTests {
    typealias M = MasterRender
    typealias C = MasterChainFixtureTests
    typealias F = TrackFXRender

    static let step120 = 5512
    static let step97 = 6818

    /// The master lane's controls: filter, crush and stutter all on.
    static let laneControls = F.controls {
        $0.filterOn = true; $0.filterFreq = 3200; $0.filterRes = 3
        $0.crushOn = true; $0.crushBits = 10; $0.crushRate = 2
        $0.stutterOn = true; $0.stutterLen = 2
    }

    /// One block: its frames, its step length, and a chain publish before it.
    struct Step {
        var frames: Int
        var stepSamples: Int = Pass4FixtureTests.step120
        var publish: ((MasterBusChain) -> Void)? = nil
    }

    struct Output {
        var master = M.Render(l: [], r: [], probes: [])
        var out = M.Render(l: [], r: [], probes: [])
        var peaks: [(Float, Float)] = []
        var gr: [[Float]] = []
        /// The run as the fixture schedule records it (`Rig.run`).
        var made: FixtureMade?
        var input: (l: [Float], r: [Float]) = ([], [])
    }

    /// A C++ `TrackFXChain` holding the master-lane controls and a
    /// `MasterChainPair` (the chain publishes, its captures feed the C++
    /// bus). `fx` false passes `fx = NULL`; `out` false passes NULL device
    /// buffers.
    final class Rig {
        let rate: Int
        let controls: FXControls
        let cppFX: TrackFXChain
        let pair: MasterChainPair
        let outL: UnsafeMutablePointer<Float>
        let outR: UnsafeMutablePointer<Float>
        let peaks: UnsafeMutablePointer<Float>
        let cap = 4096

        init(_ effects: [MasterStage], rate: Int = 44100, controls: FXControls = Pass4FixtureTests.laneControls) {
            self.rate = rate
            self.controls = controls
            cppFX = TrackFXChain(sampleRate: rate)
            cppFX.adopt(lane: TrackFXChain.masterLane, controls)
            pair = MasterChainPair(effects, rate: rate)
            outL = .allocate(capacity: cap)
            outR = .allocate(capacity: cap)
            peaks = .allocate(capacity: 2)
        }

        deinit {
            outL.deallocate()
            outR.deallocate()
            peaks.deallocate()
        }

        /// One block through `gdsp_master_process`.
        func block(_ l: [Float], _ r: [Float], stepSamples: Int, fx: Bool = true,
                   out: Bool = true, into o: inout Output) {
            let n = l.count
            precondition(n <= cap)
            pair.adoptPending()
            var cl = l, cr = r
            outL.update(repeating: 7, count: n)
            outR.update(repeating: 7, count: n)
            peaks[0] = 42; peaks[1] = 42
            cl.withUnsafeMutableBufferPointer { lp in
                cr.withUnsafeMutableBufferPointer { rp in
                    var blk = GDSPMasterBlock(frames: Int32(n), stepSamples: Int32(stepSamples),
                                              masterL: lp.baseAddress, masterR: rp.baseAddress,
                                              outL: out ? outL : nil, outR: out ? outR : nil, peaks: peaks)
                    gdsp_master_process(pair.bus, fx ? cppFX.handle : nil, &blk)
                }
            }
            o.master.l += cl
            o.master.r += cr
            o.out.l += UnsafeBufferPointer(start: outL, count: n)
            o.out.r += UnsafeBufferPointer(start: outR, count: n)
            o.peaks.append((peaks[0], peaks[1]))
            o.gr.append(pair.cppGR)
            pair.endBlock()
        }

        func run(_ steps: [Step], input: (l: [Float], r: [Float]), fx: Bool = true, out: Bool = true) -> Output {
            var o = Output()
            var start = 0
            var sched = FixtureSchedule()
            for (k, st) in steps.enumerated() {
                if let p = st.publish { pair.publish(p) }
                let cfg = C.canonical(pair.chain.latestConfigForTesting)
                sched.block(frames: st.frames,
                            adopts: k == 0 ? "lane=" + FixtureCanon.controls(controls) + ";fx=\(fx);out=\(out);" + cfg
                                : (st.publish != nil ? cfg : nil),
                            mod: "step=\(st.stepSamples)")
                block(Array(input.l[start..<(start + st.frames)]), Array(input.r[start..<(start + st.frames)]),
                      stepSamples: st.stepSamples, fx: fx, out: out, into: &o)
                start += st.frames
            }
            o.made = sched.made(unit: "pass4", type: nil, sampleRate: rate, input: input)
            o.input = input
            return o
        }
    }

    /// `vDSP_maxmgv` over `n` samples of `a` from `start`.
    static func vdspPeak(_ a: [Float], _ start: Int, _ n: Int) -> Float {
        var p: Float = 0
        a.withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress! + start, 1, &p, vDSP_Length(n)) }
        return p
    }

    /// The device output pair (the master when `out` is NULL), the two
    /// peaks and the two meters per block against the `pass4` fixture; the
    /// device buffers hold the master; each block's peaks equal
    /// `vDSP_maxmgv` over the master (`frames` per block).
    static func expectFixture(_ o: Output, out: Bool = true, frames: [Int], _ label: String,
                              function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        if let made = o.made {
            let c = out ? o.out : o.master
            func flat(_ p: [(Float, Float)]) -> [Float] { p.flatMap { [$0.0, $0.1] } }
            Fixture.expect("pass4", F.fixtureKey(function, label), l: c.l, r: c.r, made: made,
                           extra: [("peaks", flat(o.peaks)), ("gr", o.gr.flatMap { $0 })],
                           input: o.input, sourceLocation: sourceLocation)
        }
        if out {
            #expect(M.strictlyIdentical(o.out, o.master), "\(label): device buffers hold the master",
                    sourceLocation: sourceLocation)
        }
        var start = 0, bad = 0
        for (b, n) in frames.enumerated() {
            let want = (vdspPeak(o.master.l, start, n), vdspPeak(o.master.r, start, n))
            if want.0.bitPattern != o.peaks[b].0.bitPattern || want.1.bitPattern != o.peaks[b].1.bitPattern {
                bad += 1
            }
            start += n
        }
        #expect(bad == 0, "\(label): peaks differ from vDSP_maxmgv in \(bad) blocks", sourceLocation: sourceLocation)
    }

    /// Every stage of the six un-bypassed with its hot settings.
    static func allOn(_ c: MasterBusChain) {
        c.updateParams(C.hotParams)
        c.edit { cfg in for i in 0..<6 { cfg.setBypass(false, at: i, resetOnEnable: true) } }
    }

    static func audible(_ r: M.Render) -> Bool {
        (r.l + r.r).contains { abs($0) > 0.01 }
    }

    // MARK: Tests

    static func fullSteps() -> [Step] {
        var steps = (0..<120).map { i in Step(frames: 512, stepSamples: i < 60 ? Self.step120 : Self.step97) }
        steps[0].publish = Self.allOn
        steps[30].publish = { $0.edit { $0.setBypass(true, at: C.valveIdx, resetOnEnable: true) } }
        steps[40].publish = { $0.edit { $0.setBypass(false, at: C.valveIdx, resetOnEnable: true) } }
        return steps
    }

    static func proofOutput() -> Output {
        Rig(C.sixStages()).run(fullSteps(), input: M.hot(frames: 120 * 512))
    }

    static func flatPeaks(_ o: Output) -> [Float] { o.peaks.flatMap { [$0.0, $0.1] } }

    @Test("pass4 fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func pass4PerturbationProof() {
        guard !Fixture.recording else { return }
        let o = Self.proofOutput()
        guard let made = o.made else { Issue.record("no schedule"); return }
        FixtureProof.perturbation("pass4", "processMasterMatchesSwiftPass4/full", l: o.out.l, r: o.out.r, made: made,
                                  extra: [("peaks", Self.flatPeaks(o)), ("gr", o.gr.flatMap { $0 })])
    }

    @Test("pass4 fixtures: one changed sample outside the capture fails here")
    func pass4SingleSampleProof() {
        guard !Fixture.recording else { return }
        let o = Self.proofOutput()
        guard let made = o.made else { Issue.record("no schedule"); return }
        FixtureProof.singleSample("pass4", "processMasterMatchesSwiftPass4/full", l: o.out.l, r: o.out.r, made: made,
                                  extra: [("peaks", Self.flatPeaks(o)), ("gr", o.gr.flatMap { $0 })])
    }

    @Test("Pass 4 against its fixtures: lane FX, full chain, BPM change at block 60")
    func processMasterMatchesSwiftPass4() {
        let steps = Self.fullSteps()
        let frames = steps.map(\.frames)
        let input = M.hot(frames: 120 * 512)
        let rig = Rig(C.sixStages())
        let o = rig.run(steps, input: input)
        Self.expectFixture(o, frames: frames, "full")
        #expect(Self.audible(o.out))
        #expect(o.gr.contains { $0[0] > 0 }, "the compressor engaged")
        // Non-vacuity: the master lane changed the result (the same render
        // without it differs), and the chain did (the bus ran every frame).
        let noLane = Rig(C.sixStages()).run(steps, input: input, fx: false)
        Self.expectFixture(noLane, frames: frames, "no lane")
        #expect(F.compare(o.master, noLane.master).peakDiffDB > -40, "the master lane engaged")
        #expect(rig.pair.busProbe.processedFrames == Int64(120 * 512))
        // The stutter's grid moved with the BPM: blocks after 60 differ
        // from a render held at 120.
        let held = Rig(C.sixStages()).run(steps.map { var s = $0; s.stepSamples = Self.step120; return s },
                                          input: input)
        Self.expectFixture(held, frames: frames, "held at 120")
        let tail = M.Render(l: Array(o.master.l[(60 * 512)...]), r: Array(o.master.r[(60 * 512)...]), probes: [])
        let heldTail = M.Render(l: Array(held.master.l[(60 * 512)...]),
                                r: Array(held.master.r[(60 * 512)...]), probes: [])
        #expect(F.compare(tail, heldTail).peakDiffDB > -40, "the BPM change reached the stutter")
    }

    /// The block-size test's lane: a one-step stutter, so at the short
    /// step lengths below it captures and loops within every case, even at
    /// 1 frame per block.
    static let shortStutterControls = F.controls {
        $0.filterOn = true; $0.filterFreq = 3200; $0.filterRes = 3
        $0.crushOn = true; $0.crushBits = 10; $0.crushRate = 2
        $0.stutterOn = true; $0.stutterLen = 1
    }

    @Test("Pass 4 at every block size from 1 to 4096 and at 44.1, 48 and 96 kHz",
          arguments: [1, 7, 64, 221, 512, 1000, 4096], [44_100, 48_000, 96_000])
    func blockSizesAndRates(size: Int, rate: Int) {
        let total = size == 1 ? 3000 : max(12_000, 3 * size)
        let count = total / size
        // Step lengths short enough for the stutter to loop in every case,
        // and to change mid-run (the BPM change).
        let first = 300, second = 371
        var steps = (0..<count).map { i in Step(frames: size, stepSamples: i < count / 2 ? first : second) }
        steps[0].publish = Self.allOn
        if count >= 3 {
            steps[count / 3].publish = { c in
                c.updateParams(["comp_threshold": -30, "tape_speed": 0, "xform_core": 1, "valve_tube": 4,
                                "bus_channels": 8, "lim_drive": 9])
                c.edit { $0.setBypass(true, at: C.tapeIdx, resetOnEnable: true) }
            }
            steps[2 * count / 3].publish = { $0.edit { $0.setBypass(false, at: C.tapeIdx, resetOnEnable: true) } }
        }
        let input = M.hot(frames: count * size)
        let rig = Rig(C.sixStages(), rate: rate, controls: Self.shortStutterControls)
        let o = rig.run(steps, input: input)
        Self.expectFixture(o, frames: steps.map(\.frames), "\(size) frames @ \(rate)")
        #expect(Self.audible(o.out))
        #expect(rig.pair.busProbe.processedFrames == Int64(count * size))
        // Non-vacuity (Task 11 review): the stutter played, and the BPM
        // change reached it: the same run held at the first step length
        // differs after the change.
        let held = Rig(C.sixStages(), rate: rate, controls: Self.shortStutterControls)
            .run(steps.map { var s = $0; s.stepSamples = first; return s }, input: input)
        let half = (count / 2) * size
        let tail = M.Render(l: Array(o.master.l[half...]), r: Array(o.master.r[half...]), probes: [])
        let heldTail = M.Render(l: Array(held.master.l[half...]), r: Array(held.master.r[half...]), probes: [])
        #expect(F.compare(tail, heldTail).peakDiffDB > -40, "\(size) @ \(rate): the BPM change reached the stutter")
        let noStutter = Rig(C.sixStages(), rate: rate, controls: F.controls {
            $0.filterOn = true; $0.filterFreq = 3200; $0.filterRes = 3
            $0.crushOn = true; $0.crushBits = 10; $0.crushRate = 2
        }).run(steps, input: input)
        #expect(F.compare(o.master, noStutter.master).peakDiffDB > -40, "\(size) @ \(rate): the stutter played")
    }

    @Test("fx NULL skips the master lane")
    func fxNullSkipsMasterLane() {
        var steps = (0..<40).map { _ in Step(frames: 512) }
        steps[0].publish = Self.allOn
        let input = M.hot(frames: 40 * 512)
        let o = Rig(C.sixStages()).run(steps, input: input, fx: false)
        Self.expectFixture(o, frames: steps.map(\.frames), "fx NULL")
        // The lane's controls were on: with fx the render differs.
        let withLane = Rig(C.sixStages()).run(steps, input: input)
        #expect(F.compare(o.master, withLane.master).peakDiffDB > -40)
        // And the C++ lane never ran: its stutter never captured.
        let rig = Rig(C.sixStages())
        _ = rig.run(steps, input: input, fx: false)
        var probe = GDSPFXLaneProbe()
        gdsp_fx_probe(rig.cppFX.handle, Int32(TrackFXChain.masterLane), &probe)
        #expect(probe.stutterCaptureCount == 0 && probe.stutterCaptured == 0 && probe.crushCounter == 0)
    }

    @Test("out NULL skips the copy; master and peaks still written")
    func outNullSkipsCopy() {
        var steps = (0..<20).map { _ in Step(frames: 512) }
        steps[0].publish = Self.allOn
        let input = M.hot(frames: 20 * 512)
        let o = Rig(C.sixStages()).run(steps, input: input, out: false)
        Self.expectFixture(o, out: false, frames: steps.map(\.frames), "out NULL")
        // The device buffers keep the sentinel the rig wrote before each block.
        #expect((o.out.l + o.out.r).allSatisfy { $0 == 7 }, "device buffers untouched")
        // One side NULL: only the other is written.
        let rig = Rig(C.sixStages())
        rig.pair.publish(Self.allOn)
        rig.pair.adoptPending()
        var l = Array(input.l[0..<512]), r = Array(input.r[0..<512])
        rig.outL.update(repeating: 7, count: 512)
        rig.outR.update(repeating: 7, count: 512)
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                var blk = GDSPMasterBlock(frames: 512, stepSamples: Int32(Self.step120),
                                          masterL: lp.baseAddress, masterR: rp.baseAddress,
                                          outL: rig.outL, outR: nil, peaks: rig.peaks)
                gdsp_master_process(rig.pair.bus, rig.cppFX.handle, &blk)
            }
        }
        #expect((0..<512).allSatisfy { rig.outL[$0].bitPattern == l[$0].bitPattern }, "left copied")
        #expect((0..<512).allSatisfy { rig.outR[$0] == 7 }, "right untouched")
        // And the other way round: outL NULL, outR set.
        var l2 = Array(input.l[512..<1024]), r2 = Array(input.r[512..<1024])
        rig.outL.update(repeating: 7, count: 512)
        rig.outR.update(repeating: 7, count: 512)
        l2.withUnsafeMutableBufferPointer { lp in
            r2.withUnsafeMutableBufferPointer { rp in
                var blk = GDSPMasterBlock(frames: 512, stepSamples: Int32(Self.step120),
                                          masterL: lp.baseAddress, masterR: rp.baseAddress,
                                          outL: nil, outR: rig.outR, peaks: rig.peaks)
                gdsp_master_process(rig.pair.bus, rig.cppFX.handle, &blk)
            }
        }
        #expect((0..<512).allSatisfy { rig.outL[$0] == 7 }, "left untouched")
        #expect((0..<512).allSatisfy { rig.outR[$0].bitPattern == r2[$0].bitPattern }, "right copied")
    }

    @Test("a NaN in the master: the peaks ignore it, the other channel equals vDSP_maxmgv")
    func peaksIgnoreNaN() {
        // An empty chain and no lane FX: the NaN passes the soft clip.
        let rig = Rig([], controls: F.controls())
        var input = M.hot(frames: 12 * 512)
        input.l[5 * 512 + 100] = .nan
        let o = rig.run((0..<12).map { _ in Step(frames: 512) }, input: input)
        #expect(o.master.l[5 * 512 + 100].isNaN, "the NaN reached the soft-clipped master")
        for b in 0..<12 {
            #expect(Self.vdspPeak(o.master.r, b * 512, 512).bitPattern == o.peaks[b].1.bitPattern, "right, block \(b)")
            if b != 5 {
                #expect(Self.vdspPeak(o.master.l, b * 512, 512).bitPattern == o.peaks[b].0.bitPattern,
                        "left, block \(b)")
            }
        }
        var expected: Float = 0
        for i in (5 * 512)..<(6 * 512) where !o.master.l[i].isNaN { expected = max(expected, abs(o.master.l[i])) }
        #expect(o.peaks[5].0 == expected && expected > 0, "NaN ignored: \(o.peaks[5].0) vs \(expected)")
        // The fixture (review of Tasks 5-6): the device output, the peaks
        // and the meters; the NaN block is flagged, so it gets a window.
        var sched = FixtureSchedule()
        for b in 0..<12 {
            sched.block(frames: 512, adopts: b == 0 ? "empty chain;lane off" : nil, mod: "step=\(Self.step120)",
                        flags: b == 5 ? "nan" : "")
        }
        func flat(_ p: [(Float, Float)]) -> [Float] { p.flatMap { [$0.0, $0.1] } }
        Fixture.expect("pass4", F.fixtureKey(#function, "NaN"), l: o.out.l, r: o.out.r,
                       made: sched.made(unit: "pass4", type: nil, sampleRate: 44100, input: input),
                       extra: [("peaks", flat(o.peaks)), ("gr", o.gr.flatMap { $0 })], input: input)
    }

    @Test("bad blocks are no-ops: NULL bus, NULL master, frames <= 0, NULL block")
    func badBlocks() {
        let rig = Rig(C.sixStages())
        rig.pair.publish(Self.allOn)
        rig.pair.adoptPending()
        var l = [Float](repeating: 0.5, count: 64), r = [Float](repeating: -0.5, count: 64)
        rig.outL.update(repeating: 7, count: 64)
        rig.peaks[0] = 42; rig.peaks[1] = 42
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                for (frames, ml, mr) in [(Int32(0), lp.baseAddress, rp.baseAddress), (-3, lp.baseAddress, rp.baseAddress),
                                         (64, nil, rp.baseAddress), (64, lp.baseAddress, nil)] {
                    var blk = GDSPMasterBlock(frames: frames, stepSamples: 5512, masterL: ml, masterR: mr,
                                              outL: rig.outL, outR: rig.outR, peaks: rig.peaks)
                    gdsp_master_process(rig.pair.bus, rig.cppFX.handle, &blk)
                }
                var blk = GDSPMasterBlock(frames: 64, stepSamples: 5512, masterL: lp.baseAddress, masterR: rp.baseAddress,
                                          outL: rig.outL, outR: rig.outR, peaks: rig.peaks)
                gdsp_master_process(nil, rig.cppFX.handle, &blk)
                gdsp_master_process(rig.pair.bus, rig.cppFX.handle, nil)
            }
        }
        #expect(l.allSatisfy { $0 == 0.5 } && r.allSatisfy { $0 == -0.5 }, "master untouched")
        #expect((0..<64).allSatisfy { rig.outL[$0] == 7 }, "out untouched")
        #expect(rig.peaks[0] == 42 && rig.peaks[1] == 42, "peaks untouched")
        #expect(rig.pair.busProbe.processedFrames == 0)
        // NULL peaks: the rest still runs.
        l.withUnsafeMutableBufferPointer { lp in
            r.withUnsafeMutableBufferPointer { rp in
                var blk = GDSPMasterBlock(frames: 64, stepSamples: 5512, masterL: lp.baseAddress, masterR: rp.baseAddress,
                                          outL: rig.outL, outR: rig.outR, peaks: nil)
                gdsp_master_process(rig.pair.bus, rig.cppFX.handle, &blk)
            }
        }
        #expect(rig.pair.busProbe.processedFrames == 64)
        #expect((0..<64).allSatisfy { rig.outL[$0].bitPattern == l[$0].bitPattern })
    }

    @Test("pass 4 allocates nothing: 200 blocks with publishes adopted, lane FX on, a BPM change")
    func processMasterDoesNotAllocate() {
        let types: [Int32] = [1, 2, 3, 4, 5, 6]
        let unit = types.withUnsafeBufferPointer { gdsp_master_unit_create($0.baseAddress, 6, 44100)! }
        let bus = gdsp_master_bus_create()!
        let fx = TrackFXChain(sampleRate: 44100)
        fx.adopt(lane: TrackFXChain.masterLane, Self.laneControls)
        defer {
            gdsp_master_bus_destroy(bus)
            gdsp_master_unit_destroy(unit)
        }
        let configs = UnsafeMutablePointer<GDSPMasterConfig>.allocate(capacity: 3)
        defer { configs.deallocate() }
        for v in 0..<3 {
            var c = MasterBusChain.Config(effects: C.sixStages(), bypass: Array(repeating: false, count: 6),
                                          resetGen: Array(repeating: 0, count: 6))
            c.chainGen = 1
            c.params = C.hotParams
            if v == 1 { c.bypass[C.valveIdx] = true }
            if v == 2 { c.resetGen[C.valveIdx] = 1 }
            (configs + v).initialize(to: GDSPMasterConfig(c))
        }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let oL = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let oR = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let peaks = UnsafeMutablePointer<Float>.allocate(capacity: 2)
        defer { l.deallocate(); r.deallocate(); oL.deallocate(); oR.deallocate(); peaks.deallocate() }
        let src = M.hot(frames: n)
        var peakSum: Float = 0
        src.l.withUnsafeBufferPointer { sl in
            src.r.withUnsafeBufferPointer { sr in
                gdsp_malloc_counter_begin()
                gdsp_alloc_counter_begin()
                for i in 0..<200 {
                    if i % 3 == 0 { gdsp_master_bus_adopt(bus, unit, configs + (i / 3) % 3) }
                    l.update(from: sl.baseAddress!, count: n)
                    r.update(from: sr.baseAddress!, count: n)
                    var blk = GDSPMasterBlock(frames: Int32(n), stepSamples: Int32(i < 100 ? Self.step120 : Self.step97),
                                              masterL: l, masterR: r, outL: oL, outR: oR, peaks: peaks)
                    gdsp_master_process(bus, fx.handle, &blk)
                    peakSum += peaks[0] + peaks[1]
                }
                let news = gdsp_alloc_counter_end()
                let mallocs = gdsp_malloc_counter_end()
                #expect(mallocs == 0, "malloc counter \(mallocs)")
                #expect(news == 0, "operator new counter \(news)")
            }
        }
        var p = GDSPMasterBusProbe()
        gdsp_master_bus_probe(bus, &p)
        #expect(p.processedFrames == Int64(200 * n))
        #expect(peakSum > 0)
        var lane = GDSPFXLaneProbe()
        gdsp_fx_probe(fx.handle, Int32(TrackFXChain.masterLane), &lane)
        #expect(lane.stutterCaptured != 0 || lane.stutterCaptureCount > 0, "the master lane ran")
    }
}
