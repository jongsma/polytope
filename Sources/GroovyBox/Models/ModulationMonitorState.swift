import Foundation
import GroovyDSP

/// What `KnobView` needs to render the modulation halo. Returned by
/// the per-knob `modulationLookup` closure on each frame.
struct ModulationLookup {
    /// Current modulated offset in normalized space. Sum of all
    /// enabled-LFO contributions for the (track, kind) target.
    let offset: Double

    /// True if any LFO or envelope binding currently targets this (track,
    /// kind), regardless of LFO enabled state, envelope trigger, binding
    /// on/off or binding amount. Drives the "bound but inactive" static affordance.
    let bound: Bool

    /// How far the enabled bound LFOs can move the knob below and above
    /// its position, in normalised space (see `LFOPolarity`). Drives
    /// the faint range band behind the live halo arc; 0 / 0 = no band.
    var reachDown: Double = 0
    var reachUp: Double = 0

    /// True when at least one binding on the target sits on a source that
    /// can fire (an LFO that is on, an envelope with a trigger;
    /// `ModSourceStatus.canFire`), muted or not. False when every binding
    /// is on a source that is off: the halo then takes its quiet look.
    var sourceCanFire: Bool = true

    /// How `KnobView` draws the halo (0.9.1).
    enum HaloStyle: Equatable {
        /// No binding on the target: no halo.
        case none
        /// Bound, but only to sources that are off or have no trigger:
        /// a static, faint dashed ring.
        case inactive
        /// Bound to a source that can fire: the moving halo.
        case live
    }

    var haloStyle: HaloStyle {
        guard bound else { return .none }
        return sourceCanFire ? .live : .inactive
    }

    /// Sum the reach of every switched-on binding `matching` on enabled
    /// LFOs. `bound` is true for any match, enabled or not.
    static func reach(lfos: [LFO], matching: (LFOBinding) -> Bool)
        -> (down: Double, up: Double, bound: Bool, live: Bool) {
        reach(lfos: lfos, envelopes: [], matching: matching)
    }

    /// As `reach(lfos:matching:)`, plus the trigger envelopes: an envelope
    /// is unipolar (0...1), so a switched-on binding's amount >= 0 adds to
    /// `up` and a negative one adds `-amount` to `down`; it counts only
    /// while the envelope is active (a TRIGGER track, or selected hits). `bound` is true for any match;
    /// `live` for a match on a source that can fire (`ModSourceStatus.canFire`), muted or not.
    static func reach(lfos: [LFO], envelopes: [TriggerEnvelope], matching: (LFOBinding) -> Bool)
        -> (down: Double, up: Double, bound: Bool, live: Bool) {
        var down = 0.0, up = 0.0, bound = false, live = false
        for env in envelopes {
            for b in env.bindings where matching(b) {
                bound = true
                if ModSourceStatus.canFire(env) { live = true }
                guard env.isActive, b.enabled else { continue }
                if b.amount >= 0 { up += b.amount } else { down -= b.amount }
            }
        }
        for lfo in lfos {
            for b in lfo.bindings where matching(b) {
                bound = true
                if ModSourceStatus.canFire(lfo) { live = true }
                guard lfo.enabled, b.enabled else { continue }
                switch lfo.polarity {
                case .bipolar: down += abs(b.amount); up += abs(b.amount)
                case .unipolar: if b.amount >= 0 { up += b.amount } else { down -= b.amount }
                }
            }
        }
        return (down, up, bound, live)
    }
}

/// Lock-free per-(track, target) modulation snapshot (tracks x all `ModTarget`s) for the UI.
/// Audio thread publishes the full offset table after per-block accumulation; UI thread reads
/// via `TimelineView(.animation)` at display refresh.
///
/// Mirrors the slice-A `MeterState` pattern: pre-allocated heap
/// storage via `UnsafeMutablePointer<Double>` so writes go through a
/// stable address. An aligned `Double` store on ARM64 / x86_64 is
/// naturally atomic, so `write` is lock-free and allocation-free --
/// safe for the render callback. UI may briefly see a stale value;
/// acceptable for a continuous halo.
final class ModulationMonitorState: @unchecked Sendable {
    /// tracks x `rowLength` slots: track t's FX targets at
    /// `t * rowLength + kind.index`, its synth slots after them at
    /// `t * rowLength + ModTarget.count + slot` (same layout as `ModOffsetTable`).
    static let trackCount = Const.tracks.count
    static let rowLength = ModTarget.count + ModOffsetTable.synthSlotCount
    static let slotCount = trackCount * rowLength

    private let storage: UnsafeMutablePointer<Double>

    init() {
        storage = UnsafeMutablePointer<Double>.allocate(capacity: Self.slotCount)
        storage.initialize(repeating: 0, count: Self.slotCount)
    }

    deinit {
        storage.deinitialize(count: Self.slotCount)
        storage.deallocate()
    }

    /// Audio-thread write. Single aligned `Double` store -- atomic, no alloc.
    @inline(__always)
    func write(trackIndex t: Int, kind: ModTarget, offset: Double) {
        guard t >= 0, t < Self.trackCount else { return }
        storage[t * Self.rowLength + kind.index] = offset
    }

    /// Audio-thread bulk publish of the whole offset table (FX and synth
    /// regions), once per block.
    func publish(from table: ModOffsetTable) {
        let tracks = min(Self.trackCount, table.trackCount)
        for t in 0..<tracks {
            let row = t * Self.rowLength
            for i in 0..<ModTarget.count {
                storage[row + i] = table.offset(track: t, index: i)
            }
            for s in 0..<ModOffsetTable.synthSlotCount {
                storage[row + ModTarget.count + s] = table.synthOffset(track: t, slot: s)
            }
        }
    }

    /// Audio-thread: add every trigger envelope route's `amount x held
    /// peak` (synth, filter and FX routes; plan ruling 12) on top of the
    /// LFO-only table `publish(from:)` copied, so the 30 Hz halo poll never
    /// misses a short hit. A synth route counts only while its track still
    /// plays the engine it was resolved for (plan review 6). Call right
    /// after `publish(from:)`, before the FX offsets join the table.
    func addEnvelopes(from streaming: StreamingVoices) {
        let mask = Int32(GDSP_ENV_ADD_SYNTH | GDSP_ENV_ADD_FILTER | GDSP_ENV_ADD_FX | GDSP_ENV_ADD_HELD)
        streaming.addEnvelopeOffsets(into: storage, stride: Self.rowLength, synthBase: ModTarget.count,
                                     trackCount: Self.trackCount, mask: mask)
    }

    /// UI-thread read. May briefly see a stale value; fine for a halo.
    @inline(__always)
    func read(trackIndex t: Int, kind: ModTarget) -> Double {
        guard t >= 0, t < Self.trackCount else { return 0 }
        return storage[t * Self.rowLength + kind.index]
    }

    /// UI-thread read of a synth slot; 0 for an invalid track or slot
    /// (including the unresolved slot -1).
    @inline(__always)
    func read(trackIndex t: Int, synthSlot s: Int) -> Double {
        guard t >= 0, t < Self.trackCount, s >= 0, s < ModOffsetTable.synthSlotCount else { return 0 }
        return storage[t * Self.rowLength + ModTarget.count + s]
    }
}
