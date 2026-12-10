import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 2, Task 9: the delays run in the C++ track-FX lanes of
/// the live engine and of every export. Live playback through the C++
/// lanes equals the Swift reference (`setFXReferenceForTesting`) bit for
/// bit across a type switch, a bypass and a band change; an export never
/// touches the live delay lines or gates; `clearFXTails` silences every
/// delay; an export equals playback.
@Suite("Delay wiring (C++ lanes)")
@MainActor
struct DelayWiringCppTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }

    /// The five tracks that carry a delay, one type each.
    static let delayTracks: [(track: String, type: Int)] =
        [("kick", 1), ("snare", 3), ("hihat", 2), ("clap", 4), ("bass", 5)]

    static func editFX(_ engine: SequencerEngine, _ track: String,
                       _ body: (inout TrackFXUIState) -> Void) {
        var s = engine.patternView.trackFX(track)
        body(&s)
        engine.patternView.setTrackFX(track, s)
        engine.applyTrackFX(index: index(track))
    }

    /// A rig on the guard pattern; `reference` renders the Swift reference
    /// FX. With `delays`, the five delay tracks get their types (Per-Band
    /// at 4 bands, every delay at MIX 0.6, feedback 0.5) and two LFOs move
    /// `dlMix`, `dlTime`, `dlBase` and `dlFreq`; without, the same LFOs
    /// and no delays.
    static func makeRig(reference: Bool, delays: Bool = true) -> EngineRig {
        let pattern = CleanupRenderIdentityTests.guardPattern()
        let rig = EngineRig { pv in
            for track in pattern.tracks {
                for (step, on) in track.steps.enumerated() where on {
                    pv.setStep(track: track.name, step: step, active: true)
                }
            }
        }
        let engine = rig.engine
        if reference { engine.setFXReferenceForTesting(true) }
        if delays {
            for (track, type) in delayTracks {
                var s = engine.patternView.trackFX(track)
                s.delayType = Double(type)
                s.dlMix = 0.6
                s.dlFeedback = 0.5
                if type == 3 { s.dlBands = 4 }
                engine.patternView.setTrackFX(track, s)
            }
        }
        engine.applyAllTrackFX()
        let l0 = engine.lfos[0], l1 = engine.lfos[1]
        l0.enabled = true
        l0.rateHz = 2
        l0.shape = .sine
        l0.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("kick"), kind: .dlMix), amount: 0.3),
            LFOBinding(target: LFOTarget(trackIndex: index("hihat"), kind: .dlTime), amount: 0.4),
        ]
        l1.enabled = true
        l1.rateHz = 3
        l1.shape = .triangle
        l1.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: index("snare"), kind: .dlBase), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: index("bass"), kind: .dlFreq), amount: 0.4),
        ]
        engine.prepareTransport(limiterCeiling: nil)
        return rig
    }

    /// One 512-frame callback, appended to `out`.
    static func render(_ rig: EngineRig, into out: inout (l: [Float], r: [Float])) {
        rig.render(frames: 512)
        out.l += UnsafeBufferPointer(start: rig.left, count: 512)
        out.r += UnsafeBufferPointer(start: rig.right, count: 512)
    }

    static func peakDiffDB(_ a: (l: [Float], r: [Float]), _ b: (l: [Float], r: [Float])) -> Double {
        guard a.l.count == b.l.count, a.r.count == b.r.count else { return .infinity }
        var d: Float = 0
        for i in a.l.indices { d = max(d, abs(a.l[i] - b.l[i])) }
        for i in a.r.indices { d = max(d, abs(a.r[i] - b.r[i])) }
        return d == 0 ? -.infinity : 20 * log10(Double(d))
    }

    static func peak(_ x: [Float]) -> Float { x.reduce(0) { max($0, abs($1)) } }

    /// Bit identity by bit pattern (as `TrackFXFidelity.compare`): Float
    /// `==` would call 0 and -0 equal and NaN unequal to itself.
    static func bitIdentical(_ a: [Float], _ b: [Float]) -> Bool {
        a.count == b.count && zip(a, b).allSatisfy { $0.bitPattern == $1.bitPattern }
    }

    static func bitIdentical(_ a: (l: [Float], r: [Float]), _ b: (l: [Float], r: [Float])) -> Bool {
        bitIdentical(a.l, b.l) && bitIdentical(a.r, b.r)
    }

    /// The live script: 300 callbacks of 512; at 60 the kick switches from
    /// Euclidean to Waveguide, at 100 the hihat lane is bypassed (its BBD
    /// send closes, the tail rings) and at 160 reopened, at 200 the snare's
    /// Per-Band goes from 4 to 2 bands.
    static func liveScript(_ rig: EngineRig, delays: Bool = true) -> (l: [Float], r: [Float]) {
        let engine = rig.engine
        var out: (l: [Float], r: [Float]) = ([], [])
        for block in 0..<300 {
            if delays {
                switch block {
                case 60: editFX(engine, "kick") { $0.delayType = 5 }
                case 100: engine.setFXBypassed(true, scope: .track("hihat"))
                case 160: engine.setFXBypassed(false, scope: .track("hihat"))
                case 200: editFX(engine, "snare") { $0.dlBands = 2 }
                default: break
                }
            }
            render(rig, into: &out)
            engine.pollAudioThread()
        }
        return out
    }

    @Test("live delays through the C++ lanes equal the Swift reference bit for bit")
    func liveDelaysMatchReference() {
        let cppRig = Self.makeRig(reference: false)
        let refRig = Self.makeRig(reference: true)
        let cpp = Self.liveScript(cppRig)
        let ref = Self.liveScript(refRig)
        #expect(Self.peak(cpp.l) > 0.01 && Self.peak(cpp.r) > 0.01, "audible")
        let db = Self.peakDiffDB(cpp, ref)
        print("DelayWiringCpp live script: peak diff \(db) dB")
        #expect(db <= -120, "\(db) dB against the Swift reference")
        #expect(Self.bitIdentical(cpp, ref), "not bit identical (\(db) dB)")

        // Non-vacuity: the reference engine's C++ delay stages never ran,
        // the C++ engine's ran on every delay lane; the delays change the
        // render.
        for (track, _) in Self.delayTracks {
            let lane = Self.index(track)
            #expect(refRig.engine.fxChain.delayProbe(lane: lane).processedFrames == 0,
                    "\(track): the reference engine's C++ delay ran")
            #expect(cppRig.engine.fxChain.delayProbe(lane: lane).processedFrames > 0,
                    "\(track): the C++ delay never ran")
        }
        #expect(cppRig.engine.fxChain.delays[Self.index("kick")].adoptedTypeForTesting == 5)
        #expect(cppRig.engine.fxChain.delays[Self.index("snare")].probe().bandCount == 2)
        let off = Self.liveScript(Self.makeRig(reference: false, delays: false), delays: false)
        let offDB = Self.peakDiffDB(cpp, off)
        #expect(offDB > -40, "the delays change the render by only \(offDB) dB")
    }

    @Test("a reference set after prepareTransport with a bypassed lane equals the C++ rig")
    func lateReferenceWithBypassedLane() {
        /// A C++ rig with the hihat bypassed before `prepareTransport`, so
        /// its C++ send gate is settled closed; `late` then switches to the
        /// Swift reference after that, as a test may.
        func rig(late: Bool) -> EngineRig {
            let r = Self.makeRig(reference: false)
            r.engine.setFXBypassed(true, scope: .track("hihat"))
            r.engine.prepareTransport(limiterCeiling: nil)
            if late { r.engine.setFXReferenceForTesting(true) }
            return r
        }
        let cppRig = rig(late: false)
        let refRig = rig(late: true)
        let lane = Self.index("hihat")
        #expect(cppRig.engine.fxChain.delayProbe(lane: lane).sendCurrent == 0, "C++ gate settled closed")
        #expect(refRig.engine.fxChain.delays[lane].sendGain == 0, "reference gate settled closed")
        var cpp: (l: [Float], r: [Float]) = ([], [])
        var ref: (l: [Float], r: [Float]) = ([], [])
        for block in 0..<200 {
            // Reopen mid-play: the tail and the gate ramp are compared too.
            if block == 120 {
                cppRig.engine.setFXBypassed(false, scope: .track("hihat"))
                refRig.engine.setFXBypassed(false, scope: .track("hihat"))
            }
            Self.render(cppRig, into: &cpp)
            Self.render(refRig, into: &ref)
        }
        #expect(Self.peak(cpp.l) > 0.01, "audible")
        let db = Self.peakDiffDB(cpp, ref)
        #expect(Self.bitIdentical(cpp, ref), "late reference vs C++ \(db) dB")
        // Non-vacuity: the reference's C++ delay never ran, the C++ rig's did.
        #expect(refRig.engine.fxChain.delayProbe(lane: lane).processedFrames == 0)
        #expect(cppRig.engine.fxChain.delayProbe(lane: lane).processedFrames > 0)
    }

    @Test("an export with RING OUT mid-play leaves the live delay lines and gates alone")
    func exportLeavesLiveDelaysAlone() {
        let a = Self.makeRig(reference: false)
        let b = Self.makeRig(reference: false)
        var outA: (l: [Float], r: [Float]) = ([], [])
        var outB: (l: [Float], r: [Float]) = ([], [])
        for block in 0..<120 {
            // A bypass mid-play, so a gate is closed (and its tail rings)
            // when the export runs.
            if block == 100 {
                a.engine.setFXBypassed(true, scope: .track("hihat"))
                b.engine.setFXBypassed(true, scope: .track("hihat"))
            }
            Self.render(a, into: &outA)
            Self.render(b, into: &outB)
        }
        #expect(Self.bitIdentical(outA, outB), "the twins agree before the export")

        let snap = a.engine.makeExportSnapshot(dry: false)
        let file = OfflineRender.render(snap, trackIndices: Array(Const.tracks.indices), steps: 16,
                                        repetitions: 1, tail: .ringOut, output: .mix)
        #expect(Self.peak(file[0].left) > 0.01, "the export is audible")
        #expect(snap.fxChain.delayProbe(lane: Self.index("kick")).processedFrames > 0,
                "the export ran its own C++ delays")

        let liveDelay = a.engine.fxChain.delays[Self.index("hihat")]
        #expect(liveDelay.sendTarget == 0, "the live hihat send stays closed")
        var nextA: (l: [Float], r: [Float]) = ([], [])
        var nextB: (l: [Float], r: [Float]) = ([], [])
        for _ in 0..<4 {
            Self.render(a, into: &nextA)
            Self.render(b, into: &nextB)
        }
        #expect(Self.peak(nextA.l) > 0.001, "the live callbacks after the export are audible")
        #expect(Self.bitIdentical(nextA, nextB),
                "the export changed the live render by \(Self.peakDiffDB(nextA, nextB)) dB")
        for (track, _) in Self.delayTracks {
            let lane = Self.index(track)
            let pa = a.engine.fxChain.delayProbe(lane: lane)
            let pb = b.engine.fxChain.delayProbe(lane: lane)
            #expect(pa.processedFrames == pb.processedFrames && pa.sendCurrent.bitPattern == pb.sendCurrent.bitPattern
                    && pa.sendTarget.bitPattern == pb.sendTarget.bitPattern, "\(track): the live delay lane moved")
        }
    }

    @Test("after clearFXTails every delay outputs silence for silent input")
    func clearFXTailsSilencesDelays() {
        let cleared = Self.makeRig(reference: false)
        let twin = Self.makeRig(reference: false)
        var sink: (l: [Float], r: [Float]) = ([], [])
        // 150 callbacks: past the clap's step 12 (about block 129).
        for _ in 0..<150 {
            Self.render(cleared, into: &sink)
            Self.render(twin, into: &sink)
        }
        // Quiescent: no render runs between these calls (as at New Pattern).
        cleared.engine.clearFXTails()

        /// Track lane `lane` of `engine`'s chain on 4 x 4096 frames of
        /// silence: the peak output.
        func tailPeak(_ engine: SequencerEngine, lane: Int) -> Float {
            let n = Int(GDSP_MAX_FRAMES)
            var p: Float = 0
            for _ in 0..<4 {
                var l = [Float](repeating: 0, count: n)
                var r = [Float](repeating: 0, count: n)
                engine.fxChain.process(lane: lane, left: &l, right: &r, count: n,
                                       stepSamples: SequencerPosition.stepSamples(bpm: 120),
                                       modulation: nil, voices: nil)
                p = max(p, Self.peak(l), Self.peak(r))
            }
            return p
        }
        for (track, type) in Self.delayTracks {
            let lane = Self.index(track)
            let ringing = tailPeak(twin.engine, lane: lane)
            #expect(ringing > 1e-4, "\(track) (type \(type)): no tail to clear (\(ringing))")
            let left = tailPeak(cleared.engine, lane: lane)
            #expect(left == 0, "\(track) (type \(type)): \(left) after clearFXTails")
        }
    }

    @Test("an export with every delay type equals playback from Play, RING OUT tail included")
    func exportEqualsPlayback() {
        let rig = Self.makeRig(reference: false)
        let engine = rig.engine
        let N = 16 * SequencerPosition.stepSamples(bpm: engine.patternView.pending.bpm)
        let snap = engine.makeExportSnapshot(dry: false)
        let file = OfflineRender.render(snap, trackIndices: Array(Const.tracks.indices), steps: 16,
                                        repetitions: 1, tail: .ringOut, output: .mix)[0]
        #expect(file.left.count > N + OfflineRender.ringOutHold, "a RING OUT tail")

        // Playback in whole 512-frame callbacks (CLAUDE.md gotcha "A
        // playback reference must render whole callbacks"). The callback
        // that reaches N publishes every step off, as the export swaps in
        // its silent copy there: pass 1 adopts it at the boundary at N, so
        // no new hit plays from there and the tails ring out.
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
            Self.render(rig, into: &live)
            rendered += b
        }
        live = (Array(live.l[0..<file.left.count]), Array(live.r[0..<file.right.count]))
        #expect(Self.peak(Array(live.l[0..<N])) > 0.01, "audible")
        // The tail rings: the delays are audible after the pattern ends.
        #expect(Self.peak(Array(file.left[N...])) > 1e-3, "the RING OUT tail is audible")
        let db = Self.peakDiffDB((file.left, file.right), live)
        print("DelayWiringCpp export vs playback (RING OUT, \(file.left.count) frames): peak diff \(db) dB")
        #expect(Self.bitIdentical((file.left, file.right), live), "export vs playback \(db) dB")
    }
}
