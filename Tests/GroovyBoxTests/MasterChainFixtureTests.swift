import Foundation
import Testing
import GroovyDSP
@testable import GroovyBox

/// A `MasterBusChain` (the publisher) and a C++ `GDSPMasterBus` fed its
/// publishes (FX to C++ item 4, Task 10). After each publish the chain's
/// latest config is captured as a `GDSPMasterConfig` with the unit of its
/// chain (one unit per chainGen, built from the effects' stage types at
/// the pair's rate); the bus adopts only the newest capture before a block,
/// as the `TripleBuffer` reader adopts only the newest publish. After the
/// block that adopts a new chainGen, the previous unit is destroyed (review
/// of Task 10, finding 3): the bus must never touch a unit past the
/// adoption that replaced it, as `MasterChainUnit` frees it on the writer's
/// thread.
final class MasterChainPair {
    /// The publisher: its config feeds the pair's bus; nothing renders the
    /// chain itself.
    let chain: MasterBusChain
    let bus: OpaquePointer
    let rate: Int
    private var units: [UInt32: OpaquePointer] = [:]
    private var pending: (config: GDSPMasterConfig, unit: OpaquePointer)?
    /// The unit the bus adopted last.
    private(set) var adoptedUnit: OpaquePointer?
    /// The unit a new chainGen replaced, destroyed by `endBlock()`.
    private var retiredUnit: OpaquePointer?
    /// Units destroyed by `endBlock()` (tests of the rebuild path).
    private(set) var destroyedUnits = 0

    init(_ effects: [MasterStage], rate: Int = 44100) {
        bus = gdsp_master_bus_create()!
        self.rate = rate
        chain = MasterBusChain(sampleRate: rate)
        chain.effects = effects
        capture()
    }

    deinit {
        gdsp_master_bus_destroy(bus)
        for u in units.values { gdsp_master_unit_destroy(u) }
    }

    /// Run `op` on the chain without capturing for the bus, which keeps
    /// adopting its older capture (the harness's negative control).
    func publishWithoutCapture(_ op: (MasterBusChain) -> Void) {
        op(chain)
    }

    /// Run `op` on the chain (any number of publishes), then capture the
    /// newest config for the C++ side.
    func publish(_ op: (MasterBusChain) -> Void) {
        op(chain)
        capture()
    }

    /// The unit built for `chainGen`, if any.
    func unit(chainGen: UInt32) -> OpaquePointer? { units[chainGen] }

    private func capture() {
        let c = chain.latestConfigForTesting
        let unit: OpaquePointer
        if let u = units[c.chainGen] {
            unit = u
        } else {
            let types = c.effects.map(\.stageType)
            unit = types.withUnsafeBufferPointer {
                gdsp_master_unit_create($0.baseAddress, Int32(types.count), Int32(rate))!
            }
            units[c.chainGen] = unit
        }
        pending = (GDSPMasterConfig(c), unit)
    }

    /// One block through the bus. The meters are the adopted unit's first
    /// Compressor's and Limiter's gain reduction after the block.
    func render(_ l: [Float], _ r: [Float]) -> (cpp: (l: [Float], r: [Float]), cppGR: [Float]) {
        let n = l.count
        adoptPending()
        var cl = l, cr = r
        cl.withUnsafeMutableBufferPointer { lp in
            cr.withUnsafeMutableBufferPointer { rp in
                gdsp_master_bus_process(bus, lp.baseAddress, rp.baseAddress, Int32(n))
            }
        }
        let meters = cppGR
        endBlock()
        return ((cl, cr), meters)
    }

    /// After a block: destroy the unit a new chainGen replaced in this
    /// block's adoption, so a stale pointer in the bus would read freed
    /// memory from the next block on.
    func endBlock() {
        guard let old = retiredUnit else { return }
        retiredUnit = nil
        if let gen = units.first(where: { $0.value == old })?.key { units[gen] = nil }
        gdsp_master_unit_destroy(old)
        destroyedUnits += 1
    }

    /// The C++ side adopts the newest capture, if any (the bus's reader
    /// before a block; a block runs the bus afterwards).
    func adoptPending() {
        if var p = pending {
            gdsp_master_bus_adopt(bus, p.unit, &p.config)
            if let old = adoptedUnit, old != p.unit { retiredUnit = old }
            adoptedUnit = p.unit
            pending = nil
        }
    }

    /// The C++ meters: the adopted unit's first Compressor and Limiter.
    var cppGR: [Float] {
        [gdsp_master_unit_gain_reduction(adoptedUnit, Int32(GDSP_MASTER_COMPRESSOR)),
         gdsp_master_unit_gain_reduction(adoptedUnit, Int32(GDSP_MASTER_LIMITER))]
    }

    var busProbe: GDSPMasterBusProbe {
        var p = GDSPMasterBusProbe()
        gdsp_master_bus_probe(bus, &p)
        return p
    }

    func stageProbe(_ i: Int) -> GDSPMasterStageProbe {
        var p = GDSPMasterStageProbe()
        gdsp_master_unit_probe(adoptedUnit, Int32(i), &p)
        return p
    }
}

@Suite("Master chain fixtures")
struct MasterChainFixtureTests {
    typealias M = MasterRender
    typealias F = MasterFixtureTests

    /// One block: `publish` runs on the chain first (nil: none).
    struct Step {
        var frames: Int
        var publish: ((MasterBusChain) -> Void)? = nil
    }

    struct Result {
        var cpp: M.Render
        var input: (l: [Float], r: [Float])
        var made: FixtureMade? = nil
        var cppGR: [Float] = []
    }

    /// The six stages in `makeMasterBusChain` order.
    static func sixStages() -> [MasterStage] {
        [.compressor(), .tape(), .transformer(), .valve(), .console(), .limiter()]
    }

    /// Indices in `sixStages`.
    static let compIdx = 0, tapeIdx = 1, xformIdx = 2, valveIdx = 3, consoleIdx = 4, limIdx = 5

    /// Every stage's hot settings in one dict.
    static let hotParams: [String: Double] = F.compHot
        .merging(F.tapeHot) { $1 }.merging(F.xformHot) { $1 }.merging(F.valveHot) { $1 }
        .merging(F.consoleHot) { $1 }.merging(F.limHot) { $1 }

    static let allEnds: [(String, Double, Double)] =
        F.compEnds + F.tapeEnds + F.xformEnds + F.valveEnds + F.consoleEnds + F.limEnds

    /// Every key drawn inside its range (SplitMix64, seeded).
    static func drawParams(_ rng: inout SplitMix64) -> [String: Double] {
        var p: [String: Double] = [:]
        for (key, lo, hi) in allEnds {
            let u = Double(rng.next() >> 11) / Double(1 << 53)
            p[key] = lo + (hi - lo) * u
        }
        return p
    }

    /// `steps` through a fresh pair built from `effects` at `rate`: the
    /// render and the meters per block against the `master-chain` fixture,
    /// and the C++ bus ran every frame.
    @discardableResult
    static func expectChainIdentical(_ effects: [MasterStage], rate: Int = 44100, _ steps: [Step],
                                     input: (l: [Float], r: [Float])? = nil, _ label: String,
                                     allow: FixtureAllow? = nil, function: String = #function,
                                     sourceLocation: SourceLocation = #_sourceLocation) -> Result {
        let pair = MasterChainPair(effects, rate: rate)
        return run(pair, steps, input: input, label, allow: allow, function: function,
                   sourceLocation: sourceLocation)
    }

    /// A chain config as the fixture schedule records it: stage types,
    /// bypass flags, reset counts, chainGen and the merged params.
    static func canonical(_ c: MasterBusChain.Config) -> String {
        "types=\(c.effects.map(\.stageType));bypass=\(c.bypass);reset=\(c.resetGen);gen=\(c.chainGen);"
            + FixtureCanon.params(c.params)
    }

    @discardableResult
    static func run(_ pair: MasterChainPair, _ steps: [Step], input: (l: [Float], r: [Float])? = nil,
                    _ label: String, allow: FixtureAllow? = nil, function: String = #function,
                    fixture: Bool = true, sourceLocation: SourceLocation = #_sourceLocation) -> Result {
        let total = steps.reduce(0) { $0 + $1.frames }
        let input = input ?? M.hot(frames: total)
        var c = M.Render(l: [], r: [], probes: [])
        var start = 0
        let framesBefore = pair.busProbe.processedFrames
        var sched = FixtureSchedule()
        var cppGR: [Float] = []
        for (k, st) in steps.enumerated() {
            if let p = st.publish { pair.publish(p) }
            let cfg = pair.chain.latestConfigForTesting
            sched.block(frames: st.frames, adopts: k == 0 || st.publish != nil ? canonical(cfg) : nil,
                        settings: k == 0 ? cfg.params : nil)
            let out = pair.render(Array(input.l[start..<(start + st.frames)]),
                                  Array(input.r[start..<(start + st.frames)]))
            c.l += out.cpp.l; c.r += out.cpp.r
            cppGR += out.cppGR
            start += st.frames
        }
        // The meters per block: Compressor then Limiter (`gr`, ruling 37's
        // one series for both).
        let made = sched.made(unit: "master-chain", type: nil, sampleRate: pair.rate, input: input, notes: label)
        // The proofs re-run a fixture's render without writing it again.
        if fixture {
            Fixture.expect("master-chain", TrackFXRender.fixtureKey(function, label), l: c.l, r: c.r,
                           made: made,
                           extra: [("gr", cppGR)], input: input,
                           allow: allow, sourceLocation: sourceLocation)
        }
        #expect(pair.busProbe.processedFrames - framesBefore == Int64(total), "\(label): bus frames",
                sourceLocation: sourceLocation)
        return Result(cpp: c, input: input, made: made, cppGR: cppGR)
    }

    static func blocks(_ n: Int, of frames: Int = 512) -> [Step] {
        (0..<n).map { _ in Step(frames: frames) }
    }

    /// Engaged: the chain changed the input by more than -40 dB.
    static func expectEngaged(_ r: Result, _ label: String,
                              sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(M.diffFromInputDB(r.cpp, r.input) > -40, "\(label): chain not engaged",
                sourceLocation: sourceLocation)
    }

    // MARK: fixture proofs (rulings 17 and 24)

    static func defaultsSteps() -> [Step] {
        var steps = Self.blocks(100)
        steps[0].publish = { chain in
            chain.updateParams(Self.sixStages().reduce(into: [:]) { $0.merge($1.defaultParams) { $1 } })
        }
        return steps
    }

    @Test("master-chain fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func masterChainPerturbationProof() {
        guard !Fixture.recording else { return }
        let r = Self.run(MasterChainPair(Self.sixStages()), Self.defaultsSteps(), "defaults",
                         function: "fullChainDefaults()", fixture: false)
        guard let made = r.made else { Issue.record("no schedule"); return }
        FixtureProof.perturbation("master-chain", "fullChainDefaults/defaults", l: r.cpp.l, r: r.cpp.r, made: made,
                                  extra: [("gr", r.cppGR)])
    }

    @Test("master-chain fixtures: one changed sample outside the capture fails here")
    func masterChainSingleSampleProof() {
        guard !Fixture.recording else { return }
        let r = Self.run(MasterChainPair(Self.sixStages()), Self.defaultsSteps(), "defaults",
                         function: "fullChainDefaults()", fixture: false)
        guard let made = r.made else { Issue.record("no schedule"); return }
        FixtureProof.singleSample("master-chain", "fullChainDefaults/defaults", l: r.cpp.l, r: r.cpp.r, made: made,
                                  extra: [("gr", r.cppGR)])
    }

    // MARK: Full chain

    @Test("Full chain at defaults: six stages, un-bypassed, 100 blocks")
    func fullChainDefaults() {
        let r = Self.expectChainIdentical(Self.sixStages(), Self.defaultsSteps(), "defaults")
        Self.expectEngaged(r, "defaults")
        // The meters ran too (the hot input reaches the Compressor).
        let pair = MasterChainPair(Self.sixStages())
        Self.run(pair, Self.blocks(10), "meters")
        #expect(pair.stageProbe(Self.compIdx).gainReductionDb > 0)
        #expect(pair.stageProbe(Self.limIdx).type == Int32(GDSP_MASTER_LIMITER))
    }

    @Test("Full chain with hot settings and a new param dict every 5 blocks")
    func fullChainParamChanges() {
        var rng = SplitMix64(seed: 0x10)
        var steps = Self.blocks(150, of: 256)
        steps[0].publish = { $0.updateParams(Self.hotParams) }
        for i in stride(from: 5, to: steps.count, by: 5) {
            let p = Self.drawParams(&rng)
            steps[i].publish = { $0.updateParams(p) }
        }
        let r = Self.expectChainIdentical(Self.sixStages(), steps, "param walk")
        Self.expectEngaged(r, "param walk")
    }

    @Test("Full chain at every block size, one 20 000-frame call included",
          arguments: [1, 7, 64, 221, 512, 4096, 20_000])
    func fullChainBlockSizes(size: Int) {
        let total = size >= 20_000 ? size : (size == 1 ? 3000 : max(20_000, 3 * size))
        let count = total / size
        var steps = Self.blocks(count, of: size)
        steps[0].publish = { $0.updateParams(Self.hotParams) }
        if count >= 3 {
            steps[count / 3].publish = { c in
                c.updateParams(["comp_threshold": -30, "tape_speed": 0, "xform_core": 1, "valve_tube": 4,
                                "bus_channels": 8, "lim_drive": 9])
                c.edit { $0.setBypass(true, at: Self.tapeIdx, resetOnEnable: true) }
            }
            steps[2 * count / 3].publish = { c in
                c.edit { $0.setBypass(false, at: Self.tapeIdx, resetOnEnable: true) }
            }
        }
        let r = Self.expectChainIdentical(Self.sixStages(), steps, "block size \(size)")
        Self.expectEngaged(r, "block size \(size)")
    }

    @Test("Full chain at 44.1, 48 and 96 kHz, with param changes and a bypass reset",
          arguments: [44_100, 48_000, 96_000])
    func fullChainRates(rate: Int) {
        var rng = SplitMix64(seed: UInt64(rate))
        var steps = Self.blocks(80)
        steps[0].publish = { $0.updateParams(Self.hotParams) }
        for i in stride(from: 10, to: 80, by: 10) {
            let p = Self.drawParams(&rng)
            steps[i].publish = { $0.updateParams(p) }
        }
        steps[35].publish = { $0.edit { $0.setBypass(true, at: Self.valveIdx, resetOnEnable: true) } }
        steps[45].publish = { $0.edit { $0.setBypass(false, at: Self.valveIdx, resetOnEnable: true) } }
        let r = Self.expectChainIdentical(Self.sixStages(), rate: rate, steps, "\(rate) Hz")
        Self.expectEngaged(r, "\(rate) Hz")
        // Each unit ran at the pair's rate.
        let pair = MasterChainPair(Self.sixStages(), rate: rate)
        #expect(gdsp_master_unit_rate(pair.unit(chainGen: pair.chain.latestConfigForTesting.chainGen)) == Int32(rate))
    }

    @Test("Every combination of the four analog stages' bypass")
    func fullChainEveryBypassCombination() {
        var steps: [Step] = []
        for mask in 0..<16 {
            var block = Self.blocks(20)
            block[0].publish = { c in
                if mask == 0 { c.updateParams(Self.hotParams) }
                c.edit { cfg in
                    for (bit, idx) in [Self.tapeIdx, Self.xformIdx, Self.valveIdx, Self.consoleIdx].enumerated() {
                        cfg.setBypass(mask & (1 << bit) != 0, at: idx, resetOnEnable: true)
                    }
                }
            }
            steps += block
        }
        let pair = MasterChainPair(Self.sixStages())
        let r = Self.run(pair, steps, "bypass combinations")
        Self.expectEngaged(r, "bypass combinations")
        // The last combination (all four bypassed) reached the bus.
        let p = pair.busProbe
        #expect(p.appliedBypass.0 == 0 && p.appliedBypass.1 == 1 && p.appliedBypass.2 == 1
                && p.appliedBypass.3 == 1 && p.appliedBypass.4 == 1 && p.appliedBypass.5 == 0)
    }

    // MARK: Bypass and reset generations

    @Test("A bypass toggle resets the stage at the re-enable adoption, and only with resetOnEnable")
    func bypassToggleResets() {
        func steps(resetOnEnable: Bool) -> [Step] {
            var s = Self.blocks(40)
            s[0].publish = { $0.updateParams(Self.hotParams) }
            s[10].publish = { $0.edit { $0.setBypass(true, at: Self.valveIdx, resetOnEnable: resetOnEnable) } }
            s[20].publish = { $0.edit { $0.setBypass(false, at: Self.valveIdx, resetOnEnable: resetOnEnable) } }
            // A params-only publish after the re-enable: no second reset.
            s[25].publish = { $0.updateParams(["valve_drive": 3]) }
            return s
        }
        let withReset = MasterChainPair(Self.sixStages())
        let a = Self.run(withReset, steps(resetOnEnable: true), "resetOnEnable true")
        #expect(withReset.busProbe.appliedResetGen.3 == 1)
        #expect(withReset.busProbe.appliedBypass.3 == 0)
        let noReset = MasterChainPair(Self.sixStages())
        let b = Self.run(noReset, steps(resetOnEnable: false), "resetOnEnable false")
        #expect(noReset.busProbe.appliedResetGen.3 == 0)
        // Up to the re-enable both are the same; from it the reset shows.
        let cut = 20 * 512
        #expect(Array(a.cpp.l[..<cut]) == Array(b.cpp.l[..<cut]))
        #expect(Array(a.cpp.l[cut..<(cut + 512)]) != Array(b.cpp.l[cut..<(cut + 512)]),
                "the reset at the re-enable changed nothing")
    }

    @Test("Two publishes between blocks: only the newest is adopted, and its reset bump still resets")
    func resetGenSkippedConfig() {
        var s = Self.blocks(30)
        s[0].publish = { $0.updateParams(Self.hotParams) }
        s[15].publish = { c in
            c.edit { $0.setBypass(true, at: Self.tapeIdx, resetOnEnable: true) }
            c.edit { $0.setBypass(false, at: Self.tapeIdx, resetOnEnable: true) }
        }
        let pair = MasterChainPair(Self.sixStages())
        let r = Self.run(pair, s, "skipped config")
        #expect(pair.busProbe.appliedResetGen.1 == 1)
        #expect(pair.busProbe.appliedBypass.1 == 0)
        // Against the same run without the publishes: the reset happened.
        var plain = Self.blocks(30)
        plain[0].publish = { $0.updateParams(Self.hotParams) }
        let q = Self.expectChainIdentical(Self.sixStages(), plain, "no reset")
        let cut = 15 * 512
        #expect(Array(r.cpp.l[..<cut]) == Array(q.cpp.l[..<cut]))
        #expect(Array(r.cpp.l[cut...]) != Array(q.cpp.l[cut...]), "the skipped config's reset was lost")
    }

    @Test("A rebuild, then a bypass publish before the next block: no reset of the fresh stages")
    func rebuildThenBypassSameBlock() {
        let pair = MasterChainPair(Self.sixStages())
        var s = Self.blocks(40)
        s[0].publish = { c in
            c.updateParams(Self.hotParams)
            // Bump the Tape's reset count on the first chain.
            c.edit { $0.setBypass(true, at: Self.tapeIdx, resetOnEnable: true) }
            c.edit { $0.setBypass(false, at: Self.tapeIdx, resetOnEnable: true) }
        }
        s[20].publish = { c in
            let other = MasterBusChain()  // fresh effects
            other.effects = Self.sixStages()
            other.updateParams(Self.hotParams)
            other.edit { $0.setBypass(true, at: Self.valveIdx, resetOnEnable: false) }
            c.install(from: other)
            // The bypass publish lands in the same slot run as the rebuild:
            // the valve is re-enabled with a reset bump, Console bypassed.
            c.edit { cfg in
                cfg.setBypass(false, at: Self.valveIdx, resetOnEnable: true)
                cfg.setBypass(true, at: Self.consoleIdx, resetOnEnable: true)
            }
        }
        let r = Self.run(pair, s, "rebuild then bypass")
        Self.expectEngaged(r, "rebuild then bypass")
        let probe = pair.busProbe
        let latest = pair.chain.latestConfigForTesting
        #expect(probe.appliedChainGen == latest.chainGen)
        #expect(probe.unit == pair.unit(chainGen: latest.chainGen))
        // The reset counts were copied, not acted on.
        #expect(probe.appliedResetGen.3 == latest.resetGen[Self.valveIdx])
        #expect(latest.resetGen[Self.valveIdx] == 1)
        #expect(probe.appliedBypass.4 == 1)
        #expect(probe.appliedBypass.3 == 0)
        // The fresh unit started clean: its first block equals a fresh pair
        // fed the second chain's config from the start.
        var fresh = Self.blocks(20)
        fresh[0].publish = { c in
            c.updateParams(Self.hotParams)
            c.edit { $0.setBypass(true, at: Self.consoleIdx, resetOnEnable: false) }
        }
        let tail = (l: Array(r.input.l[(20 * 512)...]), r: Array(r.input.r[(20 * 512)...]))
        let f = Self.expectChainIdentical(Self.sixStages(), fresh, input: tail, "fresh second chain")
        #expect(Array(r.cpp.l[(20 * 512)...]) == f.cpp.l, "the rebuilt chain did not start clean")
    }

    @Test("A new chainGen copies the reset counts without resetting, even on a warm unit")
    func newChainCopiesResetGens() {
        // A reset of a fresh unit is silent, so this runs on a unit that has
        // rendered (as `install(from:)` of a chain whose stages ran):
        // bus A moves to a new chainGen with moved reset counts on the same
        // unit, twin B keeps its config; both go on equal. Then A bumps a
        // count within its chain: that resets, so they part.
        let types: [Int32] = [1, 2, 3, 4, 5, 6]
        func make() -> (OpaquePointer, OpaquePointer) {
            (gdsp_master_bus_create()!,
             types.withUnsafeBufferPointer { gdsp_master_unit_create($0.baseAddress, 6, 44100)! })
        }
        let (busA, unitA) = make(), (busB, unitB) = make()
        defer {
            gdsp_master_bus_destroy(busA); gdsp_master_bus_destroy(busB)
            gdsp_master_unit_destroy(unitA); gdsp_master_unit_destroy(unitB)
        }
        var c1 = GDSPMasterConfig(MasterBusChain.Config(
            effects: Self.sixStages(), params: Self.hotParams,
            bypass: Array(repeating: false, count: 6), resetGen: Array(repeating: 0, count: 6), chainGen: 1))
        let input = M.hot(frames: 40 * 512)
        func render(_ bus: OpaquePointer, block k: Int) -> [Float] {
            var l = Array(input.l[(k * 512)..<((k + 1) * 512)])
            var r = Array(input.r[(k * 512)..<((k + 1) * 512)])
            gdsp_master_bus_process(bus, &l, &r, 512)
            return l + r
        }
        gdsp_master_bus_adopt(busA, unitA, &c1)
        gdsp_master_bus_adopt(busB, unitB, &c1)
        for k in 0..<20 { #expect(render(busA, block: k) == render(busB, block: k)) }

        var c2 = c1
        c2.chainGen = 2
        c2.resetGen.1 = 3
        c2.resetGen.3 = 5
        gdsp_master_bus_adopt(busA, unitA, &c2)
        gdsp_master_bus_adopt(busB, unitB, &c1)
        var probe = GDSPMasterBusProbe()
        gdsp_master_bus_probe(busA, &probe)
        #expect(probe.appliedChainGen == 2 && probe.appliedResetGen.1 == 3 && probe.appliedResetGen.3 == 5)
        for k in 20..<30 {
            #expect(render(busA, block: k) == render(busB, block: k), "new chain reset a stage (block \(k))")
        }

        var c3 = c2
        c3.resetGen.3 = 6
        gdsp_master_bus_adopt(busA, unitA, &c3)
        gdsp_master_bus_adopt(busB, unitB, &c1)
        #expect(render(busA, block: 30) != render(busB, block: 30), "a moved count on the same chain did not reset")
    }

    @Test("Params apply before the reset: a skipped edit with new values and a re-enable snaps to them")
    func paramsBeforeResetOnReenable() {
        // The Limiter's reset snaps its ceiling and drive smoothers to the
        // targets, so the order shows: params first snaps to the new values,
        // reset first snaps to the old ones and ramps. Tape and Valve take
        // new values in the same edit. Swapping the update and the reset in
        // gdsp_master_bus_adopt turns this red (review of Task 10, finding 1).
        let staged = [Self.tapeIdx, Self.valveIdx, Self.limIdx]
        var s = Self.blocks(40)
        s[0].publish = { $0.updateParams(Self.hotParams) }
        s[10].publish = { $0.edit { cfg in for i in staged { cfg.setBypass(true, at: i, resetOnEnable: true) } } }
        s[20].publish = { c in
            c.updateParams(["comp_threshold": -20])  // skipped by the reader
            c.edit { cfg in
                cfg.mergeParams(["lim_ceiling": -3, "lim_drive": 12, "valve_drive": 2, "valve_bias": 0.7,
                                 "valve_tube": 0, "tape_drive": 1, "tape_head_bump": 2, "tape_speed": 2])
                for i in staged { cfg.setBypass(false, at: i, resetOnEnable: true) }
            }
        }
        let pair = MasterChainPair(Self.sixStages())
        let r = Self.run(pair, s, "params before reset")
        Self.expectEngaged(r, "params before reset")
        let p = pair.busProbe
        #expect(p.appliedResetGen.1 == 1 && p.appliedResetGen.3 == 1 && p.appliedResetGen.5 == 1)
        #expect(p.appliedBypass.1 == 0 && p.appliedBypass.3 == 0 && p.appliedBypass.5 == 0)
    }

    @Test("Compressor and Limiter bypass through the bus: meters stale while bypassed, zero at the reset")
    func dynamicsBypassReset() {
        func make(resetOnEnable: Bool) -> (MasterChainPair, Result) {
            let pair = MasterChainPair(Self.sixStages())
            let input = M.hot(frames: 60 * 512)
            func slice(_ a: Int, _ b: Int) -> (l: [Float], r: [Float]) {
                (Array(input.l[(a * 512)..<(b * 512)]), Array(input.r[(a * 512)..<(b * 512)]))
            }
            var warm = Self.blocks(20)
            warm[0].publish = { $0.updateParams(Self.hotParams) }
            Self.run(pair, warm, input: slice(0, 20), "dynamics warm, reset \(resetOnEnable)",
                     function: "dynamicsBypassReset()")
            let engaged = pair.cppGR
            #expect(engaged[0] > 0 && engaged[1] > 0, "the meters never moved")
            var off = Self.blocks(20)
            off[0].publish = { $0.edit { cfg in
                cfg.setBypass(true, at: Self.compIdx, resetOnEnable: resetOnEnable)
                cfg.setBypass(true, at: Self.limIdx, resetOnEnable: resetOnEnable)
            } }
            Self.run(pair, off, input: slice(20, 40), "dynamics bypassed, reset \(resetOnEnable)",
                     function: "dynamicsBypassReset()")
            // Bypassed stages do not run: both meters hold their last value.
            #expect(pair.cppGR.map(\.bitPattern) == engaged.map(\.bitPattern), "C++ meter not stale")
            pair.publish { $0.edit { cfg in
                cfg.setBypass(false, at: Self.compIdx, resetOnEnable: resetOnEnable)
                cfg.setBypass(false, at: Self.limIdx, resetOnEnable: resetOnEnable)
            } }
            // Quiescent adoption: the reset zeroes the meters.
            pair.adoptPending()
            let expected: [Float] = resetOnEnable ? [0, 0] : engaged
            #expect(pair.cppGR.map(\.bitPattern) == expected.map(\.bitPattern))
            let r = Self.run(pair, Self.blocks(20), input: slice(40, 60), "dynamics re-enabled, reset \(resetOnEnable)",
                             function: "dynamicsBypassReset()")
            return (pair, r)
        }
        let (withReset, a) = make(resetOnEnable: true)
        let (noReset, b) = make(resetOnEnable: false)
        #expect(withReset.busProbe.appliedResetGen.0 == 1 && withReset.busProbe.appliedResetGen.5 == 1)
        #expect(noReset.busProbe.appliedResetGen.0 == 0 && noReset.busProbe.appliedResetGen.5 == 0)
        #expect(a.cpp.l != b.cpp.l, "the dynamics reset changed nothing")
    }

    @Test("Rebuilds that change the stage count (6, 3, 6, 0, 6), and an empty chain")
    func rebuildStageCounts() {
        var s = Self.blocks(80)
        s[0].publish = { $0.updateParams(Self.hotParams) }
        s[20].publish = { c in
            c.effects = [.limiter(), .valve(), .compressor()]
            c.updateParams(Self.hotParams)
        }
        s[40].publish = { c in
            c.effects = Self.sixStages()
            c.updateParams(Self.hotParams)
            c.edit { $0.setBypass(true, at: Self.tapeIdx, resetOnEnable: true) }
        }
        s[55].publish = { $0.effects = [] }
        s[65].publish = { c in
            c.effects = Self.sixStages()
            c.updateParams(Self.hotParams)
        }
        let pair = MasterChainPair(Self.sixStages())
        let r = Self.run(pair, s, "stage counts")
        Self.expectEngaged(r, "stage counts")
        // Each rebuild's old unit was destroyed after its adoption block.
        #expect(pair.destroyedUnits == 4)
        // The empty stretch passes the input through.
        let a = 55 * 512, b = 65 * 512
        #expect(Array(r.cpp.l[a..<b]) == Array(r.input.l[a..<b]))
        #expect(Array(r.cpp.r[a..<b]) == Array(r.input.r[a..<b]))

        // An empty chain from the start.
        let e = Self.expectChainIdentical([], Self.blocks(10), "empty chain",
                                         allow: .equalsInput("an empty chain is a passthrough"))
        #expect(e.cpp.l == e.input.l && e.cpp.r == e.input.r)
    }

    @Test("Negative control: a C++ side fed a stale config goes red")
    func harnessNegativeControl() {
        // Two pairs fed the same publishes, except that at block 10 one
        // captures the new config for its bus and the other does not: the
        // stale bus parts from the fresh one there.
        let fresh = MasterChainPair(Self.sixStages()), stale = MasterChainPair(Self.sixStages())
        for pair in [fresh, stale] { pair.publish { $0.updateParams(Self.hotParams) } }
        let input = M.hot(frames: 20 * 512)
        var s = M.Render(l: [], r: [], probes: [])
        var c = M.Render(l: [], r: [], probes: [])
        for k in 0..<20 {
            if k == 10 {
                let change: (MasterBusChain) -> Void = {
                    $0.updateParams(["lim_ceiling": -3, "comp_threshold": -36, "valve_drive": 1])
                }
                fresh.publish(change)
                stale.publishWithoutCapture(change)
            }
            let l = Array(input.l[(k * 512)..<((k + 1) * 512)]), r = Array(input.r[(k * 512)..<((k + 1) * 512)])
            let a = fresh.render(l, r), b = stale.render(l, r)
            c.l += a.cpp.l; c.r += a.cpp.r
            s.l += b.cpp.l; s.r += b.cpp.r
        }
        let cut = 10 * 512
        #expect(Array(s.l[..<cut]) == Array(c.l[..<cut]) && Array(s.r[..<cut]) == Array(c.r[..<cut]))
        #expect(!M.strictlyIdentical(s, c), "the harness cannot see a stale config")
    }

    @Test("A publish with only Tape keys keeps every other stage's settings")
    func paramsOnlyWhenPresent() {
        var s = Self.blocks(30)
        s[0].publish = { $0.updateParams(Self.hotParams) }
        s[10].publish = { $0.edit { $0.params = ["tape_drive": 3, "tape_head_bump": 6, "tape_speed": 0] } }
        let r = Self.expectChainIdentical(Self.sixStages(), s, "tape only")
        Self.expectEngaged(r, "tape only")
        // Non-vacuous: resetting the other stages to defaults sounds different.
        var d = Self.blocks(30)
        d[0].publish = { $0.updateParams(Self.hotParams) }
        d[10].publish = { c in
            let defaults = Self.sixStages().reduce(into: [String: Double]()) { $0.merge($1.defaultParams) { $1 } }
            c.edit { $0.params = defaults.merging(["tape_drive": 3, "tape_head_bump": 6, "tape_speed": 0]) { $1 } }
        }
        let q = Self.expectChainIdentical(Self.sixStages(), d, "defaults then tape")
        #expect(Array(r.cpp.l[(10 * 512)...]) != Array(q.cpp.l[(10 * 512)...]))
    }

    @Test("A shorter bypass array keeps each uncovered stage's applied bypass")
    func shorterBypassArray() {
        var s = Self.blocks(30)
        s[0].publish = { c in
            c.updateParams(Self.hotParams)
            c.edit {
                $0.setBypass(true, at: Self.consoleIdx, resetOnEnable: false)
                $0.setBypass(true, at: Self.valveIdx, resetOnEnable: false)
            }
        }
        // Same chain: drop the last three flags (Valve, Console, Limiter).
        s[10].publish = { c in
            c.editUncheckedForTesting { cfg in
                cfg.bypass.removeLast(3)
                cfg.params["comp_threshold"] = -12
            }
        }
        let pair = MasterChainPair(Self.sixStages())
        let r = Self.run(pair, s, "shorter bypass")
        Self.expectEngaged(r, "shorter bypass")
        #expect(pair.chain.latestConfigForTesting.bypass.count == 3)
        let p = pair.busProbe
        #expect(p.appliedBypass.3 == 1 && p.appliedBypass.4 == 1 && p.appliedBypass.5 == 0)
        // The C side clamps the counts itself (review F6): a negative count
        // covers no stage (each keeps its applied bypass), a huge one reads
        // the eight array slots and no further.
        var cfg = GDSPMasterConfig(pair.chain.latestConfigForTesting)
        cfg.bypassCount = -1
        cfg.resetGenCount = -3
        gdsp_master_bus_adopt(pair.bus, pair.adoptedUnit, &cfg)
        #expect(pair.busProbe.appliedBypass.3 == 1 && pair.busProbe.appliedBypass.4 == 1)
        cfg.bypassCount = 1000
        cfg.resetGenCount = 1000
        gdsp_master_bus_adopt(pair.bus, pair.adoptedUnit, &cfg)
        #expect(pair.busProbe.appliedBypass.3 == 0 && pair.busProbe.appliedBypass.4 == 0)
        #expect(pair.busProbe.appliedResetGen.3 == 0)
    }

    #if DEBUG
    @Test("MasterBusChain asserts one bypass flag per effect on every publish")
    func bypassCountAsserted() async {
        let ok = MasterBusChain.Config(effects: [.limiter()], bypass: [false], resetGen: [0])
        #expect(MasterBusChain.bypassCoversEffects(ok))
        var short = ok
        short.bypass = []
        #expect(!MasterBusChain.bypassCoversEffects(short))
        await #expect(processExitsWith: .failure) {
            let chain = MasterBusChain()
            chain.effects = [.limiter()]
            chain.edit { $0.bypass = [] }
        }
        await #expect(processExitsWith: .failure) {
            let other = MasterBusChain()
            other.effects = [.limiter(), .compressor()]
            other.editUncheckedForTesting { $0.bypass = [false] }
            MasterBusChain().install(from: other)
        }
    }
    #endif

    @Test("A chain in any order: Limiter, Valve, Compressor")
    func arbitraryOrder() {
        var s = Self.blocks(60)
        s[0].publish = { $0.updateParams(Self.hotParams) }
        s[30].publish = { $0.edit { $0.setBypass(true, at: 1, resetOnEnable: true) } }
        s[40].publish = { $0.edit { $0.setBypass(false, at: 1, resetOnEnable: true) } }
        let r = Self.expectChainIdentical([.limiter(), .valve(), .compressor()],
                                          s, "L V C")
        Self.expectEngaged(r, "L V C")
    }

    @Test("Adopt and process allocate nothing: params, bypass resets and rebuilds")
    func busDoesNotAllocate() {
        let types: [Int32] = [1, 2, 3, 4, 5, 6]
        let units: [OpaquePointer] = (0..<6).map { _ in
            types.withUnsafeBufferPointer { gdsp_master_unit_create($0.baseAddress, 6, 44100)! }
        }
        let bus = gdsp_master_bus_create()!
        defer {
            gdsp_master_bus_destroy(bus)
            units.forEach { gdsp_master_unit_destroy($0) }
        }
        // Configs built before the loop: per chain k (chainGen k + 1), three
        // variants (hot params; valve bypassed; valve back with a reset bump).
        var rng = SplitMix64(seed: 0x77)
        let configs = UnsafeMutablePointer<GDSPMasterConfig>.allocate(capacity: 18)
        defer { configs.deallocate() }
        for k in 0..<6 {
            for v in 0..<3 {
                var c = MasterBusChain.Config(effects: Self.sixStages(), bypass: Array(repeating: false, count: 6),
                                              resetGen: Array(repeating: UInt32(k), count: 6))
                c.chainGen = UInt32(k + 1)
                c.params = v == 0 ? Self.hotParams : Self.drawParams(&rng)
                if v == 1 { c.bypass[Self.valveIdx] = true; c.bypass[Self.tapeIdx] = true }
                if v == 2 { c.resetGen[Self.valveIdx] &+= 1; c.resetGen[Self.tapeIdx] &+= 1 }
                (configs + (k * 3 + v)).initialize(to: GDSPMasterConfig(c))
            }
        }
        let n = 512
        let l = UnsafeMutablePointer<Float>.allocate(capacity: n)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: n)
        defer { l.deallocate(); r.deallocate() }
        let src = M.hot(frames: n)
        var gr: Float = 0
        src.l.withUnsafeBufferPointer { sl in
            src.r.withUnsafeBufferPointer { sr in
                gdsp_malloc_counter_begin()
                gdsp_alloc_counter_begin()
                for i in 0..<300 {
                    let k = i / 60
                    if i % 3 == 0 { gdsp_master_bus_adopt(bus, units[k], configs + (k * 3 + (i / 3) % 3)) }
                    l.update(from: sl.baseAddress!, count: n)
                    r.update(from: sr.baseAddress!, count: n)
                    gdsp_master_bus_process(bus, l, r, Int32(n))
                    gr += gdsp_master_unit_gain_reduction(units[k], Int32(GDSP_MASTER_COMPRESSOR))
                }
                let news = gdsp_alloc_counter_end()
                let mallocs = gdsp_malloc_counter_end()
                #expect(mallocs == 0, "malloc counter \(mallocs)")
                #expect(news == 0, "operator new counter \(news)")
            }
        }
        var p = GDSPMasterBusProbe()
        gdsp_master_bus_probe(bus, &p)
        #expect(p.processedFrames == Int64(300 * n))
        #expect(p.appliedChainGen == 5)
        #expect(gr > 0)
    }

    @Test("NULL and empty guards")
    func busGuards() {
        let bus = gdsp_master_bus_create()!
        defer { gdsp_master_bus_destroy(bus) }
        var l: [Float] = [0.5, -0.5], r: [Float] = [0.25, -0.25]
        var c = GDSPMasterConfig(MasterBusChain.Config())
        gdsp_master_bus_adopt(nil, nil, &c)
        gdsp_master_bus_adopt(bus, nil, nil)
        gdsp_master_bus_adopt(bus, nil, &c)
        gdsp_master_bus_process(bus, &l, &r, 2)
        gdsp_master_bus_process(nil, &l, &r, 2)
        #expect(l == [0.5, -0.5] && r == [0.25, -0.25])
        var p = GDSPMasterBusProbe()
        gdsp_master_bus_probe(bus, &p)
        #expect(p.unit == nil && p.processedFrames == 0)
        gdsp_master_bus_probe(nil, &p)
        gdsp_master_bus_probe(bus, nil)
        // The bus and the one-stage path share one frame counter per stage
        // (review F5).
        var type = Int32(GDSP_MASTER_LIMITER)
        let u = gdsp_master_unit_create(&type, 1, 44100)!
        defer { gdsp_master_unit_destroy(u) }
        c.chainGen = 1
        c.bypassCount = 1
        gdsp_master_bus_adopt(bus, u, &c)
        gdsp_master_bus_process(bus, &l, &r, 2)
        gdsp_master_unit_process(u, 0, &l, &r, 2)
        gdsp_master_bus_process(bus, &l, &r, 0)
        var sp = GDSPMasterStageProbe()
        gdsp_master_unit_probe(u, 0, &sp)
        #expect(sp.processedFrames == 4)
    }
}
