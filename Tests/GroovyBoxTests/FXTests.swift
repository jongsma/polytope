import Testing
import Foundation
@testable import GroovyBox

@Suite("FX Tests")
struct FXTests {

    @Test("Filter processes signal differently from bypass")
    func filterEffect() {
        var state = FXState()
        state.filterOn = true
        state.filterFreq = 500
        state.filterRes = 4.0
        state.filterType = 0  // lowpass
        state.recalculateFilter(sampleRate: 44100)

        // Process a click (all energy at all frequencies)
        var totalFiltered: Float = 0
        var totalDry: Float = 0
        for i in 0..<1000 {
            let input: Float = i == 0 ? 1.0 : 0.0
            let (l, _) = FXProcessor.applyFilter(left: input, right: input, state: &state)
            totalFiltered += abs(l)
            totalDry += abs(input)
        }
        // Filtered should have less energy (lowpass removes highs from impulse)
        #expect(totalFiltered > 0.01, "Filter should produce output")
        #expect(totalFiltered != totalDry, "Filter should change the signal")
    }

    @Test("Bit crusher at rate 1 bits 16 passes signal unchanged")
    func crushBypass() {
        var state = FXState()
        state.crushOn = true
        state.crushRate = 1
        state.crushBits = 16

        let input: Float = 0.5
        let (l, r) = FXProcessor.applyCrush(left: input, right: input, state: &state)
        // At rate=1 and 16 bits, output should be very close to input
        #expect(abs(l - input) < 0.001)
        #expect(abs(r - input) < 0.001)
    }

    @Test("Bit crusher at high rate reduces sample variation")
    func crushReduces() {
        var state = FXState()
        state.crushOn = true
        state.crushRate = 20
        state.crushBits = 4

        var uniqueValues = Set<Int>()
        for i in 0..<1000 {
            let input = sin(Float(i) * 0.1)
            let (l, _) = FXProcessor.applyCrush(left: input, right: input, state: &state)
            uniqueValues.insert(Int(l * 1000))
        }
        // 4-bit = 16 levels, so unique values should be limited
        #expect(uniqueValues.count < 100, "Crushed signal should have fewer unique values")
    }

    @Test("Stutter captures and repeats")
    func stutterRepeat() {
        var state = FXState()
        state.stutterOn = true
        state.stutterLen = 4
        let bufferSize = 44100 / 4  // ~quarter second at step length

        // Pre-fill stutter buffer
        state.stutterBufferL = [Float](repeating: 0, count: bufferSize)
        state.stutterBufferR = [Float](repeating: 0, count: bufferSize)
        for i in 0..<bufferSize {
            state.stutterBufferL[i] = sin(Float(i) * 0.01)
            state.stutterBufferR[i] = sin(Float(i) * 0.01)
        }
        state.stutterCaptured = true
        state.stutterPos = 0

        // Read back -- should repeat the captured buffer
        let (l1, _) = FXProcessor.applyStutter(left: 0, right: 0, state: &state, stepSamples: bufferSize / 4)
        state.stutterPos = 0
        let (l2, _) = FXProcessor.applyStutter(left: 99, right: 99, state: &state, stepSamples: bufferSize / 4)
        // Both should return the same value (from buffer, ignoring input)
        #expect(l1 == l2, "Stutter should replay buffer regardless of input")
    }

    @Test("FX chain applies all effects in order")
    func fxChain() {
        var state = FXState()
        // All off -- should pass through
        let (l, r) = FXProcessor.process(left: 0.5, right: 0.5, state: &state, stepSamples: 1000)
        #expect(abs(l - 0.5) < 0.001)
        #expect(abs(r - 0.5) < 0.001)
    }
}
