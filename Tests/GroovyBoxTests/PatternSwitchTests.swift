import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

/// The render callback plays the playing pattern from the bank and
/// switches to the queued one itself, on the sample after the playing
/// pattern's last step (multiple patterns, Task 2).
@Suite("Pattern switch")
struct PatternSwitchTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static func index(_ track: String) -> Int { Const.tracks.firstIndex(of: track)! }

    /// One recorded trigger: absolute sample, track, velocity.
    struct Hit: Equatable {
        var sample: Int
        var track: Int
        var velocity: Float
    }

    /// Straight groove, no choke groups, 180 BPM, then `configure`; the
    /// trigger tap on.
    static func rig(groove: String = "Straight",
                    _ configure: @escaping (PatternView) -> Void = { _ in }) -> EngineRig {
        let rig = EngineRig { pv in
            pv.bpm = 180
            pv.setGroove(groove)
            for t in Const.tracks { pv.setChokeGroup(0, for: t) }
            configure(pv)
        }
        rig.engine.streaming.enableTriggerTap(capacity: 8192)
        return rig
    }

    /// Store `hits` (track -> steps, velocity per step) as pattern `i`'s
    /// rhythm, every track `length` long.
    static func storePattern(_ pv: PatternView, _ i: Int, length: Int,
                             _ hits: [String: [Int: Float]]) {
        var r = pv.patternRhythm(i)
        for t in r.tracks.indices {
            r.tracks[t].length = length
            for s in r.tracks[t].steps.indices { r.tracks[t].steps[s] = false }
        }
        for (track, steps) in hits {
            let t = Self.index(track)
            for (s, v) in steps {
                r.tracks[t].steps[s] = true
                r.tracks[t].velocities[s] = v
            }
        }
        pv.setPatternRhythm(r, at: i)
    }

    static func queue(_ pv: PatternView, _ i: Int) {
        pv.queuePattern(i)
    }

    /// Renders up to absolute sample `end` in callbacks of `frames`,
    /// draining the tap after each.
    final class Recorder {
        let rig: EngineRig
        let frames: Int
        var at = 0
        var hits: [Hit] = []
        init(_ rig: EngineRig, frames: Int = 512) { self.rig = rig; self.frames = frames }

        func render(to end: Int) {
            while at < end {
                let n = min(frames, end - at)
                rig.render(frames: n)
                for e in rig.engine.streaming.drainTriggerTap() {
                    hits.append(Hit(sample: at + Int(e.offset), track: Int(e.track), velocity: e.velocity))
                }
                at += n
            }
        }

        func samples(of track: String) -> [Int] {
            let t = PatternSwitchTests.index(track)
            return hits.filter { $0.track == t }.map(\.sample)
        }
    }

    // MARK: - Switch timing

    @Test func queuedSwitchLandsOnSampleAfterLastStep() {
        let rig = Self.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let pv = rig.engine.patternView
        Self.storePattern(pv, 1, length: 12, ["snare": [0: 0.8]])
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 3 * S + 100)
        Self.queue(pv, 1)
        rec.render(to: 16 * S + 3 * 12 * S)
        #expect(rec.samples(of: "snare") == [16 * S, 28 * S, 40 * S, 52 * S])
        #expect(rec.samples(of: "kick") == [0])
        rig.engine.pollAudioThread()
        #expect(rig.engine.playingPattern == 1)
        #expect(pv.pending.selectedPattern == 0, "the switch never moves the selection")
    }

    @Test func queueReplacedAndCancelled() {
        let rig = Self.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let pv = rig.engine.patternView
        Self.storePattern(pv, 1, length: 16, ["snare": [0: 0.8]])
        Self.storePattern(pv, 2, length: 16, ["clap": [0: 0.8]])
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: 2 * S)
        Self.queue(pv, 1)
        rec.render(to: 5 * S)
        Self.queue(pv, 2)                       // replaces 1
        rec.render(to: 20 * S)
        #expect(rec.samples(of: "clap") == [16 * S])
        #expect(rec.samples(of: "snare").isEmpty)
        // Queue 1, then the playing pattern 2: cancelled, 2 keeps looping.
        Self.queue(pv, 1)
        rec.render(to: 24 * S)
        Self.queue(pv, 2)
        rec.render(to: 64 * S + 10)
        #expect(rec.samples(of: "snare").isEmpty)
        #expect(rec.samples(of: "clap") == [16 * S, 32 * S, 48 * S, 64 * S])
        #expect(rec.samples(of: "kick") == [0])
    }

    @Test func lengthChangeMidPassStillSwitchesOnWrap() {
        for (newLength, wrap) in [(8, 16), (12, 12)] {
            let rig = Self.rig { pv in
                for s in 0..<16 { pv.setStep(track: "kick", step: s, active: true) }
            }
            let pv = rig.engine.patternView
            Self.storePattern(pv, 1, length: 16, ["snare": [0: 0.8]])
            let S = rig.stepSamples
            let rec = Recorder(rig)
            rec.render(to: 10 * S + S / 2)           // inside local step 10
            pv.batch {
                pv.setAllLengths(newLength)
                Self.queue(pv, 1)
            }
            rec.render(to: 40 * S)
            #expect(rec.samples(of: "snare").first == wrap * S,
                    "length \(newLength): first snare at \(String(describing: rec.samples(of: "snare").first))")
            #expect(rec.samples(of: "kick").last == (wrap - 1) * S)
        }
    }

    // MARK: - What plays

    @Test func callbackReadsRhythmOnlyFromBank() {
        let rig = Self.rig { pv in
            for s in [0, 4, 8, 12] { pv.setStep(track: "kick", step: s, active: true) }
        }
        let pv = rig.engine.patternView
        Self.storePattern(pv, 3, length: 10, ["snare": [0: 0.5, 6: 0.25]])
        let S = rig.stepSamples
        let rec = Recorder(rig)
        rec.render(to: S)
        Self.queue(pv, 3)
        rec.render(to: 16 * S + 20 * S + 10)
        let after = rec.hits.filter { $0.sample >= 16 * S }
        let snare = Self.index("snare")
        #expect(after.allSatisfy { $0.track == snare }, "only snare after the switch: \(after)")
        #expect(after.map(\.sample) == [16 * S, 22 * S, 26 * S, 32 * S, 36 * S])
        #expect(after.map(\.velocity) == [0.5, 0.25, 0.5, 0.25, 0.5])
        #expect(rec.samples(of: "kick") == [0, 4 * S, 8 * S, 12 * S])
    }

    /// A synced LFO runs on the global clock: across a switch to a shorter
    /// pattern its phase matches an unswitched run block for block.
    @Test func syncedLFOContinuousAcrossSwitch() {
        func make(switching: Bool) -> EngineRig {
            let rig = Self.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
            rig.engine.lfos[0].rateMode = .sync
            rig.engine.lfos[0].enabled = true
            rig.engine.resetSyncedLFOPhases()
            Self.storePattern(rig.engine.patternView, 1, length: 7, ["snare": [0: 0.8]])
            if switching { Self.queue(rig.engine.patternView, 1) }
            return rig
        }
        let a = make(switching: true), b = make(switching: false)
        var phasesA: [Double] = [], phasesB: [Double] = []
        var barsA: [Double] = [], barsB: [Double] = []
        for _ in 0..<(30 * a.stepSamples / 300) {
            a.render(frames: 300); b.render(frames: 300)
            phasesA.append(a.engine.lfos[0].phase); phasesB.append(b.engine.lfos[0].phase)
            barsA.append(a.engine.lfoMonitor.barPosition); barsB.append(b.engine.lfoMonitor.barPosition)
        }
        a.engine.pollAudioThread()
        #expect(a.engine.playingPattern == 1)
        #expect(phasesA == phasesB)
        #expect(barsA == barsB)
    }

    /// After the switch, the new pattern sounds exactly as when played from
    /// transport start: groove index, keep-running tracks and seed banks
    /// restart. Pattern 0 is 15 steps, so the switch lands on an odd
    /// global step and the swing would differ if the groove ran on the
    /// global clock.
    @Test func patternAfterSwitchBitIdenticalToFromStart() {
        let hits: [String: [Int: Float]] = [
            "kick": [0: 1, 6: 0.7, 10: 0.9],
            "snare": [4: 0.8, 12: 0.8],
            "hihat": [1: 0.5, 3: 0.6, 5: 0.5, 7: 0.6, 9: 0.5, 11: 0.6, 13: 0.5, 15: 0.6],
            "clap": [3: 0.7],
        ]
        let groove = "Swing 65%"
        let switched = Self.rig(groove: groove) { pv in pv.setAllLengths(15) }
        Self.storePattern(switched.engine.patternView, 1, length: 16, hits)
        Self.queue(switched.engine.patternView, 1)
        // The clap is 4 steps long and keeps running; the switch lands on
        // global step 15 (15 % 4 == 3), so on the global clock it would be
        // out of phase (polymeter gotcha: lengths that do not divide).
        do {
            let pv = switched.engine.patternView
            var r = pv.patternRhythm(1)
            r.tracks[Self.index("clap")].length = 4
            pv.setPatternRhythm(r, at: 1)
        }
        let fresh = Self.rig(groove: groove) { pv in
            Self.storePattern(pv, 1, length: 16, hits)
            var r = pv.patternRhythm(1)
            r.tracks[Self.index("clap")].length = 4
            pv.setPatternRhythm(r, at: 1)
            pv.selectPattern(1)
        }
        let S = switched.stepSamples
        #expect(fresh.stepSamples == S)
        func render(_ rig: EngineRig, _ samples: Int) -> [Float] {
            var out: [Float] = []
            var done = 0
            while done < samples {
                rig.render(frames: S)
                out += Array(UnsafeBufferPointer(start: rig.left, count: S))
                out += Array(UnsafeBufferPointer(start: rig.right, count: S))
                done += S
            }
            return out
        }
        let lead = render(switched, 15 * S)
        #expect(lead.allSatisfy { $0 == 0 }, "pattern 0 is silent")
        let after = render(switched, 32 * S)
        let reference = render(fresh, 32 * S)
        #expect(reference.contains { $0 != 0 }, "pattern 1 is audible")
        #expect(after == reference)
    }

    /// The seed banks reset at a pattern start as at a master pass: a
    /// noise track that played three hits in pattern 0 (hit counter at 3)
    /// plays its first hit in pattern 1 with bank seed 0, the same voice
    /// as from a transport start. Compared on the snare's own pool output
    /// (pre-FX); pattern 0's hits end long before the switch.
    @Test func seedBankResetsAtPatternStart() {
        let snare = Self.index("snare")
        let switched = Self.rig { pv in
            for s in 0..<3 { pv.setStep(track: "snare", step: s, active: true) }
        }
        Self.storePattern(switched.engine.patternView, 1, length: 16, ["snare": [0: 0.8]])
        Self.queue(switched.engine.patternView, 1)
        let fresh = Self.rig { pv in
            Self.storePattern(pv, 1, length: 16, ["snare": [0: 0.8]])
            pv.selectPattern(1)
        }
        let S = switched.stepSamples
        func snareOut(_ rig: EngineRig, blocks: Int) -> [Float] {
            var out: [Float] = []
            for _ in 0..<blocks {
                rig.render(frames: S)
                out += Array(UnsafeBufferPointer(
                    start: rig.engine.streaming.output(track: snare, channel: 0), count: S))
            }
            return out
        }
        let lead = snareOut(switched, blocks: 16)
        #expect(lead.contains { $0 != 0 }, "pattern 0's snare hits play")
        #expect(lead.suffix(S).allSatisfy { $0 == 0 }, "and end before the switch")
        let after = snareOut(switched, blocks: 6)
        let reference = snareOut(fresh, blocks: 6)
        #expect(reference.contains { $0 != 0 })
        #expect(after == reference, "first hit after the switch plays bank seed 0")
    }

    // MARK: - Reporting

    @Test func renderedStatePackRoundTrip() {
        for (pattern, local) in [(0, 0), (1, 5), (15, 63), (15, (1 << 26) - 1), (7, 123_456)] {
            let v = RenderedState.pack(pattern: pattern, local: local)
            #expect(v >= 0)
            let u = RenderedState.unpack(v)
            #expect(u?.pattern == pattern)
            #expect(u?.local == local)
        }
        #expect(RenderedState.pack(pattern: 3, local: -1) == -1)
        #expect(RenderedState.pack(pattern: 0, local: -7) == -1)
        #expect(RenderedState.unpack(-1) == nil)
        // Local wraps to 26 bits.
        #expect(RenderedState.unpack(RenderedState.pack(pattern: 2, local: 1 << 26))?.local == 0)
    }

    @Test func pollReportsPlayingPatternAndLocalStep() {
        let rig = Self.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let pv = rig.engine.patternView
        Self.storePattern(pv, 4, length: 12, ["snare": [0: 0.8]])
        let S = rig.stepSamples
        #expect(rig.engine.playingPattern == -1)
        rig.render(samples: 2 * S + 10)
        rig.engine.pollAudioThread()
        #expect(rig.engine.playingPattern == 0)
        #expect(rig.engine.currentStep == 2)
        Self.queue(pv, 4)
        rig.render(samples: 14 * S + 3 * S)      // into local step 3 of pattern 4
        rig.engine.pollAudioThread()
        #expect(rig.engine.playingPattern == 4)
        #expect(rig.engine.currentStepsElapsed == 3)
        #expect(rig.engine.currentStep == 3)
        rig.render(samples: 12 * S)              // wraps on pattern 4's length 12
        rig.engine.pollAudioThread()
        #expect(rig.engine.currentStepsElapsed == 15)
        #expect(rig.engine.currentStep == 3)
        rig.engine.stop()
        #expect(rig.engine.playingPattern == -1)
    }

    @Test func prepareTransportStartsSelectedAndClearsQueue() {
        let rig = Self.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let pv = rig.engine.patternView
        Self.storePattern(pv, 2, length: 16, ["snare": [0: 0.8]])
        pv.batch {
            pv.selectPattern(2)
            pv.queuePattern(5)
        }
        rig.engine.prepareTransport(limiterCeiling: nil)
        #expect(pv.pending.queuedPattern == -1)
        let rec = Recorder(rig)
        rec.render(to: 20 * rig.stepSamples)
        #expect(rec.samples(of: "snare") == [0, 16 * rig.stepSamples])
        #expect(rec.samples(of: "kick").isEmpty)
        rig.engine.pollAudioThread()
        #expect(rig.engine.playingPattern == 2)
    }

    // MARK: - Follow (R10)

    @Test func followOnlyWhileSelectedIsPlaying() {
        for selectOther in [false, true] {
            let rig = Self.rig { pv in
                pv.setAllLengths(32)
                pv.setStep(track: "kick", step: 0, active: true)
            }
            let pv = rig.engine.patternView
            Self.storePattern(pv, 1, length: 32, ["snare": [0: 0.8]])
            if selectOther { pv.selectPattern(1) }
            #expect(rig.engine.paging.follow)
            rig.render(samples: 20 * rig.stepSamples)
            rig.engine.pollAudioThread()
            #expect(rig.engine.playingPattern == 0)
            #expect(rig.engine.paging.page == (selectOther ? 0 : 1),
                    "selected other: \(selectOther), page \(rig.engine.paging.page)")
        }
    }
    // MARK: - Envelope selected hits (R5)

    /// A selected hit belongs to its pattern: a hit on kick step 0 of
    /// pattern 1 starts the envelope on the first kick of pattern 1, at its
    /// exact sample, never in pattern 0 although pattern 0's kick also
    /// plays step 0; a pattern-0 hit fires only in pattern 0.
    @MainActor @Test func selectedHitFiresOnlyInItsPattern() {
        let rig = Self.rig { pv in pv.setStep(track: "kick", step: 0, active: true) }
        let pv = rig.engine.patternView
        let kick = Self.index("kick")
        Self.storePattern(pv, 1, length: 16, ["kick": [0: 0.8]])
        let envs = rig.engine.envelopes
        TriggerEnvelope.batch(envs) {
            for (e, pattern) in [(0, 1), (1, 0)] {
                envs[e].selectedHits = [EnvelopeHit(pattern: pattern, track: kick, step: 0)]
                envs[e].source = .selectedHits
                envs[e].attackMs = 0
                envs[e].decayMs = 1
                envs[e].gateSteps = 1
            }
        }
        let S = rig.stepSamples
        let rec = Recorder(rig)
        var levels: [[Float]] = [[], []]
        func render(to end: Int) {
            while rec.at < end {
                rec.render(to: min(end, rec.at + 512))
                for e in 0..<2 {
                    let lv = gdsp_env_levels(rig.engine.streaming.handle, Int32(e))!
                    levels[e] += (0..<512).map { lv[$0] }
                }
            }
        }
        render(to: 2 * 512)
        Self.queue(pv, 1)
        render(to: ((40 * S) / 512 + 1) * 512)
        #expect(rec.samples(of: "kick") == [0, 16 * S, 32 * S], "both patterns play kick step 0")
        func rises(_ l: [Float]) -> [Int] {
            l.indices.filter { l[$0] > 0 && ($0 == 0 || l[$0 - 1] == 0) }
        }
        #expect(rises(levels[0]) == [16 * S, 32 * S], "pattern 1's hit: from the switch only")
        #expect(levels[0][16 * S] == 0.8)
        #expect(rises(levels[1]) == [0], "pattern 0's hit: only while pattern 0 plays")
    }
}
