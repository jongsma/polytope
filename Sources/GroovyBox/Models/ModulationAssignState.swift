import Foundation

/// Transient main-thread state tracking the assign-mode lifecycle.
/// Slice D introduces "click target to bind": user clicks "+ Add
/// binding" on an LFO (sets `assigningLFO`); the FX panel knobs render
/// a green ring; the user clicks a knob (calls `commit`); a binding is
/// appended to the LFO's `bindings` array and `assigningLFO` clears.
///
/// Audio thread doesn't read this -- pure UI state. The audio thread
/// sees the new binding on its next block via slice-B's array-CoW
/// invariant.
/// Only read/write `assigningLFO` from the main thread; the class is
/// `@unchecked Sendable` to allow storage in `SequencerEngine`.
@Observable
final class ModulationAssignState: @unchecked Sendable {
    /// nil when not in assign-mode. Set to the LFO index (0..3) when
    /// the user clicks "+ Add binding" on that LFO. Cleared on commit
    /// or cancel. Always read/written on the main thread.
    var assigningLFO: Int? = nil

    @MainActor func begin(forLFOIndex i: Int) {
        assigningLFO = i
    }

    @MainActor func cancel() {
        assigningLFO = nil
    }

    /// Append a new binding to the assigning LFO with default depth
    /// 0.5 and exit assign-mode. No-op when not in assign-mode or when
    /// the LFO is already at the 4-binding cap.
    @MainActor func commit(target: LFOTarget, on engine: SequencerEngine) {
        guard let i = assigningLFO, i < engine.lfos.count else { return }
        guard engine.lfos[i].bindings.count < 4 else {
            assigningLFO = nil
            return
        }
        engine.lfos[i].bindings.append(
            LFOBinding(target: target, depth: 0.5)
        )
        assigningLFO = nil
    }
}
