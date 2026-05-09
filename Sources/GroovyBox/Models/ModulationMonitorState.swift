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
}

/// Lock-free per-(track, kind) modulation snapshot for the UI.
/// Audio thread writes after per-block accumulation; UI thread reads
/// via `TimelineView(.animation)` at display refresh.
///
/// Mirrors the slice-A `MeterState` pattern: pre-allocated flat
/// storage, single-aligned-property atomic loads/stores, no locks.
final class ModulationMonitorState: @unchecked Sendable {
    /// 6 tracks x 4 kinds = 24 slots, indexed `t * 4 + kind.rawIndex`.
    private var offsets: [Double] = Array(repeating: 0, count: 24)

    func write(trackIndex t: Int, kind: LFOParamKind, offset: Double) {
        let idx = t * 4 + kind.rawIndex
        guard idx >= 0, idx < offsets.count else { return }
        offsets[idx] = offset
    }

    func read(trackIndex t: Int, kind: LFOParamKind) -> Double {
        let idx = t * 4 + kind.rawIndex
        guard idx >= 0, idx < offsets.count else { return 0 }
        return offsets[idx]
    }
}
