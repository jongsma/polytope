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
        (3, ModTarget.dlBase), (3, .dlSpread), (5, .dlFreq),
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
        let noise = (0..<(10 * 44100)).map { _ in Float.random(in: -0.8...0.8) }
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

    @Test("continuous targets change the output", arguments: [
        (1, ModTarget.dlFeedback), (1, .dlDecay), (1, .dlFilter), (1, .dlMix),
        (2, .dlDrive), (2, .dlTone), (2, .dlLfoRate), (2, .dlLfoDepth), (2, .dlFeedback),
        (4, .dlShift), (4, .dlGrain), (4, .dlFilter), (4, .dlFeedback),
        (3, .dlTilt), (3, .dlFilter), (3, .dlFeedback), (3, .dlMix),
        (5, .dlLoss), (5, .dlImpedance), (5, .dlDrive), (5, .dlMix),
    ])
    func targetIsAudible(type: Int, target: ModTarget) {
        func run(_ off: Double) -> [Float] {
            let e = Self.makeDelay(type)
            var p = TrackFXUIState()
            p.delayType = Double(type)
            // BBD: a running LFO with some depth, so both LFO rate and LFO
            // depth are audible on the left channel (at rate 0 the left LFO
            // sits at sin(0) = 0 whatever the depth).
            p.dlLfoRate = 2
            p.dlLfoDepth = 0.2
            e.updateParams(p.delayParams(bpm: 120))
            return driveDelayModulated(e, signal: goldenProbeSignal(), offsets: { _ in [(target, off)] })
        }
        #expect(run(0) != run(0.4), "\(target) on type \(type) is not audible")
    }
}
