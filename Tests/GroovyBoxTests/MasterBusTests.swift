import Testing
import Foundation
import GroovyDSP
@testable import GroovyBox

@Suite("Master Bus Tests")
struct MasterBusTests {

    @Test("Empty chain is passthrough")
    func emptyChainPassthrough() {
        let chain = MasterBusChain()
        var left: [Float] = [0.5, -0.3, 0.8]
        var right: [Float] = [0.2, -0.6, 0.4]
        let origL = left
        let origR = right
        chain.process(left: &left, right: &right, frameCount: 3, sampleRate: 44100)
        for i in 0..<3 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    @Test("Bypassed effect is skipped")
    func bypassedEffectSkipped() {
        // A test double has no C++ stage (a NONE passthrough): reference
        // mode runs the Swift effect (FX to C++ item 4, ruling 6).
        let chain = MasterBusChain()
        chain.referenceMode = true
        let effect = TestGainEffect(gain: 0.5)
        effect.bypass = true
        chain.effects = [effect]
        var left: [Float] = [1.0, 1.0]
        var right: [Float] = [1.0, 1.0]
        chain.process(left: &left, right: &right, frameCount: 2, sampleRate: 44100)
        #expect(left[0] == 1.0, "Bypassed effect should not modify signal")
        // Control: un-bypassed, the Swift effect runs.
        chain.edit { $0.setBypass(false, at: 0, resetOnEnable: false) }
        chain.process(left: &left, right: &right, frameCount: 2, sampleRate: 44100)
        #expect(left[0] == 0.5, "the reference chain runs the test double")
    }

    @Test("Compressor at ratio 1:1 is passthrough")
    func compressorUnityRatio() {
        let comp = BusCompressor()
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "comp_threshold": 0, "comp_ratio": 1, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        comp.updateParams(params)
        comp.process(left: &left, right: &right, frameCount: 1024,
                     sampleRate: 44100)
        for i in 512..<1024 {
            #expect(abs(left[i] - 0.5) < 0.01, "Ratio 1:1 should be near passthrough")
        }
    }

    @Test("Compressor reduces gain above threshold")
    func compressorReducesGain() {
        let comp = BusCompressor()
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right: [Float] = Array(repeating: 0.9, count: 4096)
        let params: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        comp.updateParams(params)
        comp.process(left: &left, right: &right, frameCount: 4096,
                     sampleRate: 44100)
        let tail = left[3000..<4096]
        let peak = tail.max() ?? 0
        #expect(peak < 0.7, "Compressor should reduce signal above threshold")
        #expect(peak > 0.1, "Signal should not be silent")
    }

    @Test("Higher ratio produces more gain reduction")
    func compressorRatioEffect() {
        let params4: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        let params20: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 20, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        let comp4 = BusCompressor()
        var l4: [Float] = Array(repeating: 0.9, count: 4096)
        var r4: [Float] = Array(repeating: 0.9, count: 4096)
        comp4.updateParams(params4)
        comp4.process(left: &l4, right: &r4, frameCount: 4096,
                      sampleRate: 44100)

        let comp20 = BusCompressor()
        var l20: [Float] = Array(repeating: 0.9, count: 4096)
        var r20: [Float] = Array(repeating: 0.9, count: 4096)
        comp20.updateParams(params20)
        comp20.process(left: &l20, right: &r20, frameCount: 4096,
                       sampleRate: 44100)

        let peak4 = l4[3000..<4096].max() ?? 0
        let peak20 = l20[3000..<4096].max() ?? 0
        #expect(peak20 < peak4, "Higher ratio should produce more reduction")
    }

    @Test("Parallel mix blends dry and compressed")
    func compressorParallelMix() {
        let paramsFull: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 20, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 1.0
        ]
        let paramsHalf: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 20, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 0, "comp_mix": 0.5
        ]
        let compFull = BusCompressor()
        var lFull: [Float] = Array(repeating: 0.9, count: 4096)
        var rFull: [Float] = Array(repeating: 0.9, count: 4096)
        compFull.updateParams(paramsFull)
        compFull.process(left: &lFull, right: &rFull, frameCount: 4096,
                         sampleRate: 44100)

        let compHalf = BusCompressor()
        var lHalf: [Float] = Array(repeating: 0.9, count: 4096)
        var rHalf: [Float] = Array(repeating: 0.9, count: 4096)
        compHalf.updateParams(paramsHalf)
        compHalf.process(left: &lHalf, right: &rHalf, frameCount: 4096,
                         sampleRate: 44100)

        let peakFull = lFull[3000..<4096].max() ?? 0
        let peakHalf = lHalf[3000..<4096].max() ?? 0
        #expect(peakHalf > peakFull, "Mix 0.5 should be louder than full compression")
    }

    @Test("Makeup gain compensates for reduction")
    func compressorMakeupGain() {
        let comp = BusCompressor()
        var left: [Float] = Array(repeating: 0.9, count: 4096)
        var right: [Float] = Array(repeating: 0.9, count: 4096)
        let params: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 12, "comp_mix": 1.0
        ]
        comp.updateParams(params)
        comp.process(left: &left, right: &right, frameCount: 4096,
                     sampleRate: 44100)
        let peak = left[3000..<4096].max() ?? 0
        #expect(peak > 0.5, "Makeup gain should boost compressed signal")
    }

    @Test("Limiter clamps peaks at ceiling")
    func limiterClampsPeaks() {
        let lim = BusLimiter()
        var left: [Float] = Array(repeating: 0.95, count: 4096)
        var right: [Float] = Array(repeating: 0.95, count: 4096)
        let params: [String: Double] = ["lim_ceiling": -1]
        lim.updateParams(params)
        lim.process(left: &left, right: &right, frameCount: 4096,
                    sampleRate: 44100)
        let peak = left[1000..<4096].max() ?? 0
        let ceilingLinear = pow(Float(10), Float(-1.0) / 20)
        #expect(peak <= ceilingLinear + 0.02,
                "Peak \(peak) should be near ceiling \(ceilingLinear)")
    }

    @Test("Limiter is transparent below ceiling")
    func limiterTransparentBelowCeiling() {
        let lim = BusLimiter()
        var left: [Float] = Array(repeating: 0.3, count: 1024)
        var right: [Float] = Array(repeating: 0.3, count: 1024)
        let params: [String: Double] = ["lim_ceiling": -0.3]
        lim.updateParams(params)
        lim.process(left: &left, right: &right, frameCount: 1024,
                    sampleRate: 44100)
        for i in 512..<1024 {
            #expect(abs(left[i] - 0.3) < 0.01,
                    "Below ceiling, signal should be unchanged")
        }
    }

    @Test("Full chain: compressor + limiter produces bounded output")
    func fullChainBounded() {
        let chain = MasterBusChain()
        chain.effects = [BusCompressor(), BusLimiter()]
        chain.updateParams([
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 0.1,
            "comp_release": 100, "comp_makeup": 6, "comp_mix": 1.0,
            "lim_ceiling": -0.3
        ])
        var left: [Float] = Array(repeating: 0.95, count: 8192)
        var right: [Float] = Array(repeating: 0.95, count: 8192)
        chain.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)

        // Check steady-state (skip first 2048 frames for envelope followers to settle)
        let tail = left[2048...]
        let peak = tail.max() ?? 0
        let ceilingLinear = pow(Float(10), Float(-0.3) / 20)
        #expect(peak <= ceilingLinear + 0.05,
                "Chain output should be bounded by limiter ceiling")
        #expect(peak > 0.1, "Signal should not be silent")
        let hasNaN = left.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Chain should not produce NaN/Inf")
    }

    @Test("Chain bypass produces passthrough")
    func chainBypassPassthrough() {
        let chain = MasterBusChain()
        let comp = BusCompressor()
        comp.bypass = true
        let lim = BusLimiter()
        lim.bypass = true
        chain.effects = [comp, lim]
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        let origR = right
        chain.process(left: &left, right: &right, frameCount: 4, sampleRate: 44100)
        for i in 0..<4 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    @Test("No NaN or Inf at extreme settings")
    func limiterNoNaN() {
        let lim = BusLimiter()
        var left: [Float] = [0, 1, -1, 0.0001, -0.0001, 10, -10]
        var right = left
        let params: [String: Double] = ["lim_ceiling": -3]
        lim.updateParams(params)
        lim.process(left: &left, right: &right, frameCount: left.count,
                    sampleRate: 44100)
        let hasNaN = left.contains { $0.isNaN || $0.isInfinite }
        #expect(!hasNaN, "Limiter should not produce NaN/Inf")
    }
    @Test("TapeMachine produces output at defaults")
    func tapeMachineDefaults() {
        let tape = TapeMachine(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
            "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
            "tape_noise": 0.004, "tape_mix": 0.85, "tape_speed": 1
        ]
        tape.updateParams(params)
        tape.process(left: &left, right: &right, frameCount: 4096,
                     sampleRate: 44100)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01, "Output should be non-silent")
        #expect(peak < 10, "Output should be bounded")
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    @Test("TapeMachine bypass is passthrough")
    func tapeMachineBypass() {
        let tape = TapeMachine(sampleRate: 44100)
        tape.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        let origR = right
        tape.process(left: &left, right: &right, frameCount: 4,
                     sampleRate: 44100)
        for i in 0..<4 {
            #expect(left[i] == origL[i])
            #expect(right[i] == origR[i])
        }
    }

    // The dry path is delayed to sit on the wet read (255 samples at the
    // nominal 256-sample read offset), so MIX blends two aligned copies.
    @Test("TapeMachine mix=0 is the dry signal, 255 samples late")
    func tapeMachineDryMix() {
        let tape = TapeMachine(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 1024)
        var right: [Float] = Array(repeating: 0.5, count: 1024)
        let params: [String: Double] = [
            "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
            "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
            "tape_noise": 0.0, "tape_mix": 0.0, "tape_speed": 1
        ]
        tape.updateParams(params)
        tape.process(left: &left, right: &right, frameCount: 1024,
                     sampleRate: 44100)
        for i in 0..<255 {
            #expect(left[i] == 0, "Mix 0: dry not yet arrived at \(i)")
        }
        for i in 255..<1024 {
            #expect(abs(left[i] - 0.5) < 0.001, "Mix 0 should be the delayed dry signal at \(i)")
        }
    }

    // MIX 0.5 must not comb: one aligned peak, nothing before it, no second copy.
    @Test("TapeMachine at MIX 0.5 gives one aligned impulse peak")
    func tapeHalfMixSinglePeak() {
        func render(mix: Double) -> [Float] {
            let tape = TapeMachine(sampleRate: 44100)
            var params = tape.defaultParams
            params["tape_flutter"] = 0
            params["tape_wow"] = 0
            params["tape_noise"] = 0
            params["tape_mix"] = mix
            tape.updateParams(params)
            tape.bypass = false
            let n = 4096
            var left = [Float](repeating: 0, count: n)
            var right = [Float](repeating: 0, count: n)
            left[100] = 0.5
            right[100] = 0.5
            tape.process(left: &left, right: &right, frameCount: n, sampleRate: 44100)
            return left
        }
        func argmax(_ x: [Float]) -> Int { x.indices.max { abs(x[$0]) < abs(x[$1]) }! }
        // The dry (MIX 0) and the wet (MIX 1) copies each peak at 355 on
        // their own: a shift of either copy would comb at MIX 0.5.
        let dry = render(mix: 0), wet = render(mix: 1)
        #expect(abs(argmax(dry) - 355) <= 1, "dry peak at \(argmax(dry))")
        let pw = argmax(wet)
        #expect(abs(pw - 355) <= 1, "wet peak at \(pw)")
        // The wet ring: the last sample above 5 % of the wet peak.
        let wetPeak = abs(wet[pw])
        let ringEnd = wet.indices.last { abs(wet[$0]) >= 0.05 * wetPeak } ?? pw
        let ring = max(4, ringEnd - pw)

        let left = render(mix: 0.5)
        let p = argmax(left)
        #expect(abs(p - 355) <= 3, "peak at \(p)")
        let early = left[0..<340].map(abs).max()!
        #expect(early < 1e-3 * abs(left[p]), "before the peak: \(early) vs \(abs(left[p]))")
        // Nothing outside the aligned peak and the wet ring: no second copy.
        let outside = left.indices.filter { $0 < p - 4 || $0 > p + ring }.map { abs(left[$0]) }.max() ?? 0
        #expect(outside < 0.05 * abs(left[p]), "second copy: \(outside) vs \(abs(left[p])), ring \(ring)")
    }

    // Re-enabling TAPE must not replay dry audio from before the bypass.
    @Test("TapeMachine reset clears the dry delay line")
    func resetClearsDryLine() {
        let tape = TapeMachine(sampleRate: 44100)
        var params = tape.defaultParams
        params["tape_mix"] = 0
        tape.updateParams(params)
        var left = [Float](repeating: 0.8, count: 1024)
        var right = [Float](repeating: 0.8, count: 1024)
        tape.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100)
        tape.reset()
        left = [Float](repeating: 0, count: 1024)
        right = [Float](repeating: 0, count: 1024)
        tape.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100)
        for i in 0..<1024 {
            #expect(left[i] == 0 && right[i] == 0, "stale dry at \(i): \(left[i]), \(right[i])")
        }
    }

    @Test("TapeMachine no NaN at extreme settings")
    func tapeMachineNoNaN() {
        let tape = TapeMachine(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "tape_drive": 4.0, "tape_sat_a": 0.1, "tape_sat_k": 5.0,
            "tape_head_bump": 8.0, "tape_wow": 0.02, "tape_flutter": 0.01,
            "tape_noise": 0.05, "tape_mix": 1.0, "tape_speed": 2
        ]
        tape.updateParams(params)
        tape.process(left: &left, right: &right, frameCount: left.count,
                     sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite }, "No NaN/Inf")
    }

    @Test("TransformerSaturation produces output")
    func transformerDefaults() {
        let xform = TransformerSaturation(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "xform_drive": 1.8, "xform_sat": 0.4, "xform_hp": 30,
            "xform_resonance": 0.05, "xform_harmonic": 0.3,
            "xform_flux_leak": 0.001, "xform_mix": 0.7, "xform_core": 0
        ]
        xform.updateParams(params)
        xform.process(left: &left, right: &right, frameCount: 4096,
                      sampleRate: 44100)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("TransformerSaturation bypass is passthrough")
    func transformerBypass() {
        let xform = TransformerSaturation(sampleRate: 44100)
        xform.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        xform.process(left: &left, right: &right, frameCount: 4,
                      sampleRate: 44100)
        for i in 0..<4 { #expect(left[i] == origL[i]) }
    }

    @Test("TransformerSaturation no NaN at extreme settings")
    func transformerNoNaN() {
        let xform = TransformerSaturation(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "xform_drive": 4.0, "xform_sat": 1.0, "xform_hp": 120,
            "xform_resonance": 0.3, "xform_harmonic": 1.0,
            "xform_flux_leak": 0.05, "xform_mix": 1.0, "xform_core": 3
        ]
        xform.updateParams(params)
        xform.process(left: &left, right: &right, frameCount: left.count,
                      sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("ValveAmplifier produces output")
    func valveDefaults() {
        let valve = ValveAmplifier(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 0.3,
            "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0,
            "valve_out_gain": 0.7, "valve_mix": 0.6, "valve_tube": 0
        ]
        valve.updateParams(params)
        valve.process(left: &left, right: &right, frameCount: 4096,
                      sampleRate: 44100)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("ValveAmplifier bypass is passthrough")
    func valveBypass() {
        let valve = ValveAmplifier(sampleRate: 44100)
        valve.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        valve.process(left: &left, right: &right, frameCount: 4,
                      sampleRate: 44100)
        for i in 0..<4 { #expect(left[i] == origL[i]) }
    }

    @Test("ValveAmplifier plate sag reduces sustained gain")
    func valveSagReduces() {
        let valve = ValveAmplifier(sampleRate: 44100)
        var left = [Float](repeating: 0.9, count: 8192)
        var right = left
        let params: [String: Double] = [
            "valve_drive": 2.0, "valve_bias": 0.5, "valve_sag_amt": 1.0,
            "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0,
            "valve_out_gain": 1.0, "valve_mix": 1.0, "valve_tube": 0
        ]
        valve.updateParams(params)
        valve.process(left: &left, right: &right, frameCount: 8192,
                      sampleRate: 44100)
        let head = left[100..<200].map { abs($0) }.max() ?? 0
        let tail = left[7000..<7100].map { abs($0) }.max() ?? 0
        #expect(tail < head * 1.1, "Sag should prevent tail from being louder than head")
    }

    @Test("ValveAmplifier no NaN at extreme settings")
    func valveNoNaN() {
        let valve = ValveAmplifier(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "valve_drive": 6.0, "valve_bias": 0.3, "valve_sag_amt": 1.0,
            "valve_sag_atk": 1, "valve_sag_rel": 50, "valve_even": 1.0,
            "valve_out_gain": 2.0, "valve_mix": 1.0, "valve_tube": 4
        ]
        valve.updateParams(params)
        valve.process(left: &left, right: &right, frameCount: left.count,
                      sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("ConsoleBus produces output")
    func consoleBusDefaults() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        var left: [Float] = Array(repeating: 0.5, count: 4096)
        var right: [Float] = Array(repeating: 0.5, count: 4096)
        let params: [String: Double] = [
            "bus_slew": 0.97, "bus_channels": 32, "bus_drive": 1.06,
            "bus_asym": 0.08, "bus_density": 0.005,
            "bus_air_freq": 14000, "bus_air_gain": 1.5, "bus_mix": 1.0
        ]
        bus.updateParams(params)
        bus.process(left: &left, right: &right, frameCount: 4096,
                    sampleRate: 44100)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak > 0.01)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("ConsoleBus bypass is passthrough")
    func consoleBusBypass() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        bus.bypass = true
        var left: [Float] = [0.5, -0.3, 0.8, -0.9]
        var right: [Float] = [0.2, -0.6, 0.4, -0.1]
        let origL = left
        bus.process(left: &left, right: &right, frameCount: 4,
                    sampleRate: 44100)
        for i in 0..<4 { #expect(left[i] == origL[i]) }
    }

    @Test("ConsoleBus slew limiter caps sample deltas")
    func consoleBusSlew() {
        // Strengthened per the Task 5 console rebuild (2026-06-11 plan):
        // the old test passed bus_slew 0.5, which updateParams clamps to
        // 0.85, and asserted a vacuous maxDelta < 1.0 (the unprocessed
        // step is exactly 1.0, so even a no-op nearly passed). Use the
        // in-range knob minimum 0.85 explicitly and assert the calibrated
        // bound: maxDelta = 0.009/(1 - 0.85) = 0.06 FS/sample at 32
        // channels; the downstream saturator and guard only ever reduce
        // deltas further.
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        var left: [Float] = [0, 0, 0, 1, 1, 1, -1, -1]
        var right = left
        let params: [String: Double] = [
            "bus_slew": 0.85, "bus_channels": 32, "bus_drive": 1.0,
            "bus_asym": 0.0, "bus_density": 0.0,
            "bus_air_freq": 14000, "bus_air_gain": 0.0, "bus_mix": 1.0
        ]
        bus.updateParams(params)
        bus.process(left: &left, right: &right, frameCount: 8,
                    sampleRate: 44100)
        var maxDelta: Float = 0
        for i in 1..<8 {
            maxDelta = max(maxDelta, abs(left[i] - left[i-1]))
        }
        // 0.061, not 0.060: the output DC blocker is a first-order highpass
        // whose gain at Nyquist is 2/(1+R) ~ 1.0004, so a slew-bounded step
        // lands a hair above the 0.06 asymptote (measured 0.06002).
        #expect(maxDelta <= 0.061, "Slew at knob minimum must round a unit step to <= ~0.06 FS/sample (got \(maxDelta))")
        #expect(maxDelta > 0.01, "Output must still move toward the step (got \(maxDelta))")
    }

    @Test("ConsoleBus no NaN at extreme settings")
    func consoleBusNoNaN() {
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        var left: [Float] = [0, 1, -1, 10, -10, 0.0001]
        var right = left
        let params: [String: Double] = [
            "bus_slew": 0.85, "bus_channels": 64, "bus_drive": 1.3,
            "bus_asym": 0.3, "bus_density": 0.02,
            "bus_air_freq": 20000, "bus_air_gain": 6, "bus_mix": 1.0
        ]
        bus.updateParams(params)
        bus.process(left: &left, right: &right, frameCount: left.count,
                    sampleRate: 44100)
        #expect(!left.contains { $0.isNaN || $0.isInfinite })
    }

    @Test("Tape enable/bypass is roughly level-neutral at default params")
    func tapeLevelNeutral() {
        let sr = 44100
        let n = sr  // 1 second
        // Band-limited noise-ish burst: sum of a few sines + noise,
        // peak ~0.5, similar energy distribution to program material.
        var bypassL = [Float](repeating: 0, count: n)
        var bypassR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            let s = 0.3 * sin(2 * .pi * 220 * t)
                  + 0.2 * sin(2 * .pi * 880 * t)
                  + 0.15 * sin(2 * .pi * 3000 * t)
            bypassL[i] = s
            bypassR[i] = s
        }
        var tapeL = bypassL
        var tapeR = bypassR

        let tape = TapeMachine(sampleRate: sr)
        tape.updateParams(tape.defaultParams)
        tape.process(left: &tapeL, right: &tapeR, frameCount: n, sampleRate: sr)

        func rms(_ arr: [Float]) -> Float {
            var s: Float = 0
            for v in arr { s += v * v }
            return (s / Float(arr.count)).squareRoot()
        }
        let bypassRms = rms(bypassL)
        let tapeRms = rms(tapeL)
        let db = 20 * log10(tapeRms / bypassRms)
        // This multi-tone sine reads mildly HOT (+1.06 dB at makeup 1.70),
        // and that is correct. Tape is a LEVEL-DEPENDENT saturator: the makeup
        // gain (1.70) is calibrated for typical drum-PROGRAM level (see
        // tapeLevelNeutralProgram and the makeup comment in TapeMachine.swift),
        // where a solo kick loses ~4-5 dB and broadband program sits near or
        // slightly above bypass. This quiet, low-crest multi-tone sine sits in
        // the saturator's quieter/more-linear region, so the program-calibrated
        // makeup over-compensates it slightly -- it reads mildly hot. That is
        // the expected behaviour of a makeup tuned for program level on a
        // level-dependent saturator, NOT a regression.
        // History: at the prior linear-region-calibrated makeup (1.735) this
        // fixture read -0.04 dB; the rejected 2.0 pushed it to +1.28 dB
        // (overcook). At the old 1.85 (dry unaligned) it read +0.56 dB -- mildly hot,
        // not aggressively so. Measured 2026-06-17 with an ad-hoc probe.
        // A2 (2026-11-03): the dry path is now aligned with the wet, so dry and
        // wet sum in phase instead of combing; the makeup dropped to 1.70 and
        // this fixture reads +1.06 dB. The band is unchanged.
        #expect(db > 0.0 && db < 1.5,
                "low-level multi-tone sine should read mildly hot (program-calibrated makeup 1.70): got \(db) dB (tape=\(tapeRms), bypass=\(bypassRms))")
    }

    @Test("Tape makeup is calibrated for drum-program level (kick + broadband)")
    func tapeLevelNeutralProgram() {
        // PRIMARY neutrality pin for the tape stage. Tape is a level-DEPENDENT
        // saturator (J-A hysteresis + Langevin), so it cannot be neutral at all
        // levels: the makeup (1.70) is calibrated for typical drum-PROGRAM level.
        //
        // Two fixture families exercise the two ends of program material:
        //   - solo KICK (loud, low-frequency, tonal body): the level LOSER --
        //     the J-A magnetization update scales with per-sample dH and crushes
        //     sustained LF. Full compensation needs makeup ~3.6-3.9, far above
        //     the clip ceiling, so the residual is CLIP-LIMITED to ~-4.3 to -4.8 dB
        //     at makeup 1.70 (-5.8 to -6.4 dB at the old 1.85 before A2). Pinned to that documented band, not +-1.5.
        //   - BROADBAND drum (noise+tone bursts): transient/wideband material
        //     is NOT lost; it reads about neutral to mildly hot (-0.2..+2.2 dB) --
        //     louder/slower broadband is closer to neutral, quieter/faster-decay
        //     broadband is hotter because it spends more energy in the
        //     saturator's quieter region where the program-level makeup
        //     over-compensates (same level-dependence that makes the sine hot).
        //     Pinned to a (-0.5, 3.0) band documenting about neutral to mildly hot.
        //
        // Historical basis 2026-06-17 (ad-hoc probe, tape_noise=0, makeup 1.85, before A2):
        //   kick p0.8 -5.79 dB, peak 0.557
        //   kick p0.7 -6.39 dB, peak 0.478
        //   broadband p0.75 +1.47 dB, peak 0.645
        //   broadband p0.7  +0.64 dB, peak 0.518
        //   broadband p0.6  +2.16 dB, peak 0.484
        //   all program fixture wet-only peaks < 0.82 -- +-0.98 clamp dormant.
        // The rejected makeup 2.0 had broadband fixture peaks near 0.98 and
        // fired the safety clamp on dense program; 1.70 keeps all individual
        // program fixtures clip-clean. See the makeup comment in TapeMachine.swift.
        //
        // A2 (2026-11-03): the figures above were measured with the dry path
        // 255 samples ahead of the wet, so at MIX 0.85 dry and wet combed.
        // With the dry aligned they sum in phase instead, about +1.2 dB louder.
        // The makeup dropped to 1.70, between the two limits (kick p0.8 under
        // -4.5 dB needs <= ~1.66, broadband p0.7 over 0 dB needs >= ~1.745,
        // so no single makeup fits the old bands). The bands moved by the
        // smallest amount that fits: kick upper limit -4.5 -> -4.0 dB,
        // broadband lower limit 0.0 -> -0.5 dB. Measured at 1.70:
        //   kick p0.8 -4.33 dB, peak 0.651
        //   kick p0.7 -4.81 dB, peak 0.542
        //   broadband p0.75 +1.57 dB, peak 0.681
        //   broadband p0.7  -0.21 dB, peak 0.473
        //   broadband p0.6  +2.19 dB, peak 0.525
        let sr = 44100
        let n = sr  // 1 second

        func rms(_ arr: [Float]) -> Float {
            var s: Float = 0
            for v in arr { s += v * v }
            return (s / Float(arr.count)).squareRoot()
        }
        func peak(_ a: [Float]) -> Float { a.map { abs($0) }.max() ?? 0 }

        // Solo kick: pitch-dropping low sine + click, 4-on-the-floor.
        func kick(peak pk: Float, hits: Int) -> [Float] {
            var src = [Float](repeating: 0, count: n)
            let period = n / hits
            for h in 0..<hits {
                let start = h * period
                let dur = sr / 4
                for j in 0..<dur {
                    let idx = start + j; if idx >= n { break }
                    let tt = Float(j) / Float(sr)
                    let f = 110 * expf(-tt * 35) + 45      // 110 -> 45 Hz drop
                    let ampEnv = expf(-tt * 18)
                    let click = expf(-tt * 900) * 0.5
                    src[idx] = pk * (ampEnv * sinf(2 * .pi * f * tt) + click)
                }
            }
            return src
        }
        // Broadband drum: short decaying noise+tone bursts.
        func drums(peak pk: Float, decay: Float, hits: Int, tone: Float) -> [Float] {
            var src = [Float](repeating: 0, count: n)
            var rng: UInt32 = 0xC0FFEE11
            let period = n / hits
            let body = sr / 20            // ~50 ms decaying body
            for h in 0..<hits {
                let start = h * period
                for j in 0..<body {
                    let idx = start + j; if idx >= n { break }
                    rng = rng &* 1664525 &+ 1013904223
                    let white = Float(rng >> 8) / Float(1 << 24) * 2 - 1
                    let env = expf(-Float(j) / Float(sr) * decay)
                    let t = Float(idx) / Float(sr)
                    src[idx] = pk * env * (0.6 * white + 0.4 * sinf(2 * .pi * tone * t))
                }
            }
            return src
        }

        func render(_ src: [Float]) -> [Float] {
            var l = src; var r = src
            let tape = TapeMachine(sampleRate: sr)
            var p = tape.defaultParams
            p["tape_noise"] = 0  // exclude noise from the RMS measurement
            tape.updateParams(p)
            tape.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }

        // -- Kick: clip-limited residual at makeup 1.70. Pinned to the achievable
        //    band (-7.0 .. -4.0 dB), NOT neutral, because full compensation needs
        //    makeup ~3.6 which would clip program material. Measured: p0.8 -4.33 dB,
        //    p0.7 -4.81 dB -- both inside (-7.0, -4.0).
        let kicks: [(String, [Float])] = [
            ("kick p0.8 4hit", kick(peak: 0.8, hits: 4)),
            ("kick p0.7 4hit", kick(peak: 0.7, hits: 4)),
        ]
        for (label, src) in kicks {
            let out = render(src)
            let db = 20 * log10(rms(out) / rms(src))
            #expect(db > -7.0 && db < -4.0,
                    "kick [\(label)] clip-limited residual should sit in (-7.0, -4.0) dB at makeup 1.70: got \(db) dB")
            #expect(peak(out) < 0.95,
                    "kick [\(label)] output peak must stay clip-clean: got \(peak(out))")
        }

        // -- Broadband: about neutral to mildly hot at makeup 1.70 -- band (-0.5, 3.0).
        //    Measured: p0.75 +1.57 dB, p0.7 -0.21 dB, p0.6 +2.19 dB.
        //    Quieter/faster-decay material reads hotter (level-dependent saturator
        //    with a program-level makeup); the band is NOT symmetric.
        //    A symmetric +-3.0 band would hide this one-sided behaviour.
        //    All output peaks < 0.70 -- +-0.98 clamp is dormant.
        let broadband: [(String, [Float])] = [
            ("bb p0.75 d50 8", drums(peak: 0.75, decay: 50, hits: 8,  tone: 90)),
            ("bb p0.7 d40 4",  drums(peak: 0.7,  decay: 40, hits: 4,  tone: 60)),
            ("bb p0.6 d80 16", drums(peak: 0.6,  decay: 80, hits: 16, tone: 120)),
        ]
        for (label, src) in broadband {
            let out = render(src)
            let db = 20 * log10(rms(out) / rms(src))
            #expect(db > -0.5 && db < 3.0,
                    "broadband program [\(label)] should sit in (-0.5, 3.0) dB at makeup 1.70: got \(db) dB")
            #expect(peak(out) < 0.95,
                    "broadband [\(label)] output peak must stay clip-clean: got \(peak(out))")
        }
    }

    @Test("Tape drive knob produces audibly different output")
    func tapeKnobAudible() {
        let sr = 44100
        let n = sr / 2  // 0.5 s
        // Fixed deterministic input -- sine at 440 Hz, peak 0.3.
        var srcL = [Float](repeating: 0, count: n)
        var srcR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            let s = 0.3 * sin(2 * .pi * 440 * t)
            srcL[i] = s; srcR[i] = s
        }

        func renderAt(drive: Double) -> [Float] {
            let tape = TapeMachine(sampleRate: sr)
            var params = tape.defaultParams
            params["tape_drive"] = drive
            tape.updateParams(params)
            var l = srcL
            var r = srcR
            tape.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let low = renderAt(drive: 0.5)
        let high = renderAt(drive: 4.0)

        // RMS of the difference between the two outputs.
        var sumSq: Float = 0
        for i in 0..<n {
            let d = high[i] - low[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(n)).squareRoot()
        #expect(diffRms > 0.05,
                "drive sweep should produce audibly different output: diff RMS = \(diffRms)")
    }

    @Test("Tape impulse does not produce a transient spike")
    func tapeNoTransientSpike() {
        let sr = 44100
        let n = 4410  // 100 ms
        var left = [Float](repeating: 0, count: n)
        var right = [Float](repeating: 0, count: n)
        left[0] = 1.0
        right[0] = 1.0

        let tape = TapeMachine(sampleRate: sr)
        tape.updateParams(tape.defaultParams)
        tape.process(left: &left, right: &right, frameCount: n, sampleRate: sr)

        // With the J-A clamp in place, no output sample should exceed 1.5.
        // (The safety clamp in the DSP chain limits to 0.98, but we allow
        // some headroom for transient behaviour outside the clamp path.)
        let peak = left.map { abs($0) }.max() ?? 0
        #expect(peak <= 1.5,
                "impulse response peak \(peak) exceeds 1.5 -- transient blow-up")
        for (i, v) in left.enumerated() {
            #expect(v.isFinite, "non-finite sample at index \(i)")
        }
    }

    @Test("Valve BIAS knob produces audibly different output")
    func valveBiasAudible() {
        let sr = 44100
        let n = sr / 2  // 0.5 s
        // Deterministic 440 Hz sine, peak 0.3.
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            srcL[i] = 0.3 * sin(2 * .pi * 440 * t)
        }
        func renderAt(bias: Double) -> [Float] {
            let v = ValveAmplifier(sampleRate: sr)
            var params = v.defaultParams
            params["valve_bias"] = bias
            v.updateParams(params)
            var l = srcL
            var r = srcL
            v.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let low = renderAt(bias: 0.3)
        let high = renderAt(bias: 0.8)
        var sumSq: Float = 0
        for i in 0..<n {
            let d = high[i] - low[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(n)).squareRoot()
        // Threshold history: the original 0.01 pin was calibrated against a
        // curve whose BIAS knob also swung the output LEVEL (up to +-9 dB --
        // an audit bug). The Task 3 rebuild (2026-06-11 master-bus fixes
        // plan) normalizes small-signal gain at every bias, so the diff is
        // now pure harmonic character: measured diffRms 0.0078 between bias
        // 0.3 (THD 4.7%) and 0.8 (THD 0.8%), i.e. -28.6 dB relative to the
        // 0.21 RMS signal -- clearly audible. Pin lowered to 0.005.
        #expect(diffRms > 0.005,
                "BIAS sweep should produce audibly different output: diffRms = \(diffRms)")
    }

    @Test("Valve SAG knob produces at least 2.5 dB of gain reduction at max")
    func valveSagAudible() {
        let sr = 44100
        let n = sr / 2
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            srcL[i] = 0.3 * sin(2 * .pi * 440 * t)
        }
        func renderRMS(sag: Double) -> Float {
            let v = ValveAmplifier(sampleRate: sr)
            var params = v.defaultParams
            params["valve_sag_amt"] = sag
            v.updateParams(params)
            var l = srcL
            var r = srcL
            v.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            var sumSq: Float = 0
            for x in l { sumSq += x * x }
            return (sumSq / Float(n)).squareRoot()
        }
        let noSag = renderRMS(sag: 0.0)
        let maxSag = renderRMS(sag: 1.0)
        let dbDelta = 20 * log10(noSag / maxSag)
        // Unfixed: ~1.9 dB. Fixed: ~4.9 dB at sagL=0.25. Require >=2.5 dB.
        #expect(dbDelta >= 2.5,
                "SAG at max should reduce level by at least 2.5 dB: got \(dbDelta) dB (noSag=\(noSag), maxSag=\(maxSag))")
    }

    @Test("Valve EVEN knob produces audibly different output")
    func valveEvenAudible() {
        let sr = 44100
        let n = sr / 2
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            srcL[i] = 0.3 * sin(2 * .pi * 440 * t)
        }
        func renderAt(even: Double) -> [Float] {
            let v = ValveAmplifier(sampleRate: sr)
            var params = v.defaultParams
            params["valve_even"] = even
            v.updateParams(params)
            var l = srcL
            var r = srcL
            v.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        let off = renderAt(even: 0.0)
        let on = renderAt(even: 1.0)
        var sumSq: Float = 0
        for i in 0..<n {
            let d = on[i] - off[i]
            sumSq += d * d
        }
        let diffRms = (sumSq / Float(n)).squareRoot()
        // Unfixed: ~0.003. Fixed: ~0.015-0.02. Require >= 0.008.
        #expect(diffRms > 0.008,
                "EVEN at max should produce audibly different output: diffRms = \(diffRms)")
    }

    @Test("xform CORE selects audibly distinct presets")
    func xformCoreSelectsPreset() {
        let sr = 44100
        let n = sr / 2  // 0.5 s
        var srcL = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let t = Float(i) / Float(sr)
            // Include some low content so bass-first saturation engages.
            srcL[i] = 0.4 * sin(2 * .pi * 60 * t) + 0.2 * sin(2 * .pi * 440 * t)
        }
        func renderAt(core: Double) -> [Float] {
            let x = TransformerSaturation(sampleRate: sr)
            var params = x.defaultParams
            params["xform_core"] = core
            params["xform_drive"] = 2.5  // push it a little so preset coloration surfaces
            // HARM at 1: Custom (plan Task 4) shares Neve's satMul and
            // differs mainly via coreAsym (0.8 vs 1.0), which the HARM
            // knob scales -- max it so that signature surfaces.
            params["xform_harmonic"] = 1.0
            x.updateParams(params)
            var l = srcL
            var r = srcL
            x.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            return l
        }
        // 0=Neve, 1=API, 2=Vintage, 3=Custom (plan Task 4: Custom must be
        // real and distinct, not a Neve alias).
        let renders = (0...3).map { renderAt(core: Double($0)) }

        func rmsDiff(_ x: [Float], _ y: [Float]) -> Float {
            var s: Float = 0
            for i in 0..<x.count { let d = x[i] - y[i]; s += d * d }
            return (s / Float(x.count)).squareRoot()
        }
        // Before the fix, Neve/API/Vintage were identical (Custom still is
        // a Neve alias). After, every pair differs by satMul / resFreq /
        // coreAsym: measured pairwise rmsDiff 0.014-0.074, min pair is
        // Neve vs Custom at 0.0135.
        for a in 0..<3 {
            for b in (a + 1)...3 {
                let d = rmsDiff(renders[a], renders[b])
                #expect(d > 0.005, "Cores \(a) and \(b) too similar: rmsDiff \(d)")
            }
        }
    }

    @Test("xform stays finite at extreme params across all presets")
    func xformNoNaNAcrossPresets() {
        let sr = 44100
        let n = 4410
        for coreInt in 0...3 {
            let core = Double(coreInt)
            let x = TransformerSaturation(sampleRate: sr)
            var params = x.defaultParams
            params["xform_core"] = core
            params["xform_drive"] = 4.0
            params["xform_sat"] = 1.0
            params["xform_resonance"] = 0.3
            params["xform_harmonic"] = 1.0
            x.updateParams(params)
            var l = [Float](repeating: 0, count: n)
            var r = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let t = Float(i) / Float(sr)
                l[i] = 0.8 * sin(2 * .pi * 440 * t)
                r[i] = l[i]
            }
            x.process(left: &l, right: &r, frameCount: n, sampleRate: sr)
            for v in l { #expect(v.isFinite, "non-finite at core=\(core)") }
        }
    }

    @Test("Limiter gainReductionDb is zero when below ceiling")
    func limiterGainReductionZeroBelowCeiling() {
        let lim = BusLimiter()
        var left: [Float] = Array(repeating: 0.3, count: 1024)
        var right: [Float] = Array(repeating: 0.3, count: 1024)
        lim.updateParams(["lim_ceiling": -3.0])
        lim.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100)
        #expect(lim.gainReductionDb == 0,
                "Below-ceiling input should produce zero gain reduction, got \(lim.gainReductionDb)")
    }

    @Test("Limiter gainReductionDb is positive when reducing")
    func limiterGainReductionPositiveAboveCeiling() {
        let lim = BusLimiter()
        var left: [Float] = Array(repeating: 0.95, count: 8192)
        var right: [Float] = Array(repeating: 0.95, count: 8192)
        // Ceiling at -6 dB (linear ~0.501). Input 0.95 is well above.
        lim.updateParams(["lim_ceiling": -6.0])
        lim.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)
        // 0.95 input is roughly -0.45 dBFS; reduction should be ~5 to 6 dB.
        #expect(lim.gainReductionDb > 4,
                "Expected ~5-6 dB GR, got \(lim.gainReductionDb)")
        #expect(lim.gainReductionDb < 8,
                "Expected ~5-6 dB GR, got \(lim.gainReductionDb)")
    }

    @Test("Limiter gainReductionDb decays after transient")
    func limiterGainReductionRecoversAfterSilence() {
        let lim = BusLimiter()
        // First buffer: hot signal, reduction should occur
        var left: [Float] = Array(repeating: 0.95, count: 4096)
        var right: [Float] = Array(repeating: 0.95, count: 4096)
        lim.updateParams(["lim_ceiling": -6.0])
        lim.process(left: &left, right: &right, frameCount: 4096, sampleRate: 44100)
        let firstGR = lim.gainReductionDb
        #expect(firstGR > 0, "Hot signal should produce gain reduction")

        // Second buffer: silence. The envelope decays slowly (50ms time constant),
        // so reduction will initially still occur. As the silent buffer progresses,
        // the envelope drops below the threshold, and gain returns to 1.0, leaving
        // no new reduction samples to update peakGR. Verify that GR < firstGR.
        var quietL: [Float] = Array(repeating: 0, count: 4096)
        var quietR: [Float] = Array(repeating: 0, count: 4096)
        lim.process(left: &quietL, right: &quietR, frameCount: 4096, sampleRate: 44100)
        let secondGR = lim.gainReductionDb
        #expect(secondGR < firstGR,
                "GR should decay during silence: first=\(firstGR), second=\(secondGR)")
    }

    @Test("Limiter drive=0 leaves a quiet signal untouched")
    func limiterDriveZeroIsTransparent() {
        let lim = BusLimiter()
        var left: [Float] = Array(repeating: 0.3, count: 1024)
        var right: [Float] = Array(repeating: 0.3, count: 1024)
        lim.updateParams(["lim_ceiling": -3.0, "lim_drive": 0])
        lim.process(left: &left, right: &right, frameCount: 1024, sampleRate: 44100)
        #expect(lim.gainReductionDb == 0,
                "Drive=0 on a quiet signal should produce no GR")
        // Output should be unchanged.
        for i in 512..<1024 {
            #expect(abs(left[i] - 0.3) < 0.01,
                    "Drive=0 should leave below-ceiling signal unchanged at i=\(i)")
        }
    }

    @Test("Limiter drive engages reduction on previously-quiet input")
    func limiterDriveEngagesReduction() {
        let lim = BusLimiter()
        // 0.3 linear is roughly -10.5 dBFS. With ceiling -3 dB and no drive,
        // signal sits well below ceiling and limiter is asleep.
        var left: [Float] = Array(repeating: 0.3, count: 8192)
        var right: [Float] = Array(repeating: 0.3, count: 8192)
        // Drive +12 dB pushes 0.3 -> ~1.19 linear (~+1.5 dBFS), well above the -3 dB
        // ceiling. Limiter must now reduce.
        lim.updateParams(["lim_ceiling": -3.0, "lim_drive": 12])
        lim.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)
        #expect(lim.gainReductionDb > 1,
                "Drive=12 dB on -10.5 dBFS input should engage limiter, got \(lim.gainReductionDb)")
    }

    @Test("Limiter drive caps output near ceiling")
    func limiterDriveOutputStaysNearCeiling() {
        let lim = BusLimiter()
        var left: [Float] = Array(repeating: 0.5, count: 8192)
        var right: [Float] = Array(repeating: 0.5, count: 8192)
        lim.updateParams(["lim_ceiling": -6.0, "lim_drive": 12])
        lim.process(left: &left, right: &right, frameCount: 8192, sampleRate: 44100)
        // After envelope settles (skip first 2048 samples), peak should be near
        // the -6 dB ceiling regardless of how hard we drove.
        let ceilingLinear = pow(Float(10), Float(-6.0) / 20)
        let peak = left[2048..<8192].max() ?? 0
        #expect(peak <= ceilingLinear + 0.05,
                "Drive should not push output past ceiling: peak=\(peak), ceiling=\(ceilingLinear)")
    }

    // MARK: - Auto-release test

    @Test("Auto-release recovers GR faster than slow manual after a burst")
    func autoReleaseRecoversFasterThanSlowManual() {
        // BEFORE baseline: auto mode is bit-identical to manual-200ms
        // (both envelopes share attackCoeff; slow always >= fast so max()
        //  always returns the slow one -- dead code).
        // AFTER fix: slowEnvelope uses a slow attack (~30x fast) so that
        //  after a burst the fast and slow envelopes separate, making
        //  auto genuinely program-dependent.
        //
        // Signal design: hot burst (0.9) for 20 ms, then a QUIET tone at
        // 0.05 for 80 ms.  0.05 is below the -12 dBFS threshold so the
        // quiet signal itself doesn't drive new gain reduction, but it IS
        // non-zero so we can observe whether the GR from the burst has
        // released: auto releases fast -> quiet tone barely touched;
        // slow (600 ms) still suppressing -> quiet tone noticeably attenuated.
        // We compare the mean output level in the quiet tail.

        let sr = 44100
        let burstSamples = sr * 20 / 1000   // 20 ms burst
        let tailSamples  = sr * 80 / 1000   // 80 ms quiet tail
        let total = burstSamples + tailSamples
        let quietLevel: Float = 0.05        // -26 dBFS, below -12 threshold

        func makeSignal() -> [Float] {
            var s = [Float](repeating: 0, count: total)
            for i in 0..<burstSamples { s[i] = 0.9 }
            for i in burstSamples..<total {
                let t = Float(i) / Float(sr)
                s[i] = quietLevel * sin(2 * Float.pi * 440 * t)
            }
            return s
        }

        func renderWith(releaseMs: Double) -> [Float] {
            let comp = BusCompressor()
            comp.updateParams([
                "comp_threshold": -12, "comp_ratio": 8,
                "comp_attack": 3, "comp_release": releaseMs,
                "comp_makeup": 0, "comp_mix": 1.0
            ])
            var l = makeSignal()
            var r = makeSignal()
            comp.process(left: &l, right: &r, frameCount: total, sampleRate: sr)
            return l
        }

        // Auto-release (releaseMs < 1, fast 50 ms).
        let autoOut  = renderWith(releaseMs: 0)
        // Slow manual: 600 ms (still suppressing 80 ms after burst).
        let slowOut  = renderWith(releaseMs: 600)

        // Outputs should differ in the quiet tail.
        var maxDiff: Float = 0
        for i in burstSamples..<total {
            let d = abs(autoOut[i] - slowOut[i])
            if d > maxDiff { maxDiff = d }
        }
        #expect(maxDiff > 0.01,
                "Auto-release should differ from slow manual: maxDiff=\(maxDiff)")

        // Auto recovers faster -> mean absolute level in tail is HIGHER
        // (less GR) than slow manual.
        let autoMean = autoOut[burstSamples...].map { abs($0) }.reduce(0, +) / Float(tailSamples)
        let slowMean = slowOut[burstSamples...].map { abs($0) }.reduce(0, +) / Float(tailSamples)
        #expect(autoMean >= slowMean,
                "Auto release should recover faster: auto tail mean=\(autoMean) slow=\(slowMean)")
    }

    // MARK: - Long-buffer / export path test

    @Test("Long export buffer is fully processed by compressor")
    func longBufferFullyProcessed() {
        // Regression test for the export-path truncation bug:
        // the pre-allocated 8192-sample scratch capacity must not cause
        // samples beyond index 8191 to be skipped when frameCount > 8192.

        let sr = 44100
        let n = 30_000
        let params: [String: Double] = [
            "comp_threshold": -30, "comp_ratio": 8,
            "comp_attack": 3, "comp_release": 100,
            "comp_makeup": 0, "comp_mix": 0.5
        ]

        // Build a steady 0.5 sine of n samples.
        func makeSine() -> [Float] {
            var s = [Float](repeating: 0, count: n)
            for i in 0..<n {
                let t = Float(i) / Float(sr)
                s[i] = 0.5 * sin(2 * Float.pi * 440 * t)
            }
            return s
        }

        // (a) Single n-sample call.
        let comp1 = BusCompressor()
        comp1.updateParams(params)
        var l1 = makeSine()
        var r1 = makeSine()
        let rawL = makeSine()  // unprocessed reference
        comp1.process(left: &l1, right: &r1, frameCount: n, sampleRate: sr)

        // Last 1000 samples must differ from raw input -- compression + mix
        // were applied across the full buffer, not just the first 8192 frames.
        let tailStart = n - 1000
        var diffSumSq: Float = 0
        for i in tailStart..<n {
            let d = l1[i] - rawL[i]
            diffSumSq += d * d
        }
        let diffRms = (diffSumSq / 1000).squareRoot()
        #expect(diffRms > 1e-4,
                "Tail of single-call output must differ from raw (compression+mix applied): diffRms=\(diffRms)")

        // (b) 30 sequential 1000-sample calls on a second instance must
        // produce output matching the single-call output within 1e-5 max
        // difference -- chunked processing must be transparent.
        let comp2 = BusCompressor()
        comp2.updateParams(params)
        var l2 = makeSine()
        var r2 = makeSine()
        let chunkSize = 1000
        for chunk in 0..<(n / chunkSize) {
            let start = chunk * chunkSize
            // Process sub-slices via Array copies; write back.
            var chunkL = Array(l2[start..<(start + chunkSize)])
            var chunkR = Array(r2[start..<(start + chunkSize)])
            comp2.process(left: &chunkL, right: &chunkR,
                          frameCount: chunkSize, sampleRate: sr)
            l2.replaceSubrange(start..<(start + chunkSize), with: chunkL)
            r2.replaceSubrange(start..<(start + chunkSize), with: chunkR)
        }

        var maxDiff: Float = 0
        for i in 0..<n {
            let d = abs(l1[i] - l2[i])
            if d > maxDiff { maxDiff = d }
        }
        #expect(maxDiff < 1e-5,
                "Chunked processing must match single-call output: maxDiff=\(maxDiff)")
    }

    // MARK: - reset() clears stateful fields (Task 7, TODO 65)

    /// Factory for each colour/dynamics stage with a non-default LOUD-leaning
    /// config so the stage builds up envelope / filter / flux / sag tail state.
    /// Returns the effect plus the keys to drive it active (bypass off, full wet,
    /// no noise where applicable for a deterministic floor).
    private static func makeResetCases() -> [(name: String, effect: MasterBusEffect, params: [String: Double])] {
        let comp = BusCompressor()
        let tape = TapeMachine(sampleRate: 44100)
        let xform = TransformerSaturation(sampleRate: 44100)
        let valve = ValveAmplifier(sampleRate: 44100)
        let bus = ConsoleBusAccumulation(sampleRate: 44100)
        return [
            ("Compressor", comp, ["comp_threshold": -30, "comp_ratio": 12,
                                  "comp_attack": 1, "comp_release": 0, "comp_mix": 1.0]),
            ("Tape", tape, ["tape_drive": 4.0, "tape_mix": 1.0, "tape_noise": 0.0,
                            "tape_wow": 0.02, "tape_flutter": 0.01, "tape_head_bump": 8.0]),
            ("Transformer", xform, ["xform_drive": 4.0, "xform_sat": 1.0, "xform_mix": 1.0,
                                    "xform_resonance": 0.3, "xform_harmonic": 1.0]),
            ("Valve", valve, ["valve_drive": 6.0, "valve_sag_amt": 1.0, "valve_mix": 1.0,
                              "valve_even": 1.0]),
            ("Console Bus", bus, ["bus_slew": 0.85, "bus_drive": 1.3, "bus_density": 0.02,
                                  "bus_air_gain": 6.0, "bus_mix": 1.0]),
        ]
    }

    /// reset() must zero ALL signal-path state so a re-enabled stage starts
    /// clean.  The probe drives a LOUD burst to charge state, then compares the
    /// stage's response to an identical QUIET probe with vs without reset():
    ///
    ///   - Saturators with feedback / filter / delay-line state (tape,
    ///     transformer, console bus) leak a TAIL onto a silent probe -- frozen
    ///     state rings out.  reset() collapses that to near-silence.
    ///   - Detector-driven gain stages (compressor) leave the envelope CHARGED,
    ///     so a quiet probe gets attenuated until the envelope releases.
    ///     reset() lets the quiet probe pass at the correct level immediately.
    ///
    /// Two assertions per effect: (1) the reset response equals the
    /// from-cold-start reference (proving the loud passage left no trace);
    /// (2) it differs from the no-reset response (proving reset is load-bearing
    /// -- the red baseline, where reset == no-reset).
    @Test("Effect reset() clears stateful fields (no tail bleed on un-bypass)")
    func effectResetClearsState() {
        let n = 2048
        let sr = 44100

        let twoPiF = 2 * Float.pi * 110 / Float(sr)
        func loudBurst() -> [Float] { (0..<n).map { 0.9 * sin(twoPiF * Float($0)) } }
        // A QUIET non-zero probe: silent enough to expose a frozen filter/flux
        // tail (which dwarfs it), loud enough that a charged compressor envelope
        // measurably attenuates it.
        func quietProbe() -> [Float] { (0..<n).map { 0.02 * sin(twoPiF * Float($0)) } }

        for testCase in MasterBusTests.makeResetCases() {
            let cases1 = MasterBusTests.makeResetCases()

            // --- Reference: fresh instance, ONLY the quiet probe (cold). ---
            let effRef = cases1.first { $0.name == testCase.name }!.effect
            effRef.updateParams(testCase.params)
            var rL = quietProbe(); var rR = quietProbe()
            effRef.process(left: &rL, right: &rR, frameCount: n, sampleRate: sr)
            let refLevel = rmsDb(rL)

            // --- No reset: loud burst, then quiet probe. ---
            let effA = testCase.effect
            effA.updateParams(testCase.params)
            var aL = loudBurst(); var aR = loudBurst()
            effA.process(left: &aL, right: &aR, frameCount: n, sampleRate: sr)
            var aqL = quietProbe(); var aqR = quietProbe()
            effA.process(left: &aqL, right: &aqR, frameCount: n, sampleRate: sr)
            let noResetLevel = rmsDb(aqL)

            // --- Reset: loud burst, reset(), then quiet probe. ---
            let cases2 = MasterBusTests.makeResetCases()
            let effB = cases2.first { $0.name == testCase.name }!.effect
            effB.updateParams(testCase.params)
            var bL = loudBurst(); var bR = loudBurst()
            effB.process(left: &bL, right: &bR, frameCount: n, sampleRate: sr)
            effB.reset()
            var bqL = quietProbe(); var bqR = quietProbe()
            effB.process(left: &bqL, right: &bqR, frameCount: n, sampleRate: sr)
            let resetLevel = rmsDb(bqL)

            // (1) After reset(), the quiet-probe response matches the cold
            // reference within 0.5 dB -- the loud passage left no trace.
            #expect(abs(resetLevel - refLevel) < 0.5,
                    "\(testCase.name): reset() must restore cold-start response (reset=\(resetLevel), cold=\(refLevel) dBFS)")
            // (2) reset() must measurably change the response vs no-reset (red
            // baseline: reset stub == no-reset, so this difference is what the
            // implementation creates).  >= 1 dB is well above measurement noise.
            #expect(abs(resetLevel - noResetLevel) >= 1.0,
                    "\(testCase.name): reset() must differ from no-reset (reset=\(resetLevel), noReset=\(noResetLevel) dBFS)")
        }
    }
}

class TestGainEffect: MasterBusEffect {
    let name = "TestGain"
    var bypass = false
    let bypassParamKey: String? = nil
    let defaultBypassed = false
    var defaultParams: [String: Double] { [:] }
    let gain: Float

    init(gain: Float) { self.gain = gain }

    func reset() {}   // memoryless -- no state to clear

    func updateParams(_ params: [String: Double]) {}

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        for i in 0..<frameCount {
            left[i] *= gain
            right[i] *= gain
        }
    }
}

// MARK: - Pointer buffers through the scratch pair (FX to C++ item 4, ruling 23)

extension MasterBusTests {
    /// Six stages with their hot settings and a bypass reset mid-run, C++
    /// or reference (the Swift chain through the scratch pair).
    static func hotChain(reference: Bool = false) -> MasterBusChain {
        let chain = MasterBusChain()
        chain.referenceMode = reference
        chain.effects = MasterChainFidelityTests.sixStages()
        chain.updateParams(MasterChainFidelityTests.hotParams)
        return chain
    }

    @Test("process(leftPointer:) equals the array path bit for bit, chunked past GDSP_MAX_FRAMES",
          arguments: [1, 221, 512, 4096, 5000], [true, false])
    func pointerPathEqualsArrayPath(size: Int, reference: Bool) {
        let arrays = Self.hotChain(reference: reference), pointers = Self.hotChain(reference: reference)
        let cap = Int(GDSP_MAX_FRAMES)
        let blocks = max(4, 20_000 / size)
        let input = MasterFidelity.hot(frames: blocks * size)
        var a: [Float] = [], p: [Float] = []
        // 64 sentinel frames past `size` in each lane: a write past
        // `frameCount` lands there.
        let tail = 64
        let sentinel: Float = 7.25
        let buf = TrackBuffers(tracks: 1, capacity: size + tail)
        buf.left(0).update(repeating: sentinel)
        buf.right(0).update(repeating: sentinel)
        for b in 0..<blocks {
            if b == blocks / 2 {
                for c in [arrays, pointers] {
                    c.edit { $0.setBypass(true, at: MasterChainFidelityTests.valveIdx, resetOnEnable: true) }
                    c.edit { $0.setBypass(false, at: MasterChainFidelityTests.valveIdx, resetOnEnable: true) }
                }
            }
            let range = (b * size)..<((b + 1) * size)
            // The array path in the chunks the pointer path takes.
            var done = 0
            while done < size {
                let n = min(cap, size - done)
                var l = Array(input.l[(range.lowerBound + done)..<(range.lowerBound + done + n)])
                var r = Array(input.r[(range.lowerBound + done)..<(range.lowerBound + done + n)])
                arrays.process(left: &l, right: &r, frameCount: n, sampleRate: 44100)
                a += l + r
                done += n
            }
            for i in 0..<size {
                buf.left(0)[i] = input.l[range.lowerBound + i]
                buf.right(0)[i] = input.r[range.lowerBound + i]
            }
            pointers.process(leftPointer: buf.left(0).baseAddress!, rightPointer: buf.right(0).baseAddress!,
                             frameCount: size, sampleRate: 44100)
            // Chunk-ordered like `a`: each chunk's left then right.
            done = 0
            while done < size {
                let n = min(cap, size - done)
                p += Array(buf.left(0)[done..<(done + n)]) + Array(buf.right(0)[done..<(done + n)])
                done += n
            }
        }
        #expect(a.contains { abs($0) > 0.01 }, "audible")
        #expect(a.map(\.bitPattern) == p.map(\.bitPattern), "size \(size), reference \(reference): pointer path differs")
        #expect(buf.left(0)[size...].allSatisfy { $0 == sentinel } && buf.right(0)[size...].allSatisfy { $0 == sentinel },
                "size \(size), reference \(reference): a write past frameCount")
    }

    /// Counted from the first, adopting call of a fresh chain, with
    /// 5000-frame calls (chunked past `GDSP_MAX_FRAMES`) before and after
    /// the 512-frame ones, the last after a fresh publish (a second
    /// adoption, with a valve reset).
    @Test("process(leftPointer:) allocates nothing", arguments: [true, false])
    func pointerPathDoesNotAllocate(reference: Bool) {
        let chain = Self.hotChain(reference: reference)
        let big = 5000
        let buf = TrackBuffers(tracks: 1, capacity: big)
        let input = MasterFidelity.hot(frames: big)
        let l = buf.left(0).baseAddress!, r = buf.right(0).baseAddress!
        var mallocs = 0
        input.l.withUnsafeBufferPointer { sl in
            input.r.withUnsafeBufferPointer { sr in
                func run(_ n: Int) {
                    l.update(from: sl.baseAddress!, count: n)
                    r.update(from: sr.baseAddress!, count: n)
                    chain.process(leftPointer: l, rightPointer: r, frameCount: n, sampleRate: 44100)
                }
                gdsp_malloc_counter_begin()
                run(big)
                for _ in 0..<50 { run(512) }
                mallocs = Int(gdsp_malloc_counter_end())
                chain.edit { $0.setBypass(true, at: MasterChainFidelityTests.valveIdx, resetOnEnable: true) }
                chain.edit { $0.setBypass(false, at: MasterChainFidelityTests.valveIdx, resetOnEnable: true) }
                gdsp_malloc_counter_begin()
                run(big)
                mallocs += Int(gdsp_malloc_counter_end())
            }
        }
        #expect(buf.left(0).contains { abs($0) > 0.01 }, "audible")
        #expect(mallocs == 0, "malloc counter \(mallocs)")
    }
}
