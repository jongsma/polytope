import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The `crosscheck` family (post-migration clean-up A, ruling 8): the
/// `CrossCheckRenders` C++ renders, checked by the debug suite against
/// their stored fixtures, and replayed by the release suite
/// (`ReleaseFidelityTests.releaseReplaysDebugFixtures`).
@Suite("Cross-check fixtures")
struct CrossCheckFixtureTests {
    @Test("the cross-check renders match their stored fixtures")
    func crossCheckFixtures() throws {
        let input = CrossCheckRenders.input()
        let renders = CrossCheckRenders.all()
        #expect(renders.count == 8)
        for c in renders {
            #expect(c.l.contains { $0 != 0 } && c.r.contains { $0 != 0 }, "\(c.key) audible")
            Fixture.expect("crosscheck", c.key, l: c.l, r: c.r, made: c.made, input: input)
        }
    }

    @Test("crosscheck fixtures: a -100 dB change fails, a -130 dB one passes elsewhere")
    func crossCheckPerturbationProof() throws {
        guard !Fixture.recording else { return }
        let c = try #require(CrossCheckRenders.all().first { $0.key == "reverb-plate" })
        FixtureProof.perturbation("crosscheck", c.key, l: c.l, r: c.r, made: c.made)
    }

    @Test("crosscheck fixtures: one changed sample outside the capture fails here")
    func crossCheckSingleSampleProof() throws {
        guard !Fixture.recording else { return }
        let c = try #require(CrossCheckRenders.all().first { $0.key == "reverb-plate" })
        FixtureProof.singleSample("crosscheck", c.key, l: c.l, r: c.r, made: c.made)
    }
}
