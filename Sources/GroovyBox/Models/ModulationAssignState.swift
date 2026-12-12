import Foundation

/// Transient main-thread state tracking the assign-mode lifecycle.
/// Slice D introduces "click target to bind": user clicks "+ Add
/// binding" on an LFO or an envelope (sets `assigning`); the FX panel
/// knobs render a green ring; the user clicks a knob (calls `commit`); a
/// binding is appended to that source's `bindings` array, the target's
/// filter / crush / stutter section is switched on if it was bypassed,
/// and `assigning` clears.
///
/// Also holds the routing window's selected source (`selected`), so the
/// trigger tag on a row header can open the window on an envelope.
///
/// Audio thread doesn't read this -- pure UI state. The audio thread
/// sees the new binding on its next block via the source's publish.
/// Only read/write from the main thread; the class is
/// `@unchecked Sendable` to allow storage in `SequencerEngine`.
@Observable
final class ModulationAssignState: @unchecked Sendable {
    /// nil when not in assign-mode. Set to the source (LFO 1-4 or ENV 1-4)
    /// when the user clicks "+ Add binding" on it. Cleared on commit or
    /// cancel. Always read/written on the main thread.
    var assigning: ModSource?

    /// The source the routing window shows.
    var selected: ModSource = .lfo(0)

    /// True while any source is in assign-mode.
    var isAssigning: Bool { assigning != nil }

    /// The envelope (0-based) whose trigger hits the grid overlay is
    /// picking, nil when not picking (ruling 14). Picking and assign mode
    /// exclude each other.
    var pickingHits: Int?

    /// True while the hit-picking overlay is up.
    var isPickingHits: Bool { pickingHits != nil }

    /// Clicks the hit picker refused (an empty step, or one past the
    /// track's end). `HitPickerBanner` shakes its prompt on each change,
    /// so a refused click is never silent (0.9.1). Only its changes matter.
    private(set) var refusedHitClicks = 0

    /// A hit-picking click landed on a step that is not a hit.
    func noteRefusedHit() { refusedHitClicks &+= 1 }

    /// Open the hit-picking overlay for envelope `env`; cancels assign mode.
    func beginHitPicking(_ env: Int) {
        assigning = nil
        pickingHits = env
    }

    /// Close the hit-picking overlay (Done, Escape, New Session, a load, or
    /// the envelope leaving `.selectedHits`). No-op when not picking.
    func endHitPicking() {
        if pickingHits != nil { pickingHits = nil }
    }

    /// True while an envelope (ENV n) is in assign mode.
    var isAssigningEnvelope: Bool {
        if case .env = assigning { return true }
        return false
    }

    /// A request to show a track's SOUND tab, made by a click on a
    /// highlighted trigger cell during envelope assign mode (0.9.1
    /// addendum 3). `ContentView` selects `track` and opens the editor;
    /// `EditorPanel` turns to SOUND. `serial` makes a repeat click on the
    /// same track a change.
    struct SoundTabRequest: Equatable {
        let track: String
        let serial: Int
    }

    /// The latest trigger-cell click, nil before the first.
    private(set) var soundTabRequest: SoundTabRequest?

    /// The cells the grid highlights while assigning: the hits that fire
    /// the assigning envelope (`AssignTriggerCells`); empty for an LFO or
    /// outside assign mode.
    @MainActor func highlightedTriggerCells(on engine: SequencerEngine) -> Set<EnvelopeHit> {
        guard case .env(let e)? = assigning, engine.envelopes.indices.contains(e) else { return [] }
        let pending = engine.patternView.pending
        return AssignTriggerCells.cells(of: engine.envelopes[e], in: pending, pattern: pending.selectedPattern)
    }

    /// A click on grid cell (`track`, `step`) during assign mode. On a
    /// highlighted trigger cell it requests that track's SOUND tab and
    /// returns true; assign mode stays on and the step is not toggled.
    /// Anything else returns false and does nothing.
    @MainActor @discardableResult
    func clickTriggerCell(track: Int, step: Int, on engine: SequencerEngine) -> Bool {
        guard Const.tracks.indices.contains(track),
              highlightedTriggerCells(on: engine).contains(
                  EnvelopeHit(pattern: engine.patternView.pending.selectedPattern, track: track, step: step))
        else { return false }
        soundTabRequest = SoundTabRequest(track: Const.tracks[track],
                                          serial: (soundTabRequest?.serial ?? 0) &+ 1)
        return true
    }

    @MainActor func begin(_ source: ModSource) {
        endHitPicking()
        assigning = source
    }

    @MainActor func cancel() {
        assigning = nil
    }

    /// The editor closed (A15): its knobs are the assign targets, so an
    /// open assign mode ends, or the grid would stay disabled. No-op when
    /// not assigning.
    @MainActor func editorClosed() {
        guard isAssigning else { return }
        cancel()
    }

    /// True when assign-mode is active and the assigning source already
    /// has a binding to `target`. Drives the "LFO n" / "ENV n" tag on that knob.
    @MainActor func isBoundToAssigning(_ target: LFOTarget, on engine: SequencerEngine) -> Bool {
        guard let source = assigning else { return false }
        return engine.bindings(of: source).contains { $0.target == target }
    }

    /// Append a new binding to the assigning source with default amount
    /// 0.15 and exit assign-mode. Binds nothing when not in assign-mode,
    /// when the target is already bound, or at the 4-binding cap.
    @MainActor func commit(target: LFOTarget, on engine: SequencerEngine) {
        guard assigning != nil else { return }
        // `bind` refuses a knob this source already drives (it carries the
        // source's tag), so a click never stacks a second binding.
        _ = bind(target, amount: LFOBinding.defaultAmount, on: engine)
        assigning = nil
    }

    /// The assigning source's amount on `target`, or nil when unbound.
    @MainActor func amount(for target: LFOTarget, on engine: SequencerEngine) -> Double? {
        guard let source = assigning else { return nil }
        return engine.bindings(of: source).first { $0.target == target }?.amount
    }

    /// Drag in assign mode: binds `target` on first use (if under the
    /// cap) and sets its amount. A muted binding is switched back on.
    /// Stays in assign mode until `finishDrag()`. Returns false when
    /// nothing could be bound.
    @MainActor func setAmount(_ amount: Double, target: LFOTarget, on engine: SequencerEngine) -> Bool {
        guard let source = assigning, engine.hasSource(source) else { return false }
        var bindings = engine.bindings(of: source)
        if let j = bindings.firstIndex(where: { $0.target == target }) {
            // A drag on a muted binding switches it back on, so the
            // drag is audible. One array write: one publish.
            bindings[j].amount = amount
            bindings[j].enabled = true
            engine.setBindings(bindings, of: source)
            return true
        }
        guard bind(target, amount: amount, on: engine) else { return false }
        return true
    }

    /// End of an assign-mode drag: leaves assign mode, like a click.
    @MainActor func finishDrag() { assigning = nil }

    /// Append a new binding of `target` with `amount` to the assigning
    /// source, resolve synth slots and switch the target's section on.
    /// Every path that creates a binding comes through here; the first
    /// binding of a source also switches the source on
    /// (`ModSourceStatus.switchOnForFirstBinding`).
    /// Returns false when not assigning, already bound, or at the
    /// binding cap (4, `LFO.maxBindings` / `TriggerEnvelope.maxBindings`).
    /// Does not change `assigning`.
    @MainActor private func bind(_ target: LFOTarget, amount: Double, on engine: SequencerEngine) -> Bool {
        guard let source = assigning, engine.hasSource(source) else { return false }
        let bindings = engine.bindings(of: source)
        guard !bindings.contains(where: { $0.target == target }),
              bindings.count < engine.maxBindings(of: source) else { return false }
        // The first binding switches the source on (an LFO that is off, an
        // envelope with TRIGGER None), never a later one: a source the
        // user switched off after binding stays off (0.9.1).
        let isFirst = bindings.isEmpty
        // One publish per source: the new binding arrives with its slot
        // resolved, and with the source switched on.
        engine.modBatch {
            engine.setBindings(bindings + [LFOBinding(target: target, amount: amount)], of: source)
            engine.resolveSynthSlots()
            if isFirst {
                ModSourceStatus.switchOnForFirstBinding(source, trackIndex: target.trackIndex, in: engine)
            }
        }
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
        engine.setTrackFX(index: target.trackIndex, controls: fx.fxControls)
    }
}

/// The cells that fire an envelope, which stay lit in envelope assign
/// mode (0.9.1 addendum 3): every hit of the FIRES ON track within its
/// length, or the picked custom hits that are hits within their track's
/// length (`TriggerEnvelope.isPlayable`); none for None. Only hits of
/// pattern `p` (the selected one, whose rhythm `pattern.tracks` holds);
/// every cell carries `p`.
enum AssignTriggerCells {
    static func cells(of envelope: TriggerEnvelope, in pattern: SequencerPattern,
                      pattern p: Int) -> Set<EnvelopeHit> {
        switch envelope.source {
        case .none:
            return []
        case .track(let t):
            guard pattern.tracks.indices.contains(t) else { return [] }
            let row = pattern.tracks[t]
            let end = min(max(row.length, 0), row.steps.count)
            return Set((0..<end).filter { row.steps[$0] }.map { EnvelopeHit(pattern: p, track: t, step: $0) })
        case .selectedHits:
            return envelope.selectedHits.filter { $0.pattern == p && TriggerEnvelope.isPlayable($0, in: pattern) }
        }
    }
}
