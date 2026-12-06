/// One-shot seed of engine-level state from the user's preferences.
/// Idempotent. Called exactly once at app launch from
/// `GroovyBoxApp.init()`.
extension SequencerEngine {
    @MainActor
    func applyPreferences(_ preferences: Preferences) {
        masterVolume = preferences.defaultMasterVolume
        patternView.setChokeLowerWins(preferences.chokeSameStep == .lowerWins)
        // Read live, so a change in the Preferences window applies at the
        // next pad click or paste. Both run on the main thread.
        padClickMode = { MainActor.assumeIsolated { preferences.patternPadClick } }
        trackPasteMode = { MainActor.assumeIsolated { preferences.trackPaste } }
    }
}

/// One-shot seed of pattern-shaped defaults: BPM, groove, track length,
/// per-track engine overrides, and the global gain / spread / drift
/// values. Idempotent. Called exactly once at app launch from
/// `GroovyBoxApp.init()`. The `restoreOrSeed` flow in
/// `SessionPersistence` may overwrite the result if a last-session
/// file or default-preset is loaded -- those paths run after this
/// seeding step.
extension PatternView {
    @MainActor
    func applyDefaults(_ preferences: Preferences) {
        // One batch: the setters below publish once, at its exit, so the
        // callback never sees a half-seeded pattern.
        batch {
            bpm = preferences.defaultBPM
            setGroove(preferences.defaultGrooveStyle)
            // New and cleared tracks take this length (R20); every track
            // starts at it.
            setDefaultTrackLength(preferences.defaultStepCount)
            // Pattern 1 selected, 2..16 empty at that length (R9).
            resetPatternBank()
            for track in pending.tracks.map({ $0.name }) {
                setLength(defaultTrackLength, for: track)
            }

            for track in pending.tracks.map({ $0.name }) {
                if let engineId = preferences.defaultEngineByTrack[track],
                   let engine = SynthEngines.all.first(where: { $0.name == engineId }) {
                    setEngine(track: track, engine: engine)
                }
                setGain(track: track, gain: preferences.defaultTrackGain)
                setPanSpread(track: track, spread: preferences.defaultPanSpread)
                setTimbreDrift(track: track, drift: preferences.defaultTimbreDrift)
            }

            loadDefaultsFromEngines()
            publish()
        }
    }
}
