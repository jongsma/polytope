import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 3, Task 11b: the reverbs run in the C++ track-FX lanes of
/// the live engine and of every export, and pass 3 is one C++ call
/// (`gdsp_fx_process_tracks`). Live playback is pinned by its `engine`
/// fixture across a type switch, a bypass and a Modal preset change, with
/// LFOs on the reverbs, and so is a lane bypassed before Play and reopened
/// mid-play; an export never touches the live reverbs or gates; `clearFXTails` silences every reverb; an export
/// equals playback over the whole RING OUT file; the RING OUT hold reads
/// the C++ FDN pre-delay.
@Suite("Reverb wiring (C++ lanes)")
@MainActor
struct ReverbWiringCppTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    typealias W = DelayWiringCppTests
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }

    /// One reverb type per track.
    static let reverbTracks: [(track: String, type: Int)] =
        [("kick", 1), ("snare", 2), ("hihat", 3), ("openhat", 4), ("clap", 5), ("bass", 6)]
    /// Three tracks also carry a delay (Euclidean, Per-Band at 2 bands,
    /// BBD), so each reverb there is fed by a delay.
    static let delayTracks: [(track: String, type: Int)] = [("kick", 1), ("clap", 3), ("bass", 2)]

    /// A rig on the guard pattern. With `reverbs`, every track gets its
    /// reverb type at MIX 0.5 (and the three delays); the LFOs move `rvMix`
    /// (kick), `rvSize` (clap's Plate), `rvTension` (snare's Spring),
    /// `rvTone` (bass's Modal) and `rvDensity` (openhat's Granular) either
    /// way.
    static func makeRig(reverbs: Bool = true) -> EngineRig {
        let pattern = CleanupRenderIdentityTests.guardPattern()
        let rig = EngineRig { pv in
            for track in pattern.tracks {
                for (step, on) in track.steps.enumerated() where on {
                    pv.setStep(track: track.name, step: step, active: true)
                }
            }
        }
        let engine = rig.engine
        if reverbs {
            for (track, type) in reverbTracks {
                var s = engine.patternView.trackFX(track)
                s.reverbType = Double(type)
                s.rvMix = 0.5
                if let d = delayTracks.first(where: { $0.track == track }) {
                    s.delayType = Double(d.type)
                    s.dlMix = 0.5
                    s.dlFeedback = 0.4
                    if d.type == 3 { s.dlBands = 2 }
                }
                engine.patternView.setTrackFX(track, s)
            }
        }
        engine.applyAllTrackFX()
        let l0 = engine.lfos[0], l1 = engine.lfos[1]
        l0.enabled = true
        l0.rateHz = 2
        l0.shape = .sine
        l0.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .rvMix), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("clap"), kind: .rvSize), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .rvTension), amount: 0.4),
        ]
        l1.enabled = true
        l1.rateHz = 3
        l1.shape = .triangle
        l1.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("bass"), kind: .rvTone), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("openhat"), kind: .rvDensity), amount: 0.4),
        ]
        engine.prepareTransport(limiterCeiling: nil)
        return rig
    }

    /// The live script: 300 callbacks of 512; at 60 the kick switches from
    /// FDN to Granular, at 100 the hihat lane is bypassed (its Diffusion
    /// send closes, the tail rings) and at 160 reopened, at 200 the bass's
    /// Modal goes to preset 3.
    static func liveScript(_ rig: EngineRig, reverbs: Bool = true) -> (l: [Float], r: [Float]) {
        var schedule = FixtureSchedule()
        return liveScript(rig, reverbs: reverbs, schedule: &schedule)
    }

    /// `liveScript`, recording the `engine` fixture schedule it ran.
    static func liveScript(_ rig: EngineRig, reverbs: Bool = true, schedule: inout FixtureSchedule)
        -> (l: [Float], r: [Float]) {
        let engine = rig.engine
        var out: (l: [Float], r: [Float]) = ([], [])
        schedule = FixtureSchedule()
        for block in 0..<300 {
            var flags = ""
            if reverbs {
                switch block {
                case 60: W.editFX(engine, "kick") { $0.reverbType = 4 }; flags = "kick reverbType=4"
                case 100: engine.setFXBypassed(true, scope: .track("hihat")); flags = "bypass hihat"
                case 160: engine.setFXBypassed(false, scope: .track("hihat")); flags = "unbypass hihat"
                case 200: W.editFX(engine, "bass") { $0.rvModes = 3 }; flags = "bass rvModes=3"
                default: break
                }
            }
            schedule.block(frames: 512, adopts: block == 0 ? "ReverbWiringCppTests.makeRig reverbs=\(reverbs)" : nil,
                           flags: flags)
            W.render(rig, into: &out)
            engine.pollAudioThread()
        }
        return out
    }

    @Test("live reverbs through the C++ lanes match the engine fixture")
    func liveReverbsMatchReference() {
        let cppRig = Self.makeRig()
        var schedule = FixtureSchedule()
        let cpp = Self.liveScript(cppRig, schedule: &schedule)
        EngineFixture.expectLive("liveReverbsMatchReference/live", cpp: cpp, schedule: schedule,
                                 description: "live reverbs: a type switch, a bypass, a modes change")
        #expect(W.peak(cpp.l) > 0.01 && W.peak(cpp.r) > 0.01, "audible")

        // Non-vacuity: the C++ reverb ran on every lane; the reverbs change
        // the render.
        for (track, _) in Self.reverbTracks {
            let lane = Self.index(track)
            #expect(cppRig.engine.fxChain.reverbProbe(lane: lane).processedFrames > 0,
                    "\(track): the C++ reverb never ran")
        }
        #expect(cppRig.engine.fxChain.reverbs[Self.index("kick")].adoptedTypeForTesting == 4)
        #expect(cppRig.engine.fxChain.reverbs[Self.index("bass")].adoptedCParamsForTesting.modes == 3)
        let off = Self.liveScript(Self.makeRig(reverbs: false), reverbs: false)
        let offDB = W.peakDiffDB(cpp, off)
        #expect(offDB > -40, "the reverbs change the render by only \(offDB) dB")
    }

    @Test("a reverb lane bypassed before prepareTransport and reopened mid-play matches the engine fixture")
    func lateReferenceWithBypassedLane() {
        // The hihat bypassed before `prepareTransport`, so its C++ reverb
        // gate is settled closed.
        let cppRig = Self.makeRig()
        cppRig.engine.setFXBypassed(true, scope: .track("hihat"))
        cppRig.engine.prepareTransport(limiterCeiling: nil)
        let lane = Self.index("hihat")
        #expect(cppRig.engine.fxChain.reverbProbe(lane: lane).sendCurrent == 0, "C++ gate settled closed")
        var cpp: (l: [Float], r: [Float]) = ([], [])
        var schedule = FixtureSchedule()
        for block in 0..<200 {
            // Reopen mid-play: the tail and the gate ramp are pinned too.
            if block == 120 {
                cppRig.engine.setFXBypassed(false, scope: .track("hihat"))
            }
            schedule.block(frames: 512, adopts: block == 0 ? "reverb rig, hihat bypassed before prepareTransport" : nil,
                           flags: block == 120 ? "unbypass hihat" : "")
            W.render(cppRig, into: &cpp)
        }
        EngineFixture.expectLive("lateReferenceWithBypassedLane/reverbs", cpp: cpp, schedule: schedule,
                                 description: "a bypassed reverb lane reopened mid-play")
        #expect(W.peak(cpp.l) > 0.01, "audible")
        // Non-vacuity: the C++ reverb ran.
        #expect(cppRig.engine.fxChain.reverbProbe(lane: lane).processedFrames > 0)
    }

    @Test("an export with RING OUT mid-play leaves the live reverbs, tails and gates alone")
    func exportLeavesLiveReverbsAlone() {
        let a = Self.makeRig()
        let b = Self.makeRig()
        var outA: (l: [Float], r: [Float]) = ([], [])
        var outB: (l: [Float], r: [Float]) = ([], [])
        for block in 0..<120 {
            // A bypass mid-play, so a gate is closed (and its tail rings)
            // when the export runs.
            if block == 100 {
                a.engine.setFXBypassed(true, scope: .track("hihat"))
                b.engine.setFXBypassed(true, scope: .track("hihat"))
            }
            W.render(a, into: &outA)
            W.render(b, into: &outB)
        }
        #expect(W.bitIdentical(outA, outB), "the twins agree before the export")

        let snap = a.engine.makeExportSnapshot(dry: false)
        let file = OfflineRender.render(snap, trackIndices: Array(Const.tracks.indices), steps: 16,
                                        repetitions: 1, tail: .ringOut, output: .mix)
        #expect(W.peak(file[0].left) > 0.01, "the export is audible")
        for (track, _) in Self.reverbTracks {
            #expect(snap.fxChain.reverbProbe(lane: Self.index(track)).processedFrames > 0,
                    "\(track): the export ran its own C++ reverb")
        }

        let liveReverb = a.engine.fxChain.reverbs[Self.index("hihat")]
        #expect(liveReverb.sendTarget == 0, "the live hihat send stays closed")
        var nextA: (l: [Float], r: [Float]) = ([], [])
        var nextB: (l: [Float], r: [Float]) = ([], [])
        for _ in 0..<4 {
            W.render(a, into: &nextA)
            W.render(b, into: &nextB)
        }
        #expect(W.peak(nextA.l) > 0.001, "the live callbacks after the export are audible")
        #expect(W.bitIdentical(nextA, nextB),
                "the export changed the live render by \(W.peakDiffDB(nextA, nextB)) dB")
        for (track, _) in Self.reverbTracks {
            let lane = Self.index(track)
            let pa = a.engine.fxChain.reverbProbe(lane: lane)
            let pb = b.engine.fxChain.reverbProbe(lane: lane)
            #expect(pa.processedFrames == pb.processedFrames && pa.sendCurrent.bitPattern == pb.sendCurrent.bitPattern
                    && pa.sendTarget.bitPattern == pb.sendTarget.bitPattern && pa.type == pb.type,
                    "\(track): the live reverb lane moved")
        }
    }

    @Test("after clearFXTails every reverb outputs silence for silent input")
    func clearFXTailsSilencesReverbs() {
        let cleared = Self.makeRig()
        let twin = Self.makeRig()
        var sink: (l: [Float], r: [Float]) = ([], [])
        // 150 callbacks: past the clap's step 12 (about block 129).
        for _ in 0..<150 {
            W.render(cleared, into: &sink)
            W.render(twin, into: &sink)
        }
        // Quiescent: no render runs between these calls (as at New Session).
        cleared.engine.clearFXTails()

        /// Track lane `lane` of `engine`'s chain on 4096 frames of silence:
        /// the peak output.
        func tailPeak(_ engine: SequencerEngine, lane: Int) -> Float {
            let n = Int(GDSP_MAX_FRAMES)
            var l = [Float](repeating: 0, count: n)
            var r = [Float](repeating: 0, count: n)
            engine.fxChain.process(lane: lane, left: &l, right: &r, count: n,
                                   stepSamples: SequencerPosition.stepSamples(bpm: 120),
                                   modulation: nil, voices: nil)
            return max(W.peak(l), W.peak(r))
        }
        for (track, type) in Self.reverbTracks {
            let lane = Self.index(track)
            let ringing = tailPeak(twin.engine, lane: lane)
            #expect(ringing > 1e-4, "\(track) (type \(type)): no tail to clear (\(ringing))")
            let left = tailPeak(cleared.engine, lane: lane)
            #expect(left == 0, "\(track) (type \(type)): \(left) after clearFXTails")
        }
    }

    @Test("a reverb send closed while stopped is settled by prepareTransport: the first block is dry")
    func sendClosedWhileStoppedSettles() {
        /// A kick-only rig; `reverb`: a Spring at MIX 1 on the kick. The
        /// kick lane is bypassed while stopped, then Play prepares.
        func rig(reverb: Bool) -> EngineRig {
            let rig = EngineRig { pv in pv.setStep(track: "kick", step: 0, active: true) }
            let engine = rig.engine
            W.editFX(engine, "kick") { $0.reverbType = reverb ? 2 : 0; $0.rvMix = 1 }
            engine.setFXBypassed(true, scope: .track("kick"))
            engine.prepareTransport(limiterCeiling: nil)
            return rig
        }
        let wet = rig(reverb: true)
        let dry = rig(reverb: false)
        let lane = Self.index("kick")
        let rv = wet.engine.fxChain.reverbs[lane]
        #expect(rv.sendTarget == 0, "the send is closed")
        #expect(rv.sendGain == 0, "the gate is settled closed before the first block (\(rv.sendGain))")
        #expect(wet.engine.fxChain.reverbProbe(lane: lane).sendCurrent == 0, "C++ gate settled")
        var a: (l: [Float], r: [Float]) = ([], [])
        var b: (l: [Float], r: [Float]) = ([], [])
        W.render(wet, into: &a)
        W.render(dry, into: &b)
        #expect(W.peak(a.l) > 0.01, "the first block is audible")
        #expect(W.bitIdentical(a, b), "the first block is not dry (\(W.peakDiffDB(a, b)) dB)")
        #expect(rv.sendGain == 0)
    }

    @Test("an export with every reverb type equals playback over the whole RING OUT file")
    func exportEqualsPlayback() {
        let rig = Self.makeRig()
        let engine = rig.engine
        let N = 16 * SequencerPosition.stepSamples(bpm: engine.patternView.pending.bpm)
        let snap = engine.makeExportSnapshot(dry: false)
        let file = OfflineRender.render(snap, trackIndices: Array(Const.tracks.indices), steps: 16,
                                        repetitions: 1, tail: .ringOut, output: .mix)[0]
        #expect(file.left.count > N + OfflineRender.ringOutHold(snap, pattern: snap.pattern),
                "a RING OUT tail")

        // Playback in whole 512-frame callbacks (CLAUDE.md gotcha "A
        // playback reference must render whole callbacks"). The callback
        // that reaches N publishes every step off, as the export swaps in
        // its silent copy there.
        let b = OfflineRender.blockSize
        let blocks = (file.left.count + b - 1) / b
        let pattern = CleanupRenderIdentityTests.guardPattern()
        var live: (l: [Float], r: [Float]) = ([], [])
        var rendered = 0
        for _ in 0..<blocks {
            if rendered < N && rendered + b >= N {
                engine.patternView.batch {
                    for track in pattern.tracks {
                        for (step, on) in track.steps.enumerated() where on {
                            engine.patternView.setStep(track: track.name, step: step, active: false)
                        }
                    }
                }
            }
            W.render(rig, into: &live)
            rendered += b
        }
        live = (Array(live.l[0..<file.left.count]), Array(live.r[0..<file.right.count]))
        #expect(W.peak(Array(live.l[0..<N])) > 0.01, "audible")
        #expect(W.peak(Array(file.left[N...])) > 1e-3, "the RING OUT tail is audible")
        let db = W.peakDiffDB((file.left, file.right), live)
        print("ReverbWiringCpp export vs playback (RING OUT, \(file.left.count) frames): peak diff \(db) dB")
        #expect(W.bitIdentical((file.left, file.right), live), "export vs playback \(db) dB")
    }

    @Test("the RING OUT hold reads the C++ FDN pre-delay while the send is open")
    func ringOutHoldUsesCppPredelay() {
        /// A rig with only an FDN at 80 ms pre-delay on the kick (no
        /// delays); `bypassed` closes the kick lane.
        func hold(bypassed: Bool) -> Int {
            let rig = EngineRig { pv in pv.setStep(track: "kick", step: 0, active: true) }
            let engine = rig.engine
            W.editFX(engine, "kick") { $0.reverbType = 1; $0.rvPredelay = 80 }
            if bypassed { engine.setFXBypassed(true, scope: .track("kick")) }
            let snap = engine.makeExportSnapshot(dry: false)
            let lane = Self.index("kick")
            #expect(snap.fxChain.reverbs[lane].type == 1)
            return OfflineRender.ringOutHold(snap, pattern: snap.pattern)
        }
        let predelay = Int(80.0 * Double(Const.sampleRate) / 1000)
        let open = hold(bypassed: false)
        let closed = hold(bypassed: true)
        #expect(open == OfflineRender.ringOutHold + predelay, "open: \(open)")
        #expect(closed == OfflineRender.ringOutHold, "bypassed: \(closed)")
    }
}
