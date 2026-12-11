import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 4, Task 13: `MasterBusChain` runs the C++ bus
/// (`MasterChainUnit` in the config slot, `gdsp_master_bus_adopt` after
/// every acquire) unless `referenceMode` is on, when it runs the Swift
/// effects and adopts a NULL unit. Two chains fed the same publishes, one
/// in each mode, are bit identical through `process(left:...)`,
/// `process(leftPointer:...)` and `processPass4`, meters included.
@Suite("MasterBusChain C++ path")
struct MasterBusChainCppTests {
    typealias M = MasterFidelity
    typealias C = MasterChainFidelityTests
    typealias F = TrackFXFidelity

    static let step120 = 5512
    static let step97 = 6818

    /// A chain of the six stages at `rate`, C++ or reference.
    static func chain(rate: Int = 44100, reference: Bool) -> MasterBusChain {
        let c = MasterBusChain(sampleRate: rate)
        c.referenceMode = reference
        c.effects = C.sixStages(rate: rate)
        return c
    }

    /// A fresh chain to `install` from (fresh effects, like
    /// `makeMasterBusChain`).
    static func other(rate: Int = 44100, _ effects: [MasterBusEffect]? = nil,
                      _ body: (MasterBusChain) -> Void = { _ in }) -> MasterBusChain {
        let o = MasterBusChain(sampleRate: rate)
        o.effects = effects ?? C.sixStages(rate: rate)
        body(o)
        return o
    }

    /// One block: frames, step length and a publish on the chain before it
    /// (run once per chain, so each side gets its own fresh effects).
    struct Step {
        var frames: Int
        var stepSamples: Int = MasterBusChainCppTests.step120
        var publish: ((MasterBusChain) -> Void)? = nil
    }

    /// The publishes every agreement test runs: all on, bypass with and
    /// without reset, two publishes between blocks, a rebuild followed by
    /// a bypass publish in the same slot run, a rebuild through the
    /// `effects` setter, an empty chain, two rebuilds between blocks,
    /// compressor and limiter bypass toggles, a param redraw, a rebuild in
    /// another order, a partial params dict.
    static func publishes(count n: Int, rate: Int) -> [Int: (MasterBusChain) -> Void] {
        var p: [Int: (MasterBusChain) -> Void] = [:]
        func at(_ f: Double) -> Int { min(n - 1, Int(Double(n) * f)) }
        p[0] = { c in
            c.updateParams(C.hotParams)
            c.edit { cfg in for i in 0..<6 { cfg.setBypass(false, at: i, resetOnEnable: true) } }
        }
        p[at(0.15)] = { $0.edit { $0.setBypass(true, at: C.valveIdx, resetOnEnable: true) } }
        p[at(0.20)] = { $0.edit { $0.setBypass(false, at: C.valveIdx, resetOnEnable: true) } }
        p[at(0.25)] = { c in
            c.edit { $0.setBypass(true, at: C.tapeIdx, resetOnEnable: true) }
            c.edit { $0.setBypass(false, at: C.tapeIdx, resetOnEnable: true) }
            c.edit { $0.setBypass(true, at: C.consoleIdx, resetOnEnable: false) }
        }
        p[at(0.30)] = { $0.edit { $0.setBypass(false, at: C.consoleIdx, resetOnEnable: false) } }
        p[at(0.40)] = { c in
            c.install(from: other(rate: rate) { o in
                o.updateParams(C.hotParams)
                o.edit { $0.setBypass(true, at: C.valveIdx, resetOnEnable: false) }
            })
            c.edit { cfg in
                cfg.setBypass(false, at: C.valveIdx, resetOnEnable: true)
                cfg.setBypass(true, at: C.consoleIdx, resetOnEnable: true)
            }
        }
        // A rebuild through the `effects` setter (a new unit at defaults,
        // then the params and bypass as publishes).
        p[at(0.45)] = { c in
            c.effects = C.sixStages(rate: rate)
            c.updateParams(C.hotParams)
            c.edit { cfg in for i in 0..<6 { cfg.setBypass(false, at: i, resetOnEnable: true) } }
        }
        // An empty chain, then two rebuilds between the same two blocks.
        p[at(0.48)] = { $0.effects = [] }
        p[at(0.50)] = { c in
            c.install(from: other(rate: rate) { $0.updateParams(["comp_threshold": -30]) })
            c.install(from: other(rate: rate) { o in
                o.updateParams(C.hotParams)
                o.edit { cfg in for i in 0..<6 { cfg.setBypass(false, at: i, resetOnEnable: true) } }
            })
        }
        // Compressor and limiter bypass toggles (the meters are compared).
        p[at(0.52)] = { $0.edit { $0.setBypass(true, at: C.compIdx, resetOnEnable: true) } }
        p[at(0.53)] = { $0.edit { $0.setBypass(false, at: C.compIdx, resetOnEnable: true) } }
        p[at(0.54)] = { $0.edit { $0.setBypass(true, at: C.limIdx, resetOnEnable: true) } }
        p[at(0.55)] = { c in
            c.edit { $0.setBypass(false, at: C.limIdx, resetOnEnable: true) }
            var rng = SplitMix64(seed: 0x13)
            c.updateParams(C.drawParams(&rng))
        }
        p[at(0.70)] = { c in
            c.install(from: other(rate: rate, [BusLimiter(), ValveAmplifier(sampleRate: rate), BusCompressor()]) { o in
                o.updateParams(C.hotParams)
                o.edit { cfg in for i in 0..<3 { cfg.setBypass(false, at: i, resetOnEnable: true) } }
            })
        }
        p[at(0.85)] = { $0.updateParams(["comp_threshold": -40, "valve_tube": 2, "lim_drive": 6]) }
        return p
    }

    static func steps(count n: Int, frames: Int, rate: Int,
                      stepSamples: (Int, Int) = (step120, step97)) -> [Step] {
        let pubs = publishes(count: n, rate: rate)
        return (0..<n).map { i in
            Step(frames: frames, stepSamples: i < n / 2 ? stepSamples.0 : stepSamples.1, publish: pubs[i])
        }
    }

    struct Out {
        var render = M.Render(l: [], r: [], probes: [])
        var meters: [[UInt32]] = []
    }

    static func meters(_ c: MasterBusChain) -> [UInt32] {
        [c.gainReductionDb.bitPattern, c.limiterGainReductionDb.bitPattern]
    }

    /// `steps` through `chain` with `process(left:...)` (or the pointer
    /// path when `pointers`).
    static func runProcess(_ chain: MasterBusChain, _ steps: [Step], input: (l: [Float], r: [Float]),
                           rate: Int, pointers: Bool = false) -> Out {
        var o = Out()
        var start = 0
        let total = steps.reduce(0) { max($0, $1.frames) }
        let buf = TrackBuffers(tracks: 1, capacity: max(1, total))
        for st in steps {
            st.publish?(chain)
            var l = Array(input.l[start..<(start + st.frames)])
            var r = Array(input.r[start..<(start + st.frames)])
            if pointers {
                let bl = buf.left(0).baseAddress!, br = buf.right(0).baseAddress!
                for i in 0..<st.frames { bl[i] = l[i]; br[i] = r[i] }
                chain.process(leftPointer: bl, rightPointer: br, frameCount: st.frames, sampleRate: rate)
                for i in 0..<st.frames { l[i] = bl[i]; r[i] = br[i] }
            } else {
                chain.process(left: &l, right: &r, frameCount: st.frames, sampleRate: rate)
            }
            o.render.l += l
            o.render.r += r
            o.meters.append(meters(chain))
            start += st.frames
        }
        return o
    }

    static func expectAgree(_ ref: Out, _ cpp: Out, _ label: String,
                            sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(M.strictlyIdentical(ref.render, cpp.render),
                "\(label): \(F.compare(ref.render, cpp.render).peakDiffDB) dB", sourceLocation: sourceLocation)
        let bad = zip(ref.meters, cpp.meters).filter { $0 != $1 }.count
        #expect(bad == 0, "\(label): meters differ in \(bad) blocks", sourceLocation: sourceLocation)
        #expect(ref.render.l.contains { abs($0) > 0.01 }, "\(label): audible", sourceLocation: sourceLocation)
    }

    // MARK: process(left:...)

    @Test("C++ and reference chains agree: bypass, resets, rebuilds, params, meters, 200 blocks")
    func cppAndReferenceChainsAgree() {
        let s = Self.steps(count: 200, frames: 512, rate: 44100)
        let input = M.hot(frames: 200 * 512)
        let ref = Self.chain(reference: true), cpp = Self.chain(reference: false)
        let r = Self.runProcess(ref, s, input: input, rate: 44100)
        let c = Self.runProcess(cpp, s, input: input, rate: 44100)
        Self.expectAgree(r, c, "process")
        // Non-vacuity: the reference's C++ bus never ran, the C++ one ran
        // every frame; the compressor's meter moved; the chain changed the
        // input; the reference adopted no unit.
        #expect(ref.busProbe().processedFrames == 0)
        #expect(ref.busProbe().unit == nil)
        #expect(cpp.busProbe().processedFrames == Int64(200 * 512))
        #expect(c.meters.contains { Float(bitPattern: $0[0]) > 0 }, "compressor engaged")
        #expect(c.meters.contains { Float(bitPattern: $0[1]) > 0 }, "limiter engaged")
        #expect(M.diffFromInputDB(c.render, input) > -40, "chain engaged")
    }

    @Test("C++ and reference chains agree at every block size and rate, array and pointer paths",
          arguments: [1, 7, 64, 221, 512, 4096, 5000], [44_100, 48_000, 96_000])
    func blockSizesAndRates(size: Int, rate: Int) {
        let total = size == 1 ? 3000 : max(12_000, 3 * size)
        let n = total / size
        let s = Self.steps(count: n, frames: size, rate: rate)
        let input = M.hot(frames: n * size)
        for pointers in [false, true] {
            let ref = Self.chain(rate: rate, reference: true), cpp = Self.chain(rate: rate, reference: false)
            let r = Self.runProcess(ref, s, input: input, rate: rate, pointers: pointers)
            let c = Self.runProcess(cpp, s, input: input, rate: rate, pointers: pointers)
            Self.expectAgree(r, c, "\(size) frames @ \(rate), pointers \(pointers)")
            #expect(ref.busProbe().processedFrames == 0)
            #expect(cpp.busProbe().processedFrames == Int64(n * size))
            #expect(cpp.latestUnitForTesting?.sampleRate == rate)
        }
    }

    // MARK: processPass4

    /// One side of pass 4: a master chain, a track-FX chain, its buffers
    /// and meter.
    final class Pass4Side {
        let chain: MasterBusChain
        let fx: TrackFXChain
        let master = TrackBuffers(tracks: 1, capacity: Int(GDSP_MAX_FRAMES))
        let meter = MeterState()
        let outL = UnsafeMutablePointer<Float>.allocate(capacity: Int(GDSP_MAX_FRAMES))
        let outR = UnsafeMutablePointer<Float>.allocate(capacity: Int(GDSP_MAX_FRAMES))
        let rate: Int
        var master_ = M.Render(l: [], r: [], probes: [])
        var out = M.Render(l: [], r: [], probes: [])
        var peaks: [UInt32] = []
        var meters: [[UInt32]] = []

        init(rate: Int, chainReference: Bool, fxReference: Bool, controls: FXControls) {
            self.rate = rate
            chain = MasterBusChainCppTests.chain(rate: rate, reference: chainReference)
            fx = TrackFXChain(sampleRate: rate)
            fx.referenceMode = fxReference
            fx.adopt(lane: TrackFXChain.masterLane, controls)
        }

        deinit {
            outL.deallocate()
            outR.deallocate()
        }

        func block(_ l: ArraySlice<Float>, _ r: ArraySlice<Float>, stepSamples: Int) {
            let n = l.count
            let ml = master.left(0).baseAddress!, mr = master.right(0).baseAddress!
            for (i, v) in l.enumerated() { ml[i] = v }
            for (i, v) in r.enumerated() { mr[i] = v }
            outL.update(repeating: 7, count: n)
            outR.update(repeating: 7, count: n)
            meter.writePeak(index: MeterState.masterLeftIndex, value: 42)
            meter.writePeak(index: MeterState.masterRightIndex, value: 42)
            chain.processPass4(master: master, frames: n, stepSamples: stepSamples, fxChain: fx,
                               outLeft: outL, outRight: outR, meter: meter)
            master_.l += UnsafeBufferPointer(start: ml, count: n)
            master_.r += UnsafeBufferPointer(start: mr, count: n)
            out.l += UnsafeBufferPointer(start: outL, count: n)
            out.r += UnsafeBufferPointer(start: outR, count: n)
            peaks += [meter.readPeak(index: MeterState.masterLeftIndex).bitPattern,
                      meter.readPeak(index: MeterState.masterRightIndex).bitPattern]
            meters.append(MasterBusChainCppTests.meters(chain))
        }

        func run(_ steps: [Step], input: (l: [Float], r: [Float])) {
            var start = 0
            for st in steps {
                st.publish?(chain)
                block(input.l[start..<(start + st.frames)], input.r[start..<(start + st.frames)],
                      stepSamples: st.stepSamples)
                start += st.frames
            }
        }
    }

    /// The master lane's controls: filter, crush and a one-step stutter.
    static let laneControls = F.controls {
        $0.filterOn = true; $0.filterFreq = 3200; $0.filterRes = 3
        $0.crushOn = true; $0.crushBits = 10; $0.crushRate = 2
        $0.stutterOn = true; $0.stutterLen = 1
    }

    static func expectPass4Agree(_ a: Pass4Side, _ b: Pass4Side, _ label: String,
                                 sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(M.strictlyIdentical(a.master_, b.master_),
                "\(label): master \(F.compare(a.master_, b.master_).peakDiffDB) dB", sourceLocation: sourceLocation)
        #expect(M.strictlyIdentical(a.out, b.out), "\(label): device buffers", sourceLocation: sourceLocation)
        #expect(M.strictlyIdentical(a.out, b.master_), "\(label): device buffers hold the master",
                sourceLocation: sourceLocation)
        #expect(a.peaks == b.peaks, "\(label): meter peaks", sourceLocation: sourceLocation)
        #expect(a.meters == b.meters, "\(label): gain-reduction meters", sourceLocation: sourceLocation)
        #expect(b.out.l.contains { abs($0) > 0.01 }, "\(label): audible", sourceLocation: sourceLocation)
        #expect(b.peaks.contains { Float(bitPattern: $0) > 0 && $0 != Float(42).bitPattern },
                "\(label): peaks written", sourceLocation: sourceLocation)
    }

    @Test("processPass4: C++ against reference, lane FX on, BPM change, every publish kind")
    func processPass4Agrees() {
        let s = Self.steps(count: 160, frames: 512, rate: 44100, stepSamples: (700, 911))
        let input = M.hot(frames: 160 * 512)
        let ref = Pass4Side(rate: 44100, chainReference: true, fxReference: true, controls: Self.laneControls)
        let cpp = Pass4Side(rate: 44100, chainReference: false, fxReference: false, controls: Self.laneControls)
        ref.run(s, input: input)
        cpp.run(s, input: input)
        Self.expectPass4Agree(ref, cpp, "pass 4")
        #expect(ref.chain.busProbe().processedFrames == 0)
        #expect(cpp.chain.busProbe().processedFrames == Int64(160 * 512))
        // The C++ master lane ran inside gdsp_master_process; the
        // reference's C++ lane never did.
        #expect(cpp.fx.cppProbe(lane: TrackFXChain.masterLane).stutterCaptured)
        #expect(!ref.fx.cppProbe(lane: TrackFXChain.masterLane).stutterCaptured)
        // The stutter grid followed the BPM change: a render held at the
        // first step length differs after the change.
        let held = Pass4Side(rate: 44100, chainReference: false, fxReference: false, controls: Self.laneControls)
        held.run(s.map { var x = $0; x.stepSamples = 700; return x }, input: input)
        let half = 80 * 512
        let tail = M.Render(l: Array(cpp.master_.l[half...]), r: Array(cpp.master_.r[half...]), probes: [])
        let heldTail = M.Render(l: Array(held.master_.l[half...]), r: Array(held.master_.r[half...]), probes: [])
        #expect(F.compare(tail, heldTail).peakDiffDB > -40, "the BPM change reached the stutter")
    }

    @Test("processPass4: a C++ chain with a reference track-FX chain runs the lane in Swift (fx NULL)")
    func processPass4ReferenceLane() {
        let s = Self.steps(count: 60, frames: 512, rate: 44100, stepSamples: (700, 911))
        let input = M.hot(frames: 60 * 512)
        let ref = Pass4Side(rate: 44100, chainReference: true, fxReference: true, controls: Self.laneControls)
        let mixed = Pass4Side(rate: 44100, chainReference: false, fxReference: true, controls: Self.laneControls)
        ref.run(s, input: input)
        mixed.run(s, input: input)
        Self.expectPass4Agree(ref, mixed, "C++ chain, Swift lane")
        #expect(mixed.chain.busProbe().processedFrames == Int64(60 * 512))
        #expect(!mixed.fx.cppProbe(lane: TrackFXChain.masterLane).stutterCaptured, "the C++ lane never ran")
        let swiftLane = mixed.fx.probe(lane: TrackFXChain.masterLane)
        #expect(swiftLane.stutterCaptured || swiftLane.stutterCaptureCount > 0, "the Swift lane ran")
    }

    @Test("processPass4 at every block size and rate",
          arguments: [1, 7, 64, 221, 512, 4096], [44_100, 48_000, 96_000])
    func processPass4BlockSizesAndRates(size: Int, rate: Int) {
        let total = size == 1 ? 3000 : max(12_000, 3 * size)
        let n = total / size
        let s = Self.steps(count: n, frames: size, rate: rate, stepSamples: (300, 371))
        let input = M.hot(frames: n * size)
        let ref = Pass4Side(rate: rate, chainReference: true, fxReference: true, controls: Self.laneControls)
        let cpp = Pass4Side(rate: rate, chainReference: false, fxReference: false, controls: Self.laneControls)
        ref.run(s, input: input)
        cpp.run(s, input: input)
        Self.expectPass4Agree(ref, cpp, "\(size) frames @ \(rate)")
        #expect(cpp.chain.busProbe().processedFrames == Int64(n * size))
        let lane = cpp.fx.cppProbe(lane: TrackFXChain.masterLane)
        #expect(lane.stutterCaptured || lane.stutterCaptureCount > 0, "the stutter ran")
    }

    @Test("A NaN in the master: both paths ignore it in the peaks")
    func processPass4NaN() {
        let s = (0..<8).map { _ in Step(frames: 512) }
        var input = M.hot(frames: 8 * 512)
        input.l[3 * 512 + 10] = .nan
        let ref = Pass4Side(rate: 44100, chainReference: true, fxReference: true, controls: F.controls())
        let cpp = Pass4Side(rate: 44100, chainReference: false, fxReference: false, controls: F.controls())
        // Every stage bypassed (the default analog bypass is overridden): the NaN reaches the soft clip.
        for side in [ref, cpp] {
            side.chain.edit { cfg in for i in 0..<6 { cfg.setBypass(true, at: i, resetOnEnable: false) } }
        }
        ref.run(s, input: input)
        cpp.run(s, input: input)
        #expect(M.strictlyIdentical(ref.master_, cpp.master_))
        #expect(cpp.master_.l[3 * 512 + 10].isNaN)
        // Ruling 16: vDSP_maxmgv and the C++ peak agree except on a NaN
        // block; there the C++ ignores the NaN.
        for b in 0..<8 where b != 3 {
            #expect(ref.peaks[2 * b] == cpp.peaks[2 * b], "left, block \(b)")
        }
        #expect(ref.peaks.enumerated().filter { $0.offset % 2 == 1 }.map(\.element)
                == cpp.peaks.enumerated().filter { $0.offset % 2 == 1 }.map(\.element), "right")
        #expect(!Float(bitPattern: cpp.peaks[6]).isNaN && Float(bitPattern: cpp.peaks[6]) > 0)
    }

    // MARK: Ownership, meters, adoption

    @Test("A replaced unit is freed on the writer side, after the block that adopts its successor")
    func unitFreedOnWriterSide() {
        let chain = MasterBusChain()
        chain.effects = C.sixStages()
        chain.updateParams(C.hotParams)
        let input = M.hot(frames: 512)
        func block() {
            var l = input.l, r = input.r
            chain.process(left: &l, right: &r, frameCount: 512, sampleRate: 44100)
        }
        block()
        weak var first: MasterChainUnit?
        var firstHandle: OpaquePointer?
        do {
            let u = chain.latestUnitForTesting
            first = u
            firstHandle = u?.handle
        }
        #expect(first != nil)
        #expect(chain.busProbe().unit == firstHandle)
        chain.install(from: Self.other())
        // Two more publishes before the block: the writer never overwrites
        // the slot the reader holds.
        chain.updateParams(["comp_threshold": -20])
        chain.updateParams(["comp_threshold": -21])
        #expect(first != nil, "the playing unit lives while the bus holds it")
        let second = chain.latestUnitForTesting
        #expect(second !== first)
        block()
        // The block adopted the second unit; the first is still in a slot
        // and nothing on the audio side freed it.
        #expect(chain.busProbe().unit == second?.handle)
        #expect(first != nil, "the audio side freed nothing")
        // Later publishes overwrite its slots: freed here, on the writer.
        chain.updateParams(["comp_threshold": -22])
        chain.updateParams(["comp_threshold": -23])
        chain.updateParams(["comp_threshold": -24])
        #expect(first == nil, "freed on the writer side")
        block()
        #expect(chain.busProbe().unit == second?.handle)
    }

    @Test("Gain-reduction meters read the latest config's unit")
    func gainReductionFromLatestUnit() {
        let chain = Self.chain(reference: false)
        chain.updateParams(C.hotParams.merging(["comp_threshold": -40, "lim_drive": 9]) { $1 })
        let input = M.hot(frames: 20 * 512)
        for b in 0..<20 {
            var l = Array(input.l[(b * 512)..<((b + 1) * 512)]), r = Array(input.r[(b * 512)..<((b + 1) * 512)])
            chain.process(left: &l, right: &r, frameCount: 512, sampleRate: 44100)
        }
        let comp = chain.stageProbe(C.compIdx).gainReductionDb
        let lim = chain.stageProbe(C.limIdx).gainReductionDb
        #expect(comp > 0 && lim > 0, "compressor \(comp), limiter \(lim)")
        #expect(chain.gainReductionDb.bitPattern == comp.bitPattern)
        #expect(chain.limiterGainReductionDb.bitPattern == lim.bitPattern)
        // A rebuild not yet adopted: the meters read the fresh unit (0 dB),
        // while the playing unit still holds its reduction.
        chain.install(from: Self.other())
        #expect(chain.gainReductionDb == 0)
        #expect(chain.limiterGainReductionDb == 0)
        #expect(chain.stageProbe(C.compIdx).gainReductionDb == comp)
        // A chain without a compressor or limiter reads 0.
        let bare = MasterBusChain()
        bare.effects = [TapeMachine(sampleRate: 44100)]
        #expect(bare.gainReductionDb == 0 && bare.limiterGainReductionDb == 0)
    }

    @Test("The Swift effects keep the adopted bypass in C++ mode")
    func effectsKeepTheirBypass() {
        let chain = Self.chain(reference: false)
        let input = M.hot(frames: 512)
        func block() {
            var l = input.l, r = input.r
            chain.process(left: &l, right: &r, frameCount: 512, sampleRate: 44100)
        }
        func check(_ label: String) {
            let c = chain.adoptedConfigForTesting
            #expect(c.effects.map(\.bypass) == c.bypass, "\(label)")
            let p = chain.busProbe()
            let cppBypass = withUnsafeBytes(of: p.appliedBypass) { Array($0.bindMemory(to: Int32.self)) }
            #expect(Array(cppBypass.prefix(6)) == c.bypass.map { $0 ? 1 : 0 }, "\(label): C++ bus")
        }
        block()
        check("fresh")
        chain.edit { cfg in for i in 0..<6 { cfg.setBypass(i % 2 == 0, at: i, resetOnEnable: true) } }
        block()
        check("alternate")
        chain.edit { cfg in for i in 0..<6 { cfg.setBypass(i % 2 == 1, at: i, resetOnEnable: true) } }
        block()
        check("flipped")
        chain.install(from: Self.other { $0.edit { $0.setBypass(true, at: C.limIdx, resetOnEnable: false) } })
        block()
        check("rebuild")
    }

    @Test("adoptPending applies the config to the Swift effects and the C++ unit")
    func adoptPendingAppliesBoth() {
        for reference in [false, true] {
            let chain = Self.chain(reference: reference)
            chain.updateParams(["comp_threshold": -31, "valve_tube": 3, "tape_speed": 0])
            chain.adoptPending()
            let effects = chain.adoptedEffectsForTesting
            #expect((effects[C.compIdx] as? BusCompressor)?.thresholdForTesting == -31)
            #expect((effects[C.valveIdx] as? ValveAmplifier)?.tubeIndex == 3)
            if reference {
                // The bus adopted a NULL unit: the C++ stages are untouched.
                #expect(chain.busProbe().unit == nil, "reference: NULL unit")
                #expect(chain.stageProbe(C.valveIdx).preset != 3)
            } else {
                #expect(chain.stageProbe(C.valveIdx).preset == 3, "C++ valve tube")
                #expect(chain.stageProbe(C.tapeIdx).preset == 0, "C++ tape speed")
                #expect(chain.busProbe().unit == chain.latestUnitForTesting?.handle)
            }
        }
    }

    /// Params, bypass and a bypass toggle with a reset bump, then one
    /// quiescent `adoptPending` (a first adoption: no stage resets).
    static func configureBeforeSwitch(_ chain: MasterBusChain) {
        chain.updateParams(C.hotParams)
        chain.edit { cfg in for i in 0..<6 { cfg.setBypass(false, at: i, resetOnEnable: true) } }
        chain.edit { $0.setBypass(true, at: C.tapeIdx, resetOnEnable: true) }
        chain.edit { $0.setBypass(false, at: C.tapeIdx, resetOnEnable: true) }
        chain.edit { $0.setBypass(true, at: C.consoleIdx, resetOnEnable: false) }
        chain.adoptPending()
    }

    /// 60 blocks of 512 of `hot` through `chain`, a valve reset at 20.
    static func renderAfterSwitch(_ chain: MasterBusChain) -> Out {
        var s = (0..<60).map { _ in Step(frames: 512) }
        s[20].publish = { c in
            c.edit { $0.setBypass(true, at: C.valveIdx, resetOnEnable: true) }
            c.edit { $0.setBypass(false, at: C.valveIdx, resetOnEnable: true) }
        }
        return runProcess(chain, s, input: M.hot(frames: 60 * 512), rate: 44100)
    }

    @Test("A C++ chain switched to reference after a quiescent adoption equals a reference chain")
    func switchToReferenceAfterAdoption() {
        let switched = Self.chain(reference: false)
        Self.configureBeforeSwitch(switched)
        switched.referenceMode = true
        let ref = Self.chain(reference: true)
        Self.configureBeforeSwitch(ref)
        Self.expectAgree(Self.renderAfterSwitch(ref), Self.renderAfterSwitch(switched), "C++ -> reference")
        #expect(switched.busProbe().processedFrames == 0 && switched.busProbe().unit == nil)
    }

    @Test("A reference chain switched to C++ after a quiescent adoption equals a C++ chain")
    func switchToCppAfterAdoption() {
        let switched = Self.chain(reference: true)
        Self.configureBeforeSwitch(switched)
        switched.referenceMode = false
        let cpp = Self.chain(reference: false)
        Self.configureBeforeSwitch(cpp)
        Self.expectAgree(Self.renderAfterSwitch(cpp), Self.renderAfterSwitch(switched), "reference -> C++")
        #expect(switched.busProbe().processedFrames == Int64(60 * 512))
        // No spurious reset at the switch: the bus took the config's reset
        // counts while it held no unit.
        let a = cpp.busProbe(), b = switched.busProbe()
        withUnsafeBytes(of: a.appliedResetGen) { x in
            withUnsafeBytes(of: b.appliedResetGen) { y in #expect(Array(x) == Array(y)) }
        }
    }

    @Test("A chain rebuilds its unit when its effects are replaced and shares it on install")
    func unitFollowsTheEffects() {
        let chain = MasterBusChain(sampleRate: 48000)
        chain.effects = [BusLimiter(), TestGainEffect(gain: 1)]
        let u1 = chain.latestUnitForTesting
        #expect(u1?.types == [Int32(GDSP_MASTER_LIMITER), Int32(GDSP_MASTER_NONE)])
        #expect(u1?.sampleRate == 48000)
        chain.updateParams(["lim_drive": 3])
        #expect(chain.latestUnitForTesting === u1, "carried forward by an edit")
        let o = Self.other(rate: 48000)
        let ou = o.latestUnitForTesting
        chain.install(from: o)
        #expect(chain.latestUnitForTesting === ou, "install takes the other chain's unit")
        #expect(chain.latestConfigForTesting.c.chainGen == chain.latestConfigForTesting.chainGen)
        chain.effects = []
        #expect(chain.latestUnitForTesting?.count == 0)
    }

    // MARK: Allocation

    @Test("process and processPass4 allocate nothing from the first block, through publishes")
    func cppPathDoesNotAllocate() {
        let chain = Self.chain(reference: false)
        let fx = TrackFXChain(sampleRate: 44100)
        fx.adopt(lane: TrackFXChain.masterLane, Self.laneControls)
        let master = TrackBuffers(tracks: 1, capacity: 512)
        let meter = MeterState()
        let oL = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        let oR = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { oL.deallocate(); oR.deallocate() }
        let input = M.hot(frames: 512)
        let pubs = Self.publishes(count: 120, rate: 44100)
        var mallocs = 0
        for i in 0..<120 {
            pubs[i]?(chain)
            if i % 7 == 3 { chain.edit { $0.setBypass(i % 2 == 0, at: C.tapeIdx, resetOnEnable: true) } }
            let ml = master.left(0).baseAddress!, mr = master.right(0).baseAddress!
            for k in 0..<512 { ml[k] = input.l[k]; mr[k] = input.r[k] }
            gdsp_malloc_counter_begin()
            if i % 2 == 0 {
                chain.processPass4(master: master, frames: 512, stepSamples: i < 60 ? 700 : 911, fxChain: fx,
                                   outLeft: oL, outRight: oR, meter: meter)
            } else {
                chain.process(leftPointer: ml, rightPointer: mr, frameCount: 512, sampleRate: 44100)
            }
            mallocs += Int(gdsp_malloc_counter_end())
        }
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(chain.busProbe().processedFrames == Int64(120 * 512))
    }
}
