import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streamed kit")
struct StreamedKitTests {

    static let percussion: [any SynthEngine] = [PitchSweepDrum(), DualOscNoise(), MetallicPartials(),
                                                LayeredTransient()]

    @Test("the cached target keys match the C++ table (A6)")
    func targetCacheMatchesTable() {
        for entry in StreamedEngines.registry {
            guard let e = SynthEngines.named(entry.name) else {
                Issue.record("\(entry.name) not found")
                continue
            }
            let keys = StreamedEngines.slotKeys(for: e) ?? []
            #expect(keys.count == Int(gdsp_slot_count(entry.kind)), "\(entry.name)")
            for (slot, key) in keys.enumerated() {
                #expect(StreamedEngines.isTarget(key, engine: e) == (gdsp_slot_is_target(entry.kind, Int32(slot)) != 0),
                        "\(entry.name).\(key)")
            }
            #expect(!StreamedEngines.isTarget("not_a_key", engine: e))
        }
    }

    @Test("mixed engines on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixed() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        let engines: [any SynthEngine] = Self.percussion + [WaveguideEngine(), PitchSweepDrum()]
        for (t, e) in engines.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0.3,
                                          trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = engines.map(\.streamKind)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: t == 4 ? 9 : -1, velocity: 1, gain: 1, pan: 0,
                                  panRole: Int32(b % 3 - 1), stemB: Int32(b % 2))
                n += 1
            }
            if b % 7 == 0 {
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_CHOKE), track: 3, offset: 0, noteIndex: -1,
                                  velocity: 0, gain: 0, pan: 0, panRole: 0, stemB: 0)
                n += 1
            }
            for t in 0..<6 { for s in 0..<Int(GDSP_SYNTH_SLOTS) {
                offsets[t * Int(GDSP_SYNTH_SLOTS) + s] = sin(Double(b) * 0.3 + Double(s))
            } }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(n), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
        }
        #expect(gdsp_alloc_counter_end() == 0)
        for t in 0..<6 {
            let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 512)
            #expect(out.allSatisfy { $0.isFinite })
        }
    }

    @Test("FM and phase-distortion engines mixed on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixedB4() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var fm4 = FM4OpEngine().defaultParams
        for op in 1...4 { fm4["op\(op)_feedback"] = 1 }
        let tracks: [(any SynthEngine, [String: Double])] = [
            (FM2OpEngine(), FM2OpEngine().defaultParams), (FM4OpEngine(), fm4),
            (PhaseDistEngine(), PhaseDistEngine().defaultParams),
            (KarplusStrongEngine(), KarplusStrongEngine().defaultParams),
            (ModalEngine(), ModalEngine().defaultParams), (PitchSweepDrum(), PitchSweepDrum().defaultParams),
        ]
        for (t, (e, p)) in tracks.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: p, drift: 0.3, trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = tracks.map(\.0.streamKind)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: t < 5 ? Int32((b / 3 % 3) * 10) : -1, velocity: 1, gain: 1, pan: 0,
                                  panRole: Int32(b % 3 - 1), stemB: Int32(b % 2))
                n += 1
            }
            for t in 0..<6 { for s in 0..<Int(GDSP_SYNTH_SLOTS) {
                offsets[t * Int(GDSP_SYNTH_SLOTS) + s] = sin(Double(b) * 0.3 + Double(s))
            } }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    tags.withUnsafeBufferPointer { tp in
                        gdsp_render(h, evp.baseAddress, Int32(n), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS),
                                    tp.baseAddress, nil, 512)
                    }
                }
            }
        }
        #expect(gdsp_alloc_counter_end() == 0)
        for t in 0..<6 {
            let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 512)
            #expect(out.allSatisfy { $0.isFinite })
        }
    }

    @Test("Every registered engine streams after B5")
    func everyEngineStreams() {
        for e in TestEngines.all {
            #expect(e.streamKind != Int32(GDSP_ENGINE_NONE), "\(e.name) does not stream")
            #expect(StreamedEngines.entry(kind: e.streamKind)?.name == e.name, "\(e.name) registry entry")
        }
    }

    @Test("Pulse, stochastic and mass-spring engines mixed on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixedB5() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var vo = VosimEngine().defaultParams
        vo["vo_noise"] = 0.5; vo["vo_density"] = 0.3; vo["vo_f2_level"] = 1
        var pu = PulsarEngine().defaultParams
        pu["pu_masking"] = 1; pu["pu_noise"] = 0.5
        var st = StochasticEngine().defaultParams
        st["st_interp"] = 5; st["st_resonance"] = 0.5; st["st_fold"] = 0.5; st["st_crush"] = 0.5
        var sc = ScannedEngine().defaultParams
        sc["sc_masses"] = 128; sc["sc_nonlin"] = 0.5; sc["sc_shape"] = 2
        let tracks: [(any SynthEngine, [String: Double])] = [
            (VosimEngine(), vo), (PulsarEngine(), pu), (StochasticEngine(), st),
            (ScannedEngine(), sc), (FM4OpEngine(), FM4OpEngine().defaultParams),
            (PitchSweepDrum(), PitchSweepDrum().defaultParams),
        ]
        for (t, (e, p)) in tracks.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: p, drift: 0.3, trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = tracks.map(\.0.streamKind)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                let tonal = tracks[t].0.isTonal
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: tonal ? Int32((b / 3 % 3) * 10) : -1, velocity: 1, gain: 1, pan: 0,
                                  panRole: Int32(b % 3 - 1), stemB: Int32(b % 2))
                n += 1
            }
            for t in 0..<6 { for s in 0..<Int(GDSP_SYNTH_SLOTS) {
                offsets[t * Int(GDSP_SYNTH_SLOTS) + s] = sin(Double(b) * 0.3 + Double(s))
            } }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    tags.withUnsafeBufferPointer { tp in
                        gdsp_render(h, evp.baseAddress, Int32(n), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS),
                                    tp.baseAddress, nil, 512)
                    }
                }
            }
        }
        #expect(gdsp_alloc_counter_end() == 0)
        for t in 0..<6 {
            let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 512)
            #expect(out.allSatisfy { $0.isFinite })
        }
    }

    @Test("tonal and percussion engines mixed on six tracks: no allocation over 2,000 blocks")
    func noAllocationMixedTonal() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        let engines: [any SynthEngine] = [PitchSweepDrum(), DualOscNoise(), MetallicPartials(),
                                          KarplusStrongEngine(), ModalEngine(), WaveguideEngine()]
        for (t, e) in engines.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0.3,
                                          trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = engines.map(\.streamKind)
        var ev = [GDSPEvent](repeating: GDSPEvent(), count: 16)
        gdsp_alloc_counter_begin()
        for b in 0..<2_000 {
            var n = 0
            for t in 0..<6 where (b + t) % 3 == 0 {
                // Tonal tracks cycle notes 0 / 10 / 20: both KarplusStrong paths.
                ev[n] = GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32(t), offset: Int32((b * 37) % 512),
                                  noteIndex: t >= 3 ? Int32((b / 3 % 3) * 10) : -1, velocity: 1, gain: 1, pan: 0,
                                  panRole: Int32(b % 3 - 1), stemB: Int32(b % 2))
                n += 1
            }
            for t in 0..<6 { for s in 0..<Int(GDSP_SYNTH_SLOTS) {
                offsets[t * Int(GDSP_SYNTH_SLOTS) + s] = sin(Double(b) * 0.3 + Double(s))
            } }
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    tags.withUnsafeBufferPointer { tp in
                        gdsp_render(h, evp.baseAddress, Int32(n), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS),
                                    tp.baseAddress, nil, 512)
                    }
                }
            }
        }
        #expect(gdsp_alloc_counter_end() == 0)
        for t in 0..<6 {
            let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 512)
            #expect(out.allSatisfy { $0.isFinite })
        }
    }

    @Test("every default kit engine streams")
    func defaultKitStreams() {
        for (track, e) in SynthEngines.defaultEngines {
            #expect(e.streamKind != Int32(GDSP_ENGINE_NONE), "\(track): \(e.name)")
        }
    }

    @Test("five busy kit tracks never exceed 24 live voices")
    func voiceCap() {
        // The four percussion engines plus a second LayeredTransient (the
        // clap track), each re-triggered every 64-frame block: 5 new
        // voices per block overflow the 24 live voices, so steals fade
        // (88 samples, longer than a block, so fading voices are visible
        // at block end).
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        let engines: [any SynthEngine] = Self.percussion + [LayeredTransient()]
        for (t, e) in engines.enumerated() {
            var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0, trackName: Const.tracks[t])
            gdsp_publish_track(h, Int32(t), &s)
        }
        var sawFading = false
        for _ in 0..<200 {
            let ev = (0..<engines.count).map {
                GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: Int32($0), offset: 0,
                          noteIndex: -1, velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)
            }
            ev.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, Int32($0.count), nil, 0, nil, nil, 64) }
            let active = gdsp_active_voices(h)
            let live = gdsp_debug_live_voices(h)
            #expect(active <= Int32(GDSP_VOICE_SLOTS))
            #expect(live <= Int32(GDSP_LIVE_VOICES))
            var slotted = 0
            for i in 0..<Int(GDSP_VOICE_SLOTS) where gdsp_debug_voice_track(h, Int32(i)) >= 0 { slotted += 1 }
            #expect(Int32(slotted) == active)
            if active > live { sawFading = true }
            for t in 0..<engines.count {
                let out = UnsafeBufferPointer(start: gdsp_track_output(h, Int32(t), 0), count: 64)
                #expect(out.allSatisfy { $0.isFinite })
            }
        }
        #expect(gdsp_debug_live_voices(h) == Int32(GDSP_LIVE_VOICES), "the pool must be saturated")
        #expect(sawFading, "stolen voices must fade, not cut")
    }

    /// Target slots the smoothing switch does not reach, by design:
    /// wg_excite_time and wg_position are trigger-time targets, sampled with
    /// the LFO offset at trigger and not smoothed within a hit (B2 ruling H,
    /// see triggerTimeTargets). The test pins that they render identically,
    /// so a change is noticed. wg_detune left this list in the Tune round
    /// (2026-10-14): the line-length target now follows the per-sample ramp
    /// of Tune and Detune once modulated, under the 0.5 samples/sample slew.
    /// Scanned sc_strike and sc_strike_pos shape the chain's initial
    /// displacement at trigger only (B5 ruling 9).
    static let unsmoothedByDesign: Set<String> = ["wg_excite_time", "wg_position", "sc_strike", "sc_strike_pos"]

    /// Trigger note per engine for the smoothing check (default: 7 for tonal
    /// engines, none for percussion). KarplusStrong plays note 7 (C2,
    /// 65.4 Hz) as the additive bass, where ks_brightness and ks_loop_drive
    /// do nothing (B3 ruling 3), so it triggers note 10 (F2, KS loop).
    static let smoothingNote: [String: Int32] = ["KarplusStrong": 10]

    /// Params per engine and key for the smoothing check (default: the
    /// engine's defaults). FM2Op op2_feedback acts only in the feedback
    /// algorithms (2 and 4); PhaseDist pd_res_freq only in the Resonance
    /// waves (5-7); Pulsar pu_mask_rate only with masking on; Stochastic
    /// st_res_freq only with resonance on.
    static let smoothingParams: [String: [String: [String: Double]]] = [
        "FM2Op": ["op2_feedback": FM2OpEngine().defaultParams.merging(["fm_algo": 2]) { _, n in n }],
        "PhaseDist": ["pd_res_freq": PhaseDistEngine().defaultParams.merging(["pd_wave1": 5]) { _, n in n }],
        "Pulsar": ["pu_mask_rate": PulsarEngine().defaultParams.merging(["pu_masking": 0.5]) { _, n in n }],
        "Stochastic": ["st_res_freq": StochasticEngine().defaultParams.merging(["st_resonance": 0.5]) { _, n in n }],
    ]

    @Test("every LFO target of every streamed engine is smoothed",
          arguments: StreamedEngines.registry.map(\.name))
    func smoothingIsWired(name: String) throws {
        let e = try #require(TestEngines.named(name))
        let keys = try #require(StreamedEngines.slotKeys(for: e))
        let base = StreamedSmoothing.setup(e)
        for (slot, key) in keys.enumerated() where StreamedEngines.isTarget(key, engine: e) {
            let note = Self.smoothingNote[name] ?? (e.isTonal ? 7 : -1)
            let d = Self.smoothingParams[name]?[key].map {
                StreamedSmoothing.difference(e, slot: slot, note: note, params: $0)
            } ?? StreamedSmoothing.difference(e, slot: slot, note: note, setup: base)
            #expect(d.before == 0, "\(name) \(key): renders differ before the first step")
            if Self.unsmoothedByDesign.contains(key) {
                #expect(d.after == 0, "\(name) \(key): now reaches the smoothing switch; update the list")
            } else {
                #expect(d.after > 0, "\(name) \(key): smoothing on and off render the same")
            }
        }
    }

    /// One Waveguide hit (C2) on track 0 in 512-frame blocks: `offset` on
    /// `slot` from block `fromBlock` on; the trigger is in block 0.
    static func waveguideHit(slot: Int, offset: Double, fromBlock: Int) -> [Float] {
        let e = WaveguideEngine()
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0, trackName: "bass")
        gdsp_publish_track(h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let tags = gdspRowTags(e.streamKind)
        var out: [Float] = []
        for b in 0..<20 {
            offsets[slot] = b >= fromBlock ? offset : 0
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0, noteIndex: 7,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), ob.baseAddress, Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512))
        }
        return out
    }

    @Test("trigger-time targets modulate each new hit, not a ringing one (ruling H)",
          arguments: ["wg_excite_time", "wg_position"])
    func triggerTimeTargets(key: String) throws {
        let slot = try #require(StreamedEngines.slotKeys(for: WaveguideEngine())?.firstIndex(of: key))
        let base = Self.waveguideHit(slot: slot, offset: 0, fromBlock: 0)
        #expect(base.contains { abs($0) > 1e-3 }, "the hit must sound")
        for offset in [-0.4, 0.4] {
            // Offset present at the trigger: the new hit changes.
            let atTrigger = Self.waveguideHit(slot: slot, offset: offset, fromBlock: 0)
            #expect(atTrigger != base, "\(key) \(offset) at trigger must change the hit")
            // Offset from the next block on: the ringing voice is unchanged.
            let later = Self.waveguideHit(slot: slot, offset: offset, fromBlock: 1)
            #expect(later == base, "\(key) \(offset) must not change a ringing voice")
        }
    }

    // MARK: - Ruling J: offset rows are tagged with their engine

    /// A PitchSweepDrum LFO target absent from DualOscNoise whose slot
    /// index is a DualOscNoise target: an untagged row resolved for
    /// PitchSweep would modulate that DualOsc slot.
    static func crossSlot() -> (key: String, slot: Int)? {
        guard let ps = StreamedEngines.targetKeys(for: PitchSweepDrum()),
              let psKeys = StreamedEngines.slotKeys(for: PitchSweepDrum()),
              let dnKeys = StreamedEngines.slotKeys(for: DualOscNoise()) else { return nil }
        let dn = Int32(GDSP_ENGINE_DUALOSC)
        for key in ps where !dnKeys.contains(key) {
            guard let slot = psKeys.firstIndex(of: key) else { continue }
            if gdsp_slot_is_target(dn, Int32(slot)) != 0 { return (key, slot) }
        }
        return nil
    }

    /// A DualOscNoise hit on track 1 in 512-frame blocks, with `offset` on
    /// `slot` of track 1's row tagged `tag` in every block. When
    /// `switchAfterBlock` is set, PitchSweepDrum is published for track 1
    /// after that block (the DualOsc voice keeps ringing).
    static func dualOscHit(slot: Int, offset: Double, tag: Int32,
                           switchAfterBlock: Int? = nil, blocks: Int = 24) -> [Float] {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        let dn = DualOscNoise()
        var s = StreamedEngines.setup(engine: dn, params: dn.defaultParams, drift: 0, trackName: "snare")
        gdsp_publish_track(h, 1, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        offsets[Int(GDSP_SYNTH_SLOTS) + slot] = offset
        let tags = gdspRowTags(tag)
        var out: [Float] = []
        for b in 0..<blocks {
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 1, offset: 0, noteIndex: -1,
                                         velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { evp in
                offsets.withUnsafeMutableBufferPointer { ob in
                    gdsp_render(h, evp.baseAddress, Int32(evp.count), ob.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), tags, nil, 512)
                }
            }
            out += Array(UnsafeBufferPointer(start: gdsp_track_output(h, 1, 0), count: 512))
            if b == switchAfterBlock {
                let ps = PitchSweepDrum()
                var p = StreamedEngines.setup(engine: ps, params: ps.defaultParams, drift: 0, trackName: "snare")
                gdsp_publish_track(h, 1, &p)
            }
        }
        return out
    }

    @Test("ruling J: a row tagged for the new engine leaves a ringing old-engine voice alone")
    func ringingVoiceIgnoresOtherEngineRow() throws {
        let (key, slot) = try #require(Self.crossSlot())
        let ps = Int32(GDSP_ENGINE_PITCHSWEEP), dn = Int32(GDSP_ENGINE_DUALOSC)
        let plain = Self.dualOscHit(slot: slot, offset: 0, tag: ps, switchAfterBlock: 0)
        #expect(plain.contains { abs($0) > 0.001 }, "the DualOsc hit rings past the switch")
        // Positive control: the same row tagged for DualOsc does move the
        // ringing voice, so the slot is live on DualOsc.
        let own = Self.dualOscHit(slot: slot, offset: 0.8, tag: dn, switchAfterBlock: 0)
        #expect(own != plain, "slot \(slot) modulates DualOsc when tagged for it")
        // DualOsc (ringing) under a row resolved for PitchSweep (\(key)).
        let other = Self.dualOscHit(slot: slot, offset: 0.8, tag: ps, switchAfterBlock: 0)
        #expect(other == plain, "PitchSweep \(key) offsets must not reach the ringing DualOsc voice")
    }

    @Test("ruling J: before the new setup is published, triggers of the old engine ignore the new row")
    func prePublishTriggerIgnoresOtherEngineRow() throws {
        let (key, slot) = try #require(Self.crossSlot())
        let ps = Int32(GDSP_ENGINE_PITCHSWEEP)
        let plain = Self.dualOscHit(slot: slot, offset: 0, tag: ps)
        let other = Self.dualOscHit(slot: slot, offset: 0.8, tag: ps)
        #expect(plain.contains { abs($0) > 0.001 })
        #expect(other == plain, "a row tagged PitchSweep (\(key)) must not touch a DualOsc trigger")
        // Untagged (NULL) rows are no modulation.
        #expect(Self.dualOscHit(slot: slot, offset: 0.8, tag: Int32(GDSP_ENGINE_NONE)) == plain)
    }
}
