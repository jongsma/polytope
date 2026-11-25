import Foundation
import Observation
import AppKit
import SwiftUI
import Testing
@testable import GroovyBox

/// 0.9.2: the master meter redraws on its own, and the BPM field's edit
/// model (docs/plans/2026-11-10-bpm-field-hang-092-plan.md).
@Suite("BPM control")
@MainActor
struct BPMControlTests {

    // MARK: - Meter isolation

    /// True when a meter write after evaluating `body` would make SwiftUI
    /// evaluate it again: the same observation SwiftUI tracks per body.
    private static func meterWriteInvalidates(_ meter: MeterUiState, body: () -> Void) -> Bool {
        let fired = Flag()
        withObservationTracking {
            body()
        } onChange: {
            fired.set()
        }
        meter.masterLeft.currentDb = -12
        meter.masterRight.peakHoldDb = -6
        return fired.value
    }

    private final class Flag: @unchecked Sendable {
        private(set) var value = false
        func set() { value = true }
    }

    private static func makeToolbar(_ engine: SequencerEngine) -> TransportToolbar {
        let recorder = LiveRecorder(
            tap: RecordingTap(), transport: LiveRecorderTests.FakeTransport(playing: false),
            presetName: { nil },
            settings: { LiveRecorderTests.settings(FileManager.default.temporaryDirectory) })
        return TransportToolbar(patternView: engine.patternView, engine: engine,
                                recorder: recorder, isPlaying: true, onPlayToggle: {},
                                masterVolume: .constant(0.8))
    }

    @Test("a meter update does not re-evaluate the toolbar")
    func toolbarIgnoresMeter() {
        let engine = SequencerEngine()
        let toolbar = Self.makeToolbar(engine)
        #expect(!Self.meterWriteInvalidates(engine.meterUiState) { _ = toolbar.body })
    }

    @Test("a meter update does not re-evaluate BPMControl")
    func bpmControlIgnoresMeter() {
        let engine = SequencerEngine()
        let control = BPMControl(bpm: Binding(get: { engine.patternView.bpm },
                                              set: { engine.setBPM($0) }))
        #expect(!Self.meterWriteInvalidates(engine.meterUiState) { _ = control.body })
    }

    @Test("a meter update re-evaluates the meter view (positive control)")
    func meterViewFollowsMeter() {
        let engine = SequencerEngine()
        let meter = MasterOutputMeter(meterUiState: engine.meterUiState)
        #expect(Self.meterWriteInvalidates(engine.meterUiState) { _ = meter.body })
    }

    // MARK: - Edit model

    @Test("begin opens the field with the current tempo as its text")
    func beginShowsValue() {
        var edit = BPMEdit()
        #expect(!edit.isEditing)
        edit.begin(bpm: 128.6)
        #expect(edit.isEditing)
        #expect(edit.text == "128")
    }

    @Test("begin while editing keeps the typed text (one field, never two)")
    func beginTwiceIsOneField() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("9")
        edit.begin(bpm: 120)
        #expect(edit.isEditing)
        #expect(edit.text == "9")
    }

    @Test("Return commits the typed tempo and closes the field")
    func commitTyped() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("125")
        #expect(edit.commit() == 125)
        #expect(!edit.isEditing)
    }

    @Test("the typed tempo is clamped to 40-300")
    func commitClamps() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("999")
        #expect(edit.commit() == 300)
        edit.begin(bpm: 120)
        edit.type("12")
        #expect(edit.commit() == 40)
        #expect(BPMEdit.clamp(39.9) == 40)
        #expect(BPMEdit.clamp(300.1) == 300)
        #expect(BPMEdit.clamp(133.5) == 133.5)
    }

    @Test("Escape closes the field and the focus loss that follows commits nothing")
    func cancelThenFocusLoss() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("90")
        edit.cancel()
        #expect(!edit.isEditing)
        #expect(edit.commit() == nil)
    }

    @Test("focus loss after Return commits nothing a second time")
    func commitOnce() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("140")
        #expect(edit.commit() == 140)
        #expect(edit.commit() == nil)
    }

    @Test("focus loss (Tab, clicking away) commits the typed tempo")
    func focusLossCommits() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("97")
        // The view calls commit() on focus loss, the same as Return.
        #expect(edit.commit() == 97)
    }

    @Test("closing without typing keeps a fractional tempo (no snap to the display)")
    func untouchedKeepsTempo() {
        var edit = BPMEdit()
        edit.begin(bpm: 121.7)
        #expect(edit.commit() == nil)
        #expect(!edit.isEditing)
    }

    @Test("empty text closes without changing the tempo")
    func emptyCloses() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("")
        #expect(edit.commit() == nil)
        #expect(!edit.isEditing)
    }

    @Test("typing keeps digits only, at most three")
    func typingFilter() {
        var edit = BPMEdit()
        edit.begin(bpm: 120)
        edit.type("1t2 5")
        #expect(edit.text == "125")
        edit.type("12345")
        #expect(edit.text == "123")
        edit.type("-7.5")
        #expect(edit.text == "75")
    }

    @Test("typing while closed does nothing")
    func typingClosed() {
        var edit = BPMEdit()
        edit.type("90")
        #expect(edit.text == "")
        #expect(edit.commit() == nil)
    }

    @Test("drag: up raises the tempo a third of a BPM per point, clamped")
    func dragMaths() {
        #expect(BPMEdit.dragged(from: 120, translationHeight: -30) == 130)
        #expect(BPMEdit.dragged(from: 120, translationHeight: 30) == 110)
        #expect(BPMEdit.dragged(from: 290, translationHeight: -300) == 300)
        #expect(BPMEdit.dragged(from: 50, translationHeight: 300) == 40)
    }

    // MARK: - Shortcuts while the field is edited

    @Test("Space and T are off while a text field is edited, on otherwise")
    func shortcutsGate() {
        #expect(TransportToolbar.playShortcut(isForwarding: true) == nil)
        #expect(TransportToolbar.tapShortcut(isForwarding: true) == nil)
        #expect(TransportToolbar.playShortcut(isForwarding: false) == KeyboardShortcut(.space, modifiers: []))
        #expect(TransportToolbar.tapShortcut(isForwarding: false) == KeyboardShortcut("t", modifiers: []))
    }

    @Test("an edited field (field editor first responder) sets the gate and keeps keys off the grid")
    func fieldEditorGates() {
        let fieldEditor = NSTextView()
        #expect(PatternCommands.shortcutsForwardToResponderChain(firstResponder: fieldEditor,
                                                                 modalSessionRunning: false,
                                                                 keyWindow: .regular))
        #expect(!KeyboardNavigation.gridHandlesKeys(firstResponder: fieldEditor))
        #expect(!PatternCommands.shortcutsForwardToResponderChain(firstResponder: NSView(),
                                                                  modalSessionRunning: false,
                                                                  keyWindow: .regular))
    }
}
