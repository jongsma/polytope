import Testing
import Foundation
@testable import GroovyBox

/// Song editing (Song mode, Task 4): every song edit is one undo step in
/// the session's single history and one publish; undo / redo restore the
/// song with its row ids; row ids are never reused (S1, plan review I3);
/// in SONG a pad click only selects and the queue key does nothing; New
/// Pattern / Init clear the song and select PATTERN (S15).
@Suite("Song editing")
@MainActor
struct SongEditingTests {
    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// Three rows built through the real API: patterns 0 / 1 / 2, row 01
    /// repeated 3 times. Leaves row 02 selected and the history holding
    /// these edits.
    static func threeRows(_ e: SequencerEngine) -> [Int] {
        let pv = e.patternView
        pv.insertSongRow()
        pv.insertSongRow()
        pv.insertSongRow()
        let ids = pv.pending.song.rows.map(\.id)
        pv.setSongRowPattern(1, id: ids[1])
        pv.setSongRowPattern(2, id: ids[2])
        pv.setSongRowRepeats(3, id: ids[1])
        return ids
    }

    // MARK: - Insert / duplicate / delete / move

    @Test func insertCopiesSelectedRowAndSelectsIt() {
        let e = SequencerEngine(), pv = e.patternView
        pv.selectPattern(4)
        pv.insertSongRow()
        #expect(pv.pending.song.rows.count == 1)
        let first = pv.pending.song.rows[0]
        #expect(first.pattern == 4, "an empty song starts with the selected pattern")
        #expect(first.repeats == 1 && first.muteMask == 0)
        #expect(pv.selectedSongRow == first.id)
        pv.setSongRowRepeats(5, id: first.id)
        pv.toggleSongRowMute(track: 2, id: first.id)
        pv.insertSongRow()
        let rows = pv.pending.song.rows
        #expect(rows.count == 2)
        #expect(rows[1].pattern == 4, "copies the selected row's pattern")
        #expect(rows[1].repeats == 1 && rows[1].muteMask == 0, "repeats 1, no mutes")
        #expect(rows[1].id != first.id)
        #expect(pv.selectedSongRow == rows[1].id)
        // Inserting after a middle row puts the new row right after it.
        pv.selectSongRow(first.id)
        pv.insertSongRow()
        #expect(pv.pending.song.rows.map(\.id) == [first.id, pv.selectedSongRow!, rows[1].id])
    }

    @Test func insertWithNoSelectionAppends() {
        let e = SequencerEngine(), pv = e.patternView
        let ids = Self.threeRows(e)
        pv.selectSongRow(nil)
        pv.selectPattern(7)
        pv.insertSongRow()
        let rows = pv.pending.song.rows
        #expect(rows.count == 4 && Array(rows.prefix(3).map(\.id)) == ids)
        #expect(rows[3].pattern == 7, "no selection: the selected pattern")
        #expect(pv.selectedSongRow == rows[3].id)
    }

    @Test func insertAndDuplicateRefusedAt128Rows() {
        let e = SequencerEngine(), pv = e.patternView
        for _ in 0..<Const.songMaxRows { pv.insertSongRow() }
        #expect(pv.pending.song.rows.count == Const.songMaxRows)
        let undoName = e.patternHistory.undoName
        let publishes = pv.handoff.publishCountForTesting
        let selected = pv.selectedSongRow
        pv.insertSongRow()
        pv.duplicateSongRow()
        #expect(pv.pending.song.rows.count == Const.songMaxRows)
        #expect(pv.selectedSongRow == selected)
        #expect(pv.handoff.publishCountForTesting == publishes, "a refused edit publishes nothing")
        e.undo()
        #expect(pv.pending.song.rows.count == Const.songMaxRows - 1, "no undo step for refused edits")
        #expect(undoName == "Insert Row")
    }

    @Test func duplicateCopiesRowUnderNewIDAndSelectsIt() {
        let e = SequencerEngine(), pv = e.patternView
        let ids = Self.threeRows(e)
        pv.toggleSongRowMute(track: 1, id: ids[1])
        pv.selectSongRow(ids[1])
        pv.duplicateSongRow()
        let rows = pv.pending.song.rows
        #expect(rows.count == 4)
        #expect(rows[2].pattern == 1 && rows[2].repeats == 3 && rows[2].muteMask == 1 << 1)
        #expect(!ids.contains(rows[2].id))
        #expect(pv.selectedSongRow == rows[2].id)
        #expect(e.patternHistory.undoName == "Duplicate Row")
    }

    @Test func deleteSelectsTheRowThatTookItsPlace() {
        let e = SequencerEngine(), pv = e.patternView
        let ids = Self.threeRows(e)
        pv.selectSongRow(ids[1])
        pv.deleteSongRow()
        #expect(pv.pending.song.rows.map(\.id) == [ids[0], ids[2]])
        #expect(pv.selectedSongRow == ids[2], "the row that took its place")
        #expect(pv.handoff.latestPublished.songStartRowID == ids[2])
        pv.deleteSongRow()
        #expect(pv.selectedSongRow == ids[0], "past the end: the last row")
        pv.deleteSongRow()
        #expect(pv.pending.song.rows.isEmpty)
        #expect(pv.selectedSongRow == nil)
        #expect(pv.handoff.latestPublished.songStartRowID == -1)
        let publishes = pv.handoff.publishCountForTesting
        pv.deleteSongRow()
        #expect(pv.handoff.publishCountForTesting == publishes, "nothing selected: no-op")
        #expect(e.patternHistory.undoName == "Delete Row")
    }

    @Test func moveKeepsSelectionOnTheMovedRow() {
        let e = SequencerEngine(), pv = e.patternView
        let ids = Self.threeRows(e)
        pv.selectSongRow(ids[0])
        pv.moveSongRow(by: 1)
        #expect(pv.pending.song.rows.map(\.id) == [ids[1], ids[0], ids[2]])
        #expect(pv.selectedSongRow == ids[0])
        #expect(e.patternHistory.undoName == "Move Row")
        pv.moveSongRow(by: 5)
        #expect(pv.pending.song.rows.map(\.id) == [ids[1], ids[2], ids[0]], "clamped")
        let count = Self.undoCount(e)
        pv.moveSongRow(by: 1)
        #expect(Self.undoCount(e) == count, "a move past the end changes nothing: no step")
    }

    @Test func setLoopIsAnUndoStep() {
        let e = SequencerEngine(), pv = e.patternView
        _ = Self.threeRows(e)
        pv.setSongLoop(true)
        #expect(pv.pending.song.loop)
        #expect(pv.handoff.latestPublished.song.loop)
        #expect(e.patternHistory.undoName == "Song Loop")
        e.undo()
        #expect(!pv.pending.song.loop)
    }

    @Test func undoNames() {
        let e = SequencerEngine(), pv = e.patternView
        pv.insertSongRow()
        #expect(e.patternHistory.undoName == "Insert Row")
        let id = pv.selectedSongRow!
        pv.setSongRowPattern(3, id: id)
        #expect(e.patternHistory.undoName == "Change Row Pattern")
        pv.setSongRowRepeats(2, id: id)
        #expect(e.patternHistory.undoName == "Change Repeats")
        pv.toggleSongRowMute(track: 0, id: id)
        #expect(e.patternHistory.undoName == "Mute in Row")
        pv.duplicateSongRow()
        #expect(e.patternHistory.undoName == "Duplicate Row")
        pv.moveSongRow(by: -1)
        #expect(e.patternHistory.undoName == "Move Row")
        pv.setSongLoop(true)
        #expect(e.patternHistory.undoName == "Song Loop")
        pv.deleteSongRow()
        #expect(e.patternHistory.undoName == "Delete Row")
    }

    // MARK: - Undo / redo

    /// Undo steps on the stack (pops them all, then redoes them back).
    static func undoCount(_ e: SequencerEngine) -> Int {
        var n = 0
        while e.patternHistory.canUndo { e.undo(); n += 1 }
        for _ in 0..<n { e.redo() }
        return n
    }

    @Test func noChangeEditLeavesNoUndoStep() {
        let e = SequencerEngine(), pv = e.patternView
        pv.insertSongRow()
        let id = pv.selectedSongRow!
        pv.setSongRowRepeats(4, id: id)
        e.patternHistory.breakCoalescing()
        let count = Self.undoCount(e)
        e.patternHistory.breakCoalescing()
        pv.setSongRowRepeats(4, id: id)
        pv.setSongRowPattern(pv.pending.song.rows[0].pattern, id: id)
        pv.setSongLoop(false)
        #expect(Self.undoCount(e) == count, "setting a value to itself is no step")
        #expect(e.patternHistory.undoName == "Change Repeats")
    }

    @Test func eachEditIsOneUndoStepRestoringTheSongExactly() {
        let e = SequencerEngine(), pv = e.patternView
        var states: [Song] = [pv.pending.song]
        func step(_ body: () -> Void) {
            e.patternHistory.breakCoalescing()
            body()
            states.append(pv.pending.song)
        }
        step { pv.insertSongRow() }
        step { pv.insertSongRow() }
        step { pv.insertSongRow() }
        let ids = pv.pending.song.rows.map(\.id)
        step { pv.setSongRowPattern(5, id: ids[1]) }
        step { pv.setSongRowRepeats(7, id: ids[2]) }
        step { pv.toggleSongRowMute(track: 3, id: ids[0]) }
        step { pv.selectSongRow(ids[0]); pv.duplicateSongRow() }
        step { pv.moveSongRow(by: 2) }
        step { pv.setSongLoop(true) }
        step { pv.selectSongRow(ids[1]); pv.deleteSongRow() }
        #expect(zip(states, states.dropFirst()).allSatisfy { $0 != $1 }, "every edit changed the song")
        // Undo walks back one state per step, ids included.
        for i in stride(from: states.count - 2, through: 0, by: -1) {
            e.undo()
            #expect(pv.pending.song == states[i], "undo to state \(i)")
            #expect(pv.handoff.latestPublished.song == states[i], "undo publishes")
            if let sel = pv.selectedSongRow { #expect(pv.pending.song.index(ofID: sel) != nil) }
        }
        #expect(!e.patternHistory.canUndo)
        for i in 1..<states.count {
            e.redo()
            #expect(pv.pending.song == states[i], "redo to state \(i)")
            #expect(pv.handoff.latestPublished.song == states[i], "redo publishes")
            if let sel = pv.selectedSongRow { #expect(pv.pending.song.index(ofID: sel) != nil) }
        }
        #expect(!e.patternHistory.canRedo)
    }

    @Test func undoneInsertIDIsNeverReused() {
        let e = SequencerEngine(), pv = e.patternView
        pv.insertSongRow()
        let first = pv.pending.song.rows[0].id
        e.undo()
        #expect(pv.pending.song.rows.isEmpty)
        #expect(pv.selectedSongRow == nil)
        pv.insertSongRow()
        let second = pv.pending.song.rows[0].id
        #expect(second != first, "an undone insert's id is not handed out again (I3)")
        // Redo after undo of a duplicate keeps the original ids.
        pv.duplicateSongRow()
        let dupID = pv.pending.song.rows[1].id
        e.undo()
        e.redo()
        #expect(pv.pending.song.rows.map(\.id) == [second, dupID])
        pv.insertSongRow()
        #expect(!([first, second, dupID].contains(pv.selectedSongRow!)))
    }

    @Test func restoreRaisesTheCounterPastEveryRowID() {
        let pv = PatternView()
        pv.setSongForTesting(Song(rows: [SongRow(id: 40, pattern: 0, repeats: 1, muteMask: 0)], loop: false),
                             mode: true, startRowID: 40)
        pv.insertSongRow()
        #expect(pv.pending.song.rows.map(\.id) == [40, 41])
        pv.restoreSong(Song(rows: [SongRow(id: 90, pattern: 2, repeats: 2, muteMask: 0)], loop: true))
        #expect(pv.nextSongRowID == 91)
        #expect(pv.selectedSongRow == 90, "the gone selection moves to the row at its index")
        pv.restoreSong(.empty)
        #expect(pv.nextSongRowID == 91, "never lowered")
        #expect(pv.selectedSongRow == nil)
    }

    @Test func repeatsDragCoalescesIntoOneStep() {
        let e = SequencerEngine(), pv = e.patternView
        pv.insertSongRow()
        let id = pv.selectedSongRow!
        e.patternHistory.breakCoalescing()
        let before = Self.undoCount(e)
        for r in 2...9 { pv.setSongRowRepeats(r, id: id) }
        #expect(Self.undoCount(e) == before + 1)
        e.undo()
        #expect(pv.pending.song.rows[0].repeats == 1)
        e.redo()
        #expect(pv.pending.song.rows[0].repeats == 9)
        // Another row's repeats is a new step.
        pv.insertSongRow()
        let other = pv.selectedSongRow!
        e.patternHistory.breakCoalescing()
        let n = Self.undoCount(e)
        pv.setSongRowRepeats(3, id: other)
        pv.setSongRowRepeats(4, id: id)
        #expect(Self.undoCount(e) == n + 2)
    }

    @Test func songUndoDoesNotChangeSelectedPattern() {
        let e = SequencerEngine(), pv = e.patternView
        pv.selectPattern(6)
        pv.insertSongRow()
        pv.setSongRowPattern(9, id: pv.selectedSongRow!)
        pv.selectPattern(2)
        e.undo()
        #expect(pv.pending.song.rows[0].pattern == 6)
        #expect(pv.selectedPattern == 2, "a song-only step selects no pattern")
        #expect(e.patternHistory.lastUndo?.pattern == nil)
    }

    @Test func songAndPatternEditsShareOneHistory() {
        let e = SequencerEngine(), pv = e.patternView
        pv.insertSongRow()
        pv.setStep(track: "kick", step: 3, active: true)
        pv.setSongLoop(true)
        e.undo()
        #expect(!pv.pending.song.loop)
        #expect(pv.pending.tracks[Self.index("kick")].steps[3])
        e.undo()
        #expect(!pv.pending.tracks[Self.index("kick")].steps[3])
        #expect(pv.pending.song.rows.count == 1, "the pattern step leaves the song alone")
        e.undo()
        #expect(pv.pending.song.rows.isEmpty)
    }

    @Test func modeSwitchAndRowSelectionAreNoUndoSteps() {
        let e = SequencerEngine(), pv = e.patternView
        pv.insertSongRow()
        pv.insertSongRow()
        let n = Self.undoCount(e)
        pv.setSongMode(true)
        pv.selectSongRow(pv.pending.song.rows[0].id)
        #expect(Self.undoCount(e) == n)
        #expect(pv.songMode)
    }

    // MARK: - Publishing

    @Test func everyEditPublishesOnce() {
        let e = SequencerEngine(), pv = e.patternView
        func once(_ name: String, _ body: () -> Void) {
            let before = pv.handoff.publishCountForTesting
            body()
            #expect(pv.handoff.publishCountForTesting == before + 1, "\(name): one publish")
            #expect(pv.handoff.latestPublished.song == pv.pending.song, "\(name): published")
            #expect(pv.handoff.latestPublished.songStartRowID == (pv.selectedSongRow ?? -1), "\(name)")
        }
        once("insert") { pv.insertSongRow() }
        once("insert 2") { pv.insertSongRow() }
        let id = pv.selectedSongRow!
        once("pattern") { pv.setSongRowPattern(3, id: id) }
        once("repeats") { pv.setSongRowRepeats(3, id: id) }
        once("mute") { pv.toggleSongRowMute(track: 4, id: id) }
        once("duplicate") { pv.duplicateSongRow() }
        once("move") { pv.moveSongRow(by: -2) }
        once("loop") { pv.setSongLoop(true) }
        once("delete") { pv.deleteSongRow() }
        once("undo") { e.undo() }
        once("redo") { e.redo() }
    }

    // MARK: - Pads and the queue key in SONG

    @Test func padClickInSongModeOnlySelects() {
        let rig = PatternSelectionTests.playingRig()
        let e = rig.engine, pv = e.patternView
        pv.setSongMode(true)
        for mode in [PatternPadClick.selectAndQueue, .selectOnly] {
            e.padClickMode = { mode }
            for option in [false, true] {
                let target = option ? 5 : 3
                pv.selectPattern(0)
                e.padClick(target, option: option)
                #expect(pv.selectedPattern == target)
                #expect(pv.queuedPattern == -1, "SONG: no queue (\(mode), option \(option))")
                #expect(pv.handoff.latestPublished.queuedPattern == -1)
            }
        }
        // Back in PATTERN the preference applies again.
        pv.setSongMode(false)
        e.padClickMode = { .selectAndQueue }
        e.padClick(4, option: false)
        #expect(pv.queuedPattern == 4)
    }

    @Test func queueKeyIgnoredInSongMode() {
        let rig = PatternSelectionTests.playingRig()
        let e = rig.engine, pv = e.patternView
        pv.selectPattern(6)
        pv.setSongMode(true)
        #expect(!e.canQueueSelectedPattern)
        e.queueSelectedPattern()
        #expect(pv.queuedPattern == -1)
        pv.setSongMode(false)
        #expect(e.canQueueSelectedPattern)
        e.queueSelectedPattern()
        #expect(pv.queuedPattern == 6)
    }

    // MARK: - New Pattern / Init

    @Test func newPatternClearsSong() {
        let suite = "SongEditingTests.new"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        let e = SequencerEngine()
        e.applyPreferences(prefs)
        e.patternView.applyDefaults(prefs)
        let pv = e.patternView
        let ids = Self.threeRows(e)
        pv.setSongLoop(true)
        pv.setSongMode(true)
        pv.selectSongRow(ids[1])
        e.newPattern(preferences: prefs)
        #expect(pv.pending.song == .empty)
        #expect(!pv.songMode)
        #expect(pv.selectedSongRow == nil)
        #expect(pv.handoff.latestPublished.song == .empty)
        #expect(!pv.handoff.latestPublished.songMode)
        #expect(pv.handoff.latestPublished.songStartRowID == -1)
        #expect(!e.patternHistory.canUndo, "not an undo step; the history is cleared")
        pv.insertSongRow()
        #expect(!ids.contains(pv.pending.song.rows[0].id), "the counter keeps growing")

        // Init clears it too.
        _ = Self.threeRows(e)
        pv.setSongMode(true)
        e.clearAll()
        #expect(pv.pending.song == .empty)
        #expect(!pv.songMode)
        #expect(pv.selectedSongRow == nil)
        #expect(pv.handoff.latestPublished.song == .empty)
        #expect(!e.patternHistory.canUndo)
    }
}
