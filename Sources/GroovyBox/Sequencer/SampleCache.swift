import Foundation

final class SampleCache: @unchecked Sendable {
    private let bridge: AudioBridge
    private var hits: [String: [Float]] = [:]
    private var bassHits: [String: [Float]] = [:]  // keyed by note name (e.g. "C2")
    private var params: [String: [String: Double]] = [:]
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")

    private(set) var isReady = false

    init(bridge: AudioBridge) {
        self.bridge = bridge
    }

    /// Get the current hit sample for a track. For bass, use bassHitSample instead.
    func hitSample(for track: String) -> [Float]? {
        hits[track]
    }

    /// Get a bass hit sample for a specific note.
    func bassHitSample(for note: String) -> [Float]? {
        bassHits[note]
    }

    /// Render all tracks with default params. Called once at startup.
    func renderAll(defaults: [String: [String: Double]]) {
        for track in Const.tracks {
            let trackParams = defaults[track] ?? [:]
            params[track] = trackParams
            if track == "bass" {
                renderAllBassNotes(params: trackParams)
            } else {
                if let sample = bridge.renderHit(track: track, params: trackParams) {
                    hits[track] = sample
                }
            }
        }
        isReady = true
    }

    /// Re-render a single track when its params change.
    func invalidate(track: String, newParams: [String: Double]) {
        params[track] = newParams
        queue.async { [self] in
            if track == "bass" {
                renderAllBassNotes(params: newParams)
            } else {
                if let sample = bridge.renderHit(track: track, params: newParams) {
                    hits[track] = sample
                }
            }
        }
    }

    private func renderAllBassNotes(params: [String: Double]) {
        for note in Const.bassNoteNames {
            if let sample = bridge.renderHit(track: "bass", params: params, bassNote: note) {
                bassHits[note] = sample
            }
        }
    }
}
