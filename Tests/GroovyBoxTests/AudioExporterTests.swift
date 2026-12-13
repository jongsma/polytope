import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Export of hand-built patterns through `makeExportSnapshot` +
/// `OfflineRender.render` (`ExportTestSupport`): lengths, stems, FX vs
/// BYPASS FX, timbre drift and the pan law against the streamed voice.
@Suite("Audio Exporter Tests")
@MainActor
struct AudioExporterTests {

    @Test("Render produces correct sample count for 16 steps at 120 BPM")
    func renderLength() {
        let pattern = SequencerPattern()
        let result = ExportTestSupport.mix(pattern: pattern, trackIndices: [0], dry: true)
        let samplesPerStep = SequencerPosition.stepSamples(bpm: pattern.bpm)
        let expected = samplesPerStep * 16
        #expect(result.left.count == expected)
        #expect(result.right.count == expected)
    }

    @Test("Render with repetitions multiplies length")
    func renderRepetitions() {
        let pattern = SequencerPattern()
        let result1 = ExportTestSupport.mix(pattern: pattern, trackIndices: [0], dry: true)
        let result2 = ExportTestSupport.mix(pattern: pattern, trackIndices: [0],
                                            repetitions: 2, dry: true)
        #expect(result2.left.count == result1.left.count * 2)
    }

    @Test("Render with active step produces non-silent output")
    func renderWithStep() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = PitchSweepDrum()
        pattern.tracks[0].steps[0] = true
        let result = ExportTestSupport.mix(pattern: pattern, trackIndices: [0], dry: true)
        let peak = result.left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.001, "Active step should produce audio")
    }

    @Test("Stems mode produces separate buffers per track")
    func renderStems() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = PitchSweepDrum()
        pattern.tracks[1].engine = PitchSweepDrum()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[1].steps[4] = true
        let stems = ExportTestSupport.render(pattern: pattern, trackIndices: [0, 1], dry: true,
                                             output: .stems)
        #expect(stems.count == 2)
        #expect(stems[0].name == "kick")
        #expect(stems[1].name == "snare")
    }

    /// Snare on every step with a big FDN reverb (from the UI state, as the
    /// app sets it) and the default master bus.
    static func reverbSnare(_ engine: SequencerEngine, decay: Double, mix: Double) {
        var ui = engine.patternView.trackFX("snare")
        ui.reverbType = 1   // FDN
        ui.rvSize = 1.0
        ui.rvDecay = decay
        ui.rvDamping = 0.4
        ui.rvDiffusion = 0.65
        ui.rvMix = mix
        engine.patternView.setTrackFX("snare", ui)
    }

    static func everyStepSnare(velocity: Float) -> (SequencerPattern, Int) {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        let idx = pattern.trackIndex(for: "snare") ?? 1
        pattern.tracks[idx].engine = PitchSweepDrum()
        pattern.tracks[idx].steps = [Bool](repeating: true, count: Const.maxSteps)
        pattern.tracks[idx].velocities = [Float](repeating: velocity, count: Const.maxSteps)
        return (pattern, idx)
    }

    @Test("an export with FX differs from a BYPASS FX export")
    func exportWithFXDiffersFromBypass() {
        let (pattern, snareIdx) = Self.everyStepSnare(velocity: 0.8)
        let dry = ExportTestSupport.mix(pattern: pattern, trackIndices: [snareIdx], dry: true)
        let wet = ExportTestSupport.mix(pattern: pattern, trackIndices: [snareIdx], dry: false) {
            Self.reverbSnare($0, decay: 3.0, mix: 0.5)
        }

        #expect(wet.left.count == dry.left.count)

        // RMS of the difference must be clearly non-zero: the reverb
        // adds tail, the master bus changes the envelope. The BYPASS FX
        // export is the baseline; with FX it should diverge measurably.
        var sumSq: Float = 0
        for i in 0..<dry.left.count {
            let d = wet.left[i] - dry.left[i]
            sumSq += d * d
        }
        let rmsDiff = (sumSq / Float(dry.left.count)).squareRoot()
        #expect(rmsDiff > 0.01,
                "FX render should differ from bypass: rmsDiff=\(rmsDiff)")
    }

    @Test("an export with FX stays finite and within soft-clip bounds", arguments: ExportTail.allCases)
    func exportWithFXIsFiniteAndBounded(tail: ExportTail) {
        let (pattern, snareIdx) = Self.everyStepSnare(velocity: 1.0)
        let buffer = ExportTestSupport.mix(pattern: pattern, trackIndices: [snareIdx], dry: false,
                                           tail: tail) {
            Self.reverbSnare($0, decay: 6.0, mix: 0.8)
        }

        #expect(buffer.left.allSatisfy { $0.isFinite }, "non-finite sample")
        #expect(buffer.right.allSatisfy { $0.isFinite }, "non-finite sample")
        let peakL = buffer.left.map { abs($0) }.max() ?? 0
        let peakR = buffer.right.map { abs($0) }.max() ?? 0
        // Soft-clip ceiling is 0.98; allow a tiny margin for rounding.
        #expect(peakL <= 1.0, "left peak \(peakL) exceeds soft-clip ceiling")
        #expect(peakR <= 1.0, "right peak \(peakR) exceeds soft-clip ceiling")
    }

    @Test("two consecutive exports of one engine are bit-identical (synced and no LFOs)")
    func consecutiveExportsAreIdentical() {
        let (pattern, snareIdx) = Self.everyStepSnare(velocity: 0.8)
        let engine = SequencerEngine()
        let publisher = engine.attachSetupPublisher()
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        Self.reverbSnare(engine, decay: 3.0, mix: 0.5)
        var ui = engine.patternView.trackFX("snare")
        ui.delayType = 1
        ui.filterOn = true
        ui.filterFreq = 900
        engine.patternView.setTrackFX("snare", ui)
        engine.applyAllTrackFX()
        let lfo = engine.lfos[0]
        lfo.enabled = true
        lfo.rateMode = .sync
        lfo.division = .half
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: snareIdx, kind: .filterFreq),
                                   amount: 0.5)]
        func once(_ tail: ExportTail) -> StereoBuffer {
            let snap = engine.makeExportSnapshot(dry: false)
            snap.pattern = pattern
            return OfflineRender.render(snap, trackIndices: [snareIdx], steps: 16,
                                        repetitions: 1, tail: tail, output: .mix)[0]
        }
        for tail in ExportTail.allCases {
            let a = once(tail), b = once(tail)
            #expect(Self.peak(a.left) > 0.01)
            #expect(a.left == b.left && a.right == b.right, "\(tail): consecutive exports differ")
        }
    }

    static func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }

    // MARK: - Timbre drift

    /// Kick running `PitchSweepDrum` (streamed, seeded, so deterministic) as
    /// a multi-stem track, groove zeroed so hits land exactly on the step grid.
    private func driftPattern(stemA: [Int], stemB: [Int], drift: Float) -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.grooveOffsets = [Double](repeating: 0, count: Const.maxSteps)
        var t = pattern.tracks[0]
        t.engine = PitchSweepDrum()
        t.timbreDrift = drift
        t.panSpread = 0.6
        var a = [Bool](repeating: false, count: 16)
        var b = [Bool](repeating: false, count: 16)
        for i in stemA { a[i] = true }
        for i in stemB { b[i] = true }
        t.stemA = a
        t.stemB = b
        t.steps = zip(a, b).map { $0 || $1 }
        // The expected hits below are at full velocity.
        t.velocities = [Float](repeating: 1.0, count: Const.maxSteps)
        pattern.tracks[0] = t
        return pattern
    }

    private func renderDrift(_ pattern: SequencerPattern) -> StereoBuffer {
        ExportTestSupport.mix(pattern: pattern, trackIndices: [0], dry: true)
    }

    /// One calibrated hit of the track-0 setup's base params, as the
    /// streamed voice renders the track's hit `k` (bank seed k and its
    /// level scale, A8; no note), at velocity 1.
    private func streamedHit(_ setup: GDSPTrackSetup, k: Int = 0, frames: Int) -> [Float] {
        var p = setup.base
        var out = [Float](repeating: 0, count: frames)
        let gain = withUnsafeBytes(of: setup.gain) { $0.bindMemory(to: Float.self)[0] }
        let scale = withUnsafeBytes(of: setup.seedScale) { $0.bindMemory(to: Float.self)[k] }
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(setup.engine, &p, 0, k == 0 ? gain : gain * scale,
                                StreamedEngines.bankSeed(track: 0, k: k),
                                Int32(Const.sampleRate), b.baseAddress!, Int32(frames))
        }
        return out
    }

    private func maxDiff(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
        zip(a, b).map { abs($0 - $1) }.max() ?? 0
    }

    @Test("Separate stem hits play the base params at drift 0 and diverge with drift")
    func driftSeparateHits() {
        let sps = SequencerPosition.stepSamples(bpm: 120)
        let window = 8 * sps
        let n = 8192
        for (drift, shouldMatch) in [(Float(0), true), (Float(0.8), false)] {
            let pattern = driftPattern(stemA: [0], stemB: [8], drift: drift)
            let setups = makeStreamedSetups(pattern: pattern)
            let out = ExportTestSupport.mix(pattern: pattern, trackIndices: [0], setups: setups, dry: true)
            // Stem A hard-ish left at step 0 (the track's hit 0), stem B
            // hard-ish right at step 8 (hit 1, A8): each channel at full
            // level through the soft clip.
            let hitA = streamedHit(setups[0], k: 0, frames: n).map { gdsp_portable_tanh($0) * Const.softClipCeiling }
            let hitB = streamedHit(setups[0], k: 1, frames: n).map { gdsp_portable_tanh($0) * Const.softClipCeiling }
            #expect(maxDiff(out.left[0..<n], hitA[...]) < 1e-6, "stem A plays hit 0")
            let d = maxDiff(out.right[window..<(window + n)], hitB[...])
            if shouldMatch {
                #expect(d < 1e-6, "drift 0 stem B plays the base params on its own seed, diff \(d)")
                #expect(maxDiff(out.left[0..<window], out.right[window..<(2 * window)]) > 1e-3,
                        "per-hit noise: stems A and B differ")
            } else {
                #expect(d > 1e-3, "drifted stem B should differ from stem A, diff \(d)")
            }
        }
    }

    @Test("Coincident stem hits match live playback: two voices, opposite pans")
    func driftCoincidentHits() {
        let pattern = driftPattern(stemA: [0], stemB: [0], drift: 0)
        let setups = makeStreamedSetups(pattern: pattern)
        let out = ExportTestSupport.mix(pattern: pattern, trackIndices: [0], setups: setups,
                                        dry: true)
        // Per-hit noise (A8): stem A is the track's hit 0, stem B hit 1.
        #expect(maxDiff(out.left[...], out.right[...]) > 1e-3, "the stems play different noise")

        // Live pan law per voice: L = min(1, 1 - pan), R = min(1, 1 + pan).
        // Stem A at -spread (L 1, R 1 - spread), stem B at +spread
        // (L 1 - spread, R 1).
        let hitA = streamedHit(setups[0], k: 0, frames: 8192)
        let hitB = streamedHit(setups[0], k: 1, frames: 8192)
        let spread = pattern.tracks[0].panSpread
        let near = min(1, 1 + spread), far = min(1, 1 - spread)
        var worst: Float = 0
        for i in 0..<hitA.count {
            let left = gdsp_portable_tanh(hitA[i] * near + hitB[i] * far) * Const.softClipCeiling
            let right = gdsp_portable_tanh(hitA[i] * far + hitB[i] * near) * Const.softClipCeiling
            worst = max(worst, abs(out.left[i] - left), abs(out.right[i] - right))
        }
        #expect(worst < 1e-6, "coincident hit should sum both voices, diff \(worst)")

        let drifted = renderDrift(driftPattern(stemA: [0], stemB: [0], drift: 0.8))
        #expect(maxDiff(drifted.left[...], drifted.right[...]) > 1e-3)
    }

    @Test("A multi-stem step with neither stem active is silent, as in live playback")
    func noStemNoSound() {
        var pattern = driftPattern(stemA: [0], stemB: [8], drift: 0)
        pattern.tracks[0].steps[4] = true
        let out = renderDrift(pattern)
        let sps = SequencerPosition.stepSamples(bpm: 120)
        // Step 0's hit has decayed to silence well before step 4 ends
        // (trimmed tail), so the step 4..8 window only holds step 4 output.
        let peak = out.left[(4 * sps)..<(8 * sps)].map { abs($0) }.max() ?? 0
        let peakFirst = out.left[0..<(4 * sps)].map { abs($0) }.max() ?? 0
        #expect(peakFirst > 0.01)
        #expect(peak < 0.01 * peakFirst)
    }

    // MARK: - Single-stem pan

    /// Kick as a single-stem track (no stems) with one hit at step 0.
    private func pannedPattern(pan: Float) -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.grooveOffsets = [Double](repeating: 0, count: Const.maxSteps)
        var t = pattern.tracks[0]
        t.engine = PitchSweepDrum()
        t.pan = pan
        t.steps = [Bool](repeating: false, count: 16)
        t.steps[0] = true
        // The expected hit below is at full velocity.
        t.velocities = [Float](repeating: 1.0, count: Const.maxSteps)
        t.stemA = nil
        t.stemB = nil
        pattern.tracks[0] = t
        return pattern
    }

    @Test("Single-stem track exports at its pan, matching the live pan law")
    func singleStemPan() {
        let pattern = pannedPattern(pan: -0.5)
        let setups = makeStreamedSetups(pattern: pattern)
        let out = ExportTestSupport.mix(pattern: pattern, trackIndices: [0], setups: setups,
                                        dry: true)

        // Live pan law per voice: L = min(1, 1 - pan), R = min(1, 1 + pan).
        let plain = streamedHit(setups[0], frames: 8192)
        let pan = pattern.tracks[0].pan
        let gainL = min(1, 1 - pan), gainR = min(1, 1 + pan)
        var worstL: Float = 0, worstR: Float = 0
        for i in 0..<plain.count {
            let expectedL = gdsp_portable_tanh(plain[i] * gainL) * Const.softClipCeiling
            let expectedR = gdsp_portable_tanh(plain[i] * gainR) * Const.softClipCeiling
            worstL = max(worstL, abs(out.left[i] - expectedL))
            worstR = max(worstR, abs(out.right[i] - expectedR))
        }
        #expect(worstL < 1e-6, "left channel off the live pan law, diff \(worstL)")
        #expect(worstR < 1e-6, "right channel off the live pan law, diff \(worstR)")

        let peakL = out.left.map { abs($0) }.max() ?? 0
        let peakR = out.right.map { abs($0) }.max() ?? 0
        #expect(peakL > 1.5 * peakR, "pan -0.5 should lean left: L \(peakL), R \(peakR)")
    }

    @Test("Hard-right single-stem track exports with a silent left channel")
    func singleStemHardRight() {
        let out = renderDrift(pannedPattern(pan: 1))
        let peakL = out.left.map { abs($0) }.max() ?? 0
        let peakR = out.right.map { abs($0) }.max() ?? 0
        #expect(peakR > 0.01)
        #expect(peakL < 1e-6)
    }
}
