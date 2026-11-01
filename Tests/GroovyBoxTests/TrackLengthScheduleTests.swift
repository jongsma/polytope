import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

// MARK: - Test support

/// The per-track schedule on the master clock (track length plan, Task 2):
/// what every track triggers, read from the streaming pool's debug trigger
/// tap while the live `renderBlock` plays.
@Suite("Track length schedule")
struct TrackLengthScheduleTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    /// One recorded trigger: absolute sample, track index, own step (from
    /// the velocity encoding `Float(s + 1) / 64`).
    struct Hit: Equatable {
        var sample: Int
        var track: Int
        var step: Int
    }

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// Turn every step `0..<length` of `track` on with velocity `(s + 1) / 64`.
    static func fill(_ pv: PatternView, _ track: String, length: Int) {
        pv.setLength(length, for: track)
        for s in 0..<length {
            pv.setStep(track: track, step: s, active: true)
            pv.setVelocity(track: track, step: s, velocity: Float(s + 1) / 64)
        }
    }

    /// Straight groove, no choke groups, `bpm`, then `configure`.
    static func rig(bpm: Double = 180, groove: String = "Straight",
                    _ configure: @escaping (PatternView) -> Void) -> EngineRig {
        let rig = EngineRig { pv in
            pv.bpm = bpm
            pv.setGroove(groove)
            for t in Const.tracks { pv.setChokeGroup(0, for: t) }
            configure(pv)
        }
        rig.engine.streaming.enableTriggerTap(capacity: 4096)
        return rig
    }

    /// Renders up to absolute sample `end` in callbacks of at most 512
    /// frames, draining the tap after each into `hits`.
    final class Recorder {
        let rig: EngineRig
        var at = 0
        var hits: [Hit] = []
        init(_ rig: EngineRig) { self.rig = rig }

        func render(to end: Int) {
            while at < end {
                let n = min(512, end - at)
                rig.render(frames: n)
                for e in rig.engine.streaming.drainTriggerTap() {
                    let step = Int((e.velocity * 64).rounded()) - 1
                    hits.append(Hit(sample: at + Int(e.offset), track: Int(e.track), step: step))
                }
                at += n
            }
        }

        func hits(of track: String) -> [Hit] {
            let t = TrackLengthScheduleTests.index(track)
            return hits.filter { $0.track == t }
        }
    }

    // MARK: - Done when 1

    @Test func perTrackSchedule() {
        let rig = Self.rig { pv in
            Self.fill(pv, "kick", length: 7)
            Self.fill(pv, "snare", length: 16)
            Self.fill(pv, "hihat", length: 32)
            Self.fill(pv, "bass", length: 35)
            Self.fill(pv, "clap", length: 6)
            pv.setResetsAtMaster(true, for: "clap")
        }
        #expect(rig.engine.patternView.masterLength == 35)
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 245 * S)

        let keepRunning = ["kick": 7, "snare": 16, "hihat": 32, "bass": 35]
        for (track, length) in keepRunning {
            let hits = rec.hits(of: track).filter { $0.sample < 245 * S }
            #expect(hits.count == 245, "\(track): \(hits.count) triggers")
            for (m, h) in hits.enumerated() where m < 245 {
                #expect(h.sample == m * S, "\(track) m \(m): sample \(h.sample)")
                #expect(h.step == m % length, "\(track) m \(m): step \(h.step)")
            }
        }
        let clap = rec.hits(of: "clap").filter { $0.sample < 245 * S }
        #expect(clap.count == 245, "clap: \(clap.count) triggers")
        for (m, h) in clap.enumerated() where m < 245 {
            #expect(h.sample == m * S, "clap m \(m): sample \(h.sample)")
            #expect(h.step == (m % 35) % 6, "clap m \(m): step \(h.step)")
            if m % 35 == 0 { #expect(h.step == 0, "clap restarts at master step 0 (m \(m))") }
        }
        #expect(rec.hits(of: "openhat").isEmpty)
    }

    // MARK: - Review Focus

    /// Review Focus 2: with master 32, a 7-step reset track and its
    /// keep-running twin part ways at master step 32.
    @Test func resetDiffersFromKeepRunning() throws {
        let rig = Self.rig { pv in
            Self.fill(pv, "clap", length: 7)
            pv.setResetsAtMaster(true, for: "clap")
            Self.fill(pv, "kick", length: 7)
            pv.setLength(32, for: "hihat")
        }
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 33 * S)
        let clap = try #require(rec.hits(of: "clap").first { $0.sample == 32 * S })
        let kick = try #require(rec.hits(of: "kick").first { $0.sample == 32 * S })
        #expect(clap.step == 0)
        #expect(kick.step == 4)
    }

    /// Review Focus 1: the 64-step master track cut to 16 mid-play: no step
    /// past the new end, no stall; from the next boundary on it plays
    /// `stepsElapsed % 16`.
    @Test func masterShrinkMidPlay() {
        let rig = Self.rig { pv in Self.fill(pv, "hihat", length: 64) }
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 40 * S)
        rig.engine.patternView.setLength(16, for: "hihat")
        rig.engine.pollAudioThread()
        rec.render(to: 100 * S)
        rig.engine.pollAudioThread()

        let hits = rec.hits(of: "hihat").filter { $0.sample < 100 * S }
        #expect(hits.count == 100, "one trigger per step, no stall (\(hits.count))")
        for (m, h) in hits.enumerated() {
            #expect(h.sample == m * S, "m \(m): sample \(h.sample)")
            // Step 40 played (queued at the end of the block that ended at
            // its boundary) before the edit; the shorter pattern plays from
            // the boundary after the publish.
            if m <= 40 {
                #expect(h.step == m, "m \(m): step \(h.step)")
            } else {
                #expect(h.step == m % 16, "m \(m): step \(h.step)")
                #expect(h.step < 16)
            }
        }
        #expect(rig.engine.currentStep == rig.engine.currentStepsElapsed % 16)
    }

    /// Review Focus 3 (plan review 4): a Manual hit past the track's
    /// length never plays, even while another track makes the master
    /// longer.
    @Test func hiddenStepsSilent() {
        let rig = Self.rig { pv in
            pv.setLength(32, for: "kick")
            pv.setStep(track: "kick", step: 20, active: true)
            pv.setLength(16, for: "kick")
            pv.setLength(32, for: "snare")
            for s in [0, 8, 20, 28] { pv.setStep(track: "snare", step: s, active: true) }
        }
        #expect(rig.engine.patternView.steps(for: "kick")[20], "the hidden step is kept")
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 64 * S)
        #expect(rec.hits(of: "kick").isEmpty, "kick triggered \(rec.hits(of: "kick").count) times")
        #expect(rec.hits(of: "snare").filter { $0.sample < 64 * S }.count == 8)
    }

    /// Plan review 2: groove follows time (`stepsElapsed % 64`), not the
    /// master step. Master 35 (odd): at elapsed 35 the master step is 0
    /// (unswung) but the 35th sixteenth is an off-beat, so the hit swings.
    @Test func grooveFollowsTime() {
        let rig = Self.rig(groove: "Swing 65%") { pv in
            pv.setLength(35, for: "kick")
            pv.setStep(track: "kick", step: 0, active: true)
        }
        #expect(rig.engine.patternView.masterLength == 35)
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 71 * S)
        let samples = rec.hits(of: "kick").map(\.sample)
        #expect(samples == [0, 35 * S + Int(0.12 * Double(S)), 70 * S], "\(samples)")
    }
}
