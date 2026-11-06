import Testing
import Foundation
@testable import GroovyBox

@Suite("Delay modulation")
struct DelayModulationTests {

    static let sine = renderSine(freq: 220, amp: 0.5, seconds: 3, sr: 44100)
    // Clean 220 Hz at 0.5 moves at most ~0.016 per sample; pitch-bent
    // echoes at the slew limit stay well under 0.1. A click jumps > 0.3.
    static let clickThreshold: Float = 0.1
    // Waveguide FREQ sweeps ring the resonant loop loudly (smooth kHz
    // swings, no steps), so an absolute jump threshold cannot tell ringing
    // from a click. That case uses the level-independent curvature-spike
    // detector instead; k calibrated in `maxCurvatureSpikeRatio`'s doc.
    static let waveguideSweepInput = renderSine(freq: 220, amp: 0.1, seconds: 3, sr: 44100)
    static let waveguideSpikeLimit: Float = 150

    static func makeDelay(_ type: Int) -> any DelayEffect {
        switch type {
        case 1: return EuclideanDelay(sampleRate: 44100)
        case 2: return BBDDelay(sampleRate: 44100)
        case 3: return PerBandDelay(sampleRate: 44100)
        case 4: return PitchShiftDelay(sampleRate: 44100)
        default: return WaveguideDelay(sampleRate: 44100)
        }
    }

    @Test("SlewedLength moves at most maxStepPerSample and settles exactly")
    func slewBasics() {
        var s = SlewedLength(100)
        #expect(s.next(toward: 200) == 100.5)
        for _ in 0..<1000 { _ = s.next(toward: 200) }
        #expect(s.current == 200)
        #expect(s.isSettled(at: 200))
    }

    @Test("time sweep has no clicks", arguments: [1, 2, 4])
    func timeSweepNoClicks(type: Int) {
        let e = Self.makeDelay(type)
        var p = TrackFXUIState()
        p.delayType = Double(type)
        p.dlFeedback = 0
        p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let out = driveDelayModulated(e, signal: Self.sine, offsets: sineOffsets(.dlTime))
        #expect(out.allSatisfy { $0.isFinite })
        #expect(maxSampleJump(Array(out.dropFirst(44100))) < Self.clickThreshold, "type \(type)")
    }

    @Test("line-length sweeps have no clicks", arguments: [
        (3, ModTarget.dlBase), (3, .dlSpread), (5, .dlFreq), (5, .dlImpedance),
    ])
    func lineLengthNoClicks(type: Int, target: ModTarget) {
        let e = Self.makeDelay(type)
        var p = TrackFXUIState()
        p.delayType = Double(type); p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let signal = type == 5 ? Self.waveguideSweepInput : Self.sine
        let out = driveDelayModulated(e, signal: signal, offsets: sineOffsets(target))
        #expect(out.allSatisfy { $0.isFinite })
        let tail = Array(out.dropFirst(44100))
        if type == 5 {
            let ratio = maxCurvatureSpikeRatio(tail)
            #expect(ratio < Self.waveguideSpikeLimit, "\(target): spike ratio \(ratio)")
        } else {
            #expect(maxSampleJump(tail) < Self.clickThreshold, "\(target)")
        }
    }

    /// PITCH SHIFT and GRAIN sweeps on a sustained tone (the
    /// `lineLengthNoClicks` body, absolute jump threshold).
    @Test("PITCH shift and grain sweeps have no clicks", arguments: [
        (4, ModTarget.dlShift), (4, .dlGrain),
    ])
    func pitchSweepNoClicks(type: Int, target: ModTarget) {
        let e = Self.makeDelay(type)
        var p = TrackFXUIState()
        p.delayType = Double(type); p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let out = driveDelayModulated(e, signal: Self.sine, offsets: sineOffsets(target))
        #expect(out.allSatisfy { $0.isFinite })
        let jump = maxSampleJump(Array(out.dropFirst(44100)))
        #expect(jump < Self.clickThreshold, "\(target): jump \(jump)")
    }

    /// Drum-like PITCH sweeps (`goldenProbeSignal` looped: impulse, noise,
    /// sine) use the curvature-spike detector, calibrated per its doc
    /// (2026-11-04): mutant = search disabled and each new head placed at
    /// phi 0.5 (audible, weight 0.5) instead of at the wrap.
    ///   target    shipped   mutant
    ///   dlShift     410      3056
    ///   dlTime       35        26
    ///   dlGrain      12        12
    /// k = 1120, the geometric mean of the dlShift pair. The shipped 410
    /// is linear interpolation at SHIFT -24 (piecewise-linear output, so
    /// the neighbours' median curvature is near the floor), not a click.
    /// On this input the detector cannot see the mutant under dlTime or
    /// dlGrain (the noise floor's curvature hides it); those sweeps are
    /// covered on a sine by `timeSweepNoClicks` and `pitchSweepNoClicks`,
    /// which the mutant fails.
    static let pitchDrumSpikeLimit: Float = 1120
    static let drumLoop: [Float] = {
        let g = goldenProbeSignal()
        return (0..<(3 * 44100)).map { g[$0 % g.count] }
    }()

    @Test("PITCH sweeps on drum-like input have no clicks", arguments: [ModTarget.dlShift, .dlGrain, .dlTime])
    func pitchDrumSweepNoClicks(target: ModTarget) {
        let e = Self.makeDelay(4)
        var p = TrackFXUIState()
        p.delayType = 4; p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let out = driveDelayModulated(e, signal: Self.drumLoop, offsets: sineOffsets(target))
        #expect(out.allSatisfy { $0.isFinite })
        let ratio = maxCurvatureSpikeRatio(Array(out.dropFirst(44100)))
        print("PITCH DRUM \(target): spike ratio \(ratio)")
        #expect(ratio < Self.pitchDrumSpikeLimit, "\(target): spike ratio \(ratio)")
    }

    /// Wet/dry MIX ramps per sample across the block (`BlockRamp`). Stepped
    /// once per 512-frame block, a 4 Hz full-depth sweep from base 0.5
    /// jumps the output 0.19-0.35 at every block edge (mutant: per-block
    /// mix); ramped, the sweep stays at the clean-sine level. Numbers in
    /// the Task 8b report.
    @Test("mix sweep has no clicks", arguments: [1, 2, 3, 4, 5])
    func mixSweepNoClicks(type: Int) {
        let e = Self.makeDelay(type)
        var p = TrackFXUIState()
        p.delayType = Double(type); p.dlFeedback = 0; p.dlMix = 0.5
        e.updateParams(p.delayParams(bpm: 120))
        let out = driveDelayModulated(e, signal: Self.sine, offsets: sineOffsets(.dlMix))
        #expect(out.allSatisfy { $0.isFinite })
        let jump = maxSampleJump(Array(out.dropFirst(44100)))
        #expect(jump < Self.clickThreshold, "type \(type): jump \(jump)")
    }

    /// A held +0.5 MIX offset that stops must glide back to the base over
    /// one block (BlockRamp's trailing glide), not step 0.5 at once.
    @Test("mix returns to base after modulation stops (no click)", arguments: [1, 2, 3, 4, 5])
    func mixReturnsToBase(type: Int) {
        let e = Self.makeDelay(type)
        var p = TrackFXUIState()
        p.delayType = Double(type); p.dlFeedback = 0; p.dlMix = 0.5
        e.updateParams(p.delayParams(bpm: 120))
        let out = driveDelayModulated(e, signal: Self.sine, offsets: { b in
            b < 86 ? [(.dlMix, 0.5)] : []
        })
        let jump = maxSampleJump(Array(out.dropFirst(22050)))
        #expect(jump < Self.clickThreshold, "type \(type): jump \(jump)")
    }

    @Test("synced division modulation steps the division and glides")
    func syncedDivision() {
        let e = BBDDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 2; p.dlSyncBBD = true; p.dlDivBBD = 5; p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let still = driveDelayModulated(e, signal: Self.sine, offsets: { _ in [] })
        let e2 = BBDDelay(sampleRate: 44100)
        e2.updateParams(p.delayParams(bpm: 120))
        let moved = driveDelayModulated(e2, signal: Self.sine, offsets: sineOffsets(.dlDivBBD))
        #expect(still != moved)
        #expect(maxSampleJump(Array(moved.dropFirst(44100))) < Self.clickThreshold)
    }

    @Test("max stacked modulation on every target stays finite and bounded", arguments: [1, 2, 3, 4, 5])
    func stress(type: Int) {
        let e = Self.makeDelay(type)
        var p = TrackFXUIState()
        p.delayType = Double(type)
        e.updateParams(p.delayParams(bpm: 120))
        let targets = ModTarget.allCases.filter { $0.knob(delayType: type) != nil }
        var rng = SplitMix64(seed: 0x5EED &+ UInt64(type))  // seeded (A16)
        let noise = (0..<(10 * 44100)).map { _ in Float.random(in: -0.8...0.8, using: &rng) }
        // +/-4 square at 8 Hz on every target (4 LFOs at full depth).
        let out = driveDelayModulated(e, signal: noise, offsets: { b in
            let v: Double = (b / 11) % 2 == 0 ? 4 : -4
            return targets.map { ($0, v) }
        })
        #expect(out.allSatisfy { $0.isFinite })
        #expect(out.map { abs($0) }.max()! < 4)
    }

    @Test("slew returns to base after modulation stops (no click)")
    func slewReturnsToBaseAfterModulationStops() {
        let e = PitchShiftDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 4; p.dlFeedback = 0; p.dlMix = 1; p.dlShift = 0
        e.updateParams(p.delayParams(bpm: 120))
        // Full positive offset for 1 s, then nothing.
        let out = driveDelayModulated(e, signal: Self.sine, offsets: { b in
            b < 86 ? [(.dlTime, 1)] : []
        })
        #expect(maxSampleJump(Array(out.dropFirst(22050))) < Self.clickThreshold)
    }

    /// A16: Euclidean with TIME held at +1 for 86 blocks (1 s), then no
    /// offset: the taps glide back to base without a click, and the glide
    /// ends within 2 s.
    @Test("Euclidean TIME returns to base after modulation stops (no click)")
    func euclidTimeReturnsToBase() {
        let e = EuclideanDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 1; p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        let signal = renderSine(freq: 220, amp: 0.5, seconds: 4, sr: 44100)
        let table = ModOffsetTable(trackCount: 1)
        var out = [Float](repeating: 0, count: signal.count)
        var glidingAt: [Bool] = []
        var pos = 0, block = 0
        while pos < signal.count {
            let end = min(pos + 512, signal.count)
            table.zero()
            if block < 86 { table.set(1, track: 0, target: .dlTime) }
            e.applyModulation(table.modulation(track: 0))
            var l = Array(signal[pos..<end]); var r = l
            e.process(left: &l, right: &r, frameCount: end - pos, sampleRate: 44100)
            out.replaceSubrange(pos..<end, with: l)
            glidingAt.append(e.debugGliding)
            pos = end; block += 1
        }
        #expect(glidingAt[85], "TIME +1 must be gliding while held")
        let jump = maxSampleJump(Array(out.dropFirst(22050)))
        #expect(jump < Self.clickThreshold, "jump \(jump)")
        // 2 s after the offset stops = block 86 + 172.
        #expect(!glidingAt[86 + 172], "still gliding 2 s after the offset stopped")
    }

    // MARK: - Euclidean layout change under TIME modulation (A11)

    /// Euclidean at feedback 0, mix 1 on `Self.sine`, a constant TIME
    /// offset of 0.3 on every block; `changes[block]` are applied through
    /// the live path (`updateParams(_:prepared:)` with `prepare`) before
    /// that block. Returns the output.
    static func euclidUnderTimeMod(blockSize: Int, changes: [Int: (inout TrackFXUIState) -> Void]) -> [Float] {
        let e = EuclideanDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 1; p.dlFeedback = 0; p.dlMix = 1
        var params = p.delayParams(bpm: 120)
        e.updateParams(params)
        let table = ModOffsetTable(trackCount: 1)
        let signal = Self.sine
        var out = [Float](repeating: 0, count: signal.count)
        var pos = 0, block = 0
        while pos < signal.count {
            if let change = changes[block] {
                change(&p)
                let next = p.delayParams(bpm: 120)
                let layout = EuclideanDelay.prepare(next, previous: params, sampleRate: 44100)
                e.updateParams(next, prepared: layout)
                params = next
            }
            let end = min(pos + blockSize, signal.count)
            table.zero()
            table.set(0.3, track: 0, target: .dlTime)
            e.applyModulation(table.modulation(track: 0))
            var l = Array(signal[pos..<end]); var r = l
            e.process(left: &l, right: &r, frameCount: end - pos, sampleRate: 44100)
            out.replaceSubrange(pos..<end, with: l)
            pos = end; block += 1
        }
        return out
    }

    @Test("a STEPS or TAPS change under TIME modulation crossfades the taps (A11)",
          arguments: ["steps", "taps"])
    func euclidLayoutChangeUnderTimeModNoClick(which: String) {
        let out = Self.euclidUnderTimeMod(blockSize: 512, changes: [100: { p in
            if which == "steps" { p.dlSteps = 12 } else { p.dlTaps = 3 }
        }])
        #expect(out.allSatisfy { $0.isFinite })
        #expect(out[(99 * 512)..<(100 * 512)].contains { $0 != 0 }, "the delay is audible before the change")
        let jump = maxSampleJump(Array(out[(99 * 512)..<(103 * 512)]))
        #expect(jump < Self.clickThreshold, "\(which): jump \(jump)")
    }

    @Test("two STEPS changes 256 samples apart under TIME modulation do not click (A11)")
    func twoQuickChangesNoClick() {
        let out = Self.euclidUnderTimeMod(blockSize: 128, changes: [
            400: { $0.dlSteps = 12 },
            402: { $0.dlSteps = 9 },
        ])
        #expect(out.allSatisfy { $0.isFinite })
        let jump = maxSampleJump(Array(out[(399 * 128)..<(410 * 128)]))
        #expect(jump < Self.clickThreshold, "jump \(jump)")
    }

    @Test("Waveguide delay line gains follow the slewed reads (A13)")
    func waveguideGainsFollowSlew() {
        let e = WaveguideDelay(sampleRate: 44100)
        var p = TrackFXUIState()
        p.delayType = 5; p.dlFeedback = 0; p.dlMix = 1
        e.updateParams(p.delayParams(bpm: 120))
        func expected(_ c: [Float]) -> [Float] {
            let decay = Float(e.debugDecaySeconds())
            return c.map { exp(-6.908 * ($0 / Float(44100)) / decay) }
        }
        let table = ModOffsetTable(trackCount: 1)
        var prevCurrents: [Float] = []
        var sawGlide = false
        for b in 0..<24 {
            table.zero()
            // Down to a low FREQ: the reads lengthen by more than one
            // block's slew, so they glide over several blocks.
            if b >= 20 { table.set(-0.5, track: 0, target: .dlFreq) }
            e.applyModulation(table.modulation(track: 0))
            var l = Array(Self.waveguideSweepInput[(b * 512)..<((b + 1) * 512)]); var r = l
            e.process(left: &l, right: &r, frameCount: 512, sampleRate: 44100)
            let gains = e.debugLineGains()
            if b >= 1 && b < 20 {
                #expect(gains == expected(e.debugSlewCurrents()), "block \(b): unmodulated gains")
            }
            if b >= 20 {
                #expect(gains == expected(prevCurrents), "block \(b): gains from the slews at block start")
                if prevCurrents != e.debugSlewCurrents() { sawGlide = true }
            }
            prevCurrents = e.debugSlewCurrents()
        }
        #expect(sawGlide, "the reads were still gliding")
    }

    @Test("binding survives a delay type switch")
    func bindingSurvivesTypeSwitch() {
        let proc = DelayProcessor()
        proc.updateType(1, sampleRate: 44100)
        let table = ModOffsetTable(trackCount: 1)
        table.set(0.5, track: 0, target: .dlDecay)  // Euclidean-only target
        proc.applyModulation(table.modulation(track: 0))
        proc.updateType(2, sampleRate: 44100)        // BBD ignores dlDecay
        proc.applyModulation(table.modulation(track: 0))
        var l = [Float](repeating: 0.1, count: 512), r = l
        proc.process(left: &l, right: &r, frameCount: 512, sampleRate: 44100)
        #expect(l.allSatisfy { $0.isFinite })
    }

    /// The probe settings `targetIsAudible` runs each delay type at. BBD:
    /// a running LFO with some depth, so both LFO rate and LFO depth are
    /// audible on the left channel (at rate 0 the left LFO sits at sin(0)
    /// = 0 whatever the depth). Feedback stays at its default 0.4, so the
    /// loop targets are heard.
    static func audibleProbe(_ type: Int) -> TrackFXUIState {
        var p = TrackFXUIState()
        p.delayType = Double(type)
        p.dlLfoRate = 2
        p.dlLfoDepth = 0.2
        return p
    }

    /// Every delay target with a knob on the type that is active at the
    /// probe settings (A16): generated, not a hand list. The synced
    /// division targets are inactive with SYNC off (`syncedDivision`
    /// covers them).
    static let audibleCases: [(Int, ModTarget)] = (1...5).flatMap { type in
        ModTarget.allCases
            .filter { $0.group == .delay && $0.knob(delayType: type) != nil
                && $0.isActive(in: audibleProbe(type)) }
            .map { (type, $0) }
    }

    @Test("every active delay target changes the output", arguments: audibleCases)
    func targetIsAudible(type: Int, target: ModTarget) {
        func run(_ off: Double) -> [Float] {
            let e = Self.makeDelay(type)
            e.updateParams(Self.audibleProbe(type).delayParams(bpm: 120))
            return driveDelayModulated(e, signal: goldenProbeSignal(), offsets: { _ in [(target, off)] })
        }
        #expect(run(0) != run(0.4), "\(target) on type \(type) is not audible")
    }
}
