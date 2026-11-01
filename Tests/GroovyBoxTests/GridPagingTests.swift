import Testing
@testable import GroovyBox

@Suite("GridPaging")
struct GridPagingTests {

    @Test("pageCount: one page per 16 steps of the master length")
    func pageCount() {
        #expect(GridPaging.pageCount(masterLength: 1) == 1)
        #expect(GridPaging.pageCount(masterLength: 16) == 1)
        #expect(GridPaging.pageCount(masterLength: 17) == 2)
        #expect(GridPaging.pageCount(masterLength: 32) == 2)
        #expect(GridPaging.pageCount(masterLength: 35) == 3)
        #expect(GridPaging.pageCount(masterLength: 64) == 4)
        #expect(GridPaging.pageCount(masterLength: 0) == 1)
        #expect(GridPaging.pageCount(masterLength: 100) == 4)
    }

    @Test("showsPages only when the master length is over 16")
    func showsPages() {
        #expect(!GridPaging.showsPages(masterLength: 7))
        #expect(!GridPaging.showsPages(masterLength: 16))
        #expect(GridPaging.showsPages(masterLength: 17))
        #expect(GridPaging.showsPages(masterLength: 64))
    }

    @Test("Page titles")
    func titles() {
        #expect((0..<4).map(GridPaging.title(page:)) == ["1-16", "17-32", "33-48", "49-64"])
    }

    @Test("visibleColumns: 16, except on a short last page")
    func visibleColumns() {
        var p = GridPaging()
        #expect(p.visibleColumns(masterLength: 16) == 16)
        #expect(p.visibleColumns(masterLength: 7) == 7)
        #expect(p.visibleColumns(masterLength: 35) == 16)
        p.page = 2
        #expect(p.visibleColumns(masterLength: 35) == 3)
        p.page = 3
        #expect(p.visibleColumns(masterLength: 64) == 16)
    }

    @Test("absoluteStep and column(ofStep:) map between page and pattern")
    func absoluteStep() {
        var p = GridPaging()
        #expect(p.absoluteStep(column: 5) == 5)
        p.page = 2
        #expect(p.absoluteStep(column: 0) == 32)
        #expect(p.absoluteStep(column: 15) == 47)
        #expect(p.column(ofStep: 34) == 2)
        #expect(p.column(ofStep: 31) == nil)
        #expect(p.column(ofStep: 48) == nil)
        #expect(p.column(ofStep: -1) == nil)
    }

    @Test("Cells at or past a track's length are past the end")
    func pastEnd() {
        var p = GridPaging()
        // A 7-step track on page 1: steps 8-16 are past the end.
        #expect(!p.isPastEnd(column: 6, length: 7))
        #expect(p.isPastEnd(column: 7, length: 7))
        #expect(!p.isPastEnd(column: 15, length: 16))
        // A 16-step track on page 2 shows nothing.
        p.page = 1
        #expect((0..<16).allSatisfy { p.isPastEnd(column: $0, length: 16) })
        // A 35-step track on page 3: columns 0-2 play.
        p.page = 2
        #expect(!p.isPastEnd(column: 2, length: 35))
        #expect(p.isPastEnd(column: 3, length: 35))
    }

    @Test("FOLLOW flips to the playhead's page and back on the wrap")
    func followFlips() {
        var p = GridPaging()
        var last: Int?
        #expect(p.follow)
        p.followPlayhead(masterStep: 17, masterLength: 64, playheadPage: &last)
        #expect(p.page == 1)
        p.followPlayhead(masterStep: 40, masterLength: 64, playheadPage: &last)
        #expect(p.page == 2)
        p.followPlayhead(masterStep: 0, masterLength: 64, playheadPage: &last)
        #expect(p.page == 0)
        // Stopped: unchanged.
        p.page = 3
        p.followPlayhead(masterStep: -1, masterLength: 64, playheadPage: &last)
        #expect(p.page == 3)
    }

    @Test("FOLLOW off: the page stays where the user put it")
    func followOff() {
        var p = GridPaging()
        var last: Int?
        p.follow = false
        p.followPlayhead(masterStep: 17, masterLength: 64, playheadPage: &last)
        #expect(p.page == 0)
        p.followPlayhead(masterStep: 50, masterLength: 64, playheadPage: &last)
        #expect(p.page == 0)
    }

    @Test("FOLLOW flips on a crossing; a page picked in between holds until the next")
    func followOnCrossing() {
        var p = GridPaging()
        var last: Int?
        p.followPlayhead(masterStep: 17, masterLength: 64, playheadPage: &last)
        p.select(3, masterLength: 64)
        p.followPlayhead(masterStep: 20, masterLength: 64, playheadPage: &last)
        #expect(p.page == 3)
        p.followPlayhead(masterStep: 32, masterLength: 64, playheadPage: &last)
        #expect(p.page == 2)
    }

    @Test("Turning FOLLOW on jumps to the playing page at the next poll")
    func followTurnedOn() {
        var p = GridPaging()
        var last: Int?
        p.follow = false
        p.followPlayhead(masterStep: 40, masterLength: 64, playheadPage: &last)
        #expect(p.page == 0)
        p.follow = true
        last = nil  // what SequencerEngine.toggleFollow does
        p.followPlayhead(masterStep: 41, masterLength: 64, playheadPage: &last)
        #expect(p.page == 2)
    }

    @Test("Polls inside one page, or a crossing with FOLLOW off, leave the paging equal")
    func followSteadyState() {
        var p = GridPaging()
        var last: Int?
        p.followPlayhead(masterStep: 3, masterLength: 64, playheadPage: &last)
        let before = p
        p.followPlayhead(masterStep: 4, masterLength: 64, playheadPage: &last)
        #expect(p == before)
        p.follow = false
        let off = p
        p.followPlayhead(masterStep: 20, masterLength: 64, playheadPage: &last)
        #expect(p == off)
        #expect(last == 1)
    }

    @Test("select and clamp keep the page inside the master length")
    func clampOnShrink() {
        var p = GridPaging()
        p.select(3, masterLength: 64)
        #expect(p.page == 3)
        p.clamp(masterLength: 20)
        #expect(p.page == 1)
        p.select(9, masterLength: 35)
        #expect(p.page == 2)
        p.select(-1, masterLength: 35)
        #expect(p.page == 0)
        p.page = 3
        #expect(p.clamped(masterLength: 16).page == 0)
        #expect(p.page == 3)
    }

    @Test("The cursor crosses page borders and wraps over the master length")
    func cursorCrossesPage() {
        var p = GridPaging()
        p.follow = false
        var column = p.moveCursor(column: 15, delta: 1, masterLength: 64, playing: false)
        #expect(p.page == 1 && column == 0)
        column = p.moveCursor(column: 0, delta: -1, masterLength: 64, playing: false)
        #expect(p.page == 0 && column == 15)

        // Master 35: page 3 holds steps 33-35.
        p.select(2, masterLength: 35)
        column = p.moveCursor(column: 2, delta: 1, masterLength: 35, playing: false)
        #expect(p.page == 0 && column == 0)
        column = p.moveCursor(column: 0, delta: -1, masterLength: 35, playing: false)
        #expect(p.page == 2 && column == 2)
    }

    @Test("FOLLOW on but stopped: the cursor still crosses pages")
    func cursorCrossesWhenStopped() {
        var p = GridPaging()
        let column = p.moveCursor(column: 15, delta: 1, masterLength: 32, playing: false)
        #expect(p.page == 1 && column == 0)
    }

    @Test("FOLLOW on and playing: the cursor wraps inside the visible page")
    func cursorStaysWhenFollowPlaying() {
        var p = GridPaging()
        var column = p.moveCursor(column: 15, delta: 1, masterLength: 64, playing: true)
        #expect(p.page == 0 && column == 0)
        column = p.moveCursor(column: 0, delta: -1, masterLength: 64, playing: true)
        #expect(p.page == 0 && column == 15)
        // A short last page wraps over its own columns.
        p.select(2, masterLength: 35)
        column = p.moveCursor(column: 2, delta: 1, masterLength: 35, playing: true)
        #expect(p.page == 2 && column == 0)
    }

    @Test("A column past a short last page is clamped first")
    func cursorClamped() {
        var p = GridPaging()
        p.follow = false
        p.select(2, masterLength: 35)
        #expect(p.clampedColumn(10, masterLength: 35) == 2)
        let column = p.moveCursor(column: 10, delta: -1, masterLength: 35, playing: false)
        #expect(p.page == 2 && column == 1)
    }

    @Test("With every track at 16 the cursor behaves as before")
    func sixteenStepsUnchanged() {
        for playing in [false, true] {
            var p = GridPaging()
            for start in 0..<16 {
                for delta in [-1, 1] {
                    let column = p.moveCursor(column: start, delta: delta,
                                              masterLength: 16, playing: playing)
                    #expect(column == KeyboardNavigation.wrappedIndex(
                        current: start, delta: delta, count: 16))
                    #expect(p.page == 0)
                }
            }
        }
    }

    // MARK: - SequencerEngine wiring (R14)

    @Test("The engine starts on page 1 with FOLLOW on")
    @MainActor
    func engineDefaults() {
        let engine = SequencerEngine()
        #expect(engine.paging == GridPaging())
    }

    @Test("The poll follows the playhead and clamps after a shrink")
    @MainActor
    func engineSyncPaging() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        engine.patternView.setLength(64, for: "bass")
        engine.syncPaging(masterStep: 40)
        #expect(engine.paging.page == 2)
        engine.patternView.setLength(20, for: "bass")
        engine.syncPaging(masterStep: 3)
        #expect(engine.paging.page == 0)
        engine.selectPage(3)
        #expect(engine.paging.page == 1)
        // Stopped: the page stays.
        engine.syncPaging(masterStep: -1)
        #expect(engine.paging.page == 1)
    }

    @Test("FOLLOW toggle and page buttons")
    @MainActor
    func engineFollowToggle() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        engine.patternView.setLength(48, for: "kick")
        engine.toggleFollow()
        #expect(!engine.paging.follow)
        engine.syncPaging(masterStep: 20)
        #expect(engine.paging.page == 0)
        engine.selectPage(2)
        #expect(engine.paging.page == 2)
        engine.toggleFollow()
        #expect(engine.paging.follow)
    }

    @Test("A brush drag holds the page; the first poll after release flips it")
    @MainActor
    func engineHoldsPageDuringDrag() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        engine.patternView.setLength(64, for: "bass")
        engine.syncPaging(masterStep: 10)
        #expect(engine.paging.page == 0)
        engine.holdsPage = true
        engine.syncPaging(masterStep: 16)
        engine.syncPaging(masterStep: 17)
        #expect(engine.paging.page == 0)
        engine.holdsPage = false
        engine.syncPaging(masterStep: 18)
        #expect(engine.paging.page == 1)
    }

    @Test("Every track at 16: a full cycle and a wrap stay on page 1, nothing past the end")
    @MainActor
    func engineSixteenStepsUnchanged() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        #expect(Const.tracks.allSatisfy { pv.length(for: $0) == 16 })
        #expect(pv.masterLength == 16)
        #expect(!GridPaging.showsPages(masterLength: pv.masterLength))
        let start = engine.paging
        for elapsed in 0..<40 {
            engine.syncPaging(masterStep: elapsed % pv.masterLength)
            #expect(engine.paging == start)
            for track in Const.tracks {
                #expect(!(0..<GridPaging.pageSize).contains {
                    engine.paging.isPastEnd(column: $0, length: pv.length(for: track))
                })
            }
        }
        engine.syncPaging(masterStep: -1)
        #expect(engine.paging == start)
    }
}

