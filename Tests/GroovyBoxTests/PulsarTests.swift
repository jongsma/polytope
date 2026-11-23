import Testing
@testable import GroovyBox

@Suite("Pulsar Engine Tests")
struct PulsarTests {

    let engine = PulsarEngine()

    @Test("Pulsar has 13 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 13)
        #expect(engine.paramRanges.count == 13)
    }

    @Test("Pulsar renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("All 4 pulsaret shapes render without crashing")
    func allShapes() {
        for shape in 0...3 {
            var params = engine.defaultParams
            params["pu_shape"] = Double(shape)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Shape \(shape) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Shape \(shape) silent")
        }
    }

    @Test("Duty cycle affects output")
    func dutyEffect() {
        var narrow = engine.defaultParams
        narrow["pu_duty"] = 0.1
        let narrowOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: narrow, seed: SeededRenderTests.testSeed)

        var wide = engine.defaultParams
        wide["pu_duty"] = 0.9
        let wideOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: wide, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(narrowOut.count, wideOut.count) {
            diff += abs(narrowOut[i] - wideOut[i])
        }
        #expect(diff > 1.0, "Different duty cycles should produce different output")
    }

    @Test("Formant mix changes timbre")
    func formantMix() {
        var pitched = engine.defaultParams
        pitched["pu_formant_mix"] = 0
        let pitchedOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: pitched, seed: SeededRenderTests.testSeed)

        var formanted = engine.defaultParams
        formanted["pu_formant_mix"] = 1
        let formantedOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: formanted, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(pitchedOut.count, formantedOut.count) {
            diff += abs(pitchedOut[i] - formantedOut[i])
        }
        #expect(diff > 1.0, "Formant mix should change the timbre")
    }
}
