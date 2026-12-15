import Testing
@testable import GroovyBox

/// The ENGINE menu groups engines into a Drums and a Pitched section
/// (menu-item icons stopped showing, so the split is carried by headers).
struct EngineMenuLayoutTests {
    private let sections = EngineMenuLayout.sections(SynthEngines.all)

    private func names(_ section: EngineMenuLayout.MenuSection) -> [String] {
        section.ungrouped.map(\.name) + section.groups.flatMap { $0.members.map(\.name) }
    }

    @Test("Drums comes first, then Pitched")
    func sectionOrder() {
        #expect(sections.map(\.title) == ["Drums", "Pitched"])
    }

    @Test("every registered engine appears exactly once")
    func everyEngineOnce() {
        let listed = sections.flatMap(names)
        #expect(listed.count == SynthEngines.all.count)
        #expect(Set(listed) == Set(SynthEngines.all.map(\.name)))
    }

    @Test("each section holds only engines of its kind")
    func sectionsMatchTonality() {
        let tonal = Dictionary(uniqueKeysWithValues: SynthEngines.all.map { ($0.name, $0.isTonal) })
        for section in sections {
            let wantTonal = section.title == EngineMenuLayout.pitchedTitle
            for name in names(section) {
                #expect(tonal[name] == wantTonal, "\(name) is in \(section.title)")
            }
        }
    }

    @Test("FM stays a submenu, under Pitched")
    func fmSubmenu() throws {
        let pitched = try #require(sections.first { $0.title == EngineMenuLayout.pitchedTitle })
        let fm = try #require(pitched.groups.first { $0.name == "FM" })
        #expect(fm.members.map(\.name).sorted() == ["FM2Op", "FM4Op"])
        #expect(!pitched.ungrouped.contains { $0.group != nil })
    }
}
