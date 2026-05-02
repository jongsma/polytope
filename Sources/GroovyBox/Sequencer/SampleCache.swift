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
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")
    /// Per-track generation counter. Incremented on each invalidate call;
    /// queued work skips rendering if the generation has advanced.
    private var generation: [String: Int] = [:]

    private(set) var isReady = false

    /// Single-sample lookup for percussion tracks. Called from the audio
    /// thread -- lock-free read.
    func hitSample(for track: String) -> SampleRef? {
        lock.withLock { hits[track] }
    }

    /// Per-note lookup for tonal tracks. Called from the audio thread --
    /// lock-free read.
    func tonalHitSample(for track: String, note: String) -> SampleRef? {
        lock.withLock { tonalHits[track]?[note] }
    }

    func renderAll(tracks: [TrackState], userParams: [String: [String: Double]]) {
        var newHits: [String: SampleRef] = [:]
        var newTonalHits: [String: [String: SampleRef]] = [:]

        for track in tracks {
            let params = mergedParams(engine: track.engine, userParams: userParams[track.name])
            if track.engine.isTonal {
                var perNote: [String: SampleRef] = [:]
                for note in Const.bassNoteNames {
                    var noteParams = params
                    noteParams["note_hz"] = Const.bassNotes[note] ?? 65.41
                    var samples = track.engine.render(sampleCount: Const.sampleRate,
                                                      sampleRate: Const.sampleRate, params: noteParams)
                    trimSilence(&samples)
                    perNote[note] = SampleRef(samples)
                }
                newTonalHits[track.name] = perNote
            } else {
                var samples = track.engine.render(sampleCount: Const.sampleRate / 2,
                                                   sampleRate: Const.sampleRate, params: params)
                trimSilence(&samples)
                newHits[track.name] = SampleRef(samples)
            }
        }

        let finalHits = newHits
        let finalTonal = newTonalHits
        lock.withLock {
            hits = finalHits
            tonalHits = finalTonal
        }
        isReady = true
    }

    func invalidate(track: TrackState, userParams: [String: Double]) {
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

                    var noteParams = params
                    noteParams["note_hz"] = Const.bassNotes[note] ?? 65.41
                    var samples = track.engine.render(sampleCount: Const.sampleRate,
                                                      sampleRate: Const.sampleRate, params: noteParams)
                    trimSilence(&samples)
                    let ref = SampleRef(samples)
                    lock.withLock {
                        // Re-check under the lock so a stale render after a
                        // newer invalidation doesn't overwrite the new dict.
                        guard generation[name, default: 0] == gen else { return }
                        tonalHits[name]?[note] = ref
                    }
                }
            } else {
                var samples = track.engine.render(sampleCount: Const.sampleRate / 2,
                                                   sampleRate: Const.sampleRate, params: params)
                trimSilence(&samples)
                let ref = SampleRef(samples)
                lock.withLock {
                    hits[name] = ref
                    tonalHits.removeValue(forKey: name)
                }
            }
        }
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
