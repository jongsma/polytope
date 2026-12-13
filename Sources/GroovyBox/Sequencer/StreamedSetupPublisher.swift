import Foundation
import os
import GroovyDSP

/// Calibrates each track's streamed setup and publishes it into the
/// streaming voice pool (`StreamingVoices`). Every voice plays in the C++
/// pool; nothing here is read by the audio thread.
///
/// `publishAll` publishes synchronously; `invalidate` calibrates on a
/// serial queue, a tonal engine in two phases (A9: the playing notes,
/// then all 21). A per-track generation counter cancels queued work an
/// engine switch or newer edit has superseded, also between the note
/// calibrations of a running job. The lock
/// orders UI-thread publishes and clears against queued jobs' publishes
/// (the generation re-check and the publish happen together under it); it
/// is never taken on the audio thread.
///
/// Seed-scale cache (v0.9 known issues): each published setup whose seed
/// scales were computed fresh (`publishAll`, phase 2, a phase 1 that
/// missed) leaves its scales in `scaleCache`, keyed by track. A Scanned
/// phase 1 with the same engine, drift and menus reuses them (only with
/// an exciter that does not draw from the seed, where they are exactly 1:
/// `StreamedEngines.reusesSeedScales`), so it renders only the reference
/// note and the playing notes; phase 2
/// recomputes them, so the final setup is unchanged. An engine switch,
/// drift change or menu change misses the cache. The Noise exciter never
/// reuses; its phase 1 publishes coarse scales (the pre-saturation ratio,
/// `StreamedEngines.coarsensSeedScales`) that are never cached, and phase 2
/// the exact ones.
///
/// A track whose engine does not stream (`streamKind == 0`, only test
/// fixtures now) has its setup cleared and plays nothing.
final class StreamedSetupPublisher: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private let queue = DispatchQueue(label: "com.groovybox.setuppublisher")
    /// Per-track generation counter. Incremented on each publish or clear;
    /// queued work skips publishing if the generation has advanced.
    private var generation: [String: Int] = [:]

    /// The seed scales of a track's last fresh-scale setup, with what they
    /// were computed for. Read and written under `lock`.
    private struct ScaleCacheEntry {
        let engine: String
        let drift: Float
        let disc: [UInt8]
        let scales: StreamedEngines.SeedScales
    }
    private var scaleCache: [String: ScaleCacheEntry] = [:]
    /// Published phase-1 setups that carried cached scales (tests).
    private var scaleReuses = 0
    var scaleReusesForTesting: Int {
        get { lock.withLock { scaleReuses } }
    }
    /// Published phase-1 setups that carried coarse scales (tests).
    private var scaleCoarse = 0
    var scaleCoarseForTesting: Int {
        get { lock.withLock { scaleCoarse } }
    }
    /// The cached exact scales of `name` (tests).
    func cachedScalesForTesting(_ name: String) -> StreamedEngines.SeedScales? {
        lock.withLock { scaleCache[name]?.scales }
    }

    /// Streaming voice pool the setups are published into. Set once before
    /// the first `publishAll`; nil = every track stays silent (tests).
    var streaming: StreamingVoices?

    /// Block until every queued setup publish has finished. For tests and
    /// offline export; never call from the audio thread.
    func waitUntilIdle() {
        queue.sync {}
    }

    /// Publish every track's setup synchronously (slow: calibrates whole
    /// hits), cancelling queued work for each track. `multiStem` names the
    /// tracks that have stems in any pattern (R6,
    /// `SequencerPattern.multiStemTrackNames`): only they get the drifted
    /// stem-B params.
    func publishAll(tracks: [TrackState], userParams: [String: [String: Double]],
                    multiStem: Set<String>) {
        for track in tracks {
            guard track.engine.streamKind != 0 else {
                clear(track.name)
                continue
            }
            let params = mergedParams(engine: track.engine, userParams: userParams[track.name])
            let gen: Int = lock.withLock {
                generation[track.name, default: 0] += 1
                return generation[track.name, default: 0]
            }
            if let index = Self.trackIndex(track.name) {
                let drift = Self.wantsDrift(track, multiStem: multiStem.contains(track.name))
                    ? track.timbreDrift : 0
                let setup = StreamedEngines.setup(engine: track.engine, params: params,
                                                  drift: drift, trackName: track.name)
                // Publish under the lock with a generation re-check, like
                // publishStreamed, so it orders against queued jobs'
                // publishes.
                lock.withLock {
                    guard generation[track.name, default: 0] == gen else { return }
                    streaming?.publish(track: index, setup: setup)
                    scaleCache[track.name] = Self.cacheEntry(engine: track.engine, drift: drift, setup: setup)
                }
            }
        }
    }

    /// Recalibrate and republish `track`'s setup on the queue (knob change
    /// or engine switch). A track whose engine does not stream is cleared
    /// synchronously. Also the entry point for timbre
    /// drift changes and multi-stem mode changes: one setup holds both the
    /// base and the drifted params. `multiStem`: the track has stems in any
    /// pattern (R6, `SequencerPattern.anyPatternMultiStem`). `playingNotes`:
    /// the notes a tonal engine calibrates first (A9 phase 1), the union
    /// over every pattern (`playingNotes(_:)` of
    /// `SequencerPattern.trackRhythms(track:)`).
    func invalidate(track: TrackState, userParams: [String: Double], multiStem: Bool,
                    playingNotes: Set<Int>) {
        guard track.engine.streamKind != 0 else {
            clear(track.name)
            return
        }
        publishStreamed(track: track, userParams: userParams, multiStem: multiStem,
                        playingNotes: playingNotes)
    }

    // MARK: - Setups

    private static func trackIndex(_ name: String) -> Int? {
        Const.tracks.firstIndex(of: name)
    }

    /// Stop new triggers on `name` (its engine does not stream). Bumping
    /// the generation keeps a queued publish from a previous (streamed)
    /// engine from republishing over the clear; ringing voices finish.
    private func clear(_ name: String) {
        lock.withLock {
            generation[name, default: 0] += 1
            scaleCache[name] = nil
            if let index = Self.trackIndex(name) { streaming?.clearTrack(index) }
        }
    }

    private static func discBytes(_ p: GDSPParams) -> [UInt8] {
        var d = p.disc
        return withUnsafeBytes(of: &d) { Array($0) }
    }

    /// The cache entry for a setup computed with fresh seed scales.
    private static func cacheEntry(engine: any SynthEngine, drift: Float,
                                   setup: GDSPTrackSetup) -> ScaleCacheEntry {
        ScaleCacheEntry(engine: engine.name, drift: drift, disc: discBytes(setup.base),
                        scales: StreamedEngines.seedScales(of: setup))
    }

    /// The cached scales for `name`, when they were computed for this
    /// engine, drift (exactly) and menus.
    private func cachedScales(_ name: String, engine: any SynthEngine, drift: Float,
                              params: [String: Double]) -> StreamedEngines.SeedScales? {
        let disc = Self.discBytes(StreamedEngines.gdspParams(engine: engine, params: params))
        return lock.withLock {
            guard let e = scaleCache[name], e.engine == engine.name, e.drift == drift, e.disc == disc
            else { return nil }
            return e.scales
        }
    }

    /// Bump the generation, then calibrate and publish the track's setup
    /// on the queue. One setup holds both the base and the drifted params,
    /// so knob and drift changes share one generation counter.
    private func publishStreamed(track: TrackState, userParams: [String: Double], multiStem: Bool,
                                 playingNotes: Set<Int>) {
        let name = track.name
        guard let index = Self.trackIndex(name) else { return }
        let gen: Int = lock.withLock {
            generation[name, default: 0] += 1
            return generation[name, default: 0]
        }

        queue.async { [self] in
            let stale = { [self] in lock.withLock { generation[name, default: 0] != gen } }
            guard !stale() else { return }
            let params = mergedParams(engine: track.engine, userParams: userParams)
            let drift = Self.wantsDrift(track, multiStem: multiStem) ? track.timbreDrift : 0
            // A9: a tonal engine first calibrates only the notes the track
            // plays (plus the reference note) and publishes, so a knob drag
            // is heard within one short calibration; then all 21 notes.
            // Percussion has one calibration and publishes once.
            var phases: [Set<Int>?] = [nil]
            if gdsp_engine_is_tonal(track.engine.streamKind) != 0 {
                phases.insert(playingNotes.isEmpty ? [StreamedEngines.fallbackNoteIndex] : playingNotes,
                              at: 0)
            }
            for notes in phases {
                // Scanned phase 1 reuses the last fresh seed scales when
                // they match (see the class comment); phase 2 never does.
                let reuse = notes != nil && StreamedEngines.reusesSeedScales(track.engine, params: params)
                    ? cachedScales(name, engine: track.engine, drift: drift, params: params) : nil
                // Scanned Noise phase 1 publishes coarse scales instead;
                // phase 2 makes them exact (2026-12-12 Noise latency).
                let coarse = notes != nil && reuse == nil
                    && StreamedEngines.coarsensSeedScales(track.engine, params: params)
                // nil: a newer invalidation superseded this one mid-way.
                guard let setup = StreamedEngines.setup(engine: track.engine, params: params, drift: drift,
                                                        trackName: name, notes: notes, isStale: stale,
                                                        reuseScales: reuse, coarseScales: coarse)
                else { return }
                let published: Bool = lock.withLock {
                    // A newer invalidation superseded this one while calibrating.
                    guard generation[name, default: 0] == gen else { return false }
                    streaming?.publish(track: index, setup: setup)
                    if reuse != nil { scaleReuses += 1 }
                    if coarse { scaleCoarse += 1 }
                    // Only exact scales are cached (coarse ones never are).
                    if reuse == nil && !coarse {
                        scaleCache[name] = Self.cacheEntry(engine: track.engine, drift: drift, setup: setup)
                    }
                    return true
                }
                guard published else { return }
            }
        }
    }

    /// Note indices the track plays (A9 phase 1): its on-steps within its
    /// length, either stem included; C2 when it plays none.
    static func playingNotes(_ track: TrackState) -> Set<Int> {
        playingNotes([TrackRhythm(track)])
    }

    /// The union of the notes `rows` play (a track's rhythm in every
    /// pattern); C2 when none plays any.
    static func playingNotes(_ rows: [TrackRhythm]) -> Set<Int> {
        var out = Set<Int>()
        for row in rows {
            let n = min(row.length, row.steps.count, row.notes.count)
            for s in 0..<max(n, 0) {
                let on = row.steps[s] || (row.stemA.map { s < $0.count && $0[s] } ?? false)
                    || (row.stemB.map { s < $0.count && $0[s] } ?? false)
                // From the note names: the working copy's cached indices
                // may be stale.
                if on { out.insert(StreamedEngines.resolveNoteIndex(row.notes[s])) }
            }
        }
        if out.isEmpty { out.insert(StreamedEngines.fallbackNoteIndex) }
        return out
    }

    /// Only tracks with stems in some pattern (R6) and non-zero drift get
    /// drifted variants.
    private static func wantsDrift(_ track: TrackState, multiStem: Bool) -> Bool {
        multiStem && track.timbreDrift > 0
    }

    private func mergedParams(engine: any SynthEngine, userParams: [String: Double]?) -> [String: Double] {
        var params = engine.defaultParams
        if let overrides = userParams {
            for (k, v) in overrides { params[k] = v }
        }
        return params
    }
}
