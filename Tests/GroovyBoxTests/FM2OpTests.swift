import Testing
@testable import GroovyBox

@Suite("FM 2-Op Engine Tests")
struct FM2OpTests {

    let engine = FM2OpEngine()

    @Test("FM2Op has 14 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 14)
        #expect(engine.paramRanges.count == 14)
    }

    @Test("FM2Op has correct parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("fm_algo"))
        #expect(keys.contains("fm_tune"))
        #expect(keys.contains("fm_attack"))
        #expect(keys.contains("fm_drive"))
        #expect(keys.contains("fm_hp"))
        #expect(keys.contains("op1_freq"))
        #expect(keys.contains("op1_wave"))
        #expect(keys.contains("op1_level"))
        #expect(keys.contains("op1_decay"))
        #expect(keys.contains("op2_freq"))
        #expect(keys.contains("op2_wave"))
        #expect(keys.contains("op2_level"))
        #expect(keys.contains("op2_decay"))
        #expect(keys.contains("op2_feedback"))
    }

    @Test("FM2Op renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("Serial algo produces different output than parallel")
    func algoDifference() {
        var serialParams = engine.defaultParams
        serialParams["fm_algo"] = 1
        let serial = engine.render(sampleCount: 44100, sampleRate: 44100, params: serialParams, seed: SeededRenderTests.testSeed)

        var parallelParams = engine.defaultParams
        parallelParams["fm_algo"] = 3
        let parallel = engine.render(sampleCount: 44100, sampleRate: 44100, params: parallelParams, seed: SeededRenderTests.testSeed)

        let serialEnergy = serial.map { $0 * $0 }.reduce(0, +)
        let parallelEnergy = parallel.map { $0 * $0 }.reduce(0, +)
        #expect(abs(serialEnergy - parallelEnergy) > 1.0,
                "Algo 1 and 3 should produce different energy profiles")
    }

    @Test("Different waveforms produce different output")
    func waveformDifference() {
        var sineParams = engine.defaultParams
        sineParams["op1_wave"] = 0
        let sine = engine.render(sampleCount: 44100, sampleRate: 44100, params: sineParams, seed: SeededRenderTests.testSeed)

        var absParams = engine.defaultParams
        absParams["op1_wave"] = 2
        let absSine = engine.render(sampleCount: 44100, sampleRate: 44100, params: absParams, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(sine.count, absSine.count) {
            diff += abs(sine[i] - absSine[i])
        }
        #expect(diff > 10.0, "Sine and abs sine waveforms should produce audibly different output")
    }

    @Test("All 4 algorithms render without crashing")
    func allAlgos() {
        for algo in 1...4 {
            var params = engine.defaultParams
            params["fm_algo"] = Double(algo)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Algo \(algo) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Algo \(algo) silent")
        }
    }

    @Test("All 4 waveforms render without crashing")
    func allWaveforms() {
        for wave in 0...3 {
            var params = engine.defaultParams
            params["op1_wave"] = Double(wave)
            params["op2_wave"] = Double(wave)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Wave \(wave) wrong count")
        }
    }
}
