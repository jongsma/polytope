import Testing
@testable import GroovyBox

@Suite("Phase Distortion Engine Tests")
struct PhaseDistTests {

    let engine = PhaseDistEngine()

    @Test("PhaseDist has 14 parameters")
    func paramCount() {
        #expect(engine.defaultParams.count == 14)
        #expect(engine.paramRanges.count == 14)
    }

    @Test("PhaseDist renders non-silent output")
    func rendersAudio() {
        let output = engine.render(sampleCount: 22050, sampleRate: 44100, params: engine.defaultParams, seed: SeededRenderTests.testSeed)
        #expect(output.count == 22050)
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
    }

    @Test("All 10 waveforms render without crashing")
    func allWaveforms() {
        for wave in 0...9 {
            var params = engine.defaultParams
            params["pd_wave1"] = Double(wave)
            let output = engine.render(sampleCount: 4410, sampleRate: 44100, params: params, seed: SeededRenderTests.testSeed)
            #expect(output.count == 4410, "Wave \(wave) wrong count")
            let peak = output.map { abs($0) }.max() ?? 0
            #expect(peak > 0.01, "Wave \(wave) silent")
        }
    }

    @Test("Distortion changes timbre")
    func distortionEffect() {
        var clean = engine.defaultParams
        clean["pd_dist1"] = 0
        let cleanOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: clean, seed: SeededRenderTests.testSeed)

        var dirty = engine.defaultParams
        dirty["pd_dist1"] = 1
        let dirtyOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: dirty, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(cleanOut.count, dirtyOut.count) {
            diff += abs(cleanOut[i] - dirtyOut[i])
        }
        #expect(diff > 1.0, "Distortion should change the output")
    }

    @Test("Ring modulation produces different output")
    func ringMod() {
        var noRing = engine.defaultParams
        noRing["pd_ring"] = 0
        let mixOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: noRing, seed: SeededRenderTests.testSeed)

        var withRing = engine.defaultParams
        withRing["pd_ring"] = 1
        let ringOut = engine.render(sampleCount: 22050, sampleRate: 44100, params: withRing, seed: SeededRenderTests.testSeed)

        var diff: Float = 0
        for i in 0..<min(mixOut.count, ringOut.count) {
            diff += abs(mixOut[i] - ringOut[i])
        }
        #expect(diff > 1.0, "Ring mod should produce different output")
    }
}
