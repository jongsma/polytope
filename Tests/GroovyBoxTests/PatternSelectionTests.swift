import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Selecting, queuing, whole-pattern copy / paste / clear, New Session and
/// the per-pattern roll history (multiple patterns, Task 4).
@Suite("Pattern selection")
@MainActor
struct PatternSelectionTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    typealias Recorder = PatternSwitchTests.Recorder

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// A rig whose transport runs (`isPlaying`) on a `NullAudioOutput`;
    /// the test drives `renderBlock` itself.
    static func playingRig(_ configure: @escaping (PatternView) -> Void = { _ in }) -> EngineRig {
        let rig = PatternSwitchTests.rig(configure)
        rig.engine.audioOutputForTesting = NullAudioOutput()
        rig.engine.isReady = true
        rig.engine.start()
        #expect(rig.engine.isPlaying)
        return rig
    }

    /// Pattern `i` with `hits` (track -> steps), every track `length` long,
    /// written through the real API.
    static func store(_ pv: PatternView, _ i: Int, length: Int = 16, _ hits: [String: [Int]]) {
        var r = PatternRhythm.empty(trackLength: length)
        for (track, steps) in hits {
            for s in steps { r.tracks[index(track)].steps[s] = true }
        }
        pv.setPatternRhythm(r, at: i)
    }

    // MARK: - Pad clicks

    @Test func padClickDefaultSelectsAndQueuesWhilePlaying() {
        let rig = Self.playingRig()
        let e = rig.engine, pv = e.patternView
        let before = pv.handoff.publishCountForTesting
        e.padClick(3, option: false)
        #expect(pv.selectedPattern == 3)
        #expect(pv.queuedPattern == 3)
        #expect(pv.handoff.latestPublished.queuedPattern == 3)
        #expect(pv.handoff.latestPublished.selectedPattern == 3)
        #expect(pv.handoff.publishCountForTesting == before + 1, "one publish per click")
    }

    @Test func optionClickSelectsOnly() {
        let rig = Self.playingRig()
        let e = rig.engine, pv = e.patternView
        e.padClick(4, option: true)
        #expect(pv.selectedPattern == 4)
        #expect(pv.queuedPattern == -1)
    }

    @Test func selectOnlyModeSwapsClicks() {
        let rig = Self.playingRig()
        let e = rig.engine, pv = e.patternView
        e.padClickMode = { .selectOnly }
        e.padClick(5, option: false)
        #expect(pv.selectedPattern == 5)
        #expect(pv.queuedPattern == -1)
        e.padClick(6, option: true)
        #expect(pv.selectedPattern == 6)
        #expect(pv.queuedPattern == 6)
    }

    @Test func stoppedClickOnlySelects() {
        let e = SequencerEngine()
        let pv = e.patternView
        #expect(!e.isPlaying)
        e.padClick(2, option: false)
        #expect(pv.selectedPattern == 2)
        #expect(pv.queuedPattern == -1)
        e.padClick(7, option: true)
        #expect(pv.selectedPattern == 7)
        #expect(pv.queuedPattern == -1)
        e.padClickMode = { .selectOnly }
        e.padClick(8, option: true)
        #expect(pv.selectedPattern == 8)
        #expect(pv.queuedPattern == -1)
    }

    @Test func selectClearsHeldStepsAndPublishes() {
        let e = SequencerEngine()
        let pv = e.patternView
        pv.setStep(track: "kick", step: 0, active: true)
        pv.toggleHeld(track: "kick", step: 0)
        #expect(pv.heldSteps != nil)
        var selected: [Int] = []
        let wired = pv.onPatternSelected
        pv.onPatternSelected = { i in selected.append(i); wired?(i) }
        let before = pv.handoff.publishCountForTesting
        pv.selectPattern(1)
        #expect(pv.heldSteps == nil)
        #expect(pv.handoff.publishCountForTesting == before + 1)
        #expect(selected == [1])
        // The working copy moved: pattern 0's kick is kept in the bank.
        #expect(!pv.isStepActive(track: "kick", step: 0))
        #expect(pv.patternRhythm(0).tracks[Self.index("kick")].steps[0])
        #expect(pv.hasContent(pattern: 0))
        #expect(!pv.hasContent(pattern: 1))
        pv.selectPattern(1)
        #expect(selected == [1], "selecting the selected pattern is a no-op")
    }

    @Test func switchDoesNotMoveSelection() {
        let rig = Self.playingRig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let e = rig.engine, pv = e.patternView
        Self.store(pv, 2, ["snare": [0]])
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 3 * S)
        e.padClick(2, option: false)
        e.padClick(5, option: true)
        #expect(pv.selectedPattern == 5)
        #expect(pv.queuedPattern == 2)
        rec.render(to: 17 * S)
        #expect(rec.samples(of: "snare") == [16 * S])
        e.pollAudioThread()
        #expect(e.playingPattern == 2)
        #expect(pv.selectedPattern == 5)
        #expect(pv.queuedPattern == -1, "the poll clears the queue once it plays")
        #expect(pv.handoff.latestPublished.queuedPattern == -1)
    }

    @Test func queueingThePlayingPatternIsClearedByThePoll() {
        let rig = Self.playingRig()
        let e = rig.engine, pv = e.patternView
        rig.render(samples: rig.stepSamples)
        e.pollAudioThread()
        #expect(e.playingPattern == 0)
        pv.queuePattern(0)
        #expect(pv.queuedPattern == 0)
        e.pollAudioThread()
        #expect(pv.queuedPattern == -1)
    }

    @Test func stopDropsQueue() {
        let rig = Self.playingRig()
        let e = rig.engine, pv = e.patternView
        e.padClick(2, option: false)
        #expect(pv.queuedPattern == 2)
        e.stop()
        #expect(pv.queuedPattern == -1)
        #expect(pv.handoff.latestPublished.queuedPattern == -1)
        #expect(pv.selectedPattern == 2, "stop keeps the selection")
    }

    @Test func playStartsSelected() {
        let rig = PatternSwitchTests.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let e = rig.engine, pv = e.patternView
        e.audioOutputForTesting = NullAudioOutput()
        e.isReady = true
        Self.store(pv, 3, ["snare": [0]])
        e.padClick(3, option: false)
        #expect(pv.queuedPattern == -1)
        e.start()
        let rec = Recorder(rig)
        rec.render(to: 2 * rig.stepSamples)
        e.pollAudioThread()
        #expect(e.playingPattern == 3)
        #expect(rec.samples(of: "snare") == [0])
        #expect(rec.samples(of: "kick").isEmpty)
    }

    @Test func editQueuedPatternPlaysAfterSwitch() {
        let rig = Self.playingRig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let e = rig.engine, pv = e.patternView
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 2 * S)
        // Queue 2 (selects it) and edit it in the grid while 0 plays.
        e.padClick(2, option: false)
        pv.setStep(track: "snare", step: 0, active: true)
        rec.render(to: 6 * S)
        // Select 5 for editing; pattern 2 stays queued, then gets a clap
        // written while it is not selected.
        e.padClick(5, option: true)
        #expect(pv.queuedPattern == 2)
        var r = pv.patternRhythm(2)
        r.tracks[Self.index("clap")].steps[4] = true
        pv.setPatternRhythm(r, at: 2)
        rec.render(to: 21 * S)
        #expect(rec.samples(of: "snare") == [16 * S])
        #expect(rec.samples(of: "clap") == [20 * S])
        #expect(rec.samples(of: "kick") == [0])
    }

    // MARK: - Whole-pattern copy / paste / clear

    @Test func copyPasteClearWholePattern() throws {
        let e = SequencerEngine()
        let pv = e.patternView
        let kick = Self.index("kick")
        pv.selectPattern(1)
        pv.setStep(track: "kick", step: 0, active: true)
        pv.setStep(track: "kick", step: 4, active: true)
        pv.setLength(12, for: "snare")
        let env = e.envelopes[0]
        env.source = .selectedHits
        env.selectedHits = [EnvelopeHit(pattern: 1, track: kick, step: 4),
                            EnvelopeHit(pattern: 2, track: kick, step: 8)]
        e.copyPattern(1)
        let clip = try #require(e.patternClipboard)
        #expect(clip.rhythm == pv.patternRhythm(1))
        #expect(clip.envelopeHits.count == e.envelopes.count)
        #expect(clip.envelopeHits[0] == [EnvelopeHit(pattern: 0, track: kick, step: 4)])

        // Paste into a pattern that is not selected.
        e.pastePattern(into: 6)
        #expect(pv.patternRhythm(6) == pv.patternRhythm(1))
        #expect(pv.selectedPattern == 1)
        #expect(env.hits(inPattern: 6) == [EnvelopeHit(pattern: 6, track: kick, step: 4)])
        #expect(env.hits(inPattern: 1) == [EnvelopeHit(pattern: 1, track: kick, step: 4)])
        #expect(env.hits(inPattern: 2) == [EnvelopeHit(pattern: 2, track: kick, step: 8)])
        // Published: the callback's bank carries it.
        let published = pv.handoff.latestPublished
        #expect(published.patterns[6] == pv.patternRhythm(1))
        #expect(e.streaming.lastEnvelopes[0].stepMask(pattern: 6, track: kick) == 1 << 4)

        // Paste over pattern 2 replaces its hits too.
        e.pastePattern(into: 2)
        #expect(env.hits(inPattern: 2) == [EnvelopeHit(pattern: 2, track: kick, step: 4)])

        // Paste into the selected pattern shows in the grid.
        pv.selectPattern(9)
        e.pastePattern(into: 9)
        #expect(pv.isStepActive(track: "kick", step: 4))
        #expect(pv.length(for: "snare") == 12)

        // Clear pattern 1: empty rows at the default length, its hits gone.
        e.clearWholePattern(1)
        #expect(pv.patternRhythm(1) == PatternRhythm.empty(trackLength: pv.defaultTrackLength))
        #expect(!pv.hasContent(pattern: 1))
        #expect(env.hits(inPattern: 1).isEmpty)
        #expect(pv.patternRhythm(6) == clip.rhythm)
        #expect(env.hits(inPattern: 6).count == 1)

        // Clear the selected pattern.
        e.clearWholePattern(9)
        #expect(!pv.isStepActive(track: "kick", step: 4))
        #expect(pv.length(for: "snare") == pv.defaultTrackLength)
        #expect(pv.handoff.latestPublished.patterns[9] == PatternRhythm.empty(trackLength: pv.defaultTrackLength))
    }

    @Test func pasteWithoutClipboardDoesNothing() {
        let e = SequencerEngine()
        let pv = e.patternView
        pv.setStep(track: "kick", step: 0, active: true)
        let before = pv.patternRhythm(0)
        e.pastePattern(into: 0)
        #expect(pv.patternRhythm(0) == before)
    }

    // MARK: - New Session / Init

    @Test func newSessionClearsAllSixteen() {
        let suite = "PatternSelectionTests.new"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let prefs = Preferences.makeForTesting(suiteName: suite)
        prefs.defaultStepCount = 24
        let e = SequencerEngine()
        e.applyPreferences(prefs)
        e.patternView.applyDefaults(prefs)
        let pv = e.patternView
        Self.store(pv, 3, ["snare": [0, 8]])
        Self.store(pv, 12, ["kick": [1]])
        pv.selectPattern(12)
        pv.queuePattern(3)
        e.newSession(preferences: prefs)
        #expect(pv.selectedPattern == 0)
        #expect(pv.queuedPattern == -1)
        for i in 0..<Const.patternCount {
            #expect(!pv.hasContent(pattern: i), "pattern \(i)")
            #expect(pv.patternRhythm(i) == PatternRhythm.empty(trackLength: 24), "pattern \(i)")
        }
        #expect(pv.handoff.latestPublished.patterns.allSatisfy { !$0.hasContent })

        // Init paths: clearAll and applyDefaults reset the bank too.
        Self.store(pv, 3, ["snare": [0]])
        pv.selectPattern(3)
        pv.clearAll()
        #expect(pv.selectedPattern == 0)
        #expect((0..<Const.patternCount).allSatisfy { !pv.hasContent(pattern: $0) })
        Self.store(pv, 4, ["snare": [0]])
        pv.selectPattern(4)
        pv.applyDefaults(prefs)
        #expect(pv.selectedPattern == 0)
        #expect(!pv.hasContent(pattern: 4))
        #expect(pv.patternRhythm(4) == PatternRhythm.empty(trackLength: 24))
    }

    // MARK: - Roll history per pattern

    @Test func rollHistoryPerPattern() throws {
        let e = SequencerEngine()
        e.patternView.loadDefaultsFromEngines()
        let pv = e.patternView
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 16)))
        pv.selectPattern(2)
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 5, n: 16)))
        let p0Before = pv.patternRhythm(0)
        let p2Before = pv.patternRhythm(2)
        var rng = SplitMix64(seed: 41)
        e.rollPattern(track: "kick", kind: .randomise, using: &rng)
        #expect(pv.patternRhythm(2) != p2Before)
        #expect(pv.patternRhythm(0) == p0Before, "a roll changes only the selected pattern")
        #expect(e.rollHistory.canPopPattern(track: "kick", pattern: 2))
        #expect(!e.rollHistory.canPopPattern(track: "kick", pattern: 0))
        let p2Rolled = pv.patternRhythm(2)

        pv.selectPattern(0)
        e.rollPattern(track: "kick", kind: .mutate, using: &rng)
        let p0Rolled = pv.patternRhythm(0)
        #expect(p0Rolled != p0Before)
        #expect(pv.patternRhythm(2) == p2Rolled)

        // Back in pattern 2 restores pattern 2's own roll, not pattern 0's.
        pv.selectPattern(2)
        e.stepBackPattern(track: "kick")
        #expect(pv.patternRhythm(2) == p2Before)
        #expect(pv.patternRhythm(0) == p0Rolled)
        #expect(!e.rollHistory.canPopPattern(track: "kick", pattern: 2))
        #expect(e.rollHistory.canPopPattern(track: "kick", pattern: 0))

        pv.selectPattern(0)
        e.stepBackPattern(track: "kick")
        #expect(pv.patternRhythm(0) == p0Before)
        #expect(pv.patternRhythm(2) == p2Before)
    }

    @Test func selectingBumpsPatternRevisions() {
        let e = SequencerEngine()
        let before = Const.tracks.map { e.rollHistory.patternRevision(track: $0) }
        e.patternView.selectPattern(4)
        for (i, t) in Const.tracks.enumerated() {
            #expect(e.rollHistory.patternRevision(track: t) > before[i], "\(t)")
        }
    }

    // MARK: - Streamed setups (R6)

    /// True when `track`'s published setup carries drifted stem-B params.
    static func hasDrift(_ e: SequencerEngine, _ track: String) -> Bool {
        e.setupPublisher?.waitUntilIdle()
        var s = e.streaming.lastSetups[index(track)]
        let base = withUnsafeBytes(of: &s.base) { Array($0) }
        let drifted = withUnsafeBytes(of: &s.drifted) { Array($0) }
        return base != drifted
    }

    @Test func pasteMultiStemPatternRepublishesDriftSetup() {
        let e = SequencerEngine()
        let pv = e.patternView
        pv.fillMissingDefaultsFromEngines()
        let publisher = e.attachSetupPublisher()
        pv.setTimbreDrift(track: "snare", drift: 0.6)
        publisher.publishAll(tracks: pv.pending.tracks, userParams: pv.params,
                             multiStem: pv.pending.multiStemTrackNames)
        #expect(!Self.hasDrift(e, "snare"))

        pv.selectPattern(3)
        pv.setRhythmMode(track: "snare",
                         mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        #expect(Self.hasDrift(e, "snare"), "a multi-stem pattern wants the drift")
        e.copyPattern(3)
        e.clearWholePattern(3)
        #expect(!Self.hasDrift(e, "snare"), "no pattern has stems after the clear")

        // Paste into a pattern that is not selected (the selected one has
        // no stems): the aggregate turns the drift on.
        pv.selectPattern(0)
        e.pastePattern(into: 7)
        #expect(Self.hasDrift(e, "snare"))
        // Selecting another pattern keeps it (the aggregate is unchanged).
        pv.selectPattern(1)
        #expect(Self.hasDrift(e, "snare"))
        e.clearWholePattern(7)
        #expect(!Self.hasDrift(e, "snare"))

        // A knob change republishes with the aggregate, too.
        e.pastePattern(into: 9)
        var params = pv.params["snare"] ?? [:]
        params[params.keys.sorted().first!] = params[params.keys.sorted().first!]
        e.updateSynthParams(track: "snare", params: params)
        #expect(Self.hasDrift(e, "snare"))
    }

    @Test func playingNotesUnionOverAllPatterns() {
        let pv = PatternView()
        let bass = Self.index("bass")
        pv.setStep(track: "bass", step: 0, active: true)
        pv.setNote(track: "bass", step: 0, note: "E1")
        var r = PatternRhythm.empty(trackLength: 16)
        r.tracks[bass].steps[3] = true
        r.tracks[bass].notes[3] = "G2"
        r.tracks[bass].notes[5] = "A3"     // off: not played
        pv.setPatternRhythm(r, at: 11)
        let notes = StreamedSetupPublisher.playingNotes(pv.pending.trackRhythms(track: bass))
        #expect(notes == [StreamedEngines.resolveNoteIndex("E1"), StreamedEngines.resolveNoteIndex("G2")])
    }
}
