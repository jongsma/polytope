import Testing
@testable import GroovyBox

@Suite("Tap Tempo Tests")
struct TapTempoTests {

    @Test("Single tap returns nil (need at least one interval)")
    func singleTapReturnsNil() {
        var t = TapTempoTracker()
        #expect(t.tap(at: 0) == nil)
    }

    @Test("Two taps 0.5s apart yields 120 BPM")
    func twoTapsHalfSecond() {
        var t = TapTempoTracker()
        _ = t.tap(at: 0)
        let bpm = t.tap(at: 0.5)
        #expect(bpm != nil)
        #expect(abs(bpm! - 120.0) < 0.001)
    }

    @Test("Four evenly-spaced taps at 100 BPM converge to 100")
    func fourTapsAtHundred() {
        var t = TapTempoTracker()
        let interval = 60.0 / 100.0
        _ = t.tap(at: 0)
        _ = t.tap(at: interval)
        _ = t.tap(at: interval * 2)
        let bpm = t.tap(at: interval * 3)!
        #expect(abs(bpm - 100.0) < 0.001)
    }

    @Test("Buffer caps at maxTaps so old jittery taps stop dragging the average")
    func bufferCaps() {
        var t = TapTempoTracker()
        // 5 taps at exactly 120 BPM (0.5s spacing). After 4 the buffer is
        // full; the 5th should still report 120 BPM, with the oldest tap
        // dropped.
        for i in 0..<5 {
            _ = t.tap(at: Double(i) * 0.5)
        }
        #expect(t.taps.count == t.maxTaps)
        let bpm = t.tap(at: 5.0 * 0.5)!
        #expect(abs(bpm - 120.0) < 0.001)
    }

    @Test("Gap longer than resetAfter clears history")
    func resetAfterGap() {
        var t = TapTempoTracker()
        _ = t.tap(at: 0)
        _ = t.tap(at: 0.5)        // 120 BPM
        // Big gap -- next tap is "the first of a new sequence", so it
        // returns nil (only one tap remembered after the reset).
        let bpm = t.tap(at: 10.0)
        #expect(bpm == nil)
        #expect(t.taps == [10.0])
    }

    @Test("BPM is clamped to the upper bound")
    func clampsUpper() {
        var t = TapTempoTracker()
        // Two taps 1ms apart would imply 60_000 BPM; expect upper clamp.
        _ = t.tap(at: 0)
        let fast = t.tap(at: 0.001)!
        #expect(fast == 300.0)
    }

    @Test("Tap exactly at the lower BPM bound is honoured")
    func lowerBoundBoundary() {
        var t = TapTempoTracker()
        // 1.5s gap = 40 BPM exactly, just inside resetAfter (2.0s) so the
        // tap is still part of the active sequence rather than starting a
        // new one. (Slower-than-40 tapping is intentionally swallowed by
        // the reset window -- the lower clamp is effectively unreachable
        // from real human tapping, which is fine.)
        _ = t.tap(at: 0)
        let bpm = t.tap(at: 1.5)!
        #expect(abs(bpm - 40.0) < 0.001)
    }

    @Test("reset() clears all taps")
    func resetClears() {
        var t = TapTempoTracker()
        _ = t.tap(at: 0)
        _ = t.tap(at: 0.5)
        t.reset()
        #expect(t.taps.isEmpty)
        #expect(t.tap(at: 1.0) == nil)
    }
}
