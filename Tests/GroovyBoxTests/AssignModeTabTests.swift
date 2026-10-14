import Testing
@testable import GroovyBox

@Suite("Assign mode keeps the editor tab")
struct AssignModeTabTests {

    @Test("the Sound and FX tabs stay open when assign mode starts", arguments: EditorTab.allCases)
    func targetTabsStay(tab: EditorTab) {
        #expect(EditorTab.onAssignStart(current: tab, showingPitch: false, showingAlgorithm: false) == tab)
    }

    @Test("the pitch editor and algorithm view give way to Sound", arguments: EditorTab.allCases)
    func overlaysGiveWayToSound(tab: EditorTab) {
        #expect(EditorTab.onAssignStart(current: tab, showingPitch: true, showingAlgorithm: false) == .sound)
        #expect(EditorTab.onAssignStart(current: tab, showingPitch: false, showingAlgorithm: true) == .sound)
    }
}
