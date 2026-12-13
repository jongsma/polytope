import Foundation
import GroovyDSP

/// The master bus: a fixed-order list of effects, handed from the UI thread
/// to the audio thread as one full-state `Config` through a `TripleBuffer`.
///
/// UI thread (single writer): `effects` (set publishes a new chain),
/// `updateParams`, `edit`, `install(from:)`, `adoptPending()`, and the
/// readers `effects`, `isBypassed(at:)`, `gainReductionDb`,
/// `limiterGainReductionDb`. Every publish
/// carries the merged params (latest key wins, which equals today's
/// sequential application since every effect's `updateParams` is pure field
/// writes), each stage's bypass flag and reset count, the chain count, the
/// chain's C++ unit (`MasterChainUnit`, built when `effects` is replaced)
/// and the same state as the C struct the C++ bus adopts (`Config.c`).
///
/// Audio thread (FX to C++ item 4): `process` and `processPass4` adopt
/// the newest config first. Adoption hands the slot's unit and `c` to the
/// persistent `GDSPMasterBus` (`gdsp_master_bus_adopt`: params, bypass, a
/// reset for a stage switched off and on again, even when the reader skipped
/// the bypassed config) and writes only the descriptors' `bypass`
/// (`MasterStage`), then the bus runs in C++. It reads the slot in
/// place through `current`; no stored property keeps the effects array or
/// the unit, so nothing outlives the next `acquire()`.
/// Effects and units are freed only when the writer overwrites a slot, on
/// the UI thread, or with the chain itself (its deinit, after the last
/// render).
///
/// Bus contract (`gdsp_master_bus_adopt`): every `acquire()` that returns
/// true is followed by the bus adopt before the next bus process, so the
/// bus never holds a unit whose last slot the writer may overwrite.
///
/// Once a chain has adopted its effects, their `bypass` and params belong to
/// the audio thread: change them only through this class (plan review 11;
/// DEBUG asserts at adoption that `bypass` was not written outside it).
class MasterBusChain {
    /// One full chain state. `bypass`, `resetGen` are parallel to `effects`.
    struct Config {
        var effects: [MasterStage] = []
        /// Every param key pushed so far, latest value wins.
        var params: [String: Double] = [:]
        var bypass: [Bool] = []
        /// Per stage: bumped on a bypassed -> active edge that resets.
        var resetGen: [UInt32] = []
        /// Bumped whenever `effects` is replaced (`effects` set, `install`).
        var chainGen: UInt32 = 0
        /// The C++ stages of `effects` (ruling 2), carried forward by every
        /// edit of the same chain; nil only before the first chain.
        var unit: MasterChainUnit? = nil
        /// This config as the C++ bus adopts it (ruling 4). `MasterBusChain`
        /// refreshes it at every publish; the audio side reads only this.
        var c = GDSPMasterConfig()

        mutating func mergeParams(_ p: [String: Double]) {
            params.merge(p) { _, new in new }
        }

        /// Set stage `i`'s bypass. A true -> false edge with `resetOnEnable`
        /// bumps its reset count, so the audio thread resets the stage when
        /// it adopts this config (or any later one).
        mutating func setBypass(_ on: Bool, at i: Int, resetOnEnable: Bool) {
            guard i >= 0 && i < bypass.count else { return }
            if resetOnEnable && bypass[i] && !on {
                resetGen[i] &+= 1
            }
            bypass[i] = on
        }
    }

    /// Most stages a chain may hold (the audio side's preallocated state).
    static let maxStages = 8

    private let config = TripleBuffer(Config())

    /// The rate every C++ stage renders at (ruling 5): the units are built
    /// for it, and the C++ path ignores `process`'s `sampleRate` argument
    /// (DEBUG asserts they agree).
    let sampleRate: Int

    /// The C++ adoption state (`GDSPMasterBus *`), persistent across chains;
    /// it borrows the adopted unit.
    private let bus: OpaquePointer

    /// `processPass4`'s master peaks (left, right), chain-owned so the call
    /// allocates nothing.
    private let peaks: UnsafeMutablePointer<Float>

    init(sampleRate: Int = Const.sampleRate) {
        self.sampleRate = sampleRate
        bus = gdsp_master_bus_create()!
        peaks = .allocate(capacity: 2)
        peaks.initialize(repeating: 0, count: 2)
    }

    deinit {
        gdsp_master_bus_destroy(bus)
        peaks.deinitialize(count: 2)
        peaks.deallocate()
    }

    /// `c` with its C config refreshed (every publish).
    private static func sealed(_ c: Config) -> Config {
        var c = c
        c.c = GDSPMasterConfig(c)
        return c
    }

    /// Whether `c`'s unit was built from its effects (DEBUG asserts it at
    /// every publish).
    private static func unitMatchesEffects(_ c: Config) -> Bool {
        guard let unit = c.unit else { return c.effects.isEmpty }
        return unit.types == c.effects.map(\.stageType)
    }

    // Audio side (reader), preallocated; written only at adoption.
    private var appliedChainGen: UInt32 = 0
    private var appliedResetGen = [UInt32](repeating: 0, count: MasterBusChain.maxStages)
    private var appliedBypass = [Bool](repeating: false, count: MasterBusChain.maxStages)

    // MARK: - UI thread

    /// The published stages. Setting publishes a new chain: each stage's
    /// bypass is captured from the descriptor's current `bypass`, no params,
    /// fresh reset counts. The C++ unit is built from the stages' kinds
    /// only, with each stage at its defaults: settings written on a
    /// descriptor before this set do not reach it, so configure a chain
    /// through `updateParams` / `edit` after it.
    var effects: [MasterStage] {
        get { config.latest.effects }
        set {
            precondition(newValue.count <= Self.maxStages, "MasterBusChain: too many stages")
            let gen = config.latest.chainGen &+ 1
            config.publish(Self.sealed(Config(
                effects: newValue,
                params: [:],
                bypass: newValue.map(\.bypass),
                resetGen: [UInt32](repeating: 0, count: newValue.count),
                chainGen: gen,
                unit: MasterChainUnit(stages: newValue, sampleRate: sampleRate))))
        }
    }

    /// Change the published config, as one publish.
    func edit(_ body: (inout Config) -> Void) {
        config.edit { c in
            body(&c)
            assert(Self.bypassCoversEffects(c), "MasterBusChain: one bypass flag per effect")
            assert(Self.unitMatchesEffects(c), "MasterBusChain: replace effects through `effects`")
            c = Self.sealed(c)
        }
    }

    /// Whether `c` has one bypass flag per effect. Every publish holds it
    /// (DEBUG assert): the C++ bus falls back to its own applied bypass for
    /// a stage past a shorter array, Swift to the descriptor's flag, and the two
    /// agree only on the same chain (FX to C++ item 4, ruling 24).
    static func bypassCoversEffects(_ c: Config) -> Bool {
        c.bypass.count == c.effects.count
    }

    #if DEBUG
    /// `edit` without the bypass-length assert: tests of the shorter
    /// bypass array fallback (ruling 24) only.
    func editUncheckedForTesting(_ body: (inout Config) -> Void) {
        config.edit { c in
            body(&c)
            c = Self.sealed(c)
        }
    }
    #endif

    /// Push a params dict through to every effect (each reads only its own
    /// keys), merged into the published params.
    func updateParams(_ params: [String: Double]) {
        edit { $0.mergeParams(params) }
    }

    /// The published bypass of stage `i`.
    func isBypassed(at i: Int) -> Bool {
        let c = config.latest
        return i >= 0 && i < c.bypass.count ? c.bypass[i] : false
    }

    /// Replace this chain's state with `other`'s published one (fresh
    /// effects with their params and bypass, and their unit: ruling 2)
    /// under a new chain count. The audio thread adopts the reset counts
    /// without resetting: fresh effects and stages start clean. `other` is
    /// a chain nothing renders (`makeMasterBusChain`), at this chain's rate.
    func install(from other: MasterBusChain) {
        var c = other.config.latest
        precondition(c.effects.count <= Self.maxStages, "MasterBusChain: too many stages")
        assert(other.sampleRate == sampleRate, "MasterBusChain: install from a chain of another rate")
        c.chainGen = config.latest.chainGen &+ 1
        assert(Self.bypassCoversEffects(c), "MasterBusChain: one bypass flag per effect")
        config.publish(Self.sealed(c))
    }

    /// Quiescent adoption: only while no thread runs `process` (export
    /// snapshot, tests). The bus adopts the slot's unit and C config, and
    /// the descriptors take its bypass (`adoptCurrent`).
    func adoptPending() {
        if config.adoptPending() { adoptCurrent() }
    }

    /// Current compressor gain reduction in dB. Read from UI thread for
    /// metering (ruling 14). It reads the first compressor stage of the
    /// writer's `latest` config's unit, not the adopted one: just after a rebuild the meter may
    /// read the new, not yet playing stage (0 dB) for up to one callback.
    var gainReductionDb: Float {
        config.withLatest { c in
            c.pointee.unit?.gainReduction(type: Int32(GDSP_MASTER_COMPRESSOR)) ?? 0
        }
    }

    /// Peak per-block gain reduction in dB applied by the limiter (positive
    /// = magnitude of attenuation). Returns 0 if no limiter is in the chain.
    /// Read as `gainReductionDb`.
    var limiterGainReductionDb: Float {
        config.withLatest { c in
            c.pointee.unit?.gainReduction(type: Int32(GDSP_MASTER_LIMITER)) ?? 0
        }
    }

    /// Quiescent: the C++ bus's adoption state.
    func busProbe() -> GDSPMasterBusProbe {
        var p = GDSPMasterBusProbe()
        gdsp_master_bus_probe(bus, &p)
        return p
    }

    /// Quiescent: stage `i` of the adopted slot's unit (zeros without a
    /// unit or out of range).
    func stageProbe(_ i: Int) -> GDSPMasterStageProbe {
        config.current.pointee.unit?.probe(i) ?? GDSPMasterStageProbe()
    }

    #if DEBUG
    /// The writer's latest unit (UI thread; tests).
    var latestUnitForTesting: MasterChainUnit? { config.latest.unit }
    /// The adopted slot's unit (render thread or quiescent; tests).
    var adoptedUnitForTesting: MasterChainUnit? { config.current.pointee.unit }
    #endif

    /// The effects the audio side has adopted (not `latest`). Render
    /// thread or quiescent only; tests.
    var adoptedEffectsForTesting: [MasterStage] { config.current.pointee.effects }

    /// The adopted config (render thread or quiescent) and the writer's
    /// latest one (UI thread). Tests.
    var adoptedConfigForTesting: Config { config.current.pointee }
    var latestConfigForTesting: Config { config.latest }

    // MARK: - Audio thread

    /// Adopt the current slot (right after an `acquire()` that returned
    /// true, or quiescent from `adoptPending`): the bus contract. The
    /// slot's unit and C config to the bus, and the descriptors' bypass.
    /// No allocation, free or lock.
    @inline(__always)
    private func adoptCurrent() {
        let slot = config.current
        gdsp_master_bus_adopt(bus, slot.pointee.unit?.handle, &slot.pointee.c)
        applyAdoptedBypass()
    }

    /// The Swift side of an adoption (ruling 6): the descriptors' `bypass` as
    /// the bus applies it (a stage past a shorter bypass array keeps its
    /// applied bypass, false on a new chain: ruling 24) and the chain and
    /// reset bookkeeping, without params or resets (the C++ stages carry
    /// those).
    private func applyAdoptedBypass() {
        let c = config.current
        let newChain = c.pointee.chainGen != appliedChainGen
        let count = min(c.pointee.effects.count, Self.maxStages)
        if newChain {
            appliedChainGen = c.pointee.chainGen
            for i in 0..<Self.maxStages { appliedBypass[i] = false }
            for i in 0..<count {
                appliedResetGen[i] = i < c.pointee.resetGen.count ? c.pointee.resetGen[i] : 0
            }
        }
        for i in 0..<count {
            let effect = c.pointee.effects[i]
            #if DEBUG
            if !newChain {
                assert(effect.bypass == appliedBypass[i],
                       "MasterBusChain: \(effect.name) bypass written outside the chain")
            }
            #endif
            let bypass = i < c.pointee.bypass.count ? c.pointee.bypass[i] : appliedBypass[i]
            effect.bypass = bypass
            appliedBypass[i] = bypass
            if i < c.pointee.resetGen.count { appliedResetGen[i] = c.pointee.resetGen[i] }
        }
    }

    /// Audio thread: adopt the newest config, then run every active stage in
    /// order over `min(frameCount, left.count, right.count)` frames in the
    /// C++ bus, in place.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if config.acquire() { adoptCurrent() }
        assert(sampleRate == self.sampleRate, "MasterBusChain renders at its own rate (ruling 5)")
        let n = max(0, min(frameCount, left.count, right.count))
        guard n > 0 else { return }
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_master_bus_process(bus, l.baseAddress, r.baseAddress, Int32(n))
            }
        }
    }

    /// Audio thread: `process(left:right:...)` on `frameCount` frames at
    /// `left` / `right` (each at least `frameCount` long), in place, in
    /// chunks of at most `GDSP_MAX_FRAMES` frames. It adopts the newest
    /// config once per call, before the first chunk, as the array path does
    /// (also for `frameCount <= 0`), so every chunk of one call renders the
    /// same config. Each chunk's pointers go to the bus. Allocates nothing.
    func process(leftPointer left: UnsafeMutablePointer<Float>, rightPointer right: UnsafeMutablePointer<Float>,
                 frameCount: Int, sampleRate: Int) {
        if config.acquire() { adoptCurrent() }
        assert(sampleRate == self.sampleRate, "MasterBusChain renders at its own rate (ruling 5)")
        let cap = Int(GDSP_MAX_FRAMES)
        var done = 0
        while done < frameCount {
            let n = min(cap, frameCount - done)
            gdsp_master_bus_process(bus, left + done, right + done, Int32(n))
            done += n
        }
    }

    /// Audio thread: pass 4 of the render callback (ruling 20) on
    /// `master`'s lane 0, in place, over `min(frames, master.capacity)`
    /// frames: the master lane's FILTER -> CRUSH -> STUTTER (`fxChain`'s
    /// `masterLane`), this chain, the soft clip (`gdsp_soft_clip`, times
    /// `Const.softClipCeiling`), the master peaks into `meter`
    /// (`masterLeftIndex` / `masterRightIndex`) and the copy to
    /// `outLeft` / `outRight`.
    ///
    /// Adopt, then one `gdsp_master_process` (the lane through
    /// `fxChain.handle`); allocates nothing.
    func processPass4(master: TrackBuffers, frames: Int, stepSamples: Int, fxChain: TrackFXChain,
                      outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                      meter: MeterState) {
        guard master.tracks >= 1 else { return }
        assert(frames <= master.capacity, "MasterBusChain.processPass4: more frames than the master buffers hold")
        let n = max(0, min(frames, master.capacity))
        guard n > 0 else { return }
        let masterL = master.left(0).baseAddress!
        let masterR = master.right(0).baseAddress!
        if config.acquire() { adoptCurrent() }
        var blk = GDSPMasterBlock(frames: Int32(n), stepSamples: Int32(clamping: stepSamples),
                                  masterL: masterL, masterR: masterR,
                                  outL: outLeft, outR: outRight, peaks: peaks)
        gdsp_master_process(bus, fxChain.handle, &blk)
        meter.writePeak(index: MeterState.masterLeftIndex, value: peaks[0])
        meter.writePeak(index: MeterState.masterRightIndex, value: peaks[1])
    }
}
