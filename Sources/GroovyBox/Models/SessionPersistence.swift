import Foundation
import os

/// Owns the `~/Library/Application Support/GroovyBox/last-session.groovy`
/// file that lets the app restore the user's pattern across launches.
/// Save trigger: `NSApplicationWillTerminate` (installed in
/// `GroovyBoxApp.init()`). Load trigger: `restoreOrSeed(into:preferences:)`
/// at launch, AFTER `applyDefaults` has run, so a missing or broken file
/// quietly falls through to the seeded defaults.
enum SessionPersistence {
    private static let log = Logger(
        subsystem: "com.tonefreak.groovybox", category: "SessionPersistence")

    private static let fileName = "last-session.groovy"

    /// Resolved Application Support directory, creating it if needed.
    static func defaultDirectory() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true)
        let dir = support.appendingPathComponent("GroovyBox", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Encode the current pattern (and the params already held inside
    /// `PatternView`) and write to `dir/last-session.groovy`. Caller
    /// chooses `dir`: production passes `defaultDirectory()`; tests
    /// pass a temp directory.
    @MainActor
    static func save(patternView: PatternView, engine: SequencerEngine, to dir: URL) throws {
        let preset = GroovyPreset.from(patternView: patternView, engine: engine)
        let data = try preset.encode()
        let url = dir.appendingPathComponent(fileName)
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            log.error("Failed to write last-session file: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// The whole load of a decoded preset into the app: pattern and per-track
    /// state, LFOs, BPM, track and master FX, master-bus chain. Every load
    /// path (Open, last session, default preset) runs this one function.
    /// `limiterCeiling` is the safety-clip preference, used when the file
    /// carries no limiter ceiling.
    @MainActor
    static func applyLoaded(_ preset: GroovyPreset, to engine: SequencerEngine,
                            limiterCeiling: Float?) {
        // Bypass is never saved: every pattern load starts with all lanes live.
        // Before the push below, which reads the flags.
        engine.clearAllFXBypass()
        // Every load (Open, restore, preset, New Pattern) ends hit picking.
        engine.modAssign.endHitPicking()
        // One publish for the load and its switch: while playing, the
        // loaded selected pattern plays from the next step boundary, the
        // pattern-local clock running on, as a load did before multiple
        // patterns (R13 revised).
        engine.patternView.batch {
            engine.patternView.loadPreset(preset)
            if engine.isPlaying {
                engine.patternView.playNow(engine.patternView.selectedPattern)
            }
        }
        applyLFOs(from: preset, to: engine)
        applyEnvelopes(from: preset, to: engine)
        // Re-sync BPM-locked delays after preset load.  loadPreset writes
        // pending.bpm directly; calling setBPM propagates the new BPM to
        // resyncBPMLockedDelays so every track whose delay has a dlSync*
        // flag gets its echo timing updated immediately (idempotent write
        // + resync). applyAllTrackFX then pushes the restored per-track FX
        // (FXPanel only pushes for the visible track).
        engine.setBPM(engine.patternView.bpm)
        engine.applyAllTrackFX()
        engine.applyMasterBus(preset.masterBus, preferenceLimiterCeiling: limiterCeiling)
    }

    /// Apply persisted LFO configuration to the engine. Called after
    /// a successful preset decode (both restore-on-launch and
    /// user-triggered "Open" flows).
    @MainActor
    static func applyLFOs(from preset: GroovyPreset, to engine: SequencerEngine) {
        // One publish per LFO for the whole load, slot resolution included
        // (plan review 8): the audio thread never plays half an LFO.
        LFO.batch(engine.lfos) {
            applyLFOFields(from: preset, to: engine)
            // The preset may have switched track engines even when it
            // carries no LFO config, so synth slots are re-resolved on
            // every path.
            engine.resolveSynthSlots()
        }
    }

    /// Apply the preset's trigger envelopes; a file without them (written
    /// before 2026-11-04) loads all four off (plan ruling 16). One publish
    /// for the whole bank, slot resolution included.
    @MainActor
    static func applyEnvelopes(from preset: GroovyPreset, to engine: SequencerEngine) {
        let configs = preset.envelopes ?? EnvelopePersistedConfig.defaults(count: engine.envelopes.count)
        TriggerEnvelope.batch(engine.envelopes) {
            for (i, env) in engine.envelopes.enumerated() {
                var c = i < configs.count ? configs[i] : TriggerEnvelope().persisted
                // Track engines are already restored: old pitch keys are
                // renamed per engine here, before resolveSynthSlots.
                c.bindings = ParamMigration.migrateBindings(c.bindings, in: engine.patternView.pending)
                env.apply(c)
            }
            engine.resolveSynthSlots()
        }
    }

    @MainActor
    private static func applyLFOFields(from preset: GroovyPreset, to engine: SequencerEngine) {
        guard let configs = preset.lfos else { return }
        for (i, config) in configs.enumerated() where i < engine.lfos.count {
            engine.lfos[i].enabled = config.enabled
            engine.lfos[i].rateHz = config.rateHz
            engine.lfos[i].shape = config.shape
            // Track engines are already restored (loadPreset runs first),
            // so old pitch keys are renamed per engine here, before the
            // deferred resolveSynthSlots.
            var bindings = ParamMigration.migrateBindings(
                config.bindings, in: engine.patternView.pending)
            if preset.filterCurve == nil {
                // Pre-2026-10-17 file: FREQ amounts were written for the
                // quadratic knob law (track FX are already loaded).
                bindings = ParamMigration.convertFilterFreqBindings(bindings) { t in
                    guard t >= 0, t < Const.tracks.count else { return 1000 }
                    return engine.patternView.trackFX(Const.tracks[t]).filterFreq
                }
            }
            engine.lfos[i].bindings = bindings
            // Slice-C fields fall back to slice-A defaults when absent
            // (pre-slice-C presets).
            engine.lfos[i].rateMode = config.rateMode ?? .free
            engine.lfos[i].division = config.division ?? .quarter
            engine.lfos[i].phaseOffset = config.phaseOffset ?? 0
            engine.lfos[i].polarity = config.polarity ?? .bipolar
        }
    }

    /// Read and decode the last-session file. Throws on missing file or
    /// decode failure -- caller decides how to handle (typically: log
    /// and fall through to defaults).
    static func loadPreset(from dir: URL) throws -> GroovyPreset {
        let url = dir.appendingPathComponent(fileName)
        let data = try Data(contentsOf: url)
        return try GroovyPreset.decode(from: data)
    }

    /// One-shot launch flow. Decides whether to restore the last session,
    /// load the user's default preset, or leave the seeded defaults
    /// intact. Always returns; never throws -- failures fall through to
    /// the seeded-defaults path with a logged warning.
    @MainActor
    static func restoreOrSeed(into engine: SequencerEngine,
                              preferences: Preferences) {
        switch preferences.startupMode {
        case .blankPattern:
            // Seeded defaults are the baseline (plan review 5).
            engine.markPresetBaseline()
            return
        case .lastPattern:
            do {
                let dir = try defaultDirectory()
                let preset = try loadPreset(from: dir)
                applyLoaded(preset, to: engine,
                            limiterCeiling: preferences.safetyClipCeiling)
                // No baseline: the restored session may hold work that was
                // never saved, so the first load asks.
            } catch {
                log.info("No last-session file or load failed; using seeded defaults: \(String(describing: error), privacy: .public)")
                engine.markPresetBaseline()
            }
        case .defaultPreset:
            guard let bookmark = preferences.defaultPresetBookmark else {
                log.info("Default-preset mode but no bookmark; using seeded defaults")
                engine.markPresetBaseline()
                return
            }
            do {
                var stale = false
                // TODO(v0.8): if `stale` is true after the resolve below, re-create
                // the bookmark from the resolved URL and write it back to
                // `preferences.defaultPresetBookmark` to prevent eventual expiry.
                let url = try URL(
                    resolvingBookmarkData: bookmark,
                    options: [.withSecurityScope],
                    relativeTo: nil,
                    bookmarkDataIsStale: &stale)
                let didStart = url.startAccessingSecurityScopedResource()
                defer {
                    if didStart { url.stopAccessingSecurityScopedResource() }
                }
                let data = try Data(contentsOf: url)
                let preset = try GroovyPreset.decode(from: data)
                applyLoaded(preset, to: engine,
                            limiterCeiling: preferences.safetyClipCeiling)
                if engine.patternView.presetName == nil {
                    engine.patternView.presetName = GroovyPreset.displayName(for: url)
                }
                engine.markPresetBaseline()
            } catch {
                log.info("Default preset load failed; using seeded defaults: \(String(describing: error), privacy: .public)")
                engine.markPresetBaseline()
            }
        }
    }
}
