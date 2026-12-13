import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// The C++ track-FX chain wired into passes 3 and 4 (FX to C++ item 1,
/// Task 6): the live engine renders filter, crush and stutter through
/// `TrackFXChain`, pinned by its `engine` fixture; an export runs its own
/// chain, and `clearFXTails` restarts every lane's stutter.
@Suite("Track FX wiring")
@MainActor
struct TrackFXWiringTests {
    typealias O = OfflineRenderTests
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static let kick = O.index("kick"), snare = O.index("snare"), hihat = O.index("hihat")
    static let master = TrackFXChain.masterLane

    /// The `CleanupRenderIdentityTests` guard pattern's hits.
    static var guardHits: [String: [Int]] {
        var hits: [String: [Int]] = [:]
        for t in CleanupRenderIdentityTests.guardPattern().tracks {
            hits[t.name] = t.steps.enumerated().compactMap { $0.element ? $0.offset : nil }
        }
        return hits
    }

    /// Guard-pattern rig. `fx`: crush and stutter on snare, hihat, kick
    /// (crush only) and the master, an LFO on the kick's crushBits and the
    /// hihat's stutterLen, a filter on the snare moved by a trigger
    /// envelope from the kick (the `voices != NULL` filter branch).
    static func rig(fx: Bool = true) -> EngineRig {
        let rig = O.makeRig(hits: guardHits) { e in
            O.editFX(e, "snare") {
                $0.filterOn = true; $0.filterType = 0; $0.filterFreq = 1200; $0.filterRes = 4
                guard fx else { return }
                $0.crushOn = true; $0.crushRate = 4; $0.crushBits = 8
                $0.stutterOn = true; $0.stutterLen = 3
            }
            guard fx else { return }
            O.editFX(e, "kick") { $0.crushOn = true; $0.crushRate = 2; $0.crushBits = 12 }
            O.editFX(e, "hihat") {
                $0.crushOn = true; $0.crushRate = 44; $0.crushBits = 5
                $0.stutterOn = true; $0.stutterLen = 2
            }
            O.editFX(e, PatternView.masterFXKey) {
                $0.crushOn = true; $0.crushRate = 3; $0.crushBits = 10
                $0.stutterOn = true; $0.stutterLen = 4
            }
            e.lfos[0].rateHz = 2
            e.lfos[0].shape = .sine
            O.bind(e.lfos[0], track: "kick", .crushBits, amount: 0.3)
            O.bind(e.lfos[0], track: "hihat", .stutterLen, amount: 0.3)
            let env = e.envelopes[0]
            TriggerEnvelope.batch(e.envelopes) {
                env.trigger = kick
                env.attackMs = 0
                env.decayMs = 120
                env.bindings = [LFOBinding(target: LFOTarget(trackIndex: snare, kind: .filterFreq),
                                           amount: 0.5)]
            }
            e.resolveSynthSlots()
        }
        return rig
    }

    /// `blocks` callbacks of 512 with the live edits of the wiring test:
    /// a hihat LEN change at 50, the snare lane bypassed at 80 and back
    /// at 120.
    static func play(_ rig: EngineRig, blocks: Int = 200) -> (l: [Float], r: [Float]) {
        var schedule = FixtureSchedule()
        return play(rig, blocks: blocks, schedule: &schedule)
    }

    /// `play`, recording the `engine` fixture schedule it ran (one block
    /// per callback, each edit a flag).
    static func play(_ rig: EngineRig, blocks: Int = 200, schedule: inout FixtureSchedule) -> (l: [Float], r: [Float]) {
        var l: [Float] = [], r: [Float] = []
        schedule = FixtureSchedule()
        for b in 0..<blocks {
            var flags = ""
            switch b {
            case 50:
                O.editFX(rig.engine, "hihat") { $0.stutterLen = 4 }
                rig.engine.applyTrackFX(index: hihat)
                flags = "hihat stutterLen=4"
            case 80: rig.engine.setFXBypassed(true, scope: .track("snare")); flags = "bypass snare"
            case 120: rig.engine.setFXBypassed(false, scope: .track("snare")); flags = "unbypass snare"
            default: break
            }
            schedule.block(frames: 512, adopts: b == 0 ? "TrackFXWiringTests.rig" : nil, flags: flags)
            rig.render(frames: 512)
            l += UnsafeBufferPointer(start: rig.left, count: 512)
            r += UnsafeBufferPointer(start: rig.right, count: 512)
        }
        return (l, r)
    }

    static func moved(_ p: FXAudioSnapshot) -> Bool {
        p.crushCounter != 0 || p.stutterCaptureCount != 0 || p.stutterCaptured
    }

    @Test("live crush and stutter through the C++ chain match the engine fixture")
    func liveCrushStutterMatchesReference() {
        let cppRig = Self.rig()
        var schedule = FixtureSchedule()
        let cpp = Self.play(cppRig, schedule: &schedule)
        EngineFixture.expectLive("liveCrushStutterMatchesReference/live", cpp: cpp, schedule: schedule,
                                 description: "live crush and stutter, a stutter edit and a snare bypass")
        #expect(O.peak(cpp.l[...]) > 0.01, "the render is silent")

        // Non-vacuity (a): the C++ lanes really moved.
        for lane in [Self.snare, Self.hihat, Self.master] {
            #expect(Self.moved(cppRig.engine.fxChain.cppProbe(lane: lane)), "C++ lane \(lane)")
        }
        // (b): the FX really engaged.
        let off = Self.play(Self.rig(fx: false))
        #expect(O.maxDiff(cpp.l, off.l) > 1e-3, "crush and stutter change nothing")
    }

    @Test("an export runs its own chain and leaves the live crush and stutter state alone")
    func exportLeavesLiveFXStateAlone() {
        let rig = Self.rig()
        let twin = Self.rig()
        for _ in 0..<30 { rig.render(frames: 512); twin.render(frames: 512) }
        let tracks = rig.engine.testTrackFXStatesAudio
        let master = rig.engine.testMasterFXStateAudio
        #expect(tracks.contains { Self.moved($0) } && Self.moved(master))

        let file = O.export(rig, tail: .ringOut)[0]
        #expect(O.peak(file.left[...]) > 0.01)
        #expect(rig.engine.testTrackFXStatesAudio == tracks)
        #expect(rig.engine.testMasterFXStateAudio == master)

        rig.render(frames: 512)
        twin.render(frames: 512)
        #expect(Array(UnsafeBufferPointer(start: rig.left, count: 512))
                == Array(UnsafeBufferPointer(start: twin.left, count: 512)))
        #expect(Array(UnsafeBufferPointer(start: rig.right, count: 512))
                == Array(UnsafeBufferPointer(start: twin.right, count: 512)))
    }

    @Test("clearFXTails restarts every lane's stutter and leaves crush alone")
    func clearFXTailsRestartsStutter() {
        let rig = Self.rig()
        for _ in 0..<60 { rig.render(frames: 512) }
        let lanes = Array(0..<TrackFXChain.laneCount)
        let before = lanes.map { rig.engine.fxChain.probe(lane: $0) }
        #expect(before[Self.snare].stutterCaptured || before[Self.snare].stutterCaptureCount > 0)
        #expect(before[Self.master].stutterCaptured || before[Self.master].stutterCaptureCount > 0)
        rig.engine.clearFXTails()
        for lane in lanes {
            let p = rig.engine.fxChain.probe(lane: lane)
            #expect(!p.stutterCaptured && p.stutterCaptureCount == 0 && p.stutterPos == 0, "lane \(lane)")
            #expect(p.crushCounter == before[lane].crushCounter, "lane \(lane)")
            #expect(p.controls == before[lane].controls, "lane \(lane)")
        }
    }
}
