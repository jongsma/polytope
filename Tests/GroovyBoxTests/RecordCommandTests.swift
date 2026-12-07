import Testing
@testable import GroovyBox

/// The Record menu item and button (live recording plan, Task 5).
@Suite("Record command")
@MainActor
struct RecordCommandTests {
    @Test("Record is enabled only when ready and no text field or panel is key")
    func recordEnabled() {
        #expect(FileCommands.recordEnabled(isReady: true, isForwarding: false))
        #expect(!FileCommands.recordEnabled(isReady: true, isForwarding: true))
        #expect(!FileCommands.recordEnabled(isReady: false, isForwarding: false))
        #expect(!FileCommands.recordEnabled(isReady: false, isForwarding: true))
    }

    @Test("Record cannot start a take while Play is off (empty song), but can end one")
    func recordNeedsPlay() {
        #expect(!FileCommands.recordEnabled(isReady: true, isForwarding: false, canPlay: false, isRecording: false))
        #expect(FileCommands.recordEnabled(isReady: true, isForwarding: false, canPlay: false, isRecording: true))
        #expect(FileCommands.recordEnabled(isReady: true, isForwarding: false, canPlay: true, isRecording: false))
    }

    @Test("the menu item's title follows the take")
    func recordTitle() {
        #expect(FileCommands.recordTitle(isRecording: false) == "Record")
        #expect(FileCommands.recordTitle(isRecording: true) == "Stop Recording")
    }

    @Test("the button's accessibility label")
    func accessibilityLabel() {
        #expect(RecordButton.accessibilityLabel(isRecording: false, elapsed: 0) == "Record")
        #expect(RecordButton.accessibilityLabel(isRecording: true, elapsed: 61) == "Stop recording, 1:01")
    }
}
