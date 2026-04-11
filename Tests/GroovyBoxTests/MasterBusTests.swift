import Testing
@testable import GroovyBox

@Suite("Master Bus Tests")
struct MasterBusTests {

    @Test("Empty chain is passthrough")
    func emptyChainPassthrough() {
        let chain = MasterBusChain()
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        chain.process(left: &left, right: &right, frameCount: 3, sampleRate: 44100)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    @Test("Bypassed effect is skipped")
    func bypassedEffectSkipped() {
        let chain = MasterBusChain()
        let effect = TestGainEffect(gain: 0.5)
        effect.bypass = true
        chain.effects = [effect]
        var left: [Float] = [1.0, 1.0]
        var right: [Float] = [1.0, 1.0]
        chain.process(left: &left, right: &right, frameCount: 2, sampleRate: 44100)
        #expect(left[0] == 1.0, "Bypassed effect should not modify signal")
    }
}

class TestGainEffect: MasterBusEffect {
    let name = "TestGain"
    var bypass = false
    var defaultParams: [String: Double] { [:] }
    let gain: Float

    init(gain: Float) { self.gain = gain }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        for i in 0..<frameCount {
            left[i] *= gain
            right[i] *= gain
        }
    }
}
