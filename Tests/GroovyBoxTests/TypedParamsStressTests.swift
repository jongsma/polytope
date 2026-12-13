import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

@Suite("Typed Params Stress Tests")
struct TypedParamsStressTests {

    /// Race: for two seconds a detached writer publishes randomised params
    /// (each stage's defaults scaled by a seeded 0.5...1.5) to the full
    /// six-stage chain while this thread renders a 440 Hz sine through it
    /// in 128-frame blocks; every output sample stays finite. The chain
    /// runs on its adopted C++ unit (post-migration clean-up A); the
    /// effects are only its stage descriptors.
    @Test("Full master bus chain survives concurrent updates")
    func masterBusChainSurvivesRace() async {
        nonisolated(unsafe) let chain = MasterBusChain()
        chain.effects = [
            .compressor(), .tape(), .transformer(), .valve(), .console(), .limiter()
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
            ("BusCompressor", CppMasterStage.compressor(sampleRate: sr)),
            ("BusLimiter", CppMasterStage.limiter(sampleRate: sr)),
            ("TapeMachine", CppMasterStage.tape(sampleRate: sr)),
            ("TransformerSaturation", CppMasterStage.transformer(sampleRate: sr)),
            ("ValveAmplifier", CppMasterStage.valve(sampleRate: sr)),
            ("ConsoleBusAccumulation", CppMasterStage.console(sampleRate: sr))
        ] {
            e.updateParams(e.defaultParams)
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }

        // Reverbs
        for (name, type) in [
            ("FDN reverb", GDSP_REVERB_FDN),
            ("Spring reverb", GDSP_REVERB_SPRING),
            ("Diffusion reverb", GDSP_REVERB_DIFFUSION),
            ("Granular reverb", GDSP_REVERB_GRANULAR),
            ("Plate reverb", GDSP_REVERB_PLATE),
            ("Modal reverb", GDSP_REVERB_MODAL)
        ] {
            let e = CppReverb(type: Int(type), sampleRate: sr)
            // An empty dict: the unit keeps its built-in defaults.
            e.updateParams([:])
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }

        // Delays
        for (name, type) in [
            ("Euclidean delay", GDSP_DELAY_EUCLIDEAN),
            ("BBD delay", GDSP_DELAY_BBD),
            ("Per-Band delay", GDSP_DELAY_PERBAND),
            ("Pitch delay", GDSP_DELAY_PITCH),
            ("Waveguide delay", GDSP_DELAY_WAVEGUIDE)
        ] {
            let e = CppDelay(type: Int(type), sampleRate: sr)
            e.updateParams([:])
            check(name) { l, r in
                e.process(left: &l, right: &r, frameCount: frameCount, sampleRate: sr)
            }
        }
    }
}
