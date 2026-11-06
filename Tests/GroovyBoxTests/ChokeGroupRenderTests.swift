import Testing
import Foundation
@testable import GroovyBox

/// Choke groups in the render pipeline (pass 1): a hit on a track in a
/// group fades every other member of that group from the hit's sample.
/// Live render through `EngineRig` (512-frame `renderBlock` callbacks);
/// per-track output is the voice pool's track buffer (pre-FX).
@Suite("Choke group render")
@MainActor
struct ChokeGroupRenderTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static let kick = "kick", hihat = "hihat", openhat = "openhat", bass = "bass"
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }
    static let chokeFade = 180
    /// 10 ms at the session rate.
    static let tenMs = Const.sampleRate / 100

    struct Run {
        /// Per track: |L| + |R| of the voice output, per sample.
        var tracks: [[Float]]
        var masterL: [Float]
        var masterR: [Float]
    }

    /// A rig playing only `hits` (straight groove unless `groove`) at
    /// 180 BPM, with long hat decays, then `setup`. A percussion hit lasts
    /// half a second (`gdsp::hitLength`), so at 180 BPM a hat on step 0
    /// still rings at step 5 (at 120 BPM it ends at step 4).
    static func makeRig(hits: [String: [Int]], groove: String = "Straight",
                        setup: (PatternView) -> Void = { _ in }) -> EngineRig {
        EngineRig { pv in
            pv.clearAll()
            pv.bpm = 180
            pv.setGroove(groove)
            for (track, steps) in hits {
                for s in steps { pv.setStep(track: track, step: s, active: true) }
            }
            for hat in [hihat, openhat] {
                var p = MetallicPartials().defaultParams
                p["decay"] = 1.0
                pv.params[hat] = p
            }
            setup(pv)
        }
    }

    /// `samples` of live output in 512-frame callbacks. `between` runs
    /// on the UI side before the callback that starts at that sample.
    static func run(_ rig: EngineRig, samples: Int,
                    between: [Int: (PatternView) -> Void] = [:]) -> Run {
        var out = Run(tracks: Array(repeating: [], count: Const.tracks.count), masterL: [], masterR: [])
        var done = 0
        while done < samples {
            if let edit = between[done] { edit(rig.engine.patternView) }
            let n = min(512, samples - done)
            rig.render(frames: n)
            for t in Const.tracks.indices {
                let l = UnsafeBufferPointer(start: rig.engine.streaming.output(track: t, channel: 0), count: n)
                let r = UnsafeBufferPointer(start: rig.engine.streaming.output(track: t, channel: 1), count: n)
                out.tracks[t] += zip(l, r).map { abs($0) + abs($1) }
            }
            out.masterL += UnsafeBufferPointer(start: rig.left, count: n)
            out.masterR += UnsafeBufferPointer(start: rig.right, count: n)
            done += n
        }
        return out
    }

    static func clearGroups(_ pv: PatternView) {
        for t in Const.tracks { pv.setChokeGroup(0, for: t) }
    }

    static func energy(_ x: ArraySlice<Float>) -> Double { x.reduce(0) { $0 + Double($1) * Double($1) } }

    static func stepSamples(_ rig: EngineRig) -> Int {
        SequencerPosition.stepSamples(bpm: rig.engine.patternView.pending.bpm)
    }

    /// Energy of `choked` and `free` from `from` on (20 dB = a ratio of 0.01).
    static func cut(_ choked: [Float], _ free: [Float], from: Int) -> (Double, Double) {
        (energy(choked[from...]), energy(free[from...]))
    }

    // MARK: - Mutual choke

    @Test("HIHAT cuts a ringing OPEN, and OPEN cuts a ringing HIHAT")
    func mutualChoke() {
        for (ringing, choker) in [(Self.openhat, Self.hihat), (Self.hihat, Self.openhat)] {
            let hits = [ringing: [0], choker: [4]]
            let grouped = Self.makeRig(hits: hits)
            let S = Self.stepSamples(grouped)
            let n = 8 * S
            let a = Self.run(grouped, samples: n).tracks[Self.index(ringing)]
            let b = Self.run(Self.makeRig(hits: hits, setup: Self.clearGroups), samples: n)
                .tracks[Self.index(ringing)]
            let (choked, free) = Self.cut(a, b, from: 4 * S + Self.tenMs)
            #expect(free > 1e-6, "\(ringing) must ring past step 4 without groups")
            #expect(choked <= free * 0.01, "\(choker) cuts \(ringing): \(choked) vs \(free)")
            #expect(Array(a[0..<(4 * S)]) == Array(b[0..<(4 * S)]), "untouched before the hit")
        }
    }

    @Test("a hit in another group does not cut a ringing OPEN")
    func otherGroupsUntouched() {
        let hits = [Self.openhat: [0], Self.kick: [4]]
        let inTwo = Self.makeRig(hits: hits) { $0.setChokeGroup(2, for: Self.kick) }
        let none = Self.makeRig(hits: hits)
        let S = Self.stepSamples(inTwo)
        let a = Self.run(inTwo, samples: 8 * S), b = Self.run(none, samples: 8 * S)
        #expect(Self.energy(a.tracks[Self.index(Self.openhat)][(4 * S + Self.tenMs)...]) > 1e-6)
        #expect(a.tracks[Self.index(Self.openhat)] == b.tracks[Self.index(Self.openhat)])
    }

    @Test("a track does not choke itself")
    func notItself() {
        let hits = [Self.hihat: [0, 1]]
        let grouped = Self.makeRig(hits: hits)
        let S = Self.stepSamples(grouped)
        let a = Self.run(grouped, samples: 4 * S)
        let b = Self.run(Self.makeRig(hits: hits, setup: Self.clearGroups), samples: 4 * S)
        #expect(Self.energy(a.tracks[Self.index(Self.hihat)][(S + Self.tenMs)...]) > 1e-6)
        #expect(a.masterL == b.masterL)
        #expect(a.masterR == b.masterR)
    }

    // MARK: - Same step

    @Test("Both play: same-step hits of two group members both sound")
    func sameStepBothPlay() {
        let both = Self.makeRig(hits: [Self.hihat: [0], Self.openhat: [0]]) { $0.setChokeLowerWins(false) }
        let S = Self.stepSamples(both)
        let a = Self.run(both, samples: 2 * S)
        let hatSolo = Self.run(Self.makeRig(hits: [Self.hihat: [0]]), samples: 2 * S)
        let openSolo = Self.run(Self.makeRig(hits: [Self.openhat: [0]]), samples: 2 * S)
        let r = 0..<Self.tenMs
        #expect(Self.energy(a.tracks[Self.index(Self.hihat)][r]) > 1e-6)
        #expect(Array(a.tracks[Self.index(Self.hihat)][r]) == Array(hatSolo.tracks[Self.index(Self.hihat)][r]))
        #expect(Array(a.tracks[Self.index(Self.openhat)][r]) == Array(openSolo.tracks[Self.index(Self.openhat)][r]))
    }

    @Test("Lower track wins: OPEN (lower) plays, HIHAT is silent from its trigger sample")
    func sameStepLowerWins() {
        let rig = Self.makeRig(hits: [Self.hihat: [0], Self.openhat: [0]]) { $0.setChokeLowerWins(true) }
        let S = Self.stepSamples(rig)
        let a = Self.run(rig, samples: 2 * S)
        let openSolo = Self.run(Self.makeRig(hits: [Self.openhat: [0]]), samples: 2 * S)
        #expect(a.tracks[Self.index(Self.openhat)] == openSolo.tracks[Self.index(Self.openhat)])
        #expect(Self.energy(a.tracks[Self.index(Self.openhat)][Self.tenMs...]) > 1e-6)
        // A cut, not a fade: the HIHAT hit never sounds, not even its attack.
        #expect(a.tracks[Self.index(Self.hihat)].allSatisfy { $0 == 0 }, "HIHAT silent from its trigger")
    }

    @Test("Lower track wins: a ringing HIHAT still fades, its same-step hit is cut")
    func sameStepLowerWinsRingingFades() {
        // HIHAT rings from step 0; on step 4 HIHAT and OPEN both hit. The
        // ringing voice fades over 180 samples; the fresh HIHAT hit adds
        // nothing, so HIHAT matches a run without its step-4 hit.
        let both = Self.makeRig(hits: [Self.hihat: [0, 4], Self.openhat: [4]]) { $0.setChokeLowerWins(true) }
        let ringingOnly = Self.makeRig(hits: [Self.hihat: [0], Self.openhat: [4]]) { $0.setChokeLowerWins(true) }
        let S = Self.stepSamples(both)
        let a = Self.run(both, samples: 6 * S).tracks[Self.index(Self.hihat)]
        let b = Self.run(ringingOnly, samples: 6 * S).tracks[Self.index(Self.hihat)]
        let hit = 4 * S
        #expect(a[hit..<(hit + Self.chokeFade)].contains { $0 > 0 }, "the ringing voice fades, not cut")
        #expect(a[(hit + Self.chokeFade)...].allSatisfy { $0 == 0 })
        let same = a == b
        #expect(same, "the same-step HIHAT hit adds nothing")
    }

    // MARK: - At the hit's sample

    @Test("with swing, the choke starts at the choking hit's sample")
    func chokeAtHitSample() {
        // Step 5 is an off-beat: Swing 65% delays it by 0.12 of a step.
        let hits = [Self.openhat: [0], Self.hihat: [5]]
        let grouped = Self.makeRig(hits: hits, groove: "Swing 65%")
        let S = Self.stepSamples(grouped)
        let hit = 5 * S + Int(0.12 * Double(S))
        let n = 8 * S
        let a = Self.run(grouped, samples: n)
        let b = Self.run(Self.makeRig(hits: hits, groove: "Swing 65%", setup: Self.clearGroups), samples: n)
        let hat = a.tracks[Self.index(Self.hihat)]
        #expect(hat.firstIndex { $0 != 0 } == hit, "HIHAT sounds at its swung sample")
        let open = a.tracks[Self.index(Self.openhat)], free = b.tracks[Self.index(Self.openhat)]
        #expect(Array(open[0..<hit]) == Array(free[0..<hit]), "OPEN unchanged up to the hit")
        #expect(open[(hit - 8)..<hit].allSatisfy { $0 > 0 })
        #expect(open[(hit + Self.chokeFade)...].allSatisfy { $0 == 0 }, "faded 180 samples after the hit")
        #expect(Self.energy(free[(hit + Self.chokeFade)...]) > 1e-6)
    }

    @Test("Lower track wins with swing: a hit and choke deferred past a block end (A10)")
    func swingDefersHitAndChoke() {
        // Step 5 is an off-beat: Swing 65% delays it by 0.12 of a step,
        // past the end of the 512-frame block in which step 5 begins, so
        // the HIHAT trigger and OPEN's choke of it are both deferred.
        let hits = [Self.hihat: [5], Self.openhat: [5]]
        let rig = Self.makeRig(hits: hits, groove: "Swing 65%") { $0.setChokeLowerWins(true) }
        let S = Self.stepSamples(rig)
        let hit = 5 * S + Int(0.12 * Double(S))
        #expect(hit / 512 != (5 * S) / 512, "the swung hit lands past the block end")
        let a = Self.run(rig, samples: 8 * S)
        let openSolo = Self.run(Self.makeRig(hits: [Self.openhat: [5]], groove: "Swing 65%"), samples: 8 * S)
        let hatSolo = Self.run(Self.makeRig(hits: [Self.hihat: [5]], groove: "Swing 65%"), samples: 8 * S)
        let open = a.tracks[Self.index(Self.openhat)]
        #expect(open.firstIndex { $0 != 0 } == hit, "OPEN sounds at its swung sample")
        #expect(open == openSolo.tracks[Self.index(Self.openhat)])
        #expect(hatSolo.tracks[Self.index(Self.hihat)].firstIndex { $0 != 0 } == hit)
        #expect(a.tracks[Self.index(Self.hihat)].allSatisfy { $0 == 0 }, "HIHAT silent from its trigger")
    }

    // MARK: - Mute and solo

    @Test("a muted member is still cut; muted or solo-silenced hits do not choke")
    func mutedAndSoloed() {
        let hits = [Self.openhat: [0], Self.hihat: [4]]
        func openAfterHit(muteAt1: String? = nil, soloKickAt1: Bool = false,
                          muteHat: Bool = false, groups: Bool) -> (Double, [Float]) {
            let rig = Self.makeRig(hits: hits) { pv in
                if !groups { Self.clearGroups(pv) }
                if muteHat { pv.setMuted(track: Self.hihat, muted: true) }
            }
            let S = Self.stepSamples(rig)
            // Edits land at the step-1 boundary (after OPEN started).
            let at = (S / 512 + 1) * 512
            let run = Self.run(rig, samples: 8 * S, between: [at: { pv in
                if let muteAt1 { pv.setMuted(track: muteAt1, muted: true) }
                if soloKickAt1 { pv.setSoloed(track: Self.kick, soloed: true) }
            }])
            let open = run.tracks[Self.index(Self.openhat)]
            return (Self.energy(open[(4 * S + Self.tenMs)...]), open)
        }

        // OPEN muted while ringing: HIHAT still cuts it.
        let (mutedChoked, _) = openAfterHit(muteAt1: Self.openhat, groups: true)
        let (mutedFree, _) = openAfterHit(muteAt1: Self.openhat, groups: false)
        #expect(mutedFree > 1e-6)
        #expect(mutedChoked <= mutedFree * 0.01, "muted OPEN cut: \(mutedChoked) vs \(mutedFree)")

        // A muted HIHAT's steps do not cut OPEN.
        let (_, hatMuted) = openAfterHit(muteHat: true, groups: true)
        let (_, hatMutedFree) = openAfterHit(muteHat: true, groups: false)
        #expect(hatMuted == hatMutedFree)

        // KICK soloed: HIHAT's silent steps do not cut OPEN.
        let (_, soloed) = openAfterHit(soloKickAt1: true, groups: true)
        let (soloFreeEnergy, soloFree) = openAfterHit(soloKickAt1: true, groups: false)
        #expect(soloFreeEnergy > 1e-6)
        #expect(soloed == soloFree)
    }

    // MARK: - Export

    @Test("export follows user groups and the same-step preference")
    func exportFollowsGroupsAndPreference() {
        // BASS rings from step 0, the KICK on step 4 cuts it; both on step
        // 8 with Lower track wins: BASS (lower) cuts the KICK.
        let hits = [Self.bass: [0, 8], Self.kick: [4, 8]]
        func rig(groups: Bool) -> EngineRig {
            OfflineRenderTests.makeRig(hits: hits) { e in
                if groups {
                    e.patternView.setChokeGroup(2, for: Self.kick)
                    e.patternView.setChokeGroup(2, for: Self.bass)
                }
                e.patternView.setChokeLowerWins(true)
            }
        }
        let grouped = rig(groups: true)
        let S = OfflineRenderTests.stepSamples(grouped)
        let N = 16 * S
        let file = OfflineRenderTests.export(grouped, tail: .ringOut)[0]
        let liveOut = OfflineRenderTests.live(grouped, samples: N)
        #expect(file.left.count > N)
        #expect(OfflineRenderTests.maxDiff(Array(file.left[0..<N]), liveOut.l) == 0)
        #expect(OfflineRenderTests.maxDiff(Array(file.right[0..<N]), liveOut.r) == 0)

        let sel = [Self.index(Self.kick), Self.index(Self.bass)]
        let stems = OfflineRenderTests.export(rig(groups: true), tracks: sel, tail: .ringOut, output: .stems)
        let free = OfflineRenderTests.export(rig(groups: false), tracks: sel, tail: .ringOut, output: .stems)
        func e(_ b: StereoBuffer, _ r: Range<Int>) -> Double {
            Self.energy(b.left[r]) + Self.energy(b.right[r])
        }
        // Kick on bass at step 4 (the bass stem, steps 4..<8 after 10 ms).
        let bassCut = (4 * S + Self.tenMs)..<(8 * S)
        #expect(e(free[1], bassCut) > 1e-6)
        #expect(e(stems[1], bassCut) <= e(free[1], bassCut) * 0.01,
                "kick cuts bass: \(e(stems[1], bassCut)) vs \(e(free[1], bassCut))")
        // Same step 8, Lower track wins: the kick is cut, the bass plays.
        let kickCut = (8 * S + Self.tenMs)..<(12 * S)
        #expect(e(free[0], kickCut) > 1e-6)
        #expect(e(stems[0], kickCut) <= e(free[0], kickCut) * 0.01,
                "bass wins step 8: kick \(e(stems[0], kickCut)) vs \(e(free[0], kickCut))")
        #expect(e(stems[1], kickCut) > 1e-6)
    }
}
