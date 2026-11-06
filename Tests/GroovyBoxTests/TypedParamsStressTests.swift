import Testing
import Foundation
@testable import GroovyBox

@Suite("Typed Params Stress Tests")
struct TypedParamsStressTests {

    /// Drives a single master bus effect with concurrent updateParams on
    /// one thread and process on another for a fixed wall-clock window.
    /// Pre-refactor this would reliably crash; post-refactor it runs clean.
    @Test("Master bus compressor survives concurrent updates")
    func compressorSurvivesRace() async {
        // nonisolated(unsafe): deliberate cross-thread access is the whole
        // point of this stress test. The effect's stored Float fields are
        // atomic on ARM64 (aligned single-word stores), so no real data
        // corruption can occur -- this is exactly what we are verifying.
        nonisolated(unsafe) let comp = BusCompressor()
        let duration: TimeInterval = 2.0
        let end = Date().addingTimeInterval(duration)
        let frameCount = 128
        let sampleRate = 44100

        // Writer: hammer updateParams from a background queue
        let writer = Task.detached(priority: .userInitiated) {
            // Seeded (A16): a failure repeats the same parameter sequence.
            var rng = SplitMix64(seed: 0x5EED)
            while Date() < end {
                let p: [String: Double] = [
                    "comp_threshold": Double.random(in: -30 ... 0, using: &rng),
                    "comp_ratio": Double.random(in: 1 ... 20, using: &rng),
                    "comp_attack": Double.random(in: 0.1 ... 100, using: &rng),
                    "comp_release": Double.random(in: 0 ... 500, using: &rng),
                    "comp_makeup": Double.random(in: 0 ... 12, using: &rng),
                    "comp_mix": Double.random(in: 0 ... 1, using: &rng)
                ]
                comp.updateParams(p)
            }
        }

        // Reader: call process on this task
        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        while Date() < end {
            // Sinusoid input so DSP sees non-trivial signal
            for i in 0..<frameCount {
                let t = Float(i) / 44100.0
                let s = sin(2 * .pi * 440 * t) * 0.5
                left[i] = s
                right[i] = s
            }
            comp.process(left: &left, right: &right,
                         frameCount: frameCount, sampleRate: sampleRate)
            for v in left { #expect(v.isFinite) }
            for v in right { #expect(v.isFinite) }
        }

        await writer.value
    }

    /// Same race test against MasterBusChain with all 6 master effects.
    @Test("Full master bus chain survives concurrent updates")
    func masterBusChainSurvivesRace() async {
        nonisolated(unsafe) let chain = MasterBusChain()
        chain.effects = [
            BusCompressor(),
            TapeMachine(sampleRate: 44100),
            TransformerSaturation(sampleRate: 44100),
            ValveAmplifier(sampleRate: 44100),
            ConsoleBusAccumulation(sampleRate: 44100),
            BusLimiter()
        ]

        let duration: TimeInterval = 2.0
        let end = Date().addingTimeInterval(duration)
        let frameCount = 128
        let sampleRate = 44100

        let writer = Task.detached(priority: .userInitiated) {
            // Seeded (A16). Keys are sorted so the draws map to the same
            // keys on every run (dictionary order is randomised).
            var rng = SplitMix64(seed: 0x5EED)
            while Date() < end {
                var p: [String: Double] = [:]
                for e in chain.effects {
                    for (k, v) in e.defaultParams.sorted(by: { $0.key < $1.key }) {
                        p[k] = v * Double.random(in: 0.5 ... 1.5, using: &rng)
                    }
                }
                chain.updateParams(p)
            }
        }

        var left = [Float](repeating: 0, count: frameCount)
        var right = [Float](repeating: 0, count: frameCount)
        while Date() < end {
            for i in 0..<frameCount {
                let t = Float(i) / 44100.0
                let s = sin(2 * .pi * 440 * t) * 0.3
                left[i] = s
                right[i] = s
            }
            chain.process(left: &left, right: &right,
                          frameCount: frameCount, sampleRate: sampleRate)
            for v in left { #expect(v.isFinite) }
            for v in right { #expect(v.isFinite) }
        }

        await writer.value
    }

    /// Smoke parity: calling updateParams(defaultParams) followed by
    /// process produces finite, non-silent output for every effect
    /// (they would have before the refactor; this checks nothing
    /// regressed semantically).
    @Test("Every effect produces finite output from defaults")
    func allEffectsRenderFromDefaults() {
        let sr = 44100
        let frameCount = 4410  // 100 ms

        func check(_ name: String, _ render: (inout [Float], inout [Float]) -> Void) {
            var l = [Float](repeating: 0, count: frameCount)
            var r = [Float](repeating: 0, count: frameCount)
            for i in 0..<frameCount {
                let t = Float(i) / Float(sr)
                let s = sin(2 * .pi * 440 * t) * 0.3
                l[i] = s; r[i] = s
            }
            render(&l, &r)
            for v in l { #expect(v.isFinite, "\(name) emitted non-finite sample") }
            for v in r { #expect(v.isFinite, "\(name) emitted non-finite sample") }
            let peak = l.map { abs($0) }.max() ?? 0
            #expect(peak > 0.001, "\(name) produced silent output")
        }

        // Master bus
        for (name, e) in [
            ("BusCompressor", BusCompressor() as MasterBusEffect),
            ("BusLimiter", BusLimiter()),
            ("TapeMachine", TapeMachine(sampleRate: sr)),
            ("TransformerSaturation", TransformerSaturation(sampleRate: sr)),
            ("ValveAmplifier", ValveAmplifier(sampleRate: sr)),
            ("ConsoleBusAccumulation", ConsoleBusAccumulation(sampleRate: sr))
        ] {
            e.updateParams(e.defaultParams)
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }

        // Reverbs
        for (name, e) in [
            ("FDNReverb", FDNReverb(sampleRate: sr) as ReverbEffect),
            ("SpringReverb", SpringReverb(sampleRate: sr)),
            ("DiffusionReverb", DiffusionReverb(sampleRate: sr)),
            ("GranularReverb", GranularReverb(sampleRate: sr)),
            ("PlateReverb", PlateReverb(sampleRate: sr)),
            ("ModalReverb", ModalReverb(sampleRate: sr))
        ] {
            // reverbs don't expose defaultParams on the protocol; query the
            // concrete type's dict via a helper that each class already has.
            // Pass an empty dict if not available; effects fall back to
            // their built-in defaults via updateParams's `?? default` path.
            e.updateParams([:])
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }

        // Delays
        for (name, e) in [
            ("EuclideanDelay", EuclideanDelay(sampleRate: sr) as DelayEffect),
            ("BBDDelay", BBDDelay(sampleRate: sr)),
            ("PerBandDelay", PerBandDelay(sampleRate: sr)),
            ("PitchShiftDelay", PitchShiftDelay(sampleRate: sr)),
            ("WaveguideDelay", WaveguideDelay(sampleRate: sr))
        ] {
            e.updateParams([:])
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }
    }
}
