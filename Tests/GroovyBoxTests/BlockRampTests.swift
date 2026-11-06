import Testing
@testable import GroovyBox

@Suite("BlockRamp")
struct BlockRampTests {

    @Test("next() moves linearly from the current value to the target")
    func linear() {
        var r = BlockRamp(0)
        r.begin(target: 1, frames: 4)
        var values: [Float] = []
        for _ in 0..<4 { values.append(r.next()) }
        #expect(values == [0.25, 0.5, 0.75, 1])
    }

    @Test("land() sets current exactly on the target after drift")
    func landsExactly() {
        var r = BlockRamp(0.3)
        r.begin(target: 0.7, frames: 512)
        for _ in 0..<512 { _ = r.next() }
        r.land()
        #expect(r.current == 0.7)
        // A further block with the same target holds the value.
        r.begin(target: 0.7, frames: 512)
        #expect(r.next() == 0.7)
    }

    @Test("a zero-length block is safe and lands on the target")
    func zeroLength() {
        var r = BlockRamp(0.2)
        r.begin(target: 0.9, frames: 0)
        #expect(r.current.isFinite)
        // The step is finite and does not overshoot (A16: dividing by
        // Float(frames) makes it infinite, and next() leaves the range).
        let v = r.next()
        #expect(v.isFinite && v <= 0.9 + 1e-6, "next() \(v)")
        r.land()
        #expect(r.current == 0.9)
    }

    @Test("snap(to:) jumps without ramping")
    func snaps() {
        var r = BlockRamp(0.1)
        r.begin(target: 0.5, frames: 8)
        r.snap(to: 0.8)
        #expect(r.current == 0.8)
        #expect(r.next() == 0.8)
    }

    @Test("beginBlock ramps while modulated and one block after, snaps otherwise")
    func beginBlockTrailingGlide() {
        var r = BlockRamp()
        // Unprimed: the first block snaps even when modulated.
        let first = r.beginBlock(target: 0.6, modulated: true, frames: 4)
        #expect(first)
        #expect(r.next() == 0.6)
        r.land()
        // Modulated block ramps toward the new target.
        let up = r.beginBlock(target: 1.0, modulated: true, frames: 4)
        #expect(up)
        #expect(abs(r.next() - 0.7) < 1e-6)
        for _ in 0..<3 { _ = r.next() }
        r.land()
        // Offset gone: one trailing block glides back to the base.
        let trailing = r.beginBlock(target: 0.5, modulated: false, frames: 4)
        #expect(trailing)
        #expect(abs(r.next() - 0.875) < 1e-6)
        for _ in 0..<3 { _ = r.next() }
        r.land()
        // Settled: no ramp, current snaps onto the target.
        let settled = r.beginBlock(target: 0.4, modulated: false, frames: 4)
        #expect(!settled)
        #expect(r.current == 0.4)
    }

    @Test("reset() unprimes: the next block snaps to its target")
    func resetSnaps() {
        var r = BlockRamp()
        _ = r.beginBlock(target: 0.2, modulated: true, frames: 4)
        r.land()
        r.reset()
        let afterReset = r.beginBlock(target: 0.9, modulated: true, frames: 4)
        #expect(afterReset)
        #expect(r.next() == 0.9)
    }
}
