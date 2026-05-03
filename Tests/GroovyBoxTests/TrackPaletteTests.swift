import Testing
@testable import GroovyBox

@Suite("Track Palette Tests")
struct TrackPaletteTests {

    @Test("isValidHex accepts canonical and lenient forms, rejects garbage")
    func isValidHexAcceptsAndRejects() {
        #expect(TrackPalette.isValidHex("#FF6B35") == true)
        #expect(TrackPalette.isValidHex("FF6B35") == true)
        #expect(TrackPalette.isValidHex("#ff6b35") == true)
        #expect(TrackPalette.isValidHex("not-a-hex") == false)
        #expect(TrackPalette.isValidHex("#GGGGGG") == false)
        #expect(TrackPalette.isValidHex("#FF6B35EXTRA") == false)
        #expect(TrackPalette.isValidHex("#FF6") == false)
        #expect(TrackPalette.isValidHex("") == false)
    }

    @Test("Palette has exactly 12 entries with valid hex values")
    func paletteShape() {
        #expect(TrackPalette.entries.count == 12)
        for entry in TrackPalette.entries {
            #expect(TrackPalette.isValidHex(entry.hex),
                    "Entry \(entry.label) has invalid hex \(entry.hex)")
        }
    }
}
