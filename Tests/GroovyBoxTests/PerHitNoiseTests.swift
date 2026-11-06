import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Per-hit noise (v0.9 clean-ups A8, ABI 12): every streamed trigger takes
/// the next seed of its track's 4-seed bank, so stems A and B and
/// successive hits play different noise, at a level matched per seed.
@Suite("Per-hit noise")
struct PerHitNoiseTests {
    static let frames = 512

    static func engine(_ name: String) -> any SynthEngine { SynthEngines.named(name)! }

    static func isTonal(_ e: any SynthEngine) -> Bool { gdsp_engine_is_tonal(e.streamKind) != 0 }

    /// Samples in one hit (gdsp::hitLength).
    static func hitLength(_ e: any SynthEngine) -> Int {
        isTonal(e) ? Const.sampleRate : Const.sampleRate / 2
    }

    /// Blocks between hits: the whole hit plus two blocks of silence.
    static func spacing(_ e: any SynthEngine) -> Int { (hitLength(e) + frames - 1) / frames + 2 }

    /// Registry engines whose single hit depends on the seed.
    static let seeded: [String] = StreamedEngines.registry.compactMap { entry in
        let e = engine(entry.name)
        var p = StreamedEngines.gdspParams(engine: e, params: e.defaultParams)
        let n = hitLength(e)
        var a = [Float](repeating: 0, count: n), b = a
        let sr = Int32(Const.sampleRate)
        _ = gdsp_render_hit(e.streamKind, &p, 0, 1, 0x5EED, sr, &a, Int32(n))
        _ = gdsp_render_hit(e.streamKind, &p, 0, 1, 0x5EEE, sr, &b, Int32(n))
        return a != b ? entry.name : nil
    }

    /// Plays `hits` (block, note index, stem role) on `track` of a fresh
    /// pool with `e`'s default setup; returns (left, right) of every block.
    static func play(_ e: any SynthEngine, track: Int, blocks: Int,
                     hits: [(block: Int, note: Int, role: Int32)],
                     voices: StreamingVoices? = nil) -> (l: [Float], r: [Float]) {
        let v = voices ?? StreamingVoices(sampleRate: Const.sampleRate)
        if voices == nil {
            v.publish(track: track, setup: StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0,
                                                                 trackName: Const.tracks[track]))
        }
        var l: [Float] = [], r: [Float] = []
        for b in 0..<blocks {
            v.beginBlock()
            for h in hits where h.block == b {
                // Stems pan hard left (A) and right (B), so L and R hold one each.
                v.addTrigger(track: track, offset: 0, noteIndex: isTonal(e) ? h.note : -1, velocity: 1, gain: 1,
                             pan: Float(h.role), panRole: h.role, stemB: h.role > 0 ? 1 : 0)
            }
            v.render(frames: frames, synthOffsets: nil, offsetStride: 0, offsetEngines: nil, ramps: [])
            l += UnsafeBufferPointer(start: v.output(track: track, channel: 0), count: frames)
            r += UnsafeBufferPointer(start: v.output(track: track, channel: 1), count: frames)
        }
        return (l, r)
    }

    static func rms(_ x: ArraySlice<Float>) -> Double {
        (x.reduce(0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count))).squareRoot()
    }

    @Test("stems A and B, and successive hits, play different noise", arguments: Self.seeded)
    func stemsAndHitsDiffer(name: String) {
        let e = Self.engine(name)
        let gap = Self.spacing(e)
        let n = Self.hitLength(e)
        let out = Self.play(e, track: 0, blocks: 2 * gap,
                            hits: [(0, 7, -1), (0, 7, 1), (gap, 7, -1)])
        let stemA = Array(out.l[0..<n]), stemB = Array(out.r[0..<n])
        let second = Array(out.l[(gap * Self.frames)..<(gap * Self.frames + n)])
        #expect(stemA.map(abs).max()! > 1e-3)
        #expect(stemA != stemB, "\(name): stems A and B differ")
        #expect(stemA != second, "\(name): successive hits differ")
    }

    static let levelNotes = [0, 7, 14, 20]   // C1, C2, C3, B3

    /// The worst |dB| of hits 1-3 against hit 0, per note.
    static func levelSpread(_ name: String) -> [(note: Int, worst: Double)] {
        let e = engine(name)
        let gap = spacing(e)
        let n = hitLength(e)
        let notes = isTonal(e) ? levelNotes : [7]
        return notes.map { note in
            let out = play(e, track: 0, blocks: 4 * gap,
                           hits: (0..<4).map { (block: $0 * gap, note: note, role: Int32(0)) })
            let levels = (0..<4).map { h in rms(out.l[(h * gap * frames)..<(h * gap * frames + n)]) }
            let worst = levels.dropFirst().map { abs(20 * log10($0 / levels[0])) }.max() ?? 0
            return (note, worst)
        }
    }

    @Test("four successive hits stay within 0.5 dB of the first",
          arguments: StreamedEngines.registry.map(\.name))
    func levelsWithinHalfDb(name: String) {
        for (note, worst) in Self.levelSpread(name) {
            #expect(worst <= 0.5, "\(name) note \(note): \(worst) dB")
        }
    }

    @Test("hit h on track 2 is gdsp_render_hit with bank seed h % 4 and its scale",
          arguments: StreamedEngines.registry.map(\.name))
    func voiceMatchesBankRender(name: String) {
        let e = Self.engine(name)
        let track = 2
        let setup = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0,
                                          trackName: Const.tracks[track])
        let v = StreamingVoices(sampleRate: Const.sampleRate)
        v.publish(track: track, setup: setup)
        let gap = Self.spacing(e)
        let n = Self.hitLength(e)
        let note = 7
        let out = Self.play(e, track: track, blocks: 5 * gap,
                            hits: (0..<5).map { (block: $0 * gap, note: note, role: Int32(0)) }, voices: v)
        var p = setup.base
        let gain = withUnsafeBytes(of: setup.gain) { $0.bindMemory(to: Float.self)[note] }
        let scales = withUnsafeBytes(of: setup.seedScale) { Array($0.bindMemory(to: Float.self)) }
        let hz = Self.isTonal(e) ? withUnsafeBytes(of: setup.noteHz) { $0.bindMemory(to: Float.self)[note] } : 0
        for h in 0..<5 {
            let k = h % Int(GDSP_SEED_BANK)
            var ref = [Float](repeating: 0, count: n)
            _ = gdsp_render_hit(e.streamKind, &p, hz, gain * scales[k], StreamedEngines.bankSeed(track: track, k: k),
                                Int32(Const.sampleRate), &ref, Int32(n))
            let live = Array(out.l[(h * gap * Self.frames)..<(h * gap * Self.frames + n)])
            // The pool fades the last 64 samples and ends a voice after
            // 50 ms of silence: compare up to whichever comes first.
            let last = live.lastIndex { $0 != 0 } ?? 0
            let m = min(last + 1, n - 64)
            #expect(m > 1000, "\(name) hit \(h) is audible")
            #expect(Array(live[0..<m]) == Array(ref[0..<m]), "\(name) hit \(h) (seed k \(k))")
        }
    }

    /// One step can queue more events than the queue holds (12 tracks in
    /// one choke group: 132 chokes); the pass marker queued after them
    /// must still reach the block, now or deferred.
    @Test("the pass marker survives a full event queue", arguments: [0, 700])
    func passMarkerSurvivesFullQueue(offset: Int) {
        let v = StreamingVoices(sampleRate: Const.sampleRate)
        v.beginBlock()
        for i in 0..<200 { v.addChoke(track: i % 12, offset: offset, spareSameOffset: false) }
        v.addPassStart(offset: offset)
        var passes = 0
        for _ in 0..<3 {
            v.prepareBlock(frames: 512)
            passes += v.debugPassEventCount
            v.beginBlock()
        }
        #expect(passes == 1)
    }

    @Test("a pool played, reset, then played again gives the same blocks")
    func poolResetRepeats() {
        let e = StochasticEngine()
        let v = StreamingVoices(sampleRate: Const.sampleRate)
        v.publish(track: 1, setup: StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0,
                                                         trackName: Const.tracks[1]))
        let hits: [(block: Int, note: Int, role: Int32)] = (0..<6).map { (block: $0 * 10, note: 7, role: Int32(0)) }
        let a = Self.play(e, track: 1, blocks: 60, hits: hits, voices: v)
        v.reset()
        let b = Self.play(e, track: 1, blocks: 60, hits: hits, voices: v)
        #expect(a.l.map(abs).max()! > 1e-3)
        #expect(a.l == b.l && a.r == b.r)
    }
}

/// Export and live playback through the whole pipeline (A8, Review Focus 1).
@Suite("Per-hit noise export")
@MainActor
struct PerHitNoiseExportTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    /// A Stochastic hat on every other step of a 16-step pattern, played
    /// for four bars; transport prepared as at Play.
    static func rig() -> EngineRig {
        let rig = EngineRig { pv in
            pv.setAllLengths(16)
            pv.clearAll()
            pv.setEngine(track: "hihat", engine: StochasticEngine())
            for s in stride(from: 0, to: 16, by: 2) { pv.setStep(track: "hihat", step: s, active: true) }
        }
        rig.engine.applyAllTrackFX()
        rig.engine.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
        OfflineRenderTests.primeLiveFilters(rig.engine)
        return rig
    }

    @Test("every playback pass plays the LOOP file's noise, with pass N-1 and step 0 in one block")
    func livePassTwoEqualsLoop() {
        // Three kick hits per pass (not a multiple of the 4-seed bank), the
        // last on step 15; at 300 BPM a 4096-frame callback holds step 15's
        // hit and the next pass's step 0, so the pass reset must land
        // between them in one gdsp_render.
        let rig = EngineRig { pv in
            pv.setAllLengths(16)
            pv.clearAll()
            pv.bpm = 300
            for s in [0, 7, 15] { pv.setStep(track: "kick", step: s, active: true) }
        }
        rig.engine.applyAllTrackFX()
        rig.engine.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
        OfflineRenderTests.primeLiveFilters(rig.engine)
        let S = OfflineRenderTests.stepSamples(rig)
        let N = 16 * S
        let frames = Int(GDSP_MAX_FRAMES)
        #expect((15 * S) / frames == N / frames, "step 15 and the next step 0 share a callback")
        let loop = OfflineRenderTests.export(rig, tail: .loop)[0]
        var l: [Float] = [], r: [Float] = []
        while l.count < 3 * N {
            rig.render(frames: frames)
            l += UnsafeBufferPointer(start: rig.left, count: frames)
            r += UnsafeBufferPointer(start: rig.right, count: frames)
        }
        #expect(loop.left.count == N)
        #expect(OfflineRenderTests.peak(loop.left[...]) > 1e-3)
        // Playback's first pass runs on Play's block grid and carries no
        // tail in, so pass 2 is within the steady-state tolerance (2.9e-4
        // here, from the master bus), pass 3 bit-close; without the pass
        // reset the kick plays other seeds and they miss by far more.
        for pass in 1...2 {
            let range = (pass * N)..<((pass + 1) * N)
            let bound: Float = pass == 1 ? OfflineRender.loopSteadyTolerance : 1e-5
            #expect(OfflineRenderTests.maxDiff(loop.left, Array(l[range])) <= bound, "pass \(pass + 1) left")
            #expect(OfflineRenderTests.maxDiff(loop.right, Array(r[range])) <= bound, "pass \(pass + 1) right")
        }
    }

    @Test("an export repeats bit for bit and equals playback from Play")
    func exportIsRepeatable() {
        let r = Self.rig()
        let S = OfflineRenderTests.stepSamples(r)
        let N = 64 * S
        let a = OfflineRenderTests.export(r, repetitions: 4, tail: .ringOut)[0]
        let b = OfflineRenderTests.export(r, repetitions: 4, tail: .ringOut)[0]
        #expect(a.left.count > N)
        #expect(OfflineRenderTests.peak(a.left[0..<N]) > 1e-3)
        #expect(a.left == b.left && a.right == b.right, "two exports are bit-identical")
        let live = OfflineRenderTests.live(r, samples: N)
        #expect(OfflineRenderTests.maxDiff(Array(a.left[0..<N]), live.l) == 0)
        #expect(OfflineRenderTests.maxDiff(Array(a.right[0..<N]), live.r) == 0)
    }
}
