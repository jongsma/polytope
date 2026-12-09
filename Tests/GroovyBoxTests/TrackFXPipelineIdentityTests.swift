import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// Whole-app proof for the C++ track FX (FX to C++ item 1, Task 7): the
/// same export rendered through the C++ chain and through the Swift
/// reference FX (`setFXReferenceForTesting`) is bit-identical (never above
/// -120 dB), with checks that the comparison is not vacuous: the
/// reference snapshot's C++ lanes never moved while the C++ one's did,
/// and each crush / stutter case differs from its FX-off render.
@Suite("Track FX pipeline identity")
@MainActor
struct TrackFXPipelineIdentityTests {
    typealias C = CleanupRenderIdentityTests
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }
    static let master = TrackFXChain.masterLane

    @MainActor struct Run {
        var pattern = C.guardPattern()
        var lfos: [LFO] = []
        var tail: ExportTail = .ringOut
        var repetitions = 1
        var output: OfflineRender.Output = .mix
    }

    static func render(_ run: Run, reference: Bool,
                       configure: (SequencerEngine) -> Void) -> (buffers: [StereoBuffer], snap: ExportSnapshot) {
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, lfos: run.lfos.map { $0.exportCopy() },
                                              dry: false) { e in
            configure(e)
            e.setFXReferenceForTesting(reference)
        }
        #expect(snap.fxChain.referenceMode == reference)
        let b = OfflineRender.render(snap, trackIndices: Array(run.pattern.tracks.indices),
                                     steps: 16, repetitions: run.repetitions, tail: run.tail,
                                     output: run.output)
        return (b, snap)
    }

    static func peakDiffDB(_ a: [StereoBuffer], _ b: [StereoBuffer]) -> Double {
        guard a.count == b.count else { return .infinity }
        var d: Float = 0
        for (x, y) in zip(a, b) {
            guard x.left.count == y.left.count, x.right.count == y.right.count else { return .infinity }
            for i in x.left.indices { d = max(d, abs(x.left[i] - y.left[i])) }
            for i in x.right.indices { d = max(d, abs(x.right[i] - y.right[i])) }
        }
        return d == 0 ? -.infinity : 20 * log10(Double(d))
    }

    /// Renders `run` through the C++ chain and through the Swift reference;
    /// expects audible, bit-identical renders (and in any case <= -120 dB),
    /// and for each lane in `fxLanes` (crush or stutter on) the reference
    /// snapshot's C++ lane untouched while the C++ snapshot's moved.
    @discardableResult
    static func both(_ name: String, _ run: Run, fxLanes: [Int] = [],
                     configure: (SequencerEngine) -> Void) -> [StereoBuffer] {
        let cpp = render(run, reference: false, configure: configure)
        let ref = render(run, reference: true, configure: configure)
        C.expectAudible(name, cpp.buffers)
        let db = peakDiffDB(cpp.buffers, ref.buffers)
        print("TrackFXPipelineIdentity \(name): peak diff \(db) dB")
        #expect(db <= -120, "\(name): \(db) dB against the Swift reference")
        #expect(C.hash(cpp.buffers) == C.hash(ref.buffers) && db == -.infinity,
                "\(name): not bit-identical (\(db) dB)")
        for lane in fxLanes {
            let r = ref.snap.fxChain.cppProbe(lane: lane)
            #expect(r.crushCounter == 0 && r.stutterCaptureCount == 0 && !r.stutterCaptured,
                    "\(name) lane \(lane): the reference chain's C++ lane moved")
            let c = cpp.snap.fxChain.cppProbe(lane: lane)
            #expect(c.crushCounter != 0 || c.stutterCaptureCount != 0 || c.stutterCaptured,
                    "\(name) lane \(lane): the C++ lane never moved")
        }
        return cpp.buffers
    }

    /// Expects `buffers` to differ from `run` rendered (C++) with `off`.
    static func differsFromFXOff(_ name: String, _ buffers: [StereoBuffer], _ run: Run,
                                 off: (SequencerEngine) -> Void) {
        let plain = render(run, reference: false, configure: off).buffers
        #expect(peakDiffDB(buffers, plain) > -60, "\(name): the render equals its FX-off (or un-bypassed) twin")
    }

    // MARK: - Kits

    static func edit(_ e: SequencerEngine, _ track: String, _ body: (inout TrackFXUIState) -> Void) {
        var s = e.patternView.trackFX(track)
        body(&s)
        e.patternView.setTrackFX(track, s)
    }

    /// Crush and stutter on all six tracks and the master; a filter on the
    /// bass moved by a trigger envelope from the snare (the
    /// `voices != NULL` filter branch), and an envelope from the kick on
    /// the hihat's crushBits. `fx: false`: the same kit with crush and
    /// stutter off everywhere.
    static func everywhere(fx: Bool) -> (SequencerEngine) -> Void {
        { e in
            let crush: [(String, Double, Double)] = [("kick", 1, 16), ("snare", 4, 8), ("hihat", 44, 1),
                                                     ("openhat", 4, 1), ("clap", 44, 16), ("bass", 1, 8)]
            let stutter: [String: Double] = ["kick": 1, "snare": 3, "hihat": 16, "openhat": 3, "clap": 1, "bass": 16]
            for (track, rate, bits) in crush {
                edit(e, track) {
                    if track == "bass" { $0.filterOn = true; $0.filterType = 0; $0.filterFreq = 400; $0.filterRes = 3 }
                    guard fx else { return }
                    $0.crushOn = true; $0.crushRate = rate; $0.crushBits = bits
                    $0.stutterOn = true; $0.stutterLen = stutter[track]!
                }
            }
            if fx {
                edit(e, PatternView.masterFXKey) {
                    $0.crushOn = true; $0.crushRate = 3; $0.crushBits = 12
                    $0.stutterOn = true; $0.stutterLen = 3
                }
            }
            e.applyAllTrackFX()
            let env1 = e.envelopes[0], env2 = e.envelopes[1]
            TriggerEnvelope.batch(e.envelopes) {
                env1.trigger = index("kick")
                env1.attackMs = 0
                env1.decayMs = 90
                env1.bindings = [LFOBinding(target: LFOTarget(trackIndex: index("hihat"), kind: .crushBits),
                                            amount: -0.6)]
                env2.trigger = index("snare")
                env2.attackMs = 0
                env2.decayMs = 150
                env2.bindings = [LFOBinding(target: LFOTarget(trackIndex: index("bass"), kind: .filterFreq),
                                            amount: 0.5)]
            }
            e.resolveSynthSlots()
        }
    }

    /// LFOs on crushRate, crushBits and stutterLen (free and synced).
    static var everywhereLFOs: [LFO] {
        let a = LFO(enabled: true, rateHz: 2, shape: .sine)
        a.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .crushRate), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("clap"), kind: .crushBits), amount: -0.5),
        ]
        let b = LFO(enabled: true, rateHz: 1, shape: .triangle)
        b.rateMode = .sync
        b.division = .quarter
        b.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("openhat"), kind: .stutterLen), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .crushBits), amount: -0.4),
        ]
        return [a, b]
    }

    static var bpm97: SequencerPattern {
        var p = C.guardPattern()
        p.bpm = 97
        return p
    }

    static let allLanes = Array(0..<TrackFXChain.laneCount)

    // MARK: - Cases

    @Test("guard pattern, filtered, RING OUT mix")
    func guardPatternMix() {
        Self.both("guard mix", Run(), configure: { e in C.filtered(e); e.applyAllTrackFX() })
    }

    @Test("guard pattern, filtered, RING OUT stems")
    func guardPatternStems() {
        Self.both("guard stems", Run(output: .stems), configure: { e in C.filtered(e); e.applyAllTrackFX() })
    }

    @Test("the Handoff FX kit with its LFO bindings, mix")
    func handoffFXKit() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .sine)
        lfo.rateMode = .sync
        lfo.division = .quarter
        lfo.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: Self.index("kick"), kind: .dlMix), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: Self.index("snare"), kind: .filterFreq), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: Self.index("bass"), kind: .gain), amount: 0.3),
        ]
        let run = Run(lfos: [lfo])
        let b = Self.both("fx kit", run, fxLanes: [Self.index("snare")], configure: HandoffIdentityTests.fxKit)
        Self.differsFromFXOff("fx kit", b, run) { e in
            HandoffIdentityTests.fxKit(e)
            Self.edit(e, "snare") { $0.crushOn = false; $0.stutterOn = false }
            e.applyAllTrackFX()
        }
    }

    @Test("crush and stutter on every lane with LFOs and envelopes at 97 BPM",
          arguments: [(ExportTail.loop, 2, OfflineRender.Output.mix), (.loop, 2, .stems),
                      (.ringOut, 1, .mix), (.ringOut, 1, .stems)])
    func crushStutterEverywhere(tail: ExportTail, repetitions: Int, output: OfflineRender.Output) {
        let run = Run(pattern: Self.bpm97, lfos: Self.everywhereLFOs, tail: tail,
                      repetitions: repetitions, output: output)
        let name = "everywhere \(tail) x\(repetitions) \(output)"
        let b = Self.both(name, run, fxLanes: Self.allLanes, configure: Self.everywhere(fx: true))
        Self.differsFromFXOff(name, b, run, off: Self.everywhere(fx: false))
        // The envelopes reach the export (the bass filter is enveloped: the
        // `voices != NULL` branch of the C++ lane), and move the render.
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, dry: false,
                                              configure: Self.everywhere(fx: true))
        #expect(OfflineRender.envelopeFilterTracks(snap.envelopes) == [Self.index("bass")])
        if tail == .ringOut && output == .stems {
            Self.differsFromFXOff("\(name) envelopes", b, run) { e in
                Self.everywhere(fx: true)(e)
                TriggerEnvelope.batch(e.envelopes) { for env in e.envelopes { env.bindings = [] } }
            }
        }
    }

    @Test("the everywhere kit with two lanes and the master bypassed")
    func bypassedLanes() {
        let run = Run(pattern: Self.bpm97, lfos: Self.everywhereLFOs, output: .stems)
        let bypass: (SequencerEngine) -> Void = { e in
            Self.everywhere(fx: true)(e)
            e.setFXBypassed(true, scope: .track("snare"))
            e.setFXBypassed(true, scope: .track("bass"))
            e.setFXBypassed(true, scope: .master)
        }
        let live = [Self.index("kick"), Self.index("hihat"), Self.index("openhat"), Self.index("clap")]
        let b = Self.both("bypassed", run, fxLanes: live, configure: bypass)
        // The bypass took effect: the snapshot's bypassed lanes are off.
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, dry: false, configure: bypass)
        for lane in [Self.index("snare"), Self.index("bass"), Self.master] {
            let c = snap.fxChain.controls(lane: lane)
            #expect(!c.crushOn && !c.stutterOn && !c.filterOn, "lane \(lane) not bypassed")
        }
        Self.differsFromFXOff("bypassed", b, run, off: Self.everywhere(fx: true))
    }
}
