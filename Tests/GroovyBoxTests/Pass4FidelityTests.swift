import Testing
import Foundation
import Accelerate
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 4, Task 11: pass 4 as one C++ call (`gdsp_master_process`:
/// the master lane's FILTER -> CRUSH -> STUTTER, the master bus, the
/// portable soft clip, the master peaks and the copy to the device buffers)
/// against the chain's own reference pass 4 (`MasterBusChain.processPass4`
/// in `referenceMode`, ruling 20: the Swift code the callback runs there,
/// over a reference-mode `TrackFXChain`, the Swift effects,
/// `PortableTanh.softClip`, `vDSP_maxmgv` and `memcpy`). Master buffers,
/// output copies, the meter peaks and the gain-reduction meters are bit
/// identical.
///
/// One exception (ruling 16): on a block with a NaN in the master the
/// reference's `vDSP_maxmgv` and the C++ peak (NaN ignored) may differ, so
/// the peaks of NaN blocks are never compared (`peaksIgnoreNaN` pins the C++
/// value instead); Task 15's whole-app comparisons must skip the meters on
/// NaN blocks too.
@Suite("Pass 4 fidelity")
struct Pass4FidelityTests {
    typealias M = MasterFidelity
    typealias C = MasterChainFidelityTests
    typealias F = TrackFXFidelity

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
        var stepSamples: Int = Pass4FidelityTests.step120
        var publish: ((MasterBusChain) -> Void)? = nil
    }

    struct Output {
        var master = M.Render(l: [], r: [], probes: [])
        var out = M.Render(l: [], r: [], probes: [])
        var peaks: [(Float, Float)] = []
        var gr: [[Float]] = []
    }

    /// The two sides: a reference-mode and a C++ `TrackFXChain` with the
    /// same master-lane controls, and a `MasterChainPair` (reference-mode
    /// Swift chain, C++ bus). `fx` false passes `fx = NULL` on the C++ side
    /// and runs the Swift side with a reference lane whose controls are all
    /// off (a passthrough); `out` false passes NULL device buffers.
    final class Rig {
        let rate: Int
        let refFX: TrackFXChain
        /// The Swift side's lane for `fx` false: every control off.
        let refFXOff: TrackFXChain
        let cppFX: TrackFXChain
        let pair: MasterChainPair
        /// The Swift side's master buffers and meter (`processPass4`).
        let swiftMaster: TrackBuffers
        let meter = MeterState()
        let outL: UnsafeMutablePointer<Float>
        let outR: UnsafeMutablePointer<Float>
        let swiftOutL: UnsafeMutablePointer<Float>
        let swiftOutR: UnsafeMutablePointer<Float>
        let peaks: UnsafeMutablePointer<Float>
        let cap = 4096

        init(_ effects: [MasterBusEffect], rate: Int = 44100, controls: FXControls = Pass4FidelityTests.laneControls) {
            self.rate = rate
            refFX = TrackFXChain(sampleRate: rate)
            refFX.referenceMode = true
            refFXOff = TrackFXChain(sampleRate: rate)
            refFXOff.referenceMode = true
            cppFX = TrackFXChain(sampleRate: rate)
            refFX.adopt(lane: TrackFXChain.masterLane, controls)
            cppFX.adopt(lane: TrackFXChain.masterLane, controls)
            pair = MasterChainPair(effects, rate: rate)
            swiftMaster = TrackBuffers(tracks: 1, capacity: cap)
            outL = .allocate(capacity: cap)
            outR = .allocate(capacity: cap)
            swiftOutL = .allocate(capacity: cap)
            swiftOutR = .allocate(capacity: cap)
            peaks = .allocate(capacity: 2)
        }

        deinit {
            outL.deallocate()
            outR.deallocate()
            swiftOutL.deallocate()
            swiftOutR.deallocate()
            peaks.deallocate()
        }

        /// One block through both sides.
        func block(_ l: [Float], _ r: [Float], stepSamples: Int, fx: Bool = true,
                   out: Bool = true, into o: inout (swift: Output, cpp: Output)) {
            let n = l.count
            precondition(n <= cap)
            // Swift: the chain's reference pass 4, as the callback runs it.
            let sl = swiftMaster.left(0).baseAddress!, sr = swiftMaster.right(0).baseAddress!
            sl.update(from: l, count: n)
            sr.update(from: r, count: n)
            swiftOutL.update(repeating: 7, count: n)
            swiftOutR.update(repeating: 7, count: n)
            meter.writePeak(index: MeterState.masterLeftIndex, value: 42)
            meter.writePeak(index: MeterState.masterRightIndex, value: 42)
            pair.chain.processPass4(master: swiftMaster, frames: n, stepSamples: stepSamples,
                                    fxChain: fx ? refFX : refFXOff, outLeft: swiftOutL, outRight: swiftOutR,
                                    meter: meter)
            o.swift.peaks.append((meter.readPeak(index: MeterState.masterLeftIndex),
                                  meter.readPeak(index: MeterState.masterRightIndex)))
            o.swift.out.l += UnsafeBufferPointer(start: swiftOutL, count: n)
            o.swift.out.r += UnsafeBufferPointer(start: swiftOutR, count: n)
            o.swift.master.l += UnsafeBufferPointer(start: sl, count: n)
            o.swift.master.r += UnsafeBufferPointer(start: sr, count: n)
            o.swift.gr.append(pair.swiftGR)

            // C++.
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
            o.cpp.master.l += cl
            o.cpp.master.r += cr
            o.cpp.out.l += UnsafeBufferPointer(start: outL, count: n)
            o.cpp.out.r += UnsafeBufferPointer(start: outR, count: n)
            o.cpp.peaks.append((peaks[0], peaks[1]))
            o.cpp.gr.append(pair.cppGR)
            pair.endBlock()
        }

        func run(_ steps: [Step], input: (l: [Float], r: [Float]), fx: Bool = true, out: Bool = true)
            -> (swift: Output, cpp: Output) {
            var o = (swift: Output(), cpp: Output())
            var start = 0
            for st in steps {
                if let p = st.publish { pair.publish(p) }
                block(Array(input.l[start..<(start + st.frames)]), Array(input.r[start..<(start + st.frames)]),
                      stepSamples: st.stepSamples, fx: fx, out: out, into: &o)
                start += st.frames
            }
            return o
        }
    }

    /// Bit for bit: master, outputs, peaks and meters.
    static func expectIdentical(_ o: (swift: Output, cpp: Output), out: Bool = true, _ label: String,
                                sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(M.strictlyIdentical(o.swift.master, o.cpp.master),
                "\(label): master \(F.compare(o.swift.master, o.cpp.master).peakDiffDB) dB",
                sourceLocation: sourceLocation)
        if out {
            #expect(M.strictlyIdentical(o.swift.out, o.cpp.out), "\(label): device buffers",
                    sourceLocation: sourceLocation)
        }
        let sp = o.swift.peaks.flatMap { [$0.0.bitPattern, $0.1.bitPattern] }
        let cp = o.cpp.peaks.flatMap { [$0.0.bitPattern, $0.1.bitPattern] }
        #expect(sp == cp, "\(label): peaks", sourceLocation: sourceLocation)
        #expect(o.swift.gr.map { $0.map(\.bitPattern) } == o.cpp.gr.map { $0.map(\.bitPattern) },
                "\(label): gain-reduction meters", sourceLocation: sourceLocation)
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

    @Test("Pass 4 equals the reference pass 4: lane FX, full chain, BPM change at block 60")
    func processMasterMatchesSwiftPass4() {
        var steps = (0..<120).map { i in Step(frames: 512, stepSamples: i < 60 ? Self.step120 : Self.step97) }
        steps[0].publish = Self.allOn
        steps[30].publish = { $0.edit { $0.setBypass(true, at: C.valveIdx, resetOnEnable: true) } }
        steps[40].publish = { $0.edit { $0.setBypass(false, at: C.valveIdx, resetOnEnable: true) } }
        let input = M.hot(frames: 120 * 512)
        let rig = Rig(C.sixStages())
        let o = rig.run(steps, input: input)
        Self.expectIdentical(o, "full")
        #expect(Self.audible(o.cpp.out))
        #expect(o.cpp.gr.contains { $0[0] > 0 }, "the compressor engaged")
        // Non-vacuity: the master lane changed the result (the same render
        // without it differs), and the chain did (the bus ran every frame).
        let noLane = Rig(C.sixStages()).run(steps, input: input, fx: false)
        Self.expectIdentical(noLane, "no lane")
        #expect(F.compare(o.cpp.master, noLane.cpp.master).peakDiffDB > -40, "the master lane engaged")
        #expect(rig.pair.busProbe.processedFrames == Int64(120 * 512))
        // The stutter's grid moved with the BPM: blocks after 60 differ
        // from a render held at 120.
        let held = Rig(C.sixStages()).run(steps.map { var s = $0; s.stepSamples = Self.step120; return s },
                                          input: input)
        Self.expectIdentical(held, "held at 120")
        let tail = M.Render(l: Array(o.cpp.master.l[(60 * 512)...]), r: Array(o.cpp.master.r[(60 * 512)...]), probes: [])
        let heldTail = M.Render(l: Array(held.cpp.master.l[(60 * 512)...]),
                                r: Array(held.cpp.master.r[(60 * 512)...]), probes: [])
        #expect(F.compare(tail, heldTail).peakDiffDB > -40, "the BPM change reached the stutter")
    }

    /// The callback's pass 4 as it was before Task 14 (frozen here, Task 13
    /// review 3): the master lane through `fxChain.process`, the chain's
    /// `process(leftPointer:...)`, the portable soft clip, `vDSP_maxmgv`
    /// into the meter and `memcpy` to the device buffers. An independent
    /// reference for `processPass4`'s reference path, which replaced it.
    static func frozenCallbackPass4(masterL: UnsafeMutablePointer<Float>, masterR: UnsafeMutablePointer<Float>,
                                    frameCount: Int, stepSamples: Int, fxChain: TrackFXChain,
                                    masterBusChain: MasterBusChain, meterState: MeterState,
                                    leftPtr: UnsafeMutablePointer<Float>, rightPtr: UnsafeMutablePointer<Float>) {
        fxChain.process(lane: TrackFXChain.masterLane, leftPointer: masterL, rightPointer: masterR,
                        count: frameCount, stepSamples: stepSamples,
                        modulation: nil, voices: nil)

        masterBusChain.process(leftPointer: masterL, rightPointer: masterR,
                               frameCount: frameCount, sampleRate: Const.sampleRate)

        PortableTanh.softClip(masterL, count: frameCount)
        PortableTanh.softClip(masterR, count: frameCount)

        var masterLeftPeak: Float = 0
        var masterRightPeak: Float = 0
        vDSP_maxmgv(masterL, 1, &masterLeftPeak, vDSP_Length(frameCount))
        vDSP_maxmgv(masterR, 1, &masterRightPeak, vDSP_Length(frameCount))
        meterState.writePeak(index: MeterState.masterLeftIndex, value: masterLeftPeak)
        meterState.writePeak(index: MeterState.masterRightIndex, value: masterRightPeak)

        memcpy(leftPtr, masterL, frameCount * MemoryLayout<Float>.size)
        memcpy(rightPtr, masterR, frameCount * MemoryLayout<Float>.size)
    }

    @Test("The reference pass 4 equals the frozen pre-Task-14 callback pass 4")
    func referencePass4EqualsFrozenCallback() {
        func side() -> (chain: MasterBusChain, fx: TrackFXChain, master: TrackBuffers, meter: MeterState,
                        outL: [Float], outR: [Float]) {
            let chain = MasterBusChain()
            chain.referenceMode = true
            chain.effects = C.sixStages()
            let fx = TrackFXChain(sampleRate: 44100)
            fx.referenceMode = true
            fx.adopt(lane: TrackFXChain.masterLane, Self.laneControls)
            return (chain, fx, TrackBuffers(tracks: 1, capacity: 512), MeterState(),
                    [Float](repeating: 0, count: 512), [Float](repeating: 0, count: 512))
        }
        var a = side(), b = side()
        let input = M.hot(frames: 120 * 512)
        var outA: [Float] = [], outB: [Float] = [], peaksA: [UInt32] = [], peaksB: [UInt32] = []
        for blk in 0..<120 {
            for c in [a.chain, b.chain] {
                if blk == 0 { Self.allOn(c) }
                if blk == 30 { c.edit { $0.setBypass(true, at: C.valveIdx, resetOnEnable: true) } }
                if blk == 40 { c.edit { $0.setBypass(false, at: C.valveIdx, resetOnEnable: true) } }
            }
            let step = blk < 60 ? Self.step120 : Self.step97
            for m in [a.master, b.master] {
                m.left(0).baseAddress!.update(from: Array(input.l[(blk * 512)..<((blk + 1) * 512)]), count: 512)
                m.right(0).baseAddress!.update(from: Array(input.r[(blk * 512)..<((blk + 1) * 512)]), count: 512)
            }
            a.outL.withUnsafeMutableBufferPointer { l in
                a.outR.withUnsafeMutableBufferPointer { r in
                    a.chain.processPass4(master: a.master, frames: 512, stepSamples: step, fxChain: a.fx,
                                         outLeft: l.baseAddress!, outRight: r.baseAddress!, meter: a.meter)
                }
            }
            b.outL.withUnsafeMutableBufferPointer { l in
                b.outR.withUnsafeMutableBufferPointer { r in
                    Self.frozenCallbackPass4(masterL: b.master.left(0).baseAddress!,
                                             masterR: b.master.right(0).baseAddress!,
                                             frameCount: 512, stepSamples: step, fxChain: b.fx,
                                             masterBusChain: b.chain, meterState: b.meter,
                                             leftPtr: l.baseAddress!, rightPtr: r.baseAddress!)
                }
            }
            outA += a.outL + a.outR + Array(a.master.left(0)) + Array(a.master.right(0))
            outB += b.outL + b.outR + Array(b.master.left(0)) + Array(b.master.right(0))
            for (m, p) in [(a.meter, 0), (b.meter, 1)] {
                let v = [m.readPeak(index: MeterState.masterLeftIndex).bitPattern,
                         m.readPeak(index: MeterState.masterRightIndex).bitPattern]
                if p == 0 { peaksA += v } else { peaksB += v }
            }
        }
        #expect(outA.contains { abs($0) > 0.01 }, "audible")
        #expect(outA.map(\.bitPattern) == outB.map(\.bitPattern), "the reference pass 4 left the frozen body")
        #expect(peaksA == peaksB, "peaks")
        #expect(a.chain.busProbe().processedFrames == 0 && b.chain.busProbe().processedFrames == 0,
                "both sides are the Swift reference")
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
        let rig = Rig(C.sixStages(rate: rate), rate: rate, controls: Self.shortStutterControls)
        let o = rig.run(steps, input: input)
        Self.expectIdentical(o, "\(size) frames @ \(rate)")
        #expect(Self.audible(o.cpp.out))
        #expect(rig.pair.busProbe.processedFrames == Int64(count * size))
        // Non-vacuity (Task 11 review): the stutter played, and the BPM
        // change reached it: the same run held at the first step length
        // differs after the change.
        let held = Rig(C.sixStages(rate: rate), rate: rate, controls: Self.shortStutterControls)
            .run(steps.map { var s = $0; s.stepSamples = first; return s }, input: input)
        let half = (count / 2) * size
        let tail = M.Render(l: Array(o.cpp.master.l[half...]), r: Array(o.cpp.master.r[half...]), probes: [])
        let heldTail = M.Render(l: Array(held.cpp.master.l[half...]), r: Array(held.cpp.master.r[half...]), probes: [])
        #expect(F.compare(tail, heldTail).peakDiffDB > -40, "\(size) @ \(rate): the BPM change reached the stutter")
        let noStutter = Rig(C.sixStages(rate: rate), rate: rate, controls: F.controls {
            $0.filterOn = true; $0.filterFreq = 3200; $0.filterRes = 3
            $0.crushOn = true; $0.crushBits = 10; $0.crushRate = 2
        }).run(steps, input: input)
        #expect(F.compare(o.cpp.master, noStutter.cpp.master).peakDiffDB > -40, "\(size) @ \(rate): the stutter played")
    }

    @Test("fx NULL skips the master lane: equal to Swift pass 4 without it")
    func fxNullSkipsMasterLane() {
        var steps = (0..<40).map { _ in Step(frames: 512) }
        steps[0].publish = Self.allOn
        let input = M.hot(frames: 40 * 512)
        let o = Rig(C.sixStages()).run(steps, input: input, fx: false)
        Self.expectIdentical(o, "fx NULL")
        // The lane's controls were on: with fx the render differs.
        let withLane = Rig(C.sixStages()).run(steps, input: input)
        #expect(F.compare(o.cpp.master, withLane.cpp.master).peakDiffDB > -40)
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
        Self.expectIdentical(o, out: false, "out NULL")
        // The device buffers keep the sentinel the rig wrote before each block.
        #expect((o.cpp.out.l + o.cpp.out.r).allSatisfy { $0 == 7 }, "device buffers untouched")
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
        #expect(M.strictlyIdentical(o.swift.master, o.cpp.master))
        #expect(o.cpp.master.l[5 * 512 + 100].isNaN, "the NaN reached the soft-clipped master")
        for b in 0..<12 {
            #expect(o.swift.peaks[b].1.bitPattern == o.cpp.peaks[b].1.bitPattern, "right, block \(b)")
            if b != 5 {
                #expect(o.swift.peaks[b].0.bitPattern == o.cpp.peaks[b].0.bitPattern, "left, block \(b)")
            }
        }
        var expected: Float = 0
        for i in (5 * 512)..<(6 * 512) where !o.cpp.master.l[i].isNaN { expected = max(expected, abs(o.cpp.master.l[i])) }
        #expect(o.cpp.peaks[5].0 == expected && expected > 0, "NaN ignored: \(o.cpp.peaks[5].0) vs \(expected)")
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
