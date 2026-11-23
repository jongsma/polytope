import Testing
@testable import GroovyBox

@Suite("Stochastic Engine Tests")
struct StochasticTests {

    let engine = StochasticEngine()

    @Test("Stochastic has 13 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 13)
        #expect(engine.paramRanges.count == 13)
    }

    @Test("Stochastic renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("All 4 distributions render without crashing")
    func allDistributions() {
        for dist in 0...3 {
            var params = engine.defaultParams
            params["st_dist"] = Double(dist)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Dist \(dist) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.001, "Dist \(dist) silent")
        }
    }

    @Test("All 6 interpolation modes render without crashing")
    func allInterpolations() {
        for interp in 0...5 {
            var params = engine.defaultParams
            params["st_interp"] = Double(interp)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Interp \(interp) wrong count")
        }
    }

    @Test("Different densities produce different output")
    func densityEffect() {
        var sparse = engine.defaultParams
        sparse["st_density"] = 100
        let sparseOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: sparse, seed: SeededRenderTests.testSeed)

        var dense = engine.defaultParams
        dense["st_density"] = 8000
        let denseOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: dense, seed: SeededRenderTests.testSeed)

        // Different density = different spectral content
        let sparseEnergy = sparseOut.map { $0 * $0 }.reduce(0, +)
        let denseEnergy = denseOut.map { $0 * $0 }.reduce(0, +)
        #expect(sparseEnergy != denseEnergy, "Different densities should differ")
    }

    @Test("Bit crush reduces levels")
    func crushEffect() {
        var params = engine.defaultParams
        params["st_crush"] = 0.9
        let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
        // Crushed signal should have fewer unique values
        let uniqueValues = Set(output.map { Int($0 * 100) })
        #expect(uniqueValues.count < 200, "Crushed signal should have limited levels")
    }
}
