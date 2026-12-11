import Testing
import Foundation
import GroovyDSP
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

    /// As RING OUT primes its track filters (filter follow-ups C1): block
    /// 0's LFO offsets, from copies of the live LFOs, on every track channel
    /// of the live bank; a channel an envelope moves is armed to prime on
    /// its first sub-block instead (ruling 18). Play itself keeps the
    /// unmodulated prime.
    static func primeLiveFiltersForRingOut(_ engine: SequencerEngine) {
        let armed = OfflineRender.envelopeFilterTracks(engine.streaming.lastEnvelopes)
        var position = SequencerPosition()
        let bpm = engine.patternView.pending.bpm
        position.reset(bpm: bpm)
        position.armForStart()
        let table = OfflineRender.blockZeroModulation(
            lfos: engine.lfos, bpm: bpm, gridSteps: position.gridSteps(afterFrames: OfflineRender.blockSize),
            frames: OfflineRender.blockSize)
        let fx = engine.testTrackFXStates
        for i in fx.indices {
            if armed.contains(i) {
                engine.filterBank.armPrime(channel: i)
                continue
            }
            let row = table.modulation(track: i)
            engine.filterBank.prime(channel: i, params: FXProcessor.filterParams(
                state: fx[i], modulation: row.hasAnyOffset ? row : nil))
        }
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

    /// Playback from Play through `samples` in whole callbacks of
    /// `OfflineRender.blockSize` (512), the export's block grid; the last
    /// callback runs past `samples` and is trimmed. Block-rate modulation
    /// (LFOs) is evaluated at each block's end, so a reference whose last
    /// callback is cut at `samples` is not playback: compare an export
    /// through `N` against this, not `live`.
    static func playback(_ rig: EngineRig, samples: Int) -> (l: [Float], r: [Float]) {
        let b = OfflineRender.blockSize
        let blocks = (samples + b - 1) / b
        let out = live(rig, samples: blocks * b)
        return (Array(out.l[0..<samples]), Array(out.r[0..<samples]))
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
        // RING OUT starts its filters on block 0's modulated cutoff (C1);
        // Play does not, so the live reference is primed the same way.
        Self.primeLiveFiltersForRingOut(rig.engine)
        let S = Self.stepSamples(rig)
        let N = 16 * S
        let file = Self.export(rig, tail: .ringOut)[0]
        let liveOut = Self.playback(rig, samples: N)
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
            .fxChain.delays[Self.index(Self.kick)].longestDelaySamples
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
            // A BBD delay at its top feedback (0.9) and longest time (1365 ms):
            // the repeats die away (loop gain is FDBK), but 0.9 per repeat
            // takes about 80 s to fall below -60 dBFS, well past the 30 s cap.
            // (A held stutter does not: it recaptures the silence after one loop.)
            Self.editFX(e, Self.kick) {
                $0.delayType = 2; $0.dlFeedback = 0.9; $0.dlMix = 1; $0.dlTime = 1365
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

    // MARK: - Sample-and-hold (seeded per play)

    /// The fixed S&H seeds the export tests run on (never the seed Play
    /// draws: a check on a random draw flakes when the dice land badly).
    static let sampleHoldSeeds: [UInt64] = [0x5EED, 0x5EED + 1, 0x5EED + 2]

    /// The kick on every beat through an 800 Hz filter whose FREQ an S&H
    /// LFO (synced to quarters, amount 0.5) moves: a new level per beat.
    /// Play draws a random seed; the rig checks it did, then reseeds with
    /// the fixed `seed`.
    static func sampleHoldRig(seed: UInt64 = sampleHoldSeeds[0]) -> EngineRig {
        let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
            Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
            e.lfos[0].shape = .sampleHold
            Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: 0.5, sync: .quarter)
        }
        #expect(rig.engine.lfos[0].sampleHoldSeed != 0, "Play drew a seed")
        rig.engine.lfos[0].reseedSampleHold(seed)
        return rig
    }

    /// A LOOP export of `rig` and the number of progress reports it made
    /// (one per rendered block, warm-up included).
    static func loopWithReports(_ rig: EngineRig) -> (file: StereoBuffer, reports: Int) {
        final class Count: @unchecked Sendable { var n = 0 }
        let count = Count()
        let progress = ExportProgress { _ in count.n += 1 }
        let snap = rig.engine.makeExportSnapshot(dry: false)
        let out = OfflineRender.render(snap, trackIndices: all, steps: 16, repetitions: 1,
                                       tail: .loop, output: .mix, progress: progress)
        return (out?[0] ?? StereoBuffer(left: [], right: []), count.n)
    }

    /// The most blocks a capped LOOP warm-up renders, halved: a settled
    /// warm-up stays well under it.
    static var cappedReports: Int {
        OfflineRender.loopWarmUpCapSeconds * Const.sampleRate / OfflineRender.blockSize / 2
    }

    @Test("an S&H export equals playback from Play, and a new Play draws new levels")
    func sampleHoldExportMatchesPlayback() {
        var last: (rig: EngineRig, file: StereoBuffer, N: Int)?
        for seed in Self.sampleHoldSeeds {
            let rig = Self.sampleHoldRig(seed: seed)
            Self.primeLiveFiltersForRingOut(rig.engine)
            let S = Self.stepSamples(rig)
            let N = 16 * S
            let file = Self.export(rig, tail: .ringOut)[0]
            let liveOut = Self.playback(rig, samples: N)
            #expect(file.left.count > N)
            #expect(Self.maxDiff(Array(file.left[0..<N]), liveOut.l) <= 1e-4, "seed \(seed)")
            #expect(Self.maxDiff(Array(file.right[0..<N]), liveOut.r) <= 1e-4, "seed \(seed)")
            let peaks = (0..<4).map { b in Self.peak(file.left[(b * 4 * S)..<((b + 1) * 4 * S)]) }
            #expect((peaks.max() ?? 0) > 0.01, "audible, seed \(seed)")
            #expect(Set(peaks).count > 1, "the S&H moves, seed \(seed): per-beat peaks \(peaks)")
            last = (rig, file, N)
        }
        guard let (rig, file, N) = last else { return }

        // A new Play: a new (random) seed, new levels.
        let before = rig.engine.lfos[0].sampleHoldSeed
        rig.engine.prepareTransport(limiterCeiling: Preferences.shared.safetyClipCeiling)
        Self.primeLiveFilters(rig.engine)
        Self.primeLiveFiltersForRingOut(rig.engine)
        #expect(rig.engine.lfos[0].sampleHoldSeed != before, "a new Play draws a new seed")
        let again = Self.export(rig, tail: .ringOut)[0]
        #expect(again.left.count > N)
        #expect(Self.maxDiff(Array(file.left[0..<N]), Array(again.left[0..<N])) > 1e-3)
    }

    @Test("RING OUT equals playback through N with a square LFO moving in the block that reaches N")
    func squareLFOExportMatchesPlaybackThroughN() {
        func makeSquareRig() -> EngineRig {
            let rig = Self.makeRig(hits: [Self.kick: [0, 4, 8, 12]]) { e in
                Self.editFX(e, Self.kick) { $0.filterOn = true; $0.filterFreq = 800 }
                e.lfos[0].shape = .square
                Self.bind(e.lfos[0], track: Self.kick, .filterFreq, amount: -0.5, sync: .quarter)
            }
            Self.primeLiveFiltersForRingOut(rig.engine)
            return rig
        }
        let rig = makeSquareRig()
        let N = 16 * Self.stepSamples(rig)
        // The case needs N inside a block, so the LFO moves in the block
        // that reaches N while the step-12 tail sounds.
        #expect(N % OfflineRender.blockSize != 0)
        let file = Self.export(rig, tail: .ringOut)[0]
        let liveOut = Self.playback(rig, samples: N)
        #expect(file.left.count > N)
        #expect(Self.peak(file.left[(12 * Self.stepSamples(rig))..<N]) > 0.01, "the step-12 tail sounds")
        #expect(Self.maxDiff(Array(file.left[0..<N]), liveOut.l) <= 1e-4)
        #expect(Self.maxDiff(Array(file.right[0..<N]), liveOut.r) <= 1e-4)
        // Guard: the case lands. A reference cut at N (the old workaround's
        // cause) differs, so the LFO really moves in the block that reaches N.
        let cut = Self.live(makeSquareRig(), samples: N)
        #expect(Self.maxDiff(cut.l, liveOut.l) > 1e-3, "the LFO moves in the block that reaches N")
    }

    @Test("a LOOP export with S&H is deterministic and its warm-up settles")
    func loopExportWithSampleHoldIsDeterministic() {
        let rig = Self.sampleHoldRig()
        let N = 16 * Self.stepSamples(rig)
        let a = Self.loopWithReports(rig)
        let b = Self.loopWithReports(rig)
        #expect(a.file.left.count == N)
        #expect(Self.maxDiff(a.file, b.file) == 0)
        #expect(Self.peak(a.file.left[...]) > 0.01)
        #expect(a.reports < Self.cappedReports, "warm-up capped: \(a.reports) blocks")
    }

    @Test("an export before the first Play keeps the held value and does not reseed")
    func exportBeforeFirstPlayKeepsHeldValue() {
        let engine = SequencerEngine()
        let lfo = engine.lfos[0]
        lfo.enabled = true
        lfo.shape = .sampleHold
        lfo.rateHz = 1
        lfo.phase = 0.1
        lfo.sampleHoldValue = 0.25
        #expect(lfo.sampleHoldSeed == 0)

        let copy = engine.makeExportSnapshot(dry: false).lfos[0]
        #expect(copy.sampleHoldSeed == 0)
        #expect(copy.tick(frames: 512, sampleRate: 44100, bpm: 120) == 0.25)

        // LOOP: a wrap draws, a rewind restores the starting held value.
        let loopCopy = engine.makeExportSnapshot(dry: false).lfos[0]
        loopCopy.phase = 0.995
        _ = loopCopy.tick(frames: 512, sampleRate: 44100, bpm: 120)
        #expect(loopCopy.sampleHoldValue != 0.25, "the wrap drew")
        loopCopy.rewindSampleHold()
        loopCopy.phase = 0.1
        #expect(loopCopy.tick(frames: 512, sampleRate: 44100, bpm: 120) == 0.25)

        // A LOOP export of a rig whose S&H was never seeded.
        let rig = Self.sampleHoldRig()
        rig.engine.lfos[0].reseedSampleHold(0)
        rig.engine.lfos[0].sampleHoldValue = 0.25
        let N = 16 * Self.stepSamples(rig)
        let a = Self.loopWithReports(rig)
        let b = Self.loopWithReports(rig)
        #expect(a.file.left.count == N)
        #expect(Self.maxDiff(a.file, b.file) == 0)
        #expect(Self.peak(a.file.left[...]) > 0.01)
        #expect(a.reports < Self.cappedReports, "warm-up capped: \(a.reports) blocks")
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

    // MARK: - RING OUT priming (filter follow-ups C1)

    /// A sine LFO on the kick's FREQ, amount 0.2: synced (quarter, phase
    /// offset 0.25) or free (2 Hz, phase 0.3). (At amount 0.5 the synced
    /// one's block 0 reaches 20 kHz, past the filter's 0.45 sr clamp.)
    static func kickFreqLFO(synced: Bool) -> LFO {
        let lfo = LFO(enabled: true, rateHz: 2, shape: .sine)
        if synced {
            lfo.rateMode = .sync
            lfo.division = .quarter
            lfo.phaseOffset = 0.25
        } else {
            lfo.phase = 0.3
        }
        lfo.bindings = [LFOBinding(target: LFOTarget(trackIndex: index(kick), kind: .filterFreq), amount: 0.2)]
        return lfo
    }

    /// The guard pattern's snapshot, kick on LADDER 24 LP 800 RES 12
    /// (`CleanupRenderIdentityTests.filtered`), with `lfos`.
    static func primingSnapshot(lfos: [LFO], configure: (SequencerEngine) -> Void = { _ in }) -> ExportSnapshot {
        ExportTestSupport.snapshot(pattern: CleanupRenderIdentityTests.guardPattern(), lfos: lfos, dry: false) {
            CleanupRenderIdentityTests.filtered($0)
            configure($0)
        }
    }

    /// Block 0's kick cutoff target for `snap`, from `blockZeroModulation`
    /// on copies of its LFOs.
    static func blockZeroKickCutoff(_ snap: ExportSnapshot) -> (m0: Float, table: ModOffsetTable) {
        var position = SequencerPosition()
        position.reset(bpm: snap.pattern.bpm)
        position.armForStart()
        let table = OfflineRender.blockZeroModulation(
            lfos: snap.lfos, bpm: snap.pattern.bpm,
            gridSteps: position.gridSteps(afterFrames: OfflineRender.blockSize), frames: OfflineRender.blockSize)
        let k = index(kick)
        let row = table.modulation(track: k)
        let m0 = FXProcessor.filterParams(controls: snap.trackFX[k], modulation: row.hasAnyOffset ? row : nil).cutoffHz
        return (m0, table)
    }

    /// RING OUT with `lfo` primes the kick to block 0's cutoff, and its
    /// first block equals a static RING OUT at that cutoff (no ramp in
    /// either run).
    static func checkRingOutPrime(_ lfo: LFO) {
        let k = index(kick)
        let probe = primingSnapshot(lfos: [lfo])
        let (m0, table) = blockZeroKickCutoff(probe)
        #expect(abs(m0 - 800) / 800 > 0.01, "block 0 is modulated: m0 \(m0)")
        OfflineRender.primeTrackFilters(probe, modulation: table)
        let primed = gdsp_debug_filter_cutoff_hz(probe.filterBank.handle, Int32(k))
        #expect(abs(primed - m0) / m0 < 1e-4, "primed \(primed) against m0 \(m0)")

        let modulated = primingSnapshot(lfos: [lfo])
        let still = primingSnapshot(lfos: []) { engine in
            Self.editFX(engine, kick) { $0.filterFreq = Double(m0) }
        }
        let stillParams = FXProcessor.filterParams(controls: still.trackFX[k], modulation: nil)
        #expect(stillParams.cutoffHz.bitPattern == m0.bitPattern, "static FREQ is m0")
        // Plan review 8: both runs prime the same Float. The probe reads
        // exp(logHz), which is not bit-exact against m0 itself, so the static
        // run's target is pinned to m0 and its primed cutoff to the LFO run's.
        let stillPrimed = gdsp_debug_filter_cutoff_hz(still.filterBank.handle, Int32(k))
        #expect(stillPrimed.bitPattern == primed.bitPattern,
                "static primed cutoff \(stillPrimed) bit-equals the block-0 prime \(primed)")
        let a = OfflineRender.render(modulated, trackIndices: [k], steps: 16, repetitions: 1, tail: .ringOut,
                                     output: .stems)[0]
        let b = OfflineRender.render(still, trackIndices: [k], steps: 16, repetitions: 1, tail: .ringOut,
                                     output: .stems)[0]
        let n = OfflineRender.blockSize
        #expect(peak(a.left[0..<n]) > 1e-3, "the first block is audible")
        #expect(Array(a.left[0..<n]) == Array(b.left[0..<n]), "first block, left")
        #expect(Array(a.right[0..<n]) == Array(b.right[0..<n]), "first block, right")
    }

    @Test func ringOutPrimesBlockZeroModulation() {
        let k = Self.index(Self.kick)
        let snap = Self.primingSnapshot(lfos: [Self.kickFreqLFO(synced: true)])
        let (m0, table) = Self.blockZeroKickCutoff(snap)
        #expect(abs(m0 - 800) / 800 > 0.01, "block 0 is modulated: m0 \(m0)")
        OfflineRender.primeTrackFilters(snap, modulation: table)
        let primed = gdsp_debug_filter_cutoff_hz(snap.filterBank.handle, Int32(k))
        #expect(abs(primed - m0) / m0 < 1e-4, "primed \(primed) against m0 \(m0)")
    }

    @Test func ringOutFirstBlockMatchesStaticAtBlockZeroCutoff() {
        Self.checkRingOutPrime(Self.kickFreqLFO(synced: true))
    }

    @Test func ringOutPrimesFreeLFO() {
        Self.checkRingOutPrime(Self.kickFreqLFO(synced: false))
    }

    /// LOOP keeps its prime: recorded on the code before C1; re-recorded for
    /// the ladder drift (C5: kick on LADDER).
    /// Re-recorded for the LayeredTransient body-layer fade (v0.9 known issues).
    /// Re-recorded for the portable soft clip (FX to C++ item 4, Task 2), pinned by `HashPin`.
    @Test func loopPrimeUnchanged() {
        func render() -> [StereoBuffer] {
            let snap = Self.primingSnapshot(lfos: [Self.kickFreqLFO(synced: true)])
            return OfflineRender.render(snap, trackIndices: Self.all, steps: 16, repetitions: 1, tail: .loop,
                                        output: .mix)
        }
        let b = render()
        CleanupRenderIdentityTests.expectAudible("loop prime", b)
        CleanupRenderIdentityTests.check("loop prime", b, 0xd1f8_aa0d_f325_cae9)
        HashPin.expectLegacyDifference("OfflineRenderTests.loopPrimeUnchanged", new: b, oldHash: 0xa4c7_24c8_1dcf_c9d0,
                                       legacy: HashPin.legacy { render() })
    }
}
