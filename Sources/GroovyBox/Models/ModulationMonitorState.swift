import Foundation

/// What `KnobView` needs to render the modulation halo. Returned by
/// the per-knob `modulationLookup` closure on each frame.
struct ModulationLookup {
    /// Current modulated offset in normalized space. Sum of all
    /// enabled-LFO contributions for the (track, kind) target.
    let offset: Double

    /// True if any LFO binding currently targets this (track, kind),
    /// regardless of LFO enabled state or binding depth. Drives the
    /// "bound but inactive" static affordance.
    let bound: Bool

    /// Maximum swing in normalized space: sum of `abs(depth)` over the
    /// bindings targeting this (track, kind) on ENABLED LFOs. LFO
    /// output is bipolar (-1...1) times depth, so the modulated value
    /// can sit anywhere in `base +/- range`. Drives the faint range
    /// band behind the live halo arc; 0 = no band.
    var range: Double = 0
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
