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
        /// The exported tracks (nil: all); a subset sets the pass's `sumMask`.
        var tracks: [Int]? = nil

        /// The export's own fields (no LFOs, which the snapshot already
        /// holds), to hand to a detached render.
        var plain: Plain { Plain(pattern: pattern, tail: tail, repetitions: repetitions, output: output, tracks: tracks) }
    }

    struct Plain: Sendable {
        var pattern: SequencerPattern
        var tail: ExportTail
        var repetitions: Int
        var output: OfflineRender.Output
        var tracks: [Int]?
    }

    static func snapshot(_ run: Run, reference: Bool,
                         configure: (SequencerEngine) -> Void) -> ExportSnapshot {
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, lfos: run.lfos.map { $0.exportCopy() },
                                              dry: false) { e in
            configure(e)
            e.setFXReferenceForTesting(reference)
        }
        #expect(snap.fxChain.referenceMode == reference)
        #expect(snap.masterBusChain.referenceMode == reference, "the snapshot's master chain left the engine's mode")
        return snap
    }

    nonisolated static func export(_ snap: ExportSnapshot, _ run: Plain) -> [StereoBuffer] {
        OfflineRender.render(snap, trackIndices: run.tracks ?? Array(run.pattern.tracks.indices),
                             steps: 16, repetitions: run.repetitions, tail: run.tail, output: run.output)
    }

    static func render(_ run: Run, reference: Bool,
                       configure: (SequencerEngine) -> Void) -> (buffers: [StereoBuffer], snap: ExportSnapshot) {
        let snap = snapshot(run, reference: reference, configure: configure)
        return (export(snap, run.plain), snap)
    }

    /// As `render`, but the export runs off the main actor (the snapshot is
    /// taken on it): the long reverb exports would otherwise hold the main
    /// actor for most of a minute and starve other suites' main-actor work
    /// (`BackgroundExportTests.mainActorRunsDuringRender` waits for it).
    static func renderOffMain(_ run: Run, reference: Bool,
                              configure: (SequencerEngine) -> Void) async
        -> (buffers: [StereoBuffer], snap: ExportSnapshot) {
        let snap = snapshot(run, reference: reference, configure: configure)
        let plain = run.plain
        let b = await Task.detached { export(snap, plain) }.value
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
    /// `reverbLanes`: track lanes with a reverb; likewise for the C++
    /// reverb stage.
    @discardableResult
    static func both(_ name: String, _ run: Run, fxLanes: [Int] = [], delayLanes: [Int] = [],
                     reverbLanes: [Int] = [],
                     configure: (SequencerEngine) -> Void) -> [StereoBuffer] {
        let cpp = render(run, reference: false, configure: configure)
        let ref = render(run, reference: true, configure: configure)
        return compare(name, cpp: cpp, ref: ref, fxLanes: fxLanes, delayLanes: delayLanes,
                       reverbLanes: reverbLanes, output: run.output)
    }

    /// `both` with the two exports rendered off the main actor, side by side.
    @discardableResult
    /// `checkCpp`: assertions on the C++ snapshot that rendered (its
    /// chain's adopted state after the export).
    static func bothOffMain(_ name: String, _ run: Run, fxLanes: [Int] = [], delayLanes: [Int] = [],
                            reverbLanes: [Int] = [], checkCpp: ((ExportSnapshot) -> Void)? = nil,
                            configure: (SequencerEngine) -> Void) async -> [StereoBuffer] {
        let cppSnap = snapshot(run, reference: false, configure: configure)
        let refSnap = snapshot(run, reference: true, configure: configure)
        let plain = run.plain
        async let cppB = Task.detached { export(cppSnap, plain) }.value
        async let refB = Task.detached { export(refSnap, plain) }.value
        let (c, r) = await (cppB, refB)
        checkCpp?(cppSnap)
        return compare(name, cpp: (c, cppSnap), ref: (r, refSnap), fxLanes: fxLanes, delayLanes: delayLanes,
                       reverbLanes: reverbLanes, output: run.output)
    }

    static func compare(_ name: String, cpp: (buffers: [StereoBuffer], snap: ExportSnapshot),
                        ref: (buffers: [StereoBuffer], snap: ExportSnapshot),
                        fxLanes: [Int], delayLanes: [Int], reverbLanes: [Int],
                        output: OfflineRender.Output) -> [StereoBuffer] {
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
        for lane in reverbLanes {
            #expect(ref.snap.fxChain.reverbProbe(lane: lane).processedFrames == 0,
                    "\(name) lane \(lane): the reference chain's C++ reverb ran")
            #expect(cpp.snap.fxChain.reverbProbe(lane: lane).processedFrames > 0,
                    "\(name) lane \(lane): the C++ reverb never ran")
            #expect(cpp.snap.fxChain.reverbs[lane].adoptedTypeForTesting > 0,
                    "\(name) lane \(lane): no reverb type adopted")
        }
        expectMasterRan(name, cpp: cpp.snap, ref: ref.snap, output: output)
        return cpp.buffers
    }

    /// The master non-vacuity check (FX to C++ item 4): the reference
    /// snapshot's C++ master bus never ran; the C++ snapshot's ran (pass 4
    /// runs for either output; stems record the lane buffers, so the
    /// master does not reach them).
    static func expectMasterRan(_ name: String, cpp: ExportSnapshot, ref: ExportSnapshot,
                                output: OfflineRender.Output) {
        #expect(ref.masterBusChain.referenceMode, "\(name): the reference snapshot's master chain is C++")
        #expect(ref.masterBusChain.busProbe().processedFrames == 0,
                "\(name): the reference snapshot's C++ master bus ran")
        #expect(!cpp.masterBusChain.referenceMode, "\(name): the C++ snapshot's master chain is the reference")
        let frames = cpp.masterBusChain.busProbe().processedFrames
        #expect(frames > 0, "\(name): the C++ master bus never ran (\(output))")
    }

    /// The C++ chain's compressor and limiter meters read a gain
    /// reduction (the stages engaged, not only ran). The meters hold the
    /// last block's value, which a RING OUT tail lets fall to 0, so `snap`
    /// (a fresh C++ snapshot of the same kit) renders 16 steps of the mix
    /// block by block and the largest reading of each meter counts.
    static func expectMasterMeters(_ name: String, _ snap: ExportSnapshot,
                                   sourceLocation: SourceLocation = #_sourceLocation) {
        let pattern = snap.pattern
        let step = SequencerPosition.stepSamples(bpm: pattern.bpm)
        let pass = OfflineRender.Pass(snapshot: snap, pattern: pattern, tracks: Array(Const.tracks.indices),
                                      output: .mix, stepSamples: step, progress: nil)
        let n = OfflineRender.blockSize
        var comp: Float = 0, lim: Float = 0
        for _ in 0..<(16 * step / n) {
            pass.block(frames: n)
            comp = max(comp, snap.masterBusChain.gainReductionDb)
            lim = max(lim, snap.masterBusChain.limiterGainReductionDb)
        }
        #expect(!snap.masterBusChain.referenceMode && snap.masterBusChain.busProbe().processedFrames > 0,
                "\(name): the meter render did not run the C++ bus", sourceLocation: sourceLocation)
        #expect(comp > 0, "\(name): compressor gain reduction \(comp)", sourceLocation: sourceLocation)
        #expect(lim > 0, "\(name): limiter gain reduction \(lim)", sourceLocation: sourceLocation)
    }

    /// Expects `buffers` to differ from `run` rendered (C++) with `off`.
    static func differsFromFXOff(_ name: String, _ buffers: [StereoBuffer], _ run: Run,
                                 off: (SequencerEngine) -> Void) {
        let plain = render(run, reference: false, configure: off).buffers
        #expect(peakDiffDB(buffers, plain) > -60, "\(name): the render equals its FX-off (or un-bypassed) twin")
    }

    /// `differsFromFXOff` with the export rendered off the main actor.
    static func differsFromFXOffOffMain(_ name: String, _ buffers: [StereoBuffer], _ run: Run,
                                        off: (SequencerEngine) -> Void) async {
        let plain = await renderOffMain(run, reference: false, configure: off).buffers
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
        #expect(DelayWiringCppTests.bitIdentical(cpp, ref), "not bit identical (\(db) dB)")
        #expect(peakDB(cpp, off) > -40, "the delays change the render")
        for lane in Self.delayLanes {
            #expect(refRig.engine.fxChain.delayProbe(lane: lane).processedFrames == 0)
            #expect(cppRig.engine.fxChain.delayProbe(lane: lane).processedFrames > 0)
        }
    }

    // MARK: - Reverbs (FX to C++ item 3, Task 12)

    /// One reverb type per track: kick FDN, snare Spring, hihat Diffusion,
    /// openhat Granular, clap Plate, bass Modal.
    static let reverbKit: [(track: String, type: Int)] = ReverbWiringCppTests.reverbTracks
    static var reverbLanes: [Int] { reverbKit.map { index($0.track) } }

    /// The delay kit (`delays`: every delay type on some track, crush and
    /// stutter on the openhat and the clap, an envelope on the hihat's
    /// `dlFeedback`) plus a reverb on every track at MIX 0.5, so five of
    /// the six reverbs are fed by a delay; a second trigger envelope from
    /// the snare moves `rvDecay` on the kick's FDN and the bass's Modal.
    /// `on: false`: the same kit with every reverb off (delays still on).
    static func reverbs(_ on: Bool = true, synced: Bool = false,
                        bpm: Double? = 97) -> (SequencerEngine) -> Void {
        { e in
            delays(true, synced: synced, bpm: bpm)(e)
            for (track, type) in reverbKit {
                edit(e, track) {
                    $0.reverbType = on ? Double(type) : 0
                    $0.rvMix = 0.5
                    if type == 6 { $0.rvModes = 2 }
                }
            }
            e.applyAllTrackFX()
            let env = e.envelopes[1]
            TriggerEnvelope.batch(e.envelopes) {
                env.trigger = index("snare")
                env.attackMs = 0
                env.decayMs = 200
                env.bindings = [
                    LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .rvDecay), amount: 0.5),
                    LFOBinding(target: LFOTarget(trackIndex: index("bass"), kind: .rvDecay), amount: -0.4),
                ]
            }
            e.resolveSynthSlots()
        }
    }

    /// LFOs on every reverb type's size / tension / tone / density target
    /// and on `rvMix`, free and synced.
    static var reverbLFOs: [LFO] {
        let a = LFO(enabled: true, rateHz: 2, shape: .sine)
        a.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .rvSize), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("hihat"), kind: .rvSize), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("openhat"), kind: .rvSize), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("clap"), kind: .rvSize), amount: -0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .rvTension), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .rvMix), amount: 0.3),
        ]
        let b = LFO(enabled: true, rateHz: 1, shape: .triangle)
        b.rateMode = .sync
        b.division = .quarter
        b.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .rvTone), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("bass"), kind: .rvTone), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("openhat"), kind: .rvDensity), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("clap"), kind: .rvMix), amount: -0.3),
        ]
        return [a, b]
    }

    /// The delay LFOs (slots 0, 1) and the reverb LFOs (slots 2, 3).
    static var delayAndReverbLFOs: [LFO] { delayLFOs + reverbLFOs }

    static let reverbFXLanes = [index("openhat"), index("clap")]

    @Test("every reverb type with delays, crush, stutter, LFOs and an envelope at 97 BPM",
          arguments: [(ExportTail.loop, 2, OfflineRender.Output.mix), (.loop, 2, .stems),
                      (.ringOut, 1, .mix), (.ringOut, 1, .stems)])
    func reverbsEverywhere(tail: ExportTail, repetitions: Int, output: OfflineRender.Output) async {
        let run = Run(pattern: Self.bpm97, lfos: Self.delayAndReverbLFOs, tail: tail,
                      repetitions: repetitions, output: output)
        let name = "reverbs \(tail) x\(repetitions) \(output)"
        let b = await Self.bothOffMain(name, run, fxLanes: Self.reverbFXLanes, delayLanes: Self.delayLanes,
                          reverbLanes: Self.reverbLanes, configure: Self.reverbs())
        await Self.differsFromFXOffOffMain(name, b, run, off: Self.reverbs(false))
        if tail == .ringOut && output == .mix {
            // The reverb envelope and LFOs reach the export and move it.
            await Self.differsFromFXOffOffMain("\(name) envelope", b, run) { e in
                Self.reverbs()(e)
                TriggerEnvelope.batch(e.envelopes) { e.envelopes[1].bindings = [] }
            }
            let plainLFOs = Run(pattern: Self.bpm97, lfos: Self.delayLFOs, tail: tail,
                                repetitions: repetitions, output: output)
            let noReverbLFOs = await Self.renderOffMain(plainLFOs, reference: false, configure: Self.reverbs()).buffers
            #expect(Self.peakDiffDB(b, noReverbLFOs) > -60, "\(name): the reverb LFOs do not move the render")
        }
    }

    @Test("every reverb type, a mix of three tracks (sumMask): masked tails stay out", arguments: [ExportTail.loop, .ringOut])
    func reverbsSumMask(tail: ExportTail) async {
        let tracks = [Self.index("kick"), Self.index("hihat"), Self.index("clap")]
        let run = Run(pattern: Self.bpm97, lfos: Self.delayAndReverbLFOs, tail: tail,
                      repetitions: tail == .loop ? 2 : 1, output: .mix, tracks: tracks)
        let name = "reverbs sumMask \(tail)"
        let b = await Self.bothOffMain(name, run, fxLanes: Self.reverbFXLanes, delayLanes: Self.delayLanes,
                          reverbLanes: Self.reverbLanes, configure: Self.reverbs())
        await Self.differsFromFXOffOffMain(name, b, run, off: Self.reverbs(false))
        // The mask matters: the same export of every track differs.
        var all = run
        all.tracks = nil
        let full = await Self.renderOffMain(all, reference: false, configure: Self.reverbs()).buffers
        #expect(Self.peakDiffDB(b, full) > -60, "\(name): the mask changes nothing")
    }

    @Test("the reverb kit with two reverb lanes bypassed: their sends stay closed")
    func bypassedReverbLanes() async {
        let run = Run(pattern: Self.bpm97, lfos: Self.delayAndReverbLFOs, output: .stems)
        let bypassed = ["hihat", "bass"]
        let bypass: (SequencerEngine) -> Void = { e in
            Self.reverbs()(e)
            for t in bypassed { e.setFXBypassed(true, scope: .track(t)) }
        }
        let b = await Self.bothOffMain("bypassed reverbs", run, fxLanes: Self.reverbFXLanes, delayLanes: Self.delayLanes,
                          reverbLanes: Self.reverbLanes, configure: bypass)
        let snap = ExportTestSupport.snapshot(pattern: run.pattern, dry: false, configure: bypass)
        for t in bypassed {
            let r = snap.fxChain.reverbs[Self.index(t)]
            #expect(r.sendTarget == 0, "\(t): the reverb send is open")
        }
        await Self.differsFromFXOffOffMain("bypassed reverbs", b, run, off: Self.reverbs())
    }

    /// Live: the reverb kit (an `EngineRig` pair, one in reference mode)
    /// with the hihat and bass lanes bypassed at callback 60 while their
    /// reverbs ring, reopened at 140: the tails ring out on the closed
    /// sends and the pair stays bit identical.
    @Test("live: two reverb lanes bypassed mid-play ring out bit identical")
    func bypassedReverbLanesLive() {
        func rig(reference: Bool, reverbs: Bool = true) -> AudioThreadSafetyTests.EngineRig {
            let r = OfflineRenderTests.makeRig(hits: TrackFXWiringTests.guardHits) { e in
                if reference { e.setFXReferenceForTesting(true) }
                Self.reverbs(reverbs)(e)
                for (i, lfo) in Self.delayAndReverbLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
            }
            return r
        }
        func script(_ r: AudioThreadSafetyTests.EngineRig) -> (l: [Float], r: [Float]) {
            var out: (l: [Float], r: [Float]) = ([], [])
            for block in 0..<200 {
                if block == 60 { for t in ["hihat", "bass"] { r.engine.setFXBypassed(true, scope: .track(t)) } }
                if block == 140 { for t in ["hihat", "bass"] { r.engine.setFXBypassed(false, scope: .track(t)) } }
                DelayWiringCppTests.render(r, into: &out)
                r.engine.pollAudioThread()
            }
            return out
        }
        let cppRig = rig(reference: false)
        let refRig = rig(reference: true)
        let cpp = script(cppRig)
        let ref = script(refRig)
        let off = script(rig(reference: false, reverbs: false))
        #expect(DelayWiringCppTests.peak(cpp.l) > 0.01, "audible")
        let db = DelayWiringCppTests.peakDiffDB(cpp, ref)
        print("TrackFXPipelineIdentity bypassed reverbs live: peak diff \(db) dB")
        #expect(DelayWiringCppTests.bitIdentical(cpp, ref), "not bit identical (\(db) dB)")
        #expect(DelayWiringCppTests.peakDiffDB(cpp, off) > -40, "the reverbs change the render")
        for lane in Self.reverbLanes {
            #expect(refRig.engine.fxChain.reverbProbe(lane: lane).processedFrames == 0, "lane \(lane)")
            #expect(cppRig.engine.fxChain.reverbProbe(lane: lane).processedFrames > 0, "lane \(lane)")
        }
    }

    /// A two-row song (pattern 01 then 02) with a reverb on every track:
    /// row 00's tails ring into row 01, and the song's RING OUT tail.
    static let twoRowSong = Song(rows: [SongExportTests.row(1, 0, 1), SongExportTests.row(2, 1, 1)], loop: false)

    static func songRig(reference: Bool, reverbs: Bool = true) -> AudioThreadSafetyTests.EngineRig {
        SongExportTests.songRig(twoRowSong, setup: { e in
            if reference { e.setFXReferenceForTesting(true) }
            Self.reverbs(reverbs, bpm: nil)(e)
            for (i, lfo) in Self.reverbLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
        }) { pv in
            SongTransportTests.store(pv, 0, length: 16, ["kick": [0, 8], "snare": [4, 12], "hihat": [2, 10],
                                                         "clap": [12, 14]])
            SongTransportTests.store(pv, 1, length: 12, ["openhat": [0, 6], "bass": [0, 3, 9], "kick": [6]])
        }
    }

    @Test("a two-row song with every reverb type: mix and stems equal the Swift reference",
          arguments: [OfflineRender.Output.mix, .stems])
    func songWithReverbs(output: OfflineRender.Output) async {
        let all = Array(Const.tracks.indices)
        func export(reference: Bool, reverbs: Bool = true) async -> (buffers: [StereoBuffer], snap: ExportSnapshot) {
            let rig = Self.songRig(reference: reference, reverbs: reverbs)
            let snap = rig.engine.makeExportSnapshot(dry: false)
            #expect(snap.fxChain.referenceMode == reference)
            #expect(snap.masterBusChain.referenceMode == reference,
                    "the snapshot's master chain left the engine's mode")
            let b = await Task.detached {
                OfflineRender.renderSong(snap, trackIndices: all, output: output, progress: nil) ?? []
            }.value
            return (b, snap)
        }
        let name = "song \(output)"
        let cpp = await export(reference: false)
        let ref = await export(reference: true)
        C.expectAudible(name, cpp.buffers)
        let db = Self.peakDiffDB(cpp.buffers, ref.buffers)
        print("TrackFXPipelineIdentity \(name): peak diff \(db) dB")
        #expect(C.hash(cpp.buffers) == C.hash(ref.buffers) && db == -.infinity,
                "\(name): not bit-identical (\(db) dB)")
        Self.expectMasterRan(name, cpp: cpp.snap, ref: ref.snap, output: output)
        for lane in Self.reverbLanes {
            #expect(ref.snap.fxChain.reverbProbe(lane: lane).processedFrames == 0, "\(name) lane \(lane)")
            #expect(cpp.snap.fxChain.reverbProbe(lane: lane).processedFrames > 0, "\(name) lane \(lane)")
        }
        // The song plays both rows, and the reverbs ring past its end.
        let rig = Self.songRig(reference: false)
        let N = rig.engine.patternView.pending.songTotalSamples
        #expect(N == 28 * rig.stepSamples)
        if output == .mix, let file = cpp.buffers.first {
            #expect(file.left.count > N, "a RING OUT tail")
            #expect(SongExportTests.peak(Array(file.left[N...])) > 1e-3, "the tail is audible")
        }
        let off = await export(reference: false, reverbs: false).buffers
        #expect(Self.peakDiffDB(cpp.buffers, off) > -60, "\(name): equals its reverbs-off twin")
    }

    /// The live BPM change with reverbs (an `EngineRig` pair, one in
    /// reference mode): a synced Euclidean delay feeding the kick's FDN, a
    /// reverb on every other track, a synced LFO on `rvMix`;
    /// `setBPM(120 -> 97)` at callback 80. Bit identical throughout.
    @Test("a live BPM change with a synced delay feeding a reverb and a synced LFO on rvMix")
    func bpmChangeLiveWithReverbs() {
        func rig(reference: Bool, reverbs: Bool = true) -> AudioThreadSafetyTests.EngineRig {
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
            Self.reverbs(reverbs, synced: true, bpm: nil)(e)
            let lfo = e.lfos[0]
            lfo.enabled = true
            lfo.shape = .sine
            lfo.rateMode = .sync
            lfo.division = .half
            lfo.bindings = [
                LFOBinding(target: LFOTarget(trackIndex: Self.index("kick"), kind: .rvMix), amount: 0.4),
                LFOBinding(target: LFOTarget(trackIndex: Self.index("snare"), kind: .rvMix), amount: -0.3),
            ]
            for (i, l) in Self.divLFOs.enumerated() { e.lfos[i + 1].copyState(from: l) }
            e.prepareTransport(limiterCeiling: nil)
            return r
        }
        func script(_ r: AudioThreadSafetyTests.EngineRig) -> (l: [Float], r: [Float]) {
            var out: (l: [Float], r: [Float]) = ([], [])
            for block in 0..<200 {
                if block == 80 { r.engine.setBPM(97) }
                DelayWiringCppTests.render(r, into: &out)
                r.engine.pollAudioThread()
            }
            return out
        }
        let cppRig = rig(reference: false)
        let refRig = rig(reference: true)
        let cpp = script(cppRig)
        let ref = script(refRig)
        let off = script(rig(reference: false, reverbs: false))
        #expect(DelayWiringCppTests.peak(cpp.l) > 0.01, "audible")
        let db = DelayWiringCppTests.peakDiffDB(cpp, ref)
        print("TrackFXPipelineIdentity bpm change live with reverbs: peak diff \(db) dB")
        #expect(DelayWiringCppTests.bitIdentical(cpp, ref), "not bit identical (\(db) dB)")
        #expect(DelayWiringCppTests.peakDiffDB(cpp, off) > -40, "the reverbs change the render")
        // The BPM change reached the C++ rig's synced Euclidean delay.
        let kick = cppRig.engine.fxChain.delays[Self.index("kick")].adoptedCParamsForTesting
        #expect(kick.sync == 1 && kick.bpm == 97)
        for lane in Self.reverbLanes {
            #expect(refRig.engine.fxChain.reverbProbe(lane: lane).processedFrames == 0, "lane \(lane)")
            #expect(cppRig.engine.fxChain.reverbProbe(lane: lane).processedFrames > 0, "lane \(lane)")
        }
        for lane in Self.delayLanes {
            #expect(refRig.engine.fxChain.delayProbe(lane: lane).processedFrames == 0, "lane \(lane)")
            #expect(cppRig.engine.fxChain.delayProbe(lane: lane).processedFrames > 0, "lane \(lane)")
        }
    }

    // MARK: - The master bus (FX to C++ item 4, Task 15)

    typealias W = MasterWiringCppTests

    /// Every reverb and delay type on some track with crush and stutter
    /// (`reverbs`), every master stage on at non-default params
    /// (`MasterWiringCppTests.masterOn`), the master lane filter and
    /// stutter. `analog: false`: the same with the four analog stages
    /// bypassed (the non-vacuity twin).
    static func masterEverywhereKit(analog: Bool = true) -> (SequencerEngine) -> Void {
        { e in
            W.masterOn(e)
            if !analog { W.analogOff(e) }
            W.masterLaneFX(e)
            reverbs()(e)
        }
    }

    @Test("every delay and reverb type, crush, stutter, LFOs and every master stage at 97 BPM",
          arguments: [(ExportTail.loop, 2, OfflineRender.Output.mix), (.loop, 2, .stems),
                      (.ringOut, 1, .mix), (.ringOut, 1, .stems)])
    func masterEverywhere(tail: ExportTail, repetitions: Int, output: OfflineRender.Output) async {
        let run = Run(pattern: Self.bpm97, lfos: Self.delayAndReverbLFOs, tail: tail,
                      repetitions: repetitions, output: output)
        let name = "master everywhere \(tail) x\(repetitions) \(output)"
        let b = await Self.bothOffMain(name, run, fxLanes: Self.reverbFXLanes, delayLanes: Self.delayLanes,
                                       reverbLanes: Self.reverbLanes, checkCpp: { snap in
            // The export that rendered ran every stage of the chain.
            let chain = snap.masterBusChain
            #expect(chain.latestConfigForTesting.effects.count == 6)
            #expect(chain.latestConfigForTesting.bypass == [false, false, false, false, false, false],
                    "\(name): a master stage is bypassed")
            for i in 0..<6 {
                #expect(chain.stageProbe(i).processedFrames > 0, "\(name): stage \(i) never ran")
            }
        }, configure: Self.masterEverywhereKit())
        if output == .mix {
            Self.expectMasterMeters(name, Self.snapshot(run, reference: false, configure: Self.masterEverywhereKit()))
            // The analog stages move the mix.
            await Self.differsFromFXOffOffMain("\(name) analog", b, run, off: Self.masterEverywhereKit(analog: false))
        } else {
            // Stems never pass the master: they move with the reverbs.
            await Self.differsFromFXOffOffMain("\(name) reverbs", b, run, off: { e in
                W.masterOn(e)
                W.masterLaneFX(e)
                Self.reverbs(false)(e)
            })
        }
    }

    /// The "master hot" benchmark settings (`StreamingBenchmarkTests`: the
    /// four analog stages on, `comp_mix` 0.5, `comp_threshold` -24,
    /// `tape_speed` 2, `xform_core` 2, `valve_drive` 6, `valve_tube` 2,
    /// `bus_slew` 0.85, `bus_channels` 64, `lim_drive` 6) on the
    /// crush / stutter kit.
    static func masterHotKit(analog: Bool = true) -> (SequencerEngine) -> Void {
        { e in
            everywhere(fx: true)(e)
            e.setAnalogParams(["tape_bypass": 0, "xform_bypass": 0, "valve_bypass": 0, "bus_bypass": 0])
            e.setDynamicsParams(["comp_mix": 0.5, "comp_threshold": -24, "lim_drive": 6])
            e.setAnalogParams(["tape_speed": 2, "xform_core": 2, "valve_drive": 6, "valve_tube": 2,
                               "bus_slew": 0.85, "bus_channels": 64])
            if !analog { W.analogOff(e) }
        }
    }

    @Test("the master hot settings: the NY mix, the slew and flux knees and the limiter engaged",
          arguments: [(ExportTail.loop, 2), (.ringOut, 1)])
    func masterHot(tail: ExportTail, repetitions: Int) async {
        let run = Run(pattern: Self.bpm97, lfos: Self.everywhereLFOs, tail: tail, repetitions: repetitions)
        let name = "master hot \(tail) x\(repetitions)"
        let b = await Self.bothOffMain(name, run, fxLanes: Self.allLanes, checkCpp: { snap in
            // The NY mix is on in the export that rendered.
            #expect(snap.masterBusChain.latestConfigForTesting.params["comp_mix"] == 0.5)
        }, configure: Self.masterHotKit())
        Self.expectMasterMeters(name, Self.snapshot(run, reference: false, configure: Self.masterHotKit()))
        await Self.differsFromFXOffOffMain("\(name) analog", b, run, off: Self.masterHotKit(analog: false))
    }

    /// A master bus preset with every stage on at non-default params.
    static let presetA = MasterBusPreset(
        dynamics: ["comp_bypass": 0, "comp_threshold": -26, "comp_ratio": 5, "comp_attack": 4,
                   "comp_release": 220, "comp_makeup": 4, "comp_mix": 0.7, "lim_ceiling": -1, "lim_drive": 5],
        analog: ["tape_bypass": 0, "tape_drive": 2.6, "tape_head_bump": 5, "tape_wow": 0.012, "tape_flutter": 0.004,
                 "tape_noise": 0.01, "tape_mix": 0.9, "tape_speed": 2,
                 "xform_bypass": 0, "xform_drive": 2, "xform_sat": 0.7, "xform_core": 2, "xform_hp": 40,
                 "valve_bypass": 0, "valve_drive": 4, "valve_bias": 0.4, "valve_tube": 3, "valve_mix": 0.8,
                 "bus_bypass": 0, "bus_drive": 1.25, "bus_asym": 0.2, "bus_channels": 48, "bus_air_gain": 4])

    /// A different preset: Tape and Console off, the others moved.
    static let presetB = MasterBusPreset(
        dynamics: ["comp_bypass": 0, "comp_threshold": -18, "comp_ratio": 3, "comp_mix": 1, "lim_ceiling": -0.5,
                   "lim_drive": 2],
        analog: ["tape_bypass": 1, "xform_bypass": 0, "xform_drive": 3.5, "xform_core": 0,
                 "valve_bypass": 0, "valve_drive": 2, "valve_bias": 0.7, "valve_tube": 0,
                 "bus_bypass": 1])

    /// `presetA` with the four analog stages bypassed.
    static var presetAAnalogOff: MasterBusPreset {
        var p = presetA
        for k in ["tape_bypass", "xform_bypass", "valve_bypass", "bus_bypass"] { p.analog[k] = 1 }
        return p
    }

    static func masterSongRig(reference: Bool, preset: MasterBusPreset = presetA) -> AudioThreadSafetyTests.EngineRig {
        SongExportTests.songRig(twoRowSong, setup: { e in
            if reference { e.setFXReferenceForTesting(true) }
            Self.reverbs(true, bpm: nil)(e)
            e.applyMasterBus(preset, preferenceLimiterCeiling: nil)
            for (i, lfo) in Self.reverbLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
        }) { pv in
            SongTransportTests.store(pv, 0, length: 16, ["kick": [0, 8], "snare": [4, 12], "hihat": [2, 10],
                                                         "clap": [12, 14]])
            SongTransportTests.store(pv, 1, length: 12, ["openhat": [0, 6], "bass": [0, 3, 9], "kick": [6]])
        }
    }

    @Test("a two-row song with a preset's master bus: mix and stems equal the Swift reference",
          arguments: [OfflineRender.Output.mix, .stems])
    func songWithMaster(output: OfflineRender.Output) async {
        let all = Array(Const.tracks.indices)
        func export(reference: Bool, preset: MasterBusPreset = Self.presetA) async
            -> (buffers: [StereoBuffer], snap: ExportSnapshot) {
            let rig = Self.masterSongRig(reference: reference, preset: preset)
            let snap = rig.engine.makeExportSnapshot(dry: false)
            #expect(snap.fxChain.referenceMode == reference)
            #expect(snap.masterBusChain.referenceMode == reference,
                    "the snapshot's master chain left the engine's mode")
            let b = await Task.detached {
                OfflineRender.renderSong(snap, trackIndices: all, output: output, progress: nil) ?? []
            }.value
            return (b, snap)
        }
        let name = "song with master \(output)"
        let cpp = await export(reference: false)
        let ref = await export(reference: true)
        C.expectAudible(name, cpp.buffers)
        let db = Self.peakDiffDB(cpp.buffers, ref.buffers)
        print("TrackFXPipelineIdentity \(name): peak diff \(db) dB")
        #expect(C.hash(cpp.buffers) == C.hash(ref.buffers) && db == -.infinity,
                "\(name): not bit-identical (\(db) dB)")
        Self.expectMasterRan(name, cpp: cpp.snap, ref: ref.snap, output: output)
        // The preset reached the export's chain: every stage on.
        #expect(cpp.snap.masterBusChain.latestConfigForTesting.bypass.allSatisfy { !$0 },
                "\(name): the preset left a stage bypassed")
        if output == .mix {
            Self.expectMasterMeters(name, Self.masterSongRig(reference: false, preset: Self.presetA)
                .engine.makeExportSnapshot(dry: false))
        }
        if output == .mix {
            let off = await export(reference: false, preset: Self.presetAAnalogOff).buffers
            #expect(Self.peakDiffDB(cpp.buffers, off) > -60, "\(name): equals its analog-bypassed twin")
        }
    }

    /// Live (an `EngineRig` pair, one in reference mode): the master kit,
    /// a different preset's master bus (`applyMasterBus`) at callback 80
    /// and a transport restart (`rebuildMasterChain`) at 160, while the
    /// reverbs ring. Bit identical throughout.
    @Test("live: a master preset load and a transport restart while playing")
    func masterPresetLoadLive() {
        func rig(reference: Bool, preset: MasterBusPreset = Self.presetA) -> AudioThreadSafetyTests.EngineRig {
            OfflineRenderTests.makeRig(hits: TrackFXWiringTests.guardHits) { e in
                if reference { e.setFXReferenceForTesting(true) }
                Self.reverbs()(e)
                W.masterLaneFX(e)
                e.applyAllTrackFX()
                e.applyMasterBus(preset, preferenceLimiterCeiling: nil)
                for (i, lfo) in Self.delayAndReverbLFOs.enumerated() { e.lfos[i].copyState(from: lfo) }
            }
        }
        func script(_ r: AudioThreadSafetyTests.EngineRig, next: MasterBusPreset = Self.presetB)
            -> (l: [Float], r: [Float]) {
            var out: (l: [Float], r: [Float]) = ([], [])
            for block in 0..<240 {
                if block == 80 { r.engine.applyMasterBus(next, preferenceLimiterCeiling: nil) }
                if block == 160 { r.engine.rebuildMasterChain() }
                DelayWiringCppTests.render(r, into: &out)
                r.engine.pollAudioThread()
            }
            return out
        }
        let cppRig = rig(reference: false)
        let refRig = rig(reference: true)
        let units0 = cppRig.engine.masterBusChain.latestUnitForTesting
        let cpp = script(cppRig)
        let ref = script(refRig)
        #expect(DelayWiringCppTests.peak(cpp.l) > 0.01, "audible")
        #expect(cpp.l.allSatisfy(\.isFinite) && cpp.r.allSatisfy(\.isFinite))
        let db = DelayWiringCppTests.peakDiffDB(cpp, ref)
        print("TrackFXPipelineIdentity master preset load live: peak diff \(db) dB")
        #expect(DelayWiringCppTests.bitIdentical(cpp, ref), "not bit identical (\(db) dB)")
        #expect(refRig.engine.masterBusChain.busProbe().processedFrames == 0, "the reference's C++ bus ran")
        #expect(cppRig.engine.masterBusChain.busProbe().processedFrames == 240 * 512, "the C++ bus frames")
        // The restart built a new unit, which plays.
        #expect(cppRig.engine.masterBusChain.busProbe().unit != units0?.handle, "the restart's unit plays")
        // The preset load and the analog stages move the render.
        let analogOff = script(rig(reference: false, preset: Self.presetAAnalogOff), next: Self.presetAAnalogOff)
        let dOff = DelayWiringCppTests.peakDiffDB(cpp, analogOff)
        #expect(dOff > -40, "the analog stages do not change the render (\(dOff) dB)")
        let noLoad = script(rig(reference: false), next: Self.presetA)
        let dLoad = DelayWiringCppTests.peakDiffDB(cpp, noLoad)
        #expect(dLoad > -40, "the preset load does not change the render (\(dLoad) dB)")
    }
}
