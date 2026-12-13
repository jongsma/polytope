import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

@Suite("Reverb Tests")
struct ReverbTests {

    @Test("a track reverb lane of type 0 is passthrough")
    func processorPassthrough() {
        let chain = TrackFXChain(sampleRate: 44100)
        #expect(chain.reverbs[0].type == 0)
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        chain.process(lane: 0, left: &left, right: &right, count: 3,
                      stepSamples: 5512, modulation: nil, voices: nil)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    // -- FDN --

    @Test("FDN reverb produces decaying tail")
    func fdnProducesTail() {
        let rv = CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "FDN should produce sustained reverb tail")
    }

    @Test("FDN mix=0 is dry signal")
    func fdnDryMix() {
        let rv = CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_predelay": 12, "rv_decay": 2.5,
            "rv_damping": 0.4, "rv_diffusion": 0.65,
            "rv_low_cut": 80, "rv_high_cut": 8000, "rv_mix": 0.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 1024,
                   sampleRate: 44100)
        for i in 0..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be dry signal")
        }
    }

    @Test("FDN no NaN at extreme settings")
    func fdnNoNaN() {
        let rv = CppReverb(type: Int(GDSP_REVERB_FDN), sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 3.0, "rv_predelay": 100, "rv_decay": 20,
            "rv_damping": 0, "rv_diffusion": 1,
            "rv_low_cut": 500, "rv_high_cut": 20000, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Spring --

    @Test("Spring reverb produces decaying tail")
    func springProducesTail() {
        let rv = CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Spring should produce sustained tail")
    }

    @Test("Spring no NaN at extreme settings")
    func springNoNaN() {
        let rv = CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_tension": 1.0, "rv_decay": 8.0, "rv_bounce": 1.0,
            "rv_tone": 1.0, "rv_damping": 1.0, "rv_drive": 3, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
    /// A3 (2026-11-03) overturned "DRIVE adds level": the saturator's
    /// makeup holds the level (`ReverbCalibrationTests.springDriveLevelFlat`),
    /// so DRIVE must still change the character. Each render is scaled to
    /// unit RMS; a pure gain change would leave them equal.
    @Test("DRIVE knob changes character, not just level")
    func driveChangesCharacter() {
        func renderUnitRMS(drive: Double) -> [Float] {
            let rv = CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100)
            var l = renderSine(freq: 220, amp: 0.5, seconds: 1)
            var r = l
            let p: [String: Double] = [
                "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
                "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": drive, "rv_mix": 1.0
            ]
            rv.updateParams(p)
            rv.process(left: &l, right: &r, frameCount: l.count,
                       sampleRate: 44100)
            let rms = (l.map { $0 * $0 }.reduce(0, +) / Float(l.count)).squareRoot()
            return l.map { $0 / rms }
        }
        let low = renderUnitRMS(drive: 0.5)
        let high = renderUnitRMS(drive: 3.0)
        var diff: Float = 0
        for i in 0..<low.count { diff += (low[i] - high[i]) * (low[i] - high[i]) }
        let relDiff = (diff / Float(low.count)).squareRoot()
        // Measured 0.040 (2026-11-03); a DRIVE that only scaled level reads 0.
        #expect(relDiff > 0.01, "drive 0.5 vs 3.0 differ only by gain: normalised RMS difference \(relDiff)")
    }

    @Test("Asymmetric input produces energy in both wet channels")
    func stereoSymmetry() {
        let rv = CppReverb(type: Int(GDSP_REVERB_SPRING), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0  // left-only impulse
        let params: [String: Double] = [
            "rv_tension": 0.5, "rv_decay": 2.0, "rv_bounce": 0.3,
            "rv_tone": 0.55, "rv_damping": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let leftEnergy = left.map { $0 * $0 }.reduce(0, +)
        let rightEnergy = right.map { $0 * $0 }.reduce(0, +)
        #expect(leftEnergy > 0.001, "Left wet should be audible: \(leftEnergy)")
        #expect(rightEnergy > 0.001, "Right wet should be audible: \(rightEnergy)")
    }

    // -- Diffusion (Schroeder) --

    @Test("Diffusion reverb produces decaying tail")
    func diffusionProducesTail() {
        let rv = CppReverb(type: Int(GDSP_REVERB_DIFFUSION), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_decay": 1.5, "rv_diffusion": 0.7,
            "rv_damping": 0.4, "rv_mod": 0.2,
            "rv_low_cut": 80, "rv_high_cut": 10000, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Diffusion should produce tail")
    }

    @Test("Diffusion no NaN at extreme settings")
    func diffusionNoNaN() {
        let rv = CppReverb(type: Int(GDSP_REVERB_DIFFUSION), sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 2.0, "rv_decay": 8.0, "rv_diffusion": 1.0,
            "rv_damping": 1.0, "rv_mod": 1.0,
            "rv_low_cut": 500, "rv_high_cut": 20000, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Granular --

    @Test("Granular reverb produces tail")
    func granularProducesTail() {
        let rv = CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        // Use a short burst so grains have content to grab
        for i in 0..<1024 { left[i] = 0.5; right[i] = 0.5 }
        let params: [String: Double] = [
            "rv_size": 1.5, "rv_density": 0.8, "rv_grain": 120,
            "rv_decay": 3.0, "rv_pitch": 0, "rv_spread": 0.7, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let tailEnergy = left[20000..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Granular should produce tail")
    }

    @Test("Granular no NaN at extreme settings")
    func granularNoNaN() {
        let rv = CppReverb(type: Int(GDSP_REVERB_GRANULAR), sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        let params: [String: Double] = [
            "rv_size": 4.0, "rv_density": 1.0, "rv_grain": 500,
            "rv_decay": 10, "rv_pitch": 12, "rv_spread": 1.0, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 4096,
                   sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Plate --

    @Test("Plate reverb produces decaying tail")
    func plateProducesTail() {
        let rv = CppReverb(type: Int(GDSP_REVERB_PLATE), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_size": 1.0, "rv_decay": 2.0, "rv_damping": 0.35,
            "rv_diffusion": 0.75, "rv_mod": 0.25,
            "rv_low_cut": 100, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Plate should produce tail")
    }

    @Test("Plate no NaN at extreme settings")
    func plateNoNaN() {
        let rv = CppReverb(type: Int(GDSP_REVERB_PLATE), sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 5, -5, 0.0001]
        var right = left
        let params: [String: Double] = [
            "rv_size": 2.0, "rv_decay": 10, "rv_damping": 1,
            "rv_diffusion": 1, "rv_mod": 1,
            "rv_low_cut": 500, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: left.count,
                   sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- Modal --

    @Test("Modal reverb produces decaying resonance")
    func modalProducesResonance() {
        let rv = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "rv_decay": 2.0, "rv_damping": 0.3, "rv_tone": 200,
            "rv_modes": 0, "rv_inharm": 0.3, "rv_drive": 1.2, "rv_mix": 1.0
        ]
        rv.updateParams(params)
        rv.process(left: &left, right: &right, frameCount: 44100,
                   sampleRate: 44100)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Modal should produce ringing tail")
    }

    @Test("Modal different presets produce different output")
    func modalPresetsDiffer() {
        let rv0 = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
        let rv3 = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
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
        rv0.updateParams(p0)

        rv0.process(left: &l0, right: &r0, frameCount: 22050, sampleRate: 44100)
        rv3.updateParams(p3)

        rv3.process(left: &l3, right: &r3, frameCount: 22050, sampleRate: 44100)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l0[i] - l3[i]) }
        #expect(diff > 1.0, "Different presets should produce different resonance")
    }

    @Test("Modal no NaN at extreme settings")
    func modalNoNaN() {
        let rv = CppReverb(type: Int(GDSP_REVERB_MODAL), sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        let params: [String: Double] = [
            "rv_decay": 10, "rv_damping": 1, "rv_tone": 4000,
            "rv_modes": 4, "rv_inharm": 1, "rv_drive": 3, "rv_mix": 1.0
        ]
        rv.updateParams(params)

        rv.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }
}
