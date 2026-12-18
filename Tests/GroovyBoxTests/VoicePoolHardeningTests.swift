import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// Voice-pool hardening (v0.9 clean-ups A1, A2, A5): hostile note
/// frequencies render finite audio, the Waveguide and PitchSweep line caps
/// follow the pool's sample rate, and structural slots truncate like
/// Swift's `Int(...)`.
@Suite("Voice pool hardening")
struct VoicePoolHardeningTests {
    static let tonalEngines: [String] = StreamedEngines.registry
        .filter { gdsp_engine_is_tonal($0.kind) != 0 }.map(\.name)
    static let hostile: [Float] = [.nan, .infinity, 1e30, -5]

    static func engine(_ name: String) -> any SynthEngine { SynthEngines.named(name)! }

    @Test("a hostile note renders finite audio (A1)",
          arguments: Self.tonalEngines, Self.hostile)
    func hostileNoteRendersFinite(name: String, hz: Float) {
        let e = Self.engine(name)
        let kind = e.streamKind
        var p = StreamedEngines.gdspParams(engine: e, params: e.defaultParams)
        let sr = Int32(Const.sampleRate)
        let n = Const.sampleRate
        var buf = [Float](repeating: 0, count: n)
        #expect(gdsp_render_hit(kind, &p, hz, 1, StreamedEngines.calibrationSeed, sr, &buf, Int32(n)) == 1)
        #expect(buf.allSatisfy { $0.isFinite }, "\(name) render_hit at \(hz)")
        // Finite is not enough: a hit dropped for its note is all zeros.
        #expect((buf.map { abs($0) }.max() ?? 0) > 1e-3, "\(name) render_hit at \(hz) is audible")
        let g = gdsp_calibrate(kind, &p, hz, sr)
        #expect(g.isFinite && g > 0, "\(name) calibrate at \(hz): \(g)")

        var s = StreamedEngines.setup(engine: e, params: e.defaultParams, drift: 0, trackName: "bass")
        withUnsafeMutableBytes(of: &s.noteHz) { $0.bindMemory(to: Float.self)[7] = hz }
        let v = StreamingVoices(sampleRate: Const.sampleRate)
        v.publish(track: 0, setup: s)
        var out: [Float] = []
        for b in 0..<8 {
            v.beginBlock()
            if b == 0 {
                v.addTrigger(track: 0, offset: 0, noteIndex: 7, velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)
            }
            v.render(frames: 512, synthOffsets: nil, offsetStride: 0, offsetEngines: nil, ramps: [])
            out += UnsafeBufferPointer(start: v.output(track: 0, channel: 0), count: 512)
        }
        #expect(out.allSatisfy { $0.isFinite }, "\(name) pool at \(hz)")
        #expect((out.map { abs($0) }.max() ?? 0) > 1e-3, "\(name) pool at \(hz) is audible")
    }

    /// One block on track 0 of a pool at `sr`; returns the length probe of
    /// the first active voice and whether the render was finite.
    static func voiceLength(sr: Int, engine e: any SynthEngine, params: [String: Double],
                            note: Int) -> (Float, Bool) {
        let h = gdsp_create(Int32(sr))!
        defer { gdsp_destroy(h) }
        var s = StreamedEngines.setup(engine: e, params: e.defaultParams.merging(params) { $1 },
                                      drift: 0, trackName: "kick")
        gdsp_publish_track(h, 0, &s)
        var finite = true
        for b in 0..<20 {
            let ev = b == 0 ? [GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: 0, offset: 0,
                                         noteIndex: Int32(note), velocity: 1, gain: 1, pan: 0,
                                         panRole: 0, stemB: 0)] : []
            ev.withUnsafeBufferPointer { gdsp_render(h, $0.baseAddress, Int32($0.count), nil, 0, nil, nil, 512) }
            let o = UnsafeBufferPointer(start: gdsp_track_output(h, 0, 0), count: 512)
            if !o.allSatisfy({ $0.isFinite }) { finite = false }
        }
        var length: Float = -1
        for slot in 0..<Int32(GDSP_VOICE_SLOTS) where gdsp_debug_voice_track(h, slot) == 0 {
            length = gdsp_debug_voice_length(h, slot)
            break
        }
        return (length, finite)
    }

    @Test("line caps follow the sample rate (A2)", arguments: [48000, 96000])
    func capsFollowSampleRate(sr: Int) {
        // Waveguide C1 with Tune -12 sits below the 20 Hz floor: length sr / 20.
        let (wg, wgFinite) = Self.voiceLength(sr: sr, engine: WaveguideEngine(),
                                              params: ["wg_tune": -12, "wg_detune": 0], note: 0)
        #expect(wg == Float(Int(Float(sr) / 20)), "Waveguide at \(sr): \(wg)")
        #expect(wgFinite)
        // PitchSweep body_freq 48: membrane 81.6 Hz, KS mode.
        let (ps, psFinite) = Self.voiceLength(sr: sr, engine: PitchSweepDrum(),
                                              params: ["body_freq": 48], note: -1)
        #expect(ps == Float(Int(Float(sr) / (Float(48) * 1.7))), "PitchSweep at \(sr): \(ps)")
        #expect(psFinite)
    }

    @Test("the truncated-slot table names real engines and their structural slots")
    func truncatedTableMatchesEngines() {
        for (name, keys) in StreamedEngines.truncatedSlotKeys {
            guard let e = SynthEngines.named(name), let slots = StreamedEngines.slotKeys(for: e) else {
                Issue.record("\(name) is not a streamed engine")
                continue
            }
            for key in keys {
                guard let slot = slots.firstIndex(of: key) else {
                    Issue.record("\(name) has no slot \(key)")
                    continue
                }
                #expect(gdsp_slot_is_target(e.streamKind, Int32(slot)) == 0, "\(name).\(key) is structural")
            }
        }
    }

    @Test("a structural slot just below an integer truncates like Swift (A5)")
    func structuralSlotTruncatesLikeSwift() {
        let e = LayeredTransient()
        let slot = StreamedEngines.slotKeys(for: e)!.firstIndex(of: "body_layers")!
        func params(_ layers: Double) -> GDSPParams {
            StreamedEngines.gdspParams(engine: e, params: e.defaultParams.merging(["body_layers": layers]) { $1 })
        }
        var near = params(3.9999999999)
        var three = params(3)
        let cont = withUnsafeBytes(of: near.cont) { Array($0.bindMemory(to: Float.self)) }
        #expect(Int(cont[slot]) == 3, "cont \(cont[slot])")
        let n = Const.sampleRate / 2
        var a = [Float](repeating: 0, count: n), b = [Float](repeating: 0, count: n)
        let sr = Int32(Const.sampleRate)
        _ = gdsp_render_hit(e.streamKind, &near, 0, 1, StreamedEngines.calibrationSeed, sr, &a, Int32(n))
        _ = gdsp_render_hit(e.streamKind, &three, 0, 1, StreamedEngines.calibrationSeed, sr, &b, Int32(n))
        #expect((a.map(abs).max() ?? 0) > 1e-3)
        #expect(a == b)
    }
}
