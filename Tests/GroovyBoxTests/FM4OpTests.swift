import Testing
@testable import GroovyBox

@Suite("FM 4-Op Engine Tests")
struct FM4OpTests {

    let engine = FM4OpEngine()

    @Test("FM4Op has 28 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 28)
        #expect(engine.paramRanges.count == 28)
    }

    @Test("FM4Op has correct parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("fm_algo"))
        #expect(keys.contains("fm_tune"))
        #expect(keys.contains("fm_drive"))
        #expect(keys.contains("fm_hp"))
        for op in 1...4 {
            for suffix in ["_freq", "_wave", "_level", "_attack", "_decay", "_feedback"] {
                #expect(keys.contains("op\(op)\(suffix)"),
                        "missing op\(op)\(suffix)")
            }
        }
    }

    @Test("Algorithm edges are topological (src > tgt)")
    func algoEdgesAreTopological() {
        for (algoIdx, edges) in FM4OpEngine.algoEdges.enumerated() {
            for edge in edges {
                #expect(edge.src > edge.tgt,
                        "Algo \(algoIdx + 1): edge \(edge.src)->\(edge.tgt) violates topological order")
            }
        }
        #expect(FM4OpEngine.algoEdges.count == 8)
        #expect(FM4OpEngine.algoCarriers.count == 8)
    }

    @Test("FM4Op renders non-silent output with default params")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100,
                                   params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Default patch should be audible")
        let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Output must not contain NaN or Inf")
    }

    @Test("All 8 algorithms render audibly")
    func allAlgosRender() {
        for algo in 1...8 {
            var params = engine.defaultParams
            params["fm_algo"] = Double(algo)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Algo \(algo) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Algo \(algo) silent")
            let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
            #expect(!hasNaN, "Algo \(algo) produced NaN/Inf")
        }
    }

    @Test("Linear chain (algo 1) and full additive (algo 8) produce different output")
    func algoDifference() {
        var chainParams = engine.defaultParams
        chainParams["fm_algo"] = 1
        let chain = engine.render(sampleCount: 22050, sampleRate: 44100, params: chainParams, seed: SeededRenderTests.testSeed)

        var additiveParams = engine.defaultParams
        additiveParams["fm_algo"] = 8
        let additive = engine.render(sampleCount: 22050, sampleRate: 44100, params: additiveParams, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(chain.count, additive.count) {
            diff += abs(chain[i] - additive[i])
        }
        #expect(diff > 50.0,
                "Algo 1 (linear chain) and algo 8 (additive) should produce audibly different signals")
    }

    @Test("All 8 waveforms render without crashing")
    func allWaveforms() {
        for wave in 0...7 {
            var params = engine.defaultParams
            // Apply same waveform to all four ops so the change actually affects output
            for op in 1...4 { params["op\(op)_wave"] = Double(wave) }
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Wave \(wave) wrong count")
            let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
            #expect(!hasNaN, "Wave \(wave) produced NaN/Inf")
        }
    }

    @Test("Different waveforms produce different output")
    func waveformDifference() {
        var sineParams = engine.defaultParams
        for op in 1...4 { sineParams["op\(op)_wave"] = 0 }
        let sine = engine.render(sampleCount: 22050, sampleRate: 44100, params: sineParams, seed: SeededRenderTests.testSeed)

        var absParams = engine.defaultParams
        for op in 1...4 { absParams["op\(op)_wave"] = 2 }
        let absSine = engine.render(sampleCount: 22050, sampleRate: 44100, params: absParams, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(sine.count, absSine.count) {
            diff += abs(sine[i] - absSine[i])
        }
        #expect(diff > 10.0,
                "Sine and abs sine waveforms should produce audibly different output")
    }

    @Test("note_hz sets the pitch and changes output")
    func noteHzAffectsOutput() {
        var lowParams = engine.defaultParams
        lowParams["note_hz"] = 110
        let low = engine.render(sampleCount: 22050, sampleRate: 44100, params: lowParams, seed: SeededRenderTests.testSeed)

        var highParams = engine.defaultParams
        highParams["note_hz"] = 440
        let high = engine.render(sampleCount: 22050, sampleRate: 44100, params: highParams, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(low.count, high.count) {
            diff += abs(low[i] - high[i])
        }
        #expect(diff > 50.0,
                "note_hz=110 and note_hz=440 should produce audibly different output")
    }

    @Test("op4_feedback in algo 1 changes output")
    func feedbackChangesOutput() {
        var noFb = engine.defaultParams
        noFb["fm_algo"] = 1
        noFb["op4_feedback"] = 0
        let dry = engine.render(sampleCount: 22050, sampleRate: 44100, params: noFb, seed: SeededRenderTests.testSeed)

        var fbParams = engine.defaultParams
        fbParams["fm_algo"] = 1
        fbParams["op4_feedback"] = 0.8
        let wet = engine.render(sampleCount: 22050, sampleRate: 44100, params: fbParams, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(dry.count, wet.count) {
            diff += abs(dry[i] - wet[i])
        }
        #expect(diff > 20.0,
                "Op4 self-feedback should change the output spectrum measurably")
    }

    @Test("Out-of-range fm_algo clamps without crash")
    func algoIndexClamped() {
        for algoVal in [-1.0, 0.0, 9.0, 99.0] {
            var params = engine.defaultParams
            params["fm_algo"] = algoVal
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410)
            let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
            #expect(!hasNaN, "Out-of-range algo \(algoVal) produced NaN/Inf")
        }
    }

    @Test("Out-of-range op_wave clamps without crash")
    func waveformIndexClamped() {
        for waveVal in [-5.0, 8.0, 99.0] {
            var params = engine.defaultParams
            for op in 1...4 { params["op\(op)_wave"] = waveVal }
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410)
            let hasNaN = output.contains { $0.isNaN || $0.isInfinite }
            #expect(!hasNaN, "Out-of-range wave \(waveVal) produced NaN/Inf")
        }
    }
}
