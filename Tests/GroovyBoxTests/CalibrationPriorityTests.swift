import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// A9: after a knob change a tonal track publishes the notes it plays
/// first (phase 1), then all 21 notes (phase 2); percussion publishes once.
@Suite("Calibration priority (A9)")
struct CalibrationPriorityTests {

    static let e1 = 2   // "E1" in Const.bassNoteNames

    static func floats<T>(_ tuple: T) -> [Float] {
        var t = tuple
        return withUnsafeBytes(of: &t) { Array($0.bindMemory(to: Float.self)) }
    }

    static func bytes<T>(_ value: T) -> [UInt8] {
        var v = value
        return withUnsafeBytes(of: &v) { Array($0) }
    }

    /// A bass track on `engine` playing E1 on steps 0 and 8.
    static func track(_ engine: any SynthEngine) throws -> (TrackState, Int) {
        let index = try #require(Const.tracks.firstIndex(of: "bass"))
        var t = SequencerPattern().tracks[index]
        t.engine = engine
        for s in t.steps.indices { t.steps[s] = false }
        t.steps[0] = true
        t.steps[8] = true
        t.notes[0] = "E1"
        t.notes[8] = "E1"
        return (t, index)
    }

    static func full(_ track: TrackState, _ user: [String: Double]) -> GDSPTrackSetup {
        var p = track.engine.defaultParams
        for (k, v) in user { p[k] = v }
        return StreamedEngines.setup(engine: track.engine, params: p, drift: 0, trackName: track.name)
    }

    @Test("playing notes publish first, then all 21")
    func playingNoteFirst() throws {
        let (track, index) = try Self.track(WaveguideEngine())
        #expect(StreamedSetupPublisher.playingNotes(track) == [Self.e1])
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: [track], userParams: [:])
        streaming.logPublishesForTesting = true
        let user = ["wg_brightness": 0.3]
        publisher.invalidate(track: track, userParams: user)
        publisher.waitUntilIdle()

        let log = streaming.publishLogForTesting.filter { $0.track == index }
        try #require(log.count == 2, "expected two publishes, got \(log.count)")
        let want = Self.full(track, user)
        let wantGains = Self.floats(want.gain)
        let first = Self.floats(log[0].setup.gain)
        #expect(first[Self.e1] == wantGains[Self.e1])
        #expect(first != wantGains, "phase 1 must not be the full calibration")
        #expect(Self.bytes(log[0].setup.base) == Self.bytes(want.base))
        #expect(Self.bytes(log[1].setup) == Self.bytes(want))
    }

    @Test("a superseded phase 2 never publishes after the newer value")
    func supersededPhaseTwoNeverPublishes() throws {
        let (track, index) = try Self.track(WaveguideEngine())
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: [track], userParams: [:])
        streaming.logPublishesForTesting = true
        let a = ["wg_brightness": 0.3], b = ["wg_brightness": 0.6]
        publisher.invalidate(track: track, userParams: a)
        // Let the first job get into its calibration before the second.
        usleep(2_000)
        publisher.invalidate(track: track, userParams: b)
        publisher.waitUntilIdle()

        let log = streaming.publishLogForTesting.filter { $0.track == index }
        let fa = Self.full(track, a), fb = Self.full(track, b)
        let baseA = Self.bytes(fa.base), baseB = Self.bytes(fb.base)
        let last = try #require(log.last)
        #expect(Self.bytes(last.setup) == Self.bytes(fb))
        let firstB = try #require(log.firstIndex { Self.bytes($0.setup.base) == baseB })
        #expect(!log[firstB...].contains { Self.bytes($0.setup.base) == baseA })
        // The queue is serial, so A's entries always precede B's and the
        // checks above cannot see a stale publish. The claim is that A's
        // full calibration never lands: the log is [a1, b1, b2] or
        // [b1, b2], never [a1, a2, b1, b2].
        #expect(!log.contains { Self.bytes($0.setup) == Self.bytes(fa) },
                "the superseded full calibration published")
        #expect(log.count <= 3, "expected at most three publishes, got \(log.count)")
    }

    @Test("percussion publishes once")
    func percussionSinglePhase() throws {
        let (track, index) = try Self.track(PitchSweepDrum())
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: [track], userParams: [:])
        streaming.logPublishesForTesting = true
        let key = try #require(StreamedEngines.targetKeys(for: track.engine)?.first)
        let range = try #require(track.engine.paramRanges[key])
        let user = [key: (range.lowerBound + range.upperBound) / 2]
        publisher.invalidate(track: track, userParams: user)
        publisher.waitUntilIdle()
        let log = streaming.publishLogForTesting.filter { $0.track == index }
        #expect(log.count == 1)
        #expect(Self.bytes(try #require(log.first).setup) == Self.bytes(Self.full(track, user)))
    }

    @Test("playing notes: stems and length count, none plays C2")
    func playingNotesSet() throws {
        var (track, _) = try Self.track(WaveguideEngine())
        track.stemA = [Bool](repeating: false, count: track.steps.count)
        track.stemB = [Bool](repeating: false, count: track.steps.count)
        track.stemB?[3] = true
        track.notes[3] = "G2"
        track.notes[12] = "A3"
        track.steps[12] = true
        track.length = 12
        let g2 = try #require(Const.bassNoteNames.firstIndex(of: "G2"))
        #expect(StreamedSetupPublisher.playingNotes(track) == [Self.e1, g2])
        for s in track.steps.indices { track.steps[s] = false }
        track.stemB = nil
        #expect(StreamedSetupPublisher.playingNotes(track) == [StreamedEngines.fallbackNoteIndex])
    }

    @Test("phase 1: uncalibrated notes copy the nearest calibrated gain, lower on a tie")
    func nearestGain() {
        let engine = WaveguideEngine()
        // Calibrated: 3, 7 (C2, the reference) and 11.
        let s = StreamedEngines.setup(engine: engine, params: engine.defaultParams, drift: 0,
                                      trackName: "bass", notes: [3, 11])
        let full = StreamedEngines.setup(engine: engine, params: engine.defaultParams, drift: 0,
                                         trackName: "bass")
        let g = Self.floats(s.gain), f = Self.floats(full.gain)
        for i in [3, 7, 11] { #expect(g[i] == f[i]) }
        #expect(Set([g[3], g[7], g[11]]).count == 3)
        #expect(g[0] == g[3] && g[4] == g[3])
        #expect(g[5] == g[3], "tie between 3 and 7 takes the lower")
        #expect(g[6] == g[7] && g[8] == g[7])
        #expect(g[9] == g[7], "tie between 7 and 11 takes the lower")
        #expect(g[10] == g[11] && g[20] == g[11])
    }

    // MARK: - Scanned phase-1 seed-scale reuse (v0.9 known issues)

    /// Scanned's Noise exciter (`sc_shape` 2), the one shape that draws
    /// from the seed, so the only one whose seed scales are not all 1.
    static let noise: [String: Double] = ["sc_shape": Double(StreamedEngines.scannedNoiseShape)]

    /// The bass track on Scanned playing E1 on steps 0 and 8, both stems
    /// on every step, timbre drift 0.15 when `drift`.
    static func scannedTrack(drift: Bool) throws -> (TrackState, Int) {
        var (t, index) = try track(ScannedEngine())
        if drift {
            t.stemA = [Bool](repeating: true, count: t.steps.count)
            t.stemB = [Bool](repeating: true, count: t.steps.count)
            t.timbreDrift = 0.15
        }
        return (t, index)
    }

    /// A one-shot full setup for `track`, with its drift when it wants it.
    static func fullScanned(_ track: TrackState, _ user: [String: Double]) -> GDSPTrackSetup {
        var p = track.engine.defaultParams
        for (k, v) in user { p[k] = v }
        let drift: Float = track.stemA != nil && track.stemB != nil ? track.timbreDrift : 0
        return StreamedEngines.setup(engine: track.engine, params: p, drift: drift, trackName: track.name)
    }

    /// publishAll `first` with `start`, then invalidate `second` with
    /// `user`: the publishes of the invalidation, and how many of them
    /// carried cached scales.
    static func publishLog(first: TrackState, start: [String: Double], second: TrackState,
                           user: [String: Double], index: Int)
        -> (log: [(track: Int, setup: GDSPTrackSetup)], reuses: Int) {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: [first], userParams: [first.name: start])
        streaming.logPublishesForTesting = true
        publisher.invalidate(track: second, userParams: user)
        publisher.waitUntilIdle()
        return (streaming.publishLogForTesting.filter { $0.track == index }, publisher.scaleReusesForTesting)
    }

    @Test("Scanned phase 1 reuses the last scales; phase 2 equals a one-shot setup")
    func scannedReusesScales() throws {
        let (track, index) = try Self.scannedTrack(drift: true)
        let user = ["sc_brightness": 0.9]
        let (log, reuses) = Self.publishLog(first: track, start: [:], second: track, user: user, index: index)
        try #require(log.count == 2)
        #expect(reuses == 1, "phase 1 must carry the cached scales")
        let start = Self.fullScanned(track, [:])
        let want = Self.fullScanned(track, user)
        #expect(Self.bytes(log[1].setup) == Self.bytes(want))
        #expect(Self.bytes(log[0].setup.seedScale) == Self.bytes(start.seedScale))
        #expect(Self.bytes(log[0].setup.seedScaleDrifted) == Self.bytes(start.seedScaleDrifted))
        // Pluck draws nothing from the seed: every scale is exactly 1, so
        // the reused scales are the fresh ones (the reuse is exact).
        #expect(Self.floats(want.seedScale).allSatisfy { $0 == 1 })
        #expect(Self.floats(want.seedScaleDrifted).allSatisfy { $0 == 1 })
        let g0 = Self.floats(log[0].setup.gain), gw = Self.floats(want.gain)
        #expect(g0[Self.e1] == gw[Self.e1])
        #expect(Self.bytes(log[0].setup.base) == Self.bytes(want.base))
    }

    // Coarse scales are never cached (ruling 2), but phase 2 overwrites the
    // cache with exact ones, so no observable state can show the guard;
    // the cache check below only pins the end state.
    @Test("the Noise exciter never reuses the scales: coarse phase 1, exact phase 2")
    func noiseShapeRecalibratesScales() throws {
        let (track, index) = try Self.scannedTrack(drift: true)
        let user = Self.noise.merging(["sc_brightness": 0.9]) { $1 }
        // Noise to Noise: same engine, drift and menus, still no reuse.
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let publisher = StreamedSetupPublisher()
        publisher.streaming = streaming
        publisher.publishAll(tracks: [track], userParams: [track.name: Self.noise])
        streaming.logPublishesForTesting = true
        publisher.invalidate(track: track, userParams: user)
        publisher.waitUntilIdle()
        let log = streaming.publishLogForTesting.filter { $0.track == index }
        try #require(log.count == 2)
        #expect(publisher.scaleReusesForTesting == 0)
        #expect(publisher.scaleCoarseForTesting == 1)
        let start = Self.fullScanned(track, Self.noise)
        let want = Self.fullScanned(track, user)
        try #require(Self.bytes(want.seedScale) != Self.bytes(start.seedScale),
                     "the knob must move the Noise scales, or the test proves nothing")
        var p = track.engine.defaultParams
        for (k, v) in user { p[k] = v }
        let coarse = StreamedEngines.seedScales(engine: track.engine, params: p, drift: track.timbreDrift,
                                                trackName: track.name, coarse: true)
        let exact = StreamedEngines.seedScales(of: want)
        try #require(coarse != exact, "coarse must differ from exact, or the test cannot tell them apart")
        #expect(StreamedEngines.seedScales(of: log[0].setup) == coarse)
        #expect(Self.bytes(log[0].setup.base) == Self.bytes(want.base))
        #expect(Self.bytes(log[0].setup.drifted) == Self.bytes(want.drifted))
        #expect(Self.floats(log[0].setup.gain)[Self.e1] == Self.floats(want.gain)[Self.e1])
        #expect(Self.floats(log[0].setup.gainDrifted)[Self.e1] == Self.floats(want.gainDrifted)[Self.e1])
        // The two-thread coarse path fills every field as the serial
        // phase 1 does (same notes, exact scales aside). Scanned prepares
        // no aux (every slot 1), so the aux checks pin the copy, not which
        // half it came from; the gain checks do that (filling gainDrifted
        // from the base half goes red).
        let serial = try #require(StreamedEngines.setup(engine: track.engine, params: p, drift: track.timbreDrift,
                                                        trackName: track.name, notes: [Self.e1],
                                                        isStale: nil, coarseScales: false))
        #expect(Self.bytes(log[0].setup.gain) == Self.bytes(serial.gain))
        #expect(Self.bytes(log[0].setup.gainDrifted) == Self.bytes(serial.gainDrifted))
        #expect(Self.bytes(log[0].setup.aux) == Self.bytes(serial.aux))
        #expect(Self.bytes(log[0].setup.auxDrifted) == Self.bytes(serial.auxDrifted))
        #expect(Self.bytes(log[0].setup.auxSeeds) == Self.bytes(serial.auxSeeds))
        #expect(Self.bytes(log[0].setup.auxSeedsDrifted) == Self.bytes(serial.auxSeedsDrifted))
        #expect(Self.bytes(log[0].setup.noteHz) == Self.bytes(serial.noteHz))
        #expect(Self.bytes(log[1].setup) == Self.bytes(want))
        #expect(publisher.cachedScalesForTesting(track.name) == exact)
    }

    /// Phase 1's coarse Noise scales (the pre-saturation ratio) against
    /// the exact ones, over the 5-point grid of each continuous knob,
    /// defaults and heavy, drift 0.15. Not held to 0.5 dB (phase 2 makes
    /// them exact; the level bar is the final publish): printed, and
    /// bounded at 6 dB so a regression shows. Measured 2026-12-13: see
    /// the plan's As built.
    @Test("coarse Noise scales stay near the exact ones across each Scanned knob's range",
          arguments: scannedContinuousKeys)
    func coarseScalesBounded(key: String) throws {
        let engine = ScannedEngine()
        let range = try #require(engine.paramRanges[key])
        var heavy = engine.defaultParams
        heavy["sc_masses"] = 128
        heavy["sc_sim_speed"] = 4
        var worst = 0.0
        for b in [engine.defaultParams, heavy] {
            var base = b
            base["sc_shape"] = Double(StreamedEngines.scannedNoiseShape)
            #expect(StreamedEngines.coarsensSeedScales(engine, params: base))
            for t in [0, 0.25, 0.5, 0.75, 1.0] {
                var p = base
                p[key] = range.lowerBound + t * (range.upperBound - range.lowerBound)
                let c = StreamedEngines.seedScales(engine: engine, params: p, drift: 0.15, trackName: "bass",
                                                   coarse: true)
                let e = StreamedEngines.seedScales(engine: engine, params: p, drift: 0.15, trackName: "bass")
                for k in 1..<Int(GDSP_SEED_BANK) {
                    for (x, y) in [(c.base[k], e.base[k]), (c.drifted[k], e.drifted[k])] {
                        let d = abs(20 * log10(Double(x) / Double(y)))
                        worst = d.isNaN ? .infinity : max(worst, d)
                    }
                }
            }
        }
        print(String(format: "COARSE %@: worst %.3f dB", key, worst))
        // The coarse guess must miss somewhere, or the grid proves nothing
        // (measured 3.02 dB on sc_nonlin).
        if key == "sc_nonlin" { #expect(worst > 1, "sc_nonlin: coarse equals exact, the check is vacuous") }
        #expect(worst <= 6, "\(key): coarse scale error \(worst) dB")
    }

    /// The scale is latched per voice at trigger, so the phase-2 publish
    /// (same base params, exact scales) cannot step a sounding hit: a seed
    /// k >= 1 hit started under phase 1 renders bit-identically with or
    /// without phase 2 landing mid-hit; the next hit of that seed takes the
    /// exact scale.
    @Test("phase 2 never steps a sounding voice; the next hit takes the exact scale")
    func phaseTwoNeverStepsASoundingVoice() throws {
        let (track, index) = try Self.scannedTrack(drift: false)
        var p = track.engine.defaultParams
        for (k, v) in Self.noise { p[k] = v }
        p["sc_brightness"] = 0.9
        let phase1 = try #require(StreamedEngines.setup(engine: track.engine, params: p, drift: 0,
                                                        trackName: track.name, notes: [Self.e1],
                                                        isStale: nil, coarseScales: true))
        let phase2 = StreamedEngines.setup(engine: track.engine, params: p, drift: 0, trackName: track.name)
        let k = try #require((1..<Int(GDSP_SEED_BANK)).first {
            Self.floats(phase1.seedScale)[$0] != Self.floats(phase2.seedScale)[$0]
        }, "some seed's coarse scale must differ from the exact one")
        // 90 blocks (46080 frames) outlast a 1 s Scanned hit, so each
        // earlier hit has ended before the next trigger and the measured
        // output holds only the measured hit.
        let blocks = 90, frames = 512, swapAt = 20
        /// The track's hits take seeds 0, 1, 2, 3, 0, 1, ...; each hit rings
        /// out fully before the next, which is seed k either way (trigger
        /// k, or trigger k + 4 with `after`). `swap` publishes phase 2 at
        /// block `swapAt` of the measured hit, or with `after` before
        /// trigger 1.
        func hit(swap: Bool, after: Bool) -> [Float] {
            let v = StreamingVoices(sampleRate: Const.sampleRate)
            v.publish(track: index, setup: phase1)
            var out: [Float] = []
            let triggers = after ? k + 4 : k
            for n in 0...triggers {
                v.beginBlock()
                v.addTrigger(track: index, offset: 0, noteIndex: Self.e1, velocity: 1, gain: 1,
                             pan: 0, panRole: 0, stemB: 0)
                let measured = n == triggers
                for b in 0..<blocks {
                    if b > 0 { v.beginBlock() }
                    if swap && ((after && n == 1) || (!after && measured && b == swapAt)) {
                        v.publish(track: index, setup: phase2)
                    }
                    v.render(frames: frames, synthOffsets: nil, offsetStride: 0, offsetEngines: nil, ramps: [])
                    if measured { out += Array(UnsafeBufferPointer(start: v.output(track: index, channel: 0),
                                                                    count: frames)) }
                }
            }
            return out
        }
        let plain = hit(swap: false, after: false)
        try #require(plain.contains { abs($0) > 1e-3 }, "the hit must be audible")
        #expect(hit(swap: true, after: false) == plain, "phase 2 changed a sounding voice")
        // After the swap, seed k again: the exact scale changes the level.
        let exactHit = hit(swap: true, after: true)
        let coarseHit = hit(swap: false, after: true)
        func rms(_ x: [Float]) -> Double { (x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(x.count)).squareRoot() }
        #expect(rms(exactHit) > 1e-3 && rms(coarseHit) > 1e-3)
        // Only the measured hit sounds (earlier tails ended), so the level
        // difference is that hit's scale.
        let tail = blocks * frames - 1024
        // Every hit is as long as this one, so the earlier ones ended too.
        #expect(exactHit[tail...].allSatisfy { $0 == 0 } && coarseHit[tail...].allSatisfy { $0 == 0 },
                "the measured hit must end inside the window")
        let ratio = 20 * log10(rms(exactHit) / rms(coarseHit))
        #expect(abs(ratio) > 0.01, "the exact scale must change the hit's level (\(ratio) dB)")
    }

    @Test("an engine switch recalibrates the scales in phase 1")
    func engineSwitchRecalibratesScales() throws {
        let (scanned, index) = try Self.scannedTrack(drift: true)
        var waveguide = scanned
        waveguide.engine = WaveguideEngine()
        let user = ["sc_brightness": 0.9]
        let (log, reuses) = Self.publishLog(first: waveguide, start: [:], second: scanned, user: user,
                                            index: index)
        try #require(log.count == 2)
        #expect(reuses == 0)
        let want = Self.fullScanned(scanned, user)
        #expect(Self.bytes(log[0].setup.seedScale) == Self.bytes(want.seedScale))
        #expect(Self.bytes(log[0].setup.seedScaleDrifted) == Self.bytes(want.seedScaleDrifted))
        #expect(Self.bytes(log[1].setup) == Self.bytes(want))
    }

    @Test("a drift change recalibrates the scales in phase 1")
    func driftChangeRecalibratesScales() throws {
        let (track, index) = try Self.scannedTrack(drift: true)
        var moved = track
        moved.timbreDrift = 0.3
        let (log, reuses) = Self.publishLog(first: track, start: [:], second: moved, user: [:], index: index)
        try #require(log.count == 2)
        #expect(reuses == 0)
        let want = Self.fullScanned(moved, [:])
        #expect(Self.bytes(log[0].setup.seedScaleDrifted) == Self.bytes(want.seedScaleDrifted))
        #expect(Self.bytes(log[1].setup) == Self.bytes(want))
    }

    @Test("a menu change recalibrates the scales in phase 1")
    func menuChangeRecalibratesScales() throws {
        let (track, index) = try Self.scannedTrack(drift: true)
        let (_, reuses) = Self.publishLog(first: track, start: ["sc_shape": 1], second: track,
                                          user: ["sc_shape": 4], index: index)
        #expect(reuses == 0)
    }

    @Test("reuseScales fills phase 1 only, and only at the bank length")
    func reuseScalesOnlyInPhaseOne() throws {
        let engine = ScannedEngine()
        let p = engine.defaultParams
        let odd = StreamedEngines.SeedScales(base: [1, 2, 3, 4], drifted: [1, 5, 6, 7])
        let one = try #require(StreamedEngines.setup(engine: engine, params: p, drift: 0.15, trackName: "bass",
                                                     notes: [Self.e1], isStale: nil, reuseScales: odd))
        #expect(StreamedEngines.seedScales(of: one) == odd)
        let full = StreamedEngines.setup(engine: engine, params: p, drift: 0.15, trackName: "bass")
        let two = try #require(StreamedEngines.setup(engine: engine, params: p, drift: 0.15, trackName: "bass",
                                                     notes: nil, isStale: nil, reuseScales: odd))
        #expect(Self.bytes(two) == Self.bytes(full))
        let short = StreamedEngines.SeedScales(base: [1, 2], drifted: [1, 2])
        let fresh = try #require(StreamedEngines.setup(engine: engine, params: p, drift: 0.15, trackName: "bass",
                                                       notes: [Self.e1], isStale: nil, reuseScales: short))
        #expect(StreamedEngines.seedScales(of: fresh) == StreamedEngines.seedScales(of: full))
    }

    @Test("the scale step checks isStale before every seed, in both maps")
    func scalesCheckStalePerSeed() {
        let engine = DualOscNoise()
        func run(staleAt n: Int?) -> (GDSPTrackSetup?, Int) {
            var calls = 0
            let s = StreamedEngines.setup(engine: engine, params: engine.defaultParams, drift: 0,
                                          trackName: "snare", notes: nil, isStale: {
                calls += 1
                return n.map { calls >= $0 } ?? false
            })
            return (s, calls)
        }
        let (full, calls) = run(staleAt: nil)
        #expect(full != nil)
        // 4 checks around the render groups + 3 (stats, seeds 1...3) + 3
        // (refinement, seeds 1...3).
        #expect(calls == 10)
        for n in 1...max(calls, 1) { #expect(run(staleAt: n).0 == nil, "n = \(n)") }
    }

    static let scannedContinuousKeys: [String] = {
        let e = ScannedEngine()
        return e.paramRanges.keys.filter { e.discreteParams[$0] == nil }.sorted()
    }()

    /// Phase 1 reuses the scales of the drag's start for the whole drag,
    /// so they must hold across each knob's whole range: max pairwise
    /// error over 5 grid values, seeds 1...3, base and drifted, on every
    /// exciter shape that reuses (defaults and heavy: 128 masses, sim
    /// speed 4). Measured: 0 dB, every reusing shape draws nothing from
    /// the seed. The Noise exciter (which does not reuse) measured up to
    /// 2.9 dB on sc_brightness and 21.6 dB on sc_nonlin here.
    @Test("stale scales stay within 0.5 dB of fresh ones across each Scanned knob's range",
          arguments: scannedContinuousKeys)
    func staleScalesBounded(key: String) throws {
        let engine = ScannedEngine()
        let range = try #require(engine.paramRanges[key])
        let shapes = try #require(engine.discreteParams["sc_shape"]).indices
        if key == Self.scannedContinuousKeys.first {
            for p in [engine.defaultParams, engine.defaultParams.merging(Self.noise) { $1 }] {
                #expect(StreamedEngines.seedScales(engine: engine, params: p, drift: 0.15, trackName: "bass")
                        == StreamedEngines.seedScales(of: StreamedEngines.setup(engine: engine, params: p,
                                                                                drift: 0.15, trackName: "bass")))
            }
            #expect(!StreamedEngines.reusesSeedScales(engine, params: engine.defaultParams.merging(Self.noise) { $1 }))
            #expect(shapes.filter { StreamedEngines.reusesSeedScales(engine, params: ["sc_shape": Double($0)]) }.count
                    == shapes.count - 1)
        }
        var heavy = engine.defaultParams
        heavy["sc_masses"] = 128
        heavy["sc_sim_speed"] = 4
        var worstAll = 0.0
        for shape in shapes {
            for (baseName, b) in [("defaults", engine.defaultParams), ("heavy", heavy)] {
                var base = b
                base["sc_shape"] = Double(shape)
                guard StreamedEngines.reusesSeedScales(engine, params: base) else { continue }
                let grid = [0, 0.25, 0.5, 0.75, 1].map {
                    range.lowerBound + $0 * (range.upperBound - range.lowerBound)
                }
                let s = grid.map { v -> StreamedEngines.SeedScales in
                    var p = base
                    p[key] = v
                    return StreamedEngines.seedScales(engine: engine, params: p, drift: 0.15, trackName: "bass")
                }
                var err = 0.0
                for i in s.indices {
                    for j in s.indices where j > i {
                        for k in 1..<Int(GDSP_SEED_BANK) {
                            for (x, y) in [(s[i].base[k], s[j].base[k]), (s[i].drifted[k], s[j].drifted[k])] {
                                let e = abs(20 * log10(Double(x) / Double(y)))
                                if !(e <= err) { err = e }
                            }
                        }
                    }
                }
                worstAll = max(worstAll, err.isNaN ? .infinity : err)
                #expect(err <= 0.5, "shape \(shape) \(baseName) \(key): stale scale error \(err) dB")
            }
        }
        print(String(format: "SCALES %@: worst %.3f dB over the reusing shapes", key, worstAll))
    }
}
