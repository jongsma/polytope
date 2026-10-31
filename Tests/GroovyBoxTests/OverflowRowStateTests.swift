import CoreGraphics
import Testing
@testable import GroovyBox

@Suite("OverflowRowState")
struct OverflowRowStateTests {

    @Test("A row that fits shows no arrows and no fades")
    func fits() {
        let s = OverflowRowState(contentWidth: 400, viewportWidth: 500, offset: 0)
        #expect(!s.hiddenLeading)
        #expect(!s.hiddenTrailing)
        #expect(s.maxOffset == 0)
    }

    @Test("A row exactly as wide as its viewport shows no arrows")
    func exactFit() {
        let s = OverflowRowState(contentWidth: 500, viewportWidth: 500, offset: 0)
        #expect(!s.hiddenLeading)
        #expect(!s.hiddenTrailing)
    }

    @Test("At the start only the right side is hidden")
    func atStart() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 0)
        #expect(!s.hiddenLeading)
        #expect(s.hiddenTrailing)
    }

    @Test("In the middle both sides are hidden")
    func middle() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 300)
        #expect(s.hiddenLeading)
        #expect(s.hiddenTrailing)
    }

    @Test("At the end only the left side is hidden")
    func atEnd() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 700)
        #expect(s.hiddenLeading)
        #expect(!s.hiddenTrailing)
    }

    @Test("Sub-pixel offsets near either end do not flash an arrow")
    func epsilon() {
        let nearStart = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 0.4)
        #expect(!nearStart.hiddenLeading)
        let nearEnd = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 699.6)
        #expect(!nearEnd.hiddenTrailing)
        let barelyOver = OverflowRowState(contentWidth: 500.5, viewportWidth: 500, offset: 0)
        #expect(!barelyOver.hiddenLeading)
        #expect(!barelyOver.hiddenTrailing)
    }

    @Test("Rubber-band overscroll past either end counts as the end")
    func overscroll() {
        let before = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: -20)
        #expect(!before.hiddenLeading)
        #expect(before.hiddenTrailing)
        let after = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 730)
        #expect(after.hiddenLeading)
        #expect(!after.hiddenTrailing)
    }

    @Test("Paging moves about one visible width")
    func pageStep() {
        let s = OverflowRowState(contentWidth: 3000, viewportWidth: 500, offset: 1000)
        let right = s.pageTarget(.trailing)
        let left = s.pageTarget(.leading)
        #expect(right > 1000 + 400 && right <= 1000 + 500)
        #expect(left < 1000 - 400 && left >= 1000 - 500)
    }

    @Test("Paging right clamps at the content end")
    func pageClampsEnd() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 500)
        #expect(s.pageTarget(.trailing) == 700)
    }

    @Test("Paging left clamps at the content start")
    func pageClampsStart() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 200)
        #expect(s.pageTarget(.leading) == 0)
    }

    @Test("Paging a row that fits stays at zero")
    func pageFits() {
        let s = OverflowRowState(contentWidth: 300, viewportWidth: 500, offset: 0)
        #expect(s.pageTarget(.trailing) == 0)
        #expect(s.pageTarget(.leading) == 0)
    }

    @Test("Scroll anchors cover the content and map a target to the nearest one")
    func anchors() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 0)
        let stride = OverflowRowState.anchorStride
        #expect(CGFloat(s.anchorCount) * stride <= 1200)
        #expect(CGFloat(s.anchorCount + 1) * stride > 1200)
        #expect(s.anchorIndex(for: 0) == 0)
        #expect(s.anchorIndex(for: stride * 3 + 1) == 3)
        #expect(s.anchorIndex(for: -50) == 0)
        #expect(s.anchorIndex(for: 99_999) == s.anchorCount - 1)
    }

    @Test("Paging to the end picks an anchor at or past the end, so no arrow lingers")
    func endAnchor() {
        // maxOffset 703 sits between anchors; rounding down would stop short.
        let s = OverflowRowState(contentWidth: 1203, viewportWidth: 500, offset: 400)
        let index = s.anchorIndex(for: s.pageTarget(.trailing))
        #expect(CGFloat(index) * OverflowRowState.anchorStride >= s.maxOffset)
    }

    @Test("A target a few points short of an end snaps to that end")
    func snapsToEnds() {
        let s = OverflowRowState(contentWidth: 1200, viewportWidth: 500, offset: 400)
        let stride = OverflowRowState.anchorStride
        #expect(s.anchorIndex(for: s.maxOffset - 3) == s.anchorCount - 1)
        #expect(s.anchorIndex(for: s.maxOffset - stride) == s.anchorCount - 1)
        #expect(s.anchorIndex(for: 5) == 0)
        #expect(s.anchorIndex(for: stride - 0.5) == 0)
        #expect(s.anchorIndex(for: stride * 3 + 1) == 3)
    }

    @Test("A row that overflows by less than one stride still pages both ways")
    func barelyOverflows() {
        let s = OverflowRowState(contentWidth: 504, viewportWidth: 500, offset: 4)
        #expect(s.maxOffset == 4)
        #expect(s.anchorIndex(for: 0) == 0)
        #expect(s.anchorIndex(for: s.maxOffset) == s.anchorCount - 1)
        #expect(s.anchorIndex(for: s.pageTarget(.leading)) == 0)
        let start = OverflowRowState(contentWidth: 504, viewportWidth: 500, offset: 0)
        #expect(start.anchorIndex(for: start.pageTarget(.trailing)) == start.anchorCount - 1)
    }

    @Test("Tiny content still has one anchor")
    func tinyContent() {
        let s = OverflowRowState(contentWidth: 2, viewportWidth: 500, offset: 0)
        #expect(s.anchorCount == 1)
        #expect(s.anchorIndex(for: 0) == 0)
    }
}
