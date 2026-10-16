import Foundation
import os
import GroovyDSP

/// Calibrates each track's streamed setup and publishes it into the
/// streaming voice pool (`StreamingVoices`). Every voice plays in the C++
/// pool; nothing here is read by the audio thread.
///
/// `publishAll` publishes synchronously; `invalidate` calibrates on a
/// serial queue. A per-track generation counter cancels queued work an
/// engine switch or newer edit has superseded. The lock
/// orders UI-thread publishes and clears against queued jobs' publishes
/// (the generation re-check and the publish happen together under it); it
/// is never taken on the audio thread.
///
/// A track whose engine does not stream (`streamKind == 0`, only test
/// fixtures now) has its setup cleared and plays nothing.
final class StreamedSetupPublisher: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock()
    private let queue = DispatchQueue(label: "com.groovybox.setuppublisher")
    /// Per-track generation counter. Incremented on each publish or clear;
    /// queued work skips publishing if the generation has advanced.
    private var generation: [String: Int] = [:]

    /// Streaming voice pool the setups are published into. Set once before
    /// the first `publishAll`; nil = every track stays silent (tests).
    var streaming: StreamingVoices?

    /// Block until every queued setup publish has finished. For tests and
    /// offline export; never call from the audio thread.
    func waitUntilIdle() {
        queue.sync {}
    }

    /// Publish every track's setup synchronously (slow: calibrates whole
    /// hits), cancelling queued work for each track.
    func publishAll(tracks: [TrackState], userParams: [String: [String: Double]]) {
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
                let setup = streamedSetup(track: track, params: params)
                // Publish under the lock with a generation re-check, like
                // publishStreamed, so it orders against queued jobs'
                // publishes.
                lock.withLock {
                    guard generation[track.name, default: 0] == gen else { return }
                    streaming?.publish(track: index, setup: setup)
                }
            }
        }
    }

    /// Recalibrate and republish `track`'s setup on the queue (knob change
    /// or engine switch). A track whose engine does not stream is cleared
    /// synchronously. Also the entry point for timbre
    /// drift changes and multi-stem mode changes: one setup holds both the
    /// base and the drifted params.
    func invalidate(track: TrackState, userParams: [String: Double]) {
        guard track.engine.streamKind != 0 else {
            clear(track.name)
            return
        }
        publishStreamed(track: track, userParams: userParams)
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
            if let index = Self.trackIndex(name) { streaming?.clearTrack(index) }
        }
    }

    /// Calibrated setup for a streamed track (drifted stem-B values only
    /// when the track wants drift). Slow: calibrates whole hits.
    private func streamedSetup(track: TrackState, params: [String: Double]) -> GDSPTrackSetup {
        StreamedEngines.setup(engine: track.engine, params: params,
                              drift: Self.wantsDrift(track) ? track.timbreDrift : 0,
                              trackName: track.name)
    }

    /// Bump the generation, then calibrate and publish the track's setup
    /// on the queue. One setup holds both the base and the drifted params,
    /// so knob and drift changes share one generation counter.
    private func publishStreamed(track: TrackState, userParams: [String: Double]) {
        let name = track.name
        guard let index = Self.trackIndex(name) else { return }
        let gen: Int = lock.withLock {
            generation[name, default: 0] += 1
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

    private func mergedParams(engine: any SynthEngine, userParams: [String: Double]?) -> [String: Double] {
        var params = engine.defaultParams
        if let overrides = userParams {
            for (k, v) in overrides { params[k] = v }
        }
        return params
    }
}
