import Testing
import Foundation
@testable import GroovyBox

// MARK: - Task 2 tests: param plumbing
//
// These tests verify three bugs fixed in Task 2:
//
// Bug 1 (partialDictDoesNotResetOtherParams): each effect's updateParams uses
//   `params["key"] ?? hardcodedDefault`, so a partial dict (e.g. only tape keys)
//   resets every other effect to its hard-coded defaults, even though the UI still
//   shows the user's settings.  Measured: compressor at 21.6 dB GR drops to 4.48
//   dB immediately after a tape knob move.
//
// Bug 2 (chainSurvivesRebuildWithCache): SequencerEngine.start() rebuilds the
//   effects array with fresh default instances on every transport start, then
//   force-bypasses the analog stages.  Nothing re-pushes UI state, so stop/start
//   reverts the master bus to defaults behind the UI's back.
//
// Bug 3 (limiterCeilingSeededFromPreference): Preferences.shared.safetyClipCeiling
//   only seeds the DynamicsPanel knob's initial @State; the engine-side limiter
//   never sees it unless the user wiggles a dynamics control.

@Suite("Master Bus Param Tests")
struct MasterBusParamTests {

    // MARK: - Helper

    /// Deterministic 440 Hz mono sine, peak amp, n samples at 44100 Hz.
    private func sine440(amp: Float = 0.5, n: Int = 4096) -> [Float] {
        var buf = [Float](repeating: 0, count: n)
        let twoPiF = 2 * Float.pi * 440 / 44100
        for i in 0..<n { buf[i] = amp * sin(twoPiF * Float(i)) }
        return buf
    }

    // MARK: - Bug 1: partial dict must not reset unrelated params

    // Design note: for STATEFUL effects (Tape, Transformer, Valve, Console) a
    // before/after comparison on the same instance would conflate filter memory
    // advancing two renders' worth vs the param reset.  Instead we use TWO
    // fresh instances that receive the SAME param sequence:
    //
    //   Reference:  setParams(fullDict) -> render
    //   Subject:    setParams(fullDict) -> setParams(partialUnrelatedDict) -> render
    //
    // If partial dict is harmless, both renders are identical (maxDiff == 0).
    // Against unfixed code the partial dict resets fields, so renders differ.
    //
    // For the purely stateless effects (compressor and limiter), both the
    // stateful approach and the two-instance approach produce the same result;
    // we use two instances for uniformity.

    @Test("Partial dict does not reset BusCompressor params")
    func partialDictDoesNotResetCompressor() {
        // Non-default compressor state: aggressive settings that produce
        // measurably strong gain reduction.
        let fullDict: [String: Double] = [
            "comp_threshold": -24,  // heavy GR -- 0.9 input, -24 threshold -> ~17 dB over
            "comp_ratio": 8,
            "comp_attack": 0.1,
            "comp_release": 100,
            "comp_makeup": 0,
            "comp_mix": 1.0
        ]
        // A partial dict that belongs only to the tape effect (what setAnalogParams
        // broadcasts today -- this is exactly the partial dict that triggers the bug).
        let unrelatedDict: [String: Double] = ["tape_drive": 2.0, "tape_mix": 0.9]

        // Reference: full dict only.
        let ref = CppMasterStage.compressor()
        ref.updateParams(fullDict)
        var refL = [Float](repeating: 0.9, count: 8192)
        var refR = [Float](repeating: 0.9, count: 8192)
        ref.process(left: &refL, right: &refR, frameCount: 8192, sampleRate: 44100)
        let refPeak = refL[4096...].max() ?? 0

        // Subject: full dict then the unrelated partial dict.
        let sub = CppMasterStage.compressor()
        sub.updateParams(fullDict)
        sub.updateParams(unrelatedDict)  // must NOT reset threshold/ratio/etc.
        var subL = [Float](repeating: 0.9, count: 8192)
        var subR = [Float](repeating: 0.9, count: 8192)
        sub.process(left: &subL, right: &subR, frameCount: 8192, sampleRate: 44100)
        let subPeak = subL[4096...].max() ?? 0

        // Unfixed: unrelated dict resets threshold to -12 (default), ratio to 4 ->
        // output peak rises from ~0.08 (at -24 threshold / 8:1) toward ~0.36 (at
        // -12 threshold / 4:1).  That difference is >> 0.1.
        // Fixed: difference is 0 (params unchanged by unrelated dict).
        let delta = abs(subPeak - refPeak)
        #expect(delta < 0.005,
                "Partial tape dict must not reset compressor: refPeak=\(refPeak), subPeak=\(subPeak), delta=\(delta)")
    }

    @Test("Partial dict does not reset BusLimiter params")
    func partialDictDoesNotResetLimiter() {
        // Non-default ceiling: -6 dB (linear ~0.501).  Input 0.9 is well above.
        let fullDict: [String: Double] = ["lim_ceiling": -6.0, "lim_drive": 0]
        // Unrelated partial dict (compressor keys).
        let unrelatedDict: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4
        ]

        let ref = CppMasterStage.limiter()
        ref.updateParams(fullDict)
        var refL = [Float](repeating: 0.9, count: 8192)
        var refR = [Float](repeating: 0.9, count: 8192)
        ref.process(left: &refL, right: &refR, frameCount: 8192, sampleRate: 44100)
        let refPeak = refL[4096...].max() ?? 0

        let sub = CppMasterStage.limiter()
        sub.updateParams(fullDict)
        sub.updateParams(unrelatedDict)   // must NOT reset ceiling to -0.3
        var subL = [Float](repeating: 0.9, count: 8192)
        var subR = [Float](repeating: 0.9, count: 8192)
        sub.process(left: &subL, right: &subR, frameCount: 8192, sampleRate: 44100)
        let subPeak = subL[4096...].max() ?? 0

        // Unfixed: ceiling resets to -0.3 (linear ~0.966), peak near 0.9 vs the
        // correct ~0.501.  The difference easily exceeds 0.2.
        let delta = abs(subPeak - refPeak)
        #expect(delta < 0.005,
                "Partial comp dict must not reset limiter ceiling: refPeak=\(refPeak), subPeak=\(subPeak), delta=\(delta)")
    }

    @Test("Partial dict does not reset TapeMachine params")
    func partialDictDoesNotResetTape() {
        // Non-default tape: high drive + max mix produces noticeably different output
        // from the defaults.
        let fullDict: [String: Double] = [
            "tape_drive": 4.0, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
            "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
            "tape_noise": 0.0,   // zero noise for deterministic comparison
            "tape_mix": 1.0,     // full wet
            "tape_speed": 1
        ]
        // Unrelated dict: compressor keys.
        let unrelatedDict: [String: Double] = [
            "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3
        ]

        // Reference render.
        let ref = CppMasterStage.tape(sampleRate: 44100)
        ref.updateParams(fullDict)
        var refL = sine440(n: 4096)
        var refR = refL
        ref.process(left: &refL, right: &refR, frameCount: 4096, sampleRate: 44100)

        // Subject: same full dict then the unrelated partial.
        let sub = CppMasterStage.tape(sampleRate: 44100)
        sub.updateParams(fullDict)
        sub.updateParams(unrelatedDict) // must NOT reset drive/mix/etc.
        var subL = sine440(n: 4096)
        var subR = subL
        sub.process(left: &subL, right: &subR, frameCount: 4096, sampleRate: 44100)

        var maxDiff: Float = 0
        for i in 0..<4096 { maxDiff = max(maxDiff, abs(refL[i] - subL[i])) }

        // Unfixed: drive resets from 4.0 to 1.5, mix from 1.0 to 0.85 ->
        // outputs differ substantially (maxDiff typically > 0.05).
        // Fixed: maxDiff == 0.
        #expect(maxDiff == 0,
                "Partial comp dict must not reset tape params: maxDiff=\(maxDiff)")
    }

    @Test("Partial dict does not reset TransformerSaturation params")
    func partialDictDoesNotResetTransformer() {
        // Non-default: full mix + high saturation.
        let fullDict: [String: Double] = [
            "xform_drive": 3.0, "xform_sat": 0.8, "xform_hp": 30,
            "xform_resonance": 0.0, "xform_harmonic": 0.0,
            "xform_flux_leak": 0.001, "xform_mix": 1.0, "xform_core": 0
        ]
        // Unrelated: tape keys.
        let unrelatedDict: [String: Double] = ["tape_drive": 2.0, "tape_mix": 0.9]

        let ref = CppMasterStage.transformer(sampleRate: 44100)
        ref.updateParams(fullDict)
        var refL = sine440(n: 4096)
        var refR = refL
        ref.process(left: &refL, right: &refR, frameCount: 4096, sampleRate: 44100)

        let sub = CppMasterStage.transformer(sampleRate: 44100)
        sub.updateParams(fullDict)
        sub.updateParams(unrelatedDict)  // must NOT reset drive/sat/mix
        var subL = sine440(n: 4096)
        var subR = subL
        sub.process(left: &subL, right: &subR, frameCount: 4096, sampleRate: 44100)

        var maxDiff: Float = 0
        for i in 0..<4096 { maxDiff = max(maxDiff, abs(refL[i] - subL[i])) }

        #expect(maxDiff == 0,
                "Partial tape dict must not reset transformer params: maxDiff=\(maxDiff)")
    }

    @Test("Partial dict does not reset ValveAmplifier params")
    func partialDictDoesNotResetValve() {
        // Non-default: aggressive drive + full mix.
        let fullDict: [String: Double] = [
            "valve_drive": 5.0, "valve_bias": 0.5, "valve_sag_amt": 0.0,
            "valve_sag_atk": 10, "valve_sag_rel": 250, "valve_even": 0.0,
            "valve_out_gain": 1.0, "valve_mix": 1.0, "valve_tube": 0
        ]
        // Unrelated: bus keys.
        let unrelatedDict: [String: Double] = ["bus_slew": 0.9, "bus_drive": 1.1]

        let ref = CppMasterStage.valve(sampleRate: 44100)
        ref.updateParams(fullDict)
        var refL = sine440(n: 4096)
        var refR = refL
        ref.process(left: &refL, right: &refR, frameCount: 4096, sampleRate: 44100)

        let sub = CppMasterStage.valve(sampleRate: 44100)
        sub.updateParams(fullDict)
        sub.updateParams(unrelatedDict)  // must NOT reset drive/mix
        var subL = sine440(n: 4096)
        var subR = subL
        sub.process(left: &subL, right: &subR, frameCount: 4096, sampleRate: 44100)

        var maxDiff: Float = 0
        for i in 0..<4096 { maxDiff = max(maxDiff, abs(refL[i] - subL[i])) }

        #expect(maxDiff == 0,
                "Partial bus dict must not reset valve params: maxDiff=\(maxDiff)")
    }

    @Test("Partial dict does not reset ConsoleBusAccumulation params")
    func partialDictDoesNotResetConsoleBus() {
        // Non-default: full drive + full mix.
        let fullDict: [String: Double] = [
            "bus_slew": 1.0, "bus_channels": 32, "bus_drive": 1.2,
            "bus_asym": 0.0, "bus_density": 0.0,
            "bus_air_freq": 14000, "bus_air_gain": 0.0, "bus_mix": 1.0
        ]
        // Unrelated: valve keys.
        let unrelatedDict: [String: Double] = ["valve_drive": 3.0, "valve_mix": 0.8]

        let ref = CppMasterStage.console(sampleRate: 44100)
        ref.updateParams(fullDict)
        var refL = sine440(n: 4096)
        var refR = refL
        ref.process(left: &refL, right: &refR, frameCount: 4096, sampleRate: 44100)

        let sub = CppMasterStage.console(sampleRate: 44100)
        sub.updateParams(fullDict)
        sub.updateParams(unrelatedDict)  // must NOT reset drive/mix/slew
        var subL = sine440(n: 4096)
        var subR = subL
        sub.process(left: &subL, right: &subR, frameCount: 4096, sampleRate: 44100)

        var maxDiff: Float = 0
        for i in 0..<4096 { maxDiff = max(maxDiff, abs(refL[i] - subL[i])) }

        #expect(maxDiff == 0,
                "Partial valve dict must not reset console-bus params: maxDiff=\(maxDiff)")
    }

    // MARK: - Bug 2: chain survives rebuild with cached params

    // SequencerEngine is used headlessly here. start() requires AVAudioEngine
    // (which requires an audio context unavailable in the test harness), so we
    // call rebuildMasterChain() directly -- an internal method extracted from
    // start() that rebuilds the effects array and re-applies cached params.
    // This makes the rebuild path testable without an audio session.

    @Test("Chain survives rebuild with cached dynamics params")
    func chainSurvivesRebuildWithDynamicsCache() {
        let engine = SequencerEngine()

        // Push non-default dynamics params via the engine setter.
        // Ceiling at -6 dB (linear ~0.501) and aggressive compression.
        let dynamicsParams: [String: Double] = [
            "comp_threshold": -24,
            "comp_ratio": 8,
            "comp_attack": 0.1,
            "comp_release": 100,
            "comp_makeup": 0,
            "comp_mix": 1.0,
            "lim_ceiling": -6.0,
            "lim_drive": 0,
            "comp_bypass": 0   // compressor enabled
        ]
        engine.setDynamicsParams(dynamicsParams)

        // Simulate a transport restart: rebuild the chain.
        engine.rebuildMasterChain()

        // Verify the limiter still honours the -6 dB ceiling.
        var left = [Float](repeating: 0.9, count: 8192)
        var right = left
        engine.masterBusChain.process(left: &left, right: &right,
                                      frameCount: 8192, sampleRate: 44100)
        let ceilingLinear = pow(Float(10), Float(-6.0) / 20)   // ~0.501
        let peak = left[4096...].max() ?? 0
        #expect(peak <= ceilingLinear + 0.01,
                "After rebuild, limiter ceiling must reflect cached -6 dB: peak=\(peak), ceiling=\(ceilingLinear)")
    }

    @Test("Chain survives rebuild with cached analog params")
    func chainSurvivesRebuildWithAnalogCache() {
        let engine = SequencerEngine()

        // Push analog params with tape ENABLED.
        var analogParams = MasterAnalogUIState()
        analogParams.tapeBypass = false    // tape on
        analogParams.tapeDrive = 3.0      // non-default
        analogParams.tapeMix = 1.0        // full wet -- output will clearly differ from dry
        analogParams.tapeNoise = 0.0      // no noise for deterministic comparison
        engine.setAnalogParams(analogParams.toParams())

        // Simulate transport restart.
        engine.rebuildMasterChain()
        // Quiescent adoption: the audio side's effects carry the bypass.
        engine.masterBusChain.adoptPending()

        // Rebuild must have applied the cached tape_bypass=false flag.
        let tapeBypassedAfterRebuild = engine.masterBusChain.effects
            .first { $0.kind == .tape }?.bypass ?? true
        #expect(!tapeBypassedAfterRebuild,
                "After rebuild, tape bypass must reflect cached flag (false = enabled)")

        // Drive the chain with a reference signal and verify the output
        // differs from the bypass output (proving tape is actually processing
        // with the cached drive=3 / mix=1 params).
        let n = 4096
        let twoPiF = 2 * Float.pi * 440 / 44100
        var src = [Float](repeating: 0, count: n)
        for i in 0..<n { src[i] = 0.3 * sin(twoPiF * Float(i)) }

        // Bypass reference: temporarily force tape off to capture a dry pass.
        var bypassL = src
        var bypassR = src
        let tapeIndex = engine.masterBusChain.effects.firstIndex { $0.kind == .tape }!
        engine.masterBusChain.edit { $0.setBypass(true, at: tapeIndex, resetOnEnable: false) }
        engine.masterBusChain.process(left: &bypassL, right: &bypassR,
                                       frameCount: n, sampleRate: 44100)

        // Manually re-enable tape (mirroring the cached state) to get the wet pass.
        engine.masterBusChain.edit { $0.setBypass(false, at: tapeIndex, resetOnEnable: false) }
        var wetL = src
        var wetR = src
        engine.masterBusChain.process(left: &wetL, right: &wetR,
                                       frameCount: n, sampleRate: 44100)

        // Tape at drive=3, mix=1 on a 0.3 sine must produce measurably different
        // output than bypass.
        var maxDiff: Float = 0
        for i in 0..<n { maxDiff = max(maxDiff, abs(wetL[i] - bypassL[i])) }
        #expect(maxDiff > 0.01,
                "After rebuild, tape must use cached params (drive=3, mix=1): maxDiff=\(maxDiff)")

        // Also verify compressor is enabled.  No dynamics were pushed, so the
        // rebuild uses the constructor default (bypass = false).
        let compBypassed = engine.masterBusChain.effects
            .first { $0.kind == .compressor }?.bypass ?? true
        #expect(!compBypassed,
                "After rebuild, compressor must use its constructor default (enabled)")
    }

    // MARK: - Bug 3: limiter ceiling seeded from Preferences on cold start

    @Test("Limiter ceiling seeded from Preferences when no cache entry exists")
    @MainActor
    func limiterCeilingSeededFromPreference() {
        // Use an isolated preferences suite so we do not mutate the live app prefs.
        let prefs = Preferences.makeForTesting(suiteName: "test.masterbus.limiterSeed")
        prefs.safetyClipCeiling = -6.0   // non-default (factory is -0.3)

        // Build a fresh engine and rebuild its chain WITHOUT any dynamics params
        // ever pushed (simulating a cold start where the user never touched a
        // dynamics knob).
        let engine = SequencerEngine()
        // Pass the isolated preference's ceiling directly so rebuildMasterChain
        // (which is not @MainActor) can use it without touching the singleton.
        engine.rebuildMasterChain(preferenceLimiterCeiling: prefs.safetyClipCeiling)

        // A 0.9 signal is ~-0.92 dBFS.  At a -6 dB ceiling (linear ~0.501)
        // it must be attenuated; at the default -0.3 dB ceiling (~0.966) it
        // would pass nearly unchanged.  We verify the peak after the chain
        // is significantly below 0.9, proving the preference was applied.
        var left = [Float](repeating: 0.9, count: 8192)
        var right = left
        engine.masterBusChain.process(left: &left, right: &right,
                                      frameCount: 8192, sampleRate: 44100)
        let ceilingLinear = pow(Float(10), Float(-6.0) / 20)
        let peak = left[4096...].max() ?? 0

        #expect(peak <= ceilingLinear + 0.01,
                "Cold-start limiter must use Preference ceiling -6 dB: peak=\(peak), ceiling=\(ceilingLinear)")
    }

    // MARK: - Task 4 (TODO 64): panel hydration from engine caches
    //
    // The SwiftUI `@State`/`.onAppear` wiring is not headless-testable; it is
    // verified by `swift run` smoke.  The load-bearing, testable pieces are:
    //   (a) the engine exposes its caches read-only, returning last-pushed values;
    //   (b) the pure UI-state factories `MasterAnalogUIState(fromParams:)` and
    //       `DynamicsUIState(fromParams:)` are exact inverses of `toParams()`.
    // These pin correctness; `.onAppear` only calls (b) over (a).

    @Test("Engine exposes last-pushed dynamics/analog params read-only")
    func enginePublishesParamCaches() {
        let engine = SequencerEngine()

        // Cold: both caches empty.
        #expect(engine.dynamicsParamsCache.isEmpty)
        #expect(engine.analogParamsCache.isEmpty)

        let dyn: [String: Double] = [
            "comp_threshold": -24, "comp_ratio": 8, "lim_ceiling": -6.0,
            "comp_bypass": 0
        ]
        engine.setDynamicsParams(dyn)

        var analog = MasterAnalogUIState()
        analog.tapeBypass = false
        analog.tapeDrive = 3.0
        engine.setAnalogParams(analog.toParams())

        #expect(engine.dynamicsParamsCache["comp_threshold"] == -24)
        #expect(engine.dynamicsParamsCache["comp_ratio"] == 8)
        #expect(engine.dynamicsParamsCache["lim_ceiling"] == -6.0)
        #expect(engine.analogParamsCache["tape_bypass"] == 0)   // false -> 0
        #expect(engine.analogParamsCache["tape_drive"] == 3.0)
    }

    @Test("MasterAnalogUIState round-trips toParams -> fromParams")
    func analogUIStateRoundTrips() {
        var src = MasterAnalogUIState()
        src.tapeBypass = false
        src.tapeDrive = 2.7
        src.tapeNoise = 0.02
        src.xformBypass = false
        src.xformCore = 2
        src.valveBypass = false
        src.valveDrive = 4.1
        src.busBypass = false
        src.busAirGain = 4.5

        let round = MasterAnalogUIState(fromParams: src.toParams())
        #expect(round == src,
                "fromParams(toParams(x)) must equal x")
    }

    @Test("MasterAnalogUIState(fromParams:) on empty dict yields defaults")
    func analogUIStateEmptyIsDefault() {
        #expect(MasterAnalogUIState(fromParams: [:]) == MasterAnalogUIState())
    }

    @Test("DynamicsUIState round-trips toParams -> fromParams")
    func dynamicsUIStateRoundTrips() {
        var src = DynamicsUIState()
        src.threshold = -18
        src.ratio = 6
        src.attack = 0.5
        src.release = 200
        src.makeup = 4
        src.mix = 0.7
        src.ceiling = -1.5
        src.drive = 3
        src.bypassed = true

        let round = DynamicsUIState(fromParams: src.toParams())
        #expect(round == src, "fromParams(toParams(x)) must equal x")
    }

    @Test("DynamicsUIState(fromParams:) empty dict honours default ceiling, else defaults")
    func dynamicsUIStateEmptyHonoursCeilingDefault() {
        // Empty cache + a preference-seeded ceiling fallback: ceiling comes from
        // the fallback, all other fields are cold defaults.
        let s = DynamicsUIState(fromParams: [:], defaultCeiling: -6.0)
        #expect(s.ceiling == -6.0)
        #expect(s == DynamicsUIState(defaultCeiling: -6.0))

        // A cached lim_ceiling wins over the fallback (no double-apply).
        let cached = DynamicsUIState(fromParams: ["lim_ceiling": -1.2], defaultCeiling: -6.0)
        #expect(cached.ceiling == -1.2)
    }

    // MARK: - Task 7 (TODO 65): reset() fires on bypassed -> active transition

    /// When a colour stage transitions from bypassed to active (un-bypass),
    /// SequencerEngine must reset() it so it does not bleed a tail from a
    /// previous loud passage.  Red baseline (no reset wiring): the tape stage
    /// resumes from its frozen wow/flutter delay line + hysteresis + biquad
    /// state, leaking that energy into the first samples of the re-enabled pass.
    @Test("Stage reset()s on bypassed -> active transition (no tail bleed)")
    func stageResetsOnUnbypass() {
        let engine = SequencerEngine()
        engine.rebuildMasterChain()

        // Enable tape with a loud-leaning, full-wet, noise-free config.
        var analog = MasterAnalogUIState()
        analog.tapeBypass = false
        analog.tapeDrive = 4.0
        analog.tapeMix = 1.0
        analog.tapeNoise = 0.0
        analog.tapeWow = 0.02
        analog.tapeFlutter = 0.01
        // All other colour stages stay bypassed (their defaults) so the probe
        // isolates the tape stage.
        engine.setAnalogParams(analog.toParams())

        let n = 2048
        let sr = 44100
        let twoPiF = 2 * Float.pi * 110 / Float(sr)
        let loud = (0..<n).map { 0.9 * sin(twoPiF * Float($0)) }
        let silence = [Float](repeating: 0, count: n)

        // Drive a loud burst through the active chain to charge tape state.
        var lL = loud; var lR = loud
        engine.masterBusChain.process(left: &lL, right: &lR, frameCount: n, sampleRate: sr)

        // Bypass the tape, then re-enable it.  The re-enable must call reset().
        analog.tapeBypass = true
        engine.setAnalogParams(analog.toParams())
        analog.tapeBypass = false
        engine.setAnalogParams(analog.toParams())

        // Feed silence: a correctly-reset tape produces near-silence (only its
        // deterministic noise floor, which is zero here at tape_noise=0).
        var qL = silence; var qR = silence
        engine.masterBusChain.process(left: &qL, right: &qR, frameCount: n, sampleRate: sr)
        let tail = rmsDb(qL)
        #expect(tail < -80,
                "Un-bypassed tape on silence must not bleed the prior loud tail: \(tail) dBFS")
    }
}
