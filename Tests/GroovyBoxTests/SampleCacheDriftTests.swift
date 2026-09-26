import Testing
import Foundation
@testable import GroovyBox

/// Deterministic percussion stub: a decaying sine whose frequency and
/// level come from params. Real percussion engines all mix in noise, so
/// two renders never compare equal.
struct DriftTestHit: SynthEngine {
    let name = "DriftTestHit"
    let subtitle = "test"
    let defaultParams: [String: Double] = ["freq": 200, "level": 0.5, "shape": 0]
    let paramRanges: [String: ClosedRange<Double>] = [
        "freq": 50...1000, "level": 0...1, "shape": 0...2
    ]
    let discreteParams: [String: [String]] = ["shape": ["A", "B", "C"]]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let freq = params["freq"] ?? 200
        let level = params["level"] ?? 0.5
        return (0..<sampleCount).map { i in
            let t = Double(i) / Double(sampleRate)
            return Float(level * sin(2 * .pi * freq * t) * exp(-t * 20))
        }
    }
}

/// Deterministic tonal stub: a decaying sine at note_hz * ratio.
struct DriftTestTone: SynthEngine {
    let name = "DriftTestTone"
    let subtitle = "test"
    let isTonal = true
    let defaultParams: [String: Double] = ["ratio": 2, "level": 0.5]
    let paramRanges: [String: ClosedRange<Double>] = ["ratio": 1...4, "level": 0...1]

    func render(sampleCount: Int, sampleRate: Int, params: [String: Double]) -> [Float] {
        let hz = (params["note_hz"] ?? 65.41) * (params["ratio"] ?? 2)
        let level = params["level"] ?? 0.5
        return (0..<sampleCount).map { i in
            let t = Double(i) / Double(sampleRate)
            return Float(level * sin(2 * .pi * hz * t) * exp(-t * 20))
        }
    }
}

@Suite("SampleCache timbre drift")
struct SampleCacheDriftTests {
    private func track(_ name: String, engine: any SynthEngine,
                       multiStem: Bool, drift: Float) -> TrackState {
        var t = TrackState(name: name, stepCount: 16)
        t.engine = engine
        t.timbreDrift = drift
        if multiStem {
            t.stemA = [Bool](repeating: true, count: 16)
            t.stemB = [Bool](repeating: true, count: 16)
        }
        return t
    }

    @Test("Multi-stem percussion track with drift gets a distinct drifted hit")
    func driftedHitExists() throws {
        let cache = SampleCache()
        let t = track("kick", engine: DriftTestHit(), multiStem: true, drift: 0.5)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        let plain = try #require(cache.hitSample(for: "kick"))
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(plain !== drifted)
        #expect(plain.data != drifted.data)
    }

    @Test("Drifted hit is the engine rendered with TimbreDrift params")
    func driftedHitMatchesHelper() throws {
        let cache = SampleCache()
        let engine = DriftTestHit()
        let t = track("kick", engine: engine, multiStem: true, drift: 0.8)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        let expectedParams = TimbreDrift.driftedParams(
            engine.defaultParams, ranges: engine.paramRanges,
            discrete: Set(engine.discreteParams.keys), drift: 0.8,
            seed: TimbreDrift.seed(for: "kick"))
        let expected = engine.render(sampleCount: Const.sampleRate / 2,
                                     sampleRate: Const.sampleRate, params: expectedParams)
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(Array(expected.prefix(drifted.count / 2)) == Array(drifted.data.prefix(drifted.count / 2)))
    }

    @Test("Single-stem track falls back to the plain hit")
    func singleStemFallsBack() throws {
        let cache = SampleCache()
        let t = track("kick", engine: DriftTestHit(), multiStem: false, drift: 0.5)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        let plain = try #require(cache.hitSample(for: "kick"))
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(plain === drifted)
    }

    @Test("Zero drift falls back to the plain hit")
    func zeroDriftFallsBack() throws {
        let cache = SampleCache()
        let t = track("kick", engine: DriftTestHit(), multiStem: true, drift: 0)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        let plain = try #require(cache.hitSample(for: "kick"))
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(plain === drifted)
    }

    @Test("Multi-stem tonal track gets distinct drifted notes")
    func driftedTonalExists() throws {
        let cache = SampleCache()
        let t = track("bass", engine: DriftTestTone(), multiStem: true, drift: 0.6)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        for note in ["C2", "G2"] {
            let plain = try #require(cache.tonalHitSample(for: "bass", note: note))
            let drifted = try #require(cache.tonalHitSample(for: "bass", note: note, drifted: true))
            #expect(plain !== drifted)
            #expect(plain.data != drifted.data)
        }
    }

    @Test("Single-stem tonal track falls back to the plain notes")
    func singleStemTonalFallsBack() throws {
        let cache = SampleCache()
        let t = track("bass", engine: DriftTestTone(), multiStem: false, drift: 0.6)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        let plain = try #require(cache.tonalHitSample(for: "bass", note: "C2"))
        let drifted = try #require(cache.tonalHitSample(for: "bass", note: "C2", drifted: true))
        #expect(plain === drifted)
    }

    @Test("invalidateDrift adds and removes drifted variants without re-rendering the plain hit")
    func invalidateDriftTransitions() throws {
        let cache = SampleCache()
        var t = track("kick", engine: DriftTestHit(), multiStem: false, drift: 0.5)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()
        let plain = try #require(cache.hitSample(for: "kick"))

        // Becomes multi-stem: drifted variant appears.
        t.stemA = [Bool](repeating: true, count: 16)
        t.stemB = [Bool](repeating: true, count: 16)
        cache.invalidateDrift(track: t, userParams: [:])
        cache.waitUntilIdle()
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(drifted !== plain)
        #expect(cache.hitSample(for: "kick") === plain)

        // Drift raised: a new drifted variant replaces the old one.
        t.timbreDrift = 1.0
        cache.invalidateDrift(track: t, userParams: [:])
        cache.waitUntilIdle()
        let drifted2 = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(drifted2 !== drifted)
        #expect(drifted2.data != drifted.data)

        // Drift to zero: falls back to plain immediately.
        t.timbreDrift = 0
        cache.invalidateDrift(track: t, userParams: [:])
        #expect(cache.hitSample(for: "kick", drifted: true) === plain)
    }

    @Test("Full invalidate re-renders plain and drifted variants")
    func fullInvalidateRendersDrift() throws {
        let cache = SampleCache()
        let t = track("kick", engine: DriftTestHit(), multiStem: true, drift: 0.5)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()
        let driftedBefore = try #require(cache.hitSample(for: "kick", drifted: true))

        cache.invalidate(track: t, userParams: ["freq": 600])
        cache.waitUntilIdle()
        let plain = try #require(cache.hitSample(for: "kick"))
        let drifted = try #require(cache.hitSample(for: "kick", drifted: true))
        #expect(drifted !== plain)
        #expect(drifted.data != driftedBefore.data)
    }

    @Test("A drift-only invalidate does not cancel a pending plain re-render")
    func driftInvalidateKeepsPlainRender() throws {
        let cache = SampleCache()
        let engine = DriftTestHit()
        let t = track("kick", engine: engine, multiStem: true, drift: 0.5)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        cache.invalidate(track: t, userParams: ["freq": 600])
        cache.invalidateDrift(track: t, userParams: ["freq": 600])
        cache.waitUntilIdle()

        var params = engine.defaultParams
        params["freq"] = 600
        let expected = engine.render(sampleCount: Const.sampleRate / 2,
                                     sampleRate: Const.sampleRate, params: params)
        let plain = try #require(cache.hitSample(for: "kick"))
        let half = plain.count / 2
        #expect(Array(expected.prefix(half)) == Array(plain.data.prefix(half)))
    }

    @Test("Drift dropped to zero right after a drift render request falls back to plain")
    func driftToZeroSupersedesPendingRender() throws {
        let cache = SampleCache()
        var t = track("kick", engine: DriftTestHit(), multiStem: true, drift: 0)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()

        t.timbreDrift = 1.0
        cache.invalidateDrift(track: t, userParams: [:])
        t.timbreDrift = 0
        cache.invalidateDrift(track: t, userParams: [:])
        cache.waitUntilIdle()

        let plain = try #require(cache.hitSample(for: "kick"))
        #expect(cache.hitSample(for: "kick", drifted: true) === plain)
    }

    @Test("Invalidate with resetDrift drops the old drifted variant immediately")
    func resetDriftDropsImmediately() throws {
        let cache = SampleCache()
        var t = track("kick", engine: DriftTestHit(), multiStem: true, drift: 0.5)
        cache.renderAll(tracks: [t], userParams: [:])
        cache.waitUntilIdle()
        let driftedBefore = try #require(cache.hitSample(for: "kick", drifted: true))

        t.engine = DriftTestTone()
        cache.invalidate(track: t, userParams: [:], resetDrift: true)
        // Synchronous: before any queued render has been waited on.
        #expect(cache.hitSample(for: "kick", drifted: true) !== driftedBefore)

        cache.waitUntilIdle()
        let plain = try #require(cache.tonalHitSample(for: "kick", note: "C2"))
        let drifted = try #require(cache.tonalHitSample(for: "kick", note: "C2", drifted: true))
        #expect(drifted !== plain)
    }

}
