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

        let chain = TrackFXChain(sampleRate: 44100)
        chain.adopt(lane: 0, state.controls)
        chain.process(lane: 0, left: &bufL, right: &bufR, count: 1024, stepSamples: 1000,
                      modulation: nil, voices: nil)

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
        let uniqueIn = Set(bufL.map { Int($0 * 1000) }).count
        #expect(uniqueIn >= 100, "control: the input already has few unique values (\(uniqueIn))")

        let chain = TrackFXChain(sampleRate: 44100)
        chain.adopt(lane: 0, state.controls)
        chain.process(lane: 0, left: &bufL, right: &bufR, count: 1024, stepSamples: 1000,
                      modulation: nil, voices: nil)

        var uniqueValues = Set<Int>()
        for v in bufL { uniqueValues.insert(Int(v * 1000)) }
        #expect(uniqueValues.count < 100, "Crushed signal should have fewer unique values")
    }

    @Test("Block FX chain bypass passes signal unchanged")
    func fxChainBypass() {
        let state = FXState()
        var bufL: [Float] = (0..<1024).map { sin(Float($0) * 0.05) * 0.5 }
        var bufR = bufL
        let original = bufL

        let chain = TrackFXChain(sampleRate: 44100)
        chain.adopt(lane: 0, state.controls)
        chain.process(lane: 0, left: &bufL, right: &bufR, count: 1024, stepSamples: 1000,
                      modulation: nil, voices: nil)

        for i in 0..<1024 {
            #expect(abs(bufL[i] - original[i]) < 1e-6, "Bypass should not alter signal")
        }
    }

    @Test("applyControls copies the controls")
    func applyControlsCopies() {
        var dst = FXState()
        var src = FXState()
        src.filterOn = true; src.filterType = 2; src.filterFreq = 440; src.filterRes = 9
        src.filterDrive = 0.4; src.filterModel = 2; src.filterSlope = 1; src.filterBass = 0.3
        src.filterVoice = 1; src.crushOn = true; src.crushRate = 4; src.crushBits = 6
        src.stutterOn = true; src.stutterLen = 8
        dst.applyControls(from: src)
        #expect(dst.filterOn == true && dst.filterType == 2 && dst.filterFreq == 440)
        #expect(dst.filterRes == 9 && dst.filterDrive == 0.4 && dst.filterModel == 2)
        #expect(dst.filterSlope == 1 && dst.filterBass == 0.3 && dst.filterVoice == 1)
        #expect(dst.crushOn == true && dst.crushRate == 4 && dst.crushBits == 6)
        #expect(dst.stutterOn == true && dst.stutterLen == 8)
    }
}
