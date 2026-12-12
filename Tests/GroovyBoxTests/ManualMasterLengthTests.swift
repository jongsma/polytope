import Testing
import Foundation
@testable import GroovyBox

/// The master length is the longest track's LENGTH (`SequencerPattern.masterLength`);
/// RESET AT MASTER plays no part, and there is no separate setting.
@Suite("Manual Master Length")
struct ManualMasterLengthTests {

    /// A sentence that says what the master length is must not tie it to
    /// RESET AT MASTER ("the longest track that resets at the master").
    /// Export's Full cycle may still say reset tracks do not lengthen it.
    @Test func noPageStatesTheResetAtMasterRule() {
        for page in ManualBook.pages {
            let sentences = page.plainText.lowercased()
                .components(separatedBy: CharacterSet(charactersIn: ".:\n"))
            for sentence in sentences {
                let aboutMaster = sentence.contains("master length")
                    || sentence.contains("longest track")
                let tiedToReset = sentence.contains("resets at the master")
                    || sentence.contains("reset at the master")
                #expect(!(aboutMaster && tiedToReset), "\(page.id): \(sentence)")
            }
        }
        // The old Patterns-page wording ran over a colon into the next clause.
        let patterns = ManualPage.patterns.plainText.lowercased()
        #expect(!patterns.contains("longest track that resets"))
    }

    @Test func searchFindsTrackPageForMasterLength() {
        let ids = ManualSearch.results(for: "master length", in: ManualBook.pages).map(\.id)
        #expect(ids.contains(ManualPage.track.id))
    }

    @Test func trackPageHasMasterLengthSection() {
        let headings = ManualPage.track.blocks.compactMap { block -> String? in
            if case .heading(_, let text, _) = block { return text }
            return nil
        }
        #expect(headings.contains("Master length"))
    }
}
