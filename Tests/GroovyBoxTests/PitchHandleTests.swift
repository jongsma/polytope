import Testing
@testable import GroovyBox

/// Addendum 2 (0.9.1): the pitch window marks a note in another octave.
@Suite struct PitchHandleTests {
    @Test func mapsEveryNoteAcrossC1ToB3ForEachShownOctave() {
        let letters = ["C", "D", "E", "F", "G", "A", "B"]
        for shown in 1...3 {
            for name in Const.bassNoteNames {
                let handle = PitchHandle.place(noteName: name, shownOctave: shown)
                let octave = Int(String(name.last!))!
                #expect(handle.letterIndex == letters.firstIndex(of: String(name.first!)), "\(name)")
                let expected: PitchHandle.Relation =
                    octave == shown ? .same : (octave > shown ? .above : .below)
                #expect(handle.relation == expected, "\(name) shown \(shown)")
                #expect(handle.octaveDistance == abs(octave - shown), "\(name) shown \(shown)")
            }
        }
    }

    @Test func c3AndC2ShareARowButNotARelation() {
        let c2 = PitchHandle.place(noteName: "C2", shownOctave: 2)
        let c3 = PitchHandle.place(noteName: "C3", shownOctave: 2)
        let c1 = PitchHandle.place(noteName: "C1", shownOctave: 2)
        #expect(c2.letterIndex == c3.letterIndex && c3.letterIndex == c1.letterIndex)
        #expect(c2.relation == .same && c2.relation.symbolName == nil)
        #expect(c3.relation == .above && c3.relation.symbolName != nil)
        #expect(c1.relation == .below && c1.relation.symbolName != nil)
    }

    @Test func accessibilityLabelSaysTheOctaveRelation() {
        #expect(PitchHandle.accessibilityLabel(noteName: "C2", shownOctave: 2) == "C2")
        #expect(PitchHandle.accessibilityLabel(noteName: "C3", shownOctave: 2) == "C3, one octave above")
        #expect(PitchHandle.accessibilityLabel(noteName: "A1", shownOctave: 2) == "A1, one octave below")
        #expect(PitchHandle.accessibilityLabel(noteName: "B3", shownOctave: 1) == "B3, two octaves above")
    }

    @Test func sharpsAndUnparseableNamesAreSafe() {
        let sharp = PitchHandle.place(noteName: "F#3", shownOctave: 2)
        #expect(sharp.letterIndex == 3 && sharp.relation == .above)
        let flat = PitchHandle.place(noteName: "Bb1", shownOctave: 2)
        #expect(flat.letterIndex == 6 && flat.relation == .below)
        let bare = PitchHandle.place(noteName: "E", shownOctave: 2)
        #expect(bare.letterIndex == 2 && bare.relation == .same)
    }
}

/// A damaged or crafted .groovy file must not crash the pitch window.
@Suite struct PitchHandleHostileNameTests {
    @Test(arguments: [
        "C\(Int.min)", "C\(Int.max)", "C-9223372036854775808", "C99999999999999999999",
        "", "C", "x", "?#", "##", "C2.5", "C 2", "C11", "C-2", "\u{0}",
    ])
    func hostileNamesAreSafe(name: String) {
        for shown in [1, 2, 3, Int.min, Int.max] {
            let handle = PitchHandle.place(noteName: name, shownOctave: shown)
            #expect((0..<7).contains(handle.letterIndex))
            #expect(handle.relation == .same && handle.octaveDistance == 0)
            _ = PitchHandle.accessibilityLabel(noteName: name, shownOctave: shown)
        }
    }

    @Test func edgeOfTheAcceptedRangeStillMaps() {
        #expect(PitchHandle.place(noteName: "C10", shownOctave: 1).relation == .above)
        #expect(PitchHandle.place(noteName: "C-1", shownOctave: 1).octaveDistance == 2)
    }
}
