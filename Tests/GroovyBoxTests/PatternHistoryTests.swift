import Testing
import Foundation
@testable import GroovyBox

@Suite("Pattern history")
struct PatternHistoryTests {
    private let t0 = Date(timeIntervalSince1970: 1_000)

    private func entry(_ name: String, steps: Int = 16) -> PatternHistoryEntry {
        PatternHistoryEntry(name: name, stepCount: steps, tracks: [:], sounds: [:])
    }

    private func edit(_ key: String?) -> PatternEdit {
        PatternEdit(name: "Edit", tracks: ["kick"], coalesceKey: key, includesSound: false)
    }

    @Test("push then popUndo returns the entry")
    func pushPop() {
        let h = PatternHistory()
        h.push(entry("a"), key: nil, now: t0)
        #expect(h.canUndo)
        #expect(h.popUndo() == entry("a"))
        #expect(!h.canUndo)
        #expect(h.popUndo() == nil)
    }

    @Test("a new push clears redo")
    func pushClearsRedo() {
        let h = PatternHistory()
        h.push(entry("a"), key: nil, now: t0)
        h.pushRedo(entry("r"))
        #expect(h.canRedo)
        h.push(entry("b"), key: nil, now: t0)
        #expect(!h.canRedo)
    }

    @Test("pushUndoKeepingRedo leaves redo intact")
    func keepingRedo() {
        let h = PatternHistory()
        h.pushRedo(entry("r"))
        h.pushUndoKeepingRedo(entry("u"))
        #expect(h.canUndo)
        #expect(h.canRedo)
        #expect(h.popRedo() == entry("r"))
    }

    @Test("capacity keeps the newest 64")
    func capacity() {
        let h = PatternHistory()
        for i in 0..<70 { h.push(entry("e\(i)"), key: nil, now: t0) }
        var names: [String] = []
        while let e = h.popUndo() { names.append(e.name) }
        #expect(names.count == PatternHistory.capacity)
        #expect(names.first == "e69")
        #expect(names.last == "e6")
    }

    @Test("undoName and redoName follow the stacks")
    func names() {
        let h = PatternHistory()
        #expect(h.undoName == nil)
        #expect(h.redoName == nil)
        h.push(entry("a"), key: nil, now: t0)
        h.push(entry("b"), key: nil, now: t0)
        #expect(h.undoName == "b")
        h.pushRedo(entry("r"))
        #expect(h.redoName == "r")
        _ = h.popUndo()
        #expect(h.undoName == "a")
        _ = h.popRedo()
        #expect(h.redoName == nil)
    }

    @Test("same key within the window coalesces")
    func coalesceWithin() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        #expect(!h.shouldRecord(edit("k"), now: t0.addingTimeInterval(0.5)))
    }

    @Test("a long run of close edits stays one step")
    func longRun() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        for i in 1...5 {
            #expect(!h.shouldRecord(edit("k"), now: t0.addingTimeInterval(0.6 * Double(i))))
        }
        #expect(h.shouldRecord(edit("k"), now: t0.addingTimeInterval(3.0 + 1.5)))
    }

    @Test("same key after the window records")
    func coalesceAfter() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        #expect(h.shouldRecord(edit("k"), now: t0.addingTimeInterval(1.5)))
    }

    @Test("different key records")
    func differentKey() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        #expect(h.shouldRecord(edit("j"), now: t0.addingTimeInterval(0.1)))
    }

    @Test("nil key always records")
    func nilKey() {
        let h = PatternHistory()
        h.push(entry("a"), key: nil, now: t0)
        #expect(h.shouldRecord(edit(nil), now: t0))
    }

    @Test("an undo or redo breaks coalescing")
    func undoBreaks() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        h.push(entry("b"), key: "k2", now: t0)
        _ = h.popUndo()
        #expect(h.shouldRecord(edit("k2"), now: t0.addingTimeInterval(0.1)))
        h.push(entry("c"), key: "k", now: t0)
        h.pushRedo(entry("r"))
        _ = h.popRedo()
        #expect(h.shouldRecord(edit("k"), now: t0.addingTimeInterval(0.1)))
    }

    @Test("a stroke key coalesces regardless of time")
    func stroke() {
        let h = PatternHistory()
        h.push(entry("a"), key: "stroke-1", now: t0)
        #expect(!h.shouldRecord(edit("stroke-1"), now: t0.addingTimeInterval(10)))
    }

    @Test("clear empties everything")
    func clear() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        h.pushRedo(entry("r"))
        h.clear()
        #expect(!h.canUndo)
        #expect(!h.canRedo)
        #expect(h.undoName == nil)
        #expect(h.shouldRecord(edit("k"), now: t0))
    }

    @Test("discardLastPush restores redo, trimmed entries and coalescing")
    func discardLastPush() {
        let h = PatternHistory()
        h.push(entry("a"), key: "k", now: t0)
        h.pushRedo(entry("r"))
        h.push(entry("noop"), key: nil, now: t0)
        #expect(!h.canRedo)
        h.discardLastPush()
        #expect(h.undoName == "a")
        #expect(h.redoName == "r")
        #expect(!h.shouldRecord(edit("k"), now: t0), "coalescing memory is back")

        let full = PatternHistory()
        for i in 0..<PatternHistory.capacity { full.push(entry("e\(i)"), key: nil, now: t0) }
        full.push(entry("noop"), key: nil, now: t0)
        full.discardLastPush()
        var names: [String] = []
        while let e = full.popUndo() { names.append(e.name) }
        #expect(names.count == PatternHistory.capacity)
        #expect(names.last == "e0", "the trimmed entry is back")
    }

    @Test("discardLastPush does nothing after an undo")
    func discardAfterUndo() {
        let h = PatternHistory()
        h.push(entry("a"), key: nil, now: t0)
        h.push(entry("b"), key: nil, now: t0)
        _ = h.popUndo()
        h.discardLastPush()
        #expect(h.undoName == "a")
    }
}
