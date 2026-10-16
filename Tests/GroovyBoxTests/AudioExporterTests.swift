import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Audio Exporter Tests")
struct AudioExporterTests {

    @Test("Render produces correct sample count for 16 steps at 120 BPM")
    func renderLength() {
        let pattern = SequencerPattern()
        let setups = makeStreamedSetups(pattern: pattern)
        let result = AudioExporter.render(
            pattern: pattern,
            trackIndices: [0],
            steps: 16,
            repetitions: 1,
            setups: setups
        )
        let samplesPerStep = Int(round(Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0))
        let expected = samplesPerStep * 16
        #expect(result.left.count == expected)
        #expect(result.right.count == expected)
    }

    @Test("Render with repetitions multiplies length")
    func renderRepetitions() {
        let pattern = SequencerPattern()
        let setups = makeStreamedSetups(pattern: pattern)
        let result1 = AudioExporter.render(
            pattern: pattern,
            trackIndices: [0],
            steps: 16,
            repetitions: 1,
            setups: setups
        )
        let result2 = AudioExporter.render(
            pattern: pattern,
            trackIndices: [0],
            steps: 16,
            repetitions: 2,
            setups: setups
        )
        #expect(result2.left.count == result1.left.count * 2)
    }

    @Test("Render with active step produces non-silent output")
    func renderWithStep() {
        var pattern = SequencerPattern()
        pattern.tracks[0].engine = PitchSweepDrum()
        pattern.tracks[0].steps[0] = true
        let setups = makeStreamedSetups(pattern: pattern)
        let result = AudioExporter.render(
            pattern: pattern,
            trackIndices: [0],
            steps: 16,
            repetitions: 1,
            setups: setups
        )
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
        let setups = makeStreamedSetups(pattern: pattern)
        let stems = AudioExporter.renderStems(
            pattern: pattern,
            trackIndices: [0, 1],
            steps: 16,
            repetitions: 1,
            setups: setups
        )
        #expect(stems.count == 2)
        #expect(stems[0].name == "kick")
        #expect(stems[1].name == "snare")
    }

    @Test("renderWithFX produces different output from bypass render")
    func exportWithFXDiffersFromBypass() {
        // Build a simple pattern with snare hits on every step.
        var pattern = SequencerPattern()
        pattern.bpm = 120
        if let idx = pattern.trackIndex(for: "snare") {
            pattern.tracks[idx].engine = PitchSweepDrum()
            pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
            pattern.tracks[idx].velocities = [Float](repeating: 0.8, count: pattern.stepCount)
        }
        pattern.recomputeGrooveSamples(stepSamples: 0)

        let setups = makeStreamedSetups(pattern: pattern)

        let snareIdx = pattern.trackIndex(for: "snare") ?? 1
        let indices = [snareIdx]

        // Dry render.
        let dry = AudioExporter.render(
            pattern: pattern,
            trackIndices: indices, steps: 16, repetitions: 1,
            setups: setups
        )

        // With-FX render: give the snare a healthy FDN reverb.
        var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
        let trackDelays = (0..<pattern.tracks.count).map { _ in DelayProcessor() }
        let trackReverbs = (0..<pattern.tracks.count).map { _ in ReverbProcessor() }
        trackReverbs[snareIdx].updateType(1, sampleRate: Const.sampleRate)  // FDN
        trackReverbs[snareIdx].updateParams([
            "rv_size": 1.0, "rv_decay": 3.0, "rv_damping": 0.4,
            "rv_diffusion": 0.65, "rv_mix": 0.5
        ])
        var masterFX = FXState()
        let masterBusChain = MasterBusChain()
        masterBusChain.effects = [BusCompressor(), BusLimiter()]
        masterBusChain.updateParams([
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0,
            "lim_ceiling": -0.3
        ])

        let wet = AudioExporter.renderWithFX(
            pattern: pattern,
            trackIndices: indices, steps: 16, repetitions: 1,
            setups: setups,
            trackFX: &trackFX, trackDelays: trackDelays,
            trackReverbs: trackReverbs, masterFX: &masterFX,
            masterBusChain: masterBusChain, sampleRate: Const.sampleRate
        )

        #expect(wet.left.count == dry.left.count)

        // RMS of the difference must be clearly non-zero: the reverb
        // adds tail, the compressor changes envelope. bypass-FX path
        // is the baseline; with-FX should diverge measurably.
        var sumSq: Float = 0
        for i in 0..<dry.left.count {
            let d = wet.left[i] - dry.left[i]
            sumSq += d * d
        }
        let rmsDiff = (sumSq / Float(dry.left.count)).squareRoot()
        #expect(rmsDiff > 0.01,
                "FX render should differ from bypass: rmsDiff=\(rmsDiff)")
    }

    @Test("renderWithFX output stays finite and within soft-clip bounds")
    func exportWithFXIsFiniteAndBounded() {
        var pattern = SequencerPattern()
        pattern.bpm = 120
        if let idx = pattern.trackIndex(for: "snare") {
            pattern.tracks[idx].engine = PitchSweepDrum()
            pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
            pattern.tracks[idx].velocities = [Float](repeating: 1.0, count: pattern.stepCount)
        }
        pattern.recomputeGrooveSamples(stepSamples: 0)

        let setups = makeStreamedSetups(pattern: pattern)

        let snareIdx = pattern.trackIndex(for: "snare") ?? 1
        let indices = [snareIdx]

        var trackFX = (0..<pattern.tracks.count).map { _ in FXState() }
        let trackDelays = (0..<pattern.tracks.count).map { _ in DelayProcessor() }
        let trackReverbs = (0..<pattern.tracks.count).map { _ in ReverbProcessor() }
        trackReverbs[snareIdx].updateType(1, sampleRate: Const.sampleRate)
        trackReverbs[snareIdx].updateParams([
            "rv_decay": 6.0, "rv_mix": 0.8
        ])
        var masterFX = FXState()
        let masterBusChain = MasterBusChain()
        masterBusChain.effects = [BusCompressor(), BusLimiter()]

        let buffer = AudioExporter.renderWithFX(
            pattern: pattern,
            trackIndices: indices, steps: 16, repetitions: 1,
            setups: setups,
            trackFX: &trackFX, trackDelays: trackDelays,
            trackReverbs: trackReverbs, masterFX: &masterFX,
            masterBusChain: masterBusChain, sampleRate: Const.sampleRate
        )

        for v in buffer.left { #expect(v.isFinite, "non-finite sample") }
        for v in buffer.right { #expect(v.isFinite, "non-finite sample") }
        let peakL = buffer.left.map { abs($0) }.max() ?? 0
        let peakR = buffer.right.map { abs($0) }.max() ?? 0
        // Soft-clip ceiling is 0.98; allow a tiny margin for rounding.
        #expect(peakL <= 1.0, "left peak \(peakL) exceeds soft-clip ceiling")
        #expect(peakR <= 1.0, "right peak \(peakR) exceeds soft-clip ceiling")
    }

    // MARK: - Timbre drift

    /// Kick running `PitchSweepDrum` (streamed, seeded, so deterministic) as
    /// a multi-stem track, groove zeroed so hits land exactly on the step grid.
    private func driftPattern(stemA: [Int], stemB: [Int], drift: Float) -> SequencerPattern {
        var pattern = SequencerPattern()
        pattern.grooveOffsets = [Double](repeating: 0, count: pattern.stepCount)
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
        pattern.tracks[0] = t
        return pattern
    }

    private func renderDrift(_ pattern: SequencerPattern) -> StereoBuffer {
        let setups = makeStreamedSetups(pattern: pattern)
        return AudioExporter.render(pattern: pattern,
                                    trackIndices: [0], steps: 16, repetitions: 1,
                                    setups: setups)
    }

    /// One calibrated hit of the track-0 setup's base params, as the
    /// streamed voice renders it (seed 0x5EED, no note), at velocity 1.
    private func streamedHit(_ setup: GDSPTrackSetup, frames: Int) -> [Float] {
        var p = setup.base
        var out = [Float](repeating: 0, count: frames)
        let gain = withUnsafeBytes(of: setup.gain) { $0.bindMemory(to: Float.self)[0] }
        out.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(setup.engine, &p, 0, gain, StreamedEngines.calibrationSeed,
                                Int32(Const.sampleRate), b.baseAddress!, Int32(frames))
        }
        return out
    }

    private func maxDiff(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Float {
        zip(a, b).map { abs($0 - $1) }.max() ?? 0
    }

    @Test("Separate stem hits mirror each other at drift 0 and diverge with drift")
    func driftSeparateHits() {
        let sps = Int(round(Double(Const.sampleRate) * 60.0 / 120.0 / 4.0))
        let window = 8 * sps
        for (drift, shouldMatch) in [(Float(0), true), (Float(0.8), false)] {
            let out = renderDrift(driftPattern(stemA: [0], stemB: [8], drift: drift))
            // Stem A hard-ish left at step 0, stem B hard-ish right at step 8:
            // left channel of A vs right channel of B.
            let d = maxDiff(out.left[0..<window], out.right[window..<(2 * window)])
            if shouldMatch {
                #expect(d < 1e-6, "drift 0 stems should be mirror images, diff \(d)")
            } else {
                #expect(d > 1e-3, "drifted stem B should differ from stem A, diff \(d)")
            }
        }
    }

    @Test("Coincident stem hits match live playback: two voices, opposite pans")
    func driftCoincidentHits() {
        let pattern = driftPattern(stemA: [0], stemB: [0], drift: 0)
        let setups = makeStreamedSetups(pattern: pattern)
        let out = AudioExporter.render(pattern: pattern,
                                       trackIndices: [0], steps: 16, repetitions: 1,
                                       setups: setups)
        #expect(maxDiff(out.left[...], out.right[...]) < 1e-6)

        // Live pan law per voice: L = min(1, 1 - pan), R = min(1, 1 + pan).
        // Stem A at -spread plus stem B at +spread gives 1 + (1 - spread)
        // on each channel.
        let plain = streamedHit(setups[0], frames: 8192)
        let spread = pattern.tracks[0].panSpread
        let channelGain = min(1, 1 + spread) + min(1, 1 - spread)
        var worst: Float = 0
        for i in 0..<plain.count {
            let expected = tanh(plain[i] * channelGain) * Const.softClipCeiling
            worst = max(worst, abs(out.left[i] - expected))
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
        let sps = Int(round(Double(Const.sampleRate) * 60.0 / 120.0 / 4.0))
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
        pattern.grooveOffsets = [Double](repeating: 0, count: pattern.stepCount)
        var t = pattern.tracks[0]
        t.engine = PitchSweepDrum()
        t.pan = pan
        t.steps = [Bool](repeating: false, count: 16)
        t.steps[0] = true
        t.stemA = nil
        t.stemB = nil
        pattern.tracks[0] = t
        return pattern
    }

    @Test("Single-stem track exports at its pan, matching the live pan law")
    func singleStemPan() {
        let pattern = pannedPattern(pan: -0.5)
        let setups = makeStreamedSetups(pattern: pattern)
        let out = AudioExporter.render(pattern: pattern,
                                       trackIndices: [0], steps: 16, repetitions: 1,
                                       setups: setups)

        // Live pan law per voice: L = min(1, 1 - pan), R = min(1, 1 + pan).
        let plain = streamedHit(setups[0], frames: 8192)
        let pan = pattern.tracks[0].pan
        let gainL = min(1, 1 - pan), gainR = min(1, 1 + pan)
        var worstL: Float = 0, worstR: Float = 0
        for i in 0..<plain.count {
            let expectedL = tanh(plain[i] * gainL) * Const.softClipCeiling
            let expectedR = tanh(plain[i] * gainR) * Const.softClipCeiling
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

    /// The streamed setups a publisher publishes for `pattern`: what the
    /// exporter renders every track from.
    private func makeStreamedSetups(pattern: SequencerPattern) -> [GDSPTrackSetup] {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: pattern.tracks, userParams: [:])
        publisher.waitUntilIdle()
        return streaming.lastSetups
    }
}
