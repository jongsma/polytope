import Foundation

/// Transient main-thread state tracking the assign-mode lifecycle.
/// Slice D introduces "click target to bind": user clicks "+ Add
/// binding" on an LFO (sets `assigningLFO`); the FX panel knobs render
/// a green ring; the user clicks a knob (calls `commit`); a binding is
/// appended to the LFO's `bindings` array, the target's filter / crush /
/// stutter section is switched on if it was bypassed, and `assigningLFO` clears.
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
    var assigningLFO: Int?

    /// True while any LFO is in assign-mode.
    var isAssigning: Bool { assigningLFO != nil }

    @MainActor func begin(forLFOIndex i: Int) {
        assigningLFO = i
    }

    @MainActor func cancel() {
        assigningLFO = nil
    }

    /// True when assign-mode is active and the assigning LFO already has
    /// a binding to `target`. Drives the "LFO n" tag on that knob.
    @MainActor func isBoundToAssigning(_ target: LFOTarget, on engine: SequencerEngine) -> Bool {
        guard let i = assigningLFO, i < engine.lfos.count else { return false }
        return engine.lfos[i].bindings.contains { $0.target == target }
    }

    /// Append a new binding to the assigning LFO with default amount
    /// 0.15 and exit assign-mode. Binds nothing when not in assign-mode,
    /// when the target is already bound, or at the 4-binding cap.
    @MainActor func commit(target: LFOTarget, on engine: SequencerEngine) {
        guard assigningLFO != nil else { return }
        // `bind` refuses a knob this LFO already drives (it carries the
        // "LFO n" tag), so a click never stacks a second binding.
        _ = bind(target, amount: LFOBinding.defaultAmount, on: engine)
        assigningLFO = nil
    }

    /// The assigning LFO's amount on `target`, or nil when unbound.
    @MainActor func amount(for target: LFOTarget, on engine: SequencerEngine) -> Double? {
        guard let i = assigningLFO, i < engine.lfos.count else { return nil }
        return engine.lfos[i].bindings.first { $0.target == target }?.amount
    }

    /// Drag in assign mode: binds `target` on first use (if under the
    /// cap) and sets its amount. A muted binding is switched back on.
    /// Stays in assign mode until `finishDrag()`. Returns false when
    /// nothing could be bound.
    @MainActor func setAmount(_ amount: Double, target: LFOTarget, on engine: SequencerEngine) -> Bool {
        guard let i = assigningLFO, i < engine.lfos.count else { return false }
        if let j = engine.lfos[i].bindings.firstIndex(where: { $0.target == target }) {
            // A drag on a muted binding switches it back on, so the
            // drag is audible. One array write: one CoW swap.
            var b = engine.lfos[i].bindings[j]
            b.amount = amount
            b.enabled = true
            engine.lfos[i].bindings[j] = b
            return true
        }
        guard bind(target, amount: amount, on: engine) else { return false }
        return true
    }

    /// End of an assign-mode drag: leaves assign mode, like a click.
    @MainActor func finishDrag() { assigningLFO = nil }

    /// Append a new binding of `target` with `amount` to the assigning
    /// LFO, resolve synth slots and switch the target's section on.
    /// Returns false when not assigning, already bound, or at the
    /// binding cap (`LFO.maxBindings`). Does not change `assigningLFO`.
    @MainActor private func bind(_ target: LFOTarget, amount: Double, on engine: SequencerEngine) -> Bool {
        guard let i = assigningLFO, i < engine.lfos.count,
              !engine.lfos[i].bindings.contains(where: { $0.target == target }),
              engine.lfos[i].bindings.count < LFO.maxBindings else { return false }
        engine.lfos[i].bindings.append(LFOBinding(target: target, amount: amount))
        engine.resolveSynthSlots()
        enableTargetSection(target, on: engine)
        return true
    }

    /// Binding to a knob whose section is bypassed would be silent, so
    /// switch that section on. Touches only `filterOn` / `crushOn` / `stutterOn`.
    /// Pushes the new state to the engine directly rather than relying
    /// on `FXPanel`'s `onChange` observers: those watch only the track the
    /// panel is showing (and the master's own state), so a binding to any
    /// other track would leave its filter bypassed while its pill shows ON.
    /// FXPanel's own push for the shown track is then an idempotent repeat.
    @MainActor private func enableTargetSection(_ target: LFOTarget, on engine: SequencerEngine) {
        guard target.trackIndex >= 0, target.trackIndex < Const.tracks.count else { return }
        let name = Const.tracks[target.trackIndex]
        var fx = engine.patternView.trackFX(name)
        switch target.kind.group {
        case .filter:
            guard !fx.filterOn else { return }
            fx.filterOn = true
        case .crush:
            guard !fx.crushOn else { return }
            fx.crushOn = true
        case .stutter:
            guard !fx.stutterOn else { return }
            fx.stutterOn = true
        case .delay, .reverb, .mix, .sound:
            // Never switch a delay / reverb type: a binding to a parameter
            // of another type waits until that type is selected. Mix
            // controls and synth parameters have no bypass.
            return
        }
        engine.patternView.setTrackFX(name, fx)
        engine.setTrackFX(index: target.trackIndex, state: fx.toFXState())
    }
}
