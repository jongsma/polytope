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
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2).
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
        // Re-pinned for the exact ramps (clean-up B, quirk 4; was
        // 0x5ccb_9030_b779_2c85) and for the portable tanh, sin, cos and
        // exp2 (quirk 2; was 0x3726_8218_7aa4_a842), and for the portable
        // log10, 10^x, sin and exp of the master path (quirk 2, second
        // half; was 0x4263_c9e5_d40d_6298), and for the portable reverb
        // tanh and sins (portable libm follow-up Task 7; was
        // 0x58a1_da68_7956_171d), and for the filter's portable sample math
        // (Task 10; was 0x6a96_7ffb_5930_7c33).
        CleanupRenderIdentityTests.check("fx kit", b, 0x8c48_7f9c_1509_43e2)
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
    /// Transformer -82.4, Valve -83.5, Console Bus -133.6 dB). Re-recorded
    /// for the portable soft clip (FX to C++ item 4, Task 2), and for the
    /// portable tanh of the master stages (clean-up B, quirk 2; was
    /// 0x5575_7bd1_32a7_9d72), and for the portable log10, 10^x, sin and exp
    /// of the master path (quirk 2, second half; was 0x1dd9_867c_7909_2c16),
    /// and for the portable reverb tanh and sins (portable libm follow-up
    /// Task 7; was 0x8b90_5636_5a85_73ce), and for the filter's portable
    /// sample math (Task 10; was 0x807a_0f18_ae02_f5e2).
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
        #expect(h == 0xe5c5_02a4_994c_7160, "live edit script: got 0x\(String(h, radix: 16))")
        EngineFixture.expectLive("liveEditScriptIdentity/live", cpp: (r.left, r.right),
                                 schedule: r.schedule, description: "the Handoff live edit script, analog on")
    }

    /// Each track's last scripted edit (block index).
    static let lastEdit = ["kick": 20, "snare": 52, "hihat": 28, "openhat": 0, "clap": 118, "bass": 0]

    /// The live edit script: the FX kit, then scripted UI edits between
    /// 160 blocks of 512 frames. `analog: false` keeps the four analog
    /// master stages bypassed throughout (the tape bypass toggle at blocks
    /// 40 / 44 is skipped).
    static func liveScript(analog: Bool)
        -> (left: [Float], right: [Float], peaks: [[Float]], schedule: FixtureSchedule) {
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
        var schedule = FixtureSchedule()
        for block in 0..<blocks {
            var edited = true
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
            default: edited = false
            }
            schedule.block(frames: frames, adopts: block == 0 ? "guard pattern;fxKit;analog=\(analog)" : nil,
                           flags: edited ? "edit \(block)" : "")
            rig.render(frames: frames)
            left.append(contentsOf: UnsafeBufferPointer(start: rig.left, count: frames))
            right.append(contentsOf: UnsafeBufferPointer(start: rig.right, count: frames))
            for t in Const.tracks.indices { peaks[t].append(engine.meterState.readPeak(index: t)) }
            engine.pollAudioThread()
        }
        return (left, right, peaks, schedule)
    }
}
