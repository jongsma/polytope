import Testing
import Foundation
@testable import GroovyBox

@Suite("Final review fixes")
@MainActor
struct ReviewFixTests {

    private func basePreset(_ engine: SequencerEngine) -> GroovyPreset {
        engine.patternView.loadDefaultsFromEngines()
        return GroovyPreset.from(patternView: engine.patternView, engine: engine)
    }

    private func roundTrip(_ p: GroovyPreset) throws -> GroovyPreset {
        try GroovyPreset.decode(from: p.encode())
    }

    @Test("hostile note_hz is dropped and PhaseDist still renders")
    func noteHzDropped() throws {
        let engine = SequencerEngine()
        var preset = basePreset(engine)
        let pd = try #require(SynthEngines.all.first { $0 is PhaseDistEngine })
        let i = try #require(preset.tracks.firstIndex { $0.name == "kick" })
        let realKey = try #require(pd.defaultParams.keys.first { $0 != "note_hz" })
        preset.tracks[i].engineName = pd.name
        preset.tracks[i].synthParams = ["note_hz": 1e300, realKey: 1e300]
        engine.patternView.loadPreset(try roundTrip(preset))

        let stored = try #require(engine.patternView.params["kick"])
        #expect(stored["note_hz"] == nil)
        for (k, v) in stored {
            #expect(try #require(pd.paramRanges[k]).contains(v))
        }
        let out = pd.render(sampleCount: 256, sampleRate: 44100, params: stored, seed: SeededRenderTests.testSeed)
        #expect(out.count == 256)
    }

    @Test("initBridge keeps restored synth params")
    func initBridgeKeepsParams() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let a = SequencerEngine()
        a.patternView.loadDefaultsFromEngines()
        let key = try #require(a.patternView.params["kick"]?.keys.sorted().first)
        let range = try #require(a.patternView.paramRanges["kick"]?[key])
        let custom = range.lowerBound + (range.upperBound - range.lowerBound) * 0.37
        a.patternView.params["kick"]?[key] = custom
        try SessionPersistence.save(patternView: a.patternView, engine: a, to: dir)

        let b = SequencerEngine()
        b.patternView.loadPreset(try SessionPersistence.loadPreset(from: dir))
        b.initBridge()
        #expect(b.patternView.params["kick"]?[key] == custom)
        #expect(b.patternView.paramRanges["kick"] != nil)
        #expect(b.patternView.params["snare"]?.isEmpty == false)
    }

    @Test("bpm is clamped to the transport range")
    func bpmClamped() throws {
        let engine = SequencerEngine()
        var preset = basePreset(engine)
        preset.bpm = 0
        engine.patternView.loadPreset(try roundTrip(preset))
        #expect((40.0...300.0).contains(engine.patternView.pending.bpm))
        preset.bpm = 1e300
        engine.patternView.loadPreset(try roundTrip(preset))
        #expect((40.0...300.0).contains(engine.patternView.pending.bpm))
        preset.bpm = .nan
        engine.patternView.loadPreset(preset)
        #expect((40.0...300.0).contains(engine.patternView.pending.bpm))
    }

    @Test("short per-track arrays are resized to the step count")
    func shortArraysResized() throws {
        let engine = SequencerEngine()
        var preset = basePreset(engine)
        let i = try #require(preset.tracks.firstIndex { $0.name == "kick" })
        preset.stepCount = 16
        preset.tracks[i].steps = [true, false, true]
        preset.tracks[i].velocities = [0.5]
        preset.tracks[i].notes = ["C3"]
        engine.patternView.loadPreset(try roundTrip(preset))
        let t = engine.patternView.pending.tracks[try #require(engine.patternView.pending.trackIndex(for: "kick"))]
        let n = Const.maxSteps
        #expect(engine.patternView.pending.masterLength == 16)
        #expect(t.length == 16)
        #expect(t.steps.count == n)
        #expect(t.velocities.count == n)
        #expect(t.notes.count == n)
        #expect(t.manualSteps.count == n)
        #expect(t.steps[0] == true)
        #expect(t.notes[0] == "C3")
    }

    @Test("absurd stepCount is clamped")
    func stepCountClamped() throws {
        let engine = SequencerEngine()
        var preset = basePreset(engine)
        preset.stepCount = 1_000_000
        // An old file: no per-track lengths, so the file's count rules.
        for i in preset.tracks.indices { preset.tracks[i].length = nil }
        engine.patternView.loadPreset(preset)
        #expect(engine.patternView.pending.masterLength == Const.maxSteps)
        for t in engine.patternView.pending.tracks {
            #expect(t.length == Const.maxSteps)
            #expect(t.steps.count == Const.maxSteps)
        }
    }

    @Test("SoundPreset decodes without version")
    func soundPresetNoVersion() throws {
        let json = #"{"name":"X","engineName":"FM2Op","synthParams":{},"fx":\#(try fxJSON())}"#
        let s = try SoundPreset.decode(from: Data(json.utf8))
        #expect(s.version == 1)
        #expect(s.name == "X")
    }

    private func fxJSON() throws -> String {
        let data = try JSONEncoder().encode(TrackFXUIState())
        return String(decoding: data, as: UTF8.self)
    }
}
