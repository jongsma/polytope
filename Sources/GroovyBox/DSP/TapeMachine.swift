import Foundation
import Accelerate
import GroovyDSP

class TapeMachine: MasterBusEffect {
    let name = "Tape"
    var stageType: Int32 { Int32(GDSP_MASTER_TAPE) }
    var bypass = false
    let bypassParamKey: String? = "tape_bypass"
    let defaultBypassed = true

    let defaultParams: [String: Double] = [
        "tape_drive": 1.5, "tape_sat_a": 0.5, "tape_sat_k": 1.2,
        "tape_head_bump": 3.0, "tape_wow": 0.003, "tape_flutter": 0.001,
        "tape_noise": 0.004, "tape_mix": 0.85, "tape_speed": 1
    ]

    // Typed params
    private var drive: Float = 1.5
    private var satA: Float = 0.5
    private var satK: Float = 1.2
    private var headBumpDb: Float = 3.0
    private var wowDepth: Float = 0.003
    private var flutterDepth: Float = 0.001
    private var noiseLevel: Float = 0.004
    private var mix: Float = 0.85
    private var speed: Int = 1

    // Hysteresis state
    private var magL: Float = 0
    private var magR: Float = 0
    private var hPrevL: Float = 0
    private var hPrevR: Float = 0

    // Wow phase accumulator
    private var wowPhase: Float = 0

    // Flutter phase accumulators -- three incommensurate rotational
    // components (capstan, pinch roller, idler).
    private var flutterPhase1: Float = 0
    private var flutterPhase2: Float = 0
    private var flutterPhase3: Float = 0
    // Scrape-flutter jitter: one-pole lowpassed noise on the read head.
    private var jitterLP: Float = 0
    // Inline LCG for scrape-flutter jitter (Knuth: multiplier 1664525,
    // increment 1013904223). Lock-free: SystemRandomNumberGenerator may
    // take arc4random_buf's lock, violating the render-callback invariant.
    // Task 7: MasterBusEffect.reset() re-seeds BOTH rngState and pinkRngState
    // (and clears pinkState/jitterLP) for mid-session determinism -- see reset().
    private var rngState: UInt32 = 0x9E3779B9
    // Separate LCG for pink-noise white source. Uses a different seed so
    // the scrape-flutter sequence and the noise floor never correlate --
    // sharing one state would advance it twice per sample but audible
    // correlation is still possible if the noise LFO and jitter LFO happen
    // to land in phase across parameter combinations. A second 4-byte state
    // is trivially cheap and makes the independence unconditional.
    // Closes the arc4random lock in the pink-noise path (Task 3).
    private var pinkRngState: UInt32 = 0x12345678
    // Input envelope follower -- flutter is more prominent on transients.
    private var inputEnv: Float = 0

    // Wow/flutter circular buffers (~500ms)
    private var bufL: CircularBuffer
    private var bufR: CircularBuffer
    // Dry delay lines: the dry path is read at the wet path's nominal offset,
    // so MIX blends two aligned copies instead of combing (as ValveAmplifier).
    private var dryLineL: CircularBuffer
    private var dryLineR: CircularBuffer

    // Head bump biquads
    private var headBumpL: BiquadFilter
    private var headBumpR: BiquadFilter
    private var cachedBumpGain: Float = -1
    private var cachedSpeed: Int = -1

    // Input/output highpass
    private var inHPL: BiquadFilter
    private var inHPR: BiquadFilter
    private var outHPL: BiquadFilter
    private var outHPR: BiquadFilter

    // Pink noise state (3-stage approximation)
    // Not a literal: a literal is static read-only storage that the first
    // write would copy (allocate) on the audio thread.
    private var pinkState: [Float] = [Float](repeating: 0, count: 3)

    /// The rate this stage was built for (`MasterBusEffect.creationSampleRate`).
    let creationSampleRate: Int?

    init(sampleRate: Int) {
        creationSampleRate = sampleRate
        let sr = Float(sampleRate)
        let maxSamples = Int(sr * 0.5) + 4
        bufL = CircularBuffer(capacity: maxSamples)
        bufR = CircularBuffer(capacity: maxSamples)
        dryLineL = CircularBuffer(capacity: 260)
        dryLineR = CircularBuffer(capacity: 260)
        headBumpL = BiquadFilter.peak(freq: 120, gain_dB: 3, q: 1, sampleRate: sr)
        headBumpR = BiquadFilter.peak(freq: 120, gain_dB: 3, q: 1, sampleRate: sr)
        inHPL = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        inHPR = BiquadFilter.highpass(cutoff: 20, sampleRate: sr)
        outHPL = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
        outHPR = BiquadFilter.highpass(cutoff: 30, sampleRate: sr)
    }

    /// Clear ALL tape signal-path state so re-enabling starts from a clean,
    /// deterministic floor (no wow/flutter delay tail, no magnetized core, no
    /// ringing head-bump biquad bleeding the prior loud passage).
    ///
    /// Covers, exhaustively:
    ///   - Jiles-Atherton magnetization: magL/R, hPrevL/R.
    ///   - Wow + flutter LFO phases: wowPhase, flutterPhase1/2/3.
    ///   - Scrape-flutter jitter lowpass: jitterLP.
    ///   - Input envelope follower: inputEnv.
    ///   - Wow/flutter circular delay buffers: bufL/R.
    ///   - Dry alignment delay lines: dryLineL/R (no stale dry on re-enable).
    ///   - Head-bump + input/output highpass biquads: headBumpL/R, inHPL/R,
    ///     outHPL/R.
    ///   - Pink-noise filter state: pinkState.
    ///   - Cached coefficient sentinels: forced stale so the next process()
    ///     rebuilds the head-bump biquad against the current params.
    ///
    /// CRITICAL (Task 3 note): re-seed BOTH LCGs (rngState, pinkRngState) to
    /// their init seeds.  The noise floor and scrape-flutter sequence must
    /// restart identically on every re-enable for mid-session determinism --
    /// otherwise two enable/bypass cycles would produce different noise.
    /// Param fields (drive/satA/...) are settings, untouched.
    func reset() {
        magL = 0; magR = 0
        hPrevL = 0; hPrevR = 0
        wowPhase = 0
        flutterPhase1 = 0; flutterPhase2 = 0; flutterPhase3 = 0
        jitterLP = 0
        inputEnv = 0
        bufL.clear(); bufR.clear()
        dryLineL.clear(); dryLineR.clear()
        headBumpL.reset(); headBumpR.reset()
        inHPL.reset(); inHPR.reset()
        outHPL.reset(); outHPR.reset()
        pinkState[0] = 0; pinkState[1] = 0; pinkState[2] = 0
        // Re-seed both LCGs to init seeds (mid-session determinism + clean floor).
        rngState = 0x9E3779B9
        pinkRngState = 0x12345678
        // Force the head-bump coefficient cache stale so the next process()
        // re-derives it (avoids a click if speed/headBumpDb changed while off).
        cachedBumpGain = -1
        cachedSpeed = -1
    }

    func updateParams(_ params: [String: Double]) {
        // Keep-current-on-missing: only update a field when its key is present.
        // Defaults live in the field initializers.  A partial dict (e.g. only
        // compressor keys) must not silently reset tape parameters.
        if let v = params["tape_drive"]      { drive        = Float(max(0.5, min(4.0, v))) }
        if let v = params["tape_sat_a"]      { satA         = Float(max(0.1, min(2.0, v))) }
        if let v = params["tape_sat_k"]      { satK         = Float(max(0.1, min(5.0, v))) }
        if let v = params["tape_head_bump"]  { headBumpDb   = Float(max(0.0, min(8.0, v))) }
        if let v = params["tape_wow"]        { wowDepth     = Float(max(0.0, min(0.02, v))) }
        if let v = params["tape_flutter"]    { flutterDepth = Float(max(0.0, min(0.01, v))) }
        if let v = params["tape_noise"]      { noiseLevel   = Float(max(0.0, min(0.05, v))) }
        if let v = params["tape_mix"]        { mix          = Float(max(0.0, min(1.0, v))) }
        if let v = params["tape_speed"]      { speed        = max(0, min(2, Int(v))) }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let drive = self.drive
        let satA = self.satA
        let satK = self.satK
        let headBumpDb = self.headBumpDb
        let wowDepth = self.wowDepth
        let flutterDepth = self.flutterDepth
        let noiseLevel = self.noiseLevel
        let mix = self.mix
        let speed = self.speed

        let sr = Float(sampleRate)

        let bumpFreqs: [Float] = [60, 120, 240]
        let wowRates: [Float] = [1.0, 0.6, 0.4]
        let flutterRates: [Float] = [10, 12, 15]
        let bumpFreq = bumpFreqs[speed]
        let wowRate = wowRates[speed]
        let flutterRate = flutterRates[speed]

        // Higher tape speed = more stable transport: 30 IPS machines
        // spec roughly half the wow/flutter of 7.5 IPS ones.
        let stabilityScales: [Float] = [1.0, 0.7, 0.5]
        let stability = stabilityScales[speed]

        if headBumpDb != cachedBumpGain || speed != cachedSpeed {
            cachedBumpGain = headBumpDb
            cachedSpeed = speed
            // Preserve x1/x2/y1/y2 state across the coefficient swap so
            // knob movement does not click. See the head bump section of
            // MASTER_BUS_EFFECTS.md.
            let newL = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            let newR = BiquadFilter.peak(freq: bumpFreq, gain_dB: headBumpDb, q: 1, sampleRate: sr)
            headBumpL.updateCoefficients(from: newL)
            headBumpR.updateCoefficients(from: newR)
        }

        let wowInc = wowRate / sr

        let effWowDepth = wowDepth * stability
        let effFlutterDepth = flutterDepth * stability

        // Rotational flutter components at incommensurate ratios so the
        // sum never repeats periodically. Weights sum to 1.0 so the
        // total peak speed deviation stays approximately effFlutterDepth.
        let f1 = flutterRate, f2 = flutterRate * 1.83, f3 = flutterRate * 2.71
        let flInc1 = f1 / sr
        let flInc2 = f2 / sr
        let flInc3 = f3 / sr
        let scrapeRate: Float = 45  // Hz, pseudo-rate for jitter calibration
        let wowAmp = effWowDepth * sr / (2 * Float.pi * wowRate)
        let flAmp1 = 0.55 * effFlutterDepth * sr / (2 * Float.pi * f1)
        let flAmp2 = 0.28 * effFlutterDepth * sr / (2 * Float.pi * f2)
        let flAmp3 = 0.17 * effFlutterDepth * sr / (2 * Float.pi * f3)
        let jitterAmp = 0.2 * effFlutterDepth * sr / (2 * Float.pi * scrapeRate)
        let jitterCoeff = exp(-2 * Float.pi * scrapeRate / sr)
        // Envelope follower ballistics: fast attack catches transients,
        // slow release lets flutter relax between hits.
        let envAttack = exp(-1 / (0.002 * sr))
        let envRelease = exp(-1 / (0.120 * sr))

        // Headroom: worst-case modulation is ~180 samples (max wow depth
        // 0.02 at 30 IPS after stability scaling, at the app's fixed 44.1 kHz;
        // the clamp below covers any other rate), within the 256-sample
        // nominal read delay. The min/max clamp below is defensive only.
        let nominalDelay: Float = 256
        // The dry path is delayed by the same nominal offset (write, then
        // read(offset: 256), the wet read's convention: 255 samples), so the
        // MIX blend sums two aligned copies instead of combing.
        let dryOffset = Int(nominalDelay)

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Input HP
            let hp1L = inHPL.processSample(dryL)
            let hp1R = inHPR.processSample(dryR)

            // Jiles-Atherton hysteresis
            let hL = hp1L * drive
            let hR = hp1R * drive
            let dHL = hL - hPrevL
            let dHR = hR - hPrevR
            let manL = langevin(hL, a: satA)
            let manR = langevin(hR, a: satA)
            let deltaL: Float = dHL >= 0 ? 1.0 : -1.0
            let deltaR: Float = dHR >= 0 ? 1.0 : -1.0
            let denomL = satK * deltaL - 0.02 * (manL - magL)
            let denomR = satK * deltaR - 0.02 * (manR - magR)
            // Clamp magnetization update to ±0.1 per sample. Real tape
            // magnetization cannot swing faster than ~20 samples (0.5 ms)
            // per full ±1 excursion; the clamp only fires on transient
            // discontinuities that would otherwise ring the head-bump
            // biquad as audible crackle.
            let rawDML: Float = abs(denomL) > 1e-6 ? (manL - magL) / denomL * dHL : 0
            let rawDMR: Float = abs(denomR) > 1e-6 ? (manR - magR) / denomR * dHR : 0
            let dML: Float = max(-0.1, min(0.1, rawDML))
            let dMR: Float = max(-0.1, min(0.1, rawDMR))
            magL += dML
            magR += dMR
            hPrevL = hL
            hPrevR = hR

            // Head bump
            let bumpL = headBumpL.processSample(magL)
            let bumpR = headBumpR.processSample(magR)

            // Write into circular buffer
            bufL.write(bumpL)
            bufR.write(bumpR)

            // Input envelope (pre-drive) drives transient flutter boost.
            let level = abs((dryL + dryR) * 0.5)
            inputEnv = level > inputEnv
                ? envAttack * inputEnv + (1 - envAttack) * level
                : envRelease * inputEnv + (1 - envRelease) * level
            let transientBoost = 1 + min(1.0, 2 * inputEnv)

            wowPhase += wowInc
            if wowPhase >= 1 { wowPhase -= 1 }
            flutterPhase1 += flInc1
            if flutterPhase1 >= 1 { flutterPhase1 -= 1 }
            flutterPhase2 += flInc2
            if flutterPhase2 >= 1 { flutterPhase2 -= 1 }
            flutterPhase3 += flInc3
            if flutterPhase3 >= 1 { flutterPhase3 -= 1 }

            // Scrape jitter: lowpassed white noise from an inline LCG
            // (lock-free; SystemRandomNumberGenerator may lock).
            // High bits (>> 8) per GranularReverb precedent: low-order LCG bits
            // have a very short period and poor distribution.
            rngState = rngState &* 1664525 &+ 1013904223
            let white = Float(rngState >> 8) / Float(1 << 24) * 2 - 1
            jitterLP = jitterCoeff * jitterLP + (1 - jitterCoeff) * white

            let wowMod = sin(2 * Float.pi * wowPhase) * wowAmp
            let flutterMod = (sin(2 * Float.pi * flutterPhase1) * flAmp1
                + sin(2 * Float.pi * flutterPhase2) * flAmp2
                + sin(2 * Float.pi * flutterPhase3) * flAmp3
                + jitterLP * jitterAmp) * transientBoost
            let readOffset = min(max(1, nominalDelay + wowMod + flutterMod),
                                 Float(bufL.capacity - 2))
            let modL = bufL.readLinear(offset: readOffset)
            let modR = bufR.readLinear(offset: readOffset)

            // Pink noise (3-stage Voss-McCartney approximation).
            // White source: inline LCG (pinkRngState) -- lock-free, deterministic.
            // Float.random(in:) routed through arc4random_buf which may lock;
            // that violates the render-callback lock-free invariant (Task 3).
            // High bits (>> 8) per GranularReverb precedent: low-order LCG bits
            // have a very short period and poor distribution.
            // Each draw: (rng >> 8) / 2^24 gives [0,1); *2-1 maps to [-1,1).
            pinkRngState = pinkRngState &* 1664525 &+ 1013904223
            let w0 = Float(pinkRngState >> 8) / Float(1 << 24) * 2 - 1
            pinkRngState = pinkRngState &* 1664525 &+ 1013904223
            let w1 = Float(pinkRngState >> 8) / Float(1 << 24) * 2 - 1
            pinkRngState = pinkRngState &* 1664525 &+ 1013904223
            let w2 = Float(pinkRngState >> 8) / Float(1 << 24) * 2 - 1
            pinkState[0] = 0.99 * pinkState[0] + 0.0555 * w0
            pinkState[1] = 0.96 * pinkState[1] + 0.0750 * w1
            pinkState[2] = 0.85 * pinkState[2] + 0.1538 * w2
            let noise = (pinkState[0] + pinkState[1] + pinkState[2]) * noiseLevel

            // Output HP (DC removal) + fixed makeup gain.
            //
            // Tape is a LEVEL-DEPENDENT saturator (Jiles-Atherton hysteresis +
            // Langevin): its level loss is amplitude- AND spectrum-dependent,
            // NOT a fixed offset. It cannot be neutral at all levels, so the
            // makeup is a single compromise scalar, calibrated for typical
            // drum-PROGRAM level rather than the quiet/linear region.
            //
            // Calibration basis (2026-06-17, tape_noise=0, mix=0.85, ad-hoc
            // probe run in MasterBusTests -- enable vs bypass RMS):
            //   1.735 (linear-region-neutral, original):
            //     multi-tone sine  -0.04 dB   (quiet/linear region)
            //     solo kick (LF tonal body) -6.3 .. -6.9 dB  <-- the loser
            //     broadband drum   +0.1 .. +0.9 dB
            //   The big loss is confined to LOUD low-frequency TONAL content
            //   (a solo kick): the J-A magnetization update scales with
            //   per-sample dH and crushes sustained LF far more than broadband
            //   or transient material.
            //
            //   2.0 (rejected -- armed the safety clamp on dense program):
            //     multi-tone sine  +1.28 dB
            //     solo kick        -5.1 .. -5.7 dB  (+0.6..+1.2 dB over 1.735)
            //     broadband drum   +1.3 .. +2.9 dB  (HOT)
            //     worst program peak (wet-only) ~0.98 -- engaged +-0.98 safety
            //     clamp on a dense 0.8-peak kick+broadband beat (>1000 samples
            //     per second at |wet|>=0.975), and all individual fixture peaks
            //     sat right against the ceiling.
            //
            //   1.85 (chosen -- program-leaning without arming the clamp):
            //     multi-tone sine  +0.56 dB   (mildly hot -- correct for a
            //                                   program-calibrated makeup on a
            //                                   level-dependent saturator)
            //     solo kick p0.8   -5.79 dB, output peak 0.557
            //     solo kick p0.7   -6.39 dB, output peak 0.478
            //     broadband p0.75  +1.47 dB, output peak 0.645
            //     broadband p0.7   +0.64 dB, output peak 0.518
            //     broadband p0.6   +2.16 dB, output peak 0.484
            //     all program fixture wet-only peaks < 0.82 -- clamp dormant.
            //   kick is still CLIP-LIMITED: full compensation needs makeup ~3.6,
            //   far above any clip-safe ceiling. The residual is documented, not
            //   a regression. See tapeLevelNeutralProgram for the pinned test bands.
            //
            //   1.70 (current, 2026-11-03, A2): the figures above were taken
            //   with the dry path 255 samples ahead of the wet, so at MIX 0.85
            //   dry and wet combed. With the dry aligned they sum in phase and
            //   read about +1.2 dB louder, so the makeup drops to 1.70 (between
            //   the kick and broadband limits). Measured, tape_noise=0 for the
            //   program rows, default params otherwise:
            //     multi-tone sine  +1.06 dB
            //     solo kick p0.8   -4.33 dB, output peak 0.651
            //     solo kick p0.7   -4.81 dB, output peak 0.542
            //     broadband p0.75  +1.57 dB, output peak 0.681
            //     broadband p0.7   -0.21 dB, output peak 0.473
            //     broadband p0.6   +2.19 dB, output peak 0.525
            let makeupGain: Float = 1.70
            let wetL = outHPL.processSample(modL + noise) * makeupGain
            let wetR = outHPR.processSample(modR + noise) * makeupGain

            // Safety clamp -- Langevin has already saturated the signal;
            // this only catches biquad overshoot or noise peaks. A linear
            // clamp here preserves knob-driven dynamic range that tanh
            // previously squashed.
            let cL = max(-0.98, min(0.98, wetL))
            let cR = max(-0.98, min(0.98, wetR))

            // Dry aligned to the wet read. The input envelope above keeps the
            // undelayed dry.
            dryLineL.write(dryL)
            dryLineR.write(dryR)
            let alignedDryL = dryLineL.read(offset: dryOffset)
            let alignedDryR = dryLineR.read(offset: dryOffset)
            left[i] = alignedDryL * (1 - mix) + cL * mix
            right[i] = alignedDryR * (1 - mix) + cR * mix
        }
    }

    /// Langevin function coth(x/a) - a/x. Linear near zero.
    private func langevin(_ x: Float, a: Float) -> Float {
        if abs(x) < 1e-5 { return x / (3 * a) }
        let xa = x / a
        return 1 / tanh(xa) - a / x
    }
}
