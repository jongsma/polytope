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

    private func makeSampleCache(pattern: SequencerPattern) -> SampleCache {
        let cache = SampleCache()
        cache.renderAll(tracks: pattern.tracks, userParams: [:])
        return cache
    }
}
