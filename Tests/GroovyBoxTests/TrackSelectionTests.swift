import Testing
@testable import GroovyBox

/// The selection model behind the name pill and the mixer column:
/// selecting never closes the editor, and the mixer entry points do
/// nothing while assign mode or hit picking is up.
@Suite("Track selection")
@MainActor
struct TrackSelectionTests {

    @Test("selecting another track never closes the editor")
    func selectNeverClosesTheEditor() {
        let selection = TrackSelection()
        selection.selectAndOpen("kick")
        selection.select("snare")
        #expect(selection.selectedTrack == "snare")
        #expect(selection.showEditor)
    }

    @Test("select sets only the track")
    func selectLeavesTheEditorClosed() {
        let selection = TrackSelection()
        selection.select("clap")
        #expect(selection.selectedTrack == "clap")
        #expect(!selection.showEditor)
    }

    enum Mode: CaseIterable, CustomTestStringConvertible {
        case normal, lfoAssign, envelopeAssign, hitPicking
        var testDescription: String { "\(self)" }
    }

    @Test("the mixer entry points in every mode", arguments: Mode.allCases)
    func mixerEntryPointsInEveryMode(mode: Mode) {
        let engine = SequencerEngine()
        let modAssign = engine.modAssign
        switch mode {
        case .normal: break
        case .lfoAssign: modAssign.begin(.lfo(0))
        case .envelopeAssign: modAssign.begin(.env(0))
        case .hitPicking: modAssign.beginHitPicking(0)
        }

        let touched = TrackSelection()
        let opened = TrackSelection()
        #expect(touched.selectedTrack == "kick" && !touched.showEditor)

        let touchResult = touched.mixerTouched("snare", modAssign: modAssign)
        let openResult = opened.mixerOpened("bass", modAssign: modAssign)

        if mode == .normal {
            #expect(touchResult)
            #expect(touched.selectedTrack == "snare")
            #expect(!touched.showEditor)
            #expect(openResult)
            #expect(opened.selectedTrack == "bass")
            #expect(opened.showEditor)
        } else {
            #expect(!touchResult)
            #expect(!openResult)
            #expect(touched.selectedTrack == "kick" && !touched.showEditor)
            #expect(opened.selectedTrack == "kick" && !opened.showEditor)
        }
    }
}
