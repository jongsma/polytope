import Testing
@testable import GroovyBox

@Suite("Scanned Engine Tests")
struct ScannedTests {

    let engine = ScannedEngine()

    @Test("Scanned has 13 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 13)
        #expect(engine.paramRanges.count == 13)
    }

    @Test("Scanned renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("All 8 shapes render without crashing")
    func allShapes() {
        for shape in 0...7 {
            var params = engine.defaultParams
            params["sc_shape"] = Double(shape)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Shape \(shape) wrong count")
        }
    }

    @Test("Stiffness affects timbre")
    func stiffnessEffect() {
        var soft = engine.defaultParams
        soft["sc_stiffness"] = 0.05
        let softOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: soft, seed: SeededRenderTests.testSeed)

        var hard = engine.defaultParams
        hard["sc_stiffness"] = 0.9
        let hardOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: hard, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(softOut.count, hardOut.count) {
            diff += abs(softOut[i] - hardOut[i])
        }
        #expect(diff > 0.5, "Different stiffness should produce different timbres")
    }

    @Test("Extreme parameters don't blow up")
    func stabilityAtExtremes() {
        for shape in 0...7 {
            var params = engine.defaultParams
            params["sc_shape"] = Double(shape)
            params["sc_stiffness"] = 1.0
            params["sc_sim_speed"] = 4.0
            params["sc_strike"] = 1.0
            params["sc_nonlin"] = 1.0
            let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            let peak = output.map { abs($0) }.max() ?? 0
            let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
            #expect(!hasNaN, "Shape \(shape) produced NaN/Inf at extreme params")
            #expect(peak <= 1.0, "Shape \(shape) peak \(peak) exceeds 1.0")
        }
    }

    @Test("Different shapes produce different output")
    func shapesDiffer() {
        var params0 = engine.defaultParams
        params0["sc_shape"] = 0
        let pluck = engine.render(sampleCount: 22050, sampleRate: 44100, params: params0, seed: SeededRenderTests.testSeed)

        var params2 = engine.defaultParams
        params2["sc_shape"] = 2
        let noise = engine.render(sampleCount: 22050, sampleRate: 44100, params: params2, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(pluck.count, noise.count) {
            diff += abs(pluck[i] - noise[i])
        }
        #expect(diff > 1.0, "Pluck and Noise shapes should differ")
    }
}
