import Testing
import Foundation
@testable import GroovyBox

/// MONO in the render pipeline (pass 1): a new hit on a MONO track queues a
/// self-choke right before its own trigger, so the track's previous voice
/// fades over the choke fade from the new hit's sample. Live render through
/// `EngineRig`; per-track output is the voice pool's signed track buffer
/// (pre-FX), so voices add linearly and `A - (D - E)` isolates what is
/// left of the first hit.
@Suite("Mono render")
@MainActor
struct MonoRenderTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig
    typealias Choke = ChokeGroupRenderTests
    typealias Offline = OfflineRenderTests

    static let openhat = "openhat", hihat = "hihat", kick = "kick", bass = "bass"
    static let fade = Choke.chokeFade
    /// -80 dBFS.
    static let floor: Float = 1e-4

    /// Signed L and R of every track, and the master, per sample.
    struct Signed {
        var l: [[Float]]
        var r: [[Float]]
        var masterL: [Float]
        var masterR: [Float]
    }

    /// `samples` of live output in callbacks of `frames`.
    static func run(_ rig: EngineRig, samples: Int, frames: Int = 512) -> Signed {
        var out = Signed(l: Array(repeating: [], count: Const.tracks.count),
                         r: Array(repeating: [], count: Const.tracks.count),
                         masterL: [], masterR: [])
        var done = 0
        while done < samples {
            let n = min(frames, samples - done)
            rig.render(frames: n)
            for t in Const.tracks.indices {
                out.l[t] += UnsafeBufferPointer(start: rig.engine.streaming.output(track: t, channel: 0), count: n)
                out.r[t] += UnsafeBufferPointer(start: rig.engine.streaming.output(track: t, channel: 1), count: n)
            }
            out.masterL += UnsafeBufferPointer(start: rig.left, count: n)
            out.masterR += UnsafeBufferPointer(start: rig.right, count: n)
            done += n
        }
        return out
    }

    static func rig(_ hits: [String: [Int]], mono: [String] = [],
                    setup: @escaping (PatternView) -> Void = { _ in }) -> EngineRig {
        Choke.makeRig(hits: hits) { pv in
            Choke.clearGroups(pv)
            setup(pv)
            for t in mono { pv.setMono(true, for: t) }
        }
    }

    static func peak(_ x: some Collection<Float>) -> Float { x.reduce(0) { max($0, abs($1)) } }
    static func energy(_ x: some Collection<Float>) -> Double { x.reduce(0) { $0 + Double($1) * Double($1) } }
    static func residual(_ a: [Float], _ d: [Float], _ e: [Float], _ r: Range<Int>) -> [Float] {
        r.map { a[$0] - (d[$0] - e[$0]) }
    }
    static func difference(_ d: [Float], _ e: [Float], _ r: Range<Int>) -> [Float] {
        r.map { d[$0] - e[$0] }
    }

    @Test("MONO on: a new hit fades the track's previous hit within the choke fade")
    func monoCutsPreviousHit() {
        let t = Const.tracks.firstIndex(of: Self.openhat)!
        let A = Self.rig([Self.openhat: [0, 2]], mono: [Self.openhat])
        let S = Choke.stepSamples(A)
        let n = 6 * S
        let a = Self.run(A, samples: n)
        let d = Self.run(Self.rig([Self.openhat: [0, 2]]), samples: n)
        let e = Self.run(Self.rig([Self.openhat: [0]]), samples: n)
        let after = (2 * S + Self.fade)..<n
        for (ac, dc, ec) in [(a.l[t], d.l[t], e.l[t]), (a.r[t], d.r[t], e.r[t])] {
            #expect(Array(ac[0..<(2 * S)]) == Array(dc[0..<(2 * S)]), "untouched before the second hit")
            #expect(Self.energy(Self.difference(dc, ec, after)) > 1e-6, "the second hit sounds")
            #expect(Self.energy(ec[after]) > 1e-6, "the first hit rings on without MONO")
            #expect(Self.peak(Self.residual(ac, dc, ec, after)) < Self.floor, "first hit below -80 dBFS")
        }
    }

    @Test("MONO on: two hits in one callback fade the first, they do not cut it")
    func sameBlockHitsFadeNotCut() {
        let t = Const.tracks.firstIndex(of: Self.openhat)!
        let A = Self.rig([Self.openhat: [0, 1]], mono: [Self.openhat])
        let S = Choke.stepSamples(A)
        #expect(S < 4096, "both hits land in the first 4096-frame callback")
        let n = 5 * S
        let a = Self.run(A, samples: n, frames: 4096)
        let d = Self.run(Self.rig([Self.openhat: [0, 1]]), samples: n, frames: 4096)
        let e = Self.run(Self.rig([Self.openhat: [0]]), samples: n, frames: 4096)
        for (ac, dc, ec) in [(a.l[t], d.l[t], e.l[t]), (a.r[t], d.r[t], e.r[t])] {
            #expect(Array(ac[0..<S]) == Array(dc[0..<S]))
            let fading = Self.residual(ac, dc, ec, S..<(S + Self.fade))
            #expect(Self.energy(fading) > 1e-8, "the first hit fades over the choke fade")
            #expect(Self.peak(Self.residual(ac, dc, ec, (S + Self.fade)..<n)) < Self.floor)
        }
    }

    @Test("MONO switched on and off again renders bit-identically to never on")
    func monoOffIsBitIdentical() {
        let hits = [Self.kick: [0, 4, 8], Self.openhat: [0, 1, 2], Self.bass: [0, 2]]
        let x = Self.rig(hits)
        let y = Self.rig(hits) { pv in
            for t in Const.tracks { pv.setMono(true, for: t) }
            for t in Const.tracks { pv.setMono(false, for: t) }
        }
        let S = Choke.stepSamples(x)
        let a = Self.run(x, samples: 8 * S), b = Self.run(y, samples: 8 * S)
        #expect(Self.energy(a.masterL) > 1e-6)
        #expect(a.masterL == b.masterL)
        #expect(a.masterR == b.masterR)
    }

    @Test("MONO inside a choke group with Lower track wins changes nothing the group already decides")
    func monoWithChokeGroupLowerWins() {
        let hits = [Self.hihat: [0, 4], Self.openhat: [4]]
        let grouped: (PatternView) -> Void = { pv in
            pv.setChokeGroup(1, for: Self.hihat)
            pv.setChokeGroup(1, for: Self.openhat)
            pv.setChokeLowerWins(true)
        }
        let on = Self.rig(hits, mono: [Self.hihat], setup: grouped)
        let off = Self.rig(hits, setup: grouped)
        let S = Choke.stepSamples(on)
        let a = Self.run(on, samples: 8 * S), b = Self.run(off, samples: 8 * S)
        for name in [Self.hihat, Self.openhat] {
            let t = Const.tracks.firstIndex(of: name)!
            #expect(a.l[t] == b.l[t], "\(name) L")
            #expect(a.r[t] == b.r[t], "\(name) R")
        }
        let h = Const.tracks.firstIndex(of: Self.hihat)!
        let tail = (4 * S + Self.fade)..<(8 * S)
        #expect(Self.energy(a.l[h][tail]) + Self.energy(a.r[h][tail]) < 1e-12)
        #expect(Self.energy(b.l[h][tail]) + Self.energy(b.r[h][tail]) < 1e-12)
        let o = Const.tracks.firstIndex(of: Self.openhat)!
        #expect(Self.energy(a.l[o][tail]) > 1e-6, "OPEN plays")
    }

    @Test("MONO on a two-stem track: stems on one step both play, as with MONO off")
    func twoStemsOnOneStepBothPlay() throws {
        let t = Const.tracks.firstIndex(of: Self.openhat)!
        let poly: (PatternView) -> Void = { pv in
            pv.setRhythmMode(track: Self.openhat,
                             mode: .polyrhythm(PolyrhythmGenerator(k1: 3, n1: 8, k2: 4, n2: 8)))
        }
        let on = Self.rig([:], mono: [Self.openhat], setup: poly)
        let off = Self.rig([:], setup: poly)
        let track = on.engine.patternView.pending.tracks[t]
        let a = try #require(track.stemA), b = try #require(track.stemB)
        #expect(a[0] && b[0], "both stems hit step 0")
        let next = try #require((1..<8).first { a[$0] || b[$0] })
        let S = Choke.stepSamples(on)
        let n = (next + 2) * S
        let x = Self.run(on, samples: n), y = Self.run(off, samples: n)
        let upToNext = 0..<(next * S)
        #expect(Self.energy(x.l[t][upToNext]) > 1e-6, "stem A (left) sounds")
        #expect(Self.energy(x.r[t][upToNext]) > 1e-6, "stem B (right) sounds")
        #expect(Array(x.l[t][upToNext]) == Array(y.l[t][upToNext]))
        #expect(Array(x.r[t][upToNext]) == Array(y.r[t][upToNext]))
        // Two stems on step 0 sound louder than one stem would: both play.
        let single = Self.run(Self.rig([Self.openhat: [0]], mono: [Self.openhat]), samples: n)
        #expect(Self.energy(x.l[t][upToNext]) + Self.energy(x.r[t][upToNext])
                > 1.2 * (Self.energy(single.l[t][upToNext]) + Self.energy(single.r[t][upToNext])))
        // From the next hit on, MONO fades the step-0 voices.
        #expect(Array(x.l[t][(next * S)...]) != Array(y.l[t][(next * S)...]))
    }

    @Test("grooves delay a step by less than one step, so hits never swap order")
    func groovesNeverReorderHits() {
        for (name, offsets) in Const.grooveStyles {
            #expect(offsets.allSatisfy { $0 >= 0 && $0 < 1 }, "\(name)")
        }
    }

    @Test("export follows MONO and equals the live render")
    func exportFollowsMono() {
        let rig = Offline.makeRig(hits: [Self.openhat: [0, 2]]) {
            $0.patternView.setMono(true, for: Self.openhat)
        }
        let S = Offline.stepSamples(rig)
        let N = 16 * S
        let file = Offline.export(rig, tail: .ringOut)[0]
        let live = Offline.playback(rig, samples: N)
        #expect(Offline.maxDiff(Array(file.left.prefix(N)), live.l) == 0)
        #expect(Offline.maxDiff(Array(file.right.prefix(N)), live.r) == 0)

        let free = Offline.makeRig(hits: [Self.openhat: [0, 2]])
        let other = Offline.export(free, tail: .ringOut)[0]
        let r = (2 * S + Self.fade)..<(6 * S)
        #expect(Self.energy(r.map { file.left[$0] - other.left[$0] }) > 1e-6, "MONO changes the export")
    }
}
