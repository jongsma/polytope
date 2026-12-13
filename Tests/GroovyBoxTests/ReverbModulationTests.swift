import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("Reverb modulation")
struct ReverbModulationTests {

    static let sine = renderSine(freq: 220, amp: 0.5, seconds: 3, sr: 44100)
    static let clickThreshold: Float = 0.1

    /// The C++ unit of `type` (1...5; anything else Modal).
    static func make(_ type: Int) -> CppReverb {
        CppReverb(type: (1...5).contains(type) ? type : Int(GDSP_REVERB_MODAL), sampleRate: 44100)
    }

    static func configured(_ type: Int, mix: Double = 1) -> CppReverb {
        let e = make(type)
        var p = TrackFXUIState()
        p.reverbType = Double(type)
        p.rvMix = mix
        e.updateParams(p.reverbParams)
        return e
    }

    /// The length slews' rate limit, samples per sample (C++ `Slew::kMaxStep`
    /// in `DelayCore.h`).
    static let maxStepPerSample: Float = 0.5

    @Test("line-length sweeps have no clicks", arguments: [
        (1, ModTarget.rvPredelay),
    ])
    func lineLengthNoClicks(type: Int, target: ModTarget) {
        let out = driveReverbModulated(Self.configured(type), signal: Self.sine,
                                       offsets: sineOffsets(target))
        #expect(out.allSatisfy { $0.isFinite })
        #expect(maxSampleJump(Array(out.dropFirst(44100))) < Self.clickThreshold, "\(target) on \(type)")
    }

    /// SIZE (and Spring TENSION) sweeps glide every line of a feedback
    /// network, so the pitch bend compounds on each pass round the loop:
    /// the tail rings loud (peak 1.9-3.0 from the 0.5 sine) and bright,
    /// and the absolute jump test cannot tell that from a discontinuity
    /// (shipped glide jumps 0.12-0.46). These cases use the level-independent
    /// `maxCurvatureSpikeRatio` (halfWindow 64) as a "reads actually use
    /// the slews" check; the slew rate itself is pinned by `slewStructure`
    /// above.
    ///
    /// Calibration (4 Hz full-depth rvSize / rvTension, 220 Hz sine at amp 0.5, 1 s
    /// settle dropped). k = geometric mean of shipped and no-glide
    /// (the slew rate limit set to 1e9):
    ///   type   shipped  no glide    k   one read left on integer
    ///   FDN       30.2     1317    199  tap 0: 1966 / line 7: 79 (missed;
    ///                                    pinned by slewStructure)
    ///   Diff      28.1     1627    214  decorr 1348 / allpass 1 4507
    ///   Plate     53.6      277    122  tap 1234 / tank AP R 398
    ///   Spring     8.0      616     70  spring 0 stage 0: 273 / spring 1
    ///                                    stage 0: 131 / spring 2 any stage:
    ///                                    8-12 (missed; R only, pinned by
    ///                                    slewStructure); stages at the full
    ///                                    0.5 rate: 36 (missed; slewStructure)
    /// Spring is TENSION (peak 2.3; shipped jump 0.118 fails the absolute
    /// 0.1 test for level, not discontinuity).
    /// Plate's shipped ratio equals its unmodulated one (the MOD LFO's
    /// integer read steps).
    @Test("size and tension sweeps read through the slews", arguments: [
        (1, ModTarget.rvSize, Float(199)), (3, .rvSize, Float(214)), (5, .rvSize, Float(122)),
        (2, .rvTension, Float(70)),
    ])
    func sizeNoClicks(type: Int, target: ModTarget, k: Float) {
        let out = driveReverbModulated(Self.configured(type), signal: Self.sine,
                                       offsets: sineOffsets(target))
        #expect(out.allSatisfy { $0.isFinite })
        let ratio = maxCurvatureSpikeRatio(Array(out.dropFirst(44100)), halfWindow: 64)
        #expect(ratio < k, "\(target) on \(type): curvature spike ratio \(ratio)")
    }

    /// Continuous targets whose per-block steps clicked, now ramped across
    /// the block (Spring TONE; Granular density norm and feedback; Modal
    /// bank rebuilt per 32-sample chunk, DRIVE per sample). Same probe as
    /// above; k = geometric mean of shipped and unramped:
    ///   case          shipped  unramped    k
    ///   Spring tone       4.1      2461   100
    ///   Gran density      5.7       723    64
    ///   Gran decay        2.4       172    20
    ///   Modal tone       19.9     31748   795
    ///   Modal damping    73.6      1122   287
    ///   Modal drive       4.2       265    33
    ///   Spring drive      2.5      12.4   5.5  (A3: drive and its level
    ///                                         makeup ramp together; the
    ///                                         mutant steps both per block)
    /// Modal DECAY is not here: static decay 0.3 already reads 209 (the
    /// sweep reads 251 even with a per-sample rebuild). Mix ramps on every
    /// effect; see `mixSweepNoClicks`.
    @Test("ramped continuous sweeps have no clicks", arguments: [
        (2, ModTarget.rvTone, Float(100)), (4, .rvDensity, Float(64)), (4, .rvDecay, Float(20)),
        (6, .rvTone, Float(795)), (6, .rvDamping, Float(287)), (6, .rvDrive, Float(33)),
        (2, .rvDrive, Float(5.5)),
    ])
    func rampedNoClicks(type: Int, target: ModTarget, k: Float) {
        let out = driveReverbModulated(Self.configured(type), signal: Self.sine,
                                       offsets: sineOffsets(target))
        #expect(out.allSatisfy { $0.isFinite })
        let ratio = maxCurvatureSpikeRatio(Array(out.dropFirst(44100)), halfWindow: 64)
        #expect(ratio < k, "\(target) on \(type): curvature spike ratio \(ratio)")
    }

    /// Wet/dry MIX ramps per sample across the block (C++ `Ramp`, `DelayCore.h`). Stepped
    /// once per 512-frame block, a 4 Hz full-depth sweep from base 0.5
    /// jumps the output 0.14-0.35 at every block edge (mutant: per-block
    /// mix); ramped, the sweep stays at the clean-sine level. Numbers in
    /// the Task 8b report.
    @Test("mix sweep has no clicks", arguments: [1, 2, 3, 4, 5, 6])
    func mixSweepNoClicks(type: Int) {
        let out = driveReverbModulated(Self.configured(type, mix: 0.5), signal: Self.sine,
                                       offsets: sineOffsets(.rvMix))
        #expect(out.allSatisfy { $0.isFinite })
        let jump = maxSampleJump(Array(out.dropFirst(44100)))
        #expect(jump < Self.clickThreshold, "type \(type): jump \(jump)")
    }

    /// A held +0.5 MIX offset that stops must glide back to the base over
    /// one block (the C++ `Ramp`'s trailing glide), not step 0.5 at once.
    @Test("mix returns to base after modulation stops (no click)", arguments: [1, 2, 3, 4, 5, 6])
    func mixReturnsToBase(type: Int) {
        let out = driveReverbModulated(Self.configured(type, mix: 0.5), signal: Self.sine,
                                       offsets: { b in b < 86 ? [(.rvMix, 0.5)] : [] })
        let jump = maxSampleJump(Array(out.dropFirst(22050)))
        #expect(jump < Self.clickThreshold, "type \(type): jump \(jump)")
    }

    /// A16: the non-MIX C++ `Ramp`s (each mapped to its target by the
    /// reverb unit's modulation step):
    /// Granular density norm (DENSITY) and feedback (DECAY), Modal drive,
    /// Spring feedback (DECAY), tone and drive, Plate tank feedback
    /// (DECAY). A held +0.5 offset that stops glides back over one block.
    @Test("ramped targets return to base after modulation stops (no click)", arguments: [
        (4, ModTarget.rvDensity), (4, .rvDecay), (6, .rvDrive),
        (2, .rvDecay), (2, .rvTone), (2, .rvDrive), (5, .rvDecay),
    ])
    func rampReturnsToBase(type: Int, target: ModTarget) throws {
        let e = Self.configured(type, mix: 0.5)
        // The jump check alone is blind for most targets (a stepped return
        // does not click on this input), so also check structurally that
        // the first unmodulated block (86) ramps and the next does not.
        var ramped: [Bool] = []
        let out = driveReverbModulated(e, signal: Self.sine,
                                       offsets: { b in b < 86 ? [(target, 0.5)] : [] },
                                       afterBlock: { _ in ramped.append(Self.rampedTargets(e)) })
        #expect(out.allSatisfy { $0.isFinite })
        try #require(ramped.count > 87)
        #expect(ramped[85], "\(target) on \(type): not ramping while modulated")
        #expect(ramped[86], "\(target) on \(type): no trailing glide back to base")
        #expect(!ramped[87], "\(target) on \(type): still ramping a block after the glide")
        let jump = maxSampleJump(Array(out.dropFirst(22050)))
        #expect(jump < Self.clickThreshold, "\(target) on \(type): jump \(jump)")
    }

    /// The unit's non-MIX ramps ramped last block (the probe's
    /// `rampedTargets`, the Swift `debugRampedTargets`; 0 on FDN and
    /// Diffusion, which have none).
    static func rampedTargets(_ e: CppReverb) -> Bool {
        e.probe.rampedTargets != 0
    }

    /// Test-only slew snapshot (current lengths, unmodulated integer
    /// targets) for the reverbs whose SIZE / PREDELAY glide: the probe's
    /// `slewCount` slews in the Swift `debugSlews` order.
    static func slewSnapshot(_ e: CppReverb) -> (currents: [Float], targets: [Float]) {
        var p = e.probe
        let n = Int(p.slewCount)
        let c = withUnsafeBytes(of: &p.slewCurrent) { Array($0.bindMemory(to: Float.self).prefix(n)) }
        let t = withUnsafeBytes(of: &p.slewTarget) { Array($0.bindMemory(to: Float.self).prefix(n)) }
        return (c, t)
    }

    // "a sample-rate change snaps the slews" (A14) is gone: a C++ unit
    // renders at the rate it was created for (a rate change builds a new
    // unit, plan ruling 4), so there is no in-place rate change to snap.

    /// Structural guard on the glide wiring: under a full-depth 4 Hz sweep,
    /// processed one sample per block, no slew moves more than
    /// `maxStepPerSample` per sample (a quarter of it for
    /// Spring, whose 4 stages sit in series); once the offsets return
    /// to zero, every slew lands exactly on the integer length the
    /// unmodulated path reads (so the reverb returns to its bit-identical
    /// path). Every driven slot must also move. Slot counts: FDN 13 (8
    /// lines, 4 taps, predelay), Diffusion 7, Plate 8, Spring 12 (3
    /// springs x 4 allpass stages, under TENSION). FDN's line slots
    /// are the offsets actually passed to readLinear: a feedback line left
    /// on an integer read is smoothed by the Hadamard mix, so the
    /// curvature test below misses it (ratio 79 vs k 199) and this pins it.
    @Test("slews obey the rate limit and settle on the integer reads", arguments: [
        (1, ModTarget.rvSize), (1, .rvPredelay), (3, .rvSize), (5, .rvSize),
        (2, .rvTension),
    ])
    func slewStructure(type: Int, target: ModTarget) {
        let e = Self.configured(type)
        let table = ModOffsetTable(trackCount: 1)
        let count = Self.slewSnapshot(e).currents.count
        #expect(count == [1: 13, 2: 12, 3: 7, 5: 8][type])

        var l: [Float] = [0], r: [Float] = [0]
        var prev: [Float] = []
        var worst: Float = 0
        var moved = [Float](repeating: 0, count: count)
        for n in 0..<22050 {
            table.zero()
            table.set(sin(2 * .pi * 4 * Double(n) / 44100), track: 0, target: target)
            e.applyModulation(table.modulation(track: 0))
            l[0] = Self.sine[n]; r[0] = l[0]
            e.process(left: &l, right: &r, frameCount: 1, sampleRate: 44100)
            let now = Self.slewSnapshot(e).currents
            if !prev.isEmpty {
                for i in 0..<count {
                    let d = abs(now[i] - prev[i])
                    worst = max(worst, d)
                    moved[i] += d
                }
            }
            prev = now
        }
        let bound = type == 2 ? Self.maxStepPerSample / 4 : Self.maxStepPerSample
        #expect(worst <= bound + 1e-3, "\(target) on \(type): step \(worst)")
        // Every glided read must actually move: PREDELAY drives only FDN's
        // last slot, SIZE drives all the others.
        for i in 0..<count {
            let driven = target == .rvPredelay ? i == count - 1 : !(type == 1 && i == count - 1)
            if driven {
                #expect(moved[i] > 100, "\(target) on \(type): slot \(i) never moved (\(moved[i]))")
            }
        }

        // Offsets back to zero: longest glide is under 9100 samples.
        table.zero()
        var bl = [Float](repeating: 0, count: 512), br = bl
        for _ in 0..<40 {
            e.applyModulation(table.modulation(track: 0))
            e.process(left: &bl, right: &br, frameCount: 512, sampleRate: 44100)
        }
        let snap = Self.slewSnapshot(e)
        for i in 0..<count {
            #expect(snap.currents[i] == snap.targets[i],
                    "\(target) on \(type): slew \(i) at \(snap.currents[i]), target \(snap.targets[i])")
        }
    }

    @Test("max stacked modulation stays finite and bounded", arguments: [1, 2, 3, 4, 5, 6])
    func stress(type: Int) {
        let e = Self.configured(type, mix: 0.5)
        let targets = ModTarget.allCases.filter { $0.knob(reverbType: type) != nil }
        var rng = SplitMix64(seed: 0x5EED &+ UInt64(type))  // seeded (A16)
        let noise = (0..<(10 * 44100)).map { _ in Float.random(in: -0.8...0.8, using: &rng) }
        let out = driveReverbModulated(e, signal: noise, offsets: { b in
            let v: Double = (b / 11) % 2 == 0 ? 4 : -4
            return targets.map { ($0, v) }
        })
        #expect(out.allSatisfy { $0.isFinite })
        #expect(out.map { abs($0) }.max()! < 4)
    }

    /// Every reverb target with a knob on the type, active at the probe
    /// settings (the type's defaults, MIX 0.5) (A16): generated, not a
    /// hand list.
    static let audibleCases: [(Int, ModTarget)] = (1...6).flatMap { type in
        ModTarget.allCases
            .filter { t in
                var p = TrackFXUIState()
                p.reverbType = Double(type)
                return t.group == .reverb && t.knob(reverbType: type) != nil && t.isActive(in: p)
            }
            .map { (type, $0) }
    }

    @Test("every reverb target changes the output", arguments: audibleCases)
    func targetIsAudible(type: Int, target: ModTarget) {
        func run(_ off: Double) -> [Float] {
            driveReverbModulated(Self.configured(type, mix: 0.5), signal: goldenProbeSignal(),
                                 offsets: { _ in [(target, off)] })
        }
        #expect(run(0) != run(0.4), "\(target) on \(type) is not audible")
    }
}
