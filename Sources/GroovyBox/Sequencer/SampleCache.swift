import Foundation
import os

/// Reference-counted wrapper for pre-rendered sample data.
/// Avoids copying Float arrays when voices are activated from the cache.
final class SampleRef: @unchecked Sendable {
    let data: [Float]
    var count: Int { data.count }
    init(_ data: [Float]) { self.data = data }
    init(_ data: [Double]) { self.data = data.map { Float($0) } }
}

final class SampleCache: @unchecked Sendable {
    /// Lock protects hits / tonalHits during writes. Audio thread reads
    /// are safe because we only swap completed dictionaries atomically.
    private let lock = OSAllocatedUnfairLock()
    /// Single-sample cache, used by tracks running a percussion engine.
    private var hits: [String: SampleRef] = [:]
    /// Per-track per-note cache used by tracks running a tonal engine.
    /// `tonalHits[track][note] = SampleRef`. Bass is just one entry here.
    private var tonalHits: [String: [String: SampleRef]] = [:]
    /// Timbre-drifted variants played by stem B of multi-stem tracks
    /// (Phase / Polyrhythm) with `timbreDrift > 0`. Absent for every other
    /// track; lookups then fall back to the plain sample.
    private var driftedHits: [String: SampleRef] = [:]
    private var driftedTonalHits: [String: [String: SampleRef]] = [:]
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")
    /// Drifted variants render on their own lower-priority serial queue so
    /// plain re-renders (the sound the user is tweaking) never wait behind
    /// them. Generation counters keep the two queues independent.
    private let driftQueue = DispatchQueue(label: "com.groovybox.samplecache.drift", qos: .utility)
    /// Per-track generation counter. Incremented on each invalidate call;
    /// queued work skips rendering if the generation has advanced.
    private var generation: [String: Int] = [:]
    /// Separate per-track counter for drifted renders, so a drift-only
    /// re-render never cancels an in-flight render of the plain sample.
    /// A full `invalidate` bumps both.
    private var driftGeneration: [String: Int] = [:]

    private(set) var isReady = false

    /// Single-sample lookup for percussion tracks. Called from the audio
    /// thread -- lock-free read. `drifted` asks for the stem-B variant and
    /// falls back to the plain sample when none exists.
    func hitSample(for track: String, drifted: Bool = false) -> SampleRef? {
        lock.withLock {
            if drifted, let d = driftedHits[track] { return d }
            return hits[track]
        }
    }

    /// Per-note lookup for tonal tracks. Called from the audio thread --
    /// lock-free read. `drifted` behaves as in `hitSample(for:drifted:)`.
    func tonalHitSample(for track: String, note: String, drifted: Bool = false) -> SampleRef? {
        lock.withLock {
            if drifted, let d = driftedTonalHits[track]?[note] { return d }
            return tonalHits[track]?[note]
        }
    }

    /// Block until all queued renders (invalidations, drifted variants)
    /// have finished. For tests and offline export; never call from the
    /// audio thread.
    func waitUntilIdle() {
        // Drift jobs are enqueued by the caller, never from inside a plain
        // job, so syncing both queues covers everything queued so far.
        queue.sync {}
        driftQueue.sync {}
    }

    func renderAll(tracks: [TrackState], userParams: [String: [String: Double]]) {
        var newHits: [String: SampleRef] = [:]
        var newTonalHits: [String: [String: SampleRef]] = [:]

        for track in tracks {
            let params = mergedParams(engine: track.engine, userParams: userParams[track.name])
            if track.engine.isTonal {
                var perNote: [String: SampleRef] = [:]
                for note in Const.bassNoteNames {
                    perNote[note] = renderNote(engine: track.engine, params: params, note: note)
                }
                newTonalHits[track.name] = perNote
            } else {
                newHits[track.name] = renderHit(engine: track.engine, params: params)
            }
        }

        let finalHits = newHits
        let finalTonal = newTonalHits
        lock.withLock {
            hits = finalHits
            tonalHits = finalTonal
        }
        isReady = true

        // Drifted variants render after the plain samples are published,
        // on the drift queue, so the normal sound is never held up.
        for track in tracks {
            let params = mergedParams(engine: track.engine, userParams: userParams[track.name])
            scheduleDrift(track: track, params: params, resetExisting: true)
        }
    }

    /// Re-render the plain sample(s) for `track`, then its drifted variants.
    /// `resetDrift` drops the old drifted variants immediately (engine
    /// switch: stem B falls back to plain rather than playing the old
    /// engine); knob drags leave it false so the old variant keeps playing
    /// until its replacement lands.
    func invalidate(track: TrackState, userParams: [String: Double], resetDrift: Bool = false) {
        let name = track.name
        let gen: Int = lock.withLock {
            generation[name, default: 0] += 1
            return generation[name]!
        }

        queue.async { [self] in
            // Skip if a newer invalidation has been queued
            let current = lock.withLock { generation[name, default: 0] }
            guard gen == current else { return }

            let params = mergedParams(engine: track.engine, userParams: userParams)
            if track.engine.isTonal {
                // Clear any stale percussion entry; ensure the tonal dict
                // exists so per-note publishes can assign into it.
                lock.withLock {
                    hits.removeValue(forKey: name)
                    if tonalHits[name] == nil { tonalHits[name] = [:] }
                }

                // Render the notes the track is actually playing first, so
                // the playing note becomes audible after one render
                // (~150 ms in debug for FM4Op) instead of waiting for all
                // 21 to complete (~2.8 s).
                let priorityNotes = orderedNotesForTrack(track: track)
                for note in priorityNotes {
                    // Skip if a newer invalidation has superseded us.
                    let still = lock.withLock { generation[name, default: 0] }
                    guard gen == still else { return }

                    let ref = renderNote(engine: track.engine, params: params, note: note)
                    lock.withLock {
                        // Re-check under the lock so a stale render after a
                        // newer invalidation doesn't overwrite the new dict.
                        guard generation[name, default: 0] == gen else { return }
                        tonalHits[name]?[note] = ref
                    }
                }
            } else {
                let ref = renderHit(engine: track.engine, params: params)
                lock.withLock {
                    hits[name] = ref
                    tonalHits.removeValue(forKey: name)
                }
            }
        }

        scheduleDrift(track: track,
                      params: mergedParams(engine: track.engine, userParams: userParams),
                      resetExisting: resetDrift)
    }

    /// Re-render only the drifted stem-B variants for `track` (timbre
    /// drift changed, or the track entered / left a multi-stem mode). The
    /// plain sample is left alone, so a drift knob drag never re-renders
    /// the main sound. Existing drifted variants keep playing until their
    /// replacements land.
    func invalidateDrift(track: TrackState, userParams: [String: Double]) {
        scheduleDrift(track: track,
                      params: mergedParams(engine: track.engine, userParams: userParams),
                      resetExisting: false)
    }

    /// Only multi-stem tracks with non-zero drift get drifted variants.
    private static func wantsDrift(_ track: TrackState) -> Bool {
        track.stemA != nil && track.stemB != nil && track.timbreDrift > 0
    }

    /// Bump the track's drift generation and, if the track wants drift,
    /// queue a render of its drifted variants. Tracks that don't want drift
    /// have their variants removed synchronously, so stem B falls back to
    /// the plain sample immediately.
    private func scheduleDrift(track: TrackState, params: [String: Double], resetExisting: Bool) {
        let name = track.name
        let wants = Self.wantsDrift(track)
        let gen: Int = lock.withLock {
            driftGeneration[name, default: 0] += 1
            if !wants || resetExisting {
                driftedHits.removeValue(forKey: name)
                driftedTonalHits.removeValue(forKey: name)
            }
            return driftGeneration[name, default: 0]
        }
        guard wants else { return }

        let drifted = TimbreDrift.driftedParams(
            params, ranges: track.engine.paramRanges,
            discrete: Set(track.engine.discreteParams.keys),
            drift: track.timbreDrift, seed: TimbreDrift.seed(for: name))

        driftQueue.async { [self] in
            let current = lock.withLock { driftGeneration[name, default: 0] }
            guard gen == current else { return }

            if track.engine.isTonal {
                lock.withLock {
                    guard driftGeneration[name, default: 0] == gen else { return }
                    driftedHits.removeValue(forKey: name)
                    if driftedTonalHits[name] == nil { driftedTonalHits[name] = [:] }
                }
                for note in orderedNotesForTrack(track: track) {
                    let still = lock.withLock { driftGeneration[name, default: 0] }
                    guard gen == still else { return }

                    let ref = renderNote(engine: track.engine, params: drifted, note: note)
                    lock.withLock {
                        guard driftGeneration[name, default: 0] == gen else { return }
                        driftedTonalHits[name]?[note] = ref
                    }
                }
            } else {
                let ref = renderHit(engine: track.engine, params: drifted)
                lock.withLock {
                    guard driftGeneration[name, default: 0] == gen else { return }
                    driftedHits[name] = ref
                    driftedTonalHits.removeValue(forKey: name)
                }
            }
        }
    }

    /// Render one percussion hit (half a second, silence-trimmed).
    private func renderHit(engine: any SynthEngine, params: [String: Double]) -> SampleRef {
        var samples = engine.render(sampleCount: Const.sampleRate / 2,
                                    sampleRate: Const.sampleRate, params: params)
        trimSilence(&samples)
        return SampleRef(samples)
    }

    /// Render one tonal note (one second, silence-trimmed).
    private func renderNote(engine: any SynthEngine, params: [String: Double], note: String) -> SampleRef {
        var noteParams = params
        noteParams["note_hz"] = Const.bassNotes[note] ?? 65.41
        var samples = engine.render(sampleCount: Const.sampleRate,
                                    sampleRate: Const.sampleRate, params: noteParams)
        trimSilence(&samples)
        return SampleRef(samples)
    }

    /// Notes the track is currently using (deduplicated, in encounter order),
    /// followed by the rest of `Const.bassNoteNames`. Renders for the playing
    /// notes appear in the cache first; the rest fill in afterward.
    private func orderedNotesForTrack(track: TrackState) -> [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for note in track.notes where Const.bassNotes[note] != nil {
            if seen.insert(note).inserted { ordered.append(note) }
        }
        for note in Const.bassNoteNames where !seen.contains(note) {
            ordered.append(note)
        }
        return ordered
    }

    private func mergedParams(engine: any SynthEngine, userParams: [String: Double]?) -> [String: Double] {
        var params = engine.defaultParams
        if let overrides = userParams {
            for (k, v) in overrides { params[k] = v }
        }
        return params
    }

    private func trimSilence(_ samples: inout [Float]) {
        var lastNonZero = samples.count - 1
        while lastNonZero > 0 && abs(samples[lastNonZero]) < Const.silenceThreshold {
            lastNonZero -= 1
        }
        samples = Array(samples.prefix(lastNonZero + 1))

        // Fade out the last N samples to prevent clicks from truncation
        let fadeLen = min(Const.trimFadeLength, samples.count)
        for i in 0..<fadeLen {
            let idx = samples.count - fadeLen + i
            samples[idx] *= Float(fadeLen - i) / Float(fadeLen)
        }
    }
}
