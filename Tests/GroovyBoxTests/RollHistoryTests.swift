import Testing
import Foundation
@testable import GroovyBox

@Suite("RollHistory")
struct RollHistoryTests {
    private func snap(_ offset: Int) -> PatternSnapshot {
        PatternSnapshot(mode: .manual, offset: offset, steps: [true], manualSteps: [true])
    }

    @Test("pop returns the most recent push first")
    func lifo() {
        let h = RollHistory()
        h.pushSound(["a": 1], track: "kick")
        h.pushSound(["a": 2], track: "kick")
        #expect(h.popSound(track: "kick") == ["a": 2])
        #expect(h.popSound(track: "kick") == ["a": 1])
        #expect(h.popSound(track: "kick") == nil)
    }

    @Test("tracks and sections are independent")
    func independent() {
        let h = RollHistory()
        h.pushSound(["a": 1], track: "kick")
        h.pushPattern(snap(3), track: "kick", pattern: 0)
        #expect(h.canPopSound(track: "snare") == false)
        #expect(h.canPopPattern(track: "snare", pattern: 0) == false)
        #expect(h.popPattern(track: "kick", pattern: 0) == snap(3))
        #expect(h.canPopSound(track: "kick"))
    }

    @Test("capacity 16 drops the oldest entries")
    func capacity() {
        let h = RollHistory()
        for i in 0..<20 { h.pushPattern(snap(i), track: "kick", pattern: 0) }
        var popped: [Int] = []
        while let s = h.popPattern(track: "kick", pattern: 0) { popped.append(s.offset) }
        #expect(RollHistory.capacity == 16)
        #expect(popped == Array((4..<20).reversed()))
    }

    @Test("clearSound leaves pattern history; clearAll clears everything")
    func clearing() {
        let h = RollHistory()
        h.pushSound(["a": 1], track: "kick")
        h.pushPattern(snap(1), track: "kick", pattern: 0)
        h.pushSound(["a": 1], track: "snare")
        h.clearSound(track: "kick")
        #expect(h.canPopSound(track: "kick") == false)
        #expect(h.canPopPattern(track: "kick", pattern: 0))
        #expect(h.canPopSound(track: "snare"))
        h.clearAll()
        #expect(h.canPopPattern(track: "kick", pattern: 0) == false)
        #expect(h.canPopSound(track: "snare") == false)
    }

    @Test("pattern revision bumps on push and pop, per track")
    func patternRevision() {
        let h = RollHistory()
        let k0 = h.patternRevision(track: "kick")
        h.pushPattern(snap(1), track: "kick", pattern: 0)
        let k1 = h.patternRevision(track: "kick")
        #expect(k1 != k0)
        _ = h.popPattern(track: "kick", pattern: 0)
        #expect(h.patternRevision(track: "kick") != k1)
        #expect(h.patternRevision(track: "snare") == h.patternRevision(track: "snare"))
        let s0 = h.patternRevision(track: "snare")
        h.pushPattern(snap(2), track: "kick", pattern: 0)
        #expect(h.patternRevision(track: "snare") == s0)
    }
}
