import Testing
@testable import GroovyBox

@Suite("VOSIM Engine Tests")
struct VosimTests {

    let engine = VosimEngine()

    @Test("VOSIM has 12 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 12)
        #expect(engine.paramRanges.count == 12)
    }

    @Test("VOSIM renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("Different formants produce different output")
    func formantEffect() {
        var params1 = engine.defaultParams
        params1["vo_formant1"] = 400
        let low = engine.render(sampleCount: 22050, sampleRate: 44100, params: params1, seed: SeededRenderTests.testSeed)

        var params2 = engine.defaultParams
        params2["vo_formant1"] = 3000
        let high = engine.render(sampleCount: 22050, sampleRate: 44100, params: params2, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(low.count, high.count) {
            diff += abs(low[i] - high[i])
        }
        #expect(diff > 1.0, "Different formants should produce different output")
    }

    @Test("Pulse count produces different output")
    func pulseCount() {
        var params1 = engine.defaultParams
        params1["vo_pulses"] = 1
        let sparse = engine.render(sampleCount: 22050, sampleRate: 44100, params: params1, seed: SeededRenderTests.testSeed)

        var params16 = engine.defaultParams
        params16["vo_pulses"] = 16
        let dense = engine.render(sampleCount: 22050, sampleRate: 44100, params: params16, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(sparse.count, dense.count) {
            diff += abs(sparse[i] - dense[i])
        }
        #expect(diff > 1.0, "Different pulse counts should produce different output")
    }
}
