import Testing
import Foundation
@testable import GroovyBox

@Suite("LFO preview curve")
struct LFOPreviewTests {

    /// Cycles in a curve: count rising zero crossings of a bipolar sine.
    private func risingCrossings(_ v: [Double]) -> Int {
        zip(v, v.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
    }

    @Test("synced cycles per bar do not depend on tempo")
    func syncedCycles() {
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .quarter, bpm: 120) == 4)
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .bars1, bpm: 90) == 1)
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .bars4, bpm: 200) == 0.25)
        #expect(LFOPreview.cyclesPerBar(rateMode: .sync, rateHz: 1, division: .thirtySecond, bpm: 60) == 32)
    }

    @Test("free cycles per bar = rateHz x bar seconds; invalid tempo gives 0")
    func freeCycles() {
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 1, division: .quarter, bpm: 120) == 2)
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 20, division: .quarter, bpm: 40) == 120)
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 1, division: .quarter, bpm: 0) == 0)
        #expect(LFOPreview.cyclesPerBar(rateMode: .free, rateHz: 1, division: .quarter, bpm: .nan) == 0)
    }

    @Test("a 1/4 sine draws four cycles in the bar")
    func fourCycles() {
        let v = LFOPreview.curve(shape: .sine, polarity: .bipolar, phaseOffset: 0.5,
                                 cyclesPerBar: 4, phaseAtPlayhead: 0, playhead: 0, points: 4001)
        // Phase offset 0.5 starts the sine at 0 going down, so each cycle
        // has exactly one rising crossing inside the bar.
        #expect(risingCrossings(v) == 4)
    }

    @Test("BI spans -1...1, UNI spans 0...1 with the same shape")
    func polarityRange() {
        let bi = LFOPreview.curve(shape: .triangle, polarity: .bipolar, phaseOffset: 0,
                                  cyclesPerBar: 1, phaseAtPlayhead: 0, playhead: 0, points: 1001)
        let uni = LFOPreview.curve(shape: .triangle, polarity: .unipolar, phaseOffset: 0,
                                   cyclesPerBar: 1, phaseAtPlayhead: 0, playhead: 0, points: 1001)
        #expect(abs(bi.min()! + 1) < 1e-9 && abs(bi.max()! - 1) < 1e-9)
        #expect(abs(uni.min()!) < 1e-9 && abs(uni.max()! - 1) < 1e-9)
        for (b, u) in zip(bi, uni) { #expect(abs((b + 1) / 2 - u) < 1e-12) }
    }

    @Test("phase offset shifts the curve by that fraction of a cycle")
    func phaseShift() {
        let a = LFOPreview.curve(shape: .saw, polarity: .bipolar, phaseOffset: 0.25,
                                 cyclesPerBar: 1, phaseAtPlayhead: 0, playhead: 0, points: 401)
        let b = LFOPreview.curve(shape: .saw, polarity: .bipolar, phaseOffset: 0,
                                 cyclesPerBar: 1, phaseAtPlayhead: 0.25, playhead: 0, points: 401)
        #expect(a == b)
        #expect(abs(a[0] - LFOShape.saw.output(phase: 0.25, held: 0)) < 1e-12)
    }

    @Test("the value at the playhead is the LFO output at the live phase")
    func playheadAlignment() {
        let points = 1001
        let playhead = 0.6   // x of sample 600
        for shape in [LFOShape.sine, .triangle, .saw, .square] {
            let v = LFOPreview.curve(shape: shape, polarity: .bipolar, phaseOffset: 0.1,
                                     cyclesPerBar: 3, phaseAtPlayhead: 0.37, playhead: playhead,
                                     points: points)
            let expected = shape.output(phase: (0.37 + 0.1).truncatingRemainder(dividingBy: 1), held: 0)
            #expect(abs(v[600] - expected) < 1e-9, "\(shape)")
        }
    }

    @Test("the shared evaluator matches LFO.tick for every shape")
    func shapeParity() {
        for shape in [LFOShape.sine, .triangle, .saw, .square] {
            for p in stride(from: 0.0, to: 1.0, by: 0.0625) {
                let lfo = LFO(enabled: true, rateHz: 1, shape: shape, phase: p, sampleHoldValue: 0)
                let tick = lfo.tick(frames: 0, sampleRate: 44100, bpm: 120)
                #expect(tick == Float(shape.output(phase: p, held: 0)), "\(shape) at \(p)")
            }
        }
        let sh = LFO(enabled: true, rateHz: 1, shape: .sampleHold, phase: 0.3, sampleHoldValue: 0.42)
        #expect(sh.tick(frames: 0, sampleRate: 44100, bpm: 120) == Float(LFOShape.sampleHold.output(phase: 0.3, held: Double(Float(0.42)))))
    }

    @Test("S&H example is deterministic, one level per cycle, stable as the live phase wraps")
    func sampleHold() {
        #expect(LFOPreview.sampleHoldExample(3) == LFOPreview.sampleHoldExample(3))
        #expect((0..<64).allSatisfy { abs(LFOPreview.sampleHoldExample($0)) <= 1 })
        let v = LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                                 cyclesPerBar: 4, phaseAtPlayhead: 0, playhead: 0, points: 401)
        // Four flat steps: at most 4 changes of value across the bar (the
        // last point, x = 1, already starts the next cycle).
        let changes = zip(v, v.dropFirst()).filter { $0 != $1 }.count
        #expect(changes >= 1 && changes <= 4)
        // The same bar seen with the playhead later and the live phase
        // wrapped (0.75 at playhead 3/16 -> 0.0 at playhead 1/4, at 4
        // cycles per bar) draws the same staircase (ruling P7). The values
        // are exact in binary, so the bar start is exactly 0 and then -1.
        let before = LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                                      cyclesPerBar: 4, phaseAtPlayhead: 0.75, playhead: 0.1875, points: 401)
        let after = LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                                     cyclesPerBar: 4, phaseAtPlayhead: 0.0, playhead: 0.25, points: 401)
        #expect(before == after)
    }

    @Test("stopped: with the playhead at 0 the curve starts at the given phase")
    func stopped() {
        let v = LFOPreview.curve(shape: .triangle, polarity: .bipolar, phaseOffset: 0,
                                 cyclesPerBar: 2, phaseAtPlayhead: 0.25, playhead: 0, points: 101)
        #expect(abs(v[0] - LFOShape.triangle.output(phase: 0.25, held: 0)) < 1e-12)
    }

    @Test("dense or degenerate input keeps a fixed, finite point count (Review Focus 3)")
    func boundedAndFinite() {
        for c in [0.0, 0.1, 120.0, 1e6] {
            let v = LFOPreview.curve(shape: .sine, polarity: .unipolar, phaseOffset: 0.9,
                                     cyclesPerBar: c, phaseAtPlayhead: 0.5, playhead: 0.9)
            #expect(v.count == LFOPreview.pointCount)
            #expect(v.allSatisfy { $0.isFinite })
        }
        let nan = LFOPreview.curve(shape: .sine, polarity: .bipolar, phaseOffset: 0,
                                   cyclesPerBar: .nan, phaseAtPlayhead: 0, playhead: 0)
        #expect(nan.allSatisfy { $0.isFinite })
    }

    @Test("S&H staircase is stable when the bar start sits on an integer (float noise)")
    func sampleHoldBarStartNoise() {
        // playhead 0, so barStart == phaseAtPlayhead. Synced LFOs at some
        // tempos land exactly on an integer; noise must not shift a cycle.
        func curve(_ p: Double) -> [Double] {
            LFOPreview.curve(shape: .sampleHold, polarity: .bipolar, phaseOffset: 0,
                             cyclesPerBar: 4, phaseAtPlayhead: p, playhead: 0, points: 401)
        }
        let exact = curve(3)
        #expect(curve(3 - 1e-15) == exact)
        #expect(curve(3 + 1e-15) == exact)
    }
}
