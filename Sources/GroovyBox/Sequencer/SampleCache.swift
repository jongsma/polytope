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
    /// Lock protects hits/bassHits during writes. Audio thread reads are
    /// safe because we only swap completed dictionaries atomically.
    private let lock = OSAllocatedUnfairLock()
    private var hits: [String: SampleRef] = [:]
    private var bassHits: [String: SampleRef] = [:]
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")
    /// Per-track generation counter. Incremented on each invalidate call;
    /// queued work skips rendering if the generation has advanced.
    private var generation: [String: Int] = [:]

    private(set) var isReady = false

    /// Get hit sample. Called from audio thread -- lock-free read.
    /// Returns a reference-counted wrapper; no array copy.
    func hitSample(for track: String) -> SampleRef? {
        lock.withLock { hits[track] }
    }

    func bassHitSample(for note: String) -> SampleRef? {
        lock.withLock { bassHits[note] }
    }

    func renderAll(tracks: [TrackState], userParams: [String: [String: Double]]) {
        var newHits: [String: SampleRef] = [:]
        var newBassHits: [String: SampleRef] = [:]

        for track in tracks {
            let params = mergedParams(engine: track.engine, userParams: userParams[track.name])
            if track.name == "bass" {
                for note in Const.bassNoteNames {
                    var noteParams = params
                    noteParams["note_hz"] = Const.bassNotes[note] ?? 65.41
                    var samples = track.engine.render(sampleCount: Const.sampleRate,
                                                      sampleRate: Const.sampleRate, params: noteParams)
                    trimSilence(&samples)
                    newBassHits[note] = SampleRef(samples)
                }
            } else {
                var samples = track.engine.render(sampleCount: Const.sampleRate / 2,
                                                   sampleRate: Const.sampleRate, params: params)
                trimSilence(&samples)
                newHits[track.name] = SampleRef(samples)
            }
        }

        let finalHits = newHits
        let finalBass = newBassHits
        lock.withLock {
            hits = finalHits
            bassHits = finalBass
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
            if name == "bass" {
                var newBass: [String: SampleRef] = [:]
                for note in Const.bassNoteNames {
                    // Check again between expensive renders
                    let still = lock.withLock { generation[name, default: 0] }
                    guard gen == still else { return }

                    var noteParams = params
                    noteParams["note_hz"] = Const.bassNotes[note] ?? 65.41
                    var samples = track.engine.render(sampleCount: Const.sampleRate,
                                                      sampleRate: Const.sampleRate, params: noteParams)
                    trimSilence(&samples)
                    newBass[note] = SampleRef(samples)
                }
                let finalBass = newBass
                lock.withLock { bassHits = finalBass }
            } else {
                var samples = track.engine.render(sampleCount: Const.sampleRate / 2,
                                                   sampleRate: Const.sampleRate, params: params)
                trimSilence(&samples)
                let ref = SampleRef(samples)
                lock.withLock { hits[name] = ref }
            }
        }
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
