import Testing
import Foundation
@testable import GroovyBox

@Suite("FX Tests")
struct FXTests {

    @Test("Block filter processes signal differently from bypass")
    func filterEffect() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 500
        state.filterRes = 4.0
        state.filterType = 0

        var bufL = [Float](repeating: 0, count: 1024)
        var bufR = [Float](repeating: 0, count: 1024)
        // The bank fades the filter in over 192 samples, so put the impulse after that.
        bufL[300] = 1.0
        bufR[300] = 1.0

        FXProcessor.process(left: &bufL, right: &bufR, count: 1024, state: &state,
                            stepSamples: 1000, filter: FilterBank(sampleRate: 44100), channel: 0)

        let energy = bufL.reduce(0) { $0 + abs($1) }
        #expect(energy > 0.01, "Filter should produce output")
        #expect(abs(bufL[300]) < 0.99, "Filter should spread the impulse")
    }

    @Test("Block bit crusher reduces sample variation")
    func crushReduces() {
        var state = FXState()
        state.crushOn = true
        state.crushRate = 20
        state.crushBits = 4

        var bufL: [Float] = (0..<1024).map { sin(Float($0) * 0.1) }
        var bufR = bufL

        FXProcessor.applyCrush(left: &bufL, right: &bufR, count: 1024, state: &state)

        var uniqueValues = Set<Int>()
        for v in bufL { uniqueValues.insert(Int(v * 1000)) }
        #expect(uniqueValues.count < 100, "Crushed signal should have fewer unique values")
    }

    @Test("Block stutter captures and repeats")
    func stutterRepeat() {
        var state = FXState()
        state.stutterOn = true
        state.stutterLen = 4
        let stepSamples = 256

        var capL: [Float] = (0..<1024).map { sin(Float($0) * 0.01) }
        var capR = capL
        FXProcessor.applyStutter(left: &capL, right: &capR, count: 1024,
                                  state: &state, stepSamples: stepSamples)

        var silL = [Float](repeating: 0, count: 1024)
        var silR = [Float](repeating: 0, count: 1024)
        FXProcessor.applyStutter(left: &silL, right: &silR, count: 1024,
                                  state: &state, stepSamples: stepSamples)

        let energy = silL.reduce(0) { $0 + abs($1) }
        #expect(energy > 0.1, "Stutter playback should produce non-silent output")
    }

    @Test("Block FX chain bypass passes signal unchanged")
    func fxChainBypass() {
        var state = FXState()
        var bufL: [Float] = (0..<1024).map { sin(Float($0) * 0.05) * 0.5 }
        var bufR = bufL
        let original = bufL

        FXProcessor.process(left: &bufL, right: &bufR, count: 1024,
                            state: &state, stepSamples: 1000,
                            filter: FilterBank(sampleRate: 44100), channel: 0)

        for i in 0..<1024 {
            #expect(abs(bufL[i] - original[i]) < 1e-6, "Bypass should not alter signal")
        }
    }
}
