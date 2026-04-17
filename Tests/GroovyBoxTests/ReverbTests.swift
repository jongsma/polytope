import Foundation
import Testing
@testable import GroovyBox

@Suite("Reverb Tests")
struct ReverbTests {

    @Test("ReverbPrimes tables are non-empty")
    func primesTablesExist() {
        #expect(ReverbPrimes.fdnBaseLengths.count == 8)
        #expect(ReverbPrimes.diffusionCombLengths.count == 4)
        #expect(ReverbPrimes.diffusionAllpassLengths.count == 2)
        #expect(ReverbPrimes.springAllpassLengths.count == 3)
        #expect(ReverbPrimes.plateAllpassLengths.count == 8)
    }

    @Test("ReverbProcessor type 0 is passthrough")
    func processorPassthrough() {
        let proc = ReverbProcessor()
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        proc.process(left: &left, right: &right, frameCount: 3, sampleRate: 44100)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    // -- FDN --

    @Test("FDN reverb produces decaying tail")
    func fdnProducesTail() {
        let rv = FDNReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "FDN should produce sustained reverb tail")
    }

    @Test("FDN mix=0 is dry signal")
    func fdnDryMix() {
        let rv = FDNReverb(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.0
        ]
        rv.process(left: &left, right: &right, frameCount: 1024,
                   sampleRate: 44100, params: params)
        for i in 0..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be dry signal")
        }
    }

    @Test("FDN no NaN at extreme settings")
    func fdnNoNaN() {
        let rv = FDNReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 3.0, "rv_predelay": 100, "rv_decay": 20,
            "rv_damping": 0, "rv_diffusion": 1,
            "rv_low_cut": 500, "rv_high_cut": 20000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Spring --

    @Test("Spring reverb produces decaying tail")
    func springProducesTail() {
        let rv = SpringReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Spring should produce sustained tail")
    }

    @Test("Spring no NaN at extreme settings")
    func springNoNaN() {
        let rv = SpringReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_tension": 1.0, "rv_decay": 8.0, "rv_bounce": 1.0,
            "rv_tone": 1.0, "rv_damping": 1.0, "rv_drive": 3, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    @Test("rv_decay=1.0 gives roughly 1 second of perceptible tail")
    func decayMatchesSetting() {
        let rv = SpringReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 88200)
        var right = [Float](repeating: 0, count: 88200)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 1.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 88200,
                   sampleRate: 44100, params: params)
        // RMS in a 100ms window centered at t=1.0s (sample 44100).
        // At rv_decay=1.0 with correct RT60, the tail should be at or below
        // -30 dB (RMS < 0.03). The buggy -3.0 constant produces ~0.05 RMS.
        let lo = 44100 - 2205
        let hi = 44100 + 2205
        var sumSq: Float = 0
        for i in lo..<hi { sumSq += left[i] * left[i] }
        let rms = (sumSq / Float(hi - lo)).squareRoot()
        #expect(rms < 0.03,
                "decay=1.0 tail too loud at t=1s: RMS \(rms) -- RT60 formula bug likely")
        #expect(rms > 0.0002,
                "decay=1.0 tail too quiet at t=1s: RMS \(rms) -- damping too aggressive?")
    }

    @Test("DRIVE knob adds level instead of attenuating")
    func driveAddsLevel() {
        func renderRMS(drive: Double) -> Float {
            let rv = SpringReverb(sampleRate: 44100)
            var l = [Float](repeating: 0, count: 44100)
            var r = [Float](repeating: 0, count: 44100)
            // Short constant-level burst so saturation has a steady peak to act on.
            for i in 0..<100 { l[i] = 0.5; r[i] = 0.5 }
            let p: [String: Double] = [
                "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
                "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": drive, "rv_mix": 1.0
            ]
            rv.process(left: &l, right: &r, frameCount: 44100,
                       sampleRate: 44100, params: p)
            let sq = l.map { $0 * $0 }.reduce(0, +)
            return (sq / Float(l.count)).squareRoot()
        }
        let rmsLow = renderRMS(drive: 0.5)
        let rmsHigh = renderRMS(drive: 3.0)
        #expect(rmsHigh > rmsLow * 1.1,
                "drive=3.0 should produce at least as much level as drive=0.5, got \(rmsHigh) vs \(rmsLow)")
    }

    @Test("Asymmetric input produces energy in both wet channels")
    func stereoSymmetry() {
        let rv = SpringReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0  // left-only impulse
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let leftEnergy = left.map { $0 * $0 }.reduce(0, +)
        let rightEnergy = right.map { $0 * $0 }.reduce(0, +)
        #expect(leftEnergy > 0.001, "Left wet should be audible: \(leftEnergy)")
        #expect(rightEnergy > 0.001, "Right wet should be audible: \(rightEnergy)")
    }

    // -- Diffusion (Schroeder) --

    @Test("Diffusion reverb produces decaying tail")
    func diffusionProducesTail() {
        let rv = DiffusionReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7,
            "rv_damping": 0.4, "rv_mod": 0.2,
            "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Diffusion should produce tail")
    }

    @Test("Diffusion no NaN at extreme settings")
    func diffusionNoNaN() {
        let rv = DiffusionReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 2.0, "rv_decay": 8.0, "rv_diffusion": 1.0,
            "rv_damping": 1.0, "rv_mod": 1.0,
            "rv_low_cut": 500, "rv_high_cut": 20000, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Granular --

    @Test("Granular reverb produces tail")
    func granularProducesTail() {
        let rv = GranularReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        // Use a short burst so grains have content to grab
        for i in 0..<1024 { left[i] = 0.5; right[i] = 0.5 }
        let params: [String: Double] = [
            "rv_size": 1.5, "rv_density": 0.8, "rv_grain": 120,
            "rv_decay": 3.0, "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[20000..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Granular should produce tail")
    }

    @Test("Granular no NaN at extreme settings")
    func granularNoNaN() {
        let rv = GranularReverb(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        let params: [String: Double] = [
            "rv_size": 4.0, "rv_density": 1.0, "rv_grain": 500,
            "rv_decay": 10, "rv_pitch": 12, "rv_spread": 1.0, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 4096,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Plate --

    @Test("Plate reverb produces decaying tail")
    func plateProducesTail() {
        let rv = PlateReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35,
            "rv_diffusion": 0.75, "rv_mod": 0.25,
            "rv_low_cut": 100, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Plate should produce tail")
    }

    @Test("Plate no NaN at extreme settings")
    func plateNoNaN() {
        let rv = PlateReverb(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 2.0, "rv_decay": 10, "rv_damping": 1,
            "rv_diffusion": 1, "rv_mod": 1,
            "rv_low_cut": 500, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Modal --

    @Test("Modal reverb produces decaying resonance")
    func modalProducesResonance() {
        let rv = ModalReverb(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100, params: params)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Modal should produce ringing tail")
    }

    @Test("Modal different presets produce different output")
    func modalPresetsDiffer() {
        let rv0 = ModalReverb(sampleRate: 44100)
        let rv3 = ModalReverb(sampleRate: 44100)
        var l0 = [Float](repeating: 0, count: 22050)
        var r0 = [Float](repeating: 0, count: 22050)
        var l3 = [Float](repeating: 0, count: 22050)
        var r3 = [Float](repeating: 0, count: 22050)
        l0[0] = 1.0; r0[0] = 1.0; l3[0] = 1.0; r3[0] = 1.0
        let p0: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.0, "rv_mix": 1.0
        ]
        let p3: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 3, "rv_inharm": 0.3, "rv_drive": 1.0, "rv_mix": 1.0
        ]
        rv0.process(left: &l0, right: &r0, frameCount: 22050, sampleRate: 44100, params: p0)
        rv3.process(left: &l3, right: &r3, frameCount: 22050, sampleRate: 44100, params: p3)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l0[i] - l3[i]) }
        #expect(diff > 1.0, "Different presets should produce different resonance")
    }

    @Test("Modal no NaN at extreme settings")
    func modalNoNaN() {
        let rv = ModalReverb(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        let params: [String: Double] = [
            "rv_decay": 10, "rv_damping": 1, "rv_tone": 4000,
            "rv_modes": 4, "rv_inharm": 1, "rv_drive": 3, "rv_mix": 1.0
        ]
        rv.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100, params: params)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
}
