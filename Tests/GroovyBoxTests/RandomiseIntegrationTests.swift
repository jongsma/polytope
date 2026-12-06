import Testing
import Foundation
@testable import GroovyBox

@Suite("Randomise integration")
@MainActor
struct RandomiseIntegrationTests {

    private func makeEngine() -> SequencerEngine {
        let engine = SequencerEngine()
        engine.patternView.loadDefaultsFromEngines()
        return engine
    }

    @Test("rollSound then stepBackSound restores the exact params")
    func soundRoundTrip() {
        let engine = makeEngine()
        let before = engine.patternView.params["snare"]
        var rng = SplitMix64(seed: 21)
        engine.rollSound(track: "snare", kind: .randomise, using: &rng)
        #expect(engine.patternView.params["snare"] != before)
        #expect(engine.rollHistory.canPopSound(track: "snare"))
        engine.stepBackSound(track: "snare")
        #expect(engine.patternView.params["snare"] == before)
        #expect(engine.rollHistory.canPopSound(track: "snare") == false)
    }

    @Test("rollPattern then stepBackPattern restores mode, offset and steps")
    func patternRoundTrip() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: pv.masterLength)))
        pv.setPatternOffset(track: "kick", offset: 2)
        let before = try #require(pv.patternSnapshot(track: "kick"))
        var rng = SplitMix64(seed: 22)
        for _ in 0..<3 { engine.rollPattern(track: "kick", kind: .randomise, using: &rng) }
        for _ in 0..<3 { engine.stepBackPattern(track: "kick") }
        #expect(pv.patternSnapshot(track: "kick") == before)
    }

    @Test("Back on a Manual track restores exactly the pre-roll steps")
    func manualStepBackRestoresSteps() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "clap", mode: .manual)
        pv.setStep(track: "clap", step: 1, active: true)
        pv.setStep(track: "clap", step: 6, active: true)
        let before = try #require(pv.patternSnapshot(track: "clap"))
        var rng = SplitMix64(seed: 23)
        engine.rollPattern(track: "clap", kind: .randomise, using: &rng)
        #expect(pv.patternSnapshot(track: "clap")?.steps != before.steps)
        engine.stepBackPattern(track: "clap")
        #expect(pv.patternSnapshot(track: "clap") == before)
    }

    @Test("pattern rolls keep velocities and notes")
    func rollKeepsVelocitiesAndNotes() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        let idx = try #require(pv.pending.trackIndex(for: "bass"))
        pv.setVelocity(track: "bass", step: 0, velocity: 0.3)
        let velocities = pv.pending.tracks[idx].velocities
        let notes = pv.pending.tracks[idx].notes
        var rng = SplitMix64(seed: 24)
        for kind in [RollKind.randomise, .mutate, .randomise] {
            engine.rollPattern(track: "bass", kind: kind, using: &rng)
        }
        #expect(pv.pending.tracks[idx].velocities == velocities)
        #expect(pv.pending.tracks[idx].notes == notes)
    }

    @Test("a roll on one track leaves other tracks alone")
    func otherTracksUntouched() {
        let engine = makeEngine()
        let pv = engine.patternView
        let kickParams = pv.params["kick"]
        let kickSnap = pv.patternSnapshot(track: "kick")
        var rng = SplitMix64(seed: 25)
        engine.rollSound(track: "snare", kind: .randomise, using: &rng)
        engine.rollPattern(track: "snare", kind: .randomise, using: &rng)
        #expect(pv.params["kick"] == kickParams)
        #expect(pv.patternSnapshot(track: "kick") == kickSnap)
    }

    @Test("note_hz, engine and FX are never changed by a sound roll")
    func soundRollScope() {
        let engine = makeEngine()
        let pv = engine.patternView
        let engineName = pv.engineName(for: "bass")
        let fx = pv.trackFX("bass")
        let noteHz = pv.params["bass"]?["note_hz"]
        var rng = SplitMix64(seed: 26)
        engine.rollSound(track: "bass", kind: .randomise, using: &rng)
        #expect(pv.engineName(for: "bass") == engineName)
        #expect(pv.trackFX("bass") == fx)
        #expect(pv.params["bass"]?["note_hz"] == noteHz)
    }

    @Test("history clears on engine change, sound load and preset open")
    func historyClearedOnEngineChangeAndLoads() throws {
        let engine = makeEngine()
        var rng = SplitMix64(seed: 27)
        engine.rollSound(track: "kick", kind: .mutate, using: &rng)
        engine.rollPattern(track: "kick", kind: .mutate, using: &rng)
        let other = try #require(SynthEngines.all.first { $0.name != engine.patternView.engineName(for: "kick") })
        engine.setEngine(track: "kick", engine: other)
        #expect(engine.rollHistory.canPopSound(track: "kick") == false)
        #expect(engine.rollHistory.canPopPattern(track: "kick", pattern: 0))

        engine.rollSound(track: "kick", kind: .mutate, using: &rng)
        let sound = SoundPreset(name: "X", engineName: other.name, synthParams: [:], fx: TrackFXUIState())
        engine.applySound(sound, to: "kick")
        #expect(engine.rollHistory.canPopSound(track: "kick") == false)
    }

    @Test("Back restores a Drunk pattern exactly, steps included")
    func drunkBackIsExact() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        pv.setRhythmMode(track: "kick", mode: .drunk(DrunkGenerator(density: 0.5, totalSteps: pv.masterLength)))
        let before = try #require(pv.patternSnapshot(track: "kick"))
        var rng = SplitMix64(seed: 31)
        engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
        engine.stepBackPattern(track: "kick")
        #expect(pv.patternSnapshot(track: "kick") == before)
    }

    @Test("Back restores Polyrhythm and Phase exactly, stems included")
    func multiStemBackIsExact() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        let n = pv.masterLength
        let row = (0..<n).map { $0 % 4 == 0 }
        let modes: [RhythmMode] = [
            .polyrhythm(PolyrhythmGenerator(k1: 3, n1: n, k2: 2, n2: 5)),
            .phase(PhaseGenerator(source: row, offset: 3)),
        ]
        for mode in modes {
            pv.setRhythmMode(track: "kick", mode: mode)
            let before = try #require(pv.patternSnapshot(track: "kick"))
            let a = pv.stemA(for: "kick"), b = pv.stemB(for: "kick")
            var rng = SplitMix64(seed: 32)
            engine.rollPattern(track: "kick", kind: .randomise, using: &rng)
            engine.stepBackPattern(track: "kick")
            #expect(pv.patternSnapshot(track: "kick") == before)
            #expect(pv.stemA(for: "kick") == a)
            #expect(pv.stemB(for: "kick") == b)
        }
    }

    @Test("Back discards sound history from a different engine")
    func backDiscardsForeignParams() {
        let engine = makeEngine()
        let before = engine.patternView.params["snare"]
        engine.rollHistory.pushSound(["bogus_key": 1], track: "snare")
        engine.stepBackSound(track: "snare")
        #expect(engine.patternView.params["snare"] == before)
        #expect(engine.rollHistory.canPopSound(track: "snare") == false)
    }

    /// Forward, a shorter generator clamps the offset and rotates the
    /// velocities within its own (shorter) length; Back must undo exactly
    /// that, not rotate within the restored longer length.
    @Test("Back after a shorter generator restores every velocity")
    func backRestoresVelocitiesAcrossLengths() throws {
        let engine = makeEngine()
        let pv = engine.patternView
        let idx = try #require(pv.pending.trackIndex(for: "kick"))
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 5, n: 26)))
        pv.setPatternOffset(track: "kick", offset: 20)
        for (step, v) in [(0, 0.1), (11, 0.3), (12, 0.6), (25, 0.9)] as [(Int, Float)] {
            pv.setVelocity(track: "kick", step: step, velocity: v)
        }
        let velocities = Array(pv.pending.tracks[idx].velocities.prefix(26))
        let before = try #require(pv.patternSnapshot(track: "kick"))
        pv.setRhythmMode(track: "kick", mode: .euclidean(EuclideanGenerator(k: 3, n: 12)))
        #expect(pv.pending.tracks[idx].length == 12)
        pv.restorePattern(track: "kick", before)
        #expect(pv.pending.tracks[idx].length == 26)
        #expect(Array(pv.pending.tracks[idx].velocities.prefix(26)) == velocities)
    }
}
