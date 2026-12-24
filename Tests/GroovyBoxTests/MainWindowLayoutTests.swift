import GroovyDSP
import SwiftUI
import Testing
@testable import GroovyBox

@Suite("Main window layout")
@MainActor
struct MainWindowLayoutTests {

    private let visible = CGRect(x: 0, y: 25, width: 1440, height: 875)

    private var grown: CGFloat {
        MainWindowLayout.minimumWidth(mixerShown: true, songPanelShown: true)
    }

    // Only a guard on the constants; the hosted fit tests prove the rows fit.
    @Test("the required width adds up the row from its constants")
    func requiredWidthAddsUp() {
        let L = MainWindowLayout.self
        let fixed = 2 * L.gridHorizontalPadding + L.chokeSlot + L.rowSpacing + L.namePillWidth
            + L.rowSpacing + L.muteSoloWidth + L.rowSpacing
        let cells = L.stepsPerPage * L.minimumCellWidth + (L.stepsPerPage - 1) * L.cellSpacing
        let tag = L.tagColumnReserve + L.rowSpacing
        let mixer = L.rowSpacing + L.mixerColumnWidth
        let song = SongPanel.width + L.songPanelTrailing
        #expect(L.requiredWidth(mixerShown: false, songPanelShown: false) == fixed + cells + tag)
        #expect(L.requiredWidth(mixerShown: true, songPanelShown: true) == fixed + cells + tag + mixer + song)
        #expect(L.mixerColumnWidth == 216)
    }

    @Test("only the mixer and the song panel together grow the minimum")
    func minimumGrowsOnlyWithBoth() {
        let L = MainWindowLayout.self
        #expect(L.requiredWidth(mixerShown: true, songPanelShown: false) <= 1080)
        for (m, s) in [(false, false), (true, false), (false, true)] {
            #expect(L.minimumWidth(mixerShown: m, songPanelShown: s) == 1080)
        }
        let both = L.minimumWidth(mixerShown: true, songPanelShown: true)
        #expect(both > 1080)
        #expect(both == L.requiredWidth(mixerShown: true, songPanelShown: true).rounded(.up))
    }

    @Test("the tag reserve holds the widest possible tag")
    func tagReserveHoldsWidestTag() {
        let chip = NSHostingView(rootView: EnvelopeTagChip(label: EnvelopeTriggerTag.widestPossibleLabel))
        let w = chip.fittingSize.width
        #expect(w <= MainWindowLayout.tagColumnReserve)
        #expect(w >= MainWindowLayout.tagColumnReserve - 4)   // tight, not a guess
        #expect(Int(GDSP_ENVELOPES) == 4)   // the literal below assumes four
        #expect(EnvelopeTriggerTag.widestPossibleLabel == "E1\u{2022} E2\u{2022} E3\u{2022} E4\u{2022}")
    }

    @Test("the grown minimum fits a common laptop screen")
    func grownMinimumFitsALaptop() {
        #expect(grown <= 1440)
    }

    @Test("a narrow window is widened in place")
    func widenedFrameInPlace() {
        let frame = CGRect(x: 100, y: 60, width: 1080, height: 800)
        #expect(MainWindowLayout.widenedFrame(frame, minimumWidth: grown, visibleFrame: visible)
            == CGRect(x: 100, y: 60, width: grown, height: 800))
    }

    @Test("a wide enough window is left alone")
    func widenedFrameNilWhenWide() {
        for width in [grown, grown + 50] {
            let frame = CGRect(x: 100, y: 60, width: width, height: 800)
            #expect(MainWindowLayout.widenedFrame(frame, minimumWidth: grown, visibleFrame: visible) == nil)
        }
    }

    @Test("widening stops at the screen")
    func widenedFrameStopsAtTheScreen() {
        let narrow = CGRect(x: 0, y: 25, width: 1100, height: 875)
        #expect(grown > narrow.width)
        let frame = CGRect(x: 10, y: 60, width: 1080, height: 800)
        #expect(MainWindowLayout.widenedFrame(frame, minimumWidth: grown, visibleFrame: narrow)
            == CGRect(x: 0, y: 60, width: 1100, height: 800))
    }

    @Test("widening never makes a window narrower")
    func widenedFrameNeverNarrows() {
        // Wider than the visible frame, but below the minimum.
        let narrow = CGRect(x: 0, y: 25, width: 1100, height: 875)
        let frame = CGRect(x: 0, y: 60, width: 1150, height: 800)
        #expect(frame.width < grown)
        #expect(MainWindowLayout.widenedFrame(frame, minimumWidth: grown, visibleFrame: narrow)
            == CGRect(x: 0, y: 60, width: 1150, height: 800))
    }

    @Test("widening shifts left at the screen edge")
    func widenedFrameShiftsLeftAtTheEdge() {
        let frame = CGRect(x: 350, y: 60, width: 1080, height: 800)
        #expect(MainWindowLayout.widenedFrame(frame, minimumWidth: grown, visibleFrame: visible)
            == CGRect(x: visible.maxX - grown, y: 60, width: grown, height: 800))
    }
}
