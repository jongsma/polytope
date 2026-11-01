import Testing
@testable import GroovyBox

@Suite("Choke chip text")
struct ChokeChipTests {

    @Test("the chip is labelled with its group, a track with no group has no label")
    func accessibilityLabel() {
        #expect(ChokeChipText.accessibilityLabel(group: 1) == "Choke group 1")
        #expect(ChokeChipText.accessibilityLabel(group: 3) == "Choke group 3")
        #expect(ChokeChipText.accessibilityLabel(group: 0) == nil)
    }

    @Test("the CHOKE pulldown offers None, 1, 2 and 3")
    func menuTitle() {
        #expect(ChokeChipText.menuTitle(group: 0) == "None")
        #expect(ChokeChipText.menuTitle(group: 1) == "1")
        #expect(ChokeChipText.menuTitle(group: 3) == "3")
        #expect((0...ChokeGroups.count).map { ChokeChipText.menuTitle(group: $0) }
                == ["None", "1", "2", "3"])
    }

    @Test("each group has its own fixed chip colour")
    func colours() {
        let hexes = (1...ChokeGroups.count).compactMap { ChokeChipPalette.hex(group: $0) }
        #expect(hexes.count == ChokeGroups.count)
        #expect(Set(hexes).count == ChokeGroups.count)
        #expect(hexes.allSatisfy { TrackPalette.isValidHex($0) })
        #expect(ChokeChipPalette.hex(group: 0) == nil)
    }
}
