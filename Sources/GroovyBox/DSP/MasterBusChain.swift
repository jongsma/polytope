import Foundation
import Accelerate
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
/// Audio thread (FX to C++ item 4): `process` adopts the newest config
/// first; so does `processPass4` on the C++ path. In `referenceMode`,
/// `processPass4` runs the master lane FX first and adopts inside
/// `process(leftPointer:)`, as the callback did before. The C++ path hands the slot's unit and `c` to the
/// persistent `GDSPMasterBus` (`gdsp_master_bus_adopt`: params, bypass, a
/// reset for a stage switched off and on again, even when the reader skipped
/// the bypassed config) and writes only the Swift effects' `bypass` (they
/// stay as descriptors), then runs the bus in C++. With `referenceMode` on,
/// the Swift effects adopt and run instead (the reference the fidelity
/// tests compare against, ruling 19) and the bus adopts a NULL unit. Both
/// read the slot in place through `current`; no stored property keeps the
/// effects array or the unit, so nothing outlives the next `acquire()`.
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
        var effects: [MasterBusEffect] = []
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

    /// Setup only, before the chain has rendered anything in either mode
    /// (ruling 20; DEBUG asserts it): the catch-up below restores params and
    /// bypass, not stage state, so a switch after a render is not exact. On:
    /// the Swift effects adopt and run (`process`, and all of `processPass4`
    /// in today's Swift), and the bus adopts a NULL unit, so it holds none
    /// its owner may free. The Swift effects catch up with the adopted
    /// params here (the C++ path writes only their bypass). Off: the bus
    /// adopts the current slot's unit again.
    ///
    /// DEBUG: a chain created under the `MasterLegacy.appleForTesting` seam
    /// starts in reference mode, since the Apple routines it measures exist
    /// only in the Swift path (`processPass4` asserts it never takes the C++
    /// path).
    var referenceMode: Bool = false {
        didSet {
            guard referenceMode != oldValue else { return }
            #if DEBUG
            assert(!renderedForTesting && busProbe().processedFrames == 0,
                   "MasterBusChain: referenceMode switched after a render")
            assert(referenceMode || !legacyAppleForTesting,
                   "MasterBusChain: a legacy-seam chain stays in reference mode")
            #endif
            let slot = config.current
            if referenceMode {
                gdsp_master_bus_adopt(bus, nil, &slot.pointee.c)
                if !slot.pointee.params.isEmpty {
                    for e in slot.pointee.effects { e.updateParams(slot.pointee.params) }
                }
            } else {
                gdsp_master_bus_adopt(bus, slot.pointee.unit?.handle, &slot.pointee.c)
            }
        }
    }

    init(sampleRate: Int = Const.sampleRate) {
        self.sampleRate = sampleRate
        bus = gdsp_master_bus_create()!
        peaks = .allocate(capacity: 2)
        peaks.initialize(repeating: 0, count: 2)
        #if DEBUG
        // Not `didSet` (init): nothing is adopted yet.
        referenceMode = legacyAppleForTesting
        #endif
    }

    #if DEBUG
    /// Set by the reference path's first render (the C++ path's renders
    /// show in `busProbe().processedFrames`): `referenceMode` asserts on it.
    private var renderedForTesting = false
    #endif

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

    #if DEBUG
    /// Latched at creation from `MasterLegacy.appleForTesting` (ruling 11):
    /// pass 4 soft clips the output of this chain with the vForce
    /// `vvtanhf` + `vDSP_vsmul` used before FX to C++ item 4. Measuring
    /// seam only; never read per block from the task-local.
    let legacyAppleForTesting: Bool = MasterLegacy.appleForTesting
    #endif

    /// The Swift chain's scratch pair (FX to C++ item 4, ruling 23),
    /// `GDSP_MAX_FRAMES` each, allocated here (setup): the Swift effects
    /// take `inout [Float]`, so a chain run on pointer buffers
    /// (`process(leftPointer:...)`, pass 4) copies the frames in, runs and
    /// copies back (exact copies), in chunks of at most this length.
    private var scratchL = [Float](repeating: 0, count: Int(GDSP_MAX_FRAMES))
    private var scratchR = [Float](repeating: 0, count: Int(GDSP_MAX_FRAMES))

    // Audio side (reader), preallocated; written only at adoption.
    private var appliedChainGen: UInt32 = 0
    private var appliedResetGen = [UInt32](repeating: 0, count: MasterBusChain.maxStages)
    private var appliedBypass = [Bool](repeating: false, count: MasterBusChain.maxStages)

    // MARK: - UI thread

    /// The published effects. Setting publishes a new chain: each stage's
    /// bypass is captured from the effect's current `bypass`, no params,
    /// fresh reset counts. The C++ unit is built from the effects' stage
    /// types only, with each stage at its defaults: settings written on an
    /// effect before this set reach the reference path only, so configure a
    /// chain through `updateParams` / `edit` after it (DEBUG asserts every
    /// effect built for a rate was built for this chain's).
    var effects: [MasterBusEffect] {
        get { config.latest.effects }
        set {
            precondition(newValue.count <= Self.maxStages, "MasterBusChain: too many stages")
            assert(newValue.allSatisfy { $0.creationSampleRate == nil || $0.creationSampleRate == sampleRate },
                   "MasterBusChain: an effect built for another rate (ruling 5)")
            let gen = config.latest.chainGen &+ 1
            config.publish(Self.sealed(Config(
                effects: newValue,
                params: [:],
                bypass: newValue.map(\.bypass),
                resetGen: [UInt32](repeating: 0, count: newValue.count),
                chainGen: gen,
                unit: MasterChainUnit(effects: newValue, sampleRate: sampleRate))))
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
    /// a stage past a shorter array, Swift to the effect's flag, and the two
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
    /// snapshot, tests reading effect fields). Applies the config to both
    /// sides: the bus (the unit, or NULL in reference mode) and the Swift
    /// effects (params, bypass, resets).
    func adoptPending() {
        if config.adoptPending() {
            let slot = config.current
            gdsp_master_bus_adopt(bus, referenceMode ? nil : slot.pointee.unit?.handle, &slot.pointee.c)
            applyAdopted()
        }
    }

    /// Current compressor gain reduction in dB. Read from UI thread for
    /// metering (ruling 14). It reads the first compressor stage of the
    /// writer's `latest` config's unit (in reference mode its Swift
    /// compressor), not the adopted one: just after a rebuild the meter may
    /// read the new, not yet playing stage (0 dB) for up to one callback.
    var gainReductionDb: Float {
        let reference = referenceMode
        return config.withLatest { c in
            if reference {
                return (c.pointee.effects.first { $0 is BusCompressor } as? BusCompressor)?.gainReductionDb ?? 0
            }
            return c.pointee.unit?.gainReduction(type: Int32(GDSP_MASTER_COMPRESSOR)) ?? 0
        }
    }

    /// Peak per-block gain reduction in dB applied by the limiter (positive
    /// = magnitude of attenuation). Returns 0 if no limiter is in the chain.
    /// Read as `gainReductionDb`.
    var limiterGainReductionDb: Float {
        let reference = referenceMode
        return config.withLatest { c in
            if reference {
                return (c.pointee.effects.first { $0 is BusLimiter } as? BusLimiter)?.gainReductionDb ?? 0
            }
            return c.pointee.unit?.gainReduction(type: Int32(GDSP_MASTER_LIMITER)) ?? 0
        }
    }

    /// Quiescent: the C++ bus's adoption state (non-vacuity: a reference
    /// chain's `processedFrames` stays 0 and its `unit` NULL).
    func busProbe() -> GDSPMasterBusProbe {
        var p = GDSPMasterBusProbe()
        gdsp_master_bus_probe(bus, &p)
        return p
    }

    /// Quiescent: stage `i` of the adopted slot's unit, whatever the mode
    /// (zeros without a unit or out of range).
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
    var adoptedEffectsForTesting: [MasterBusEffect] { config.current.pointee.effects }

    /// The adopted config (render thread or quiescent) and the writer's
    /// latest one (UI thread). Tests.
    var adoptedConfigForTesting: Config { config.current.pointee }
    var latestConfigForTesting: Config { config.latest }

    // MARK: - Audio thread

    /// Apply the adopted config to its effects: params, bypass, and a reset
    /// for each stage whose reset count moved within the same chain. No
    /// allocation, free or lock.
    private func applyAdopted() {
        let c = config.current
        let newChain = c.pointee.chainGen != appliedChainGen
        let count = min(c.pointee.effects.count, Self.maxStages)
        if newChain {
            appliedChainGen = c.pointee.chainGen
            for i in 0..<count {
                appliedResetGen[i] = i < c.pointee.resetGen.count ? c.pointee.resetGen[i] : 0
            }
        }
        let hasParams = !c.pointee.params.isEmpty
        for i in 0..<count {
            let effect = c.pointee.effects[i]
            if hasParams { effect.updateParams(c.pointee.params) }
            #if DEBUG
            if !newChain {
                assert(effect.bypass == appliedBypass[i],
                       "MasterBusChain: \(effect.name) bypass written outside the chain")
            }
            #endif
            let bypass = i < c.pointee.bypass.count ? c.pointee.bypass[i] : effect.bypass
            effect.bypass = bypass
            appliedBypass[i] = bypass
            if i < c.pointee.resetGen.count && c.pointee.resetGen[i] != appliedResetGen[i] {
                effect.reset()
                appliedResetGen[i] = c.pointee.resetGen[i]
            }
        }
    }

    /// Adopt the current slot (right after an `acquire()` that returned
    /// true): the bus contract. C++ path: the slot's unit and C config to
    /// the bus, and the Swift effects' bypass. Reference path: the bus
    /// adopts a NULL unit and the Swift effects adopt in full. No
    /// allocation, free or lock.
    @inline(__always)
    private func adoptCurrent() {
        let slot = config.current
        if referenceMode {
            gdsp_master_bus_adopt(bus, nil, &slot.pointee.c)
            applyAdopted()
        } else {
            gdsp_master_bus_adopt(bus, slot.pointee.unit?.handle, &slot.pointee.c)
            applyAdoptedBypass()
        }
    }

    /// The C++ path's Swift side of an adoption (ruling 6): the effects'
    /// `bypass` as the bus applies it (a stage past a shorter bypass array
    /// keeps its applied bypass, false on a new chain: ruling 24) and the
    /// same chain and reset bookkeeping as `applyAdopted`, without their
    /// params or resets (the C++ stages carry those).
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
    /// order over `min(frameCount, left.count, right.count)` frames: the
    /// C++ bus, or in reference mode the adopted Swift effects in place.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if config.acquire() { adoptCurrent() }
        if referenceMode {
            runReference(left: &left, right: &right, frameCount: frameCount, sampleRate: sampleRate)
            return
        }
        assert(sampleRate == self.sampleRate, "MasterBusChain renders at its own rate (ruling 5)")
        let n = max(0, min(frameCount, left.count, right.count))
        guard n > 0 else { return }
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_master_bus_process(bus, l.baseAddress, r.baseAddress, Int32(n))
            }
        }
    }

    /// The reference path's render (no adoption): every un-bypassed adopted
    /// Swift effect in order, in place.
    private func runReference(left: inout [Float], right: inout [Float],
                              frameCount: Int, sampleRate: Int) {
        #if DEBUG
        if frameCount > 0 && !renderedForTesting { renderedForTesting = true }
        #endif
        let c = config.current
        for i in 0..<c.pointee.effects.count {
            let effect = c.pointee.effects[i]
            guard !effect.bypass else { continue }
            effect.process(left: &left, right: &right,
                           frameCount: frameCount, sampleRate: sampleRate)
        }
    }

    /// Audio thread: `process(left:right:...)` on `frameCount` frames at
    /// `left` / `right` (each at least `frameCount` long), in place, in
    /// chunks of at most `GDSP_MAX_FRAMES` frames. It adopts the newest
    /// config once per call, before the first chunk, as the array path does
    /// (also for `frameCount <= 0`), so every chunk of one call renders the
    /// same config. The C++ path hands each chunk's pointers to the bus;
    /// the reference path copies each chunk into the scratch pair (ruling
    /// 23), runs and copies back (exact copies). Allocates nothing.
    func process(leftPointer left: UnsafeMutablePointer<Float>, rightPointer right: UnsafeMutablePointer<Float>,
                 frameCount: Int, sampleRate: Int) {
        if config.acquire() { adoptCurrent() }
        let cap = min(scratchL.count, scratchR.count)
        guard cap > 0 else { return }
        if !referenceMode {
            assert(sampleRate == self.sampleRate, "MasterBusChain renders at its own rate (ruling 5)")
            var done = 0
            while done < frameCount {
                let n = min(cap, frameCount - done)
                gdsp_master_bus_process(bus, left + done, right + done, Int32(n))
                done += n
            }
            return
        }
        var done = 0
        while done < frameCount {
            let n = min(cap, frameCount - done)
            scratchL.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: left + done, count: n) }
            scratchR.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: right + done, count: n) }
            runReference(left: &scratchL, right: &scratchR, frameCount: n, sampleRate: sampleRate)
            scratchL.withUnsafeBufferPointer { (left + done).update(from: $0.baseAddress!, count: n) }
            scratchR.withUnsafeBufferPointer { (right + done).update(from: $0.baseAddress!, count: n) }
            done += n
        }
    }

    /// Audio thread: pass 4 of the render callback (ruling 20) on
    /// `master`'s lane 0, in place, over `min(frames, master.capacity)`
    /// frames: the master lane's FILTER -> CRUSH -> STUTTER (`fxChain`'s
    /// `masterLane`), this chain, the soft clip (`PortableTanh`, times
    /// `Const.softClipCeiling`), the master peaks into `meter`
    /// (`masterLeftIndex` / `masterRightIndex`) and the copy to
    /// `outLeft` / `outRight`.
    ///
    /// C++ path: adopt, then one `gdsp_master_process` (the lane through
    /// `fxChain.handle`; when `fxChain.referenceMode` is on, the Swift
    /// lane runs first and `fx` is NULL); allocates nothing. Reference
    /// path: today's Swift pass 4 (`processPass4Reference`).
    func processPass4(master: TrackBuffers, frames: Int, stepSamples: Int, fxChain: TrackFXChain,
                      outLeft: UnsafeMutablePointer<Float>, outRight: UnsafeMutablePointer<Float>,
                      meter: MeterState) {
        guard master.tracks >= 1 else { return }
        assert(frames <= master.capacity, "MasterBusChain.processPass4: more frames than the master buffers hold")
        let n = max(0, min(frames, master.capacity))
        guard n > 0 else { return }
        let masterL = master.left(0).baseAddress!
        let masterR = master.right(0).baseAddress!
        if referenceMode {
            processPass4Reference(masterL: masterL, masterR: masterR, frames: n, stepSamples: stepSamples,
                                  fxChain: fxChain, outLeft: outLeft, outRight: outRight, meter: meter)
            return
        }
        #if DEBUG
        assert(!legacyAppleForTesting, "MasterBusChain: the legacy seam runs only in reference mode")
        #endif
        if config.acquire() { adoptCurrent() }
        var fx: OpaquePointer? = fxChain.handle
        if fxChain.referenceMode {
            fxChain.process(lane: TrackFXChain.masterLane, leftPointer: masterL, rightPointer: masterR,
                            count: n, stepSamples: stepSamples, modulation: nil, voices: nil)
            fx = nil
        }
        var blk = GDSPMasterBlock(frames: Int32(n), stepSamples: Int32(clamping: stepSamples),
                                  masterL: masterL, masterR: masterR,
                                  outL: outLeft, outR: outRight, peaks: peaks)
        gdsp_master_process(bus, fx, &blk)
        meter.writePeak(index: MeterState.masterLeftIndex, value: peaks[0])
        meter.writePeak(index: MeterState.masterRightIndex, value: peaks[1])
    }

    /// Pass 4 in Swift (the callback's body before Task 14; ruling 20): the
    /// master lane through `fxChain.process`, the Swift chain through the
    /// scratch pair, the soft clip (the DEBUG legacy seam's `vvtanhf` when
    /// latched), `vDSP_maxmgv` and `memcpy`.
    private func processPass4Reference(masterL: UnsafeMutablePointer<Float>, masterR: UnsafeMutablePointer<Float>,
                                       frames frameCount: Int, stepSamples: Int, fxChain: TrackFXChain,
                                       outLeft leftPtr: UnsafeMutablePointer<Float>,
                                       outRight rightPtr: UnsafeMutablePointer<Float>, meter meterState: MeterState) {
        #if DEBUG
        if !renderedForTesting { renderedForTesting = true }
        #endif
        fxChain.process(lane: TrackFXChain.masterLane, leftPointer: masterL, rightPointer: masterR,
                        count: frameCount, stepSamples: stepSamples,
                        modulation: nil, voices: nil)

        process(leftPointer: masterL, rightPointer: masterR,
                frameCount: frameCount, sampleRate: sampleRate)

        #if DEBUG
        let legacySoftClip = legacyAppleForTesting
        #else
        let legacySoftClip = false
        #endif
        if legacySoftClip {
            // The vForce soft clip before item 4 (DEBUG measuring seam only).
            var n = Int32(frameCount)
            var ceiling = Const.softClipCeiling
            vvtanhf(masterL, masterL, &n)
            vDSP_vsmul(masterL, 1, &ceiling, masterL, 1, vDSP_Length(frameCount))
            vvtanhf(masterR, masterR, &n)
            vDSP_vsmul(masterR, 1, &ceiling, masterR, 1, vDSP_Length(frameCount))
        } else {
            PortableTanh.softClip(masterL, count: frameCount)
            PortableTanh.softClip(masterR, count: frameCount)
        }

        var masterLeftPeak: Float = 0
        var masterRightPeak: Float = 0
        vDSP_maxmgv(masterL, 1, &masterLeftPeak, vDSP_Length(frameCount))
        vDSP_maxmgv(masterR, 1, &masterRightPeak, vDSP_Length(frameCount))
        meterState.writePeak(index: MeterState.masterLeftIndex, value: masterLeftPeak)
        meterState.writePeak(index: MeterState.masterRightIndex, value: masterRightPeak)

        memcpy(leftPtr, masterL, frameCount * MemoryLayout<Float>.size)
        memcpy(rightPtr, masterR, frameCount * MemoryLayout<Float>.size)
    }
}
