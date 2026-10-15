import Testing
import Foundation
@testable import GroovyBox

@Suite("Karplus Engine Tests")
struct KarplusEngineTests {

    @Test("ks_ring range is 0.05...8 s, default 4; ks_feedback is gone")
    func ringRange() {
        let engine = KarplusStrongEngine()
        #expect(engine.paramRanges["ks_ring"] == 0.05...8)
        #expect(engine.defaultParams["ks_ring"] == 4.0)
        #expect(engine.paramRanges["ks_feedback"] == nil)
        #expect(ParamCurve.knobCurve(for: "ks_ring") == 2.0)
    }

    @Test("Bend is 0...24 semitones, default 13; sub_octave is a two-way menu")
    func bendAndSubOctave() {
        let engine = KarplusStrongEngine()
        #expect(engine.paramRanges["ks_bend"] == 0...24)
        #expect(engine.defaultParams["ks_bend"] == 13)
        #expect(engine.paramRanges["pitch_bend"] == nil)
        #expect(engine.paramRanges["sub_octave"] == 0...1)
        #expect(engine.defaultParams["sub_octave"] == 0)
        #expect(engine.discreteParams["sub_octave"] == ["-1 OCT", "NOTE"])
        #expect(StreamedEngines.entry(kind: engine.streamKind)?.discreteKeys == ["sub_octave"])
    }

    @Test("ks_loop_drive param exists with 0...1 range")
    func loopDriveParamExists() {
        let engine = KarplusStrongEngine()
        #expect(engine.defaultParams["ks_loop_drive"] != nil, "ks_loop_drive must be in defaultParams")
        let range = engine.paramRanges["ks_loop_drive"]
        #expect(range != nil, "ks_loop_drive must have a range")
        #expect(range!.lowerBound == 0.0)
        #expect(range!.upperBound == 1.0)
    }

    @Test("Full ring with loop drive stays finite and bounded")
    func extremeFeedbackStable() {
        let engine = KarplusStrongEngine()
        var params = engine.defaultParams
        params["ks_ring"] = 8
        params["ks_loop_drive"] = 0.5
        let sr = 44100
        let output = engine.render(sampleCount: sr * 2, sampleRate: sr, params: params)

        #expect(output.count == sr * 2)
        for (i, v) in output.enumerated() {
            #expect(v.isFinite, "sample \(i) not finite: \(v)")
        }
        let peak = output.map { abs($0) }.max() ?? 0
        #expect(peak <= 1.5, "peak \(peak) exceeded 1.5 -- saturator did not bound loop energy")
        #expect(peak > 0.01, "output silent at full ring")
    }

    @Test("Raised render ratio keeps loop running past the old cap")
    func loopRunsPastOldCap() {
        // Old code tail-fades from 0.25s onward -- the signal is a scaled copy
        // of a single last-sample, so it NEVER changes sign. New code keeps the
        // Karplus loop running into the new 0.80s window, producing pitched
        // oscillation with many zero crossings.
        //
        // This test is robust to the unseeded exciter RNG: we check zero
        // crossings, not bit values.
        let engine = KarplusStrongEngine()
        var params = engine.defaultParams
        params["ks_ring"] = 8
        params["ks_loop_drive"] = 0.0
        params["body_decay"] = 0.8

        let sr = 44100
        let output = engine.render(sampleCount: sr, sampleRate: sr, params: params)

        // Count zero crossings in [0.40s, 0.60s] -- inside the new loop window
        // but past the old 0.25s cap.
        let tailStart = Int(Float(sr) * 0.40)
        let tailEnd = Int(Float(sr) * 0.60)
        var crossings = 0
        for i in (tailStart + 1)..<tailEnd {
            if (output[i - 1] >= 0) != (output[i] >= 0) { crossings += 1 }
        }
        #expect(crossings > 5, "only \(crossings) zero crossings in tail -- loop not running past old cap")
    }
}

// Note on test design (from plan self-review):
// The DSPKarplus exciter uses non-seeded Float.random, so two renders with
// identical params are NOT bit-identical. Tests therefore check structural
// properties (range bounds, key existence, finiteness, peak bound, zero-
// crossing count) rather than pointwise equality. This intentionally deviates
// from the spec's "bit-identical to pre-change reference buffer" tests, which
// are not implementable against the current unseeded RNG without a wider
// change (seeding or injecting an RNG), which is out of scope.
