import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

// MARK: - FX send gate
//
// Pins the ramped input send on the per-track delay and reverb processors:
// out = E(g * x) + (1 - g) * x. A closed send keeps the effect running on
// silence, so the tail rings out and the dry signal returns to unity; an
// open, settled send leaves the effect's output bit-identical.

/// The surface both processors share, so one set of helpers drives either.
protocol SendGatedFXProcessor: AnyObject {
    var type: Int { get }
    var sendTarget: Float { get }
    var sendGain: Float { get }
    var sendGate: FXSendGate { get }
    func updateType(_ newType: Int, sampleRate: Int)
    func updateParams(_ params: [String: Double])
    func setSendOpen(_ open: Bool)
    func adoptPending()
    func process(left: inout [Float], right: inout [Float], frameCount: Int, sampleRate: Int)
    func reset()
}

extension DelayProcessor: SendGatedFXProcessor {}
extension ReverbProcessor: SendGatedFXProcessor {}

@Suite("FX send gate")
struct FXSendGateTests {
    static let sr = 44100

    enum Kind: String, CustomTestStringConvertible {
        case delay, reverb
        var testDescription: String { rawValue }
    }

    struct Case: CustomTestStringConvertible, Sendable {
        let kind: Kind
        let type: Int
        var testDescription: String { "\(kind.rawValue) \(type)" }
    }

    static let allCases: [Case] =
        (1...5).map { Case(kind: .delay, type: $0) } + (1...6).map { Case(kind: .reverb, type: $0) }

    // MARK: Helpers

    static func delayParams(type: Int, mix: Double? = nil) -> [String: Double] {
        var s = TrackFXUIState()
        s.delayType = Double(type)
        if let mix { s.dlMix = mix }
        return s.delayParams(bpm: 120)
    }

    static func reverbParams(type: Int, mix: Double? = nil) -> [String: Double] {
        var s = TrackFXUIState()
        s.reverbType = Double(type)
        if let mix { s.rvMix = mix }
        return s.reverbParams
    }

    static func delayProcessor(type: Int, mix: Double? = nil) -> DelayProcessor {
        let p = DelayProcessor()
        p.updateType(type, sampleRate: sr)
        p.updateParams(delayParams(type: type, mix: mix))
        p.adoptPending()
        return p
    }

    static func reverbProcessor(type: Int, mix: Double? = nil) -> ReverbProcessor {
        let p = ReverbProcessor()
        p.updateType(type, sampleRate: sr)
        p.updateParams(reverbParams(type: type, mix: mix))
        p.adoptPending()
        return p
    }

    static func processor(_ c: Case, mix: Double? = nil) -> any SendGatedFXProcessor {
        switch c.kind {
        case .delay: return delayProcessor(type: c.type, mix: mix)
        case .reverb: return reverbProcessor(type: c.type, mix: mix)
        }
    }

    static func params(_ kind: Kind, type: Int) -> [String: Double] {
        kind == .delay ? delayParams(type: type) : reverbParams(type: type)
    }

    /// Processes `input` duplicated to both channels in `block`-frame blocks
    /// and returns the left channel.
    static func render(_ p: any SendGatedFXProcessor, input: [Float], block: Int = 512) -> [Float] {
        var out = [Float]()
        out.reserveCapacity(input.count)
        var start = 0
        while start < input.count {
            let n = min(block, input.count - start)
            var l = Array(input[start..<start + n])
            var r = l
            p.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            out.append(contentsOf: l)
            start += n
        }
        return out
    }

    /// Bare-effect counterpart of `render`.
    static func renderEffect(_ process: (inout [Float], inout [Float], Int) -> Void,
                             input: [Float], block: Int = 512) -> [Float] {
        var out = [Float]()
        var start = 0
        while start < input.count {
            let n = min(block, input.count - start)
            var l = Array(input[start..<start + n])
            var r = l
            process(&l, &r, n)
            out.append(contentsOf: l)
            start += n
        }
        return out
    }

    static func sine(seconds: Double, offset: Int = 0) -> [Float] {
        let n = Int(Double(sr) * seconds)
        return (0..<n).map { i in
            0.5 * Float(sin(2 * Double.pi * 220 * Double(i + offset) / Double(sr)))
        }
    }

    static func impulse(_ n: Int = 512) -> [Float] {
        var x = [Float](repeating: 0, count: n)
        x[0] = 1
        return x
    }

    static func zeros(seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(Double(sr) * seconds))
    }

    static func maxDiff(_ a: [Float], _ b: [Float]) -> Float {
        zip(a, b).map { abs($0 - $1) }.max() ?? 0
    }

    static func rms(_ x: [Float]) -> Float {
        guard !x.isEmpty else { return 0 }
        return sqrt(x.reduce(0) { $0 + $1 * $1 } / Float(x.count))
    }

    static func maxStep(_ x: ArraySlice<Float>) -> Float {
        var m: Float = 0
        var i = x.startIndex + 1
        while i < x.endIndex {
            m = max(m, abs(x[i] - x[i - 1]))
            i += 1
        }
        return m
    }

    // MARK: Tests

    @Test("an open send leaves the effect output bit-identical")
    func openSendIsUnchanged() {
        let x = Self.sine(seconds: 1)

        let dp = Self.delayProcessor(type: 1)
        let bareDelay = EuclideanDelay(sampleRate: Self.sr)
        bareDelay.updateParams(Self.delayParams(type: 1))
        let gotDelay = Self.render(dp, input: x)
        let wantDelay = Self.renderEffect({ l, r, n in
            bareDelay.process(left: &l, right: &r, frameCount: n, sampleRate: Self.sr)
        }, input: x)
        #expect(gotDelay == wantDelay)

        let rp = Self.reverbProcessor(type: 1)
        let bareReverb = FDNReverb(sampleRate: Self.sr)
        bareReverb.updateParams(Self.reverbParams(type: 1))
        let gotReverb = Self.render(rp, input: x)
        let wantReverb = Self.renderEffect({ l, r, n in
            bareReverb.process(left: &l, right: &r, frameCount: n, sampleRate: Self.sr)
        }, input: x)
        #expect(gotReverb == wantReverb)
    }

    @Test("a bypassed send outputs the dry signal plus a silent reference", arguments: allCases)
    func bypassedOutputIsDryPlusSilentReference(_ c: Case) {
        let x = Self.sine(seconds: 0.5)
        let p = Self.processor(c)
        p.setSendOpen(false)
        p.reset()
        let out = Self.render(p, input: x)

        let r = Self.processor(c)
        let ref = Self.render(r, input: Self.zeros(seconds: 0.5))

        let expected = zip(x, ref).map { $0 + $1 }
        #expect(Self.maxDiff(out, expected) <= 1e-6, "\(c)")
    }

    @Test("a closed send gates a call longer than its scratch (whole-file export)", arguments: allCases)
    func closedSendGatesOversizedCall(_ c: Case) {
        // A caller may process a whole file in one call (export once did).
        let x = Self.sine(seconds: 0.5)
        #expect(x.count > Int(GDSP_MAX_FRAMES))
        let p = Self.processor(c)
        p.setSendOpen(false)
        p.reset()
        let out = Self.render(p, input: x, block: x.count)

        let r = Self.processor(c)
        let ref = Self.render(r, input: Self.zeros(seconds: 0.5), block: x.count)

        let expected = zip(x, ref).map { $0 + $1 }
        #expect(Self.maxDiff(out, expected) <= 1e-6, "\(c)")
        #expect(p.sendGain == 0)
    }

    @Test("the tail rings out on bypass and resumes without a reset", arguments: allCases)
    func tailRingsOutAndResumesWithoutReset(_ c: Case) {
        let p = Self.processor(c)
        let r = Self.processor(c)
        let warm = Self.impulse() + Self.sine(seconds: 0.3)
        let pWarm = Self.render(p, input: warm)
        let rWarm = Self.render(r, input: warm)
        #expect(pWarm == rWarm)
        let typeBefore = p.type

        let silence = Self.zeros(seconds: 0.5)
        p.setSendOpen(false)
        let pBypassed = Self.render(p, input: silence)
        let rBypassed = Self.render(r, input: silence)
        p.setSendOpen(true)
        let pResumed = Self.render(p, input: silence)
        let rResumed = Self.render(r, input: silence)

        #expect(Self.maxDiff(pBypassed, rBypassed) <= 1e-6, "\(c) bypassed")
        #expect(Self.maxDiff(pResumed, rResumed) <= 1e-6, "\(c) resumed")
        #expect(Self.rms(pBypassed) > 1e-4, "\(c): tail RMS \(Self.rms(pBypassed))")
        if c.kind == .delay {
            #expect(p.type == typeBefore)
        }
    }

    @Test("the send ramps over 5 ms")
    func rampTakesFiveMilliseconds() {
        #expect(FXSendGate.rampSamples(sampleRate: 44100) == 221)
        let p = Self.delayProcessor(type: 1)
        let x = Self.sine(seconds: 0.1)
        _ = Self.render(p, input: Array(x[0..<512]))
        #expect(p.sendGain == 1)

        p.setSendOpen(false)
        _ = Self.render(p, input: Array(x[512..<576]))
        #expect(p.sendGain > 0 && p.sendGain < 1, "gain \(p.sendGain)")
        _ = Self.render(p, input: Array(x[576..<733]))
        #expect(p.sendGain == 0)

        p.setSendOpen(true)
        _ = Self.render(p, input: Array(x[733..<797]))
        #expect(p.sendGain > 0 && p.sendGain < 1, "gain \(p.sendGain)")
        _ = Self.render(p, input: Array(x[797..<954]))
        #expect(p.sendGain == 1)
    }

    @Test("no click at the bypass edges", arguments: [
        Case(kind: .delay, type: 1), Case(kind: .reverb, type: 1),
    ])
    func noClickAtBypassEdges(_ c: Case) {
        let p = Self.processor(c, mix: 0.5)
        let x = Self.sine(seconds: 1.2)
        // Both edges land near a sine peak (220 Hz: 200.45 samples a cycle;
        // 22050 and 8820 are whole cycles), where a hard switch steps most.
        let close = 22050 + 50
        let open = close + 8820
        var out = Self.render(p, input: Array(x[0..<close]))
        p.setSendOpen(false)
        out += Self.render(p, input: Array(x[close..<open]))
        p.setSendOpen(true)
        out += Self.render(p, input: Array(x[open..<x.count]))

        let ramp = FXSendGate.rampSamples(sampleRate: Self.sr)
        let window = Self.sr / 50
        for edge in [close, open] {
            let during = Self.maxStep(out[(edge - 1)..<(edge + ramp)])
            let before = Self.maxStep(out[(edge - window)..<edge])
            let after = Self.maxStep(out[(edge + ramp)..<(edge + ramp + window)])
            #expect(during <= 1.5 * max(before, after),
                    "\(c) edge \(edge): during \(during), before \(before), after \(after)")
        }
    }

    @Test("a closed send gates the left and right channels separately", arguments: allCases)
    func closedSendKeepsChannelsSeparate(_ c: Case) {
        // Different input per channel: a swapped or skipped right-channel
        // path would fail one of the two comparisons.
        let n = Self.sr / 2
        let xl = Self.sine(seconds: 0.5)
        let xr: [Float] = (0..<n).map { i in
            0.4 * Float(sin(2 * Double.pi * 331 * Double(i) / Double(Self.sr)))
        }
        func stereo(_ p: any SendGatedFXProcessor, _ l: [Float], _ r: [Float]) -> (l: [Float], r: [Float]) {
            var outL = [Float](), outR = [Float]()
            var start = 0
            while start < l.count {
                let m = min(512, l.count - start)
                var bl = Array(l[start..<start + m]), br = Array(r[start..<start + m])
                p.process(left: &bl, right: &br, frameCount: m, sampleRate: Self.sr)
                outL += bl; outR += br
                start += m
            }
            return (outL, outR)
        }
        // Warm both identically so the tail is not empty, then close one
        // send (settled, no ramp) and feed the other silence.
        let warmL = Self.impulse() + Self.sine(seconds: 0.3)
        let warmR = Array(warmL.reversed()).map { 0.5 * $0 }
        let p = Self.processor(c), r = Self.processor(c)
        _ = stereo(p, warmL, warmR)
        _ = stereo(r, warmL, warmR)
        p.setSendOpen(false)
        p.sendGate.settle()

        let out = stereo(p, xl, xr)
        let z = [Float](repeating: 0, count: n)
        let ref = stereo(r, z, z)

        let wantL = zip(xl, ref.l).map { $0 + $1 }
        let wantR = zip(xr, ref.r).map { $0 + $1 }
        #expect(Self.maxDiff(out.l, wantL) <= 1e-6, "\(c) left")
        #expect(Self.maxDiff(out.r, wantR) <= 1e-6, "\(c) right")
        #expect(Self.rms(ref.r) > 1e-5, "\(c): right tail is silent, the check is vacuous")
    }

    @Test("the send target is one atomic word: values set on another thread read back equal")
    func targetIsAtomicWord() {
        let processor = Self.delayProcessor(type: 1)
        nonisolated(unsafe) let gate = processor.sendGate
        for value: Float in [0, 0.5, 1] {
            // The audio side's gain is elsewhere until the new target lands.
            #expect(processor.sendGain != value)
            #expect(gate.target != value)
            let done = DispatchSemaphore(value: 0)
            let writer = Thread {
                gate.target = value
                done.signal()
            }
            writer.start()
            done.wait()
            #expect(gate.target == value)
            #expect(processor.sendTarget == value)
            // This thread as the audio thread: one block longer than the
            // 5 ms ramp lands the gain on the new target.
            _ = Self.render(processor, input: Self.zeros(seconds: 0.02))
            #expect(processor.sendGain == value, "the audio side did not reach \(value)")
        }
    }

    @Test("reset snaps the send to its target")
    func resetSnapsSend() {
        let d = Self.delayProcessor(type: 1)
        d.setSendOpen(false)
        d.reset()
        #expect(d.sendGain == 0)

        let r = Self.reverbProcessor(type: 1)
        r.setSendOpen(false)
        r.reset()
        #expect(r.sendGain == 0)
    }

    @Test("a type change keeps the send closed", arguments: [Kind.delay, Kind.reverb])
    func typeChangeKeepsSendClosed(_ kind: Kind) {
        let newType = kind == .delay ? 2 : 3
        let p = Self.processor(Case(kind: kind, type: 1))
        p.setSendOpen(false)
        _ = Self.render(p, input: Self.sine(seconds: 0.1))
        p.updateType(newType, sampleRate: Self.sr)
        p.updateParams(Self.params(kind, type: newType))
        p.adoptPending()
        #expect(p.sendTarget == 0)

        let x = Self.sine(seconds: 0.2, offset: 4410)
        let out = Self.render(p, input: x)
        let r = Self.processor(Case(kind: kind, type: newType))
        let ref = Self.render(r, input: Self.zeros(seconds: 0.2))
        let expected = zip(x, ref).map { $0 + $1 }
        #expect(Self.maxDiff(out, expected) <= 1e-6, "\(kind)")
    }

    @Test("type 0 passes the input and settles the send")
    func typeZeroPassesAndSettles() {
        let x = Self.sine(seconds: 512.0 / 44100.0)
        let d = DelayProcessor()
        d.setSendOpen(false)
        #expect(Self.render(d, input: x) == x)
        #expect(d.sendGain == 0)

        let r = ReverbProcessor()
        r.setSendOpen(false)
        #expect(Self.render(r, input: x) == x)
        #expect(r.sendGain == 0)
    }
}
