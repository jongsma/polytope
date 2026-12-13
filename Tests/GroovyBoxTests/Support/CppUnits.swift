import Foundation
@testable import GroovyBox
import GroovyDSP

// Test adapters over the C++ FX units (post-migration clean-up A, Tasks
// 8-10): the shape of the Swift effects the behaviour tests were written
// against, driving one `gdsp_*` unit as `DelayRender.renderCpp` /
// `ReverbRender.renderCpp` / `MasterRender.renderCpp` do, so a port
// keeps every assertion. Tests only: they allocate and trap freely.

/// The modulation row an adapter hands its unit before each block: a copy
/// of the last `applyModulation` row, or NULL when none or all zero.
final class CppModRow {
    private let row = UnsafeMutablePointer<Double>.allocate(capacity: ModTarget.count)
    private(set) var active = false

    init() { row.initialize(repeating: 0, count: ModTarget.count) }
    deinit { row.deallocate() }

    func set(_ m: FXModulation?) {
        guard let m, m.hasAnyOffset else {
            active = false
            return
        }
        for t in ModTarget.allCases { row[t.index] = m[t] }
        active = true
    }

    var pointer: UnsafePointer<Double>? { active ? UnsafePointer(row) : nil }
}

/// One C++ delay unit (`gdsp_delay_*`) with the call shape of the former
/// Swift delay effects.
final class CppDelay {
    let type: Int
    let sampleRate: Int
    let handle: OpaquePointer
    private var banks: [DelayBank] = []
    private var bank: DelayBank?
    private var previous: [String: Double]?
    private let mod = CppModRow()
    /// The snap epoch every later update carries (ruling 14 of the knob
    /// glide work): bump it to mark the unit fresh.
    var snapEpoch: UInt32 = 0

    /// Traps on OFF or an invalid type.
    init(type: Int, sampleRate: Int = 44100) {
        guard let d = gdsp_delay_create(Int32(type), Int32(sampleRate)) else {
            preconditionFailure("CppDelay: gdsp_delay_create(\(type), \(sampleRate)) failed")
        }
        self.type = type
        self.sampleRate = sampleRate
        handle = d
    }

    deinit { gdsp_delay_destroy(handle) }

    /// `GDSPDelayParams(type:params:bank:)`, the Per-Band bank prepared
    /// against the last params as the app does (`DelayBank.prepare`).
    func updateParams(_ p: [String: Double]) {
        if let fresh = DelayBank.prepare(type: type, p, previous: previous, sampleRate: sampleRate) {
            banks.append(fresh)
            bank = fresh
        }
        var cp = GDSPDelayParams(type: type, params: p, bank: bank?.handle)
        cp.snapEpoch = snapEpoch
        gdsp_delay_update(handle, &cp)
        previous = p
    }

    /// A publish without params (`hasParams = 0`): the bank is
    /// carried forward, nothing is applied.
    func updateWithoutParams() {
        var cp = GDSPDelayParams(type: type, params: nil, bank: bank?.handle)
        cp.snapEpoch = snapEpoch
        gdsp_delay_update(handle, &cp)
    }

    func applyModulation(_ m: FXModulation?) { mod.set(m) }

    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int = 44100) {
        precondition(sampleRate == self.sampleRate, "the unit renders at its own rate")
        let n = max(0, min(frameCount, left.count, right.count))
        gdsp_delay_modulate(handle, mod.pointer)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_delay_process(handle, l.baseAddress, r.baseAddress, Int32(n))
            }
        }
    }

    func reset() { gdsp_delay_reset(handle) }

    var longestDelaySamples: Int { Int(gdsp_delay_longest_samples(handle, Int32(sampleRate))) }

    var probe: GDSPDelayProbe {
        var p = GDSPDelayProbe()
        gdsp_delay_probe(handle, &p)
        return p
    }
}

/// One C++ reverb unit (`gdsp_reverb_*`) with the call shape of the former
/// Swift reverb effects.
final class CppReverb {
    let type: Int
    let sampleRate: Int
    let handle: OpaquePointer
    private let mod = CppModRow()
    var snapEpoch: UInt32 = 0

    /// Traps on OFF or an invalid type.
    init(type: Int, sampleRate: Int = 44100) {
        guard let r = gdsp_reverb_create(Int32(type), Int32(sampleRate)) else {
            preconditionFailure("CppReverb: gdsp_reverb_create(\(type), \(sampleRate)) failed")
        }
        self.type = type
        self.sampleRate = sampleRate
        handle = r
    }

    deinit { gdsp_reverb_destroy(handle) }

    func updateParams(_ p: [String: Double]) {
        var cp = GDSPReverbParams(type: type, params: p)
        cp.snapEpoch = snapEpoch
        gdsp_reverb_update(handle, &cp)
    }

    func applyModulation(_ m: FXModulation?) { mod.set(m) }

    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int = 44100) {
        precondition(sampleRate == self.sampleRate, "the unit renders at its own rate")
        let n = max(0, min(frameCount, left.count, right.count))
        gdsp_reverb_modulate(handle, mod.pointer)
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_reverb_process(handle, l.baseAddress, r.baseAddress, Int32(n))
            }
        }
    }

    func reset() { gdsp_reverb_reset(handle) }

    var predelaySamples: Int { Int(gdsp_reverb_predelay_samples(handle, Int32(sampleRate))) }

    var probe: GDSPReverbProbe {
        var p = GDSPReverbProbe()
        gdsp_reverb_probe(handle, &p)
        return p
    }
}

// MARK: - Delay test drivers over CppDelay
//
// The `DSPProbeHelpers` drivers with a `CppDelay` in place of the former
// Swift delay effect (same blocking, same per-block calls). The unit renders at
// the rate it was created for, so `sampleRate` must match it.

extension CppDelay {
    /// The probe's four line slews (Waveguide read lengths), as the Swift
    /// `debugSlewCurrents()` returned them.
    var slewCurrents: [Float] {
        let p = probe
        return [p.slew.0, p.slew.1, p.slew.2, p.slew.3]
    }

    /// The probe's four line gains (Waveguide), as `debugLineGains()`.
    var lineGains: [Float] {
        let p = probe
        return [p.lineGain.0, p.lineGain.1, p.lineGain.2, p.lineGain.3]
    }

    /// Whether the unit's lengths are still gliding (`debugGliding`).
    var gliding: Bool { probe.gliding != 0 }

    /// The unit's decay seconds (`debugDecaySeconds()`).
    var decaySeconds: Double { probe.decaySeconds }

    /// A PITCH unit's pitch-shift core (the Swift `handleForTesting`):
    /// stats, the search switch and the hard-blend mutant. Traps on other
    /// types.
    var pitchShift: OpaquePointer {
        guard let p = gdsp_delay_pitchshift(handle) else {
            preconditionFailure("CppDelay.pitchShift: type \(type) is not PITCH")
        }
        return p
    }
}

/// `driveDelayEngine` on a C++ unit: left output, `blockSize` at a time.
func driveDelayEngine(_ engine: CppDelay,
                      signal: [Float],
                      blockSize: Int = 512,
                      sampleRate: Int = 44100) -> [Float] {
    precondition(sampleRate == engine.sampleRate, "the unit renders at its own rate")
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        var blockL = Array(signal[pos..<end])
        var blockR = [Float](repeating: 0, count: n)
        engine.process(left: &blockL, right: &blockR, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: blockL)
        pos = end
    }
    return out
}

/// `driveDelayEngineStereo` on a C++ unit.
func driveDelayEngineStereo(_ engine: CppDelay,
                            signalL: [Float],
                            signalR: [Float],
                            blockSize: Int = 512,
                            sampleRate: Int = 44100) -> ([Float], [Float]) {
    precondition(signalL.count == signalR.count)
    precondition(sampleRate == engine.sampleRate, "the unit renders at its own rate")
    let n = signalL.count
    var outL = [Float](repeating: 0, count: n)
    var outR = [Float](repeating: 0, count: n)
    var pos = 0
    while pos < n {
        let end = min(pos + blockSize, n)
        let count = end - pos
        var blockL = Array(signalL[pos..<end])
        var blockR = Array(signalR[pos..<end])
        engine.process(left: &blockL, right: &blockR, frameCount: count, sampleRate: sampleRate)
        outL.replaceSubrange(pos..<end, with: blockL)
        outR.replaceSubrange(pos..<end, with: blockR)
        pos = end
    }
    return (outL, outR)
}

/// `driveDelayModulated` on a C++ unit: `applyModulation` with the offsets
/// `offsets(blockIndex)` before every `process` (one track).
func driveDelayModulated(_ engine: CppDelay, signal: [Float],
                         offsets: (Int) -> [(ModTarget, Double)],
                         blockSize: Int = 512, sampleRate: Int = 44100) -> [Float] {
    precondition(sampleRate == engine.sampleRate, "the unit renders at its own rate")
    let table = ModOffsetTable(trackCount: 1)
    var out = [Float](repeating: 0, count: signal.count)
    var pos = 0, block = 0
    while pos < signal.count {
        let end = min(pos + blockSize, signal.count)
        let n = end - pos
        table.zero()
        for (t, v) in offsets(block) { table.set(v, track: 0, target: t) }
        engine.applyModulation(table.modulation(track: 0))
        var l = Array(signal[pos..<end]); var r = l
        engine.process(left: &l, right: &r, frameCount: n, sampleRate: sampleRate)
        out.replaceSubrange(pos..<end, with: l)
        pos = end; block += 1
    }
    withExtendedLifetime(table) {}
    return out
}

/// One C++ send gate (`gdsp_sendgate_*`) with the call shape of the former
/// Swift send gate (Task 9).
final class CppSendGate {
    let handle: OpaquePointer

    init(capacity: Int = Int(GDSP_MAX_FRAMES), sampleRate: Int = 44100) {
        guard let g = gdsp_sendgate_create(Int32(capacity), Int32(sampleRate)) else {
            preconditionFailure("CppSendGate: gdsp_sendgate_create(\(capacity), \(sampleRate)) failed")
        }
        handle = g
    }

    deinit { gdsp_sendgate_destroy(handle) }

    func setTarget(_ t: Float) { gdsp_sendgate_set_target(handle, t) }
    func settle() { gdsp_sendgate_settle(handle) }
    var current: Float { gdsp_sendgate_current(handle) }

    /// True when the effect must run (and `end` must follow).
    func begin(left: inout [Float], right: inout [Float], frames: Int) -> Bool {
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_sendgate_begin(handle, l.baseAddress, r.baseAddress, Int32(frames)) != 0
            }
        }
    }

    func end(left: inout [Float], right: inout [Float], frames: Int) {
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_sendgate_end(handle, l.baseAddress, r.baseAddress, Int32(frames))
            }
        }
    }
}

/// One C++ master stage (a one-stage `GDSPMasterUnit`) with the Swift
/// shape of the deleted Swift master stages (Task 10).
final class CppMasterStage {
    let type: Int32
    let sampleRate: Int
    let handle: OpaquePointer

    /// `type` a `GDSP_MASTER_*`.
    init(type: Int32, sampleRate: Int = 44100) {
        var t = type
        guard let u = gdsp_master_unit_create(&t, 1, Int32(sampleRate)) else {
            preconditionFailure("CppMasterStage: gdsp_master_unit_create(\(type), \(sampleRate)) failed")
        }
        self.type = type
        self.sampleRate = sampleRate
        handle = u
    }

    deinit { gdsp_master_unit_destroy(handle) }

    /// `GDSPMasterParams(p)`: only the keys `p` holds are applied (Swift's
    /// keep-current-on-missing rule).
    func updateParams(_ p: [String: Double]) {
        var cp = GDSPMasterParams(p)
        gdsp_master_unit_update(handle, 0, &cp)
    }

    func reset() { gdsp_master_unit_reset(handle, 0) }

    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int = 44100) {
        precondition(sampleRate == self.sampleRate, "the unit renders at its own rate")
        let n = max(0, min(frameCount, left.count, right.count))
        left.withUnsafeMutableBufferPointer { l in
            right.withUnsafeMutableBufferPointer { r in
                gdsp_master_unit_process(handle, 0, l.baseAddress, r.baseAddress, Int32(n))
            }
        }
    }

    /// The Compressor's or the Limiter's meter (0 for the other stages).
    var gainReductionDb: Float { gdsp_master_unit_gain_reduction(handle, type) }

    var probe: GDSPMasterStageProbe {
        var p = GDSPMasterStageProbe()
        gdsp_master_unit_probe(handle, 0, &p)
        return p
    }
}

// MARK: - Master stage shorthands (post-migration clean-up A)

extension CppMasterStage {
    static func compressor(sampleRate: Int = 44100) -> CppMasterStage {
        CppMasterStage(type: Int32(GDSP_MASTER_COMPRESSOR), sampleRate: sampleRate)
    }
    static func tape(sampleRate: Int = 44100) -> CppMasterStage {
        CppMasterStage(type: Int32(GDSP_MASTER_TAPE), sampleRate: sampleRate)
    }
    static func transformer(sampleRate: Int = 44100) -> CppMasterStage {
        CppMasterStage(type: Int32(GDSP_MASTER_TRANSFORMER), sampleRate: sampleRate)
    }
    static func valve(sampleRate: Int = 44100) -> CppMasterStage {
        CppMasterStage(type: Int32(GDSP_MASTER_VALVE), sampleRate: sampleRate)
    }
    static func console(sampleRate: Int = 44100) -> CppMasterStage {
        CppMasterStage(type: Int32(GDSP_MASTER_CONSOLE), sampleRate: sampleRate)
    }
    static func limiter(sampleRate: Int = 44100) -> CppMasterStage {
        CppMasterStage(type: Int32(GDSP_MASTER_LIMITER), sampleRate: sampleRate)
    }

    /// The stage's default params, from its `MasterStage` descriptor (the
    /// C API has no default table).
    var defaultParams: [String: Double] {
        MasterRender.descriptor(type).defaultParams
    }
}
