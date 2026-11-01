import Testing
import Foundation
@testable import GroovyBox

/// `OfflineRender` (export matches playback, Task 3): an export renders
/// through the live `sequencerRender` with a private `ExportSnapshot`, so
/// it sounds like playback: LFOs on FX and mix, choke, solo, track FX on
/// stems, LOOP / RING OUT tails. Compared against the live render path
/// (`EngineRig`, 512-frame callbacks from `prepareTransport`).
@Suite("Offline render")
@MainActor
struct OfflineRenderTests {
    typealias EngineRig = AudioThreadSafetyTests.EngineRig

    static let kick = "kick", snare = "snare", hihat = "hihat", openhat = "openhat"
    static func index(_ name: String) -> Int { Const.tracks.firstIndex(of: name)! }
    static let all = Array(Const.tracks.indices)
    static let hold = 6615
    static let floor: Float = 0.001

    // MARK: - Helpers

    /// An engine rig playing only `hits`, with `setup` (FX, LFOs, solo)
    /// applied, transport prepared as at Play and the live filter bank
    /// primed the way the snapshot primes its own.
    static func makeRig(hits: [String: [Int]], stepCount: Int = 16,
                        setup: (SequencerEngine) -> Void = { _ in }) -> EngineRig {
        let rig = EngineRig { pv in
            pv.setAllLengths(stepCount)
            pv.clearAll()
            for (track, steps) in hits {
                for s in steps { pv.setStep(track: track, step: s, active: true) }
            }
        }
        let engine = rig.engine
        setup(engine)
        engine.applyAllTrackFX()
        engine.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
        primeLiveFilters(engine)
        return rig
    }

    static func primeLiveFilters(_ engine: SequencerEngine) {
        let fx = engine.testTrackFXStates
        for i in fx.indices {
            engine.filterBank.prime(channel: i, params: FXProcessor.filterParams(state: fx[i], modulation: nil))
        }
        engine.filterBank.prime(channel: FilterBank.masterChannel,
                                params: FXProcessor.filterParams(state: engine.testMasterFXState,
                                                                 modulation: nil))
    }

    static func editFX(_ engine: SequencerEngine, _ track: String,
                       _ change: (inout TrackFXUIState) -> Void) {
        var ui = engine.patternView.trackFX(track)
        change(&ui)
        engine.patternView.setTrackFX(track, ui)
    }

    static func bind(_ lfo: LFO, track: String, _ kind: ModTarget, amount: Double,
                     sync division: LFODivision? = nil) {
        lfo.enabled = true
        if let division {
            lfo.rateMode = .sync
            lfo.division = division
        }
        lfo.bindings.append(LFOBinding(target: LFOTarget(trackIndex: index(track), kind: kind),
                                       amount: amount))
    }

    /// `samples` of live output in 512-frame callbacks.
    static func live(_ rig: EngineRig, samples: Int) -> (l: [Float], r: [Float]) {
        var l: [Float] = [], r: [Float] = []
        l.reserveCapacity(samples); r.reserveCapacity(samples)
        var done = 0
        while done < samples {
            let n = min(512, samples - done)
            rig.render(frames: n)
            l += UnsafeBufferPointer(start: rig.left, count: n)
            r += UnsafeBufferPointer(start: rig.right, count: n)
            done += n
        }
        return (l, r)
    }

    static func export(_ rig: EngineRig, dry: Bool = false, tracks: [Int] = all, steps: Int = 16,
                       repetitions: Int = 1, tail: ExportTail,
                       output: OfflineRender.Output = .mix,
                       adjust: (ExportSnapshot) -> Void = { _ in }) -> [StereoBuffer] {
        let snap = rig.engine.makeExportSnapshot(dry: dry)
        adjust(snap)
        return OfflineRender.render(snap, trackIndices: tracks, steps: steps,
                                    repetitions: repetitions, tail: tail, output: output)
    }

    static func maxDiff(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count else { return .infinity }
        return zip(a, b).reduce(0) { max($0, abs($1.0 - $1.1)) }
    }

    static func maxDiff(_ a: StereoBuffer, _ b: StereoBuffer) -> Float {
        max(maxDiff(a.left, b.left), maxDiff(a.right, b.right))
    }

    static func peak(_ x: ArraySlice<Float>) -> Float { x.reduce(0) { max($0, abs($1)) } }
    static func energy(_ x: ArraySlice<Float>) -> Double { x.reduce(0) { $0 + Double($1) * Double($1) } }
    static func rms(_ x: ArraySlice<Float>) -> Double { (energy(x) / Double(max(1, x.count))).squareRoot() }

    static func stepSamples(_ rig: EngineRig) -> Int {
        SequencerPosition.stepSamples(bpm: rig.engine.patternView.pending.bpm)
    }

    // MARK: - Live match

    @Test("RING OUT's first N samples equal the live render from Play; the filter sweep is in it")
    func ringOutMatchesLiveStart() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
            Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: 0.5, sync: .bars1)
            Self.bind(e.lfos[1], track: Self.kick, .pan, amount: 0.5, sync: .half)
        }
        let S = Self.stepSamples(rig)
        let N = 16 * S
        let file = Self.export(rig, tail: .ringOut)[0]
        let liveOut = Self.live(rig, samples: N)
        #expect(file.left.count > N)
        #expect(Self.maxDiff(Array(file.left[0..<N]), liveOut.l) <= 1e-4)
        #expect(Self.maxDiff(Array(file.right[0..<N]), liveOut.r) <= 1e-4)
        let peaks = (0..<4).map { b in Self.peak(file.left[(b * 4 * S)..<((b + 1) * 4 * S)]) }
        let hi = peaks.max()!, lo = peaks.min()!
        #expect(hi > 0.01)
        #expect((hi - lo) / hi > 0.1, "per-beat peaks \(peaks)")
    }

    // MARK: - Pan LFO in stems

    static func panRatios(division: LFODivision) -> (Double, Double) {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.bind(e.lfos[0], track: Self.kick, .pan, amount: 1, sync: division)
        }
        let S = Self.stepSamples(rig)
        let stem = Self.export(rig, tracks: [Self.index(Self.kick)], tail: .ringOut, output: .stems)[0]
        func ratio(_ beat: Int) -> Double {
            let r = (beat * 4 * S)..<((beat + 1) * 4 * S)
            return 20 * log10(Double(Self.peak(stem.left[r])) / Double(Self.peak(stem.right[r])))
        }
        return (ratio(0), ratio(1))
    }

    @Test("a pan LFO moves the kick stem's stereo image between beats")
    func panLFOInStems() {
        let (a, b) = Self.panRatios(division: .bars1)
        #expect(abs(a - b) > 3, "beat 1 \(a) dB, beat 2 \(b) dB")
    }

    // MARK: - Choke

    static func openEnergyInSteps2to3(selected: [Int], noGroups: Bool) -> Double {
        let rig = Self.makeRig(hits: [Self.openhat: [0], Self.hihat: [2]])
        let S = Self.stepSamples(rig)
        let stems = Self.export(rig, tracks: selected, tail: .ringOut, output: .stems) { snap in
            if noGroups {
                for t in snap.pattern.tracks.indices { snap.pattern.tracks[t].chokeGroup = 0 }
            }
        }
        let open = stems[selected.firstIndex(of: Self.index(Self.openhat))!]
        #expect(open.name == Self.openhat)
        // The choke fades from the closed hat's hit (step 2) over 180
        // samples; measure from the end of the fade.
        let r = (2 * S + 180)..<(4 * S)
        return Self.energy(open.left[r]) + Self.energy(open.right[r])
    }

    @Test("the closed hat chokes the open hat in an export")
    func chokeApplies() {
        let sel = [Self.index(Self.openhat), Self.index(Self.hihat)]
        let choked = Self.openEnergyInSteps2to3(selected: sel, noGroups: false)
        let free = Self.openEnergyInSteps2to3(selected: sel, noGroups: true)
        #expect(free > 1e-6)
        #expect(choked <= free * 0.01, "choked \(choked) free \(free)")
    }

    @Test("an unselected audible hat still chokes an exported open hat stem")
    func unselectedTrackStillChokes() {
        let sel = [Self.index(Self.openhat)]
        let choked = Self.openEnergyInSteps2to3(selected: sel, noGroups: false)
        let free = Self.openEnergyInSteps2to3(selected: sel, noGroups: true)
        #expect(free > 1e-6)
        #expect(choked <= free * 0.01, "choked \(choked) free \(free)")
    }

    // MARK: - Solo, stems, master

    @Test("solo applies: a soloed kick with a snare playing exports as the kick alone")
    func soloApplies() {
        let soloed = Self.makeRig(hits: [Self.kick: [0, 8], Self.snare: [4, 12]]) { e in
            e.patternView.setSoloed(track: Self.kick, soloed: true)
        }
        let alone = Self.makeRig(hits: [Self.kick: [0, 8]])
        let a = Self.export(soloed, tail: .ringOut)[0]
        let b = Self.export(alone, tail: .ringOut)[0]
        #expect(Self.peak(a.left[...]) > 0.01)
        #expect(Self.maxDiff(a, b) <= 1e-6)
    }

    @Test("stems carry their track FX and never the master")
    func stemsCarryTrackFXNotMaster() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 200 }
        }
        let k = [Self.index(Self.kick)]
        let wet = Self.export(rig, tracks: k, tail: .loop, output: .stems)[0]
        let dry = Self.export(rig, dry: true, tracks: k, tail: .loop, output: .stems)[0]
        #expect(wet.name == Self.kick)
        #expect(Self.maxDiff(wet, dry) > 0.01)

        Self.editFX(rig.engine, PatternView.masterFXKey) { $0.crushOn = true; $0.crushBits = 3 }
        let crushed = Self.export(rig, tracks: k, tail: .loop, output: .stems)[0]
        #expect(Self.maxDiff(wet, crushed) == 0)
        // The master crush is on: it does colour the mix.
        let mixCrushed = Self.export(rig, tracks: k, tail: .loop)[0]
        Self.editFX(rig.engine, PatternView.masterFXKey) { $0.crushOn = false }
        let mixClean = Self.export(rig, tracks: k, tail: .loop)[0]
        #expect(Self.maxDiff(mixCrushed, mixClean) > 0.01)
    }

    // MARK: - LOOP

    /// A kick through a 1 s FDN reverb (a short tail: it crosses the seam
    /// but is gone a pass later, so playback's second pass is already the
    /// steady state), optionally with a synced filter LFO.
    static func shortTailRig(lfo: Bool) -> EngineRig {
        Self.makeRig(hits: [Self.kick: [0, 12]]) { e in
            Self.editFX(e, Self.kick) {
                $0.filterOn = true; $0.filterFreq = 1500
                $0.reverbType = 1; $0.rvDecay = 1
            }
            if lfo {
                Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: 0.5, sync: .quarter)
            }
        }
    }

    @Test("LOOP is the steady-state pass of playback: with a short tail, the second pass")
    func loopIsSteadyStatePass() {
        let rig = Self.shortTailRig(lfo: false)
        let N = 16 * Self.stepSamples(rig)
        let loop = Self.export(rig, tail: .loop)[0]
        let cold = Self.export(rig, tail: .ringOut)[0]
        let liveOut = Self.live(rig, samples: 2 * N)
        #expect(loop.left.count == N)
        #expect(Self.maxDiff(loop.left, Array(liveOut.l[N..<(2 * N)])) <= 1e-4)
        #expect(Self.maxDiff(loop.right, Array(liveOut.r[N..<(2 * N)])) <= 1e-4)
        #expect(Self.rms(loop.left[0..<64]) > 1e-4)
        // What the first samples carry beyond a cold start: the tail.
        let carried = (0..<64).map { loop.left[$0] - cold.left[$0] }
        #expect(Self.rms(carried[...]) > 1e-4)
    }

    @Test("LOOP with a synced LFO restarts it: within the steady-state tolerance of playback's second pass")
    func loopRestartsSyncedLFO() {
        // Playback's first pass runs on Play's block grid, every later pass
        // on another, so the per-block LFO values differ slightly and the
        // tail pass 1 carries into pass 2 is not quite the steady-state
        // tail (about 2e-4 here): the file is within the steady-state
        // tolerance of the second pass, not bit-close.
        let rig = Self.shortTailRig(lfo: true)
        let N = 16 * Self.stepSamples(rig)
        let loop = Self.export(rig, tail: .loop)[0]
        let liveOut = Self.live(rig, samples: 2 * N)
        #expect(loop.left.count == N)
        #expect(Self.maxDiff(loop.left, Array(liveOut.l[N..<(2 * N)])) <= OfflineRender.loopSteadyTolerance)
        #expect(Self.maxDiff(loop.right, Array(liveOut.r[N..<(2 * N)])) <= OfflineRender.loopSteadyTolerance)
        // The LFO restarts with the pass: the file is not the unmodulated one.
        let still = Self.export(Self.shortTailRig(lfo: false), tail: .loop)[0]
        #expect(Self.maxDiff(loop, still) > 0.01)
    }

    @Test("LOOP with a long tail is the steady state: the next pass equals the file")
    func loopSeamWithLongTail() {
        // An 8 s FDN reverb outlives a 2 s pass several times over, so one
        // warm-up pass leaves the file start short of the tail its end
        // carries. Two repetitions: the second half is the pass that
        // follows the first in the loop. (FDN, not a BBD delay: a BBD's
        // clock is not locked to the step grid, so it never repeats pass
        // for pass.)
        let rig = Self.makeRig(hits: [Self.kick: [0, 12]]) { e in
            Self.editFX(e, Self.kick) {
                $0.reverbType = 1; $0.rvDecay = 8; $0.rvMix = 0.6
            }
        }
        let N = 16 * Self.stepSamples(rig)
        let file = Self.export(rig, repetitions: 2, tail: .loop)[0]
        #expect(file.left.count == 2 * N)
        let a = StereoBuffer(left: Array(file.left[0..<N]), right: Array(file.right[0..<N]), name: "a")
        let b = StereoBuffer(left: Array(file.left[N...]), right: Array(file.right[N...]), name: "b")
        #expect(Self.peak(file.left[...]) > 0.01)
        #expect(Self.maxDiff(a, b) <= 1e-3, "pass to pass \(Self.maxDiff(a, b))")
    }

    @Test("LOOP of 16 steps of a 32-step pattern records steps 0-15")
    func loopRestartsTheSegment() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 20]], stepCount: 32)
        let S = Self.stepSamples(rig)
        let N = 16 * S
        let loop = Self.export(rig, tail: .loop)[0]
        let cold = Self.export(rig, tail: .ringOut)[0]
        #expect(loop.left.count == N)
        // Step 20 would land at step 4 of the recorded pass.
        #expect(Self.peak(loop.left[(4 * S)..<(6 * S)]) < 1e-4)
        #expect(Self.peak(loop.left[0..<S]) > 0.01)
        #expect(Self.maxDiff(Array(loop.left[0..<N]), Array(cold.left[0..<N])) <= 1e-3)
    }

    // MARK: - RING OUT

    @Test("RING OUT runs past the pattern and ends quiet")
    func ringOutEndsQuiet() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.delayType = 2; $0.dlFeedback = 0.6 }
        }
        let N = 16 * Self.stepSamples(rig)
        // The hold: 150 ms plus the kick's 60 ms delay.
        let delay = rig.engine.makeExportSnapshot(dry: false)
            .trackDelays[Self.index(Self.kick)].longestDelaySamples
        #expect(delay == 60 * Const.sampleRate / 1000)
        let hold = Self.hold + delay
        // A stem: the end rule measures the stems as written (a mix is
        // measured before its master bus).
        let file = Self.export(rig, tracks: [Self.index(Self.kick)], tail: .ringOut, output: .stems)[0]
        #expect(file.left.count > N)
        #expect(file.left.count < N + 30 * Const.sampleRate)
        let end = file.left.count
        #expect(Self.peak(file.left[(end - hold)..<end]) < Self.floor)
        #expect(Self.peak(file.right[(end - hold)..<end]) < Self.floor)
        // The file ends one hold after the last sample at or above the floor.
        #expect(max(Self.peak(file.left[(end - hold - 1)..<(end - hold)]),
                    Self.peak(file.right[(end - hold - 1)..<(end - hold)])) >= Self.floor)
    }

    @Test("RING OUT holds for the longest delay, so a late echo is in the file")
    func ringOutKeepsLateEchoes() {
        let rig = Self.makeRig(hits: [Self.kick: [12]]) { e in
            Self.editFX(e, Self.kick) { $0.delayType = 2; $0.dlTime = 1000; $0.dlFeedback = 0.4 }
        }
        let S = Self.stepSamples(rig)
        let N = 16 * S
        let echo = 12 * S + Const.sampleRate      // the first echo, after N
        #expect(echo > N)
        let file = Self.export(rig, tail: .ringOut)[0]
        #expect(file.left.count > echo + 512)
        // The kick itself has died away well before its first echo.
        let kickTail = (12 * S + Const.sampleRate / 2)..<(echo - 512)
        #expect(Self.peak(file.left[kickTail]) < Self.floor)
        let late = (echo - 512)..<file.left.count
        #expect(max(Self.peak(file.left[late]), Self.peak(file.right[late])) >= Self.floor)
    }

    @Test("RING OUT ends with TAPE on: its noise floor is after the end rule")
    func ringOutEndsWithTapeOn() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 12]]) { e in
            e.setAnalogParams(["tape_bypass": 0])
        }
        let N = 16 * Self.stepSamples(rig)
        let file = Self.export(rig, tail: .ringOut)[0]
        // The tape hiss is in the file (above the floor at its end)...
        let end = file.left.count
        #expect(Self.peak(file.left[(end - 512)..<end]) >= Self.floor)
        // ...but the kick's tail ends it, far short of the 30 s cap.
        #expect(file.left.count > N)
        #expect(file.left.count < N + 2 * Const.sampleRate, "length \(file.left.count - N) past N")
    }

    @Test("RING OUT stops 30 s past the pattern when the tail never dies")
    func ringOutCapped() {
        let rig = Self.makeRig(hits: [Self.kick: [0]]) { e in
            // A BBD delay at its top feedback (0.9) keeps repeating above
            // -60 dBFS for longer than 30 s. (A held stutter does not: it
            // recaptures the silence after one loop.)
            Self.editFX(e, Self.kick) {
                $0.delayType = 2; $0.dlFeedback = 0.9; $0.dlMix = 1; $0.dlTime = 100
            }
        }
        let N = 16 * Self.stepSamples(rig)
        let file = Self.export(rig, tail: .ringOut)[0]
        #expect(file.left.count == N + 30 * Const.sampleRate)
    }

    // MARK: - Dry

    @Test("a dry export ignores the tail: both are N long and identical")
    func dryIgnoresTail() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.delayType = 2; $0.dlFeedback = 0.6 }
        }
        let N = 16 * Self.stepSamples(rig)
        let a = Self.export(rig, dry: true, tail: .ringOut)[0]
        let b = Self.export(rig, dry: true, tail: .loop)[0]
        #expect(a.left.count == N)
        #expect(Self.maxDiff(a, b) == 0)
        #expect(Self.peak(a.left[...]) > 0.01)
    }

    // MARK: - LFO phases

    @Test("synced LFO exports are deterministic")
    func syncedExportsAreDeterministic() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
            Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: 0.5, sync: .half)
        }
        let a = Self.export(rig, tail: .loop)[0]
        let b = Self.export(rig, tail: .loop)[0]
        #expect(Self.maxDiff(a, b) == 0)
    }

    @Test("a free LFO starts at its live phase")
    func freeLFOStartsAtLivePhase() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
            Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: 0.5)
            e.lfos[0].rateHz = 0.5
        }
        rig.engine.lfos[0].phase = 0.25
        let a = Self.export(rig, tail: .ringOut)[0]
        rig.engine.lfos[0].phase = 0.75
        let b = Self.export(rig, tail: .ringOut)[0]
        #expect(Self.maxDiff(a, b) > 1e-3)
    }

    // MARK: - Live state

    @Test("an export leaves the live engine's output untouched")
    func exportLeavesLiveStateAlone() {
        func rig() -> EngineRig {
            Self.makeRig(hits: [Self.kick: [0, 4, 8, 12], Self.hihat: [2, 6]]) { e in
                Self.editFX(e, Self.kick) {
                    $0.filterOn = true; $0.filterFreq = 800; $0.delayType = 2; $0.dlFeedback = 0.6
                    $0.stutterOn = true
                }
                Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: 0.5, sync: .quarter)
                Self.bind(e.lfos[1], track: Self.kick, .pan, amount: 0.5)
            }
        }
        let a = rig(), control = rig()
        let before = 20 * 512
        _ = Self.live(a, samples: before)
        _ = Self.live(control, samples: before)
        let file = Self.export(a, tail: .loop)[0]
        #expect(Self.peak(file.left[...]) > 0.01)
        let after = 40 * 512
        let x = Self.live(a, samples: after), y = Self.live(control, samples: after)
        #expect(Self.maxDiff(x.l, y.l) == 0)
        #expect(Self.maxDiff(x.r, y.r) == 0)
    }

    // MARK: - Edges

    @Test("an empty selection: a silent mix N long, no stems")
    func emptySelection() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4]])
        let N = 16 * Self.stepSamples(rig)
        let mix = Self.export(rig, tracks: [], tail: .ringOut)
        #expect(mix.count == 1)
        #expect(mix[0].name == "mix")
        #expect(mix[0].left.count == N && mix[0].right.count == N)
        #expect(mix[0].left.allSatisfy { $0 == 0 } && mix[0].right.allSatisfy { $0 == 0 })
        let stems = Self.export(rig, tracks: [], tail: .loop, output: .stems)
        #expect(stems.isEmpty)
    }

    @Test("each repetition replays steps 0..<steps of a longer pattern")
    func repetitionsReplayTheSegment() {
        let rig = Self.makeRig(hits: [Self.kick: [0, 20]], stepCount: 32)
        let S = Self.stepSamples(rig)
        let file = Self.export(rig, dry: true, repetitions: 2, tail: .ringOut)[0]
        #expect(file.left.count == 32 * S)
        // Steps 0 and 16 of the file both play step 0; step 20 never plays.
        #expect(Self.peak(file.left[0..<S]) > 0.01)
        #expect(Self.peak(file.left[(16 * S)..<(17 * S)]) > 0.01)
        #expect(Self.peak(file.left[(20 * S)..<(22 * S)]) < 1e-4)
    }
}
