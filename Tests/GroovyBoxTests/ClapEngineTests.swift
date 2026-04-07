import Testing
@testable import GroovyBox

@Suite("Clap Engine Tests")
struct ClapEngineTests {

    let engine = LayeredTransient()

    @Test("Clap engine has 13 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 13)
        #expect(engine.paramRanges.count == 13)
    }

    @Test("Clap engine has four-stage parameter names")
    func paramNames() {
        let keys = Set(engine.defaultParams.keys)
        #expect(keys.contains("smack_level"))
        #expect(keys.contains("body_layers"))
        #expect(keys.contains("body_spread"))
        #expect(keys.contains("body_level"))
        #expect(keys.contains("tone_freq"))
        #expect(keys.contains("tone_decay"))
        #expect(keys.contains("tone_level"))
        #expect(keys.contains("air_start"))
        #expect(keys.contains("air_decay"))
        #expect(keys.contains("air_color"))
        #expect(keys.contains("air_level"))
        #expect(keys.contains("drive"))
        #expect(keys.contains("fold_amt"))
    }

    @Test("Smack level 0 reduces initial transient")
    func smackLevelZero() {
        var params = engine.defaultParams
        params["smack_level"] = 0

        let withoutSmack = engine.render(sampleCount: 44100, sampleRate: 44100, params: params)
        let withSmack = engine.render(sampleCount: 44100, sampleRate: 44100, params: engine.defaultParams)

        let earlyWithout = withoutSmack.prefix(88).map { abs($0) }.max() ?? 0
        let earlyWith = withSmack.prefix(88).map { abs($0) }.max() ?? 0
        #expect(earlyWithout < earlyWith, "Smack level 0 should reduce initial transient")
    }

    @Test("Air level 0 produces dry clap with no tail")
    func airLevelZero() {
        var params = engine.defaultParams
        params["air_level"] = 0

        let output = engine.render(sampleCount: 44100, sampleRate: 44100, params: params)

        let tail = output.suffix(from: 8820).map { abs($0) }.max() ?? 0
        #expect(tail < 0.01, "Air level 0 should produce no tail, got peak \(tail)")
    }

    @Test("More body layers produces denser output")
    func bodyLayersDensity() {
        // Average over multiple renders to smooth out noise variance
        var total3: Float = 0
        var total8: Float = 0
        let runs = 5

        for _ in 0..<runs {
            var params3 = engine.defaultParams
            params3["body_layers"] = 3
            let output3 = engine.render(sampleCount: 44100, sampleRate: 44100, params: params3)
            total3 += output3[88..<2200].map { $0 * $0 }.reduce(0, +)

            var params8 = engine.defaultParams
            params8["body_layers"] = 8
            let output8 = engine.render(sampleCount: 44100, sampleRate: 44100, params: params8)
            total8 += output8[88..<2200].map { $0 * $0 }.reduce(0, +)
        }
        #expect(total8 > total3, "8 layers should have more body energy than 3 (averaged)")
    }

    @Test("Clap renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Clap produced silent output")
    }
}
