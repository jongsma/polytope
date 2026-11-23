import Testing
@testable import GroovyBox

@Suite("Synth Engine Tests")
struct SynthEngineTests {

    @Test("All engines are registered")
    func allEnginesRegistered() {
        #expect(SynthEngines.all.count >= 5)
    }

    @Test("All default track assignments exist")
    func defaultAssignments() {
        for track in Const.tracks {
            #expect(SynthEngines.defaultEngines[track] != nil,
                    "Missing default engine for \(track)")
        }
    }

    @Test("Engine defaultParams keys match paramRanges keys")
    func paramsMatchRanges() {
        for engine in SynthEngines.all {
            let paramKeys = Set(engine.defaultParams.keys)
            let rangeKeys = Set(engine.paramRanges.keys)
            #expect(paramKeys == rangeKeys,
                    "\(engine.name): params \(paramKeys) != ranges \(rangeKeys)")
        }
    }

    @Test("Each engine renders non-silent output with defaults")
    func enginesRenderAudio() {
        for engine in SynthEngines.all {
            let output = engine.render(sampleCount: 22050, sampleRate: 44100,
                                        params: engine.defaultParams, seed: SeededRenderTests.testSeed)
            #expect(output.count == 22050, "\(engine.name) wrong output length")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "\(engine.name) produced silent output")
        }
    }

    @Test("Each engine returns correct sample count")
    func enginesSampleCount() {
        for engine in SynthEngines.all {
            let output = engine.render(sampleCount: 1000, sampleRate: 44100,
                                        params: engine.defaultParams, seed: SeededRenderTests.testSeed)
            #expect(output.count == 1000, "\(engine.name) wrong count")
        }
    }
}
