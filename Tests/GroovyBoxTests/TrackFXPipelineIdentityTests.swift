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
    /// `delayLanes`: track lanes with a delay; the reference snapshot's C++
    /// delay stage must never have run on them, the C++ one's must have.
    @discardableResult
    static func both(_ name: String, _ run: Run, fxLanes: [Int] = [], delayLanes: [Int] = [],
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
        for lane in delayLanes {
            #expect(ref.snap.fxChain.delayProbe(lane: lane).processedFrames == 0,
                    "\(name) lane \(lane): the reference chain's C++ delay ran")
            #expect(cpp.snap.fxChain.delayProbe(lane: lane).processedFrames > 0,
                    "\(name) lane \(lane): the C++ delay never ran")
            #expect(cpp.snap.fxChain.delays[lane].adoptedTypeForTesting > 0,
                    "\(name) lane \(lane): no delay type adopted")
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

    // MARK: - Delays (FX to C++ item 2, Task 10)

    /// One delay type per track: kick Euclidean, snare Per-Band (4 bands),
    /// hihat BBD, clap Pitch-Shift, bass Waveguide; crush and stutter on
    /// the openhat and the clap; a trigger envelope from the kick on the
    /// hihat's `dlFeedback`. `synced`: Euclidean, BBD and Pitch synced to
    /// the tempo. `bpm` (97, the export pattern's) is set first, so the
    /// synced times are the export's divisions; nil keeps the engine's.
    /// `on: false`: the same kit with every delay off.
    static let delayKit: [(track: String, type: Int)] =
        [("kick", 1), ("snare", 3), ("hihat", 2), ("clap", 4), ("bass", 5)]
    static var delayLanes: [Int] { delayKit.map { index($0.track) } }

    static func delays(_ on: Bool = true, synced: Bool = false,
                       bpm: Double? = 97) -> (SequencerEngine) -> Void {
        { e in
            if let bpm { e.setBPM(bpm) }
            for (track, type) in delayKit {
                edit(e, track) {
                    $0.delayType = on ? Double(type) : 0
                    $0.dlMix = 0.6
                    $0.dlFeedback = 0.5
                    if type == 3 { $0.dlBands = 4 }
                    if synced {
                        $0.dlSyncEuclid = true; $0.dlDivEuclid = 4
                        $0.dlSyncBBD = true; $0.dlDivBBD = 6
                        $0.dlSyncPitch = true; $0.dlDivPitch = 5
                    }
                }
            }
            edit(e, "openhat") {
                $0.crushOn = true; $0.crushRate = 3; $0.crushBits = 8
                $0.stutterOn = true; $0.stutterLen = 3
            }
            edit(e, "clap") {
                $0.crushOn = true; $0.crushRate = 5; $0.crushBits = 12
                $0.stutterOn = true; $0.stutterLen = 1
            }
            e.applyAllTrackFX()
            let env = e.envelopes[0]
            TriggerEnvelope.batch(e.envelopes) {
                env.trigger = index("kick")
                env.attackMs = 0
                env.decayMs = 120
                env.bindings = [LFOBinding(target: LFOTarget(trackIndex: index("hihat"), kind: .dlFeedback),
                                           amount: 0.4)]
            }
            e.resolveSynthSlots()
        }
    }

    /// LFOs on every type's time / length target (Euclidean, BBD and Pitch
    /// TIME, Per-Band BASE, Waveguide FREQ) and on `dlMix`, free and synced.
    static var delayLFOs: [LFO] {
        let a = LFO(enabled: true, rateHz: 2, shape: .sine)
        a.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .dlTime), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("hihat"), kind: .dlTime), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("clap"), kind: .dlTime), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .dlMix), amount: 0.3),
        ]
        let b = LFO(enabled: true, rateHz: 1, shape: .triangle)
        b.rateMode = .sync
        b.division = .quarter
        b.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .dlBase), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("bass"), kind: .dlFreq), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .dlMix), amount: -0.3),
        ]
        return [a, b]
    }

    /// The `dlDiv*` LFOs of the synced cases.
    static var divLFOs: [LFO] {
        let a = LFO(enabled: true, rateHz: 1.5, shape: .sine)
        a.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .dlDivEuclid), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("hihat"), kind: .dlDivBBD), amount: -0.3),
        ]
        let b = LFO(enabled: true, rateHz: 1, shape: .triangle)
        b.rateMode = .sync
        b.division = .half
        b.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("clap"), kind: .dlDivPitch), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .dlMix), amount: 0.2),
        ]
        return [a, b]
    }

    @Test("a delay on five tracks with LFOs, an envelope, crush and stutter at 97 BPM",
          arguments: [(ExportTail.loop, 2, OfflineRender.Output.mix), (.loop, 2, .stems),
                      (.ringOut, 1, .mix), (.ringOut, 1, .stems)])
    func delaysEverywhere(tail: ExportTail, repetitions: Int, output: OfflineRender.Output) {
        let run = Run(pattern: Self.bpm97, lfos: Self.delayLFOs, tail: tail,
                      repetitions: repetitions, output: output)
        let name = "delays \(tail) x\(repetitions) \(output)"
        let b = Self.both(name, run, fxLanes: [Self.index("openhat"), Self.index("clap")],
                          delayLanes: Self.delayLanes, configure: Self.delays())
        Self.differsFromFXOff(name, b, run, off: Self.delays(false))
    }

    @Test("Euclidean, BBD and Pitch synced with dlDiv LFOs")
    func syncedDelays() {
        let run = Run(pattern: Self.bpm97, lfos: Self.divLFOs, output: .stems)
        let b = Self.both("synced", run, fxLanes: [Self.index("openhat"), Self.index("clap")],
                          delayLanes: Self.delayLanes, configure: Self.delays(synced: true))
        Self.differsFromFXOff("synced", b, run, off: Self.delays(false, synced: true))
        // Synced: the published time is the division at 97 BPM.
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, dry: false, configure: Self.delays(synced: true))
        let kick = snap.fxChain.delays[Self.index("kick")].adoptedCParamsForTesting
        #expect(kick.sync == 1 && kick.bpm == 97 && kick.time == DelayDivision.msAt(index: 4, bpm: 97))
    }

    @Test("the delay kit with two delay lanes bypassed: their tails ring out")
    func bypassedDelayLanes() {
        let run = Run(pattern: Self.bpm97, lfos: Self.delayLFOs, output: .stems)
        let bypassed = ["snare", "bass"]
        let bypass: (SequencerEngine) -> Void = { e in
            Self.delays()(e)
            for t in bypassed { e.setFXBypassed(true, scope: .track(t)) }
        }
        let b = Self.both("bypassed delays", run, fxLanes: [Self.index("openhat"), Self.index("clap")],
                          delayLanes: Self.delayLanes, configure: bypass)
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, dry: false, configure: bypass)
        for t in bypassed {
            let d = snap.fxChain.delays[Self.index(t)]
            #expect(d.sendTarget == 0 && d.longestDelaySamples == 0, "\(t): the delay send is open")
        }
        Self.differsFromFXOff("bypassed delays", b, run, off: Self.delays())
    }

    /// The live BPM change (an `EngineRig` pair, one in reference mode):
    /// synced delays with `dlDiv*` LFOs; `setBPM(120 -> 97)` at callback
    /// 80. After the next callback the C++ rig's lanes were given the
    /// division at 97 BPM (the adopted C struct), and the pair renders
    /// bit identical throughout.
    @Test("a live BPM change on synced delays with dlDiv LFOs")
    func bpmChangeLive() {
        func rig(reference: Bool, delays: Bool = true) -> AudioThreadSafetyTests.EngineRig {
            let pattern = C.guardPattern()
            let r = AudioThreadSafetyTests.EngineRig { pv in
                for track in pattern.tracks {
                    for (step, on) in track.steps.enumerated() where on {
                        pv.setStep(track: track.name, step: step, active: true)
                    }
                }
            }
            let e = r.engine
            if reference { e.setFXReferenceForTesting(true) }
            e.setBPM(120)
            Self.delays(delays, synced: true, bpm: nil)(e)
            for (i, lfo) in Self.divLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
            e.prepareTransport(limiterCeiling: nil)
            return r
        }
        func script(_ r: AudioThreadSafetyTests.EngineRig, check: Bool) -> (l: [Float], r: [Float]) {
            var out: (l: [Float], r: [Float]) = ([], [])
            for block in 0..<200 {
                if block == 80 { r.engine.setBPM(97) }
                r.render(frames: 512)
                out.l += UnsafeBufferPointer(start: r.left, count: 512)
                out.r += UnsafeBufferPointer(start: r.right, count: 512)
                r.engine.pollAudioThread()
                if check && block == 80 {
                    let ui = r.engine.patternView.trackFX
                    for (track, type) in Self.delayKit where [1, 2, 4].contains(type) {
                        let p = r.engine.fxChain.delays[Self.index(track)].adoptedCParamsForTesting
                        let s = ui(track)
                        let div = type == 1 ? s.dlDivEuclid : (type == 2 ? s.dlDivBBD : s.dlDivPitch)
                        #expect(p.bpm == 97 && p.sync == 1, "\(track): bpm \(p.bpm)")
                        #expect(p.time == DelayDivision.msAt(index: Int(div), bpm: 97),
                                "\(track): time \(p.time)")
                    }
                }
            }
            return out
        }
        let cppRig = rig(reference: false)
        let refRig = rig(reference: true)
        let cpp = script(cppRig, check: true)
        let ref = script(refRig, check: false)
        let off = script(rig(reference: false, delays: false), check: false)
        func peakDB(_ a: (l: [Float], r: [Float]), _ b: (l: [Float], r: [Float])) -> Double {
            DelayWiringCppTests.peakDiffDB(a, b)
        }
        #expect(DelayWiringCppTests.peak(cpp.l) > 0.01, "audible")
        let db = peakDB(cpp, ref)
        print("TrackFXPipelineIdentity bpm change live: peak diff \(db) dB")
        #expect(cpp.l == ref.l && cpp.r == ref.r, "not bit identical (\(db) dB)")
        #expect(peakDB(cpp, off) > -40, "the delays change the render")
        for lane in Self.delayLanes {
            #expect(refRig.engine.fxChain.delayProbe(lane: lane).processedFrames == 0)
            #expect(cppRig.engine.fxChain.delayProbe(lane: lane).processedFrames > 0)
        }
    }
}
