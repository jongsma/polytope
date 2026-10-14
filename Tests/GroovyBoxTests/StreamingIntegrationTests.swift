import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streaming integration")
struct StreamingIntegrationTests {

    static func waveguideTrack(_ name: String = "bass") -> TrackState {
        var t = TrackState(name: name, stepCount: 16)
        t.engine = WaveguideEngine()
        return t
    }

    static func gains(_ s: GDSPTrackSetup) -> [Float] {
        withUnsafeBytes(of: s.gain) { Array($0.bindMemory(to: Float.self)) }
    }

    static func driftedGains(_ s: GDSPTrackSetup) -> [Float] {
        withUnsafeBytes(of: s.gainDrifted) { Array($0.bindMemory(to: Float.self)) }
    }

    static func cont(_ p: GDSPParams) -> [Float] {
        withUnsafeBytes(of: p.cont) { Array($0.bindMemory(to: Float.self)) }
    }

    /// Sine-burst exciter: deterministic, and its first samples are non-zero.
    static let sineBurst: [String: Double] = {
        var p = WaveguideEngine().defaultParams
        p["wg_excite"] = 3
        return p
    }()

    /// Renders one block and returns track `track`'s left channel.
    static func block(_ voices: StreamingVoices, frames: Int = 1024, track: Int = 0,
                      _ events: (StreamingVoices) -> Void = { _ in }) -> [Float] {
        voices.beginBlock()
        events(voices)
        voices.render(frames: frames, synthOffsets: nil, offsetStride: 0, offsetEngines: nil,
                      ramps: [TrackMixRamp](repeating: TrackMixRamp(), count: Const.tracks.count))
        return Array(UnsafeBufferPointer(start: voices.output(track: track, channel: 0), count: frames))
    }

    @Test("unknown note falls back to C2")
    func unknownNoteFallsBackToC2() {
        #expect(StreamedEngines.noteIndex.count == Int(GDSP_NOTE_COUNT))
        #expect(StreamedEngines.noteIndex["C1"] == 0)
        #expect(StreamedEngines.noteIndex["B3"] == 20)
        #expect(StreamedEngines.resolveNoteIndex("H9") == StreamedEngines.noteIndex["C2"])
        #expect(StreamedEngines.resolveNoteIndex("") == StreamedEngines.noteIndex["C2"])
        #expect(StreamedEngines.resolveNoteIndex("E3") == StreamedEngines.noteIndex["E3"])
        // The fallback is a plain constant (no lazy global on the audio
        // thread); pin it to the table.
        #expect(StreamedEngines.fallbackNoteIndex == StreamedEngines.noteIndex["C2"])
    }

    @Test("gdspParams maps keys to slots, clamps and sanitises")
    func gdspParamsMapping() {
        let engine = WaveguideEngine()
        var p = engine.defaultParams
        p["wg_brightness"] = 0.33
        p["wg_hp"] = 99_999           // above range
        p["wg_damping"] = .nan        // non-finite -> default
        p["wg_excite"] = 17           // discrete, clamped to 3
        let g = StreamedEngines.gdspParams(engine: engine, params: p)
        let c = Self.cont(g)
        #expect(c[2] == Float(0.33))
        #expect(c[10] == 800)
        #expect(c[3] == Float(0.98))
        #expect(g.disc.0 == 3)
    }

    @Test("setup calibrates 21 notes, drifted values only with drift")
    func setupCalibrates() {
        let engine = WaveguideEngine()
        let plain = StreamedEngines.setup(engine: engine, params: engine.defaultParams,
                                          drift: 0, trackName: "bass")
        #expect(plain.engine == Int32(GDSP_ENGINE_WAVEGUIDE))
        let g = Self.gains(plain)
        #expect(g.count == 21)
        #expect(g.allSatisfy { $0 > 0 && $0.isFinite })
        #expect(Self.driftedGains(plain) == g)
        #expect(Self.cont(plain.drifted) == Self.cont(plain.base))
        let hz = withUnsafeBytes(of: plain.noteHz) { Array($0.bindMemory(to: Float.self)) }
        #expect(hz[StreamedEngines.noteIndex["A2"]!] == 110)

        let drifted = StreamedEngines.setup(engine: engine, params: engine.defaultParams,
                                            drift: 1, trackName: "bass")
        #expect(Self.cont(drifted.base) == Self.cont(plain.base))
        #expect(Self.cont(drifted.drifted) != Self.cont(drifted.base))
        #expect(Self.driftedGains(drifted).allSatisfy { $0 > 0 && $0.isFinite })
    }

    @Test("cache publishes a calibrated setup instead of rendering samples")
    func cachePublishes() throws {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        let t = try #require(Const.tracks.firstIndex(of: "bass"))
        var tracks = SequencerPattern().tracks
        tracks[t] = Self.waveguideTrack()
        tracks[0].engine = CachedTestEngine()
        cache.renderAll(tracks: tracks, userParams: [:])
        cache.waitUntilIdle()

        let setup = streaming.lastSetups[t]
        #expect(setup.engine == Int32(GDSP_ENGINE_WAVEGUIDE))
        #expect(Self.gains(setup).allSatisfy { $0 > 0 && $0.isFinite })
        #expect(cache.tonalHitSample(for: "bass", note: "C2") == nil)
        // Non-streamed tracks still render into the cache and stay NONE.
        #expect(cache.hitSample(for: "kick") != nil)
        #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_NONE))
    }

    @Test("knob change re-publishes the setup through invalidate")
    func invalidateRepublishes() throws {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        let t = try #require(Const.tracks.firstIndex(of: "bass"))
        var tracks = SequencerPattern().tracks
        tracks[t] = Self.waveguideTrack()
        cache.renderAll(tracks: tracks, userParams: [:])
        var p = WaveguideEngine().defaultParams
        p["wg_brightness"] = 0.25
        cache.invalidate(track: tracks[t], userParams: p)
        cache.waitUntilIdle()
        #expect(Self.cont(streaming.lastSetups[t].base)[2] == Float(0.25))
        #expect(cache.tonalHitSample(for: "bass", note: "C2") == nil)
    }

    @Test("engine switch moves the track off the stream")
    func engineSwitchMovesTrackOffStream() throws {
        let streaming = StreamingVoices(sampleRate: Const.sampleRate)
        let cache = SampleCache()
        cache.streaming = streaming
        var track = Self.waveguideTrack("kick")
        cache.renderAll(tracks: [track], userParams: ["kick": Self.sineBurst])
        cache.waitUntilIdle()
        #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_WAVEGUIDE))

        // A streamed note starts ringing.
        let first = Self.block(streaming) { $0.addTrigger(track: 0, offset: 0, noteIndex: 7, velocity: 1,
                                                          gain: 1, pan: 0, panRole: 0, stemB: 0) }
        #expect(first.contains { $0 != 0 })
        let ringing = gdsp_active_voices(streaming.handle)
        #expect(ringing == 1)

        // Switch to a percussion engine.
        track.engine = CachedTestEngine()
        cache.invalidate(track: track, userParams: CachedTestEngine().defaultParams, resetDrift: true)
        cache.waitUntilIdle()
        #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_NONE))
        #expect(cache.hitSample(for: "kick") != nil)

        // The ringing voice finishes; a late trigger for the track is ignored.
        let second = Self.block(streaming) { $0.addTrigger(track: 0, offset: 0, noteIndex: 7, velocity: 1,
                                                           gain: 1, pan: 0, panRole: 0, stemB: 0) }
        #expect(second.contains { $0 != 0 }, "ringing streamed voice must keep sounding")
        #expect(gdsp_active_voices(streaming.handle) == ringing)
        var blocks = 0
        while gdsp_active_voices(streaming.handle) > 0 && blocks < 200 {
            _ = Self.block(streaming)
            blocks += 1
        }
        #expect(gdsp_active_voices(streaming.handle) == 0, "voice must end on its own")
    }

    @Test("a queued cached-engine invalidate cannot clear a setup renderAll publishes")
    func queuedClearDoesNotOverrideRenderAll() {
        // Review finding 3. A non-streamed invalidate queues a job that
        // clears the stream; a preset load (renderAll) then publishes
        // Waveguide. Whatever the interleaving, the final setup must be
        // Waveguide. The clear runs under SampleCache.lock together with
        // its generation re-check, and renderAll publishes under the lock
        // too, so the stale clear is either cancelled or ordered before.
        for _ in 0..<20 {
            let streaming = StreamingVoices(sampleRate: Const.sampleRate)
            let cache = SampleCache()
            cache.streaming = streaming
            var cached = Self.waveguideTrack("kick")
            cached.engine = CachedTestEngine()
            cache.invalidate(track: cached, userParams: CachedTestEngine().defaultParams, resetDrift: true)
            cache.renderAll(tracks: [Self.waveguideTrack("kick")], userParams: ["kick": Self.sineBurst])
            cache.waitUntilIdle()
            #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_WAVEGUIDE))
        }
    }

    @Test("a queued streamed publish cannot override renderAll's switch to a cached engine")
    func queuedPublishDoesNotOverrideRenderAllClear() {
        // The mirror case: renderAll now bumps the generation of a track it
        // moves off the stream, so a still-queued publishStreamed job from
        // the old Waveguide engine is cancelled instead of republishing.
        for _ in 0..<5 {
            let streaming = StreamingVoices(sampleRate: Const.sampleRate)
            let cache = SampleCache()
            cache.streaming = streaming
            cache.invalidate(track: Self.waveguideTrack("kick"), userParams: Self.sineBurst)
            var cached = Self.waveguideTrack("kick")
            cached.engine = CachedTestEngine()
            cache.renderAll(tracks: [cached], userParams: [:])
            cache.waitUntilIdle()
            #expect(streaming.lastSetups[0].engine == Int32(GDSP_ENGINE_NONE))
            #expect(cache.hitSample(for: "kick") != nil)
        }
    }

    @Test("a grooved trigger beyond the block lands on the right absolute sample")
    func deferredTriggerLandsOnAbsoluteSample() {
        let engine = WaveguideEngine()
        let setup = StreamedEngines.setup(engine: engine, params: Self.sineBurst, drift: 0, trackName: "kick")

        // Trigger 1500 samples after the start of a 1024-frame block.
        let deferred = StreamingVoices(sampleRate: Const.sampleRate)
        deferred.publish(track: 0, setup: setup)
        let a0 = Self.block(deferred) { $0.addTrigger(track: 0, offset: 1500, noteIndex: 7, velocity: 1,
                                                      gain: 1, pan: 0, panRole: 0, stemB: 0) }
        let a1 = Self.block(deferred)
        let a2 = Self.block(deferred)

        // Reference: the same hit triggered directly at 476 in block 1.
        let direct = StreamingVoices(sampleRate: Const.sampleRate)
        direct.publish(track: 0, setup: setup)
        let b0 = Self.block(direct)
        let b1 = Self.block(direct) { $0.addTrigger(track: 0, offset: 476, noteIndex: 7, velocity: 1,
                                                    gain: 1, pan: 0, panRole: 0, stemB: 0) }
        let b2 = Self.block(direct)

        #expect(a0.allSatisfy { $0 == 0 })
        #expect(b0.allSatisfy { $0 == 0 })
        #expect(a1[0..<476].allSatisfy { $0 == 0 })
        #expect(a1[476..<540].contains { $0 != 0 })
        #expect(a1 == b1)
        #expect(a2 == b2)

        // Deferred more than one block (offset 2 * 1024 + 10).
        let far = StreamingVoices(sampleRate: Const.sampleRate)
        far.publish(track: 0, setup: setup)
        _ = Self.block(far) { $0.addTrigger(track: 0, offset: 2058, noteIndex: 7, velocity: 1,
                                            gain: 1, pan: 0, panRole: 0, stemB: 0) }
        #expect(Self.block(far).allSatisfy { $0 == 0 })
        let c2 = Self.block(far)
        #expect(c2[0..<10].allSatisfy { $0 == 0 })
        #expect(c2[10..<74].contains { $0 != 0 })
    }

    @Test("event queue drops extras instead of overflowing")
    func eventQueueOverflowDrops() {
        let engine = WaveguideEngine()
        let setup = StreamedEngines.setup(engine: engine, params: Self.sineBurst, drift: 0, trackName: "kick")
        let voices = StreamingVoices(sampleRate: Const.sampleRate)
        voices.publish(track: 0, setup: setup)
        _ = Self.block(voices) {
            for _ in 0..<200 {
                $0.addTrigger(track: 0, offset: 0, noteIndex: 7, velocity: 1, gain: 1,
                              pan: 0, panRole: 0, stemB: 0)
                $0.addChoke(track: 1)
            }
            // Deferred triggers beyond capacity are dropped too.
            for _ in 0..<200 {
                $0.addTrigger(track: 0, offset: 5000, noteIndex: 7, velocity: 1, gain: 1,
                              pan: 0, panRole: 0, stemB: 0)
            }
        }
        #expect(gdsp_active_voices(voices.handle) <= Int32(GDSP_VOICE_SLOTS))
        for _ in 0..<8 { _ = Self.block(voices) }
        #expect(gdsp_active_voices(voices.handle) <= Int32(GDSP_VOICE_SLOTS))
    }

    @Test("clearTrack publishes NONE and reset stops every voice")
    func clearAndReset() {
        let engine = WaveguideEngine()
        let setup = StreamedEngines.setup(engine: engine, params: Self.sineBurst, drift: 0, trackName: "kick")
        let voices = StreamingVoices(sampleRate: Const.sampleRate)
        voices.publish(track: 2, setup: setup)
        #expect(voices.lastSetups[2].engine == Int32(GDSP_ENGINE_WAVEGUIDE))
        _ = Self.block(voices, track: 2) { $0.addTrigger(track: 2, offset: 3000, noteIndex: 7, velocity: 1,
                                                         gain: 1, pan: 0, panRole: 0, stemB: 0) }
        voices.reset()
        // The deferred trigger was dropped by reset.
        for _ in 0..<4 { #expect(Self.block(voices, track: 2).allSatisfy { $0 == 0 }) }
        voices.clearTrack(2)
        #expect(voices.lastSetups[2].engine == Int32(GDSP_ENGINE_NONE))
    }

    @Test("every engine's streamKind matches the registry")
    func streamKindMatchesRegistry() {
        for e in SynthEngines.all {
            let expected = StreamedEngines.registry.first { $0.name == e.name }?.kind ?? 0
            #expect(e.streamKind == expected, "\(e.name)")
        }
        let kinds = StreamedEngines.registry.map(\.kind)
        #expect(Set(kinds).count == kinds.count)
        for entry in StreamedEngines.registry {
            #expect(gdsp_slot_count(entry.kind) > 0, "\(entry.name) has a C++ table entry")
        }
    }

    @Test("targetKeys drops structural slots; isTarget agrees")
    func targetKeys() {
        let wg = WaveguideEngine()
        #expect(StreamedEngines.slotKeys(for: wg)?.count == 12)
        #expect(StreamedEngines.slotKeys(for: wg) == WaveguideStreamFidelityTests.keys)
        #expect(StreamedEngines.targetKeys(for: wg) == StreamedEngines.slotKeys(for: wg))
        #expect(StreamedEngines.isTarget("wg_pitch", engine: wg))
        #expect(!StreamedEngines.isTarget("wg_excite", engine: wg))
        #expect(StreamedEngines.targetKeys(for: CachedTestEngine(tonal: true)) == nil)
    }

    @Test("setup fills aux for base and drifted params")
    func setupAux() {
        let s = StreamedEngines.setup(engine: WaveguideEngine(),
                                      params: WaveguideEngine().defaultParams,
                                      drift: 0, trackName: "bass")
        let aux = withUnsafeBytes(of: s.aux) { Array($0.bindMemory(to: Float.self)) }
        let auxD = withUnsafeBytes(of: s.auxDrifted) { Array($0.bindMemory(to: Float.self)) }
        #expect(aux == [Float](repeating: 1, count: 16))   // Waveguide has no aux constants
        #expect(aux == auxD)
    }
}
