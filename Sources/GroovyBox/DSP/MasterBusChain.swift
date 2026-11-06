import Foundation

/// The master bus: a fixed-order list of effects, handed from the UI thread
/// to the audio thread as one full-state `Config` through a `TripleBuffer`.
///
/// UI thread (single writer): `effects` (set publishes a new chain),
/// `updateParams`, `edit`, `install(from:)`, `adoptPending()`, and the
/// readers `effects`, `isBypassed(at:)`, `gainReductionDb`. Every publish
/// carries the merged params (latest key wins, which equals today's
/// sequential application since every effect's `updateParams` is pure field
/// writes), each stage's bypass flag and reset count, and the chain count.
///
/// Audio thread: `process` adopts the newest config first (params,
/// bypass, a reset for a stage switched off and on again, even when the
/// reader skipped the bypassed config), then runs the adopted effects, read
/// in place through `current`; no stored property keeps the effects array,
/// so nothing outlives the next `acquire()`. Effects are freed only when the
/// writer overwrites a slot, on the UI thread.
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

    // Audio side (reader), preallocated; written only at adoption.
    private var appliedChainGen: UInt32 = 0
    private var appliedResetGen = [UInt32](repeating: 0, count: MasterBusChain.maxStages)
    private var appliedBypass = [Bool](repeating: false, count: MasterBusChain.maxStages)

    // MARK: - UI thread

    /// The published effects. Setting publishes a new chain: each stage's
    /// bypass is captured from the effect's current `bypass`, no params,
    /// fresh reset counts.
    var effects: [MasterBusEffect] {
        get { config.latest.effects }
        set {
            precondition(newValue.count <= Self.maxStages, "MasterBusChain: too many stages")
            let gen = config.latest.chainGen &+ 1
            config.publish(Config(
                effects: newValue,
                params: [:],
                bypass: newValue.map(\.bypass),
                resetGen: [UInt32](repeating: 0, count: newValue.count),
                chainGen: gen))
        }
    }

    /// Change the published config, as one publish.
    func edit(_ body: (inout Config) -> Void) {
        config.edit(body)
    }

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
    /// effects with their params and bypass) under a new chain count. The
    /// audio thread adopts the reset counts without resetting: fresh effects
    /// start clean.
    func install(from other: MasterBusChain) {
        var c = other.config.latest
        precondition(c.effects.count <= Self.maxStages, "MasterBusChain: too many stages")
        c.chainGen = config.latest.chainGen &+ 1
        config.publish(c)
    }

    /// Quiescent adoption: only while no thread runs `process` (export
    /// snapshot, tests reading effect fields).
    func adoptPending() {
        if config.adoptPending() { applyAdopted() }
    }

    /// Current compressor gain reduction in dB. Read from UI thread for
    /// metering. It finds the compressor in the writer's `latest` config,
    /// not the adopted one: just after a rebuild the meter may read the
    /// new, not yet playing compressor (0 dB) for up to one callback.
    var gainReductionDb: Float {
        (effects.first { $0 is BusCompressor } as? BusCompressor)?.gainReductionDb ?? 0
    }

    /// Peak per-block gain reduction in dB applied by the limiter (positive
    /// = magnitude of attenuation). Returns 0 if no limiter is in the chain.
    var limiterGainReductionDb: Float {
        (effects.first { $0 is BusLimiter } as? BusLimiter)?.gainReductionDb ?? 0
    }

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

    /// Audio thread: adopt the newest config, then run every active stage in
    /// order, reading the adopted effects in place.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if config.acquire() { applyAdopted() }
        let c = config.current
        for i in 0..<c.pointee.effects.count {
            let effect = c.pointee.effects[i]
            guard !effect.bypass else { continue }
            effect.process(left: &left, right: &right,
                           frameCount: frameCount, sampleRate: sampleRate)
        }
    }
}
