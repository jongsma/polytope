import Foundation

/// A pointer drag on a `KnobView`, as a pure model: a plain drag moves the
/// knob; an Option-drag on a knob an LFO drives (`amountStart != nil`)
/// changes that LFO binding's amount and never the knob. Option is read
/// once at drag start, so the drag keeps its mode until release.
struct KnobDrag {
    enum Output: Equatable {
        /// New normalised knob position (before detent snapping).
        case value(norm: Double)
        /// New binding amount, -1...1.
        case amount(Double)
    }

    let startNorm: Double
    let amountStart: Double?
    /// True when this drag edits the LFO amount, not the knob.
    let editsAmount: Bool

    /// `amountStart` is the bound LFO's amount at drag start, nil when no
    /// LFO drives the knob (an Option-drag then moves the knob).
    init(startNorm: Double, option: Bool, amountStart: Double?) {
        self.startNorm = startNorm
        self.amountStart = amountStart
        self.editsAmount = option && amountStart != nil
    }

    /// The output for a vertical translation (up is negative `translationY`).
    func output(translationY: Double, sensitivity: Double) -> Output {
        if editsAmount, let amountStart {
            return .amount(AssignAmountDrag.amount(start: amountStart, translationY: translationY,
                                                   sensitivity: sensitivity))
        }
        return .value(norm: min(1, max(0, startNorm - translationY / (200 * sensitivity))))
    }

    /// The only path from a drag output to a write: `.value` calls only
    /// `setValue`, `.amount` only `setAmount`.
    static func apply(_ output: Output, setValue: (Double) -> Void, setAmount: (Double) -> Void) {
        switch output {
        case .value(let norm): setValue(norm)
        case .amount(let a): setAmount(a)
        }
    }
}

/// Option-drag on a bound knob: which binding it edits, and the edit.
enum ModAmountEdit {
    /// The source whose binding to `target` an Option-drag edits: the
    /// lowest-numbered LFO with one, else the lowest-numbered envelope
    /// (plan ruling 17), and the index of that source's first such
    /// binding; nil when nothing drives the target.
    @MainActor
    static func binding(for target: LFOTarget, in engine: SequencerEngine) -> (source: ModSource, index: Int)? {
        for source in ModSource.all {
            if let j = engine.bindings(of: source).firstIndex(where: { $0.target == target }) {
                return (source, j)
            }
        }
        return nil
    }

    /// Set the amount of `target`'s binding (found again on every call, so
    /// a binding deleted mid-drag ends the edit). Only `amount` changes,
    /// not `enabled`; one array write, so the source publishes once.
    /// Returns false when nothing drives the target.
    @MainActor
    static func setAmount(_ amount: Double, target: LFOTarget, in engine: SequencerEngine) -> Bool {
        guard let (source, j) = binding(for: target, in: engine) else { return false }
        var bindings = engine.bindings(of: source)
        bindings[j].amount = amount
        engine.setBindings(bindings, of: source)
        return true
    }
}
