import Foundation
import os
import GroovyDSP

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

    /// Streaming voice pool for tracks whose engine is streamed
    /// (`streamKind != 0`). For those the cache calibrates and publishes a
    /// setup instead of rendering samples (ruling 5). Set once before the
    /// first `renderAll`; nil = streamed tracks stay silent (tests).
    var streaming: StreamingVoices?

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
            if track.engine.streamKind != 0 {
                // Cancel queued renders / setups for the track (the drift
                // counter too: the setup carries the drifted params) and
                // drop its old samples, then publish synchronously.
                let gen: Int = lock.withLock {
                    generation[track.name, default: 0] += 1
                    driftGeneration[track.name, default: 0] += 1
                    dropCachedSamples(track.name)
                    return generation[track.name, default: 0]
                }
                if let index = Self.trackIndex(track.name) {
                    let setup = streamedSetup(track: track, params: params)
                    // Publish under the lock with a generation re-check, like
                    // publishStreamed, so it orders against queued jobs'
                    // clearTrack / publish.
                    lock.withLock {
                        guard generation[track.name, default: 0] == gen else { return }
                        streaming?.publish(track: index, setup: setup)
                    }
                }
                continue
            }
            // Bump the generation so a queued publishStreamed job from a
            // previous (streamed) engine cannot republish over this clear.
            lock.withLock {
                generation[track.name, default: 0] += 1
                if let index = Self.trackIndex(track.name) { streaming?.clearTrack(index) }
            }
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
        for track in tracks where track.engine.streamKind == 0 {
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
        if track.engine.streamKind != 0 {
            publishStreamed(track: track, userParams: userParams)
            return
        }
        let name = track.name
        let gen: Int = lock.withLock {
            generation[name, default: 0] += 1
            return generation[name]!
        }

        queue.async { [self] in
            // Skip if a newer invalidation has been queued
            let current = lock.withLock { generation[name, default: 0] }
            guard gen == current else { return }

            // The track left a streamed engine (or never had one): stop
            // new streamed triggers. Ringing streamed voices finish. The
            // re-check and the clear happen together under the lock (as in
            // publishStreamed): otherwise a renderAll that bumps the
            // generation and publishes a streamed setup between the check
            // above and this clear would be overwritten with NONE.
            let cleared: Bool = lock.withLock {
                guard generation[name, default: 0] == gen else { return false }
                if let index = Self.trackIndex(name) { streaming?.clearTrack(index) }
                return true
            }
            guard cleared else { return }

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
        if track.engine.streamKind != 0 {
            publishStreamed(track: track, userParams: userParams)
            return
        }
        scheduleDrift(track: track,
                      params: mergedParams(engine: track.engine, userParams: userParams),
                      resetExisting: false)
    }

    // MARK: - Streamed engines

    private static func trackIndex(_ name: String) -> Int? {
        Const.tracks.firstIndex(of: name)
    }

    /// Calibrated setup for a streamed track (drifted stem-B values only
    /// when the track wants drift). Slow: calibrates whole hits.
    private func streamedSetup(track: TrackState, params: [String: Double]) -> GDSPTrackSetup {
        StreamedEngines.setup(engine: track.engine, params: params,
                              drift: Self.wantsDrift(track) ? track.timbreDrift : 0,
                              trackName: track.name)
    }

    /// Remove every cached sample of `name`. Call with `lock` held.
    private func dropCachedSamples(_ name: String) {
        hits.removeValue(forKey: name)
        tonalHits.removeValue(forKey: name)
        driftedHits.removeValue(forKey: name)
        driftedTonalHits.removeValue(forKey: name)
    }

    /// Streamed counterpart of `invalidate` / `invalidateDrift`: drop the
    /// track's cached samples now, then calibrate and publish its setup on
    /// the render queue. One setup holds both the base and the drifted
    /// params, so knob and drift changes share the plain generation
    /// counter; the drift counter is bumped to cancel queued drift renders
    /// from a previous engine.
    private func publishStreamed(track: TrackState, userParams: [String: Double]) {
        let name = track.name
        guard let index = Self.trackIndex(name) else { return }
        let gen: Int = lock.withLock {
            generation[name, default: 0] += 1
            driftGeneration[name, default: 0] += 1
            dropCachedSamples(name)
            return generation[name, default: 0]
        }

        queue.async { [self] in
            let current = lock.withLock { generation[name, default: 0] }
            guard gen == current else { return }
            let setup = streamedSetup(track: track,
                                      params: mergedParams(engine: track.engine, userParams: userParams))
            lock.withLock {
                // A newer invalidation superseded this one while calibrating.
                guard generation[name, default: 0] == gen else { return }
                streaming?.publish(track: index, setup: setup)
            }
        }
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
