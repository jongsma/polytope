import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Saving, loading and exporting the pattern bank (multiple patterns,
/// Task 6): the 16 patterns and the selected one round-trip through a
/// `.groovy` file and the last session, an old file opens as pattern 1
/// with 15 empty patterns, malformed banks clamp, export (audio and MIDI)
/// renders the selected pattern and ignores the queue, a load while
/// playing plays the loaded pattern from the next step (R13 revised),
/// and selecting a pad is not an unsaved change (R16).
@Suite("Pattern presets")
@MainActor
struct PatternPresetTests {
    typealias Store = PatternSelectionTests

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// Pattern `i`'s distinct content: every track a different length,
    /// steps, velocities and notes per pattern; pattern 5's hihat is a
    /// rotated Euclidean that resets at the master length.
    static func distinctRhythm(_ i: Int) -> PatternRhythm {
        var r = PatternRhythm.empty(trackLength: 16)
        for t in r.tracks.indices {
            let length = 4 + (i + t) % 13
            r.tracks[t].length = length
            r.tracks[t].steps[(i + t) % length] = true
            r.tracks[t].manualSteps[(i + t) % length] = true
            r.tracks[t].velocities[(i + t) % length] = 0.25 + Float(t) * 0.1
            r.tracks[t].notes[(i + t) % length] = i % 2 == 0 ? "G2" : "D#3"
            r.tracks[t].resetAtMaster = (i + t) % 3 == 0
        }
        if i == 5 {
            let h = index("hihat")
            let g = EuclideanGenerator(k: 3, n: 8)
            let row = g.generate()
            let rotated = Array(row.suffix(2) + row.prefix(6))
            r.tracks[h].rhythmMode = .euclidean(g)
            r.tracks[h].length = 8
            r.tracks[h].patternOffset = 2
            r.tracks[h].steps = rotated + [Bool](repeating: false, count: Const.maxSteps - 8)
            // A load restores `manualSteps` from the saved steps.
            r.tracks[h].manualSteps = r.tracks[h].steps
        }
        return r
    }

    /// An engine whose 16 patterns all hold `distinctRhythm`, pattern
    /// `selected` selected, and an envelope hit stored in pattern 4.
    static func fullBank(selected: Int) -> SequencerEngine {
        let e = SequencerEngine()
        for i in 0..<Const.patternCount {
            e.patternView.setPatternRhythm(distinctRhythm(i), at: i)
        }
        e.envelopes[0].selectedHits = [EnvelopeHit(pattern: 4, track: 1, step: 3)]
        e.patternView.selectPattern(selected)
        return e
    }

    /// A session with pattern 7 selected and content in patterns 3 and 7
    /// (Review I8: a load must not store this working copy anywhere).
    static func busySession() -> SequencerEngine {
        let e = SequencerEngine()
        Store.store(e.patternView, 3, ["kick": [1, 2, 3]])
        Store.store(e.patternView, 7, ["snare": [5, 6, 7], "bass": [0]])
        e.patternView.selectPattern(7)
        #expect(e.patternView.selectedPattern == 7)
        return e
    }

    static func expectSameBank(_ a: PatternView, _ b: PatternView) {
        for i in 0..<Const.patternCount {
            #expect(a.patternRhythm(i) == b.patternRhythm(i), "pattern \(i + 1)")
        }
    }

    // MARK: - Files

    @Test func allSixteenPatternsRoundTrip() throws {
        let source = Self.fullBank(selected: 9)
        let data = try GroovyPreset.from(patternView: source.patternView, engine: source).encode()
        let preset = try GroovyPreset.decode(from: data)
        #expect(preset.patterns?.count == Const.patternCount)
        #expect(preset.selectedPattern == 9)
        // R7: `tracks` carries pattern 1's rhythm, so an older build opens it.
        let k = Self.index("kick")
        #expect(preset.tracks[k].length == Self.distinctRhythm(0).tracks[k].length)
        #expect(preset.stepCount == Self.distinctRhythm(0).masterLength)

        let target = Self.busySession()
        target.openLoaded(preset, fallbackName: nil, limiterCeiling: nil)
        #expect(target.patternView.selectedPattern == 9)
        Self.expectSameBank(source.patternView, target.patternView)
        for i in 0..<Const.patternCount {
            #expect(target.patternView.patternRhythm(i) == Self.distinctRhythm(i), "pattern \(i + 1)")
        }
        #expect(target.envelopes[0].selectedHits == [EnvelopeHit(pattern: 4, track: 1, step: 3)])
    }

    /// `patterns` rows drop trailing defaults (file size), and still load
    /// exactly: an empty pattern, one with a non-default length, and
    /// default-valued entries before a set one.
    @Test func patternRowsTrimTrailingDefaults() throws {
        let e = SequencerEngine()
        var odd = PatternRhythm.empty(trackLength: 7)
        let k = Self.index("kick")
        odd.tracks[k].steps[2] = true
        odd.tracks[k].manualSteps[2] = true   // a load restores manualSteps from steps
        odd.tracks[k].velocities[5] = 0.5
        odd.tracks[k].notes[9] = "G2"
        e.patternView.setPatternRhythm(odd, at: 4)
        let preset = GroovyPreset.from(patternView: e.patternView, engine: e)
        let empty = try #require(preset.patterns?[3].tracks.first)
        #expect(empty.steps.isEmpty && empty.velocities.isEmpty && empty.notes.isEmpty)
        let row = try #require(preset.patterns?[4].tracks[k])
        #expect(row.steps.count == 3 && row.velocities.count == 6 && row.notes.count == 10)
        // `tracks` (pattern 1) stays full length for older builds.
        #expect(preset.tracks.allSatisfy { $0.steps.count == Const.maxSteps })

        let target = Self.busySession()
        target.openLoaded(try GroovyPreset.decode(from: try preset.encode()),
                          fallbackName: nil, limiterCeiling: nil)
        Self.expectSameBank(e.patternView, target.patternView)
        #expect(target.patternView.patternRhythm(4) == odd)
        #expect(target.patternView.patternRhythm(3) == PatternRhythm.empty(trackLength: 16))
    }

    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func oldFileOpensAsPattern1BitIdentical() throws {
        let preset = try GroovyPreset.decode(from: TrackLengthIdentityTests.old16())
        #expect(preset.patterns == nil && preset.selectedPattern == nil)
        let e = Self.busySession()
        e.patternView.loadPreset(preset)
        let pv = e.patternView
        #expect(pv.selectedPattern == 0)
        #expect(pv.queuedPattern == -1)
        let empty = PatternRhythm.empty(trackLength: pv.defaultTrackLength)
        for i in 1..<Const.patternCount {
            #expect(pv.patternRhythm(i) == empty, "pattern \(i + 1) is empty (R9)")
        }
        // Pattern 1 is what a fresh engine loads, and renders as before.
        let fresh = try TrackLengthIdentityTests.loadedPattern(TrackLengthIdentityTests.old16())
        #expect(pv.patternRhythm(0) == fresh.rhythm(at: 0))
        let pattern = pv.pending
        func render() -> [StereoBuffer] {
            ExportTestSupport.render(pattern: pattern, trackIndices: Array(pattern.tracks.indices),
                                     steps: 16, dry: false, tail: .ringOut, output: .mix)
        }
        let b = render()
        CleanupRenderIdentityTests.expectAudible("old16 over a busy session", b)
        CleanupRenderIdentityTests.check("old16 over a busy session", b, 0xc487_ace0_0098_a2e7)
        HashPin.expectLegacyDifference("PatternPresetTests.oldFileOpensAsPattern1BitIdentical", new: b,
                                       oldHash: 0x722a_470d_1030_289a,
                                       legacy: HashPin.legacy { render() })
    }

    @Test func factoryPresetsOpenAsPattern1() throws {
        for f in FactoryPresets.all {
            let e = Self.busySession()
            e.openLoaded(try f.decoded(), fallbackName: nil, limiterCeiling: nil)
            let pv = e.patternView
            #expect(pv.selectedPattern == 0, "\(f.id)")
            #expect(pv.hasContent(pattern: 0), "\(f.id)")
            for i in 1..<Const.patternCount {
                #expect(!pv.hasContent(pattern: i), "\(f.id) pattern \(i + 1)")
            }
        }
    }

    @Test func sessionRoundTripsPatterns() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("groovybox-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = Self.fullBank(selected: 12)
        try SessionPersistence.save(patternView: source.patternView, engine: source, to: dir)

        let target = Self.busySession()
        SessionPersistence.applyLoaded(try SessionPersistence.loadPreset(from: dir), to: target,
                                       limiterCeiling: nil)
        #expect(target.patternView.selectedPattern == 12)
        Self.expectSameBank(source.patternView, target.patternView)
        #expect(target.envelopes[0].selectedHits == [EnvelopeHit(pattern: 4, track: 1, step: 3)])
    }

    /// The saved JSON of `fullBank(selected: 2)` as a dictionary.
    static func savedJSON() throws -> [String: Any] {
        let e = fullBank(selected: 2)
        let data = try GroovyPreset.from(patternView: e.patternView, engine: e).encode()
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    static func load(_ root: [String: Any]) throws -> PatternView {
        let data = try JSONSerialization.data(withJSONObject: root)
        let e = busySession()
        e.openLoaded(try GroovyPreset.decode(from: data), fallbackName: nil, limiterCeiling: nil)
        return e.patternView
    }

    @Test func malformedPatternsClamp() throws {
        let empty = PatternRhythm.empty(trackLength: 16)

        // Selected pattern out of range, both ways.
        var root = try Self.savedJSON()
        root["selectedPattern"] = 99
        #expect(try Self.load(root).selectedPattern == Const.patternCount - 1)
        root["selectedPattern"] = -4
        #expect(try Self.load(root).selectedPattern == 0)

        // Too many patterns: the first 16 load, the rest are ignored.
        root = try Self.savedJSON()
        var patterns = try #require(root["patterns"] as? [Any])
        root["patterns"] = patterns + [patterns[3], patterns[4], patterns[5]]
        var pv = try Self.load(root)
        #expect(pv.selectedPattern == 2)
        for i in 0..<Const.patternCount {
            #expect(pv.patternRhythm(i) == Self.distinctRhythm(i), "pattern \(i + 1)")
        }

        // Too few: the missing ones are empty, the selection clamps to the bank.
        root = try Self.savedJSON()
        root["patterns"] = Array(patterns.prefix(3))
        root["selectedPattern"] = 9
        pv = try Self.load(root)
        #expect(pv.selectedPattern == 9)
        for i in 0..<3 { #expect(pv.patternRhythm(i) == Self.distinctRhythm(i)) }
        for i in 3..<Const.patternCount { #expect(pv.patternRhythm(i) == empty, "pattern \(i + 1)") }

        // Pattern 1 is `tracks` (R7): a different `patterns[0]` is not read.
        root = try Self.savedJSON()
        patterns = try #require(root["patterns"] as? [Any])
        patterns[0] = patterns[5]
        root["patterns"] = patterns
        pv = try Self.load(root)
        #expect(pv.patternRhythm(0) == Self.distinctRhythm(0))
        #expect(pv.patternRhythm(5) == Self.distinctRhythm(5))

        // None at all: pattern 1 comes from `tracks`.
        root = try Self.savedJSON()
        root["patterns"] = [Any]()
        pv = try Self.load(root)
        #expect(pv.patternRhythm(0) == Self.distinctRhythm(0))
        for i in 1..<Const.patternCount { #expect(pv.patternRhythm(i) == empty) }

        // Broken rows: a wrong-typed `tracks`, an unknown track, short
        // arrays, an impossible length; the file still opens.
        root = try Self.savedJSON()
        patterns = try #require(root["patterns"] as? [Any])
        patterns[1] = ["tracks": 5]
        patterns[2] = ["tracks": [
            ["name": "cowbell", "steps": [true], "velocities": [1.0], "notes": ["C2"],
             "patternOffset": 0, "rhythmMode": ["type": "manual"]],
            ["name": "kick", "steps": [true, false, true], "velocities": [0.5],
             "notes": [String](), "patternOffset": 3, "rhythmMode": ["type": "manual"], "length": 500],
            ["name": "snare", "steps": "no"],
        ]]
        root["patterns"] = patterns
        pv = try Self.load(root)
        #expect(pv.patternRhythm(1) == empty)
        let row = pv.patternRhythm(2)
        let k = Self.index("kick")
        #expect(row.tracks[k].length == Const.maxSteps)
        #expect(row.tracks[k].steps.count == Const.maxSteps)
        #expect(row.tracks[k].velocities.count == Const.maxSteps)
        #expect(row.tracks[k].notes.count == Const.maxSteps)
        #expect(Array(row.tracks[k].steps.prefix(4)) == [true, false, true, false])
        #expect(row.tracks[k].patternOffset == 0, "Manual drops a rotation")
        #expect(row.tracks[Self.index("snare")] == empty.tracks[0])
        #expect(pv.selectedPattern == 2)
        #expect(pv.pending.patterns.count == Const.patternCount)
    }

    // MARK: - Unsaved changes

    @Test func selectingPadDoesNotMarkUnsaved() {
        let e = SequencerEngine()
        Store.store(e.patternView, 2, ["snare": [4, 12]])
        e.markPresetBaseline()
        #expect(!e.hasUnsavedChanges)
        e.patternView.selectPattern(2)
        #expect(!e.hasUnsavedChanges, "selecting a pad is not a change (R16)")
        e.patternView.selectPattern(0)
        #expect(!e.hasUnsavedChanges)
        // An edit in any pattern is.
        Store.store(e.patternView, 6, ["kick": [1]])
        #expect(e.hasUnsavedChanges)
    }

    // MARK: - Load while playing (R13 revised)

    /// An old file (no bank) with a kick on every step of pattern 1, at
    /// the playing rig's tempo and groove.
    static func oldKickFile() throws -> GroovyPreset {
        let source = SequencerEngine()
        source.patternView.bpm = 180
        source.patternView.setGroove("Straight")
        for t in Const.tracks { source.patternView.setChokeGroup(0, for: t) }
        Store.store(source.patternView, 0, ["kick": Array(0..<16)])
        var preset = try GroovyPreset.decode(
            from: try GroovyPreset.from(patternView: source.patternView, engine: source).encode())
        preset.patterns = nil
        preset.selectedPattern = nil
        return preset
    }

    /// A rig playing pattern 6 (index 5), a snare on every step, every
    /// other pattern empty.
    static func busyPlayingRig() -> AudioThreadSafetyTests.EngineRig {
        Store.playingRig { pv in
            Store.store(pv, 5, ["snare": Array(0..<16)])
            pv.selectPattern(5)
        }
    }

    /// R13 revised (final review): a load while playing plays the loaded
    /// selected pattern from the next step boundary, the pattern-local
    /// clock running on; no silent pass while the old pattern index
    /// played the file's empty row.
    @Test func openWhilePlayingPlaysLoadedPatternFromNextStep() throws {
        let rig = Self.busyPlayingRig()
        let e = rig.engine, pv = e.patternView
        let rec = PatternSwitchTests.Recorder(rig, frames: 256)
        let S = rig.stepSamples
        rec.render(to: 3 * S + 100)
        e.pollAudioThread()
        #expect(e.playingPattern == 5)
        #expect(rec.samples(of: "snare") == [0, S, 2 * S, 3 * S])

        e.openLoaded(try Self.oldKickFile(), fallbackName: nil, limiterCeiling: nil)
        #expect(pv.selectedPattern == 0)
        #expect(pv.queuedPattern == -1, "a load queues nothing")
        rec.render(to: 8 * S - 1)
        e.pollAudioThread()
        #expect(e.playingPattern == 0)
        #expect(rec.samples(of: "snare") == [0, S, 2 * S, 3 * S], "the old pattern stops at once")
        #expect(rec.samples(of: "kick") == [4 * S, 5 * S, 6 * S, 7 * S],
                "the file's pattern 1 plays from the next step boundary, no silence")

        // Restoring the session while playing does the same.
        let other = Self.fullBank(selected: 11)
        SessionPersistence.applyLoaded(
            try GroovyPreset.decode(from: try GroovyPreset.from(patternView: other.patternView,
                                                                engine: other).encode()),
            to: e, limiterCeiling: nil)
        #expect(pv.selectedPattern == 11)
        #expect(pv.queuedPattern == -1)
        rec.render(to: 9 * S + 10)
        e.pollAudioThread()
        #expect(e.playingPattern == 11)
    }

    /// A load made while playing leaves a newer play-now generation in
    /// the published pattern; the next transport start and an export
    /// play the selected pattern, never that stale request.
    @Test func stalePlayNowGenerationDoesNothingAtStart() throws {
        let rig = Self.busyPlayingRig()
        let e = rig.engine, pv = e.patternView
        let S = rig.stepSamples
        rig.render(samples: 2 * S)
        e.openLoaded(try Self.oldKickFile(), fallbackName: nil, limiterCeiling: nil)
        rig.render(samples: 2 * S)
        e.pollAudioThread()
        #expect(e.playingPattern == 0)
        e.stop()
        #expect(pv.pending.playNowGeneration != 0)

        Store.store(pv, 3, ["clap": Array(0..<16)])
        pv.selectPattern(3)
        e.start()
        _ = e.streaming.drainTriggerTap()   // the triggers before the stop
        let rec = PatternSwitchTests.Recorder(rig, frames: 256)
        rec.render(to: 4 * S - 1)
        e.pollAudioThread()
        #expect(e.playingPattern == 3, "play starts the selected pattern")
        #expect(rec.samples(of: "clap") == [0, S, 2 * S, 3 * S])
        #expect(rec.samples(of: "kick").isEmpty)
        e.stop()

        // An export of the selected pattern ignores the stale request.
        let snap = e.makeExportSnapshot(dry: false)
        var fresh = e.makeExportSnapshot(dry: false)
        fresh.pattern.playNowGeneration = 0
        fresh.pattern.playNowPattern = 3
        let render = { (s: ExportSnapshot) in
            OfflineRender.render(s, trackIndices: Array(Const.tracks.indices), steps: 16,
                                 repetitions: 1, tail: .ringOut, output: .mix)[0]
        }
        let a = render(snap), b = render(fresh)
        #expect(a.left.contains { $0 != 0 }, "the export is audible")
        #expect(a.left == b.left && a.right == b.right)
    }

    @Test func openWhileStoppedQueuesNothing() throws {
        let source = Self.fullBank(selected: 5)
        let e = Self.busySession()
        e.patternView.queuePattern(3)
        e.openLoaded(try GroovyPreset.decode(
            from: try GroovyPreset.from(patternView: source.patternView, engine: source).encode()),
                     fallbackName: nil, limiterCeiling: nil)
        #expect(e.patternView.selectedPattern == 5)
        #expect(e.patternView.queuedPattern == -1)
    }

    // MARK: - Export

    /// An engine whose patterns `content` (index -> track -> steps) are
    /// stored, pattern `selected` selected, setups published.
    static func exportEngine(_ content: [Int: [String: [Int]]], selected: Int,
                             length: Int = 16) -> SequencerEngine {
        let e = SequencerEngine()
        e.patternView.setGroove("Straight")
        for (i, hits) in content { Store.store(e.patternView, i, length: length, hits) }
        e.patternView.selectPattern(selected)
        let publisher = e.attachSetupPublisher()
        publisher.publishAll(tracks: e.patternView.pending.tracks, userParams: e.patternView.params)
        publisher.waitUntilIdle()
        return e
    }

    static let patternA: [String: [Int]] = ["kick": [0, 8], "hihat": [2, 6, 10, 14]]
    static let patternB: [String: [Int]] = ["snare": [0, 1, 2, 3], "clap": [2], "bass": [0, 3]]

    static func export(_ e: SequencerEngine, steps: Int = 16, repetitions: Int = 1,
                       tail: ExportTail) -> StereoBuffer {
        OfflineRender.render(e.makeExportSnapshot(dry: false), trackIndices: Array(Const.tracks.indices),
                             steps: steps, repetitions: repetitions, tail: tail, output: .mix)[0]
    }

    @Test func exportRendersSelectedPattern() {
        let selected = Self.export(Self.exportEngine([0: Self.patternA, 3: Self.patternB], selected: 3),
                                   tail: .ringOut)
        let reference = Self.export(Self.exportEngine([0: Self.patternB], selected: 0), tail: .ringOut)
        let first = Self.export(Self.exportEngine([0: Self.patternA], selected: 0), tail: .ringOut)
        CleanupRenderIdentityTests.expectAudible("selected", [selected])
        #expect(selected.left == reference.left && selected.right == reference.right)
        #expect(selected.left != first.left)
    }

    @Test func midiExportsSelectedPattern() {
        let e = Self.exportEngine([0: Self.patternA, 3: Self.patternB], selected: 3)
        let ref = Self.exportEngine([0: Self.patternB], selected: 0)
        let all = Array(Const.tracks.indices)
        let mix = MIDIExporter.exportMix(pattern: e.patternView.pending, trackIndices: all,
                                         steps: 16, repetitions: 1)
        #expect(mix == MIDIExporter.exportMix(pattern: ref.patternView.pending, trackIndices: all,
                                              steps: 16, repetitions: 1))
        #expect(mix != MIDIExporter.exportMix(
            pattern: Self.exportEngine([0: Self.patternA], selected: 0).patternView.pending,
            trackIndices: all, steps: 16, repetitions: 1))
        #expect(MIDIExporter.exportStems(pattern: e.patternView.pending, trackIndices: all,
                                         steps: 16, repetitions: 1)
                == MIDIExporter.exportStems(pattern: ref.patternView.pending, trackIndices: all,
                                            steps: 16, repetitions: 1))
    }

    /// A queued pattern never plays in an export: not from the snapshot
    /// (`makeExportSnapshot`), and not when a snapshot carries one into
    /// `OfflineRender` (the clamped copy, LOOP's passes, RING OUT's silent
    /// tail). Every case crosses a wrap; with 1-step patterns a wrap falls
    /// one step into RING OUT's tail, while the last kick still rings.
    @Test func exportIgnoresQueue() {
        func content(_ length: Int) -> [Int: [String: [Int]]] {
            [0: ["kick": [0]], 2: Self.patternB.mapValues { $0.filter { $0 < length } }]
        }
        let queued = Self.exportEngine(content(4), selected: 0, length: 4)
        queued.patternView.queuePattern(2)
        #expect(queued.patternView.queuedPattern == 2)
        #expect(queued.makeExportSnapshot(dry: false).pattern.queuedPattern == -1)

        for tail in [ExportTail.loop, .ringOut] {
            for (length, steps) in [(1, 1), (4, 4), (4, 3)] {
                let name = "\(tail) length \(length) steps \(steps)"
                // The reference has no pattern 3 at all, so a switch to it
                // anywhere (the tail included) would differ.
                let plain = Self.export(Self.exportEngine([0: content(length)[0]!], selected: 0,
                                                         length: length),
                                        steps: steps, repetitions: 2, tail: tail)
                let snap = Self.exportEngine(content(length), selected: 0, length: length)
                    .makeExportSnapshot(dry: false)
                snap.pattern.queuedPattern = 2
                let forced = OfflineRender.render(snap, trackIndices: Array(Const.tracks.indices),
                                                  steps: steps, repetitions: 2, tail: tail, output: .mix)[0]
                CleanupRenderIdentityTests.expectAudible(name, [plain])
                #expect(forced.left == plain.left && forced.right == plain.right, "\(name)")
            }
        }
    }
}
