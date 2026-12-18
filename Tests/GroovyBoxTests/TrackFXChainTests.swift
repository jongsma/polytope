import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// `TrackFXChain`: the Swift wrapper over the C++ lanes, its renders pinned
/// by the `trackfx` fixtures (post-migration clean-up A).
@Suite("Track FX chain")
struct TrackFXChainTests {
    typealias F = TrackFXRender

    /// Every field away from its default (and every Bool on).
    static let busy = FXControls(
        filterOn: true, filterType: 2, filterFreq: 3456, filterRes: 7.5, filterDrive: 0.4,
        filterModel: 1, filterSlope: 1, filterBass: 0.25, filterVoice: 1,
        crushOn: true, crushRate: 5, crushBits: 7, stutterOn: true, stutterLen: 3)

    /// A chain render accumulated as `l + r` per block (C++ path) against
    /// its `trackfx` fixture (post-migration clean-up A).
    static func expectChainFixture(_ label: String, unit: String, cpp: [Float],
                                   schedule: FixtureSchedule, frames: [Int], input: (l: [Float], r: [Float]),
                                   notes: String, type: Int? = nil,
                                   extra: [(name: String, samples: [Float])] = [],
                                   function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        let c = F.deinterleave(cpp, frames: frames)
        Fixture.expect("trackfx", F.fixtureKey(function, label), l: c.l, r: c.r,
                       made: schedule.made(unit: unit, type: type, sampleRate: F.sr, input: input, notes: notes),
                       extra: extra, input: input, sourceLocation: sourceLocation)
    }

    /// `expectChainFixture` with the schedule and frames a `ScheduleLog`
    /// recorded while the render ran.
    static func expectChainFixture(_ label: String, unit: String, cpp: [Float], log: ScheduleLog,
                                   input: (l: [Float], r: [Float]), notes: String, type: Int? = nil,
                                   function: String = #function, sourceLocation: SourceLocation = #_sourceLocation) {
        expectChainFixture(label, unit: unit, cpp: cpp, schedule: log.schedule, frames: log.frames,
                           input: input, notes: notes, type: type, function: function, sourceLocation: sourceLocation)
    }

    @Test func controlsRoundTrip() {
        let defaults = FXState().controls
        #expect(FXControls(defaults.gdsp) == defaults)
        #expect(FXControls(Self.busy.gdsp) == Self.busy)
        // Int fields clamp instead of trapping on a corrupt value.
        var wild = Self.busy
        wild.crushBits = Int.max
        wild.stutterLen = Int.min
        #expect(wild.gdsp.crushBits == Int32.max)
        #expect(wild.gdsp.stutterLen == Int32.min)
    }

    /// `FXProcessor.filterParams(controls:)` clamps the Int fields too.
    @Test func filterParamsClampOutOfRangeInts() {
        var wild = Self.busy
        wild.filterModel = Int.max
        wild.filterType = Int.min
        wild.filterSlope = Int(Int32.max) + 1
        wild.filterVoice = Int(Int32.min) - 1
        let p = FXProcessor.filterParams(controls: wild, modulation: nil)
        #expect(p.model == Int32.max)
        #expect(p.type == Int32.min)
        #expect(p.slope == Int32.max)
        #expect(p.voice == Int32.min)
        let q = FXProcessor.filterParams(controls: Self.busy, modulation: nil)
        #expect(q.model == 1 && q.type == 2 && q.slope == 1 && q.voice == 1)
    }

    /// The master lane ignores a modulation row (pass 4 has none); a track
    /// lane with the same row moves.
    @Test func masterLaneIgnoresModulation() {
        let master = TrackFXChain.masterLane
        let rowMods: [ModTarget: Double] = [.filterFreq: 0.4, .filterRes: 0.3, .crushBits: -0.5,
                                            .crushRate: 0.4, .stutterLen: 0.5]
        let table = F.table(rowMods)
        let row = table.fxRow(track: 0)
        let input = F.input(frames: 512 * 12, seed: 0x3A57)
        let log = ScheduleLog()
        let voices = StreamingVoices(sampleRate: F.sr)
        var masterOut: [Float] = []
        for lane in [master, 1] {
            var outs: [[Float]] = []
            for useRow in [true, false] {
                let chain = TrackFXChain(sampleRate: F.sr)
                chain.adopt(lane: lane, Self.busy)
                let recording = lane == master && useRow
                if recording { log.adopt(FixtureCanon.controls(Self.busy), settings: FixtureCanon.fields(Self.busy)) }
                var out: [Float] = []
                for b in 0..<12 {
                    if recording { log.block(frames: 512, mod: "step=300;" + FixtureCanon.mod(rowMods)) }
                    var l = Array(input.l[(b * 512)..<((b + 1) * 512)])
                    var r = Array(input.r[(b * 512)..<((b + 1) * 512)])
                    chain.process(lane: lane, left: &l, right: &r, count: 512, stepSamples: 300,
                                  modulation: useRow ? row : nil, voices: voices)
                    out += l + r
                }
                outs.append(out)
            }
            let label = "lane \(lane)"
            #expect(outs[0].contains { $0 != 0 }, "\(label) audible")
            if lane == master {
                #expect(outs[0].map(\.bitPattern) == outs[1].map(\.bitPattern), "\(label)")
                masterOut = outs[0]
            } else {
                // Not vacuous: the row does move a track lane.
                #expect(outs[0].map(\.bitPattern) != outs[1].map(\.bitPattern), "\(label)")
            }
        }
        Self.expectChainFixture("master", unit: "trackfx-lane", cpp: masterOut, log: log,
                                input: input,
                                notes: "master lane, busy controls, step 300, a modulation row it ignores",
                                type: master)
        withExtendedLifetime(table) {}
        withExtendedLifetime(voices) {}
    }

    @Test func badLaneProbeReportsDefaults() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let fresh = FXAudioSnapshot(controls: .defaults)
        for lane in [-1, TrackFXChain.laneCount, Int.max] {
            #expect(chain.probe(lane: lane) == fresh)
            #expect(chain.cppProbe(lane: lane) == fresh)
            #expect(chain.controls(lane: lane) == FXState().controls)
        }
    }

    /// One lane's schedule: per block (frames, controls to adopt, offsets,
    /// clear tails).
    struct Step {
        var frames: Int
        var controls: FXControls?
        var mod: [ModTarget: Double] = [:]
        var clearTails = false
    }

    static func schedule(lane: Int) -> [Step] {
        let crushStutter = F.controls {
            $0.filterOn = true; $0.filterType = lane % 4; $0.filterFreq = 1500 + Float(lane) * 300
            $0.filterModel = lane % 3; $0.filterDrive = 0.3
            $0.crushOn = true; $0.crushRate = 3 + lane; $0.crushBits = 6
            $0.stutterOn = true; $0.stutterLen = 1
        }
        var longer = crushStutter
        longer.stutterLen = 2
        let sizes = [512, 64, 1, 300, 4096, 220]
        return (0..<40).map { b in
            var s = Step(frames: sizes[b % sizes.count])
            if b == 0 { s.controls = crushStutter }
            if b == 15 { s.controls = longer }
            if (8..<20).contains(b) {
                s.mod = [.filterFreq: 0.15, .crushBits: -0.2, .crushRate: 0.1, .stutterLen: 0.3]
            }
            if b == 28 { s.clearTails = true }
            return s
        }
    }

    @Test func referenceAndCppAgreeOnEveryLane() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let voices = StreamingVoices(sampleRate: F.sr)
        for lane in 0..<TrackFXChain.laneCount {
            let steps = Self.schedule(lane: lane)
            let input = F.input(frames: steps.reduce(0) { $0 + $1.frames }, seed: UInt64(lane + 11))
            var outC: [Float] = []
            var start = 0
            let log = ScheduleLog()
            for s in steps {
                if let c = s.controls {
                    cpp.adopt(lane: lane, c)
                    log.adopt(FixtureCanon.controls(c), settings: FixtureCanon.fields(c))
                }
                if s.clearTails {
                    cpp.clearTails()
                    log.flag("clearTails")
                }
                log.block(frames: s.frames, mod: "step=300;" + FixtureCanon.mod(s.mod))
                let table = F.table(s.mod)
                let row = lane == TrackFXChain.masterLane ? nil : table.fxRow(track: 0)
                var lc = Array(input.l[start..<(start + s.frames)]), rc = Array(input.r[start..<(start + s.frames)])
                cpp.process(lane: lane, left: &lc, right: &rc, count: s.frames, stepSamples: 300,
                            modulation: row, voices: voices)
                withExtendedLifetime(table) {}
                outC += lc + rc
                start += s.frames
            }
            Self.expectChainFixture("lane\(lane)", unit: "trackfx-lane", cpp: outC, log: log,
                                    input: input, notes: "chain lane \(lane), voices attached", type: lane)
            #expect(outC.contains { $0 != 0 }, "lane \(lane) audible")
            // Not vacuous: the C++ side moved.
            #expect(cpp.cppProbe(lane: lane) == cpp.probe(lane: lane))
            #expect(input.l.prefix(1000).map(\.bitPattern) != Array(outC.prefix(1000)).map(\.bitPattern))
        }
        withExtendedLifetime(voices) {}
    }

    @Test func borrowedBankOutlivesNothing() {
        var chain: TrackFXChain? = TrackFXChain(sampleRate: F.sr)
        let bank = chain!.filterBank
        weak let weakChain = chain
        chain = nil
        #expect(weakChain == nil)
        var l = F.input(frames: 256, seed: 2).l, r = l
        let params = GDSPFilterParams(on: 1, model: 0, type: 0, cutoffHz: 500, res: 1, drive: 0,
                                      slope: 0, bass: 1, voice: 0)
        bank.process(channel: 0, left: &l, right: &r, count: 256, params: params)
        #expect(l.allSatisfy { $0.isFinite })
        bank.resetAll()
    }

    @Test func probeReportsAdoption() {
        let chain = TrackFXChain(sampleRate: F.sr)
        chain.adopt(lane: 6, Self.busy)
        let p = chain.probe(lane: 6)
        #expect(p.controls == Self.busy)
        #expect(p.crushCounter == 0 && p.stutterCaptureCount == 0 && p.stutterPos == 0 && !p.stutterCaptured)
        #expect(chain.controls(lane: 6) == Self.busy)
        #expect(chain.trackControls.count == Int(GDSP_MAX_TRACKS))
        #expect(chain.trackControls.allSatisfy { $0 == FXState().controls })
        // The pointer adoption matches the value one.
        var c = Self.busy.gdsp
        c.stutterLen = 9
        chain.adopt(lane: 0, &c)
        #expect(chain.controls(lane: 0).stutterLen == 9)
    }

    /// Adopting a new stutter LEN restarts the capture; re-adopting the same
    /// LEN keeps it (`gdsp_fx_adopt_controls`, ruling 53).
    @Test func stutterResetsOnNewLen() {
        let chain = TrackFXChain(sampleRate: F.sr)
        var c = FXState().controls
        c.stutterOn = true
        c.stutterLen = 3
        chain.adopt(lane: 2, c)
        // 3 steps of 400 samples: 1200 captured, then the loop plays on.
        var l = F.input(frames: 1024, seed: 7).l, r = l
        for _ in 0..<2 {
            chain.process(lane: 2, left: &l, right: &r, count: 1024, stepSamples: 400,
                          modulation: nil, voices: nil)
        }
        let before = chain.probe(lane: 2)
        #expect(before.stutterCaptureCount == 1200)
        #expect(before.stutterCaptured)
        #expect(before.stutterPos > 0)

        // Same LEN (another field changed): the stutter state stays.
        c.crushOn = true
        chain.adopt(lane: 2, c)
        let same = chain.probe(lane: 2)
        #expect(same.stutterCaptureCount == before.stutterCaptureCount)
        #expect(same.stutterPos == before.stutterPos)
        #expect(same.stutterCaptured == before.stutterCaptured)

        // Another LEN: the capture restarts.
        c.stutterLen = 2
        chain.adopt(lane: 2, c)
        let reset = chain.probe(lane: 2)
        #expect(reset.stutterCaptureCount == 0)
        #expect(reset.stutterPos == 0)
        #expect(!reset.stutterCaptured)
        #expect(reset.controls.stutterLen == 2)
    }

    @Test func cppPathDoesNotAllocate() {
        let chain = TrackFXChain(sampleRate: F.sr)
        chain.adopt(lane: 1, Self.busy)
        let table = F.table([.filterFreq: 0.2, .stutterLen: 0.1])
        let row = table.fxRow(track: 0)
        let voices = StreamingVoices(sampleRate: F.sr)
        var l = F.input(frames: 512, seed: 4).l, r = l
        chain.process(lane: 1, left: &l, right: &r, count: 512, stepSamples: 400,
                      modulation: row, voices: voices)
        gdsp_malloc_counter_begin()
        gdsp_alloc_counter_begin()
        for _ in 0..<50 {
            chain.process(lane: 1, left: &l, right: &r, count: 512, stepSamples: 400,
                          modulation: row, voices: voices)
            chain.process(lane: TrackFXChain.masterLane, left: &l, right: &r, count: 512,
                          stepSamples: 400, modulation: nil, voices: nil)
        }
        let news = gdsp_alloc_counter_end()
        let mallocs = gdsp_malloc_counter_end()
        withExtendedLifetime(table) {}
        withExtendedLifetime(voices) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
    }
}

// MARK: - Delays (FX to C++ item 2, Task 8)

extension TrackFXChainTests {
    /// The UI's params dict for `type` at its defaults, edited.
    static func delayParams(_ type: Int, _ edit: (inout TrackFXUIState) -> Void = { _ in }) -> [String: Double] {
        var fx = TrackFXUIState()
        fx.delayType = Double(type)
        edit(&fx)
        return fx.delayParams(bpm: 120)
    }

    /// The `GDSPDelayParams` field each key of `type` fills.
    static func delayFields(_ type: Int) -> [String: KeyPath<GDSPDelayParams, Double>] {
        var f: [String: KeyPath<GDSPDelayParams, Double>] = [
            "dl_mix": \.mix, "dl_sync": \.sync, "dl_div": \.div, "dl_bpm": \.bpm,
        ]
        switch type {
        case 1:
            f.merge(["dl_feedback": \.feedback, "dl_time": \.time, "dl_steps": \.steps, "dl_taps": \.taps,
                     "dl_decay": \.decay, "dl_filter": \.filter]) { $1 }
        case 2:
            f.merge(["dl_feedback": \.feedback, "dl_time": \.time, "dl_chip": \.chip, "dl_drive": \.drive,
                     "dl_tone": \.tone, "dl_lfo_rate": \.lfoRate, "dl_lfo_depth": \.lfoDepth]) { $1 }
        case 3:
            f.merge(["dl_feedback": \.feedback, "dl_bands": \.bands, "dl_base": \.base, "dl_spread": \.spread,
                     "dl_tilt": \.tilt, "dl_filter": \.filter]) { $1 }
        case 4:
            f.merge(["dl_feedback": \.feedback, "dl_time": \.time, "dl_shift": \.shift, "dl_grain": \.grain,
                     "dl_filter": \.filter]) { $1 }
        case 5:
            f.merge(["dl_freq": \.freq, "dl_preset": \.preset, "dl_loss": \.loss, "dl_impedance": \.impedance,
                     "dl_drive": \.drive]) { $1 }
        default: break
        }
        return f
    }

    /// Each type's default per key when the dict lacks it.
    static let delayDefaults: [Int: [String: Double]] = [
        1: ["dl_mix": 0.5, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_feedback": 0.4, "dl_time": 60,
            "dl_steps": 16, "dl_taps": 5, "dl_decay": 0.75, "dl_filter": 6000],
        2: ["dl_mix": 0.5, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_feedback": 0.5, "dl_time": 200,
            "dl_chip": 0, "dl_drive": 1, "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0],
        3: ["dl_mix": 0.5, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_feedback": 0.4, "dl_bands": 3,
            "dl_base": 80, "dl_spread": 120, "dl_tilt": 0.85, "dl_filter": 5000],
        4: ["dl_mix": 0.5, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_feedback": 0.5, "dl_time": 200,
            "dl_shift": 0, "dl_grain": 60, "dl_filter": 12000],
        5: ["dl_mix": 0.5, "dl_sync": 0, "dl_div": 5, "dl_bpm": 120, "dl_freq": 440, "dl_preset": 1,
            "dl_loss": 0.93, "dl_impedance": 2, "dl_drive": 1],
    ]

    /// Byte equality of two C configs (the struct has no padding and is
    /// zeroed before it is filled).
    static func sameBytes(_ a: GDSPDelayParams, _ b: GDSPDelayParams) -> Bool {
        withUnsafeBytes(of: a) { x in withUnsafeBytes(of: b) { y in x.elementsEqual(y) } }
    }

    @Test("GDSPDelayParams holds the dict, defaults for missing keys, and TrackDelay publishes it",
          arguments: 1...5)
    func delayConfigRoundTrip(type: Int) {
        let fields = Self.delayFields(type)
        let dict = Self.delayParams(type) { $0.dlMix = 0.37; $0.dlFeedback = 0.61 }
        let p = GDSPDelayParams(type: type, params: dict)
        #expect(p.type == Int32(type) && p.hasParams == 1)
        for (key, path) in fields {
            if let v = dict[key] { #expect(p[keyPath: path] == v, "type \(type) \(key)") }
        }
        #expect(fields.keys.filter { dict[$0] != nil }.count >= 4, "type \(type): the UI dict fills the fields")
        let empty = GDSPDelayParams(type: type, params: [:])
        #expect(empty.hasParams == 1)
        for (key, path) in fields {
            #expect(empty[keyPath: path] == Self.delayDefaults[type]![key]!, "type \(type) default \(key)")
        }
        #expect(Set(fields.keys) == Set(Self.delayDefaults[type]!.keys))
        #expect(GDSPDelayParams(type: type, params: nil).hasParams == 0)

        // Through TrackDelay: the adopted slot's C struct is exactly that.
        let chain = TrackFXChain(sampleRate: F.sr)
        let d = chain.delays[2]
        d.configure(type: type, params: dict, sendOpen: true)
        d.adoptPending()
        let want = GDSPDelayParams(type: type, params: dict, bank: d.adoptedBankForTesting?.handle)
        #expect(Self.sameBytes(d.adoptedCParamsForTesting, want))
        #expect(d.adoptedParamsForTesting == dict && d.latestParamsForTesting == dict)
        #expect(d.adoptedTypeForTesting == type && d.type == type)
        #expect(d.adoptedUnitForTesting?.type == type)
        #expect(d.probe().type == Int32(type))
    }

    /// Lane `lane`'s delay schedule: type `lane % 5 + 1` (lane 5 Per-Band
    /// at 2 bands), mixed block sizes, a close / open of the send, a param
    /// change (Per-Band: a band change), LFO-style rows, a type switch and
    /// a clearTails.
    struct DelayStep {
        var frames: Int
        var config: (type: Int, params: [String: Double])?
        var send: Bool?
        var mod: [ModTarget: Double] = [:]
        var clearTails = false
    }

    static func delaySchedule(lane: Int) -> [DelayStep] {
        let type = lane % 5 + 1
        let first = delayParams(type) {
            $0.dlFeedback = type == 4 ? 0.8 : 0.6
            if lane == 5 { $0.dlBands = 2 }
        }
        var changed = first
        if type == 3 { changed["dl_bands"] = lane == 5 ? 4 : 2 } else { changed["dl_mix"] = 0.8 }
        let nextType = type % 5 + 1
        let sizes = [512, 64, 1, 300, 4096, 220, 512, 512]
        return (0..<60).map { b in
            var s = DelayStep(frames: sizes[b % sizes.count])
            switch b {
            case 0: s.config = (type, first)
            case 10: s.send = false
            case 18: s.send = true
            case 25: s.config = (type, changed)
            case 40: s.config = (nextType, delayParams(nextType))
            case 50: s.clearTails = true
            default: break
            }
            if (12..<35).contains(b) {
                let x = Double(b)
                s.mod = [.dlMix: 0.2 * sin(x * 0.5), .dlFeedback: -0.1 * cos(x * 0.3),
                         .dlTime: 0.1 * sin(x * 0.7), .dlBase: 0.1 * sin(x * 0.4), .dlFreq: 0.1 * cos(x * 0.6)]
            }
            return s
        }
    }

    /// Renders the delay schedules of lanes 0-5 through `chain` (filter
    /// and crush adopted first). `delays: false` configures no delay.
    /// One lane's render, with the schedule and input it actually used.
    struct LaneRender {
        var out: [Float]
        var log: ScheduleLog
        var input: (l: [Float], r: [Float])
    }

    static func renderDelays(_ chain: TrackFXChain, delays: Bool = true,
                             configureFirst: (() -> Void)? = nil) -> [LaneRender] {
        let voices = StreamingVoices(sampleRate: F.sr)
        defer { withExtendedLifetime(voices) {} }
        var outs: [LaneRender] = []
        for lane in 0..<Int(GDSP_MAX_TRACKS) {
            let steps = Self.delaySchedule(lane: lane)
            let input = F.input(frames: steps.reduce(0) { $0 + $1.frames }, seed: UInt64(lane + 0x51))
            let log = ScheduleLog()
            let controls = F.controls { $0.filterOn = true; $0.filterFreq = 4000; $0.crushOn = true; $0.crushBits = 12 }
            chain.adopt(lane: lane, controls)
            log.adopt(FixtureCanon.controls(controls))
            var out: [Float] = []
            var start = 0
            var sendOpen = true
            for s in steps {
                if let o = s.send { sendOpen = o }
                if delays, let c = s.config {
                    chain.delays[lane].configure(type: c.type, params: c.params, sendOpen: sendOpen)
                    log.adopt("type=\(c.type){" + FixtureCanon.params(c.params) + "};send=\(sendOpen)",
                              settings: c.params)
                } else if delays, s.send != nil {
                    chain.delays[lane].setSendOpen(sendOpen)
                    log.flag("send=\(sendOpen)")
                }
                if s.clearTails { chain.clearTails(); log.flag("clearTails") }
                log.block(frames: s.frames, mod: "step=5513;" + FixtureCanon.mod(s.mod))
                let table = F.table(s.mod)
                var l = Array(input.l[start..<(start + s.frames)]), r = Array(input.r[start..<(start + s.frames)])
                chain.process(lane: lane, left: &l, right: &r, count: s.frames, stepSamples: 5513,
                              modulation: table.fxRow(track: 0), voices: voices)
                withExtendedLifetime(table) {}
                out += l + r
                start += s.frames
            }
            outs.append(LaneRender(out: out, log: log, input: input))
        }
        return outs
    }

    @Test func referenceAndCppDelaysAgree() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let off = TrackFXChain(sampleRate: F.sr)
        let cr = Self.renderDelays(cpp)
        let c = cr.map(\.out)
        let dry = Self.renderDelays(off, delays: false).map(\.out)
        for lane in 0..<Int(GDSP_MAX_TRACKS) {
            #expect(c[lane].contains { $0 != 0 }, "lane \(lane) audible")
            Self.expectChainFixture("lane\(lane)", unit: "delay-lane", cpp: c[lane], log: cr[lane].log,
                                    input: cr[lane].input, notes: "lane \(lane): filter 4000 and crush 12 bits first",
                                    type: lane)
            var peak: Float = 0
            for i in c[lane].indices { peak = max(peak, abs(c[lane][i] - dry[lane][i])) }
            #expect(20 * log10(Double(peak)) > -40, "lane \(lane): the delay engaged")
            #expect(cpp.delayProbe(lane: lane).processedFrames > 0, "lane \(lane): C++ never ran")
            #expect(cpp.delays[lane].probe().type == Int32(Self.delaySchedule(lane: lane)[40].config!.type))
        }
    }

    /// Delays configured (lane 0: Per-Band with the send closed; lane 1:
    /// BBD by `updateType` alone) before rendering, the send opened at
    /// block 20.
    @Test func referenceBuiltFromLatestPublish() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let logs = [ScheduleLog(), ScheduleLog()]
        let perBand = Self.delayParams(3) { $0.dlBands = 4 }
        cpp.delays[0].configure(type: 3, params: perBand, sendOpen: false)
        cpp.delays[1].updateType(2, sampleRate: Const.sampleRate)
        logs[0].adopt("type=3{" + FixtureCanon.params(perBand) + "};send=false", settings: perBand)
        logs[1].adopt("updateType 2")
        let input = F.input(frames: 512 * 40, seed: 0x77)
        for lane in 0..<2 {
            let log = logs[lane]
            var out: [Float] = []
            for b in 0..<40 {
                if b == 20 { cpp.delays[lane].setSendOpen(true); log.flag("send=true") }
                out += Self.renderBlock(cpp, lane: lane, input, block: b, log: log)
            }
            Self.expectChainFixture("lane\(lane)", unit: "delay-lane", cpp: out, log: logs[lane],
                                    input: input,
                                    notes: "delays configured before reference mode", type: lane)
            #expect(input.l.prefix(512 * 30).map(\.bitPattern) != Array(out.prefix(512 * 30)).map(\.bitPattern))
        }
    }

    /// Reverbs configured before rendering (lane 0: FDN with params and
    /// the send closed; lane 1: Spring by `updateType` alone), then later
    /// publishes: params at block 10, a type switch on lane 1 at 15 (and
    /// its params at 25), the send flipped at 20, and on lane 0 the send
    /// closed and settled at 30 (quiescent, between blocks).
    @Test func referenceBuiltFromLatestPublishReverb() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let logs = [ScheduleLog(), ScheduleLog()]
        let fdn = Self.reverbParams(1) { $0.rvMix = 0.7 }
        cpp.reverbs[0].configure(type: 1, params: fdn, sendOpen: false)
        cpp.reverbs[1].updateType(2, sampleRate: Const.sampleRate)
        logs[0].adopt("type=1{" + FixtureCanon.params(fdn) + "};send=false", settings: fdn)
        logs[1].adopt("updateType 2")
        let input = F.input(frames: 512 * 40, seed: 0x7A)
        for lane in 0..<2 {
            let rv = cpp.reverbs[lane]
            let log = logs[lane]
            var out: [Float] = []
            for b in 0..<40 {
                if b == 10 {
                    let p = Self.reverbParams(lane == 0 ? 1 : 2) { $0.rvMix = 0.9; $0.rvDecay = 2.5 }
                    rv.updateParams(p)
                    log.adopt("params{" + FixtureCanon.params(p) + "}", settings: p)
                }
                if b == 15 && lane == 1 { rv.updateType(5, sampleRate: Const.sampleRate); log.adopt("updateType 5") }
                if b == 20 { rv.setSendOpen(lane == 0); log.flag("send=\(lane == 0)") }
                if b == 25 && lane == 1 {
                    let p = Self.reverbParams(5) { $0.rvMix = 0.8 }
                    rv.updateParams(p)
                    log.adopt("params{" + FixtureCanon.params(p) + "}", settings: p)
                }
                if b == 30 && lane == 0 {
                    rv.setSendOpen(false)
                    rv.settle()
                    log.flag("send=false,settle")
                }
                out += Self.renderBlock(cpp, lane: lane, input, block: b, log: log)
            }
            #expect(out.contains { $0 != 0 }, "lane \(lane) audible")
            Self.expectChainFixture("lane\(lane)", unit: "reverb-lane", cpp: out, log: logs[lane],
                                    input: input,
                                    notes: "reverbs configured before reference mode", type: lane)
            var dry: [Float] = []
            for b in 0..<40 {
                dry += Array(input.l[(b * 512)..<((b + 1) * 512)]) + Array(input.r[(b * 512)..<((b + 1) * 512)])
            }
            #expect(Self.bits(out) != Self.bits(dry), "lane \(lane): the reverb engaged")
            #expect(cpp.reverbProbe(lane: lane).processedFrames > 0, "lane \(lane): C++ never ran")
        }
        #expect(cpp.reverbs[1].probe().type == 5)
    }

    /// A send closed and settled before the first block: the lane starts
    /// dry and engages when the send reopens.
    @Test func referenceAfterSettledClosedSend() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let log = ScheduleLog()
        let diffusion = Self.reverbParams(3) { $0.rvMix = 0.8 }
        cpp.reverbs[2].configure(type: 3, params: diffusion, sendOpen: true)
        cpp.reverbs[2].setSendOpen(false)
        cpp.reverbs[2].settle()
        log.adopt("type=3{" + FixtureCanon.params(diffusion) + "};send=true", settings: diffusion)
        log.flag("send=false,settle")
        #expect(cpp.reverbs[2].sendGain == 0, "the gate settled closed")
        let input = F.input(frames: 512 * 30, seed: 0x5E)
        var out: [Float] = []
        for b in 0..<30 {
            if b == 15 { cpp.reverbs[2].setSendOpen(true); log.flag("send=true") }
            out += Self.renderBlock(cpp, lane: 2, input, block: b, log: log)
        }
        #expect(out.contains { $0 != 0 })
        Self.expectChainFixture("lane2", unit: "reverb-lane", cpp: out, log: log,
                                input: input,
                                notes: "a send settled closed before reference mode", type: 2)
        // The reopened send engaged the reverb.
        let dry15 = Array(input.l[(25 * 512)..<(26 * 512)]) + Array(input.r[(25 * 512)..<(26 * 512)])
        #expect(Self.bits(Array(out[(25 * 1024)..<(26 * 1024)])) != Self.bits(dry15), "the reverb engaged")
        #expect(cpp.reverbProbe(lane: 2).processedFrames > 0)
    }

    static func renderBlock(_ chain: TrackFXChain, lane: Int, _ input: (l: [Float], r: [Float]), block b: Int,
                            frames: Int = 512, log: ScheduleLog? = nil) -> [Float] {
        let range = (b * frames)..<((b + 1) * frames)
        log?.block(frames: frames, mod: ScheduleLog.silence(input.l[range], input.r[range]) + "step=5513")
        var l = Array(input.l[range])
        var r = Array(input.r[range])
        chain.process(lane: lane, left: &l, right: &r, count: frames, stepSamples: 5513,
                      modulation: nil, voices: nil)
        return l + r
    }

    @Test func unitFreedOnWriterSide() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let d = chain.delays[1]
        let input = F.input(frames: 512 * 10, seed: 0x99)
        d.configure(type: 1, params: Self.delayParams(1), sendOpen: true)
        _ = Self.renderBlock(chain, lane: 1, input, block: 0)
        weak let a = d.latestUnitForTesting
        #expect(a != nil && d.probe().type == 1)
        d.configure(type: 2, params: Self.delayParams(2), sendOpen: true)
        _ = Self.renderBlock(chain, lane: 1, input, block: 1)
        // The reader adopted B; A's slot is the reader's released middle,
        // still owned by the buffer: the reader side freed nothing.
        #expect(a != nil, "A freed by the block that adopted B")
        #expect(d.probe().type == 2 && d.adoptedUnitForTesting?.type == 2)
        // The writer's further publishes overwrite A's slot: freed there.
        var publishes = 0
        for mix in [0.3, 0.4, 0.5] where a != nil {
            d.updateParams(Self.delayParams(2) { $0.dlMix = mix })
            publishes += 1
        }
        #expect(a == nil, "A still alive after \(publishes) further publishes")
        #expect(publishes == 2)
        _ = Self.renderBlock(chain, lane: 1, input, block: 2)
        #expect(d.probe().type == 2)
    }

    /// bands 2 -> 4 -> 3 published between two `process` calls, then the
    /// rest of 70 blocks, through `TrackDelay`. `midTail`: the flurry lands
    /// after the input stops, so the borrowed bank holds a ringing tail.
    @Test("a band-count flurry keeps every borrowed bank alive", arguments: [false, true])
    func bandFlurryKeepsBankAlive(midTail: Bool) {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let lane = 3
        var input = F.input(frames: 512 * 70, seed: 0xBA)
        if midTail {
            for i in (512 * 20)..<input.l.count { input.l[i] = 0; input.r[i] = 0 }
        }
        let base = Self.delayParams(3) { $0.dlBands = 4; $0.dlFeedback = 0.8; $0.dlMix = 0.9 }
        let flurryAt = midTail ? 25 : 10
        var out: [Float] = []
        // Is the 2- / 4-band flurry bank alive at each checkpoint?
        var alive2: [Bool] = [], alive4: [Bool] = []
        weak var bank2: DelayBank?
        weak var bank4: DelayBank?
        let log = ScheduleLog()
        let d = cpp.delays[lane]
        func publish(_ p: [String: Double]) {
            d.updateParams(p)
            log.adopt("params{" + FixtureCanon.params(p) + "}", settings: p)
        }
        d.configure(type: 3, params: base, sendOpen: true)
        log.adopt("type=3{" + FixtureCanon.params(base) + "};send=true", settings: base)
        for b in 0..<70 {
            // Weak: the test must not keep the borrowed bank alive itself.
            weak var held: DelayBank?
            if b == flurryAt {
                held = d.adoptedBankForTesting
                #expect(held?.bands == 4, "the lane borrows the 4-band bank")
                var p = base
                p["dl_bands"] = 2
                publish(p)
                bank2 = d.latestBankForTesting
                p["dl_bands"] = 4
                publish(p)
                bank4 = d.latestBankForTesting
                #expect(bank2 != nil && bank4 != nil && bank4 !== held)
                alive2.append(bank2 != nil)
                p["dl_bands"] = 3
                publish(p)
                alive2.append(bank2 != nil)
                alive4.append(bank4 != nil)
                // The lane's adopted bank (front slot) is still owned.
                #expect(held != nil && d.adoptedBankForTesting === held)
                #expect(d.probe().bank == UnsafeRawPointer(held?.handle))
            }
            out += Self.renderBlock(cpp, lane: lane, input, block: b, log: log)
            if b == flurryAt {
                // Adopted the 3-band publish: unit, slot and C struct agree.
                let adopted = d.adoptedBankForTesting
                #expect(adopted?.bands == 3)
                #expect(d.probe().bank == UnsafeRawPointer(adopted?.handle))
                #expect(d.adoptedCParamsForTesting.bank == adopted?.handle)
                #expect(d.probe().bandCount == 3)
                alive4.append(bank4 != nil)
                var q = base
                q["dl_bands"] = 3
                q["dl_mix"] = 0.85
                publish(q)
                alive4.append(bank4 != nil)
                q["dl_mix"] = 0.9
                publish(q)
                #expect(d.latestBankForTesting === d.adoptedBankForTesting)
            }
        }
        // Freed only by the writer's later publishes, never by the reader.
        #expect(alive2 == [true, false], "2-band bank: alive until the third publish overwrites its slot")
        #expect(alive4 == [true, true, false], "4-band bank: alive until a later publish overwrites its slot")
        Self.expectChainFixture("midTail\(midTail)", unit: "delay-lane", cpp: out, log: log,
                                input: input,
                                notes: "a band-count flurry, lane 3", type: lane)
        #expect(cpp.delayProbe(lane: lane).processedFrames > 0)
        if midTail {
            // The input stops at block 20: the borrowed 4-band bank still
            // rings in the blocks right before the flurry at 25 (the new
            // bank starts empty).
            let tail = out[(2 * 512 * 23)..<(2 * 512 * 25)]
            #expect(tail.contains { abs($0) > 1e-3 }, "the borrowed bank holds a tail at the flurry")
        }
    }

    /// A nil-params slot (no params applied at adoption) still owns the
    /// bank its unit borrows, and adoption is full state: the unit borrows
    /// the adopted slot's bank even with `hasParams == 0`. Block 5: a flurry
    /// of nil-params slots never frees the borrowed bank under the lane.
    /// Block 15 (the skipped-publish ordering): a 2-band publish the reader
    /// never adopts on its own, then a nil-params slot carrying the 2-band
    /// bank, adopted; two later publishes free the 4-band bank on the
    /// writer's side, and the unit must not still point at it.
    @Test func nilParamsSlotsCarryTheBank() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let input = F.input(frames: 512 * 30, seed: 0x4B)
        let p = Self.delayParams(3) { $0.dlBands = 4; $0.dlFeedback = 0.8 }
        cpp.delays[0].configure(type: 3, params: p, sendOpen: true)
        let log = ScheduleLog()
        log.adopt("type=3{" + FixtureCanon.params(p) + "};send=true", settings: p)
        let d = cpp.delays[0]
        var c: [Float] = []
        weak var bank: DelayBank?
        weak var bank4: DelayBank?
        weak var bank2: DelayBank?
        var bank4Address: UnsafeRawPointer?
        for b in 0..<30 {
            if b == 5 {
                bank = d.adoptedBankForTesting
                #expect(bank?.bands == 4)
                for _ in 0..<4 { d.republishWithoutParamsForTesting(); log.adopt("republish without params") }
                #expect(d.latestBankForTesting === bank)
            }
            if b == 15 {
                bank4 = d.adoptedBankForTesting
                bank4Address = UnsafeRawPointer(bank4?.handle)
                #expect(bank4?.bands == 4 && bank4Address != nil)
                var two = p
                two["dl_bands"] = 2
                d.updateParams(two)
                log.adopt("params{" + FixtureCanon.params(two) + "}", settings: two)
                bank2 = d.latestBankForTesting
                #expect(bank2?.bands == 2)
                d.republishWithoutParamsForTesting()
                log.adopt("republish without params")
                #expect(d.latestBankForTesting === bank2)
            }
            c += Self.renderBlock(cpp, lane: 0, input, block: b, log: log)
            if b == 5 {
                #expect(d.adoptedCParamsForTesting.hasParams == 0)
                #expect(bank != nil, "the borrowed bank was freed")
                #expect(d.probe().bank == UnsafeRawPointer(bank?.handle))
            }
            if b == 15 {
                // The nil-params slot was adopted: the unit borrows its bank.
                #expect(d.adoptedCParamsForTesting.hasParams == 0)
                #expect(d.adoptedBankForTesting === bank2)
                #expect(d.probe().bank == UnsafeRawPointer(bank2?.handle))
                #expect(d.probe().bandCount == 2)
                #expect(bank4 != nil, "the 4-band bank was freed by the reader's side")
                // Two later publishes overwrite the 4-band slot: freed by
                // the writer, while the unit borrows the 2-band bank.
                for mix in [0.6, 0.7] {
                    var q = p
                    q["dl_bands"] = 2
                    q["dl_mix"] = mix
                    d.updateParams(q)
                    log.adopt("params{" + FixtureCanon.params(q) + "}", settings: q)
                }
                #expect(bank4 == nil, "the 4-band bank outlived its last slot")
                #expect(bank2 != nil)
                #expect(d.probe().bank != bank4Address, "the unit points at a freed bank")
                #expect(d.probe().bank == UnsafeRawPointer(bank2?.handle))
            }
        }
        #expect(d.probe().bank == UnsafeRawPointer(d.adoptedBankForTesting?.handle))
        Self.expectChainFixture("lane0", unit: "delay-lane", cpp: c, log: log,
                                input: input,
                                notes: "nil-params slots carry the bank", type: 0)
        #expect(input.l.prefix(512 * 20).map(\.bitPattern) != Array(c.prefix(512 * 20)).map(\.bitPattern))
        #expect(cpp.delayProbe(lane: 0).processedFrames > 0)
    }

    @Test func bankCarriedForward() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let d = chain.delays[4]
        d.configure(type: 3, params: Self.delayParams(3), sendOpen: true)
        #expect(d.latestBankForTesting == nil, "3 bands: the unit's own initial bank")
        d.updateParams(Self.delayParams(3) { $0.dlBands = 2 })
        let two = d.latestBankForTesting
        #expect(two?.bands == 2)
        for mix in [0.2, 0.3, 0.4, 0.6] {
            d.updateParams(Self.delayParams(3) { $0.dlBands = 2; $0.dlMix = mix })
            #expect(d.latestBankForTesting === two)
            #expect(d.latestParamsForTesting["dl_mix"] == mix)
        }
        // An unchanged dict publishes nothing.
        #if DEBUG
        let before = d.publishCountForTesting
        d.updateParams(Self.delayParams(3) { $0.dlBands = 2; $0.dlMix = 0.6 })
        #expect(d.publishCountForTesting == before)
        #endif
        d.adoptPending()
        #expect(d.adoptedBankForTesting === two)
        #expect(d.probe().bank == UnsafeRawPointer(two?.handle) && d.probe().bandCount == 2)
        // A type change drops the bank with the old unit.
        d.configure(type: 1, params: Self.delayParams(1), sendOpen: true)
        #expect(d.latestBankForTesting == nil)
    }

    @Test func delayResetAndLongestFollowTheSend() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let d = chain.delays[0]
        let p = Self.delayParams(2) { $0.dlTime = 333 }
        for open in [true, false] {
            d.configure(type: 2, params: p, sendOpen: open)
            d.adoptPending()
            #expect(d.sendTarget == (open ? 1 : 0), "open \(open)")
            if open { #expect(d.longestDelaySamples > 0, "open: the delay's longest line") }
        }
        #expect(d.longestDelaySamples == 0)
        d.reset()
        #expect(d.sendGain == 0)
    }

    @Test func cppDelayPathDoesNotAllocate() {
        let chain = TrackFXChain(sampleRate: F.sr)
        for lane in 0..<5 {
            chain.delays[lane].configure(type: lane + 1, params: Self.delayParams(lane + 1), sendOpen: true)
        }
        let table = F.table([.dlMix: 0.2, .dlTime: 0.1])
        let row = table.fxRow(track: 0)
        let input = F.input(frames: 512, seed: 4)
        var l = input.l, r = input.r
        var mallocs = 0, news = 0
        // Counted from the very first block (it adopts each lane's first
        // publish); then a publish per lane (UI side, not counted), adopted
        // inside the next counted blocks.
        for phase in 0..<2 {
            if phase == 1 {
                for lane in 0..<5 {
                    chain.delays[lane].updateParams(Self.delayParams(lane + 1) { $0.dlMix = 0.7 })
                }
            }
            gdsp_malloc_counter_begin()
            gdsp_alloc_counter_begin()
            for _ in 0..<(phase == 0 ? 1 : 40) {
                for lane in 0..<5 {
                    chain.process(lane: lane, left: &l, right: &r, count: 512, stepSamples: 400,
                                  modulation: row, voices: nil)
                }
            }
            news += Int(gdsp_alloc_counter_end())
            mallocs += Int(gdsp_malloc_counter_end())
        }
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
        #expect(chain.delayProbe(lane: 0).processedFrames > 0)
    }
}

// MARK: - Reverbs and pass 3 (FX to C++ item 3, Task 10)

extension TrackFXChainTests {
    static func reverbParams(_ type: Int, _ edit: (inout TrackFXUIState) -> Void = { _ in }) -> [String: Double] {
        ReverbRender.defaults(type: type, edit)
    }

    static func sameBytes(_ a: GDSPReverbParams, _ b: GDSPReverbParams) -> Bool {
        withUnsafeBytes(of: a) { x in withUnsafeBytes(of: b) { y in x.elementsEqual(y) } }
    }

    static func bits(_ a: [Float]) -> [UInt32] { a.map(\.bitPattern) }

    @Test("TrackReverb publishes GDSPReverbParams of the dict and its unit", arguments: 1...6)
    func reverbConfigRoundTrip(type: Int) {
        let chain = TrackFXChain(sampleRate: F.sr)
        let r = chain.reverbs[3]
        let dict = Self.reverbParams(type) { $0.rvMix = 0.42; $0.rvDecay = 1.7 }
        r.configure(type: type, params: dict, sendOpen: true)
        r.adoptPending()
        #expect(Self.sameBytes(r.adoptedCParamsForTesting, GDSPReverbParams(type: type, params: dict)))
        #expect(r.adoptedParamsForTesting == dict && r.latestParamsForTesting == dict)
        #expect(r.adoptedTypeForTesting == type && r.type == type)
        #expect(r.adoptedUnitForTesting?.type == type)
        #expect(r.probe().type == Int32(type))
        #expect(chain.reverbProbe(lane: 3).type == Int32(type))
        // Unchanged params publish nothing; new params keep the unit.
        let count = r.publishCountForTesting
        let unit = r.latestUnitForTesting
        r.configure(type: type, params: dict, sendOpen: true)
        #expect(r.publishCountForTesting == count)
        var changed = dict
        changed["rv_mix"] = 0.8
        r.updateParams(changed)
        #expect(r.publishCountForTesting == count + 1 && r.latestUnitForTesting === unit)
        r.adoptPending()
        #expect(Self.sameBytes(r.adoptedCParamsForTesting, GDSPReverbParams(type: type, params: changed)))
        // A type change at defaults applies nothing.
        r.updateType(type % 6 + 1, sampleRate: F.sr)
        #expect(r.latestUnitForTesting !== unit && r.latestUnitForTesting?.type == type % 6 + 1)
        r.adoptPending()
        #expect(r.adoptedCParamsForTesting.hasParams == 0)
        // Off: no unit.
        r.configure(type: 0, params: [:], sendOpen: true)
        #expect(r.latestUnitForTesting == nil)
    }

    struct ReverbStep {
        var frames: Int
        var config: (type: Int, params: [String: Double])?
        var send: Bool?
        var mod: [ModTarget: Double] = [:]
        var clearTails = false
    }

    /// Lane `lane`'s reverb schedule: type `lane + 1`, a close / open of
    /// the send, a params change, LFO rows, a type switch and a clearTails.
    static func reverbSchedule(lane: Int) -> [ReverbStep] {
        let type = lane + 1
        let first = reverbParams(type) { $0.rvMix = 0.6 }
        let changed = reverbParams(type) { $0.rvMix = 0.8; $0.rvDecay = 1.2 }
        let nextType = type % 6 + 1
        let sizes = [512, 64, 1, 300, 4096, 220, 512, 512]
        return (0..<60).map { b in
            var s = ReverbStep(frames: sizes[b % sizes.count])
            switch b {
            case 0: s.config = (type, first)
            case 10: s.send = false
            case 18: s.send = true
            case 25: s.config = (type, changed)
            case 40: s.config = (nextType, reverbParams(nextType))
            case 50: s.clearTails = true
            default: break
            }
            if (12..<35).contains(b) {
                let x = Double(b)
                s.mod = [.rvMix: 0.2 * sin(x * 0.5), .rvSize: 0.1 * cos(x * 0.3), .rvDecay: 0.05 * sin(x * 0.7),
                         .rvTension: 0.15 * sin(x * 0.4), .rvTone: 0.1 * cos(x * 0.6),
                         .rvDensity: 0.2 * cos(x * 0.5)]
            }
            return s
        }
    }

    /// Renders the reverb schedules of lanes 0-5 through `chain` with
    /// `process(lane:)` (filter, crush and a delay on even lanes first).
    /// `reverbs: false` configures no reverb.
    static func renderReverbs(_ chain: TrackFXChain, reverbs: Bool = true) -> [LaneRender] {
        let voices = StreamingVoices(sampleRate: F.sr)
        defer { withExtendedLifetime(voices) {} }
        var outs: [LaneRender] = []
        for lane in 0..<Int(GDSP_MAX_TRACKS) {
            let steps = Self.reverbSchedule(lane: lane)
            let input = F.input(frames: steps.reduce(0) { $0 + $1.frames }, seed: UInt64(lane + 0x71))
            let log = ScheduleLog()
            var fed: (l: [Float], r: [Float]) = ([], [])
            let controls = F.controls { $0.filterOn = true; $0.filterFreq = 5000; $0.crushOn = true; $0.crushBits = 12 }
            chain.adopt(lane: lane, controls)
            log.adopt(FixtureCanon.controls(controls))
            if lane % 2 == 0 {
                chain.delays[lane].configure(type: 1, params: Self.delayParams(1), sendOpen: true)
                log.adopt("delay type=1{" + FixtureCanon.params(Self.delayParams(1)) + "}")
            }
            var out: [Float] = []
            var start = 0
            var sendOpen = true
            for (b, s) in steps.enumerated() {
                if let o = s.send { sendOpen = o }
                if reverbs, let c = s.config {
                    chain.reverbs[lane].configure(type: c.type, params: c.params, sendOpen: sendOpen)
                    log.adopt("type=\(c.type){" + FixtureCanon.params(c.params) + "};send=\(sendOpen)",
                              settings: c.params)
                } else if reverbs, s.send != nil {
                    chain.reverbs[lane].setSendOpen(sendOpen)
                    log.flag("send=\(sendOpen)")
                }
                if s.clearTails { chain.clearTails(); log.flag("clearTails") }
                let table = F.table(s.mod)
                var l = Array(input.l[start..<(start + s.frames)]), r = Array(input.r[start..<(start + s.frames)])
                // Input stops 10 blocks before the switch so the tail rings alone.
                if (30..<40).contains(b) { l = l.map { _ in 0 }; r = r.map { _ in 0 } }
                fed.l += l
                fed.r += r
                log.block(frames: s.frames, mod: ScheduleLog.silence(l[...], r[...]) + "step=5513;" + FixtureCanon.mod(s.mod))
                chain.process(lane: lane, left: &l, right: &r, count: s.frames, stepSamples: 5513,
                              modulation: table.fxRow(track: 0), voices: voices)
                withExtendedLifetime(table) {}
                out += l + r
                start += s.frames
            }
            outs.append(LaneRender(out: out, log: log, input: fed))
        }
        return outs
    }

    @Test func referenceAndCppReverbsAgree() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let off = TrackFXChain(sampleRate: F.sr)
        let cr = Self.renderReverbs(cpp)
        let c = cr.map(\.out)
        let dry = Self.renderReverbs(off, reverbs: false).map(\.out)
        for lane in 0..<Int(GDSP_MAX_TRACKS) {
            #expect(c[lane].contains { $0 != 0 }, "lane \(lane) audible")
            Self.expectChainFixture("lane\(lane)", unit: "reverb-lane", cpp: c[lane], log: cr[lane].log,
                                    input: cr[lane].input, notes: "lane \(lane): filter, crush, a delay on even lanes; "
                                        + "input silent in blocks 30-39", type: lane)
            var peak: Float = 0
            for i in c[lane].indices { peak = max(peak, abs(c[lane][i] - dry[lane][i])) }
            #expect(20 * log10(Double(peak)) > -40, "lane \(lane): the reverb engaged")
            #expect(cpp.reverbProbe(lane: lane).processedFrames > 0, "lane \(lane): C++ never ran")
            #expect(cpp.reverbs[lane].probe().type == Int32((lane + 1) % 6 + 1))
        }
    }

    /// `process(lane:)` on a track lane runs the reverb after the delay
    /// (ruling 19), through both overloads.
    @Test func processLaneRunsReverb() {
        let input = F.input(frames: 512 * 30, seed: 0x5151)
        var outs: [[Float]] = []
        let log = ScheduleLog()
        for (reverb, pointers) in [(true, false), (true, true), (false, false)] {
            let chain = TrackFXChain(sampleRate: F.sr)
            let l0 = reverb && !pointers ? log : nil
            chain.delays[2].configure(type: 2, params: Self.delayParams(2), sendOpen: true)
            l0?.adopt("delay type=2{" + FixtureCanon.params(Self.delayParams(2)) + "}")
            if reverb {
                let plate = Self.reverbParams(5) { $0.rvMix = 0.7 }
                chain.reverbs[2].configure(type: 5, params: plate, sendOpen: true)
                l0?.adopt("reverb type=5{" + FixtureCanon.params(plate) + "}", settings: plate)
            }
            var out: [Float] = []
            for b in 0..<30 {
                l0?.block(frames: 512, mod: "step=5513")
                var l = Array(input.l[(b * 512)..<((b + 1) * 512)])
                var r = Array(input.r[(b * 512)..<((b + 1) * 512)])
                if pointers {
                    l.withUnsafeMutableBufferPointer { lp in
                        r.withUnsafeMutableBufferPointer { rp in
                            chain.process(lane: 2, leftPointer: lp.baseAddress!, rightPointer: rp.baseAddress!, count: 512,
                                          stepSamples: 5513, modulation: nil, voices: nil)
                        }
                    }
                } else {
                    chain.process(lane: 2, left: &l, right: &r, count: 512, stepSamples: 5513,
                                  modulation: nil, voices: nil)
                }
                out += l + r
            }
            if reverb { #expect(chain.reverbProbe(lane: 2).processedFrames == 512 * 30) }
            outs.append(out)
        }
        #expect(outs[0].contains { $0 != 0 })
        #expect(Self.bits(outs[0]) == Self.bits(outs[1]), "the pointer overload")
        Self.expectChainFixture("lane2", unit: "reverb-lane", cpp: outs[0], log: log,
                                input: input,
                                notes: "process(lane:) runs the reverb after the delay", type: 2)
        var peak: Float = 0
        for i in outs[0].indices { peak = max(peak, abs(outs[0][i] - outs[2][i])) }
        #expect(20 * log10(Double(peak)) > -40, "the reverb engaged")
    }

    struct Pass3Render {
        var masterL: [Float] = []
        var masterR: [Float] = []
        var lanes: [[Float]] = Array(repeating: [], count: 6)
        var peaks: [Float] = []
        /// The schedule and the per-lane input the render actually used.
        var log = ScheduleLog()
        var fed: [(l: [Float], r: [Float])] = Array(repeating: ([], []), count: 6)
    }

    /// Six lanes with FX, delays and reverbs (`reverbs: false`: none)
    /// through `processTracks` over a `TrackBuffers`, 60 blocks.
    static func renderPass3(_ chain: TrackFXChain, reverbs: Bool = true, sumMask: [Bool]?,
                            trackCount: Int = 6) -> Pass3Render {
        let buffers = TrackBuffers(tracks: 6, capacity: Int(GDSP_MAX_FRAMES))
        let meter = MeterState()
        let voices = StreamingVoices(sampleRate: F.sr)
        defer { withExtendedLifetime(voices) {} }
        let master = TrackBuffers(tracks: 1, capacity: Int(GDSP_MAX_FRAMES))
        let sizes = [512, 300, 1, 4096, 64, 512]
        let total = (0..<60).reduce(0) { $0 + sizes[$1 % sizes.count] }
        let inputs = (0..<6).map { F.input(frames: total, seed: 0x3300 + UInt64($0)) }
        var out = Pass3Render()
        let log = out.log
        log.adopt("tracks=\(trackCount);mask=\(sumMask.map { "\($0)" } ?? "nil")")
        for t in 0..<6 {
            let controls = F.controls { $0.filterOn = t % 2 == 0; $0.filterFreq = 3000 + Float(t) * 200
                $0.crushOn = t == 3; $0.crushBits = 8; $0.stutterOn = t == 1; $0.stutterLen = 2 }
            chain.adopt(lane: t, controls)
            log.adopt("lane \(t) " + FixtureCanon.controls(controls))
            if t % 3 != 2 {
                chain.delays[t].configure(type: t % 5 + 1, params: Self.delayParams(t % 5 + 1), sendOpen: true)
                log.adopt("lane \(t) delay type=\(t % 5 + 1){" + FixtureCanon.params(Self.delayParams(t % 5 + 1)) + "}")
            }
            if reverbs {
                chain.reverbs[t].configure(type: t + 1, params: Self.reverbParams(t + 1), sendOpen: true)
                log.adopt("lane \(t) reverb type=\(t + 1){" + FixtureCanon.params(Self.reverbParams(t + 1)) + "}")
            }
        }
        var start = 0
        for b in 0..<60 {
            let n = sizes[b % sizes.count]
            if reverbs, b == 20 { chain.reverbs[1].setSendOpen(false); log.flag("lane 1 send=false") }
            if reverbs, b == 30 {
                chain.reverbs[1].setSendOpen(true)
                chain.reverbs[4].configure(type: 6, params: Self.reverbParams(6), sendOpen: true)
                log.flag("lane 1 send=true")
                log.adopt("lane 4 reverb type=6{" + FixtureCanon.params(Self.reverbParams(6)) + "}")
            }
            let table = ModOffsetTable(trackCount: 6)
            var rows: [String] = []
            var silent = true
            for t in 0..<6 {
                let x = Double(b) * 0.37 + Double(t)
                let mods: [ModTarget: Double] = [.rvMix: 0.2 * sin(x), .rvSize: 0.1 * cos(x),
                                                 .rvTone: 0.1 * sin(0.7 * x), .dlMix: 0.1 * cos(x)]
                for (target, v) in mods { table.set(v, track: t, target: target) }
                rows.append(FixtureCanon.mod(mods))
                // Inputs after block 45 are silent: the tails ring alone.
                for i in 0..<n {
                    buffers.left(t)[i] = b < 45 ? inputs[t].l[start + i] : 0
                    buffers.right(t)[i] = b < 45 ? inputs[t].r[start + i] : 0
                }
                let fedL = Array(UnsafeBufferPointer(start: buffers.left(t).baseAddress, count: n))
                let fedR = Array(UnsafeBufferPointer(start: buffers.right(t).baseAddress, count: n))
                out.fed[t].l += fedL
                out.fed[t].r += fedR
                if ScheduleLog.silence(fedL[...], fedR[...]).isEmpty { silent = false }
            }
            log.block(frames: n, mod: (silent ? "silence;" : "") + "step=5513;" + rows.joined(separator: "|"))
            chain.processTracks(buffers, trackCount: trackCount, master: master,
                                frames: n, stepSamples: 5513, modTable: table, voices: voices,
                                sumMask: sumMask, meter: meter)
            withExtendedLifetime(table) {}
            let m = master.copy(track: 0, frames: n)
            out.masterL += m.l
            out.masterR += m.r
            for t in 0..<6 {
                let c = buffers.copy(track: t, frames: n)
                out.lanes[t] += c.l + c.r
                out.peaks.append(meter.readPeak(index: t))
            }
            start += n
        }
        return out
    }

    @Test("processTracks: the master sum, peaks and lanes match their fixtures", arguments: [0, 1, 2, 3])
    func processTracksReferenceAgrees(maskCase: Int) {
        let masks: [[Bool]?] = [nil, [true, false, true, false, true, true], [true, false, true],
                                [true, true, false, true, true, false]]
        let mask = masks[maskCase]
        let trackCount = maskCase == 2 ? 4 : 6
        let cpp = TrackFXChain(sampleRate: F.sr)
        let off = TrackFXChain(sampleRate: F.sr)
        let c = Self.renderPass3(cpp, sumMask: mask, trackCount: trackCount)
        let d = Self.renderPass3(off, reverbs: false, sumMask: mask, trackCount: trackCount)
        #expect(c.masterL.contains { $0 != 0 })
        #expect(Self.bits(c.masterL) != Self.bits(d.masterL), "reverbs change the mix")
        do {
            let input = (l: c.fed.flatMap(\.l), r: c.fed.flatMap(\.r))
            let frames = c.log.frames
            let sched = c.log.schedule
            // Ruling 37: the master sum and the meter peaks are captured; each
            // lane is kept as its exact hash only.
            var lanes: [(name: String, samples: [Float])] = []
            for t in 0..<trackCount {
                let lc = F.deinterleave(c.lanes[t], frames: frames)
                lanes += [("lane\(t).l", lc.l), ("lane\(t).r", lc.r)]
            }
            Fixture.expect("trackfx", F.fixtureKey(#function, "mask\(maskCase)"), l: c.masterL, r: c.masterR,
                           made: sched.made(unit: "pass3", type: nil, sampleRate: F.sr, input: input,
                                            notes: "six lanes, mask case \(maskCase), track count \(trackCount)"),
                           extra: [("peaks", c.peaks)], hashOnly: lanes)
        }
        for t in 0..<trackCount {
            #expect(cpp.reverbProbe(lane: t).processedFrames > 0, "lane \(t): C++ never ran")
        }
        // Masked lanes keep their tail out of the master: the master equals
        // the sum of the unmasked lanes.
        if let mask {
            let n = c.masterL.count
            var sumL = [Float](repeating: 0, count: n)
            var start = 0
            let sizes = [512, 300, 1, 4096, 64, 512]
            for b in 0..<60 {
                let k = sizes[b % sizes.count]
                for t in 0..<trackCount where t >= mask.count || mask[t] {
                    // lanes are stored as l + r per block
                    let laneStart = 2 * start
                    for i in 0..<k { sumL[start + i] = c.lanes[t][laneStart + i] + sumL[start + i] }
                }
                start += k
            }
            #expect(Self.bits(sumL) == Self.bits(c.masterL), "master is the unmasked sum")
        }
    }

    @Test func unitFreedOnWriterSideReverb() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let rv = chain.reverbs[1]
        let input = F.input(frames: 512 * 10, seed: 0x98)
        rv.configure(type: 4, params: Self.reverbParams(4), sendOpen: true)
        _ = Self.renderBlock(chain, lane: 1, input, block: 0)
        weak let a = rv.latestUnitForTesting
        #expect(a != nil && rv.probe().type == 4)
        rv.configure(type: 6, params: Self.reverbParams(6), sendOpen: true)
        _ = Self.renderBlock(chain, lane: 1, input, block: 1)
        #expect(a != nil, "Granular freed by the block that adopted Modal")
        #expect(rv.probe().type == 6 && rv.adoptedUnitForTesting?.type == 6)
        var publishes = 0
        for mix in [0.31, 0.41, 0.51] where a != nil {
            rv.updateParams(Self.reverbParams(6) { $0.rvMix = mix })
            publishes += 1
        }
        #expect(a == nil, "Granular still alive after \(publishes) further publishes")
        #expect(publishes == 2)
        _ = Self.renderBlock(chain, lane: 1, input, block: 2)
        #expect(rv.probe().type == 6)
    }

    @Test func trackBuffersStable() {
        let b = TrackBuffers(tracks: 6, capacity: Int(GDSP_MAX_FRAMES))
        #expect(b.tracks == 6 && b.capacity == Int(GDSP_MAX_FRAMES))
        for t in 0..<6 {
            #expect(b.leftTable[t] == b.left(t).baseAddress && b.rightTable[t] == b.right(t).baseAddress)
            #expect(b.left(t).count == b.capacity && b.right(t).count == b.capacity)
            #expect(b.left(t).allSatisfy { $0 == 0 } && b.right(t).allSatisfy { $0 == 0 })
        }
        // Lanes do not overlap.
        for t in 0..<6 { b.left(t)[b.capacity - 1] = Float(t + 1); b.right(t)[0] = Float(-t - 1) }
        for t in 0..<6 {
            #expect(b.left(t)[b.capacity - 1] == Float(t + 1) && b.right(t)[0] == Float(-t - 1))
            #expect(b.left(t)[0] == 0)
        }
        let c = b.copy(track: 2, frames: 3)
        #expect(c.l == [0, 0, 0] && c.r == [-3, 0, 0])
    }

    @Test func processTracksClamps() {
        let chain = TrackFXChain(sampleRate: F.sr)
        for t in 0..<6 { chain.reverbs[t].configure(type: 1, params: Self.reverbParams(1), sendOpen: true) }
        let buffers = TrackBuffers(tracks: 2, capacity: 256)
        for t in 0..<2 { for i in 0..<256 { buffers.left(t)[i] = 0.5; buffers.right(t)[i] = -0.5 } }
        let meter = MeterState()
        for i in 2..<6 { meter.writePeak(index: i, value: 7) }
        let table = ModOffsetTable(trackCount: 6)
        for (frames, masterLen) in [(1000, 300), (1000, 100)] {
            // A second, spare master lane right after lane 0's left and
            // right lanes: a write past `masterLen` (the master clamp
            // dropped) lands there.
            let master = TrackBuffers(tracks: 2, capacity: masterLen)
            for t in 0..<2 {
                master.left(t).update(repeating: 9)
                master.right(t).update(repeating: 9)
            }
            chain.processTracks(buffers, trackCount: 6, master: master, frames: frames,
                                stepSamples: 5513, modTable: table, voices: nil, sumMask: nil, meter: meter)
            let n = min(256, masterLen)
            let masterL = master.left(0), masterR = master.right(0)
            #expect(masterL.prefix(n).contains { $0 != 9 }, "master written")
            #expect(masterL.dropFirst(n).allSatisfy { $0 == 9 }, "only the clamped range")
            #expect(masterR.dropFirst(n).allSatisfy { $0 == 9 })
            #expect(master.left(1).allSatisfy { $0 == 9 } && master.right(1).allSatisfy { $0 == 9 },
                    "master \(masterLen): a write past the master capacity")
            for i in 2..<6 { #expect(meter.readPeak(index: i) == 7, "meter \(i) untouched") }
            #expect(meter.readPeak(index: 0) > 0)
        }
        withExtendedLifetime(table) {}
    }

    @Test func processTracksDoesNotAllocate() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let buffers = TrackBuffers(tracks: 6, capacity: Int(GDSP_MAX_FRAMES))
        let meter = MeterState()
        let table = ModOffsetTable(trackCount: 6)
        table.set(0.1, track: 0, target: .rvMix)
        let master = TrackBuffers(tracks: 1, capacity: Int(GDSP_MAX_FRAMES))
        let mask = [true, false, true, true, true, true]
        let input = F.input(frames: 512, seed: 9)
        var mallocs = 0, news = 0
        for phase in 0..<2 {
            for t in 0..<6 {
                if phase == 0 {
                    chain.reverbs[t].configure(type: t + 1, params: Self.reverbParams(t + 1), sendOpen: true)
                } else {
                    chain.reverbs[t].updateParams(Self.reverbParams(t + 1) { $0.rvMix = 0.7 })
                }
            }
            gdsp_malloc_counter_begin()
            gdsp_alloc_counter_begin()
            for b in 0..<(phase == 0 ? 1 : 40) {
                for t in 0..<6 {
                    let l = buffers.left(t), r = buffers.right(t)
                    for i in 0..<512 { l[i] = input.l[i]; r[i] = input.r[i] }
                }
                chain.processTracks(buffers, trackCount: 6, master: master, frames: 512,
                                    stepSamples: 5513, modTable: table, voices: nil,
                                    sumMask: b % 2 == 0 ? mask : nil, meter: meter)
            }
            news += Int(gdsp_alloc_counter_end())
            mallocs += Int(gdsp_malloc_counter_end())
        }
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs)")
        #expect(news == 0, "operator new counter \(news)")
        #expect(chain.reverbProbe(lane: 5).processedFrames > 0)
    }
}
