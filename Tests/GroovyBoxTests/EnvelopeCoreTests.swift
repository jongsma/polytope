import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The C++ envelope bank, driven directly: `gdsp_publish_envelopes`, hand
/// built ENV events and `gdsp_env_process` (trigger envelopes plan, Task 2,
/// ruling 5). Levels are compared per sample.
@Suite("Envelope core")
struct EnvelopeCoreTests {
    static let sr = 44100
    static let S = 5512          // step samples at 120 BPM

    static func config(trigger: Int32 = 0, a: Float = 0, d: Float = 200, s: Float = 0, r: Float = 100,
                       gate: Int32 = 16, curve: Float = 0) -> GDSPEnvConfig {
        var c = GDSPEnvConfig()
        c.trigger = trigger
        c.attackMs = a; c.decayMs = d; c.sustain = s; c.releaseMs = r
        c.gateSteps = gate; c.curve = curve; c.routeCount = 0
        return c
    }

    static func ms(_ ms: Double) -> Int { Int((ms * Double(sr) / 1000).rounded()) }

    /// A voice pool handle whose envelope bank is driven block by block.
    final class Core {
        let voices = StreamingVoices(sampleRate: EnvelopeCoreTests.sr)
        var h: OpaquePointer { voices.handle }

        func publish(_ configs: [GDSPEnvConfig]) {
            var list = configs
            while list.count < Int(GDSP_ENVELOPES) { list.append(EnvelopeCoreTests.config(trigger: -1)) }
            gdsp_publish_envelopes(h, &list)
        }

        /// Process `samples` samples in blocks of `block`, firing ENV
        /// events at absolute sample `at` (track, velocity, step length).
        /// `before(blockIndex, blockStart)` runs before each block. Returns
        /// envelope `env`'s levels, concatenated.
        func run(samples: Int, block: Int = 512, env: Int = 0,
                 events: [(at: Int, vel: Float)] = [], track: Int32 = 0, stepSamples: Int = EnvelopeCoreTests.S,
                 before: (Int, Int) -> Void = { _, _ in },
                 rawEvents: (Int, Int) -> [GDSPEvent] = { _, _ in [] }) -> [Float] {
            var out: [Float] = []
            var start = 0
            var index = 0
            while start < samples {
                let n = min(block, samples - start)
                before(index, start)
                var list = events.filter { $0.at >= start && $0.at < start + n }.map {
                    GDSPEvent(type: Int32(GDSP_EVENT_ENV), track: track, offset: Int32($0.at - start),
                              noteIndex: -1, velocity: $0.vel, gain: Float(stepSamples), pan: 0,
                              panRole: 0, stemB: 0)
                }
                list += rawEvents(index, start)
                gdsp_env_process(h, list, Int32(list.count), Int32(n))
                let lv = gdsp_env_levels(h, Int32(env))!
                out += (0..<n).map { lv[$0] }
                start += n
                index += 1
            }
            return out
        }
    }

    @Test("the attack peaks exactly at attack end, counted from the trigger sample")
    func attackPeakAtAttackEnd() {
        let core = Core()
        core.publish([Self.config(a: 10)])
        let na = Self.ms(10)
        #expect(na == 441)
        let l = core.run(samples: 1200, events: [(100, 1)])
        #expect(l[99] == 0)
        #expect(l[100] == 0)
        #expect(l[100 + na] == 1)
        for i in 101...(100 + na) { #expect(l[i] > l[i - 1], "sample \(i)") }
        #expect(l[100 + na + 1] < 1, "decay starts after the peak")
    }

    @Test("at ATTACK 0 the level jumps on the trigger sample")
    func attackZeroJumpsOnTriggerSample() {
        let core = Core()
        core.publish([Self.config(a: 0)])
        let l = core.run(samples: 512, events: [(37, 1)])
        #expect(l[36] == 0)
        #expect(l[37] == 1)
    }

    @Test("decay reaches the sustain level exactly, which holds until GATE")
    func decayReachesSustainExactly() {
        let core = Core()
        core.publish([Self.config(a: 0, d: 20, s: 0.25, gate: 16)])
        let o = 10, nd = Self.ms(20), g = 16 * Self.S
        #expect(nd == 882)
        let l = core.run(samples: o + g + 600, events: [(o, 1)])
        #expect(l[o + nd] == 0.25)
        for i in (o + 1)..<(o + nd) {
            #expect(l[i] > 0.25 && l[i] < l[i - 1], "sample \(i): \(l[i])")
        }
        #expect(((o + nd)..<(o + g)).allSatisfy { l[$0] == 0.25 })
        #expect(l[o + g] < 0.25, "release at GATE")
    }

    @Test("release starts at GATE and reaches exactly 0 after Nr samples, then the envelope is idle")
    func releaseStartsAtGate() {
        let core = Core()
        core.publish([Self.config(a: 0, d: 20, s: 0.5, r: 50, gate: 2)])
        let o = 10, g = 2 * Self.S, nr = Self.ms(50)
        let l = core.run(samples: o + g + nr + 2000, events: [(o, 1)])
        #expect(l[o + g - 1] == 0.5)
        #expect(l[o + g] < l[o + g - 1])
        #expect(l[o + g + nr - 2] > 0)
        #expect(l[o + g + nr - 1] == 0, "Nr release samples, the last at 0")
        #expect(((o + g + nr - 1)..<l.count).allSatisfy { l[$0] == 0 })
        #expect(gdsp_env_block_peak(core.h, 0) == 0)
    }

    @Test("a GATE shorter than the decay releases from the current level")
    func gateShorterThanDecayReleasesFromCurrentLevel() {
        let core = Core()
        core.publish([Self.config(a: 0, d: 4000, s: 0, r: 100, gate: 1)])
        let o = 10
        let l = core.run(samples: o + Self.S + 1000, events: [(o, 1)])
        #expect(l[o + Self.S - 1] > 0.1, "still decaying")
        #expect(l[o + Self.S] < l[o + Self.S - 1])
        #expect(abs(l[o + Self.S] - l[o + Self.S - 1]) < 0.01, "no jump")
    }

    @Test("velocity scales the peak and the sustain")
    func velocityScalesPeak() {
        let core = Core()
        core.publish([Self.config(a: 0, d: 20, s: 0.5, gate: 16)])
        let vel = Float(64) / 127
        let o = 5
        let l = core.run(samples: 2000, events: [(o, vel)])
        #expect(abs(l[o] - vel) <= 1e-6)
        #expect(abs(l[o + Self.ms(20)] - 0.5 * vel) <= 1e-6)
    }

    @Test("a retrigger attacks from the current level, without a step")
    func retriggerStartsFromCurrentLevel() throws {
        let cfg = Self.config(a: 5, d: 200, s: 0, gate: 16)
        let na = Self.ms(5)
        let first = Core()
        first.publish([cfg])
        let one = first.run(samples: 6000, events: [(50, 1)])
        let o2 = try #require(((50 + na)..<one.count).first { one[$0] <= 0.6 })
        let core = Core()
        core.publish([cfg])
        let l = core.run(samples: 6000, events: [(50, 1), (o2, 0.3)])
        #expect(l[o2 - 1] == one[o2 - 1])
        #expect(abs(l[o2] - l[o2 - 1]) <= 1e-3, "step \(l[o2] - l[o2 - 1])")
        #expect(l[o2 + na] == 0.3)
        for i in (o2 + 1)...(o2 + na) { #expect(l[i] <= l[i - 1], "downward attack at \(i)") }
    }

    @Test("CURVE changes the attack monotonically: slow parabola, linear, fast parabola")
    func curveMonotonic() {
        let na = Self.ms(20)
        let o = 3
        let curves: [Float] = [-1, -0.5, 0, 0.5, 1]
        let runs: [[Float]] = curves.map { c in
            let core = Core()
            core.publish([Self.config(a: 20, curve: c)])
            let l = core.run(samples: o + na + 10, events: [(o, 1)])
            return Array(l[o...(o + na)])
        }
        for (ci, r) in runs.enumerated() {
            for k in 1...na { #expect(r[k] >= r[k - 1], "curve \(curves[ci]) sample \(k)") }
        }
        for k in 0...na {
            for ci in 1..<runs.count { #expect(runs[ci - 1][k] <= runs[ci][k], "k \(k)") }
            let t = Double(k) / Double(na)
            #expect(abs(Double(runs[2][k]) - t) <= 1e-6)
            #expect(abs(Double(runs[4][k]) - (1 - (1 - t) * (1 - t))) <= 1e-6)
            #expect(abs(Double(runs[0][k]) - t * t) <= 1e-6)
        }
        #expect(runs[0][na / 2] < runs[2][na / 2] && runs[2][na / 2] < runs[4][na / 2])
    }

    @Test("an edit mid-decay leaves the running envelope on its latched values")
    func editMidDecayStillReachesZero() {
        let old = Self.config(a: 0, d: 500, s: 0, r: 100, gate: 1)
        var new = old
        new.decayMs = 4000; new.sustain = 0.5; new.releaseMs = 2000
        let o = 10, o2 = 20000
        let g = Self.S, nr = Self.ms(100)
        let ref = Core()
        ref.publish([old])
        let plain = ref.run(samples: o2, events: [(o, 1)])
        let core = Core()
        core.publish([old])
        let l = core.run(samples: o2 + Self.S + 100, events: [(o, 1), (o2, 1)], before: { _, start in
            if start == 3072 { core.publish([new]) }
        })
        #expect(Array(l[0..<o2]) == plain, "the running envelope follows its latched values")
        #expect(l[o + g + nr - 2] > 0)
        #expect(l[o + g + nr - 1] == 0)
        #expect(((o + g + nr - 1)..<o2).allSatisfy { l[$0] == 0 })
        // The next trigger uses the new values: a 4 s decay towards 0.5
        // is still near the top at the gate (the old 500 ms one is not).
        #expect(l[o2 + Self.S - 1] > 0.9)
        #expect(plain[o + Self.S - 1] < 0.5)
    }

    @Test("an event before the previous one fires at the cursor")
    func outOfOrderOffsetClampsToCursor() {
        let core = Core()
        core.publish([Self.config(a: 0, gate: 16)])
        let l = core.run(samples: 512, rawEvents: { index, _ in
            guard index == 0 else { return [] }
            return [300, 100].enumerated().map { i, off in
                GDSPEvent(type: Int32(GDSP_EVENT_ENV), track: 0, offset: Int32(off), noteIndex: -1,
                          velocity: i == 0 ? 1 : 0.5, gain: Float(Self.S), pan: 0, panRole: 0, stemB: 0)
            }
        })
        #expect((0..<300).allSatisfy { l[$0] == 0 })
        #expect(l[300] == 0.5, "the late event retriggers at the cursor")
    }

    @Test("TRIGGER None stops new triggers but the envelope finishes its release")
    func triggerNoneFinishesRelease() {
        let cfg = Self.config(a: 0, d: 20, s: 0.5, r: 50, gate: 2)
        var none = cfg
        none.trigger = -1
        let o = 10, g = 2 * Self.S, nr = Self.ms(50)
        let core = Core()
        core.publish([cfg])
        let l = core.run(samples: 20000, events: [(o, 1), (16000, 1)], before: { _, start in
            if start == 5120 { core.publish([none]) }
        })
        #expect(l[o + g - 1] == 0.5, "sustain holds through the edit")
        #expect(l[o + g] < 0.5)
        #expect(l[o + g + nr - 1] == 0)
        #expect(((o + g + nr - 1)..<l.count).allSatisfy { l[$0] == 0 }, "the later hit is ignored")
    }

    @Test("gdsp_env_render_shape equals the processed levels")
    func renderShapeMatchesProcess() {
        let cfg = Self.config(a: 7, d: 30, s: 0.3, r: 40, gate: 2, curve: 0.4)
        let n = 2 * Self.S + Self.ms(40) + 500
        let core = Core()
        core.publish([cfg])
        let l = core.run(samples: n, events: [(0, 1)])
        var shape = [Float](repeating: -1, count: n)
        var c = cfg
        #expect(gdsp_env_render_shape(&c, Int32(Self.S), Int32(Self.sr), &shape, Int32(n)) == 1)
        #expect(shape == l)
        #expect((l.max() ?? 0) == 1)
    }

    @Test("the held peak holds for a thirtieth of a second, then falls")
    func heldPeakHoldsForAThirtiethOfASecond() {
        var cfg = Self.config(a: 0, d: 2, s: 0, r: 1, gate: 1)
        cfg.routeCount = 1
        cfg.routes.0 = GDSPEnvRoute(dest: Int32(GDSP_ENV_DEST_FX), track: 2, slot: Int32(ModTarget.gain.index),
                                    engine: 0, amount: 0.5)
        let core = Core()
        core.publish([cfg])
        let stride = ModTarget.count + Int(GDSP_SYNTH_SLOTS)
        let tracks = Int(GDSP_MAX_TRACKS)
        func offset(held: Bool) -> Double {
            var rows = [Double](repeating: 0, count: stride * tracks)
            let mask = Int32(GDSP_ENV_ADD_FX) | (held ? Int32(GDSP_ENV_ADD_HELD) : 0)
            gdsp_env_add_offsets(core.h, &rows, Int32(stride), Int32(ModTarget.count), Int32(tracks), mask)
            #expect(rows.enumerated().allSatisfy { $0.offset == 2 * stride + ModTarget.gain.index || $0.element == 0 })
            return rows[2 * stride + ModTarget.gain.index]
        }
        _ = core.run(samples: 512, events: [(10, 1)])
        #expect(gdsp_env_block_peak(core.h, 0) == 1)
        #expect(offset(held: false) == 0.5)
        #expect(offset(held: true) == 0.5)
        let hold = Self.sr / 30
        var silent = 0
        while silent < hold + 512 {
            _ = core.run(samples: 512)
            silent += 512
            #expect(offset(held: false) == 0, "the block peak is 0 after the hit")
            if silent < hold {
                #expect(offset(held: true) == 0.5, "held after \(silent) silent samples")
            } else {
                #expect(offset(held: true) == 0, "fallen after \(silent) silent samples")
            }
        }
    }

    @Test("SYNTH routes add into the synth region only for the track's current engine")
    func addOffsetsSynthNeedsEngine() {
        var cfg = Self.config(a: 0, d: 50, gate: 16)
        cfg.routeCount = 2
        cfg.routes.0 = GDSPEnvRoute(dest: Int32(GDSP_ENV_DEST_SYNTH), track: 1, slot: 3,
                                    engine: Int32(GDSP_ENGINE_NONE), amount: 0.25)
        cfg.routes.1 = GDSPEnvRoute(dest: Int32(GDSP_ENV_DEST_SYNTH), track: 1, slot: 4,
                                    engine: Int32(GDSP_ENGINE_WAVEGUIDE), amount: 0.25)
        let core = Core()
        core.publish([cfg])
        _ = core.run(samples: 512, events: [(0, 1)])
        let stride = ModTarget.count + Int(GDSP_SYNTH_SLOTS)
        var rows = [Double](repeating: 0, count: stride * 6)
        gdsp_env_add_offsets(core.h, &rows, Int32(stride), Int32(ModTarget.count), 6, Int32(GDSP_ENV_ADD_SYNTH))
        // Track 1 has no published setup (engine NONE): only the NONE route matches.
        #expect(rows[stride + ModTarget.count + 3] == 0.25)
        #expect(rows[stride + ModTarget.count + 4] == 0)
    }

    @Test("gdsp_reset idles every envelope")
    func resetIdlesEveryEnvelope() {
        let core = Core()
        let cfg = Self.config(a: 0, d: 20, s: 1, gate: 16)
        core.publish([cfg, cfg, cfg, cfg])
        _ = core.run(samples: 512, events: [(0, 1)])
        for e in 0..<4 { #expect(gdsp_env_block_peak(core.h, Int32(e)) == 1) }
        gdsp_reset(core.h)
        for e in 0..<4 {
            let l = core.run(samples: 512, env: e)
            #expect(l.allSatisfy { $0 == 0 }, "ENV \(e + 1)")
            #expect(gdsp_env_block_peak(core.h, Int32(e)) == 0)
        }
    }

    @Test("the four envelopes run independently on their own trigger tracks")
    func envelopesFollowTheirTrack() {
        let core = Core()
        core.publish([Self.config(trigger: 0), Self.config(trigger: 3)])
        _ = core.run(samples: 512, events: [(20, 1)], track: 3)
        #expect(gdsp_env_block_peak(core.h, 0) == 0)
        #expect(gdsp_env_block_peak(core.h, 1) == 1)
        #expect(gdsp_env_levels(core.h, 1)![20] == 1)
    }
}
