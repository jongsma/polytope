import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

/// FX to C++ item 4, Task 14: pass 4 (master lane FX, the master bus, the
/// soft clip, the master peaks and the copy to the device buffers) is one
/// C++ call in the live callback and in every export. Live playback through
/// it equals the Swift reference (`setFXReferenceForTesting`, which also
/// puts the master chain in `referenceMode`) bit for bit across a chain
/// rebuild, bypass toggles, preset switches, a NY mix change and a BPM
/// change; an export never touches the live bus; the stems soft clip is the
/// portable tanh; an export equals playback; the recording tap sees pass
/// 4's output.
@Suite("Master wiring (C++ pass 4)")
@MainActor
struct MasterWiringCppTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    typealias D = DelayWiringCppTests

    /// Every analog stage on at non-default params, the compressor engaged
    /// and the limiter driven (set through the engine's setters).
    static func masterOn(_ engine: SequencerEngine) {
        engine.setDynamicsParams(["comp_bypass": 0, "comp_threshold": -22, "comp_ratio": 6,
                                  "comp_attack": 2, "comp_release": 180, "comp_makeup": 3,
                                  "lim_ceiling": -1.5, "lim_drive": 4])
        engine.setAnalogParams(["tape_bypass": 0, "tape_drive": 2.2, "tape_head_bump": 4,
                                "tape_wow": 0.01, "tape_mix": 0.85, "tape_speed": 1,
                                "xform_bypass": 0, "xform_drive": 2.5, "xform_sat": 0.6, "xform_core": 1,
                                "valve_bypass": 0, "valve_drive": 3, "valve_bias": 0.6, "valve_tube": 2,
                                "valve_mix": 0.9,
                                "bus_bypass": 0, "bus_drive": 1.2, "bus_asym": 0.15, "bus_channels": 24,
                                "bus_air_gain": 3])
    }

    /// The four analog stages bypassed (the non-vacuity control).
    static func analogOff(_ engine: SequencerEngine) {
        engine.setAnalogParams(["tape_bypass": 1, "xform_bypass": 1, "valve_bypass": 1, "bus_bypass": 1])
    }

    /// Master lane filter and stutter on.
    static func masterLaneFX(_ engine: SequencerEngine) {
        var m = engine.patternView.trackFX(PatternView.masterFXKey)
        m.filterOn = true
        m.filterFreq = 2400
        m.stutterOn = true
        m.stutterLen = 3
        engine.patternView.setTrackFX(PatternView.masterFXKey, m)
    }

    /// A guard-pattern rig with the master bus on, the master lane FX on;
    /// `reference` renders the Swift reference (track FX and master).
    static func makeRig(reference: Bool, analog: Bool = true) -> EngineRig {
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
        #expect(engine.masterBusChain.referenceMode == reference)
        masterOn(engine)
        if !analog { analogOff(engine) }
        masterLaneFX(engine)
        engine.applyAllTrackFX()
        engine.prepareTransport(limiterCeiling: nil)
        return rig
    }

    /// The live script: 300 callbacks of 512 with the master discontinuities.
    static func liveScript(_ rig: EngineRig, analog: Bool = true) -> (l: [Float], r: [Float]) {
        let engine = rig.engine
        var out: (l: [Float], r: [Float]) = ([], [])
        for block in 0..<300 {
            switch block {
            case 50: engine.rebuildMasterChain()
            case 100: if analog { engine.setAnalogParams(["valve_bypass": 1]) }
            case 140: if analog { engine.setAnalogParams(["valve_bypass": 0]) }
            case 180: engine.setAnalogParams(["xform_core": 3, "tape_speed": 0])
            case 200: engine.setDynamicsParams(["comp_mix": 0.6])
            case 240: engine.setBPM(97)
            default: break
            }
            D.render(rig, into: &out)
            engine.pollAudioThread()
        }
        return out
    }

    @Test("live pass 4 through C++ equals the Swift reference bit for bit")
    func liveMasterMatchesReference() {
        let cppRig = Self.makeRig(reference: false)
        let refRig = Self.makeRig(reference: true)
        let cpp = Self.liveScript(cppRig)
        let ref = Self.liveScript(refRig)
        #expect(D.peak(cpp.l) > 0.01 && D.peak(cpp.r) > 0.01, "audible")
        #expect(cpp.l.allSatisfy(\.isFinite) && cpp.r.allSatisfy(\.isFinite))
        let db = D.peakDiffDB(cpp, ref)
        print("MasterWiringCpp live script: peak diff \(db) dB")
        #expect(db <= -120, "\(db) dB against the Swift reference")
        #expect(D.bitIdentical(cpp, ref), "not bit identical (\(db) dB)")

        // Non-vacuity: the reference engine's C++ bus never ran, the C++
        // engine's did; the master lane's C++ stutter moved only on the C++
        // side; the analog stages change the render.
        #expect(refRig.engine.masterBusChain.busProbe().processedFrames == 0,
                "the reference engine's C++ master bus ran")
        #expect(cppRig.engine.masterBusChain.busProbe().processedFrames == 300 * 512,
                "the C++ engine's master bus did not run every frame")
        let refLane = refRig.engine.fxChain.cppProbe(lane: TrackFXChain.masterLane)
        let cppLane = cppRig.engine.fxChain.cppProbe(lane: TrackFXChain.masterLane)
        #expect(refLane.stutterCaptureCount == 0 && !refLane.stutterCaptured,
                "the reference engine's C++ master lane moved")
        #expect(cppLane.stutterCaptureCount != 0 || cppLane.stutterCaptured,
                "the C++ engine's master lane never moved")
        let bypassed = Self.liveScript(Self.makeRig(reference: false, analog: false), analog: false)
        let dOff = D.peakDiffDB(cpp, bypassed)
        print("MasterWiringCpp live script: analog on vs bypassed \(dOff) dB")
        #expect(dOff > -40, "the analog stages do not change the render (\(dOff) dB)")
    }

    @Test("an export with a rebuild queued leaves the live master bus alone")
    func exportLeavesLiveMasterAlone() {
        let rig = Self.makeRig(reference: false)
        let twin = Self.makeRig(reference: false)
        var a: (l: [Float], r: [Float]) = ([], [])
        var b: (l: [Float], r: [Float]) = ([], [])
        for _ in 0..<80 {
            D.render(rig, into: &a)
            D.render(twin, into: &b)
        }
        // A rebuild queued on both (published, not yet adopted).
        rig.engine.rebuildMasterChain()
        twin.engine.rebuildMasterChain()
        let before = rig.engine.masterBusChain.busProbe()
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let file = OfflineRender.render(snap, trackIndices: OfflineRenderTests.all, steps: 16,
                                        repetitions: 1, tail: .ringOut, output: .mix)
        #expect(D.peak(file[0].left) > 0.01, "the export is audible")
        #expect(snap.masterBusChain.busProbe().processedFrames > 0, "the export's C++ bus ran")
        #expect(snap.masterBusChain.busProbe().unit != before.unit, "the export has its own unit")
        let after = rig.engine.masterBusChain.busProbe()
        #expect(after.unit == before.unit && after.processedFrames == before.processedFrames
                && after.appliedChainGen == before.appliedChainGen,
                "the export touched the live bus")
        withUnsafeBytes(of: before.appliedResetGen) { x in
            withUnsafeBytes(of: after.appliedResetGen) { y in #expect(Array(x) == Array(y)) }
        }
        withUnsafeBytes(of: before.appliedBypass) { x in
            withUnsafeBytes(of: after.appliedBypass) { y in #expect(Array(x) == Array(y)) }
        }
        for _ in 0..<40 {
            D.render(rig, into: &a)
            D.render(twin, into: &b)
        }
        #expect(D.peak(Array(a.l.suffix(40 * 512))) > 0.01, "audible after the export")
        #expect(D.bitIdentical(a, b), "the export changed the live render (\(D.peakDiffDB(a, b)) dB)")
        #expect(rig.engine.masterBusChain.busProbe().unit == rig.engine.masterBusChain.latestUnitForTesting?.handle,
                "the queued rebuild plays after the export")
    }

    @Test("a stem export soft clips each stem with the portable tanh")
    func stemsUsePortableSoftClip() {
        let rig = Self.makeRig(reference: false)
        // Hot stems, so the soft clip bends them.
        for track in Const.tracks {
            OfflineRenderTests.editFX(rig.engine, track) { $0.crushOn = true; $0.crushBits = 3 }
        }
        rig.engine.applyAllTrackFX()
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let pattern = snap.pattern
        let tracks = Array(Const.tracks.indices)
        let pass = OfflineRender.Pass(snapshot: snap, pattern: pattern, tracks: tracks, output: .stems,
                                      stepSamples: SequencerPosition.stepSamples(bpm: pattern.bpm),
                                      progress: nil)
        let n = OfflineRender.blockSize
        var peak: Float = 0
        var libmDiffers = false
        for block in 0..<120 {
            pass.block(frames: n)
            let lanes = tracks.map { pass.trackBuffers.copy(track: $0, frames: n) }
            let start = pass.recordedCount
            pass.record(count: n)
            for (i, t) in tracks.enumerated() {
                let after = pass.trackBuffers.copy(track: t, frames: n)
                #expect(D.bitIdentical(after.l, lanes[i].l) && D.bitIdentical(after.r, lanes[i].r),
                        "block \(block) lane \(t): record clipped the lane buffer in place")
            }
            for (i, lane) in lanes.enumerated() {
                let wantL = lane.l.map { PortableTanh.tanh($0) * Const.softClipCeiling }
                let wantR = lane.r.map { PortableTanh.tanh($0) * Const.softClipCeiling }
                let gotL = Array(pass.recordedL[i][start..<(start + n)])
                let gotR = Array(pass.recordedR[i][start..<(start + n)])
                #expect(D.bitIdentical(gotL, wantL) && D.bitIdentical(gotR, wantR),
                        "block \(block) stem \(i): not the portable soft clip")
                peak = max(peak, D.peak(lane.l), D.peak(lane.r))
                if !libmDiffers {
                    libmDiffers = zip(gotL, lane.l).contains { $0.bitPattern != (tanh($1) * Const.softClipCeiling).bitPattern }
                }
            }
        }
        #expect(peak > 0.5, "the stems are hot (peak \(peak))")
        #expect(libmDiffers, "no sample tells the portable tanh from libm's: the check is vacuous")
    }

    @Test("an export with the master bus on equals playback bit for bit")
    func exportEqualsPlayback() {
        let rig = OfflineRenderTests.makeRig(hits: ["kick": [0, 4, 8, 12], "snare": [4, 12],
                                                    "hihat": [0, 2, 4, 6, 8, 10, 12, 14], "bass": [0, 6, 10]]) { e in
            Self.masterOn(e)
            Self.masterLaneFX(e)
        }
        let N = 16 * OfflineRenderTests.stepSamples(rig)
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let file = OfflineRender.render(snap, trackIndices: OfflineRenderTests.all, steps: 16,
                                        repetitions: 1, tail: .ringOut, output: .mix)[0]
        let live = OfflineRenderTests.playback(rig, samples: N)
        #expect(file.left.count > N)
        #expect(D.peak(live.l) > 0.01, "audible")
        let f = (l: Array(file.left[0..<N]), r: Array(file.right[0..<N]))
        #expect(D.bitIdentical(f, live), "export differs from playback by \(D.peakDiffDB(f, live)) dB")
        #expect(snap.masterBusChain.busProbe().processedFrames > 0, "the export's C++ bus ran")
        #expect(rig.engine.masterBusChain.busProbe().processedFrames > 0, "the live C++ bus ran")
        // An analog stage ran on both sides, not only the bus.
        let valve = MasterChainFidelityTests.valveIdx
        #expect(snap.masterBusChain.stageProbe(valve).type == Int32(GDSP_MASTER_VALVE))
        #expect(snap.masterBusChain.stageProbe(valve).processedFrames > 0, "the export's Valve stage ran")
        #expect(rig.engine.masterBusChain.stageProbe(valve).processedFrames > 0, "the live Valve stage ran")
    }

    @Test("the recording tap captures pass 4's output times the master volume")
    func recordingTapSeesPass4Output() {
        let rig = Self.makeRig(reference: false)
        let engine = rig.engine
        engine.masterVolume = 0.7
        engine.recordingTap.request(true)
        var out: (l: [Float], r: [Float]) = ([], [])
        for _ in 0..<40 { D.render(rig, into: &out) }
        let got = RecordingTapTests.read(engine.recordingTap, max: 40 * 512)
        #expect(got.l.count == 40 * 512)
        #expect(D.peak(out.l) > 0.01, "audible")
        #expect(D.bitIdentical(got.l, out.l.map { $0 * 0.7 }) && D.bitIdentical(got.r, out.r.map { $0 * 0.7 }),
                "the tap is not the device buffers times the master volume")
        #expect(engine.masterBusChain.busProbe().processedFrames == 40 * 512)
    }
}
