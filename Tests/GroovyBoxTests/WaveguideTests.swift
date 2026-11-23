import Testing
@testable import GroovyBox

@Suite("Waveguide Engine Tests")
struct WaveguideTests {

    let engine = WaveguideEngine()

    @Test("Waveguide has 13 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 13)
        #expect(engine.paramRanges.count == 13)
    }

    @Test("Waveguide has correct parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("wg_tune"))
        #expect(keys.contains("wg_excite"))
        #expect(keys.contains("wg_excite_time"))
        #expect(keys.contains("wg_brightness"))
        #expect(keys.contains("wg_damping"))
        #expect(keys.contains("wg_scatter"))
        #expect(keys.contains("wg_nonlin"))
        #expect(keys.contains("wg_detune"))
        #expect(keys.contains("wg_position"))
        #expect(keys.contains("wg_body"))
        #expect(keys.contains("wg_drive"))
        #expect(keys.contains("wg_hp"))
        #expect(keys.contains("wg_mix"))
    }

    @Test("Waveguide renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("All 4 exciter types render without crashing")
    func allExciters() {
        for excite in 0...3 {
            var params = engine.defaultParams
            params["wg_excite"] = Double(excite)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Exciter \(excite) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Exciter \(excite) silent")
        }
    }

    @Test("High damping produces longer sustain than low damping")
    func dampingAffectsSustain() {
        var shortParams = engine.defaultParams
        shortParams["wg_damping"] = 0.85
        let short = engine.render(sampleCount: 22050, sampleRate: 44100, params: shortParams, seed: SeededRenderTests.testSeed)

        var longParams = engine.defaultParams
        longParams["wg_damping"] = 0.999
        let long = engine.render(sampleCount: 22050, sampleRate: 44100, params: longParams, seed: SeededRenderTests.testSeed)

        let tailStart = 22050 * 3 / 4
        let shortTail = short[tailStart...].map { $0 * $0 }.reduce(0, +)
        let longTail = long[tailStart...].map { $0 * $0 }.reduce(0, +)
        #expect(longTail > shortTail, "Higher damping should sustain longer")
    }

    @Test("Detune produces different output than no detune")
    func detuneEffect() {
        var noDetune = engine.defaultParams
        noDetune["wg_detune"] = 0
        noDetune["wg_excite"] = 1
        let clean = engine.render(sampleCount: 22050, sampleRate: 44100, params: noDetune, seed: SeededRenderTests.testSeed)

        var withDetune = engine.defaultParams
        withDetune["wg_detune"] = 0.05
        withDetune["wg_excite"] = 1
        let detuned = engine.render(sampleCount: 22050, sampleRate: 44100, params: withDetune, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(clean.count, detuned.count) {
            diff += abs(clean[i] - detuned[i])
        }
        #expect(diff > 1.0, "Detune should produce audibly different output")
    }

    @Test("Nonlinearity produces different output")
    func nonlinEffect() {
        var cleanParams = engine.defaultParams
        cleanParams["wg_nonlin"] = 0
        cleanParams["wg_excite"] = 1
        let clean = engine.render(sampleCount: 22050, sampleRate: 44100, params: cleanParams, seed: SeededRenderTests.testSeed)

        var dirtyParams = engine.defaultParams
        dirtyParams["wg_nonlin"] = 0.8
        dirtyParams["wg_excite"] = 1
        let dirty = engine.render(sampleCount: 22050, sampleRate: 44100, params: dirtyParams, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(clean.count, dirty.count) {
            diff += abs(clean[i] - dirty[i])
        }
        #expect(diff > 1.0, "Nonlinearity should change the output")
    }
}
