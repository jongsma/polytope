import Testing
import Foundation
@testable import GroovyBox

@Suite("Factory presets")
@MainActor
struct FactoryPresetTests {
    private func prefs(_ name: String) -> Preferences {
        Preferences.makeForTesting(suiteName: "FactoryPresetTests.\(name)")
    }

    private func tempDir() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FactoryPresetTests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("the factory list is well formed")
    func factoryListIsWellFormed() throws {
        let all = FactoryPresets.all
        #expect(all.count == 8)
        #expect(all.map(\.id) == ["four-on-the-floor", "euclid-groove", "polymeter-7-16", "breakbeat",
                                  "velocity-accents", "phase-shift", "aksak-7-8", "drunk-shuffle"])
        #expect(Set(all.map(\.id)).count == all.count)
        for f in all {
            let p = try f.decoded()
            // At least two tracks play something.
            let sounding = p.tracks.filter { t in
                !t.muted && t.steps.prefix(t.length ?? p.stepCount).contains(true)
            }
            #expect(sounding.count >= 2, "\(f.id)")
        }
        let names = all.map(\.displayName)
        #expect(names.allSatisfy { $0.hasPrefix("Starter: ") })
        // The groove repeats every 2 steps and is indexed by the master
        // clock (stepsElapsed % 64), so under an odd master length every
        // other bar's downbeat would be swung: such starters play straight.
        for f in all {
            let p = try f.decoded()
            if p.stepCount % 2 == 1 {
                #expect(p.groove == "Straight", "\(f.id): \(p.stepCount) steps with \(p.groove)")
            }
        }
        #expect(try FactoryPresets.all.first { $0.id == "aksak-7-8" }?.decoded().groove == "Straight")
        #expect(Set(names).count == names.count)
    }

    @Test("Init equals New Pattern")
    func initEqualsNewPattern() throws {
        let p = prefs("init")
        let a = SequencerEngine()
        a.patternView.toggleCell(track: "kick", step: 0)
        #expect(PresetLoader.load(.initPattern, into: a, preferences: p) == nil)
        let b = SequencerEngine()
        b.patternView.toggleCell(track: "kick", step: 0)
        b.newPattern(preferences: p)
        let da = try #require(a.presetComparisonData())
        let db = try #require(b.presetComparisonData())
        #expect(da == db)
        // A second code path: the blank preset written to a file and
        // opened, so "Init == blank preset == New Pattern" is not one
        // function compared with itself.
        let dir = tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Blank.groovy")
        try GroovyPreset.blank(preferences: p).encode().write(to: url)
        let c = SequencerEngine()
        c.patternView.toggleCell(track: "kick", step: 0)
        #expect(PresetFileIO.open(url: url, into: c, limiterCeiling: nil) == nil)
        let dc = try #require(c.presetComparisonData())
        #expect(da == dc)
        #expect(a.patternView.presetName == nil)
        #expect(b.patternView.presetName == nil)
        #expect(!a.hasUnsavedChanges)
        #expect(PresetLoader.title(of: .initPattern) == "Init")
    }

    @Test("loading a factory preset equals opening its file")
    func factoryLoadEqualsOpen() throws {
        let dir = tempDir()
        for f in FactoryPresets.all {
            let url = dir.appendingPathComponent("\(f.id).groovy")
            try Data(f.json.utf8).write(to: url)
            let a = SequencerEngine()
            #expect(PresetFileIO.open(url: url, into: a, limiterCeiling: prefs("open").safetyClipCeiling) == nil)
            let b = SequencerEngine()
            #expect(PresetLoader.load(.factory(f.id), into: b, preferences: prefs("open")) == nil)
            let da = try #require(a.presetComparisonData())
            let db = try #require(b.presetComparisonData())
            #expect(da == db, "\(f.id)")
            #expect(a.patternView.presetName == b.patternView.presetName, "\(f.id)")
            #expect(b.patternView.presetName == f.displayName, "\(f.id)")
            #expect(!b.hasUnsavedChanges, "\(f.id)")
            #expect(PresetLoader.title(of: .factory(f.id)) == f.displayName)
        }
    }

    @Test("every factory preset is audible, each track with steps in its own stem")
    func factoryPresetsAreAudible() throws {
        for f in FactoryPresets.all {
            let engine = SequencerEngine()
            // The app's own publisher: the render uses the setups the load
            // actually published (`streaming.lastSetups`).
            let publisher = engine.attachSetupPublisher()
            #expect(PresetLoader.load(.factory(f.id), into: engine, preferences: prefs("audible")) == nil)
            publisher.waitUntilIdle()
            let snapshot = engine.makeExportSnapshot(dry: false)

            let mix = try #require(OfflineRender.render(
                snapshot, trackIndices: Array(Const.tracks.indices),
                length: .longestTrack, repetitions: 1, tail: .loop, output: .mix).first)
            let samples = mix.left + mix.right
            #expect(!samples.isEmpty, "\(f.id)")
            #expect(samples.allSatisfy { $0.isFinite }, "\(f.id)")
            #expect((samples.map(abs).max() ?? 0) > 0.01, "\(f.id) mix")

            let stems = OfflineRender.render(
                engine.makeExportSnapshot(dry: false), trackIndices: Array(Const.tracks.indices),
                length: .longestTrack, repetitions: 1, tail: .loop, output: .stems)
            #expect(stems.count == Const.tracks.count, "\(f.id)")
            let pattern = engine.patternView.pending
            var sounding = 0
            for (i, track) in pattern.tracks.enumerated() where i < stems.count {
                let hasSteps = track.steps.prefix(track.length).contains(true)
                guard hasSteps, !track.muted else { continue }
                sounding += 1
                let stem = stems[i].left + stems[i].right
                let peak = stem.map(abs).max() ?? 0
                #expect(stem.allSatisfy { $0.isFinite }, "\(f.id) \(track.name)")
                #expect(peak > 0.01, "\(f.id) \(track.name) stem peak \(peak)")
            }
            #expect(sounding >= 2, "\(f.id)")
        }
    }

    @Test("loading a user preset equals opening its file")
    func userLoadEqualsOpen() throws {
        let dir = tempDir()
        let source = SequencerEngine()
        source.newPattern(preferences: prefs("user"))
        source.patternView.toggleCell(track: "kick", step: 0)
        #expect(PresetFileIO.saveAsPreset(engine: source, name: "Mine", artist: "KJ", in: dir) == nil)
        let entry = try #require(PresetLibrary.list(in: dir).first)

        let a = SequencerEngine()
        #expect(PresetFileIO.open(url: entry.url, into: a, limiterCeiling: prefs("user").safetyClipCeiling) == nil)
        let b = SequencerEngine()
        #expect(PresetLoader.load(.user(entry.url), into: b, preferences: prefs("user")) == nil)
        let da = try #require(a.presetComparisonData())
        let db = try #require(b.presetComparisonData())
        #expect(da == db)
        #expect(b.patternView.presetName == "Mine")
        #expect(b.patternView.presetArtist == "KJ")
        #expect(PresetLoader.title(of: .user(entry.url)) == "Mine")
    }
}
