import Foundation

final class SampleCache: @unchecked Sendable {
    private var hits: [String: [Float]] = [:]
    private var bassHits: [String: [Float]] = [:]
    private let queue = DispatchQueue(label: "com.groovybox.samplecache")

    private(set) var isReady = false

    func hitSample(for track: String) -> [Float]? {
        hits[track]
    }

    func bassHitSample(for note: String) -> [Float]? {
        bassHits[note]
    }

    func renderAll(tracks: [TrackState], userParams: [String: [String: Double]]) {
        for track in tracks {
            let params = mergedParams(engine: track.engine, userParams: userParams[track.name])
            if track.name == "bass" {
                renderAllBassNotes(engine: track.engine, params: params)
            } else {
                hits[track.name] = renderHit(engine: track.engine, params: params)
            }
        }
        isReady = true
    }

    func invalidate(track: TrackState, userParams: [String: Double]) {
        queue.async { [self] in
            let params = mergedParams(engine: track.engine, userParams: userParams)
            if track.name == "bass" {
                renderAllBassNotes(engine: track.engine, params: params)
            } else {
                hits[track.name] = renderHit(engine: track.engine, params: params)
            }
        }
    }

    private func renderHit(engine: any SynthEngine, params: [String: Double]) -> [Float] {
        var samples = engine.render(sampleCount: Const.sampleRate,
                                     sampleRate: Const.sampleRate, params: params)
        trimSilence(&samples)
        return samples
    }

    private func renderAllBassNotes(engine: any SynthEngine, params: [String: Double]) {
        for note in Const.bassNoteNames {
            var noteParams = params
            noteParams["note_hz"] = Const.bassNotes[note] ?? 65.41
            var samples = engine.render(sampleCount: Const.sampleRate,
                                         sampleRate: Const.sampleRate, params: noteParams)
            trimSilence(&samples)
            bassHits[note] = samples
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
        while lastNonZero > 0 && abs(samples[lastNonZero]) < 0.0001 {
            lastNonZero -= 1
        }
        samples = Array(samples.prefix(lastNonZero + 1))
    }
}
