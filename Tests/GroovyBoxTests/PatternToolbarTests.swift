import Testing
import AppKit
@testable import GroovyBox

@Suite("Pattern toolbar text and Edit menu forwarding")
@MainActor
struct PatternToolbarTests {

    /// Every tooltip the housekeeping cluster (and both RollButtons) can show.
    private var allTexts: [String] {
        var texts = [
            PatternToolbarText.undo(name: "Paste Track"),
            PatternToolbarText.undo(name: nil),
            PatternToolbarText.redo(name: "Clear Pattern"),
            PatternToolbarText.redo(name: nil),
            PatternToolbarText.copy,
            PatternToolbarText.paste(canPaste: true, withSound: true),
            PatternToolbarText.paste(canPaste: true, withSound: false),
            PatternToolbarText.paste(canPaste: false, withSound: true),
            PatternToolbarText.clear,
        ]
        for subject in ["pattern", "sound"] {
            texts += [PatternToolbarText.mutate(subject),
                      PatternToolbarText.randomise(subject),
                      PatternToolbarText.back(subject)]
        }
        return texts
    }

    @Test("every tooltip is non-empty")
    func nonEmpty() {
        for text in allTexts {
            #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    @Test("undo and redo name the action and the key command")
    func undoRedoNamed() {
        #expect(PatternToolbarText.undo(name: "Paste Track") == "Undo Paste Track (Cmd+Z)")
        #expect(PatternToolbarText.redo(name: "Clear Pattern") == "Redo Clear Pattern (Shift+Cmd+Z)")
    }

    @Test("disabled undo and redo say why")
    func undoRedoDisabled() {
        #expect(PatternToolbarText.undo(name: nil) == "Nothing to undo")
        #expect(PatternToolbarText.redo(name: nil) == "Nothing to redo")
    }

    @Test("copy, paste and clear name their key commands")
    func trackCommands() {
        #expect(PatternToolbarText.copy == "Copy track: rhythm and sound (Cmd+C)")
        #expect(PatternToolbarText.paste(canPaste: true, withSound: true)
                == "Paste track: replace this track's rhythm and sound (Cmd+V)")
        #expect(PatternToolbarText.paste(canPaste: true, withSound: false)
                == "Paste track: replace this track's rhythm, keep its sound (Cmd+V)")
        #expect(PatternToolbarText.clear == "Clear track: empty this track's rhythm, keep its sound (Cmd+Delete)")
    }

    @Test("disabled paste says to copy a track first")
    func pasteDisabled() {
        #expect(PatternToolbarText.paste(canPaste: false, withSound: true) == "Paste track: copy a track first")
        #expect(PatternToolbarText.paste(canPaste: false, withSound: false) == "Paste track: copy a track first")
    }

    @Test("roll texts follow the spec for pattern and sound")
    func rollTexts() {
        #expect(PatternToolbarText.mutate("pattern")
                == "Mutate pattern: small random changes to this track's pattern")
        #expect(PatternToolbarText.randomise("pattern")
                == "Randomise pattern: a new random pattern in this rhythm mode")
        #expect(PatternToolbarText.back("pattern")
                == "Back to the pattern before the last mutate or randomise")
        #expect(PatternToolbarText.mutate("sound")
                == "Mutate sound: small random changes to this track's sound")
        #expect(PatternToolbarText.randomise("sound")
                == "Randomise sound: new random values for this track's sound")
        #expect(PatternToolbarText.back("sound")
                == "Back to the sound before the last mutate or randomise")
    }

    private func forwards(_ responder: NSResponder?, modal: Bool = false,
                          kind: PatternCommands.KeyWindowKind = .regular) -> Bool {
        PatternCommands.forwardsToResponderChain(firstResponder: responder,
                                                 modalSessionRunning: modal,
                                                 keyWindow: kind)
    }

    @Test("menu commands forward to a text view")
    func forwardsToTextView() {
        #expect(forwards(NSTextView()))
    }

    @Test("menu commands forward while a modal session runs")
    func forwardsDuringModal() {
        #expect(forwards(nil, modal: true))
        #expect(forwards(NSView(), modal: true))
    }

    @Test("menu commands forward while a sheet or panel is key")
    func forwardsForSheetOrPanel() {
        #expect(forwards(nil, kind: .sheet))
        #expect(forwards(NSView(), kind: .sheet))
        #expect(forwards(nil, kind: .panel))
        #expect(forwards(NSView(), kind: .panel))
    }

    @Test("menu commands act on the pattern without a text responder or modal")
    func doesNotForwardOtherwise() {
        #expect(!forwards(nil))
        #expect(!forwards(NSView()))
    }

    @Test("a stroke that touched one cell is named Toggle Step")
    func oneCellStrokeName() {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        let pv = engine.patternView
        pv.strokeKey = "stroke-\(UUID())"
        pv.applyBrush(track: "snare", step: 3, active: !pv.brushState(track: "snare", step: 3))
        pv.strokeKey = nil
        #expect(engine.patternHistory.undoName == "Toggle Step")

        pv.strokeKey = "stroke-\(UUID())"
        for step in [5, 6] {
            pv.applyBrush(track: "snare", step: step, active: !pv.brushState(track: "snare", step: step))
        }
        pv.strokeKey = nil
        #expect(engine.patternHistory.undoName == "Brush")
    }
}
