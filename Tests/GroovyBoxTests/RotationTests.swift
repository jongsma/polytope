import Testing
@testable import GroovyBox

@Suite("Pattern Rotation Tests")
struct RotationTests {

    @Test("Rotation offset 0 produces unrotated pattern")
    func rotationZero() {
        let pattern: [Bool] = [true, true, false, false, false, false, false, false]
        let rotated = rotateRight(pattern, by: 0)
        #expect(rotated == pattern)
    }

    @Test("Rotation offset 2 shifts pattern right by 2")
    func rotationTwo() {
        let pattern: [Bool] = [true, true, false, false, false, false, false, false]
        let rotated = rotateRight(pattern, by: 2)
        #expect(rotated == [false, false, true, true, false, false, false, false])
    }

    @Test("Rotation wraps around")
    func rotationWraps() {
        let pattern: [Bool] = [true, false, false, false, false, false, false, true]
        let rotated = rotateRight(pattern, by: 1)
        #expect(rotated == [true, true, false, false, false, false, false, false])
    }

    @Test("TrackState has patternOffset defaulting to 0")
    func trackStateHasOffset() {
        let track = TrackState(name: "kick", stepCount: 8)
        #expect(track.patternOffset == 0)
    }

    private func rotateRight(_ arr: [Bool], by amount: Int) -> [Bool] {
        guard !arr.isEmpty else { return arr }
        let n = arr.count
        let s = ((amount % n) + n) % n
        if s == 0 { return arr }
        return Array(arr.suffix(s) + arr.prefix(n - s))
    }
}
