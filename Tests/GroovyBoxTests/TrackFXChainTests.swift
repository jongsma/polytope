import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// `TrackFXChain` (FX to C++ item 1, Task 5): the Swift wrapper over the C++
/// lanes, with the Swift `FXProcessor` reachable per instance through
/// `referenceMode`.
@Suite("Track FX chain")
struct TrackFXChainTests {
    typealias F = TrackFXFidelity

    /// Every field away from its default (and every Bool on).
    static let busy = FXControls(
        filterOn: true, filterType: 2, filterFreq: 3456, filterRes: 7.5, filterDrive: 0.4,
        filterModel: 1, filterSlope: 1, filterBass: 0.25, filterVoice: 1,
        crushOn: true, crushRate: 5, crushBits: 7, stutterOn: true, stutterLen: 3)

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

    /// The master lane ignores a modulation row (pass 4 has none), on both
    /// the C++ and the reference path; a track lane with the same row moves.
    @Test func masterLaneIgnoresModulation() {
        let master = TrackFXChain.masterLane
        let table = F.table([.filterFreq: 0.4, .filterRes: 0.3, .crushBits: -0.5,
                             .crushRate: 0.4, .stutterLen: 0.5])
        let row = table.fxRow(track: 0)
        let input = F.input(frames: 512 * 12, seed: 0x3A57)
        let voices = StreamingVoices(sampleRate: F.sr)
        var outputs: [[Float]] = []
        for reference in [false, true] {
            for lane in [master, 1] {
                var outs: [[Float]] = []
                for useRow in [true, false] {
                    let chain = TrackFXChain(sampleRate: F.sr)
                    chain.referenceMode = reference
                    chain.adopt(lane: lane, Self.busy)
                    var out: [Float] = []
                    for b in 0..<12 {
                        var l = Array(input.l[(b * 512)..<((b + 1) * 512)])
                        var r = Array(input.r[(b * 512)..<((b + 1) * 512)])
                        chain.process(lane: lane, left: &l, right: &r, count: 512, stepSamples: 300,
                                      modulation: useRow ? row : nil, voices: voices)
                        out += l + r
                    }
                    outs.append(out)
                }
                let label = "reference \(reference) lane \(lane)"
                #expect(outs[0].contains { $0 != 0 }, "\(label) audible")
                if lane == master {
                    #expect(outs[0].map(\.bitPattern) == outs[1].map(\.bitPattern), "\(label)")
                    outputs.append(outs[0])
                } else {
                    // Not vacuous: the row does move a track lane.
                    #expect(outs[0].map(\.bitPattern) != outs[1].map(\.bitPattern), "\(label)")
                }
            }
        }
        // Both paths agree on the master lane.
        #expect(outputs.count == 2 && outputs[0].map(\.bitPattern) == outputs[1].map(\.bitPattern))
        withExtendedLifetime(table) {}
        withExtendedLifetime(voices) {}
    }

    @Test func badLaneProbeReportsDefaults() {
        let chain = TrackFXChain(sampleRate: F.sr)
        let fresh = FXAudioSnapshot(FXState())
        for lane in [-1, TrackFXChain.laneCount, Int.max] {
            #expect(chain.probe(lane: lane) == fresh)
            #expect(chain.cppProbe(lane: lane) == fresh)
            #expect(chain.controls(lane: lane) == FXState().controls)
        }
        chain.referenceMode = true
        #expect(chain.probe(lane: -1) == fresh)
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
        let ref = TrackFXChain(sampleRate: F.sr)
        ref.referenceMode = true
        #expect(ref.referenceMode && !cpp.referenceMode)
        let voices = StreamingVoices(sampleRate: F.sr)
        for lane in 0..<TrackFXChain.laneCount {
            let steps = Self.schedule(lane: lane)
            let input = F.input(frames: steps.reduce(0) { $0 + $1.frames }, seed: UInt64(lane + 11))
            var outC: [Float] = [], outR: [Float] = []
            var start = 0
            for (b, s) in steps.enumerated() {
                if let c = s.controls {
                    cpp.adopt(lane: lane, c)
                    ref.adopt(lane: lane, c)
                }
                if s.clearTails {
                    cpp.clearTails()
                    ref.clearTails()
                }
                let table = F.table(s.mod)
                let row = lane == TrackFXChain.masterLane ? nil : table.fxRow(track: 0)
                var lc = Array(input.l[start..<(start + s.frames)]), rc = Array(input.r[start..<(start + s.frames)])
                var lr = lc, rr = rc
                cpp.process(lane: lane, left: &lc, right: &rc, count: s.frames, stepSamples: 300,
                            modulation: row, voices: voices)
                ref.process(lane: lane, left: &lr, right: &rr, count: s.frames, stepSamples: 300,
                            modulation: row, voices: voices)
                withExtendedLifetime(table) {}
                outC += lc + rc
                outR += lr + rr
                #expect(cpp.probe(lane: lane) == ref.probe(lane: lane), "lane \(lane) block \(b)")
                start += s.frames
            }
            #expect(outC.map(\.bitPattern) == outR.map(\.bitPattern), "lane \(lane) output")
            #expect(outC.contains { $0 != 0 }, "lane \(lane) audible")
            // Not vacuous: the reference side ran the Swift FX, the C++ side moved.
            let refCpp = ref.cppProbe(lane: lane)
            #expect(refCpp.crushCounter == 0 && refCpp.stutterCaptureCount == 0)
            #expect(cpp.cppProbe(lane: lane) == cpp.probe(lane: lane))
            #expect(input.l.prefix(1000).map(\.bitPattern) != Array(outC.prefix(1000)).map(\.bitPattern))
        }
        withExtendedLifetime(voices) {}
    }

    @Test func referenceModeOffDropsTheSwiftStates() {
        let chain = TrackFXChain(sampleRate: F.sr)
        chain.adopt(lane: 2, Self.busy)
        chain.referenceMode = true
        #expect(chain.probe(lane: 2).controls == Self.busy)
        chain.referenceMode = false
        #expect(chain.probe(lane: 2) == chain.cppProbe(lane: 2))
    }

    @Test func borrowedBankOutlivesNothing() {
        var chain: TrackFXChain? = TrackFXChain(sampleRate: F.sr)
        let bank = chain!.filterBank
        weak var weakChain = chain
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

    /// Each type's Swift `?? default` per key (the `updateParams` of each
    /// `DelayEffect`).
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
    static func renderDelays(_ chain: TrackFXChain, delays: Bool = true,
                             configureFirst: (() -> Void)? = nil) -> [[Float]] {
        let voices = StreamingVoices(sampleRate: F.sr)
        defer { withExtendedLifetime(voices) {} }
        var outs: [[Float]] = []
        for lane in 0..<Int(GDSP_MAX_TRACKS) {
            let steps = Self.delaySchedule(lane: lane)
            let input = F.input(frames: steps.reduce(0) { $0 + $1.frames }, seed: UInt64(lane + 0x51))
            chain.adopt(lane: lane, F.controls { $0.filterOn = true; $0.filterFreq = 4000; $0.crushOn = true
                $0.crushBits = 12 })
            var out: [Float] = []
            var start = 0
            var sendOpen = true
            for s in steps {
                if let o = s.send { sendOpen = o }
                if delays, let c = s.config {
                    chain.delays[lane].configure(type: c.type, params: c.params, sendOpen: sendOpen)
                } else if delays, s.send != nil {
                    chain.delays[lane].setSendOpen(sendOpen)
                }
                if s.clearTails { chain.clearTails() }
                let table = F.table(s.mod)
                var l = Array(input.l[start..<(start + s.frames)]), r = Array(input.r[start..<(start + s.frames)])
                chain.process(lane: lane, left: &l, right: &r, count: s.frames, stepSamples: 5513,
                              modulation: table.fxRow(track: 0), voices: voices)
                withExtendedLifetime(table) {}
                out += l + r
                start += s.frames
            }
            outs.append(out)
        }
        return outs
    }

    @Test func referenceAndCppDelaysAgree() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let ref = TrackFXChain(sampleRate: F.sr)
        ref.referenceMode = true
        let off = TrackFXChain(sampleRate: F.sr)
        let c = Self.renderDelays(cpp)
        let r = Self.renderDelays(ref)
        let dry = Self.renderDelays(off, delays: false)
        for lane in 0..<Int(GDSP_MAX_TRACKS) {
            #expect(c[lane].contains { $0 != 0 }, "lane \(lane) audible")
            #expect(c[lane].map(\.bitPattern) == r[lane].map(\.bitPattern), "lane \(lane): C++ and reference differ")
            var peak: Float = 0
            for i in c[lane].indices { peak = max(peak, abs(c[lane][i] - dry[lane][i])) }
            #expect(20 * log10(Double(peak)) > -40, "lane \(lane): the delay engaged")
            // Not vacuous: the reference chain's C++ stage never ran.
            #expect(ref.delayProbe(lane: lane).processedFrames == 0, "lane \(lane): reference ran C++")
            #expect(cpp.delayProbe(lane: lane).processedFrames > 0, "lane \(lane): C++ never ran")
            #expect(cpp.delays[lane].probe().type == Int32(Self.delaySchedule(lane: lane)[40].config!.type))
        }
    }

    /// Reference mode turned on after the delays were configured builds
    /// each reference from the latest publish and send target.
    @Test func referenceBuiltFromLatestPublish() {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let ref = TrackFXChain(sampleRate: F.sr)
        for chain in [cpp, ref] {
            chain.delays[0].configure(type: 3, params: Self.delayParams(3) { $0.dlBands = 4 }, sendOpen: false)
            chain.delays[1].updateType(2, sampleRate: Const.sampleRate)
        }
        ref.referenceMode = true
        #expect(ref.delays[0].reference?.type == 3 && ref.delays[0].reference?.sendTarget == 0)
        #expect(ref.delays[1].reference?.type == 2 && ref.delays[1].reference?.sendTarget == 1)
        let input = F.input(frames: 512 * 40, seed: 0x77)
        for lane in 0..<2 {
            var outs: [[Float]] = []
            for chain in [cpp, ref] {
                var out: [Float] = []
                for b in 0..<40 {
                    if b == 20 { chain.delays[lane].setSendOpen(true) }
                    var l = Array(input.l[(b * 512)..<((b + 1) * 512)])
                    var r = Array(input.r[(b * 512)..<((b + 1) * 512)])
                    chain.process(lane: lane, left: &l, right: &r, count: 512, stepSamples: 5513,
                                  modulation: nil, voices: nil)
                    out += l + r
                }
                outs.append(out)
            }
            #expect(outs[0].map(\.bitPattern) == outs[1].map(\.bitPattern), "lane \(lane)")
            #expect(input.l.prefix(512 * 30).map(\.bitPattern) != Array(outs[0].prefix(512 * 30)).map(\.bitPattern))
        }
        ref.referenceMode = false
        #expect(ref.delays[0].reference == nil)
    }

    static func renderBlock(_ chain: TrackFXChain, lane: Int, _ input: (l: [Float], r: [Float]), block b: Int,
                            frames: Int = 512) -> [Float] {
        var l = Array(input.l[(b * frames)..<((b + 1) * frames)])
        var r = Array(input.r[(b * frames)..<((b + 1) * frames)])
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
        weak var a = d.latestUnitForTesting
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
    /// rest of 70 blocks, through `TrackDelay` and a reference-mode twin
    /// (same publishes). `midTail`: the flurry lands after the input stops,
    /// so the borrowed bank holds a ringing tail.
    @Test("a band-count flurry keeps every borrowed bank alive", arguments: [false, true])
    func bandFlurryKeepsBankAlive(midTail: Bool) {
        let cpp = TrackFXChain(sampleRate: F.sr)
        let ref = TrackFXChain(sampleRate: F.sr)
        ref.referenceMode = true
        let lane = 3
        var input = F.input(frames: 512 * 70, seed: 0xBA)
        if midTail {
            for i in (512 * 20)..<input.l.count { input.l[i] = 0; input.r[i] = 0 }
        }
        let base = Self.delayParams(3) { $0.dlBands = 4; $0.dlFeedback = 0.8; $0.dlMix = 0.9 }
        let flurryAt = midTail ? 25 : 10
        var outs: [[Float]] = [[], []]
        // C++ side: is the 2- / 4-band flurry bank alive at each checkpoint?
        var alive2: [Bool] = [], alive4: [Bool] = []
        weak var bank2: DelayBank?
        weak var bank4: DelayBank?
        for (side, chain) in [cpp, ref].enumerated() {
            let d = chain.delays[lane]
            let checks = side == 0
            d.configure(type: 3, params: base, sendOpen: true)
            for b in 0..<70 {
                // Weak: the test must not keep the borrowed bank alive itself.
                weak var held: DelayBank?
                if b == flurryAt {
                    held = d.adoptedBankForTesting
                    if checks { #expect(held?.bands == 4, "the lane borrows the 4-band bank") }
                    var p = base
                    p["dl_bands"] = 2
                    d.updateParams(p)
                    if checks { bank2 = d.latestBankForTesting }
                    p["dl_bands"] = 4
                    d.updateParams(p)
                    if checks {
                        bank4 = d.latestBankForTesting
                        #expect(bank2 != nil && bank4 != nil && bank4 !== held)
                        alive2.append(bank2 != nil)
                    }
                    p["dl_bands"] = 3
                    d.updateParams(p)
                    if checks {
                        alive2.append(bank2 != nil)
                        alive4.append(bank4 != nil)
                        // The lane's adopted bank (front slot) is still owned.
                        #expect(held != nil && d.adoptedBankForTesting === held)
                        #expect(d.probe().bank == UnsafeRawPointer(held?.handle))
                    }
                }
                outs[side] += Self.renderBlock(chain, lane: lane, input, block: b)
                if b == flurryAt {
                    if checks {
                        // Adopted the 3-band publish: unit, slot and C struct agree.
                        let adopted = d.adoptedBankForTesting
                        #expect(adopted?.bands == 3)
                        #expect(d.probe().bank == UnsafeRawPointer(adopted?.handle))
                        #expect(d.adoptedCParamsForTesting.bank == adopted?.handle)
                        #expect(d.probe().bandCount == 3)
                        alive4.append(bank4 != nil)
                    }
                    var q = base
                    q["dl_bands"] = 3
                    q["dl_mix"] = 0.85
                    d.updateParams(q)
                    if checks { alive4.append(bank4 != nil) }
                    q["dl_mix"] = 0.9
                    d.updateParams(q)
                    if checks { #expect(d.latestBankForTesting === d.adoptedBankForTesting) }
                }
            }
        }
        // Freed only by the writer's later publishes, never by the reader.
        #expect(alive2 == [true, false], "2-band bank: alive until the third publish overwrites its slot")
        #expect(alive4 == [true, true, false], "4-band bank: alive until a later publish overwrites its slot")
        #expect(outs[0].map(\.bitPattern) == outs[1].map(\.bitPattern), "C++ and reference twin differ")
        #expect(cpp.delayProbe(lane: lane).processedFrames > 0 && ref.delayProbe(lane: lane).processedFrames == 0)
        if midTail {
            // The input stops at block 20: the borrowed 4-band bank still
            // rings in the blocks right before the flurry at 25 (the new
            // bank starts empty, as Swift's fresh PerBandBank does).
            let tail = outs[0][(2 * 512 * 23)..<(2 * 512 * 25)]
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
        let ref = TrackFXChain(sampleRate: F.sr)
        ref.referenceMode = true
        let input = F.input(frames: 512 * 30, seed: 0x4B)
        let p = Self.delayParams(3) { $0.dlBands = 4; $0.dlFeedback = 0.8 }
        cpp.delays[0].configure(type: 3, params: p, sendOpen: true)
        ref.delays[0].configure(type: 3, params: p, sendOpen: true)
        let d = cpp.delays[0]
        var c: [Float] = [], r: [Float] = []
        weak var bank: DelayBank?
        weak var bank4: DelayBank?
        weak var bank2: DelayBank?
        var bank4Address: UnsafeRawPointer?
        for b in 0..<30 {
            if b == 5 {
                bank = d.adoptedBankForTesting
                #expect(bank?.bands == 4)
                for _ in 0..<4 { d.republishWithoutParamsForTesting() }
                #expect(d.latestBankForTesting === bank)
            }
            if b == 15 {
                bank4 = d.adoptedBankForTesting
                bank4Address = UnsafeRawPointer(bank4?.handle)
                #expect(bank4?.bands == 4 && bank4Address != nil)
                var two = p
                two["dl_bands"] = 2
                d.updateParams(two)
                ref.delays[0].updateParams(two)
                bank2 = d.latestBankForTesting
                #expect(bank2?.bands == 2)
                d.republishWithoutParamsForTesting()
                #expect(d.latestBankForTesting === bank2)
            }
            c += Self.renderBlock(cpp, lane: 0, input, block: b)
            r += Self.renderBlock(ref, lane: 0, input, block: b)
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
                    ref.delays[0].updateParams(q)
                }
                #expect(bank4 == nil, "the 4-band bank outlived its last slot")
                #expect(bank2 != nil)
                #expect(d.probe().bank != bank4Address, "the unit points at a freed bank")
                #expect(d.probe().bank == UnsafeRawPointer(bank2?.handle))
            }
        }
        #expect(d.probe().bank == UnsafeRawPointer(d.adoptedBankForTesting?.handle))
        #expect(c.map(\.bitPattern) == r.map(\.bitPattern))
        #expect(input.l.prefix(512 * 20).map(\.bitPattern) != Array(c.prefix(512 * 20)).map(\.bitPattern))
        #expect(cpp.delayProbe(lane: 0).processedFrames > 0 && ref.delayProbe(lane: 0).processedFrames == 0)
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
        let dp = DelayProcessor()
        for open in [true, false] {
            d.configure(type: 2, params: p, sendOpen: open)
            dp.configure(type: 2, params: p, sendOpen: open)
            d.adoptPending()
            dp.adoptPending()
            #expect(d.longestDelaySamples == dp.longestDelaySamples, "open \(open)")
            #expect(d.sendTarget == dp.sendTarget)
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
