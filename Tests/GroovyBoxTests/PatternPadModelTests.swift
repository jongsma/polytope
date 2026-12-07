import Testing
import SwiftUI
@testable import GroovyBox

/// The pattern pad strip's per-pad state and labels, the Edit menu's
/// pattern items and keys, and the grid's playhead gate (multiple
/// patterns, Task 7).
@Suite("Pattern pad model")
@MainActor
struct PatternPadModelTests {
    static let none = [Bool](repeating: false, count: Const.patternCount)

    // MARK: - Pad states

    @Test func sixteenPadsInOrder() {
        let pads = PatternPadModel.pads(playing: -1, queued: -1, selected: 0, content: Self.none)
        #expect(pads.count == 16)
        #expect(pads.map(\.index) == Array(0..<16))
        #expect(pads.map(\.number) == Array(1...16))
    }

    @Test func stoppedShowsOnlySelection() {
        let pads = PatternPadModel.pads(playing: -1, queued: -1, selected: 4, content: Self.none)
        #expect(pads.filter(\.isPlaying).isEmpty)
        #expect(pads.filter(\.isQueued).isEmpty)
        #expect(pads.filter(\.isSelected).map(\.index) == [4])
    }

    @Test func playingQueuedSelectedOnDifferentPads() {
        let pads = PatternPadModel.pads(playing: 1, queued: 2, selected: 3, content: Self.none)
        #expect(pads.filter(\.isPlaying).map(\.index) == [1])
        #expect(pads.filter(\.isQueued).map(\.index) == [2])
        #expect(pads.filter(\.isSelected).map(\.index) == [3])
    }

    @Test func selectedCoincidesWithPlayingOrQueued() {
        let a = PatternPadModel.pads(playing: 5, queued: -1, selected: 5, content: Self.none)[5]
        #expect(a.isPlaying && a.isSelected && !a.isQueued)
        let b = PatternPadModel.pads(playing: 0, queued: 7, selected: 7, content: Self.none)[7]
        #expect(b.isQueued && b.isSelected && !b.isPlaying)
    }

    @Test func queuedEqualToPlayingIsNotQueued() {
        let pads = PatternPadModel.pads(playing: 3, queued: 3, selected: 0, content: Self.none)
        #expect(pads[3].isPlaying)
        #expect(!pads[3].isQueued, "queuing the playing pattern cancels the switch")
        #expect(pads.filter(\.isQueued).isEmpty)
    }

    @Test func contentFlags() {
        var content = Self.none
        content[2] = true
        let pads = PatternPadModel.pads(playing: -1, queued: -1, selected: 0, content: content)
        #expect(pads.filter(\.hasContent).map(\.index) == [2])
        // A short content array reads as empty past its end.
        let short = PatternPadModel.pads(playing: -1, queued: -1, selected: 0, content: [true])
        #expect(short.count == 16)
        #expect(short[0].hasContent && !short[1].hasContent)
    }

    // MARK: - Labels

    @Test func labelsListStatesInOrder() {
        var content = Self.none
        content[0] = true
        content[2] = true
        let pads = PatternPadModel.pads(playing: 0, queued: 2, selected: 2, content: content)
        #expect(pads[0].accessibilityLabel == "Pattern 1, playing")
        #expect(pads[2].accessibilityLabel == "Pattern 3, queued, selected")
        #expect(pads[5].accessibilityLabel == "Pattern 6, empty")
        let all = PatternPadModel(index: 8, isPlaying: true, isQueued: true,
                                  isSelected: true, hasContent: false)
        #expect(all.accessibilityLabel == "Pattern 9, playing, queued, selected, empty")
        let plain = PatternPadModel(index: 0, isPlaying: false, isQueued: false,
                                    isSelected: false, hasContent: true)
        #expect(plain.accessibilityLabel == "Pattern 1")
    }

    @Test func tooltipFollowsPadClickPreference() {
        #expect(PatternPadText.tooltip(number: 3, click: .selectAndQueue)
                == "Pattern 3: click to select and queue, Option-click to select only")
        #expect(PatternPadText.tooltip(number: 16, click: .selectOnly)
                == "Pattern 16: click to select, Option-click to select and queue")
    }

    /// In SONG a pad click only selects, whatever the preference.
    @Test func tooltipInSongModeOnlySelects() {
        #expect(PatternPadText.tooltip(number: 3, click: .selectAndQueue, songMode: true)
                == "Pattern 3: click to select (the song picks what plays)")
        #expect(PatternPadText.tooltip(number: 3, click: .selectOnly, songMode: true)
                == "Pattern 3: click to select (the song picks what plays)")
    }

    @Test func queuedTokenDiffersFromPlayingInEveryTheme() {
        for variant in ThemeVariant.allCases {
            let base = variant.makeTheme()
            #expect(base.queued != base.bass, "\(variant): queued must not look like playing")
            for accent in [Color.green, base.bass, Color(hex: "a6e3a1")] {
                let overridden = base.withAccent(accent)
                #expect(overridden.queued == base.queued, "\(variant): accent override leaves queued")
                #expect(overridden.queued != overridden.bass)
            }
        }
        #expect(ThemeVariant.system.makeTheme().queued == .orange)
        #expect(ThemeVariant.catppuccinMocha.makeTheme().queued == Color(hex: "fab387"))
        #expect(ThemeVariant.catppuccinMacchiato.makeTheme().queued == Color(hex: "f5a97f"))
        #expect(ThemeVariant.catppuccinFrappe.makeTheme().queued == Color(hex: "ef9f76"))
        #expect(ThemeVariant.catppuccinLatte.makeTheme().queued == Color(hex: "fe640b"))
    }

    // MARK: - Menu titles and keys

    @Test func menuTitles() {
        #expect(PatternCommandTitles.copyPattern == "Copy Pattern")
        #expect(PatternCommandTitles.pastePattern == "Paste Pattern")
        #expect(PatternCommandTitles.clearPattern == "Clear Pattern")
        #expect(PatternCommandTitles.clearTrack == "Clear Track")
        #expect(PatternCommandTitles.previousPattern == "Previous Pattern")
        #expect(PatternCommandTitles.nextPattern == "Next Pattern")
        #expect(PatternCommandTitles.queueSelectedPattern == "Queue Selected Pattern")
    }

    @Test func gridLeavesCommandKeysAlone() {
        #expect(KeyboardNavigation.gridTakesKey(modifiers: []))
        #expect(KeyboardNavigation.gridTakesKey(modifiers: .shift))
        #expect(KeyboardNavigation.gridTakesKey(modifiers: .option))
        #expect(!KeyboardNavigation.gridTakesKey(modifiers: .command),
                "Cmd+Return queues, so the grid must not toggle a step")
        #expect(!KeyboardNavigation.gridTakesKey(modifiers: [.command, .shift]))
    }

    // MARK: - Engine: previous / next / queue, playhead gate

    @Test func previousNextWrapAndOnlySelect() {
        let rig = PatternSelectionTests.playingRig()
        let e = rig.engine, pv = e.patternView
        e.selectAdjacentPattern(1)
        #expect(pv.selectedPattern == 1)
        #expect(pv.queuedPattern == -1, "previous / next only select")
        e.selectAdjacentPattern(-1)
        e.selectAdjacentPattern(-1)
        #expect(pv.selectedPattern == 15, "wraps 1 -> 16")
        e.selectAdjacentPattern(1)
        #expect(pv.selectedPattern == 0, "wraps 16 -> 1")
    }

    @Test func queueSelectedOnlyWhilePlaying() {
        let stopped = SequencerEngine()
        stopped.patternView.selectPattern(4)
        #expect(!stopped.canQueueSelectedPattern)
        stopped.queueSelectedPattern()
        #expect(stopped.patternView.queuedPattern == -1)

        let rig = PatternSelectionTests.playingRig()
        let e = rig.engine, pv = e.patternView
        pv.selectPattern(4)
        #expect(e.canQueueSelectedPattern)
        e.queueSelectedPattern()
        #expect(pv.queuedPattern == 4)
        #expect(pv.handoff.latestPublished.queuedPattern == 4)
    }

    @Test func playheadOnlyWhileSelectedPlays() {
        let rig = PatternSelectionTests.playingRig()
        let e = rig.engine, pv = e.patternView
        #expect(!e.showsPlayhead, "no step played yet")
        rig.render(samples: rig.stepSamples)
        e.pollAudioThread()
        #expect(e.playingPattern == 0)
        #expect(e.showsPlayhead)
        #expect(e.displayedStep == e.currentStep)
        pv.selectPattern(3)
        #expect(!e.showsPlayhead, "R10: the grid shows another pattern")
        #expect(e.displayedStep == -1)
        #expect(e.displayedStepsElapsed == -1)
        pv.selectPattern(0)
        #expect(e.showsPlayhead)
        e.stop()
        #expect(!e.showsPlayhead)
    }

    @Test func canPastePatternFollowsClipboard() {
        let e = SequencerEngine()
        #expect(!e.canPastePattern)
        e.copyPattern(0)
        #expect(e.canPastePattern)
    }
}
