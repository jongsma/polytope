import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Streaming voice pool")
struct StreamingVoicePoolTests {

    static func setup(_ p: [String: Double] = WaveguideEngine().defaultParams) -> GDSPTrackSetup {
        var s = GDSPTrackSetup()
        s.engine = Int32(GDSP_ENGINE_WAVEGUIDE)
        s.base = WaveguideStreamFidelityTests.params(p)
        s.drifted = s.base
        withUnsafeMutableBytes(of: &s.noteHz) { r in
            let f = r.bindMemory(to: Float.self)
            for (i, n) in Const.bassNoteNames.enumerated() { f[i] = Float(Const.bassNotes[n]!) }
        }
        let hz = withUnsafeBytes(of: s.noteHz) { Array($0.bindMemory(to: Float.self)) }
        var base = s.base
        withUnsafeMutableBytes(of: &s.gain) { r in
            let g = r.bindMemory(to: Float.self)
            for i in 0..<21 { g[i] = gdsp_calibrate(Int32(GDSP_ENGINE_WAVEGUIDE), &base, hz[i], 44100) }
        }
        s.gainDrifted = s.gain
        return s
    }

    static func noteHz(_ s: GDSPTrackSetup, _ i: Int) -> Float {
        withUnsafeBytes(of: s.noteHz) { $0.bindMemory(to: Float.self)[i] }
    }

    static func gain(_ s: GDSPTrackSetup, _ i: Int) -> Float {
        withUnsafeBytes(of: s.gain) { $0.bindMemory(to: Float.self)[i] }
    }

    static func trigger(track: Int32 = 0, offset: Int32 = 0, note: Int32 = 9) -> GDSPEvent {
        GDSPEvent(type: Int32(GDSP_EVENT_TRIGGER), track: track, offset: offset, noteIndex: note,
                  velocity: 1, gain: 1, pan: 0, panRole: 0, stemB: 0)
    }

    static func choke(track: Int32 = 0) -> GDSPEvent {
        GDSPEvent(type: Int32(GDSP_EVENT_CHOKE), track: track, offset: 0, noteIndex: -1,
                  velocity: 0, gain: 0, pan: 0, panRole: 0, stemB: 0)
    }

    static let sineBurst: [String: Double] = {
        var p = WaveguideEngine().defaultParams
        p["wg_excite"] = 3
        return p
    }()

    final class Pool {
        let h: OpaquePointer
        init() { h = gdsp_create(44100) }
        deinit { gdsp_destroy(h) }
        func render(_ events: [GDSPEvent], frames: Int = 512,
                    offsets: [Double]? = nil, track: Int32 = 0,
                    tags: [Int32] = gdspRowTags(Int32(GDSP_ENGINE_WAVEGUIDE))) -> (l: [Float], r: [Float]) {
            events.withUnsafeBufferPointer { ev in
                if var o = offsets {
                    o.withUnsafeMutableBufferPointer { ob in
                        gdsp_render(h, ev.baseAddress, Int32(ev.count), ob.baseAddress,
                                    Int32(GDSP_SYNTH_SLOTS), tags, nil, Int32(frames))
                    }
                } else {
                    gdsp_render(h, ev.baseAddress, Int32(ev.count), nil, 0, nil, nil, Int32(frames))
                }
            }
            let l = Array(UnsafeBufferPointer(start: gdsp_track_output(h, track, 0), count: frames))
            let r = Array(UnsafeBufferPointer(start: gdsp_track_output(h, track, 1), count: frames))
            return (l, r)
        }
    }

    @Test("first sample lands at the trigger offset")
    func triggerOffset() {
        let pool = Pool()
        var s = Self.setup(); gdsp_publish_track(pool.h, 0, &s)
        var s3 = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s3)
        let out = pool.render([Self.trigger(offset: 100)])
        #expect(out.l[0..<100].allSatisfy { $0 == 0 })
        #expect(out.l[100..<200].contains { $0 != 0 })
    }

    @Test("streamed voice equals the offline hit (pool path == render_hit)")
    func poolMatchesOffline() {
        let pool = Pool()
        var s = Self.setup(); gdsp_publish_track(pool.h, 0, &s)
        var streamed: [Float] = []
        var events = [Self.trigger()]
        var activeFrames = 0
        while streamed.count < 44100 {
            let rendering = !events.isEmpty || gdsp_active_voices(pool.h) > 0
            let out = pool.render(events, frames: 512)
            events = []
            streamed += out.l
            if rendering { activeFrames = streamed.count }
        }
        streamed = Array(streamed.prefix(44100))
        var p = s.base
        var offline = [Float](repeating: 0, count: 44100)
        offline.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(Int32(GDSP_ENGINE_WAVEGUIDE), &p, Self.noteHz(s, 9), Self.gain(s, 9),
                                StreamedEngines.calibrationSeed, 44100, b.baseAddress!, 44100)
        }
        // A voice that runs to its 1 s maximum length gets the pool's
        // 64-sample end fade; apply it to the offline reference too.
        if activeFrames >= 44100 {
            for i in 0..<64 { offline[44100 - 64 + i] *= Float(64 - i) / 64 }
        }
        // While the voice plays the streams match; after the silence detector
        // ends it, the offline hit is below -90 dBFS.
        var maxDiff: Float = 0
        for i in 0..<min(activeFrames, 44100) { maxDiff = max(maxDiff, abs(streamed[i] - offline[i])) }
        #expect(maxDiff < 1e-6, "max abs diff \(maxDiff), active \(activeFrames)")
        let tail = offline[min(activeFrames, 44100)...].map { abs($0) }.max() ?? 0
        #expect(tail < 0.0000316, "offline tail after voice end \(tail)")
        #expect(streamed[min(activeFrames, 44100)...].allSatisfy { $0 == 0 })
    }

    @Test("choke fades a ringing voice over 180 samples")
    func choke() {
        let a = Pool(), b = Pool()
        for pool in [a, b] {
            var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s)
            _ = pool.render([Self.trigger()])
            _ = pool.render([])
        }
        let choked = a.render([Self.choke()]).l
        let ref = b.render([]).l
        #expect(ref[0..<180].contains { abs($0) > 1e-3 })
        for i in 0..<180 {
            let expected = ref[i] * Float(180 - i) / 180
            #expect(abs(choked[i] - expected) < 1e-6, "sample \(i)")
        }
        #expect(choked[180...].allSatisfy { $0 == 0 })
        #expect(gdsp_active_voices(a.h) == 0)
        // A choke on another track leaves this one alone.
        _ = b.render([Self.choke(track: 1)])
        #expect(gdsp_active_voices(b.h) == 1)
    }

    @Test("25th voice steals the oldest with an 88-sample fade")
    func steal() {
        let pool = Pool()
        var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s)
        var maxActive: Int32 = 0
        for _ in 0..<24 {
            _ = pool.render([Self.trigger()], frames: 64)
            maxActive = max(maxActive, gdsp_active_voices(pool.h))
        }
        #expect(gdsp_active_voices(pool.h) == 24)
        // Slot 0 holds the oldest voice; it is the one stolen.
        #expect(gdsp_debug_voice_track(pool.h, 0) == 0)
        _ = pool.render([Self.trigger()], frames: 64)
        maxActive = max(maxActive, gdsp_active_voices(pool.h))
        #expect(gdsp_active_voices(pool.h) == 25)
        _ = pool.render([], frames: 64)
        #expect(gdsp_active_voices(pool.h) == 24)
        #expect(gdsp_debug_voice_track(pool.h, 0) == -1)
        #expect(maxActive <= 25)
    }

    @Test("event overflow beyond GDSP_MAX_EVENTS is dropped")
    func eventOverflowIsDropped() {
        let pool = Pool()
        var s = Self.setup(Self.sineBurst)
        gdsp_publish_track(pool.h, 0, &s)
        gdsp_publish_track(pool.h, 1, &s)
        // GDSP_MAX_EVENTS triggers on track 0, then 36 on track 1: the
        // track-1 events are past the limit and must be dropped.
        let limit = Int(GDSP_MAX_EVENTS)
        let events = (0..<(limit + 36)).map { i in
            Self.trigger(track: i < limit ? 0 : 1, offset: Int32(i))
        }
        _ = pool.render(events)
        #expect(gdsp_active_voices(pool.h) <= 32)
        let t1 = pool.render([], track: 1)
        #expect(t1.l.allSatisfy { $0 == 0 })
        for slot in 0..<32 { #expect(gdsp_debug_voice_track(pool.h, Int32(slot)) != 1) }
    }

    @Test("hostile events are ignored, never out of bounds")
    func hostileEvents() {
        let pool = Pool()
        var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s)
        let events = [
            Self.trigger(track: 6), Self.trigger(track: -1), Self.trigger(track: 3),  // 3: engine NONE
            Self.choke(track: 99),
        ]
        _ = pool.render(events)
        #expect(gdsp_active_voices(pool.h) == 0)
        // Out-of-range offsets and note indices clamp.
        let out = pool.render([Self.trigger(offset: 9999, note: 99), Self.trigger(offset: -7, note: -5)])
        #expect(gdsp_active_voices(pool.h) == 2)
        #expect(out.l.allSatisfy { $0.isFinite })
        #expect(gdsp_track_output(pool.h, 6, 0) == nil)
    }

    @Test("a voice ends after 50 ms below -90 dBFS")
    func silenceEndsVoice() {
        let pool = Pool()
        var p = Self.sineBurst
        p["wg_damping"] = 0.8; p["wg_brightness"] = 0.05
        var s = Self.setup(p); gdsp_publish_track(pool.h, 0, &s)
        var out = pool.render([Self.trigger()]).l
        while gdsp_active_voices(pool.h) > 0 && out.count < 44100 { out += pool.render([]).l }
        #expect(gdsp_active_voices(pool.h) == 0)
        #expect(out.count < 44100, "ended after \(out.count) frames")
        // The last 2205+ samples before the end were all below -90 dBFS.
        #expect(out.suffix(2205).allSatisfy { abs($0) < 0.0000316 })
    }

    @Test("pan and mix ramp use the callback's gain and pan law")
    func panAndMixRamp() {
        let a = Pool(), b = Pool()
        var s = Self.setup(Self.sineBurst)
        gdsp_publish_track(a.h, 0, &s); gdsp_publish_track(b.h, 0, &s)
        var hard = Self.trigger(); hard.pan = 1; hard.gain = 0.5; hard.velocity = 0.8
        let ref = a.render([Self.trigger()]).l
        let panned = b.render([hard])
        #expect(panned.l.allSatisfy { $0 == 0 })
        for i in 0..<512 { #expect(abs(panned.r[i] - ref[i] * 0.5 * gdsp_velocity_gain(0.8)) < 1e-6) }
        // Ramp: gain 0 -> 1 and pan 0 -> -1 across the block (single role).
        var ramps = [GDSPMixRamp](repeating: GDSPMixRamp(), count: 6)
        ramps[0] = GDSPMixRamp(active: 1, gain0: 0, gain1: 1, pan0: 0, pan1: -1, spread0: 0, spread1: 0)
        let refNext = a.render([]).l
        gdsp_render(b.h, nil, 0, nil, 0, nil, &ramps, 512)
        let l = UnsafeBufferPointer(start: gdsp_track_output(b.h, 0, 0), count: 512)
        let r = UnsafeBufferPointer(start: gdsp_track_output(b.h, 0, 1), count: 512)
        for f in 0..<512 {
            let x = Float(f) / 512
            let g = gdsp_velocity_gain(0.8) * x
            let p = max(-1, min(1, 1 + (-1) * x))
            #expect(abs(l[f] - refNext[f] * g * min(1, 1 - p)) < 1e-6)
            #expect(abs(r[f] - refNext[f] * g * min(1, 1 + p)) < 1e-6)
        }
    }

    @Test("render allocates nothing")
    func noAllocations() {
        let pool = Pool()
        var s = Self.setup(); gdsp_publish_track(pool.h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        let trig = [Self.trigger()]
        let both = [Self.trigger(), Self.choke()]
        let chk = [Self.choke()]
        let none: [GDSPEvent] = []
        let tags = gdspRowTags(Int32(GDSP_ENGINE_WAVEGUIDE))
        gdsp_alloc_counter_begin()
        for b in 0..<2000 {
            for slot in 0..<12 { offsets[slot] = sin(Double(b) * 0.05) }
            let ev = b % 7 == 0 ? (b % 31 == 0 ? both : trig) : (b % 31 == 0 ? chk : none)
            ev.withUnsafeBufferPointer { e in
                offsets.withUnsafeBufferPointer { o in
                    gdsp_render(pool.h, e.baseAddress, Int32(e.count), o.baseAddress,
                                Int32(GDSP_SYNTH_SLOTS), tags, nil, 128)
                }
            }
        }
        let count = gdsp_alloc_counter_end()
        #expect(count == 0, "allocations: \(count)")
    }

    /// Per continuous slot: how many samples after each trigger the click
    /// detector skips (the onset and the first passes of the exciter
    /// around the loop are legitimate corners) and the spike-ratio limit k.
    /// Each k is the geometric mean of the shipped ratio and a mutant's
    /// (halfWindow 32), measured on this exact deterministic render:
    ///   slot            cut   shipped  mutant   k     mutant
    ///   0 tune          4096  23.7     84.5     44.8  smoothing off (stepped length target)
    ///   2 brightness    8192  4.2      142      24    no per-sample ramp
    ///   3 damping       4096  13       166      47    no per-sample ramp
    ///   4 scatter       4096  7.4      239      42    no per-sample ramp
    ///   5 nonlin        4096  10.6     117      35    no per-sample ramp
    ///   6 detune        4096  24       297      84    no length glide
    ///   8 body          4096  11       1856     144   no per-sample ramp
    ///   9 drive         4096  504      4563     1516  no per-sample ramp
    ///   11 mix          4096  15       2936     208   no per-sample ramp
    /// Not provable by a mutant: excite_time (1) and position (7) only act
    /// at trigger (shipped == mutant, 12.0), and hp (10) reads 29.5 shipped
    /// vs 31.2 without the ramp. Those get a sanity bound of about 2.5x
    /// their shipped ratio. Numbers in the Task 3 report.
    /// Slot 0 re-measured 2026-10-14 (Tune round): a -12...12 semitone knob
    /// around E2. The old pitch row (0.019 / 145, k 1.6) swept the
    /// 20...4000 Hz knob range, which drove the hit to near silence after
    /// the cut. With the per-block length target the Tune sweep read 84.5
    /// (the smoothing-off mutant above); the per-sample target ramp reads
    /// 23.7.
    static let sweepCases: [(cut: Int, k: Float)] = [
        (4096, 44.8), (4096, 30), (8192, 24), (4096, 47), (4096, 42), (4096, 35),
        (4096, 84), (4096, 30), (4096, 144), (4096, 1516), (4096, 75), (4096, 208),
    ]

    /// One sine-burst hit every 0.25 s with a 4 Hz full-depth sine on one
    /// slot's offsets, 3 s of 512-frame blocks. Returns the output and the
    /// sample positions of the triggers.
    static func sweep(slot: Int, smooth: Bool = true) -> (out: [Float], triggers: [Int]) {
        let pool = Pool()
        gdsp_debug_set_smoothing(pool.h, smooth ? 1 : 0)
        var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        var out: [Float] = []
        var triggers: [Int] = []
        var nextTrigger = 0
        let blocks = 3 * 44100 / 512
        for b in 0..<blocks {
            let start = b * 512
            offsets[slot] = sin(2 * .pi * 4 * Double(start) / 44100)
            var ev: [GDSPEvent] = []
            if nextTrigger < start + 512 {
                ev.append(Self.trigger(offset: Int32(nextTrigger - start)))
                triggers.append(nextTrigger)
                nextTrigger += 11025
            }
            out += pool.render(ev, frames: 512, offsets: offsets).l
        }
        return (out, triggers)
    }

    /// Worst spike ratio over the per-trigger segments, skipping the first
    /// `cut` samples after each trigger.
    static func sweepRatio(_ out: [Float], triggers: [Int], cut: Int) -> Float {
        var worst: Float = 0
        let bounds = triggers + [out.count]
        for i in 0..<triggers.count {
            let seg = Array(out[(bounds[i] + cut)..<bounds[i + 1]])
            worst = max(worst, maxCurvatureSpikeRatio(seg))
        }
        return worst
    }

    @Test("every continuous target sweeps without clicks", arguments: Array(0..<12))
    func sweepNoClicks(slot: Int) {
        let r = Self.sweep(slot: slot)
        #expect(r.out.allSatisfy { $0.isFinite })
        let c = Self.sweepCases[slot]
        let ratio = Self.sweepRatio(r.out, triggers: r.triggers, cut: c.cut)
        #expect(ratio < c.k, "slot \(slot): spike ratio \(ratio), limit \(c.k)")
    }

    @Test("a Tune sweep glides the length per sample (smoothing-off mutant fails k)")
    func tuneSweepRampsLength() {
        let r = Self.sweep(slot: 0, smooth: false)
        let ratio = Self.sweepRatio(r.out, triggers: r.triggers, cut: Self.sweepCases[0].cut)
        #expect(ratio >= Self.sweepCases[0].k, "mutant spike ratio \(ratio), limit \(Self.sweepCases[0].k)")
    }

    @Test("pitch glide stays within 0.5 samples per sample and settles on the fractional length")
    func pitchSlew() {
        let pool = Pool()
        var p = Self.sineBurst
        p["wg_damping"] = 0.9999; p["wg_brightness"] = 1; p["wg_detune"] = 0
        var s = Self.setup(p); gdsp_publish_track(pool.h, 0, &s)
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        _ = pool.render([Self.trigger()], frames: 1, offsets: offsets)
        var last = gdsp_debug_voice_length(pool.h, 0)
        var maxStep: Float = 0
        var travelled: Float = 0
        for n in 1..<11025 {
            offsets[0] = sin(2 * .pi * 4 * Double(n) / 44100)
            _ = pool.render([], frames: 1, offsets: offsets)
            let len = gdsp_debug_voice_length(pool.h, 0)
            maxStep = max(maxStep, abs(len - last))
            travelled += abs(len - last)
            last = len
        }
        offsets[0] = 0
        for _ in 0..<8000 {
            _ = pool.render([], frames: 1, offsets: offsets)
            let len = gdsp_debug_voice_length(pool.h, 0)
            maxStep = max(maxStep, abs(len - last))
            last = len
        }
        #expect(maxStep <= 0.5 + 1e-4, "max step \(maxStep)")
        #expect(travelled > 1000)  // the sweep really moved the length
        #expect(gdsp_active_voices(pool.h) == 1)
        // Once modulated, the voice keeps the fractional length (latched)
        // instead of snapping back to the truncated integer one.
        let hz = Self.noteHz(s, 9)
        #expect(abs(gdsp_debug_voice_length(pool.h, 0) - Float(44100) / hz) < 1e-3)
    }

    @Test("an unmodulated voice keeps the integer length")
    func unmodulatedKeepsIntegerLength() {
        let pool = Pool()
        var p = Self.sineBurst
        p["wg_damping"] = 0.9999; p["wg_brightness"] = 1; p["wg_detune"] = 0
        var s = Self.setup(p); gdsp_publish_track(pool.h, 0, &s)
        let offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        _ = pool.render([Self.trigger()], offsets: offsets)
        for _ in 0..<8 { _ = pool.render([], offsets: offsets) }
        #expect(gdsp_debug_voice_length(pool.h, 0) == Float(Int(44100 / Self.noteHz(s, 9))))
    }

    @Test("a pitch LFO passing exactly zero does not snap to the integer length")
    func pitchZeroCrossingLatchesFractional() {
        // Review finding 5: the fractional/integer choice is latched per
        // voice, so a block whose offset is exactly 0 keeps the fractional
        // target. Without the latch, the length would glide towards the
        // truncated integer value during the zero blocks.
        let pool = Pool()
        var p = Self.sineBurst
        p["wg_damping"] = 0.9999; p["wg_brightness"] = 1; p["wg_detune"] = 0
        var s = Self.setup(p); gdsp_publish_track(pool.h, 0, &s)
        let hz = Self.noteHz(s, 9)
        let frac = Float(44100) / hz
        let integer = Float(Int(44100 / hz))
        #expect(frac - integer > 0.05, "note 9 needs a fractional period for this test")
        var offsets = [Double](repeating: 0, count: Int(GDSP_SYNTH_SLOTS) * 6)
        _ = pool.render([Self.trigger()], offsets: offsets)
        // A tiny non-zero pitch offset for a few blocks, then exactly 0.
        offsets[0] = 1e-9
        for _ in 0..<4 { _ = pool.render([], offsets: offsets) }
        offsets[0] = 0
        for _ in 0..<8 {
            _ = pool.render([], offsets: offsets)
            let len = gdsp_debug_voice_length(pool.h, 0)
            #expect(abs(len - frac) < 1e-3, "length \(len), fractional \(frac), integer \(integer)")
        }
        // The next voice starts unlatched again.
        _ = pool.render([Self.trigger()], offsets: offsets)
        #expect(gdsp_debug_voice_length(pool.h, 1) == integer)
    }

    @Test("a voice reaching its maximum length fades over the last 64 samples")
    func maxLengthEndFade() {
        // Review finding 2: high damping keeps the voice above the silence
        // threshold for the whole second, so it ends at maxLength (44100).
        // The last 64 samples ramp linearly to 0 (sample-aligned), instead
        // of a hard cut.
        let pool = Pool()
        var p = Self.sineBurst
        p["wg_damping"] = 0.9999; p["wg_brightness"] = 1
        var s = Self.setup(p); gdsp_publish_track(pool.h, 0, &s)
        var streamed: [Float] = []
        var events = [Self.trigger()]
        while streamed.count < 44100 + 1024 {
            streamed += pool.render(events, frames: 512).l
            events = []
            if streamed.count < 44100 { #expect(gdsp_active_voices(pool.h) == 1) }
        }
        #expect(gdsp_active_voices(pool.h) == 0)
        var base = s.base
        var offline = [Float](repeating: 0, count: 44100)
        offline.withUnsafeMutableBufferPointer { b in
            _ = gdsp_render_hit(Int32(GDSP_ENGINE_WAVEGUIDE), &base, Self.noteHz(s, 9), Self.gain(s, 9),
                                StreamedEngines.calibrationSeed, 44100, b.baseAddress!, 44100)
        }
        // Without the fade the cut would click: the hit is still loud.
        #expect((offline[(44100 - 64)...].map { abs($0) }.max() ?? 0) > 1e-3)
        for j in 0..<(44100 - 64) {
            if abs(streamed[j] - offline[j]) >= 1e-6 {
                Issue.record("pre-fade sample \(j) differs: \(streamed[j]) vs \(offline[j])"); break
            }
        }
        for i in 0..<64 {
            let j = 44100 - 64 + i
            let expected = offline[j] * Float(64 - i) / 64
            #expect(abs(streamed[j] - expected) < 1e-6, "fade sample \(i)")
        }
        #expect(abs(streamed[44099]) <= abs(offline[44099]) / 64 + 1e-6)
        #expect(streamed[44100...].allSatisfy { $0 == 0 })
    }

    @Test("a choke in the same block cuts a voice that has not sounded, and fades one that has")
    func sameBlockChokeCutsUnsoundedFadesSounded() {
        // Review finding 6 (B1) faded a late trigger from its own start.
        // Choke groups ruling 3: a voice that starts at or after the
        // choke's offset has produced no sample yet, so a choke that does
        // not spare it (stemB 0, lower track wins) cuts it outright. A
        // voice that has sounded before the choke's offset still fades
        // over 180 samples from that offset.
        let a = Pool(), b = Pool(), c = Pool()
        for pool in [a, b, c] { var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s) }
        let ref = b.render([Self.trigger(offset: 200)]).l
        #expect(ref[200..<480].contains { abs($0) > 1e-3 })

        let cut = a.render([Self.trigger(offset: 200), Self.choke()]).l
        #expect(cut.allSatisfy { $0 == 0 }, "never sounds")
        #expect(gdsp_active_voices(a.h) == 0)

        var late = Self.choke()
        late.offset = 300
        let faded = c.render([Self.trigger(offset: 200), late]).l
        #expect(Array(faded[0..<300]) == Array(ref[0..<300]), "untouched up to the choke")
        for i in 0..<180 {
            let expected = ref[300 + i] * Float(180 - i) / 180
            #expect(abs(faded[300 + i] - expected) < 1e-6, "sample \(i)")
        }
        #expect(faded[480...].allSatisfy { $0 == 0 })
        #expect(gdsp_active_voices(c.h) == 0)
    }

    @Test("a self-choke queued before the track's trigger fades the old voice and keeps the new one (MONO)")
    func selfChokeBeforeTriggerKeepsNewVoice() {
        // MONO (pass 1) queues a non-sparing choke of the track right before
        // its own trigger at the same offset: the voice from an earlier
        // block fades over 180 samples from the offset; the new voice does
        // not exist yet when the choke runs, so it plays untouched.
        let a = Pool(), b = Pool(), c = Pool()
        for pool in [a, b, c] {
            var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s)
            _ = pool.render([Self.trigger(offset: 0)])
        }
        var choke = Self.choke()
        choke.offset = 100
        let outA = a.render([choke, Self.trigger(offset: 100)]).l
        let outB = b.render([Self.trigger(offset: 100)]).l
        let outC = c.render([]).l
        #expect(Array(outA[0..<100]) == Array(outB[0..<100]), "untouched before the hit")
        for i in 100..<280 {
            let expected = (outB[i] - outC[i]) + outC[i] * Float(280 - i) / 180
            #expect(abs(outA[i] - expected) < 1e-6, "fade sample \(i)")
        }
        for i in 280..<512 {
            #expect(abs(outA[i] - (outB[i] - outC[i])) < 1e-6, "sample \(i)")
        }
        #expect(outB[280...].indices.contains { abs(outB[$0] - outC[$0]) > 1e-3 }, "the new voice sounds")
        #expect(outC[280...].contains { abs($0) > 1e-3 }, "the old voice rings without the choke")
        _ = a.render([])
        #expect(gdsp_active_voices(a.h) == 1)
    }

    @Test("base param change while ringing is smooth")
    func baseParamChangeWhileRingingIsSmooth() {
        let pool = Pool()
        var s = Self.setup(Self.sineBurst); gdsp_publish_track(pool.h, 0, &s)
        var before: [Float] = []
        before += pool.render([Self.trigger()]).l
        for _ in 0..<3 { before += pool.render([]).l }
        var p2 = Self.sineBurst
        p2["wg_brightness"] = 0.2; p2["wg_drive"] = 6
        var s2 = Self.setup(p2)
        // A calibration 24 dB down: if the pool re-applied a published gain
        // to the ringing voice (instead of keeping its trigger-time gain),
        // the level would drop about 9 dB even through drive 6.
        withUnsafeMutableBytes(of: &s2.gain) { r in
            for i in 0..<21 { r.bindMemory(to: Float.self)[i] /= 16 }
        }
        gdsp_publish_track(pool.h, 0, &s2)
        var after: [Float] = []
        for _ in 0..<2 { after += pool.render([]).l }
        let joined = Array(before.suffix(512)) + after
        var maxJump: Float = 0
        for i in 1..<joined.count { maxJump = max(maxJump, abs(joined[i] - joined[i - 1])) }
        let peakBefore = before.suffix(512).map { abs($0) }.max() ?? 0
        let peakAfter = after.map { abs($0) }.max() ?? 0
        let db = 20 * log10(peakAfter / peakBefore)
        #expect(maxJump <= 0.1, "max jump \(maxJump)")
        #expect(abs(db) <= 3, "level change \(db) dB")
    }
}
