/// One-shot seed of engine-level state from the user's preferences.
/// Idempotent. Called exactly once at app launch from
/// `GroovyBoxApp.init()`.
extension SequencerEngine {
    @MainActor
    func applyPreferences(_ preferences: Preferences) {
        masterVolume = preferences.defaultMasterVolume
    }
}

/// One-shot seed of pattern-shaped defaults: BPM, groove, step count,
/// per-track engine overrides, and the global gain / spread / drift
/// values. Idempotent. Called exactly once at app launch from
/// `GroovyBoxApp.init()`. The `restoreOrSeed` flow in
/// `SessionPersistence` may overwrite the result if a last-session
/// file or default-preset is loaded -- those paths run after this
/// seeding step.
extension PatternView {
    @MainActor
    func applyDefaults(_ preferences: Preferences) {
        bpm = preferences.defaultBPM
        setGroove(preferences.defaultGrooveStyle)
        if preferences.defaultStepCount != pending.stepCount {
            setStepCount(preferences.defaultStepCount)
        }

        // Each setter call below sets needsSwap = true internally and takes a
        // full pattern snapshot under lock. With ~6 tracks * 4 setters that's
        // ~24 intermediate snapshots discarded before the audio thread sees
        // the final state. Harmless at launch (off the audio path), but a
        // future batch-mutation helper on PatternView would reduce this to
        // one snapshot. See PatternView.loadPreset for the single-trailing-
        // needsSwap model when that helper exists.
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
        needsSwap = true
    }
}
