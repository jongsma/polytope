import Foundation
import Testing
@testable import GroovyBox

@Suite("Delay Tests")
struct DelayTests {

    @Test("CircularBuffer write and read")
    func circularBufferBasic() {
        var buf = CircularBuffer(capacity: 4)
        buf.write(1.0)
        buf.write(2.0)
        buf.write(3.0)
        #expect(buf.read(offset: 1) == 3.0, "Most recent sample")
        #expect(buf.read(offset: 2) == 2.0)
        #expect(buf.read(offset: 3) == 1.0)
    }

    @Test("CircularBuffer wraps around")
    func circularBufferWrap() {
        var buf = CircularBuffer(capacity: 3)
        buf.write(1.0)
        buf.write(2.0)
        buf.write(3.0)
        buf.write(4.0)
        #expect(buf.read(offset: 1) == 4.0)
        #expect(buf.read(offset: 2) == 3.0)
        #expect(buf.read(offset: 3) == 2.0)
    }

    @Test("CircularBuffer linear interpolation")
    func circularBufferLinear() {
        var buf = CircularBuffer(capacity: 8)
        buf.write(0.0)
        buf.write(1.0)
        let val = buf.readLinear(offset: 1.5)
        #expect(abs(val - 0.5) < 0.001, "Midpoint interpolation")
    }

    @Test("CircularBuffer clear resets")
    func circularBufferClear() {
        var buf = CircularBuffer(capacity: 4)
        buf.write(1.0)
        buf.write(2.0)
        buf.clear()
        #expect(buf.read(offset: 1) == 0.0)
        #expect(buf.writePos == 0)
    }

    @Test("DelayProcessor type 0 is passthrough")
    func processorPassthrough() {
        let proc = DelayProcessor()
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

    @Test("Euclidean delay produces echoes")
    func euclideanProducesEchoes() {
        let delay = EuclideanDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_steps": 8, "dl_taps": 3, "dl_time": 50,
            "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 1.0
        ]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100)
        let tailEnergy = left[4410..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Euclidean delay should produce echoes")
    }

    @Test("Euclidean delay different taps produce different output")
    func euclideanTapsDiffer() {
        let d3 = EuclideanDelay(sampleRate: 44100)
        let d7 = EuclideanDelay(sampleRate: 44100)
        var l3 = [Float](repeating: 0, count: 22050)
        var r3 = [Float](repeating: 0, count: 22050)
        var l7 = [Float](repeating: 0, count: 22050)
        var r7 = [Float](repeating: 0, count: 22050)
        l3[0] = 1.0; r3[0] = 1.0; l7[0] = 1.0; r7[0] = 1.0
        let p3: [String: Double] = ["dl_steps": 16, "dl_taps": 3, "dl_time": 30,
                                     "dl_feedback": 0.3, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 1.0]
        let p7: [String: Double] = ["dl_steps": 16, "dl_taps": 7, "dl_time": 30,
                                     "dl_feedback": 0.3, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 1.0]
        d3.updateParams(p3)
        d3.process(left: &l3, right: &r3, frameCount: 22050, sampleRate: 44100)
        d7.updateParams(p7)
        d7.process(left: &l7, right: &r7, frameCount: 22050, sampleRate: 44100)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l3[i] - l7[i]) }
        #expect(diff > 1.0, "Different tap counts should produce different patterns")
    }

    @Test("Euclidean delay mix=0 is dry signal")
    func euclideanDryMix() {
        let delay = EuclideanDelay(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = ["dl_steps": 8, "dl_taps": 3, "dl_time": 50,
                                         "dl_feedback": 0.4, "dl_decay": 0.8, "dl_filter": 8000, "dl_mix": 0.0]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100)
        for i in 0..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be dry signal")
        }
    }

    @Test("BBD delay produces echoes")
    func bbdProducesEchoes() {
        let delay = BBDDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_time": 200, "dl_feedback": 0.5, "dl_drive": 1.2,
            "dl_tone": 0.5, "dl_lfo_rate": 0, "dl_lfo_depth": 0,
            "dl_chip": 0, "dl_mix": 1.0
        ]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100)
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "BBD should produce echoes")
    }

    @Test("BBD no NaN at extreme settings")
    func bbdNoNaN() {
        let delay = BBDDelay(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = ["dl_time": 10, "dl_feedback": 0.9, "dl_drive": 3,
                                         "dl_tone": 1, "dl_lfo_rate": 10, "dl_lfo_depth": 0.5,
                                         "dl_chip": 3, "dl_mix": 1.0]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: left.count, sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    @Test("Per-band delay produces echoes")
    func perBandProducesEchoes() {
        let delay = PerBandDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_bands": 3, "dl_base": 80, "dl_spread": 120,
            "dl_feedback": 0.45, "dl_tilt": 0.85, "dl_filter": 5000, "dl_mix": 1.0
        ]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100)
        let tailEnergy = left[8820..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Per-band delay should produce echoes")
    }

    @Test("Per-band delay different band counts produce different output")
    func perBandBandsDiffer() {
        let d2 = PerBandDelay(sampleRate: 44100)
        let d4 = PerBandDelay(sampleRate: 44100)
        var l2 = [Float](repeating: 0, count: 22050)
        var r2 = [Float](repeating: 0, count: 22050)
        var l4 = [Float](repeating: 0, count: 22050)
        var r4 = [Float](repeating: 0, count: 22050)
        l2[0] = 1.0; r2[0] = 1.0; l4[0] = 1.0; r4[0] = 1.0
        let p2: [String: Double] = ["dl_bands": 2, "dl_base": 50, "dl_spread": 200,
                                     "dl_feedback": 0.4, "dl_tilt": 0.85, "dl_filter": 8000, "dl_mix": 1.0]
        let p4: [String: Double] = ["dl_bands": 4, "dl_base": 50, "dl_spread": 200,
                                     "dl_feedback": 0.4, "dl_tilt": 0.85, "dl_filter": 8000, "dl_mix": 1.0]
        d2.updateParams(p2)
        d2.process(left: &l2, right: &r2, frameCount: 22050, sampleRate: 44100)
        d4.updateParams(p4)
        d4.process(left: &l4, right: &r4, frameCount: 22050, sampleRate: 44100)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l2[i] - l4[i]) }
        #expect(diff > 1.0, "Different band counts should produce different output")
    }

    @Test("Pitch-shift delay produces echoes")
    func pitchShiftProducesEchoes() {
        let delay = PitchShiftDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_time": 300, "dl_shift": 7, "dl_feedback": 0.5,
            "dl_grain": 60, "dl_filter": 12000, "dl_mix": 1.0
        ]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100)
        let tailEnergy = left[13230..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Pitch-shift delay should produce echoes")
    }

    @Test("Pitch-shift at 0 semitones produces standard echo")
    func pitchShiftZeroIsStandard() {
        let delay = PitchShiftDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 22050)
        var right = [Float](repeating: 0, count: 22050)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_time": 200, "dl_shift": 0, "dl_feedback": 0.4,
            "dl_grain": 60, "dl_filter": 18000, "dl_mix": 1.0
        ]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 22050,
                      sampleRate: 44100)
        let echoRegion = left[8700..<8900]
        let peak = echoRegion.map { abs($0) }.max() ?? 0
        #expect(peak > 0.1, "Shift=0 should produce standard delay echo")
    }

    @Test("Pitch-shift at +12 differs from shift=0")
    func pitchShiftOctaveDiffers() {
        let d0 = PitchShiftDelay(sampleRate: 44100)
        let d12 = PitchShiftDelay(sampleRate: 44100)
        var l0 = [Float](repeating: 0, count: 22050)
        var r0 = [Float](repeating: 0, count: 22050)
        var l12 = [Float](repeating: 0, count: 22050)
        var r12 = [Float](repeating: 0, count: 22050)
        l0[0] = 1.0; r0[0] = 1.0; l12[0] = 1.0; r12[0] = 1.0
        let p0: [String: Double] = ["dl_time": 200, "dl_shift": 0, "dl_feedback": 0.4,
                                     "dl_grain": 60, "dl_filter": 12000, "dl_mix": 1.0]
        let p12: [String: Double] = ["dl_time": 200, "dl_shift": 12, "dl_feedback": 0.4,
                                      "dl_grain": 60, "dl_filter": 12000, "dl_mix": 1.0]
        d0.updateParams(p0)
        d0.process(left: &l0, right: &r0, frameCount: 22050, sampleRate: 44100)
        d12.updateParams(p12)
        d12.process(left: &l12, right: &r12, frameCount: 22050, sampleRate: 44100)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l0[i] - l12[i]) }
        #expect(diff > 0.5, "Octave shift should produce different output")
    }

    @Test("Waveguide delay produces resonance")
    func waveguideProducesResonance() {
        let delay = WaveguideDelay(sampleRate: 44100)
        var left = [Float](repeating: 0, count: 44100)
        var right = [Float](repeating: 0, count: 44100)
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = [
            "dl_freq": 220, "dl_preset": 1, "dl_loss": 0.995,
            "dl_impedance": 1.0, "dl_drive": 1.15, "dl_mix": 1.0
        ]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 44100,
                      sampleRate: 44100)
        let tailEnergy = left[22050..<44100].map { $0 * $0 }.reduce(0, +)
        #expect(tailEnergy > 0.001, "Waveguide should produce sustained resonance")
    }

    @Test("Waveguide different presets produce different output")
    func waveguidePresetsDiffer() {
        let d1 = WaveguideDelay(sampleRate: 44100)
        let d2 = WaveguideDelay(sampleRate: 44100)
        var l1 = [Float](repeating: 0, count: 22050)
        var r1 = [Float](repeating: 0, count: 22050)
        var l2 = [Float](repeating: 0, count: 22050)
        var r2 = [Float](repeating: 0, count: 22050)
        l1[0] = 1.0; r1[0] = 1.0; l2[0] = 1.0; r2[0] = 1.0
        // IMPED=2 (default), not 1: the audit showed the old M = I - r*J junction
        // only coupled the lines at impedance 1 (4 uncoupled combs otherwise), so
        // pinning at 1 dodged the bug. The lossless junction couples at any
        // impedance, so presets must differ at the default IMPED=2.
        let p1: [String: Double] = ["dl_freq": 220, "dl_preset": 1, "dl_loss": 0.995,
                                     "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0]
        let p2: [String: Double] = ["dl_freq": 220, "dl_preset": 2, "dl_loss": 0.995,
                                     "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0]
        d1.updateParams(p1)
        d1.process(left: &l1, right: &r1, frameCount: 22050, sampleRate: 44100)
        d2.updateParams(p2)
        d2.process(left: &l2, right: &r2, frameCount: 22050, sampleRate: 44100)
        var diff: Float = 0
        for i in 0..<22050 { diff += abs(l1[i] - l2[i]) }
        #expect(diff > 1.0, "Different presets should produce different resonant character")
    }

    @Test("Waveguide no NaN at extreme settings")
    func waveguideNoNaN() {
        let delay = WaveguideDelay(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right = left
        left[0] = 1.0; right[0] = 1.0
        let params: [String: Double] = ["dl_freq": 40, "dl_preset": 2, "dl_loss": 0.9999,
                                         "dl_impedance": 10, "dl_drive": 3, "dl_mix": 1.0]
        delay.updateParams(params)
        delay.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    // -- DelayDivision --

    @Test("DelayDivision has 17 entries")
    func divisionCount() {
        #expect(DelayDivision.all.count == 17)
    }

    @Test("1/4 at 120 BPM is 500ms")
    func divisionQuarterAt120() {
        let ms = DelayDivision.msAt(index: 8, bpm: 120)
        #expect(abs(ms - 500) < 0.001)
    }

    @Test("1/8 at 120 BPM is 250ms")
    func divisionEighthAt120() {
        let ms = DelayDivision.msAt(index: 5, bpm: 120)
        #expect(abs(ms - 250) < 0.001)
    }

    @Test("1/8 at 60 BPM is 500ms")
    func divisionEighthAt60() {
        let ms = DelayDivision.msAt(index: 5, bpm: 60)
        #expect(abs(ms - 500) < 0.001)
    }

    @Test("1/8 triplet at 120 BPM is ~166.67ms")
    func divisionTripletEighthAt120() {
        let ms = DelayDivision.msAt(index: 4, bpm: 120)
        #expect(abs(ms - (500.0 / 3.0)) < 0.001)
    }

    @Test("1/8 dotted at 120 BPM is 375ms")
    func divisionDottedEighthAt120() {
        let ms = DelayDivision.msAt(index: 6, bpm: 120)
        #expect(abs(ms - 375) < 0.001)
    }

    @Test("Label format includes division name and ms")
    func divisionLabelFormat() {
        let label = DelayDivision.label(index: 5, bpm: 120)
        #expect(label == "1/8 (250 ms)")
    }

    @Test("Out-of-range index clamps to valid range")
    func divisionClamping() {
        let msNegative = DelayDivision.msAt(index: -5, bpm: 120)
        let msTooHigh = DelayDivision.msAt(index: 100, bpm: 120)
        #expect(msNegative > 0)
        #expect(msTooHigh > 0)
        #expect(msTooHigh > msNegative)
    }
}
