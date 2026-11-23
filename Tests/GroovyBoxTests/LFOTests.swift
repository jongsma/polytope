import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO")
struct LFOTests {

    @Test("a fresh LFO's audio-side config equals its observed fields")
    func initialRuntimeMatchesConfig() {
        let lfo = LFO()
        #expect(lfo.runtime.latest == lfo.config)
        #expect(lfo.runtime.current.pointee == lfo.config)
    }

    @Test("Sine LFO outputs zero at phase 0 and one at phase 0.25")
    func sineShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)) < 0.001)
        lfo.phase = 0.25
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - 1.0) < 0.001)
    }

    @Test("Saw LFO outputs -1 at phase 0 and 0 at phase 0.5")
    func sawShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - (-1.0)) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)) < 0.001)
    }

    @Test("Square LFO is -1 below phase 0.5 and +1 above")
    func squareShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .square, phase: 0.25, sampleHoldValue: 0)
        #expect(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) == -1.0)
        lfo.phase = 0.75
        #expect(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) == 1.0)
    }

    @Test("Triangle LFO peaks at +1 at phase 0 and reaches -1 at phase 0.5")
    func triangleShape() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .triangle, phase: 0, sampleHoldValue: 0)
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - 1.0) < 0.001)
        lfo.phase = 0.5
        #expect(abs(lfo.tick(frames: 0, sampleRate: 44100, bpm: 120) - (-1.0)) < 0.001)
    }

    @Test("Phase advances by rateHz * frames / sampleRate")
    func phaseAdvance() {
        var lfo = LFO(enabled: true, rateHz: 2.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        _ = lfo.tick(frames: 22050, sampleRate: 44100, bpm: 120)  // 0.5 s; rate 2 Hz -> 1 full cycle
        #expect(abs(lfo.phase) < 0.001)  // wrapped back to ~0
    }

    @Test("Sample & hold holds value within one cycle")
    func sampleHoldStability() {
        var lfo = LFO(enabled: true, rateHz: 1.0, shape: .sampleHold, phase: 0.4, sampleHoldValue: 0.3)
        // Tick within cycle: phase 0.4 -> 0.45 (rate 1 Hz, 0.05 s).
        let v1 = lfo.tick(frames: 2205, sampleRate: 44100, bpm: 120)
        #expect(v1 == 0.3)  // value unchanged within cycle
    }

    @Test("S&H draws are pinned to the seed: one at adoption, one per wrap")
    func sampleHoldDrawsArePinnedToTheSeed() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .sampleHold)
        lfo.reseedSampleHold(42)
        var r = SplitMix64(seed: 42)
        let d = (0..<5).map { _ in LFO.sampleHoldDraw(&r) }
        let want = [d[0], d[1], d[1], d[2], d[2], d[3], d[3], d[4]]
        var got: [Float] = []
        for _ in 0..<8 {
            _ = lfo.tick(frames: 22050, sampleRate: 44100, bpm: 120)
            got.append(lfo.sampleHoldValue)
        }
        #expect(got == want)
        #expect(Set(d).count == 5, "the draws differ")
        #expect(d.allSatisfy { (-1...1).contains($0) })
    }

    @Test("S&H values vary between plays: each Play draws a new non-zero seed")
    @MainActor
    func sampleHoldValuesVaryBetweenPlays() {
        let engine = SequencerEngine()
        engine.lfos[0].enabled = true
        engine.lfos[0].shape = .sampleHold
        #expect(engine.lfos[0].sampleHoldSeed == 0)
        engine.prepareTransport(limiterCeiling: nil)
        let first = engine.lfos[0].sampleHoldSeed
        engine.prepareTransport(limiterCeiling: nil)
        let second = engine.lfos[0].sampleHoldSeed
        #expect(first != 0)
        #expect(second != 0)
        #expect(first != second)
        #expect(engine.lfos[0].runtime.latest.sampleHoldSeed == second, "the seed is published")
    }

    @Test("LFOBinding round-trips through Codable")
    func bindingCodable() throws {
        let original = LFOBinding(
            target: LFOTarget(trackIndex: 2, kind: .filterRes),
            amount: 0.75
        )
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(LFOBinding.self, from: data)
        #expect(decoded.target.trackIndex == 2)
        #expect(decoded.target.kind == .filterRes)
        #expect(decoded.amount == 0.75)
        #expect(decoded.id == original.id)
    }

    @Test("Multiple LFO bindings to the same param accumulate offsets")
    func bindingAccumulation() {
        let lfo1Output: Double = 0.5
        let lfo1Depth: Double = 1.0
        let lfo2Output: Double = -0.3
        let lfo2Depth: Double = 0.5
        let total = lfo1Output * lfo1Depth + lfo2Output * lfo2Depth
        #expect(abs(total - 0.35) < 0.0001)
    }

    @Test("Amount zero contributes no offset")
    func amountZeroNoOffset() {
        let lfoOutput: Double = 0.7
        let amount: Double = 0
        #expect(LFOPolarity.bipolar.contribution(output: lfoOutput, amount: amount) == 0)
    }

    @Test("LFO has an empty bindings array by default")
    func defaultBindingsEmpty() {
        let lfo = LFO()
        #expect(lfo.bindings.isEmpty)
    }

    @Test("LFOParamKind is ModTarget and keeps the legacy four")
    func paramKindCoverage() {
        #expect(LFOParamKind.self == ModTarget.self)
        #expect(Set([LFOParamKind.filterFreq, .filterRes, .crushRate, .crushBits]).count == 4)
    }

    @Test("Division to Hz math at 120 BPM")
    func divisionHzMath() {
        let bpm: Double = 120
        #expect(abs(LFODivision.quarter.cyclesPerBeat * (bpm / 60) - 2.0) < 0.0001)
        #expect(abs(LFODivision.eighth.cyclesPerBeat * (bpm / 60) - 4.0) < 0.0001)
        #expect(abs(LFODivision.bars1.cyclesPerBeat * (bpm / 60) - 0.5) < 0.0001)
        #expect(abs(LFODivision.thirtySecond.cyclesPerBeat * (bpm / 60) - 16.0) < 0.0001)
    }

    @Test("Free mode tick output is unaffected by BPM")
    func freeModeIgnoresBpm() {
        let lfo = LFO(enabled: true, rateHz: 5.0, shape: .saw, phase: 0, sampleHoldValue: 0)
        lfo.rateMode = .free
        let a = lfo.tick(frames: 256, sampleRate: 44100, bpm: 60)
        lfo.phase = 0
        let b = lfo.tick(frames: 256, sampleRate: 44100, bpm: 240)
        #expect(abs(Double(a) - Double(b)) < 0.0001)
    }

    @Test("Sync mode advances phase proportional to BPM")
    func syncModeScalesWithBpm() {
        let lfo = LFO()
        lfo.rateMode = .sync
        lfo.division = .quarter

        lfo.phase = 0
        _ = lfo.tick(frames: 4410, sampleRate: 44100, bpm: 60)   // 0.1 sec, 1 Hz -> 0.1 cycles
        let phaseAt60 = lfo.phase

        lfo.phase = 0
        _ = lfo.tick(frames: 4410, sampleRate: 44100, bpm: 120)  // 0.1 sec, 2 Hz -> 0.2 cycles
        let phaseAt120 = lfo.phase

        #expect(phaseAt120 > phaseAt60 * 1.9 && phaseAt120 < phaseAt60 * 2.1)
    }

    @Test("phaseOffset shifts output without mutating phase")
    func phaseOffsetShiftsOutput() {
        let lfo = LFO(enabled: true, rateHz: 1.0, shape: .sine, phase: 0, sampleHoldValue: 0)
        lfo.phaseOffset = 0
        _ = lfo.tick(frames: 256, sampleRate: 44100, bpm: 120)
        let phaseBefore = lfo.phase

        lfo.phaseOffset = 0.5
        let outAfter = lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)
        let phaseAfter = lfo.phase

        #expect(phaseBefore == phaseAfter)
        let expected = sin((phaseBefore + 0.5) * 2 * .pi)
        #expect(abs(Double(outAfter) - expected) < 0.0001)
    }

    @Test("resetSyncedLFOPhases zeros phase on synced LFOs only")
    @MainActor
    func resetSyncedLFOPhases() {
        let engine = SequencerEngine()
        engine.lfos[0].rateMode = .free
        engine.lfos[0].phase = 0.7
        engine.lfos[1].rateMode = .sync
        engine.lfos[1].phase = 0.4
        engine.lfos[2].rateMode = .sync
        engine.lfos[2].phase = 0.9
        engine.lfos[3].rateMode = .free
        engine.lfos[3].phase = 0.2

        engine.resetSyncedLFOPhases()

        #expect(engine.lfos[0].phase == 0.7)   // free, untouched
        #expect(engine.lfos[1].phase == 0)     // synced, reset
        #expect(engine.lfos[2].phase == 0)     // synced, reset
        #expect(engine.lfos[3].phase == 0.2)   // free, untouched
    }
}
