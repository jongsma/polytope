import Testing
import Foundation
@testable import GroovyBox

/// Export length (Done when 2): Longest track is the master length, Full
/// cycle the lcm of the master and the keep-running lengths (plus the
/// groove period 16 when the groove is not Straight), REPEAT multiplies
/// either, and Full cycle is unavailable past 10 minutes (R11, R12).
@Suite("Export length")
@MainActor
struct ExportLengthTests {
    static let kick = 0, snare = 1, hihat = 2

    /// Kick 7, snare 35, hihat 64, each with hits, all keep running; the
    /// other tracks at 16; BPM 120, `groove` as given.
    static func pattern7_35_64(groove: String = "Swing 65%") -> SequencerPattern {
        var p = SequencerPattern()
        p.setGroove(groove)
        p.tracks[kick].length = 7
        p.tracks[snare].length = 35
        p.tracks[hihat].length = 64
        for t in [kick, snare, hihat] {
            p.tracks[t].engine = PitchSweepDrum()
            p.tracks[t].steps[0] = true
            p.tracks[t].steps[3] = true
        }
        return p
    }

    /// Every track at `length`, then the listed overrides; Straight groove.
    static func pattern(all length: Int, _ overrides: [Int: Int] = [:],
                        groove: String = "Straight") -> SequencerPattern {
        var p = SequencerPattern(trackLength: length)
        p.setGroove(groove)
        for (t, n) in overrides { p.tracks[t].length = n }
        return p
    }

    static func renderMix(_ p: SequencerPattern, _ choice: ExportLengthChoice,
                          repetitions: Int) -> StereoBuffer {
        let snap = ExportTestSupport.snapshot(pattern: p, dry: true)
        return OfflineRender.render(snap, trackIndices: [kick, snare, hihat], length: choice,
                                    repetitions: repetitions, tail: .loop, output: .mix)[0]
    }

    static let stepSamples120 = SequencerPosition.stepSamples(bpm: 120)

    @Test func choiceNames() {
        #expect(ExportLengthChoice.longestTrack.displayName == "Longest track")
        #expect(ExportLengthChoice.fullCycle.displayName == "Full cycle")
        #expect(ExportLengthChoice.allCases == [.longestTrack, .fullCycle])
    }

    @Test func longestTrackIs64() {
        let p = Self.pattern7_35_64()
        #expect(ExportLength.steps(.longestTrack, p) == 64)
        let mix = Self.renderMix(p, .longestTrack, repetitions: 1)
        #expect(mix.left.count == Self.stepSamples120 * 64)
        #expect(mix.right.count == Self.stepSamples120 * 64)
        #expect(mix.left.contains { abs($0) > 0.001 }, "render must be audible")
    }

    @Test func longestRepeat2Is128() {
        let mix = Self.renderMix(Self.pattern7_35_64(), .longestTrack, repetitions: 2)
        #expect(mix.left.count == Self.stepSamples120 * 128)
    }

    @Test func fullCycleIs2240() {
        #expect(ExportLength.fullCycleSteps(Self.pattern7_35_64(groove: "Straight")) == 2240)
        #expect(ExportLength.fullCycleSteps(Self.pattern7_35_64(groove: "Swing 65%")) == 2240)
        #expect(ExportLength.steps(.fullCycle, Self.pattern7_35_64()) == 2240)
    }

    @Test func fullCycleWhenShortTracksReset() {
        var p = Self.pattern7_35_64()
        p.tracks[Self.kick].resetAtMaster = true
        p.tracks[Self.snare].resetAtMaster = true
        #expect(ExportLength.fullCycleSteps(p) == 64)
    }

    /// The groove adds its real repeat period: every shipped swing style
    /// repeats every 2 steps ([0, x, 0, x]), Straight every 1.
    @Test func fullCycleAddsGroovePeriod() {
        var p = Self.pattern(all: 7, groove: "Straight")
        p.tracks[Self.kick].steps[0] = true
        #expect(ExportLength.fullCycleSteps(p) == 7)
        for style in ["Swing 55%", "Swing 65%", "Shuffle"] {
            p.setGroove(style)
            #expect(ExportLength.groovePeriod(p.grooveOffsets) == 2, "\(style)")
            #expect(ExportLength.fullCycleSteps(p) == 14, "\(style)")
        }
        // A groove repeating every 4 steps: lcm(7, 4) = 28.
        p.grooveOffsets = (0..<Const.maxSteps).map { [0.0, 0.1, 0.0, 0.2][$0 % 4] }
        #expect(ExportLength.groovePeriod(p.grooveOffsets) == 4)
        #expect(ExportLength.fullCycleSteps(p) == 28)
        // Repeating only every 16: lcm(7, 16) = 112.
        p.grooveOffsets = (0..<Const.maxSteps).map { $0 % 16 == 15 ? 0.1 : 0 }
        #expect(ExportLength.fullCycleSteps(p) == 112)
        p.setGroove("Straight")
        #expect(ExportLength.groovePeriod(p.grooveOffsets) == 1)
    }

    /// Ruling (fix round 1): an empty keep-running track does not stretch
    /// Full cycle; one hit within its length brings it in.
    @Test func fullCycleIgnoresEmptyTracks() {
        let openhat = 3
        var p = Self.pattern7_35_64()
        p.tracks[openhat].length = 13
        #expect(ExportLength.fullCycleSteps(p) == 2240)
        // A hit past its length is hidden: still empty.
        p.tracks[openhat].steps[20] = true
        #expect(ExportLength.fullCycleSteps(p) == 2240)
        p.tracks[openhat].steps[5] = true
        #expect(ExportLength.fullCycleSteps(p) == 29120)
        // Stem hits count for a multi-stem row.
        p.tracks[openhat].steps = [Bool](repeating: false, count: Const.maxSteps)
        var stem = [Bool](repeating: false, count: Const.maxSteps)
        stem[2] = true
        p.tracks[openhat].stemB = stem
        #expect(ExportLength.fullCycleSteps(p) == 29120)
    }

    /// Muted and solo-hidden tracks never trigger or choke, so they do not
    /// stretch Full cycle.
    @Test func fullCycleIgnoresInaudibleTracks() {
        var p = Self.pattern7_35_64()
        p.tracks[Self.kick].length = 9
        #expect(ExportLength.fullCycleSteps(p) == 20160)
        p.tracks[Self.kick].muted = true
        #expect(ExportLength.fullCycleSteps(p) == 2240)
        p.tracks[Self.kick].muted = false
        p.tracks[Self.hihat].soloed = true
        p.tracks[Self.snare].soloed = true
        #expect(ExportLength.fullCycleSteps(p) == 2240)
        p.tracks[Self.kick].soloed = true
        #expect(ExportLength.fullCycleSteps(p) == 20160)
    }

    @Test func resolvedFallsBackOverCap() {
        let p = Self.pattern7_35_64()
        #expect(ExportLength.resolved(.fullCycle, p, repetitions: 2) == .fullCycle)
        #expect(ExportLength.resolved(.fullCycle, p, repetitions: 3) == .longestTrack)
        #expect(ExportLength.resolved(.longestTrack, p, repetitions: 16) == .longestTrack)
    }

    /// RING OUT through the overload: the chosen length plus the tail.
    @Test func ringOutAddsTailToChosenLength() {
        var p = Self.pattern(all: 4, [Self.kick: 3])
        p.tracks[Self.kick].engine = PitchSweepDrum()
        p.tracks[Self.kick].steps[2] = true   // plays at elapsed 2, 5, 8, 11 (the last step)
        let n = Self.stepSamples120 * 12
        func ringOut(_ render: (ExportSnapshot) -> [StereoBuffer]) -> StereoBuffer {
            render(ExportTestSupport.snapshot(pattern: p, dry: false))[0]
        }
        let viaChoice = ringOut {
            OfflineRender.render($0, trackIndices: [Self.kick], length: .fullCycle,
                                 repetitions: 1, tail: .ringOut, output: .mix)
        }
        let viaSteps = ringOut {
            OfflineRender.render($0, trackIndices: [Self.kick], steps: 12,
                                 repetitions: 1, tail: .ringOut, output: .mix)
        }
        #expect(viaChoice.left.count > n, "the tail runs past the chosen length")
        #expect(viaChoice.left.count <= n + OfflineRender.ringOutCapSeconds * Const.sampleRate)
        #expect(viaChoice.left.count == viaSteps.left.count)
        #expect(viaChoice.left == viaSteps.left)
    }

    @Test func fullCycleRenderUsesCycle() {
        var p = Self.pattern(all: 4, [Self.kick: 3])
        p.tracks[Self.kick].engine = PitchSweepDrum()
        p.tracks[Self.kick].steps[0] = true
        #expect(ExportLength.fullCycleSteps(p) == 12)
        let mix = Self.renderMix(p, .fullCycle, repetitions: 1)
        #expect(mix.left.count == Self.stepSamples120 * 12)
        #expect(mix.left.contains { abs($0) > 0.001 }, "render must be audible")
        // A LOOP render (FX on) has the same length.
        let snap = ExportTestSupport.snapshot(pattern: p, dry: false)
        let loop = OfflineRender.render(snap, trackIndices: [Self.kick], length: .fullCycle,
                                        repetitions: 1, tail: .loop, output: .mix)[0]
        #expect(loop.left.count == Self.stepSamples120 * 12)
    }

    @Test func fullCycleCap() {
        let p = Self.pattern7_35_64()
        #expect(Self.stepSamples120 == 5513)
        #expect(5513 * 4480 <= ExportLength.fullCycleCapSeconds * Const.sampleRate)
        #expect(ExportLength.isAvailable(.fullCycle, p, repetitions: 1))
        #expect(ExportLength.isAvailable(.fullCycle, p, repetitions: 2))
        #expect(!ExportLength.isAvailable(.fullCycle, p, repetitions: 3))
        #expect(ExportLength.isAvailable(.longestTrack, p, repetitions: 16))
        // Slower tempo, longer steps: over the cap even once.
        var slow = p
        slow.bpm = 40
        #expect(!ExportLength.isAvailable(.fullCycle, slow, repetitions: 1))
    }

    // MARK: - MIDI

    @Test func midiFullCycleLength() {
        var p = Self.pattern7_35_64()
        for s in 0..<7 { p.tracks[Self.kick].steps[s] = true }
        let steps = ExportLength.steps(.fullCycle, p)
        #expect(steps == 2240)
        let events = MIDIExporter.generateEvents(pattern: p, trackIndex: Self.kick,
                                                 steps: steps, repetitions: 1)
        let tps = MIDIExporter.ticksPerQuarter / 4
        let noteOns = events.filter { $0.status & 0xF0 == 0x90 }
        #expect(noteOns.count == 2240)
        #expect(noteOns.contains { $0.tick == 2239 * tps })
        #expect(!events.contains { $0.tick >= 2240 * tps })
    }

    /// Review Focus 3: a hidden Manual step (step 20 of a 16-step kick,
    /// master 32 via the snare) never reaches MIDI.
    @Test func midiSkipsHiddenSteps() {
        var p = Self.pattern(all: 16, [Self.snare: 32])
        p.tracks[Self.kick].steps[20] = true
        p.tracks[Self.snare].steps[0] = true
        let steps = ExportLength.steps(.longestTrack, p)
        #expect(steps == 32)
        let kick = MIDIExporter.generateEvents(pattern: p, trackIndex: Self.kick,
                                               steps: steps, repetitions: 2)
        #expect(kick.isEmpty)
        let full = MIDIExporter.generateEvents(pattern: p, trackIndex: Self.kick,
                                               steps: ExportLength.steps(.fullCycle, p),
                                               repetitions: 1)
        #expect(full.isEmpty)
        // The control: the snare's hit is exported, once per pass.
        let snare = MIDIExporter.generateEvents(pattern: p, trackIndex: Self.snare,
                                                steps: steps, repetitions: 2)
        #expect(snare.filter { $0.status & 0xF0 == 0x90 }.count == 2)
    }
}
