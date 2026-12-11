import Testing
import Foundation
@testable import GroovyBox

/// Bit-identity guards for the audio-thread-safety item
/// (`docs/plans/2026-11-03-audio-thread-safety-plan.md`, Task 1): an offline
/// export through a full FX kit (every delay and reverb type in use, stutter,
/// crush, master filter, the analog master stages and an LFO on FX targets),
/// and a live render through `renderBlock` with a scripted sequence of UI
/// edits between blocks (FX controls, type swaps, PerBand bands, LFO config
/// and bindings, master params, bypass, rebuild, a pattern edit). The hashes
/// were first recorded on the base code before any hand-off change, then
/// re-recorded on purpose, each time in the named commit: 88558027 (the
/// PITCH delay redesign) and 054899aa (per-hit noise). They pin the render
/// from the last re-record on; a change that is not meant to change the
/// sound must keep them. Like the other identity guards they depend on the platform
/// libm, so an OS or toolchain update can move them with no code change.
@Suite("Hand-off render identity")
@MainActor
struct HandoffIdentityTests {
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }

    /// The FX kit both guards play (reused by the Task 9 stress test). Sets
    /// the UI state through `PatternView.setTrackFX`, pushes it with
    /// `applyAllTrackFX`, and un-bypasses the four analog master stages.
    static func fxKit(_ engine: SequencerEngine) {
        let pv = engine.patternView
        func edit(_ track: String, _ body: (inout TrackFXUIState) -> Void) {
            var s = pv.trackFX(track)
            body(&s)
            pv.setTrackFX(track, s)
        }
        edit("kick") { $0.delayType = 1; $0.reverbType = 1 }
        edit("snare") {
            $0.delayType = 3; $0.dlBands = 4; $0.reverbType = 5
            $0.stutterOn = true; $0.stutterLen = 2
            $0.crushOn = true; $0.crushRate = 4; $0.crushBits = 8
        }
        edit("hihat") { $0.delayType = 2; $0.reverbType = 2 }
        edit("clap") { $0.delayType = 4; $0.reverbType = 3 }
        edit("bass") { $0.delayType = 5; $0.reverbType = 6 }
        edit("openhat") { $0.reverbType = 4 }
        edit(PatternView.masterFXKey) {
            $0.filterOn = true; $0.filterType = 0; $0.filterFreq = 4000
        }
        engine.applyAllTrackFX()
        engine.setAnalogParams(["tape_bypass": 0, "xform_bypass": 0,
                                "valve_bypass": 0, "bus_bypass": 0])
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func offlineFXKitIdentity() {
        let lfo = LFO(enabled: true, rateHz: 1, shape: .sine)
        lfo.rateMode = .sync
        lfo.division = .quarter
        lfo.bindings = [
            LFOBinding(target: LFOTarget(trackIndex: Self.index("kick"), kind: .dlMix), amount: 0.4),
            LFOBinding(target: LFOTarget(trackIndex: Self.index("snare"), kind: .filterFreq), amount: 0.5),
            LFOBinding(target: LFOTarget(trackIndex: Self.index("bass"), kind: .gain), amount: 0.3),
        ]
        let b = CleanupRenderIdentityTests.render(output: .mix, lfos: [lfo], configure: Self.fxKit)
        CleanupRenderIdentityTests.expectAudible("fx kit", b)
        CleanupRenderIdentityTests.check("fx kit", b, 0x5ccb_9030_b779_2c85)
        HashPin.expectLegacyDifference("HandoffIdentityTests.offlineFXKitIdentity", new: b,
                                       oldHash: 0x01f7_ffb0_164b_c7f6, legacy: HashPin.legacy {
            CleanupRenderIdentityTests.render(output: .mix, lfos: [lfo], configure: Self.fxKit)
        })
    }

    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known
    /// issues), and for the send gate's portable ramp (FX to C++ item 2;
    /// figures in docs/plans/2026-12-10-fx-to-cpp-2-plan.md, "As built:
    /// portable send gate"): the snare bypass at block 52 ramps its delay and reverb
    /// gates. The swap itself moves this render by a last bit (-141 dB
    /// peak with the analog master stages bypassed); the master Tape,
    /// Transformer and Valve stages (20-30 Hz float32 high-pass biquads,
    /// with a large roundoff noise gain) amplify that last bit to about
    /// -83 dB, and it never reconverges (each stage alone: Tape -79.8,
    /// Transformer -82.4, Valve -83.5, Console Bus -133.6 dB). Reproduced
    /// and pinned by `legacyGateDifference`. Re-recorded for the portable
    /// soft clip (FX to C++ item 4, Task 2), pinned by `legacyMasterDifference`.
    @Test func liveEditScriptIdentity() {
        let r = Self.liveScript(analog: true)
        CleanupRenderIdentityTests.expectAudible("live edit script", [StereoBuffer(left: r.left, right: r.right, name: "mix")])
        // Every track sounds after its last edit (per-block track peaks).
        CleanupRenderIdentityTests.expectAudible("live edit script", Const.tracks.indices.map { t in
            let after = Array(r.peaks[t][(Self.lastEdit[Const.tracks[t]]! + 1)...])
            return StereoBuffer(left: after, right: after, name: Const.tracks[t])
        })
        // The added clap step plays: step 14 starts near block 150.7, and its
        // hit rises above the tail of the step 12 clap.
        let clap = r.peaks[Self.index("clap")]
        #expect(clap[151..<160].max()! > clap[140..<150].max()!, "the clap step added at block 118 plays")
        let h = FMBitIdentityTests.fnv(r.left + r.right)
        #expect(h == 0x5575_7bd1_32a7_9d72, "live edit script: got 0x\(String(h, radix: 16))")
    }

    /// The portable-ramp re-record, reproducible from the tree: the live
    /// script rendered with the gate before FX to C++ item 2 (the portable
    /// ramp), through the debug-only
    /// `FXSendGate.legacyVDSPForTesting` seam, against today's gate. With
    /// the analog master stages bypassed the swap is a last-bit change
    /// (measured -141 dB, bar -130 dB); with them on (the hashed render)
    /// it grows to about -83 dB (bar -75 dB). The renders must differ, so
    /// the seam really swapped the gate.
    ///
    /// The seam swaps only Swift gates, and the delays (and their gates)
    /// run in C++ since FX to C++ item 2, so the legacy render goes through
    /// the Swift reference FX (`setFXReferenceForTesting`): every delay and
    /// reverb gate is a Swift gate there. The reference render with today's
    /// gate equals the hashed C++ render bit for bit, so the difference is
    /// the gate swap alone.
    @Test func legacyGateDifference() {
        func peakDB(_ a: (left: [Float], right: [Float]), _ b: (left: [Float], right: [Float])) -> Double {
            var peak: Double = 0
            for i in a.left.indices {
                peak = max(peak, abs(Double(a.left[i]) - Double(b.left[i])),
                           abs(Double(a.right[i]) - Double(b.right[i])))
            }
            return peak == 0 ? -.infinity : 20 * log10(peak)
        }
        for analog in [true, false] {
            let new = Self.liveScript(analog: analog)
            let ref = Self.liveScript(analog: analog, reference: true)
            #expect(ref.left == new.left && ref.right == new.right,
                    "analog \(analog): the Swift reference differs from C++ by \(peakDB((new.left, new.right), (ref.left, ref.right))) dB")
            let old = FXSendGate.$legacyVDSPForTesting.withValue(true) {
                Self.liveScript(analog: analog, reference: true)
            }
            #expect(new.left.allSatisfy(\.isFinite) && old.left.allSatisfy(\.isFinite))
            let d = peakDB((new.left, new.right), (old.left, old.right))
            print("LEGACYGATE live edit script, analog stages \(analog ? "on" : "bypassed"): peak diff \(d) dB")
            #expect(d > -.infinity, "analog \(analog): the legacy seam changed nothing")
            #expect(d < (analog ? -75 : -130), "analog \(analog): old vs new gate \(d) dB")
        }
    }

    /// The FX to C++ item 4 re-record (Task 2), reproducible from the tree:
    /// the live script rendered with the Apple routines the master path used
    /// before item 4 (the soft clip's `vvtanhf` + `vDSP_vsmul`; the NY mix's
    /// `vDSP_vsma`, unused here at MIX 100%), through the debug-only
    /// `MasterLegacy.appleForTesting` seam (the engine, its chain and every
    /// rebuilt compressor created inside it), against today's portable soft
    /// clip. The Apple routines exist only in the Swift pass 4, so a chain
    /// created under the seam starts in `referenceMode` (DEBUG; the C++
    /// pass 4 asserts it never sees a latched seam), and the legacy render
    /// still hashes to the value recorded before the swap (`oldHash`). The
    /// soft clip is last, so nothing downstream amplifies the swap: bar
    /// -130 dB with the analog stages on and off.
    @Test func legacyMasterDifference() {
        for analog in [true, false] {
            let new = Self.liveScript(analog: analog)
            let old = MasterLegacy.$appleForTesting.withValue(true) { Self.liveScript(analog: analog) }
            #expect(new.left.allSatisfy(\.isFinite) && old.left.allSatisfy(\.isFinite))
            HashPin.expectLegacyDifference(
                "HandoffIdentityTests.liveEditScriptIdentity (analog \(analog ? "on" : "bypassed"))",
                new: [StereoBuffer(left: new.left, right: new.right)],
                oldHash: analog ? 0x5c83_020e_cd27_f9f0 : nil,
                legacy: [StereoBuffer(left: old.left, right: old.right)], bar: -130)
        }
    }

    /// Each track's last scripted edit (block index).
    static let lastEdit = ["kick": 20, "snare": 52, "hihat": 28, "openhat": 0, "clap": 118, "bass": 0]

    /// The live edit script: the FX kit, then scripted UI edits between
    /// 160 blocks of 512 frames. `analog: false` keeps the four analog
    /// master stages bypassed throughout (the tape bypass toggle at blocks
    /// 40 / 44 is skipped). `reference` renders the Swift reference FX
    /// (`setFXReferenceForTesting`, set before the kit) instead of C++.
    static func liveScript(analog: Bool, reference: Bool = false)
        -> (left: [Float], right: [Float], peaks: [[Float]]) {
        let pattern = CleanupRenderIdentityTests.guardPattern()
        let rig = AudioThreadSafetyTests.EngineRig { pv in
            for track in pattern.tracks {
                for (step, on) in track.steps.enumerated() where on {
                    pv.setStep(track: track.name, step: step, active: true)
                }
            }
        }
        let engine = rig.engine
        let pv = engine.patternView
        if reference { engine.setFXReferenceForTesting(true) }
        Self.fxKit(engine)
        if !analog {
            engine.setAnalogParams(["tape_bypass": 1, "xform_bypass": 1,
                                    "valve_bypass": 1, "bus_bypass": 1])
        }

        func editFX(_ track: String, _ body: (inout TrackFXUIState) -> Void) {
            var s = pv.trackFX(track)
            body(&s)
            pv.setTrackFX(track, s)
            engine.applyTrackFX(index: Self.index(track))
        }

        // 160 blocks of 512 frames is about 14.9 steps at 120 BPM (a step
        // is about 10.8 blocks), so every track plays after its last edit:
        // kick, snare and hihat at step 4 and later, openhat at 6 and 14,
        // the snare (bypassed at block 52) at 12, and the clap at 12 and at
        // the step 14 the pattern edit (block 118, adopted at step 11) adds.
        let frames = 512
        let blocks = 160
        var left: [Float] = []
        var right: [Float] = []
        var peaks = [[Float]](repeating: [], count: Const.tracks.count)
        left.reserveCapacity(blocks * frames)
        right.reserveCapacity(blocks * frames)
        for block in 0..<blocks {
            switch block {
            case 4: editFX("kick") { $0.filterOn = true; $0.filterFreq = 600 }
            case 8: editFX("snare") { $0.stutterLen = 4 }
            case 12: editFX("kick") { $0.delayType = 3 }
            case 16: editFX("kick") { $0.dlBands = 2 }
            case 20: editFX("kick") { $0.dlBands = 4 }
            case 24: editFX("hihat") { $0.reverbType = 6 }
            case 28:
                engine.lfos[0].bindings.append(
                    LFOBinding(target: LFOTarget(trackIndex: Self.index("hihat"), kind: .gain), amount: 0.2))
                engine.lfos[0].enabled = true
            case 32:
                engine.lfos[0].rateHz = 3
                engine.lfos[0].rateMode = .free
                engine.lfos[0].shape = .triangle
            case 36: engine.setDynamicsParams(["comp_threshold": -18])
            case 40: if analog { engine.setAnalogParams(["tape_bypass": 1]) }
            case 44: if analog { engine.setAnalogParams(["tape_bypass": 0]) }
            case 48: engine.rebuildMasterChain()
            case 52: engine.setFXBypassed(true, scope: .track("snare"))
            case 118: pv.setStep(track: "clap", step: 14, active: true)
            default: break
            }
            rig.render(frames: frames)
            left.append(contentsOf: UnsafeBufferPointer(start: rig.left, count: frames))
            right.append(contentsOf: UnsafeBufferPointer(start: rig.right, count: frames))
            for t in Const.tracks.indices { peaks[t].append(engine.meterState.readPeak(index: t)) }
            engine.pollAudioThread()
        }
        return (left, right, peaks)
    }
}
