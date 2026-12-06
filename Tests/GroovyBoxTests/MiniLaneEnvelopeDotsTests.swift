import Testing
@testable import GroovyBox

/// The mini step lane's envelope dots (batch feedback 2, Task 5).
@Suite("Mini step lane envelope dots")
@MainActor
struct MiniLaneEnvelopeDotsTests {
    @Test("dots mark exactly the selected hits")
    func dotsMarkExactlySelectedHits() {
        let kick = EnvelopeRig.index("kick")
        let envs = (0..<4).map { _ in TriggerEnvelope() }
        envs[0].selectedHits = [EnvelopeHit(track: kick, step: 0), EnvelopeHit(track: kick, step: 4)]
        envs[0].source = .selectedHits
        envs[2].selectedHits = [EnvelopeHit(track: kick, step: 4)]
        envs[2].source = .selectedHits
        envs[1].selectedHits = [EnvelopeHit(track: kick, step: 8)]
        envs[1].source = .track(kick)
        let hits: Set<Int> = [0, 4, 8, 12]
        var dots: [Int: [Int]] = [:]
        for s in 0..<16 {
            let d = MiniLaneEnvelopeDots.envelopes(track: kick, step: s, pattern: 0, envelopes: envs, isHit: hits.contains(s))
            if !d.isEmpty { dots[s] = d }
        }
        #expect(dots == [0: [0], 4: [0, 2]])
        #expect(MiniLaneEnvelopeDots.envelopes(track: kick, step: 0, pattern: 0, envelopes: envs, isHit: false) == [])
        #expect(MiniLaneEnvelopeDots.tooltip([0, 2]) == "ENV 1, ENV 3")
    }
}
