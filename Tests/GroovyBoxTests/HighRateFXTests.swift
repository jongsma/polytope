import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

/// Post-migration clean-up B, quirk 5: the FX units (track FX, delays,
/// reverbs, master stages) run up to 192 kHz (they clamped at 96 kHz, so a
/// 192 kHz host heard every time at half length). Storage is sized at
/// create for the unit's rate; nothing on the audio side allocates.
@Suite("FX units at 192 kHz")
struct HighRateFXTests {
    static let rate = 192000
    static let block = 512

    // MARK: The clamp

    @Test("every FX unit clamps its rate at 192 kHz")
    func ratesClamp() {
        for (asked, got) in [(-1, 44100), (0, 44100), (96001, 96001), (192000, 192000), (400000, 192000)] {
            let unit = gdsp_master_unit_create(nil, 0, Int32(asked))!
            #expect(gdsp_master_unit_rate(unit) == Int32(got), "master unit asked \(asked)")
            gdsp_master_unit_destroy(unit)
        }
        // The delays and reverbs share the rule: a length in samples follows
        // the unit's own (clamped) rate.
        func predelay(_ unitRate: Int32) -> Int {
            let u = gdsp_reverb_create(Int32(GDSP_REVERB_FDN), unitRate)!
            defer { gdsp_reverb_destroy(u) }
            var p = GDSPReverbParams(type: 1, params: ReverbRender.defaults(type: 1) { $0.rvPredelay = 50 })
            gdsp_reverb_update(u, &p)
            return Int(gdsp_reverb_predelay_samples(u, unitRate))
        }
        #expect(predelay(96000) == 4800)
        #expect(predelay(192000) == 2 * predelay(96000), "FDN PREDELAY 50 ms at 192 kHz")
        #expect(predelay(400000) == predelay(192000), "above 192 kHz the unit runs at 192 kHz")
        #expect(predelay(-1) == predelay(44100), "a negative rate is 44.1 kHz")
        func longest(_ unitRate: Int32) -> Int {
            let d = gdsp_delay_create(Int32(GDSP_DELAY_BBD), unitRate)!
            defer { gdsp_delay_destroy(d) }
            var p = GDSPDelayParams(type: 2, params: DelayLaneFixtureTests.params(2) { $0.dlTime = 250 })
            gdsp_delay_update(d, &p)
            return Int(gdsp_delay_longest_samples(d, unitRate))
        }
        #expect(longest(96000) == 24000)
        #expect(longest(192000) == 2 * longest(96000), "BBD TIME 250 ms at 192 kHz")
        #expect(longest(400000) == longest(192000))
        #expect(longest(0) == longest(44100), "rate 0 is 44.1 kHz")
    }

    // MARK: Times

    @Test("a Euclidean delay at 192 kHz plays its first tap at the right time")
    func delayTimeAt192k() {
        let rate = Self.rate
        let delay = CppDelay(type: Int(GDSP_DELAY_EUCLIDEAN), sampleRate: rate)
        delay.updateParams(["dl_time": 60, "dl_sync": 0, "dl_feedback": 0, "dl_mix": 1, "dl_filter": 20000])
        var left = [Float](repeating: 0, count: Self.block)
        var right = [Float](repeating: 0, count: Self.block)
        delay.process(left: &left, right: &right, frameCount: Self.block, sampleRate: rate)
        let result = EuclideanRateTests.impulseOnsets(delay, rate: rate, threshold: 0.05)
        let firstSlot = EuclideanRateTests.defaultSlots[0]
        let expected = Int(60 * Double(rate) / 1000) * firstSlot
        #expect(result.peak > 0.5, "the render is audible")
        #expect(result.onsets.first == expected,
                "first onset \(String(describing: result.onsets.first)), expected \(expected) (slot \(firstSlot) x 11520)")
        #expect(result.onsets == EuclideanRateTests.expectedOnsets(rate: rate))
    }

    // MARK: Every unit renders, allocation-free

    /// `blocks` blocks of 512 of `MasterRender.hot` through `process`, with
    /// `update(block / 3 % sets)` every third block. Returns the output
    /// peak, whether every sample was finite, and the malloc count around
    /// the whole loop (the scratch is filled inside it, through raw
    /// pointers).
    static func run(blocks: Int = 200, sets: Int = 3, update: (Int) -> Void,
                    process: (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>, Int32) -> Void)
        -> (peak: Float, finite: Bool, mallocs: Int) {
        let input = MasterRender.hot(frames: blocks * block)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let r = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { l.deallocate(); r.deallocate() }
        var peak: Float = 0
        var finite = true
        let mallocs: Int = input.l.withUnsafeBufferPointer { il in
            input.r.withUnsafeBufferPointer { ir in
                gdsp_malloc_counter_begin()
                for b in 0..<blocks {
                    if b % 3 == 0 { update((b / 3) % sets) }
                    for i in 0..<block { l[i] = il[b * block + i]; r[i] = ir[b * block + i] }
                    process(l, r, Int32(block))
                    for i in 0..<block {
                        if !(l[i].isFinite && r[i].isFinite) { finite = false }
                        peak = max(peak, abs(l[i]), abs(r[i]))
                    }
                }
                return Int(gdsp_malloc_counter_end())
            }
        }
        return (peak, finite, mallocs)
    }

    static func expectClean(_ result: (peak: Float, finite: Bool, mallocs: Int), _ what: String) {
        #expect(result.finite, "\(what): a non-finite sample")
        #expect(result.peak > 1e-3, "\(what): silent (peak \(result.peak))")
        #expect(result.mallocs == 0, "\(what): malloc counter \(result.mallocs)")
    }

    /// The top of a delay or reverb knob's range (`ModTarget.knob`).
    static func top(_ target: ModTarget, delay: Int = 0, reverb: Int = 0) -> Double {
        target.knob(delayType: delay, reverbType: reverb)!.range.upperBound
    }

    /// The params that push each delay type to the edge of its storage:
    /// Euclidean synced to a quarter note at 40 BPM (1500 ms a step,
    /// clamped to the 8 s line: 96000 samples a step), BBD and Pitch-Shift
    /// at their longest TIME (Pitch-Shift also at the widest SHIFT and
    /// GRAIN, the widest head excursion), Per-Band with BASE + SPREAD at the
    /// 1.5 s band line, Waveguide at its lowest FREQ (the longest line).
    static func edgeDelayParams(_ type: Int) -> [String: Double] {
        var p = DelayLaneFixtureTests.params(type) {
            $0.dlBands = 4
            switch type {
            case 1: $0.dlSyncEuclid = true; $0.dlDivEuclid = 8
            case 2: $0.dlTime = Self.top(.dlTime, delay: 2)
            case 3: $0.dlBase = Self.top(.dlBase, delay: 3); $0.dlSpread = Self.top(.dlSpread, delay: 3)
            case 4:
                $0.dlTime = Self.top(.dlTime, delay: 4)
                $0.dlShift = Self.top(.dlShift, delay: 4); $0.dlGrain = Self.top(.dlGrain, delay: 4)
            default: $0.dlFreq = ModTarget.dlFreq.knob(delayType: 5)!.range.lowerBound
            }
        }
        if type == 1 {
            p["dl_bpm"] = 40
            p["dl_time"] = DelayDivision.msAt(index: 8, bpm: 40)
        }
        return p
    }

    /// `gdsp_delay_longest_samples` with `edgeDelayParams` applied at
    /// 192 kHz: the Euclidean grid on its clamp (16 x 96000, one sample
    /// short of the 1536001-sample line), BBD 1365 ms, Per-Band 1500 ms
    /// (the 288001-sample band line's last index), Pitch-Shift 2000 ms plus
    /// the head excursion (3 x 120 ms / 2) and the 10 ms guard; the
    /// Waveguide reports its line's period at 40 Hz.
    static let edgeDelayLongest = [1: 1_536_000, 2: 262_080, 3: 288_000, 4: 420_480, 5: 4800]

    @Test("every delay type renders at 192 kHz without allocating", arguments: 1...5)
    func everyDelayRendersAt192k(type: Int) {
        let rate = Self.rate
        let d = gdsp_delay_create(Int32(type), Int32(rate))!
        defer { gdsp_delay_destroy(d) }
        // Three param sets with the same band count (4, so a Per-Band unit
        // borrows one bank created at 192 kHz throughout, not its own
        // 3-band one); the structs are built before the counter (the
        // dictionary-to-struct step allocates, ruling 13). The third set
        // reaches the edge of the unit's storage.
        let a = DelayLaneFixtureTests.params(type) { $0.dlBands = 4 }
        let b = DelayLaneFixtureTests.params(type) {
            $0.dlBands = 4; $0.dlMix = 0.7; $0.dlTime = 180; $0.dlBase = 140; $0.dlFreq = 220
        }
        let edge = Self.edgeDelayParams(type)
        let bank = DelayRender.bank(type: type, a, previous: nil, sampleRate: rate)
        defer { if let bank { gdsp_delay_bank_destroy(bank) } }
        #expect((bank != nil) == (type == Int(GDSP_DELAY_PERBAND)), "a 4-band bank is created for Per-Band only")
        var structs = [GDSPDelayParams(type: type, params: a, bank: bank),
                       GDSPDelayParams(type: type, params: b, bank: bank),
                       GDSPDelayParams(type: type, params: edge, bank: bank)]
        structs.withUnsafeMutableBufferPointer { ps in
            let walk = Self.run(update: { gdsp_delay_update(d, ps.baseAddress! + $0) },
                                process: { gdsp_delay_process(d, $0, $1, $2) })
            Self.expectClean(walk, "delay type \(type)")
            // Hold the edge set until the longest line has been written
            // and read through once.
            gdsp_delay_update(d, ps.baseAddress! + 2)
            let longest = Int(gdsp_delay_longest_samples(d, Int32(rate)))
            #expect(longest == Self.edgeDelayLongest[type], "delay type \(type): longest \(longest) samples")
            let hold = Self.run(blocks: longest / Self.block + 64, sets: 1,
                                update: { _ in gdsp_delay_update(d, ps.baseAddress! + 2) },
                                process: { gdsp_delay_process(d, $0, $1, $2) })
            Self.expectClean(hold, "delay type \(type), edge params held")
        }
        var probe = GDSPDelayProbe()
        gdsp_delay_probe(d, &probe)
        if type == Int(GDSP_DELAY_PERBAND) {
            #expect(probe.bandCount == 4 && probe.bank == UnsafeRawPointer(bank), "the unit borrowed the 192 kHz 4-band bank")
        }
    }

    /// The params that push each reverb type to the edge of its storage:
    /// every SIZE, DECAY, PREDELAY, GRAIN and MOD the type has at the top
    /// of its knob (FDN SIZE 3 and PREDELAY 100 ms, Granular SIZE 4 s and
    /// GRAIN 500 ms, Diffusion and Plate SIZE 2 with MOD 1).
    static func edgeReverbParams(_ type: Int) -> [String: Double] {
        ReverbRender.defaults(type: type) {
            if let k = ModTarget.rvSize.knob(reverbType: type) { $0.rvSize = k.range.upperBound }
            if let k = ModTarget.rvDecay.knob(reverbType: type) { $0.rvDecay = k.range.upperBound }
            if let k = ModTarget.rvPredelay.knob(reverbType: type) { $0.rvPredelay = k.range.upperBound }
            if let k = ModTarget.rvGrain.knob(reverbType: type) { $0.rvGrain = k.range.upperBound }
            if let k = ModTarget.rvMod.knob(reverbType: type) { $0.rvMod = k.range.upperBound }
            if let k = ModTarget.rvDensity.knob(reverbType: type) { $0.rvDensity = k.range.upperBound }
        }
    }

    @Test("every reverb type renders at 192 kHz without allocating", arguments: 1...6)
    func everyReverbRendersAt192k(type: Int) {
        let r = gdsp_reverb_create(Int32(type), Int32(Self.rate))!
        defer { gdsp_reverb_destroy(r) }
        let edge = Self.edgeReverbParams(type)
        if type == 1 { #expect(edge["rv_size"] == 3 && edge["rv_predelay"] == 100, "FDN at SIZE 3, PREDELAY 100") }
        if type == 4 { #expect(edge["rv_size"] == 4 && edge["rv_grain"] == 500, "Granular at SIZE 4, GRAIN 500") }
        var structs = [
            GDSPReverbParams(type: type, params: ReverbRender.defaults(type: type)),
            GDSPReverbParams(type: type, params: ReverbRender.defaults(type: type) {
                $0.rvMix = 0.7; $0.rvSize = 1.6; $0.rvPredelay = 60; $0.rvDecay = 1.2
            }),
            GDSPReverbParams(type: type, params: edge),
        ]
        structs.withUnsafeMutableBufferPointer { ps in
            let walk = Self.run(update: { gdsp_reverb_update(r, ps.baseAddress! + $0) },
                                process: { gdsp_reverb_process(r, $0, $1, $2) })
            Self.expectClean(walk, "reverb type \(type)")
            // Hold the edge set for 5 s: past Granular's 4 s spawn range
            // plus a 500 ms grain, and many times round every other line.
            gdsp_reverb_update(r, ps.baseAddress! + 2)
            if type == Int(GDSP_REVERB_FDN) {
                #expect(gdsp_reverb_predelay_samples(r, Int32(Self.rate)) == 19200, "PREDELAY 100 ms at 192 kHz")
            }
            let hold = Self.run(blocks: 5 * Self.rate / Self.block, sets: 1,
                                update: { _ in gdsp_reverb_update(r, ps.baseAddress! + 2) },
                                process: { gdsp_reverb_process(r, $0, $1, $2) })
            Self.expectClean(hold, "reverb type \(type), edge params held")
        }
    }

    @Test("every master stage renders at 192 kHz without allocating", arguments: 1...6)
    func everyMasterStageRendersAt192k(stage: Int) {
        var type = Int32(stage)
        let u = gdsp_master_unit_create(&type, 1, Int32(Self.rate))!
        defer { gdsp_master_unit_destroy(u) }
        #expect(gdsp_master_unit_rate(u) == Int32(Self.rate))
        let hot = MasterChainFixtureTests.hotParams
        // The third set: Tape at the top of WOW and FLUTTER at 30 ips, the
        // widest swing of its read head (781 samples either side of the
        // 1115-sample nominal offset at 192 kHz; `TapeWowRateTests`).
        var structs = [GDSPMasterParams(hot),
                       GDSPMasterParams(hot.merging(["comp_threshold": -12, "tape_drive": 2, "xform_drive": 2,
                                                     "valve_drive": 3, "bus_drive": 1.1, "lim_drive": 3]) { $1 }),
                       GDSPMasterParams(hot.merging(["tape_wow": 0.02, "tape_flutter": 0.01,
                                                     "tape_speed": 2]) { $1 })]
        structs.withUnsafeMutableBufferPointer { ps in
            let walk = Self.run(update: { gdsp_master_unit_update(u, 0, ps.baseAddress! + $0) },
                                process: { gdsp_master_unit_process(u, 0, $0, $1, $2) })
            Self.expectClean(walk, "master stage \(stage)")
            guard stage == Int(GDSP_MASTER_TAPE) else { return }
            // Hold max WOW for 3 s: more than one 2.5 s wow cycle, so the
            // read head visits both ends of its swing.
            gdsp_master_unit_update(u, 0, ps.baseAddress! + 2)
            let hold = Self.run(blocks: 3 * Self.rate / Self.block, sets: 1,
                                update: { _ in gdsp_master_unit_update(u, 0, ps.baseAddress! + 2) },
                                process: { gdsp_master_unit_process(u, 0, $0, $1, $2) })
            Self.expectClean(hold, "Tape, max WOW held")
        }
    }

    @Test("a track FX lane (filter, crush, stutter) renders at 192 kHz without allocating")
    func trackFXLaneRendersAt192k() {
        let fx = gdsp_fx_create(Int32(Self.rate))!
        defer { gdsp_fx_destroy(fx) }
        #expect(gdsp_fx_stutter_capacity(fx) == Int32(4 * Self.rate))
        var controls = [
            TrackFXRender.controls {
                $0.filterOn = true; $0.filterFreq = 3200; $0.filterRes = 3
                $0.crushOn = true; $0.crushBits = 10; $0.crushRate = 2
                $0.stutterOn = true; $0.stutterLen = 1
            }.gdsp,
            TrackFXRender.controls {
                $0.filterOn = true; $0.filterFreq = 900; $0.filterRes = 2
                $0.crushOn = true; $0.crushBits = 6; $0.crushRate = 4
                $0.stutterOn = true; $0.stutterLen = 1
            }.gdsp,
        ]
        // A 16th at 120 BPM and 192 kHz: 24000 samples.
        var blk = GDSPFXBlock(frames: Int32(Self.block), stepSamples: 24000, modRow: nil, voices: nil)
        let result = controls.withUnsafeMutableBufferPointer { cs in
            Self.run(sets: 2, update: { gdsp_fx_adopt_controls(fx, 0, cs.baseAddress! + $0) },
                     process: { l, r, _ in gdsp_fx_process_lane(fx, 0, l, r, &blk) })
        }
        Self.expectClean(result, "track FX lane")
        var probe = GDSPFXLaneProbe()
        gdsp_fx_probe(fx, 0, &probe)
        // LEN stays 1 (a LEN change restarts the capture): 24000 captured,
        // 24000 looped, twice, then 6400 frames into the third capture.
        #expect(probe.stutterCaptured == 0 && probe.stutterCaptureCount == 6400, "the stutter ran its loops")
    }

    // MARK: The app path (plan ruling 13, amended)

    /// The engine itself runs at `Const.sampleRate` with no rate parameter,
    /// so the app-path proof is its Swift glue at 192 kHz: a `TrackFXChain`
    /// running pass 3 with a delay and a reverb adopted.
    @Test("pass 3 at 192 kHz: delay and reverb at their times, no allocation")
    func pass3At192k() {
        let rate = Self.rate, block = Self.block
        let chain = TrackFXChain(sampleRate: rate)
        #expect(gdsp_fx_stutter_capacity(chain.handle) == Int32(4 * rate))
        // Lane 0: a Euclidean delay, fully wet, no feedback (its taps are
        // the impulse scaled). Lane 1: the FDN reverb.
        chain.delays[0].configure(
            type: 1, params: DelayLaneFixtureTests.params(1) { $0.dlFeedback = 0; $0.dlMix = 1; $0.dlFilter = 20000 },
            sendOpen: true)
        chain.reverbs[1].configure(type: 1, params: ReverbRender.defaults(type: 1) { $0.rvPredelay = 50 },
                                   sendOpen: true)
        let buffers = TrackBuffers(tracks: 6, capacity: block)
        let master = TrackBuffers(tracks: 1, capacity: block)
        let meter = MeterState()
        let table = ModOffsetTable(trackCount: 6)
        let hot = MasterRender.hot(frames: block)

        // An impulse into every lane, then silence, for 0.25 s; then hot
        // input for 1.75 s (2 s in all).
        let impulseBlocks = Int((0.25 * Double(rate) / Double(block)).rounded(.up))
        let total = Int((2.0 * Double(rate) / Double(block)).rounded(.up))
        var firstTap: Int?
        var mallocs = 0
        var finite = true
        var peak: Float = 0
        for b in 0..<total {
            for t in 0..<6 {
                let l = buffers.left(t), r = buffers.right(t)
                for i in 0..<block {
                    let x: Float = b < impulseBlocks ? (b == 0 && i == 0 ? 1 : 0) : hot.l[i]
                    l[i] = x; r[i] = x
                }
            }
            gdsp_malloc_counter_begin()
            chain.processTracks(buffers, trackCount: 6, master: master, frames: block,
                                stepSamples: 24000, modTable: table, voices: nil, sumMask: nil, meter: meter)
            mallocs += Int(gdsp_malloc_counter_end())
            let lane0 = buffers.left(0), ml = master.left(0), mr = master.right(0)
            for i in 0..<block {
                if firstTap == nil, b * block + i > 0, abs(lane0[i]) > 0.05 { firstTap = b * block + i }
                if !(ml[i].isFinite && mr[i].isFinite) { finite = false }
                peak = max(peak, abs(ml[i]), abs(mr[i]))
            }
        }
        withExtendedLifetime(table) {}
        #expect(mallocs == 0, "malloc counter \(mallocs) around processTracks, the first call included")
        #expect(finite, "a non-finite master sample")
        #expect(peak > 0.1, "the master is audible (peak \(peak))")
        // 60 ms steps at 192 kHz are 11520 samples; the first tap is slot 3.
        let expected = 11520 * EuclideanRateTests.defaultSlots[0]
        #expect(firstTap == expected,
                "lane 0 first Euclidean tap at \(String(describing: firstTap)), expected \(expected)")
        #expect(chain.delays[0].longestDelaySamples == 16 * 11520, "the 16-step grid in samples at 192 kHz")
        #expect(chain.reverbs[1].predelaySamples == 9600, "FDN PREDELAY 50 ms at 192 kHz")
        #expect(chain.delayProbe(lane: 0).processedFrames == Int64(total * block))
        #expect(chain.reverbProbe(lane: 1).processedFrames == Int64(total * block))
    }

    /// The app path's other half: a `MasterBusChain` at 192 kHz running
    /// pass 4 with every stage on.
    @Test("pass 4 at 192 kHz: every master stage on, no allocation")
    func pass4At192k() {
        let rate = Self.rate, block = Self.block
        let chain = MasterBusChain(sampleRate: rate)
        chain.effects = MasterChainFixtureTests.sixStages()
        chain.edit { c in
            c.mergeParams(MasterChainFixtureTests.hotParams)
            for i in 0..<6 { c.setBypass(false, at: i, resetOnEnable: true) }
        }
        for i in 0..<6 { #expect(!chain.isBypassed(at: i), "stage \(i) on") }
        #expect(chain.latestUnitForTesting?.sampleRate == rate, "the chain's unit runs at 192 kHz")
        let fx = TrackFXChain(sampleRate: rate)
        fx.adopt(lane: TrackFXChain.masterLane, MasterBusChainCppTests.laneControls)
        let master = TrackBuffers(tracks: 1, capacity: block)
        let meter = MeterState()
        let oL = UnsafeMutablePointer<Float>.allocate(capacity: block)
        let oR = UnsafeMutablePointer<Float>.allocate(capacity: block)
        defer { oL.deallocate(); oR.deallocate() }
        let total = Int((2.0 * Double(rate) / Double(block)).rounded(.up))
        let input = MasterRender.hot(frames: total * block)
        var mallocs = 0
        var finite = true
        var peak: Float = 0
        for b in 0..<total {
            let ml = master.left(0).baseAddress!, mr = master.right(0).baseAddress!
            for k in 0..<block { ml[k] = input.l[b * block + k]; mr[k] = input.r[b * block + k] }
            gdsp_malloc_counter_begin()
            chain.processPass4(master: master, frames: block, stepSamples: 24000, fxChain: fx,
                               outLeft: oL, outRight: oR, meter: meter)
            mallocs += Int(gdsp_malloc_counter_end())
            for k in 0..<block {
                if !(oL[k].isFinite && oR[k].isFinite) { finite = false }
                peak = max(peak, abs(oL[k]), abs(oR[k]))
            }
        }
        #expect(mallocs == 0, "malloc counter \(mallocs) around processPass4, the first call included")
        #expect(finite, "a non-finite output sample")
        #expect(peak > 0.1 && peak <= 1, "audible and under the soft clip (peak \(peak))")
        #expect(chain.busProbe().processedFrames == Int64(total * block))
        #expect(chain.adoptedUnitForTesting?.sampleRate == rate)
    }
}
