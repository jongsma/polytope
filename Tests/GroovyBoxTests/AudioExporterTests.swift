import Testing
import Foundation
@testable import GroovyBox

@Suite("Audio Exporter Tests")
struct AudioExporterTests {

    @Test("Render produces correct sample count for 16 steps at 120 BPM")
    func renderLength() {
        let pattern = SequencerPattern()
        let cache = makeSampleCache(pattern: pattern)
        let result = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        let samplesPerStep = Int(round(Double(Const.sampleRate) * 60.0 / pattern.bpm / 4.0))
        let expected = samplesPerStep * 16
        #expect(result.left.count == expected)
        #expect(result.right.count == expected)
    }

    @Test("Render with repetitions multiplies length")
    func renderRepetitions() {
        let pattern = SequencerPattern()
        let cache = makeSampleCache(pattern: pattern)
        let result1 = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        let result2 = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 2
        )
        #expect(result2.left.count == result1.left.count * 2)
    }

    @Test("Render with active step produces non-silent output")
    func renderWithStep() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        let cache = makeSampleCache(pattern: pattern)
        let result = AudioExporter.render(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0],
            steps: 16,
            repetitions: 1
        )
        let peak = result.left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.001, "Active step should produce audio")
    }

    @Test("Stems mode produces separate buffers per track")
    func renderStems() {
        var pattern = SequencerPattern()
        pattern.tracks[0].steps[0] = true
        pattern.tracks[1].steps[4] = true
        let cache = makeSampleCache(pattern: pattern)
        let stems = AudioExporter.renderStems(
            pattern: pattern,
            sampleCache: cache,
            trackIndices: [0, 1],
            steps: 16,
            repetitions: 1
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
            pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
            pattern.tracks[idx].velocities = [Float](repeating: 0.8, count: pattern.stepCount)
        }
        pattern.recomputeGrooveSamples(stepSamples: 0)

        // Real sample cache, rendered synchronously.
        let cache = SampleCache()
        var userParams: [String: [String: Double]] = [:]
        for track in pattern.tracks {
            userParams[track.name] = track.engine.defaultParams
        }
        cache.renderAll(tracks: pattern.tracks, userParams: userParams)

        let snareIdx = pattern.trackIndex(for: "snare") ?? 1
        let indices = [snareIdx]

        // Dry render.
        let dry = AudioExporter.render(
            pattern: pattern, sampleCache: cache,
            trackIndices: indices, steps: 16, repetitions: 1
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
            pattern: pattern, sampleCache: cache,
            trackIndices: indices, steps: 16, repetitions: 1,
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
            pattern.tracks[idx].steps = [Bool](repeating: true, count: pattern.stepCount)
            pattern.tracks[idx].velocities = [Float](repeating: 1.0, count: pattern.stepCount)
        }
        pattern.recomputeGrooveSamples(stepSamples: 0)

        let cache = SampleCache()
        var userParams: [String: [String: Double]] = [:]
        for track in pattern.tracks {
            userParams[track.name] = track.engine.defaultParams
        }
        cache.renderAll(tracks: pattern.tracks, userParams: userParams)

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
            pattern: pattern, sampleCache: cache,
            trackIndices: indices, steps: 16, repetitions: 1,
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

    private func makeSampleCache(pattern: SequencerPattern) -> SampleCache {
        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        return cache
    }
}
