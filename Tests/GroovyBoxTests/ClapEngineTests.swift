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

        // The observed flake: proven over eight seeds, paired per seed.
        for k in 0..<UInt32(8) {
            let seed = SeededRenderTests.testSeed &+ k
            let withoutSmack = engine.render(sampleCount: 44100, sampleRate: 44100, params: params, seed: seed)
            let withSmack = engine.render(sampleCount: 44100, sampleRate: 44100,
                                          params: engine.defaultParams, seed: seed)

            let earlyWithout = withoutSmack.prefix(88).map { abs($0) }.max() ?? 0
            let earlyWith = withSmack.prefix(88).map { abs($0) }.max() ?? 0
            #expect(earlyWithout < earlyWith, "Smack level 0 should reduce initial transient (seed \(seed))")
        }
    }

    @Test("Air level 0 produces dry clap with no tail")
    func airLevelZero() {
        var params = engine.defaultParams
        params["air_level"] = 0

        // The observed flake: proven over eight seeds.
        for k in 0..<UInt32(8) {
            let seed = SeededRenderTests.testSeed &+ k
            let output = engine.render(sampleCount: 44100, sampleRate: 44100, params: params, seed: seed)

            let tail = output.suffix(from: 8820).map { abs($0) }.max() ?? 0
            #expect(tail < 0.01, "Air level 0 should produce no tail, got peak \(tail) (seed \(seed))")
        }
    }

    @Test("Higher body_level lifts body region energy")
    func bodyLevelScales() {
        // body_level is a deterministic gain on the body stage; with smack
        // providing the post-normalize peak (it's the loudest sample by
        // design), body region energy scales linearly with body_level.
        // The seeded render gives bit-exact reproducible
        // output -- the previous unseeded version flaked at ~30% on
        // unlucky `Float.random` draws.
        let runs = 5
        let analyzeStart = 88
        let analyzeEnd = 2200
        let renderLen = analyzeEnd + 256

        func render(bodyLevel: Double, baseSeed: UInt64) -> Float {
            var sum: Float = 0
            for i in 0..<runs {
                var p = engine.defaultParams
                p["body_level"] = bodyLevel
                let out = engine.render(
                    sampleCount: renderLen,
                    sampleRate: 44100,
                    params: p,
                    seed: UInt32(truncatingIfNeeded: baseSeed &+ UInt64(i)))
                sum += out[analyzeStart..<analyzeEnd].map { $0 * $0 }.reduce(0, +)
            }
            return sum / Float(runs)
        }

        // Two distinct base seeds so the low/high comparisons sample
        // independent slices of the noise space, mirroring the original
        // averaged-runs design intent. Constants are arbitrary fixed
        // values ("CLAp-low / CLAp-high"); only their fixedness matters.
        let low = render(bodyLevel: 0.2, baseSeed: 0xC1A_0000)
        let high = render(bodyLevel: 1.0, baseSeed: 0xC1A_1000)
        #expect(high > low * 2,
                "body_level 1.0 should produce >=2x the body region energy of 0.2")
    }

    @Test("Clap renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams,
                                   seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Clap produced silent output")
    }

    @Test("the seeded render with the same seed produces the same output")
    func seededRenderDeterministic() {
        let params = engine.defaultParams
        let outA = engine.render(
            sampleCount: 4096, sampleRate: 44100,
            params: params, seed: 999)
        let outB = engine.render(
            sampleCount: 4096, sampleRate: 44100,
            params: params, seed: 999)
        #expect(outA == outB)
    }

    @Test("the seeded render with different seeds produces different output")
    func seededRenderDivergent() {
        let params = engine.defaultParams
        let outA = engine.render(
            sampleCount: 4096, sampleRate: 44100,
            params: params, seed: 1)
        let outB = engine.render(
            sampleCount: 4096, sampleRate: 44100,
            params: params, seed: 2)
        #expect(outA != outB)
    }
}
