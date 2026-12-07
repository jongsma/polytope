import Foundation

/// A restorable state of the edited tracks, taken before an edit.
/// `sounds` is empty unless the edit touched sounds. `chokeGroups` and
/// `monos` hold the edited tracks' choke groups and MONO switches; they
/// are kept apart from
/// `TrackPatternState` so copy / paste does not carry them. Track
/// lengths live in `TrackPatternState` (R7).
struct PatternHistoryEntry: Equatable {
    var name: String
    var tracks: [String: TrackPatternState]
    var sounds: [String: TrackSound]
    var chokeGroups: [String: Int] = [:]
    var monos: [String: Bool] = [:]
    /// The pattern `tracks` belong to: the selected pattern when the entry
    /// was taken, whenever `tracks` is non-empty (kit edits too, since
    /// they capture rhythm); for a whole-pattern entry its index. nil only
    /// when the entry holds no rhythm. Undo / redo select it first (R12).
    var pattern: Int? = nil
    /// A whole-pattern copy / paste / clear's before state; nil for
    /// track edits.
    var wholePattern: WholePatternState? = nil
    /// A song edit's before state (rows with their ids, LOOP); nil when
    /// the entry is not a song edit. Undo / redo restore it whole.
    var song: Song? = nil
}

/// One pattern's rhythm and the envelopes' selected hits in it (hits
/// stored in pattern 0, as `PatternClipboard` holds them), for the undo
/// step of a whole-pattern paste or clear.
struct WholePatternState: Equatable {
    var index: Int
    var rhythm: PatternRhythm
    var envelopeHits: [Set<EnvelopeHit>]

    init(index: Int, contents: PatternClipboard) {
        self.index = index
        rhythm = contents.rhythm
        envelopeHits = contents.envelopeHits
    }

    var contents: PatternClipboard { PatternClipboard(rhythm: rhythm, envelopeHits: envelopeHits) }
}

/// Describes an edit about to happen, so history can decide whether it
/// starts a new undo step. Edits with the same `coalesceKey` merge.
struct PatternEdit {
    var name: String
    var tracks: [String]
    var coalesceKey: String?
    var includesSound: Bool
    /// True for song edits: the entry saves the whole song.
    var includesSong: Bool = false
}

/// Undo/redo stacks for pattern edits. Each entry is the state from before
/// an edit. In memory only. Main-thread only (UI state); `@unchecked
/// Sendable` so it can live on `SequencerEngine`, like `RollHistory`.
@Observable
final class PatternHistory: @unchecked Sendable {
    static let capacity = 64
    /// How long repeated edits with the same key fold into one step.
    static let coalesceWindow: TimeInterval = 1.0
    /// Keys with this prefix mark one drag stroke and merge at any speed.
    private static let strokePrefix = "stroke-"

    private var undoStack: [PatternHistoryEntry] = []
    private var redoStack: [PatternHistoryEntry] = []
    private var lastKey: String?
    private var lastPush: Date?
    /// What the newest `push` replaced, so `discardLastPush` can undo it.
    /// Kept until the next push, undo, redo or clear.
    @ObservationIgnored private var beforePush: (redo: [PatternHistoryEntry], trimmed: [PatternHistoryEntry],
                             key: String?, time: Date?)?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var undoName: String? { undoStack.last?.name }
    /// The newest undo step: during a coalesced edit, the state from
    /// before its first change.
    var lastUndo: PatternHistoryEntry? { undoStack.last }
    var redoName: String? { redoStack.last?.name }

    /// False when the edit folds into the last undo step: same non-nil key,
    /// recent enough (strokes ignore time), and no undo or redo since.
    /// Side effect: a false result refreshes the remembered time, so the
    /// window measures the gap between consecutive edits and a long drag
    /// stays one step. Callers push only when this returns true.
    func shouldRecord(_ edit: PatternEdit, now: Date) -> Bool {
        guard let key = edit.coalesceKey, key == lastKey, let last = lastPush else { return true }
        let stroke = key.hasPrefix(Self.strokePrefix)
        if !stroke, now.timeIntervalSince(last) > Self.coalesceWindow { return true }
        beforePush = nil
        if !stroke { lastPush = now }
        return false
    }

    func push(_ entry: PatternHistoryEntry, key: String?, now: Date) {
        var trimmed: [PatternHistoryEntry] = []
        undoStack.append(entry)
        if undoStack.count > Self.capacity {
            let excess = undoStack.count - Self.capacity
            trimmed = Array(undoStack.prefix(excess))
            undoStack.removeFirst(excess)
        }
        beforePush = (redoStack, trimmed, lastKey, lastPush)
        redoStack.removeAll()
        lastKey = key
        lastPush = now
    }

    /// Take back the newest `push` (an edit that changed nothing): drop
    /// its entry and restore the redo stack, any trimmed entries and the
    /// coalescing memory it replaced. No-op unless the last change to the
    /// history was a push.
    func discardLastPush() {
        guard let before = beforePush, !undoStack.isEmpty else { return }
        beforePush = nil
        undoStack.removeLast()
        undoStack.insert(contentsOf: before.trimmed, at: 0)
        redoStack = before.redo
        lastKey = before.key
        lastPush = before.time
    }

    /// Rename the newest undo step (an edit that folded into it).
    func renameLast(_ name: String) {
        guard let last = undoStack.indices.last, undoStack[last].name != name else { return }
        undoStack[last].name = name
    }

    func popUndo() -> PatternHistoryEntry? {
        resetCoalescing()
        return undoStack.popLast()
    }

    func pushRedo(_ entry: PatternHistoryEntry) {
        beforePush = nil
        redoStack.append(entry)
    }

    func popRedo() -> PatternHistoryEntry? {
        resetCoalescing()
        return redoStack.popLast()
    }

    /// Redo's way to put the inverse back on the undo stack without
    /// clearing the rest of redo.
    func pushUndoKeepingRedo(_ entry: PatternHistoryEntry) {
        beforePush = nil
        undoStack.append(entry)
        if undoStack.count > Self.capacity {
            undoStack.removeFirst(undoStack.count - Self.capacity)
        }
    }

    func clear() {
        undoStack.removeAll()
        redoStack.removeAll()
        resetCoalescing()
    }

    /// The next edit starts a new step. Called when the selected pattern
    /// changes, so a drag in one pattern never folds into an edit in
    /// another (R12).
    func breakCoalescing() {
        resetCoalescing()
    }

    /// An edit after an undo or redo is always a new step.
    private func resetCoalescing() {
        beforePush = nil
        lastKey = nil
        lastPush = nil
    }
}
