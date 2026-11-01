import Testing
@testable import GroovyBox

@Suite("Assign mode keeps the editor tab")
struct AssignModeTabTests {

    @Test("the Sound and FX tabs stay open when assign mode starts", arguments: EditorTab.trailingTabs)
    func targetTabsStay(tab: EditorTab) {
        #expect(EditorTab.onAssignStart(current: tab, showingPitch: false, showingAlgorithm: false) == tab)
    }

    @Test("the pitch editor and algorithm view give way to Sound", arguments: EditorTab.allCases)
    func overlaysGiveWayToSound(tab: EditorTab) {
        #expect(EditorTab.onAssignStart(current: tab, showingPitch: true, showingAlgorithm: false) == .sound)
        #expect(EditorTab.onAssignStart(current: tab, showingPitch: false, showingAlgorithm: true) == .sound)
    }

    @Test("TRACK is the first tab; SOUND and FX follow RHYTHM")
    func trackTabFirst() {
        #expect(EditorTab.allCases.first == .track)
        #expect(EditorTab.trailingTabs == [.sound, .fx])
        #expect(EditorTab.allCases.map(\.rawValue) == ["TRACK", "SOUND", "FX"])
    }

    @Test("the TRACK tab holds no targets, so assign mode leaves it for Sound")
    func assignLeavesTrackTab() {
        #expect(EditorTab.onAssignStart(current: .track, showingPitch: false, showingAlgorithm: false) == .sound)
    }
}
