import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO")
struct LFOTests {

    @Test("Sine LFO outputs zero at phase 0 and one at phase 0.25")
    func sineShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100)) < 0.001)
        lfo.phase = 0.25
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - 1.0) < 0.001)
    }

    @Test("Saw LFO outputs -1 at phase 0 and 0 at phase 0.5")
    func sawShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - (-1.0)) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100)) < 0.001)
    }

    @Test("Square LFO is -1 below phase 0.5 and +1 above")
    func squareShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .square, phase: 0.25, sampleHoldValue: 0)
        #expect(lfo.tick(frames: 0, sampleRate: 44100) == -1.0)
        lfo.phase = 0.75
        #expect(lfo.tick(frames: 0, sampleRate: 44100) == 1.0)
    }

    @Test("Triangle LFO peaks at +1 at phase 0 and reaches -1 at phase 0.5")
    func triangleShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .triangle, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - 1.0) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100) - (-1.0)) < 0.001)
    }

    @Test("Phase advances by rateHz * frames / sampleRate")
    func phaseAdvance() {
        var lfo = LFO(enabled: true, rateHz: 2.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        _ = lfo.tick(frames: 22050, sampleRate: 44100)  // 0.5 s; rate 2 Hz -> 1 full cycle
        #expect(abs(lfo.phase) < 0.001)  // wrapped back to ~0
    }

    @Test("Sample & hold holds value within one cycle")
    func sampleHoldStability() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sampleHold, phase: 0.4, sampleHoldValue: 0.3)
        // Tick within cycle: phase 0.4 -> 0.45 (rate 1 Hz, 0.05 s).
        let v1 = lfo.tick(frames: 2205, sampleRate: 44100)
        #expect(v1 == 0.3)  // value unchanged within cycle
    }
}
