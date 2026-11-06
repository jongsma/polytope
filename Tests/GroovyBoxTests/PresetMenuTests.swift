import Testing
import AppKit
import Foundation
@testable import GroovyBox

@Suite("Preset menu")
@MainActor
struct PresetMenuTests {
    @Test("the label falls back to PRESETS")
    func labelFallsBackToPresets() {
        #expect(PresetMenuText.label(presetName: nil) == "PRESETS")
        #expect(PresetMenuText.label(presetName: "") == "PRESETS")
        #expect(PresetMenuText.label(presetName: "  ") == "PRESETS")
        #expect(PresetMenuText.label(presetName: " Groove ") == "Groove")
        #expect(PresetMenuText.tooltip == "Load, save and manage pattern presets")
        #expect(PresetMenuText.accessibilityLabel == "Pattern presets")
    }

    @Test("the load alert's copy and buttons")
    func loadAlertCopy() {
        let alert = NewPatternAlert.makeLoad(presetName: "Old", loading: "Starter: Breakbeat")
        #expect(alert.messageText == "Load \"Starter: Breakbeat\"?")
        #expect(alert.informativeText
                == "This replaces the steps, sounds, FX, LFOs, envelopes, mixer and master bus. Save first to keep \"Old\".")
        #expect(alert.informativeText.hasSuffix("Save first to keep \"Old\"."))
        #expect(alert.alertStyle == .warning)
        #expect(alert.buttons.map(\.title) == ["Cancel", "Load"])
        #expect(alert.buttons[1].hasDestructiveAction)
        #expect(!alert.buttons[0].hasDestructiveAction)
        #expect(alert.buttons[0].keyEquivalent == "\r")
        let unnamed = NewPatternAlert.makeLoad(presetName: nil, loading: "Init")
        #expect(unnamed.informativeText.hasSuffix("Save first to keep this pattern."))
    }

    @Test("the New Pattern alert is unchanged")
    func newPatternAlertUnchanged() {
        let alert = NewPatternAlert.make(presetName: nil)
        #expect(alert.messageText == "Start a new pattern?")
        #expect(alert.buttons.map(\.title) == ["Cancel", "New Pattern"])
        #expect(alert.buttons[1].hasDestructiveAction)
        #expect(alert.buttons[0].keyEquivalent == "\r")
    }

    @Test("a save request is a token: each request is taken once, even with no observer")
    func saveRequestIsAToken() {
        let browser = PresetBrowser()
        #expect(!browser.consumeSaveRequest())
        // Requested while no ContentView observed (main window closed):
        // the window that opens later still takes it.
        browser.requestSave()
        let first = browser.saveRequest
        #expect(browser.consumeSaveRequest())
        #expect(!browser.consumeSaveRequest())
        // A second request with no dismissal in between is still a change.
        browser.requestSave()
        #expect(browser.saveRequest != first)
        #expect(browser.consumeSaveRequest())
        // Requests made while the sheet was open are dropped on close.
        browser.requestSave()
        browser.beginRename(UserPreset(url: URL(fileURLWithPath: "/tmp/N.groovy"), name: "N", artist: nil))
        browser.discardRequests()
        #expect(!browser.consumeSaveRequest())
        #expect(browser.renaming == nil)
    }

    @Test("the delete alert's copy and buttons")
    func deleteAlertCopy() {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("Night.groovy")
        let alert = PresetBrowser.shared.confirmDelete(UserPreset(url: tmp, name: "Night", artist: nil))
        #expect(alert.messageText == "Delete \"Night\"?")
        #expect(alert.informativeText == "This moves the preset to the Trash.")
        #expect(alert.buttons.map(\.title) == ["Cancel", "Delete"])
        #expect(alert.buttons[1].hasDestructiveAction)
        #expect(alert.buttons[0].keyEquivalent == "\r")
    }

    @Test("a blank name cannot be saved")
    func canSaveRejectsBlank() {
        #expect(!PresetNameSheetText.canSave(name: ""))
        #expect(!PresetNameSheetText.canSave(name: "  "))
        #expect(PresetNameSheetText.canSave(name: "A"))
        #expect(PresetNameSheetText.replaceTitle("Kick") == "Replace existing preset \"Kick\"?")
    }

    @Test("an unchanged pattern loads without asking")
    func chooseLoadsWithoutAskingWhenUnchanged() {
        let engine = SequencerEngine()
        engine.markPresetBaseline()
        #expect(!engine.hasUnsavedChanges)
        PresetBrowser.shared.choose(.factory("breakbeat"), engine: engine)
        #expect(engine.patternView.presetName == "Starter: Breakbeat")
        #expect(!engine.hasUnsavedChanges)
        #expect(PresetBrowser.shared.failure == nil)
    }

    @Test("Rename and Begin Rename set the sheet state")
    func beginRenameSetsState() {
        let browser = PresetBrowser.shared
        let entry = UserPreset(url: URL(fileURLWithPath: "/tmp/X.groovy"), name: "X", artist: "KJ")
        browser.beginRename(entry)
        #expect(browser.renaming == entry)
        browser.renaming = nil
    }
}
