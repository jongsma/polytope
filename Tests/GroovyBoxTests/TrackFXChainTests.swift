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
