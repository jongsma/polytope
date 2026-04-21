import Testing
@testable import GroovyBox

@Suite("MeterState Tests")
struct MeterStateTests {

    @Test("MeterState count is 8 (6 tracks + master L/R)")
    func count() {
        let state = MeterState()
        #expect(state.count == 8)
    }

    @Test("MeterState track indices cover 0..<6")
    func trackIndices() {
        #expect(MeterState.kickIndex == 0)
        #expect(MeterState.snareIndex == 1)
        #expect(MeterState.hihatIndex == 2)
        #expect(MeterState.openhatIndex == 3)
        #expect(MeterState.clapIndex == 4)
        #expect(MeterState.bassIndex == 5)
    }

    @Test("MeterState master indices are 6 (L) and 7 (R)")
    func masterIndices() {
        #expect(MeterState.masterLeftIndex == 6)
        #expect(MeterState.masterRightIndex == 7)
    }

    @Test("writePeak + readPeak roundtrip")
    func roundtrip() {
        let state = MeterState()
        state.writePeak(index: 0, value: 0.5)
        state.writePeak(index: 7, value: 0.25)
        #expect(state.readPeak(index: 0) == 0.5)
        #expect(state.readPeak(index: 7) == 0.25)
    }

    @Test("resetAll zeroes every slot")
    func resetAll() {
        let state = MeterState()
        for i in 0..<state.count {
            state.writePeak(index: i, value: Float(i + 1))
        }
        state.resetAll()
        for i in 0..<state.count {
            #expect(state.readPeak(index: i) == 0)
        }
    }

    @Test("Initial values are zero")
    func initialZero() {
        let state = MeterState()
        for i in 0..<state.count {
            #expect(state.readPeak(index: i) == 0)
        }
    }
}
