import Foundation
import Testing
@testable import GroovyBox
import GroovyDSP

// Task 5 (2026-06-12 delay/reverb audit) -- Waveguide delay rebuild.
//
// Red baselines (measured against parent 14035f8's M = I - r*J junction).
// "RED" = verified failing on parent; "pins" = guards new behavior but the
// parent code already satisfied it (kept as a regression fence, not a red->green
// proof):
//   decayKnobWorksAtDefaultImpedance  RED ~0.12 s T60 regardless of DECAY knob
//                                     (lossy junction was the dominant energy
//                                     sink, swamping the lineGain RT60)
//   tuningAccuracy                    RED -53 cents (Fifth 2nd line at 1500 -> 2181.8 vs 2250)
//   unisonBeatsAboveOneKilohertz      RED 1 peak (all 4 ratios round to same integer >= 1 kHz)
//   decayDragKeepsTail                RED ~0 (recompute branch clears all lines mid-ring)
//   driveLevelFlat                    RED 14.4 dB span across drive 0.5-3
//   customDiffersFromFifth            RED 0.0 diff (preset 3 == preset 1)
//   wetIsStereo                       RED bit-identical L/R (wet is mono)
//   ringoutTerminates                 pins -- parent's LOSSY junction already
//                                     terminated (decayed faster, not slower);
//                                     this fences the rebuild's energy-neutral
//                                     junction so the lineGain contraction stays
//                                     the sole, sufficient sink.
//   impedanceChangesCharacter         pins (sanity: IMPED 1 vs 4 must still differ post-fix)
//   monoCompatible                    pins (sanity: mono sum within 3 dB of either channel)
//   ringsAtFreq (A4, 2026-11-03)      RED Fifth at IMPED 1 rang near 165 / 330 Hz
//                                     for FREQ 220 / 440 (the pair's lowest mode)

@Suite("Waveguide Delay Tests")
struct WaveguideDelayTests {

    // dl_loss knob -> decay seconds mapping (mirrors the C++ Waveguide unit):
    //   position = (loss - 0.8) / 0.1999 ; decay = 0.1 * 100^position
    // Invert to find the knob value for a target T60.
    private func lossForDecay(_ seconds: Double) -> Double {
        let position = log(seconds / 0.1) / log(100.0)
        return 0.8 + position * 0.1999
    }

    // Render an impulse through the engine and return the wet tail (mix 1).
    private func ring(_ engine: CppDelay, seconds: Float = 3.0,
                      sampleRate: Int = 44100) -> [Float] {
        let n = Int(Float(sampleRate) * seconds)
        var sig = [Float](repeating: 0, count: n)
        sig[0] = 1.0
        return driveDelayEngine(engine, signal: sig, sampleRate: sampleRate)
    }

    // Drive the engine with continuous low-level broadband noise so every mode
    // is steadily energized -- short high-frequency lines decay too fast after a
    // single impulse to resolve a clean spectral peak, so resonance/tuning probes
    // use sustained excitation (the resonances still sit at the modal frequencies).
    private func ringNoise(_ engine: CppDelay, seconds: Float = 2.0,
                           sampleRate: Int = 44100) -> [Float] {
        let n = Int(Float(sampleRate) * seconds)
        var sig = [Float](repeating: 0, count: n)
        var rng: UInt64 = 0x9E3779B97F4A7C15
        for i in 0..<n {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            sig[i] = Float(Int32(truncatingIfNeeded: rng >> 16)) / Float(Int32.max) * 0.3
        }
        return driveDelayEngine(engine, signal: sig, sampleRate: sampleRate)
    }

    // T60 estimate: time from peak to where the windowed RMS falls 60 dB below
    // the early-tail reference. Uses a 50 ms sliding RMS window.
    private func measureT60(_ out: [Float], sampleRate: Int = 44100) -> Float {
        let win = sampleRate / 20            // 50 ms window
        guard out.count > win * 2 else { return 0 }
        func windowRms(_ start: Int) -> Float {
            var s: Float = 0
            for i in start..<min(start + win, out.count) { s += out[i] * out[i] }
            return (s / Float(win)).squareRoot()
        }
        // Reference: RMS over the first window after the initial transient settles.
        let refStart = win                   // skip the first 50 ms (attack)
        let ref = windowRms(refStart)
        guard ref > 1e-9 else { return 0 }
        let threshold = ref * 0.001          // -60 dB
        var hit = out.count
        var pos = refStart
        while pos + win < out.count {
            if windowRms(pos) < threshold { hit = pos; break }
            pos += win / 4
        }
        return Float(hit - refStart) / Float(sampleRate)
    }

    // -- DECAY knob ---------------------------------------------------------

    @Test("DECAY knob sets T60 at default impedance")
    func decayKnobWorksAtDefaultImpedance() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        let targetT60: Float = 3.17
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 1, "dl_loss": lossForDecay(Double(targetT60)),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        let out = ring(engine, seconds: 8.0)
        let t60 = measureT60(out)
        // Within 2x of the labeled value (red: ~0.12 s -- a 26x miss).
        #expect(t60 > targetT60 * 0.5 && t60 < targetT60 * 2.0,
                "T60 \(t60) s should be within 2x of labeled \(targetT60) s")
    }

    @Test("DECAY drag mid-ring keeps the tail alive")
    func decayDragKeepsTail() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 1, "dl_loss": lossForDecay(3.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        let sr = 44100
        var sig = [Float](repeating: 0, count: sr * 2)
        sig[0] = 1.0
        // Block 1: ring for 0.5 s, measure tail RMS.
        let block1 = Array(sig[0..<(sr / 2)])
        var bl = block1
        var br = [Float](repeating: 0, count: block1.count)
        engine.process(left: &bl, right: &br, frameCount: block1.count, sampleRate: sr)
        let rmsBefore = rmsDb(Array(bl.suffix(sr / 10)))
        // Param change between blocks (drag DECAY to a new value).
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 1, "dl_loss": lossForDecay(4.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        // Block 2: continue with no input; tail must survive.
        var cl = [Float](repeating: 0, count: sr / 10)
        var cr = [Float](repeating: 0, count: sr / 10)
        engine.process(left: &cl, right: &cr, frameCount: cl.count, sampleRate: sr)
        let rmsAfter = rmsDb(cl)
        // Tail must retain >= 0.25x (>= -12 dB) of its pre-change level (red: cleared, -inf).
        #expect(rmsAfter > rmsBefore - 12,
                "tail after DECAY drag (\(rmsAfter) dB) must stay near pre-change (\(rmsBefore) dB)")
    }

    // -- Tuning -------------------------------------------------------------

    // Find the strongest resonance bin in `lo..hi` Hz via Goertzel sweep.
    // `smooth` > 0 ranks each bin by the power summed over +-`smooth` bins:
    // a short, heavily damped line pair under noise has a resonance tens of
    // Hz wide whose raw bins are noise, so the raw maximum wanders.
    private func dominantFreq(_ out: [Float], lo: Float, hi: Float, smooth: Int = 0,
                              sampleRate: Int = 44100) -> Float {
        dominant(out, lo: lo, hi: hi, smooth: smooth, sampleRate: sampleRate).freq
    }

    /// The strongest bin in `lo..hi` Hz and its (smoothed) power.
    private func dominant(_ out: [Float], lo: Float, hi: Float, smooth: Int = 0,
                          sampleRate: Int = 44100) -> (freq: Float, power: Float) {
        // Analyse the steady second half (modes fully energized).
        let start = out.count / 2
        let tail = Array(out[min(start, out.count)..<out.count])
        let n = tail.count
        let loBin = max(1, Int(lo * Float(n) / Float(sampleRate)))
        let hiBin = min(n / 2 - 1, Int(hi * Float(n) / Float(sampleRate)))
        let first = max(1, loBin - smooth), last = min(n / 2 - 1, hiBin + smooth)
        var power = [Float](repeating: 0, count: last - first + 1)
        for bin in first...last {
            let mag = harmonicAmplitude(signal: tail, bin: bin, fundamental: 0, sr: Float(sampleRate))
            power[bin - first] = mag * mag
        }
        var bestFreq: Float = 0
        var bestMag: Float = -1
        for bin in loBin...hiBin {
            var p: Float = 0
            for j in max(first, bin - smooth)...min(last, bin + smooth) { p += power[j - first] }
            if p > bestMag { bestMag = p; bestFreq = Float(bin) * Float(sampleRate) / Float(n) }
        }
        return (bestFreq, bestMag)
    }

    @Test("Fifth second pair rings at 1.5 x FREQ within 15 cents")
    func tuningAccuracy() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        // Fifth preset ratios [1, 1.5, 2, 3]; line 1 at FREQ*1.5.
        // FREQ 1500 -> line 1 resonance target 2250 Hz.
        engine.updateParams([
            "dl_freq": 1500, "dl_preset": 1, "dl_loss": lossForDecay(2.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        let out = ringNoise(engine, seconds: 2.0)
        let found = dominantFreq(out, lo: 2100, hi: 2400, smooth: 10)
        let cents = 1200 * log2(found / 2250)
        // Red: -53 cents. Target: within +-15.
        #expect(abs(cents) < 15,
                "Fifth 2nd resonance \(found) Hz is \(cents) cents off 2250 (target +-15)")
    }

    // -- Pair tuning (A4, 2026-11-03) ----------------------------------------
    //
    // A coupled pair (line A on +c, line B on -c) rings at its lowest mode,
    // the root of Z * tan(pi x) + tan(pi x q) = 0 (x a fraction of line A's
    // frequency, q = ratioA / ratioB). The lines are retuned by that root so
    // the mode lands on FREQ x ratioA. Red before A4: Fifth at IMPED 1 rang
    // near 165 / 330 Hz for FREQ 220 / 440 (a fourth low).

    /// The pair equation the root solves, for the residual check.
    private func pairF(_ x: Double, z: Double, a: Double, b: Double) -> Double {
        z * tan(Double.pi * x) + tan(Double.pi * x * a / b)
    }

    @Test("pairRoot at IMPED 1 is one loop through both lines")
    func pairRootSeriesAtUnitImpedance() {
        let x = gdsp_delay_waveguide_pair_root(1, 1, 3)
        #expect(abs(x - 0.75) < 1e-6, "Fifth pair at Z 1: \(x)")
        let u = gdsp_delay_waveguide_pair_root(1, 1, 1.006)
        #expect(abs(u - 1 / (1 + 1 / 1.006)) < 1e-6, "Unison pair at Z 1: \(u)")
    }

    @Test("pairRoot known values and bracket")
    func pairRootKnownValues() {
        let z2 = gdsp_delay_waveguide_pair_root(2, 1, 3)
        #expect((0.82...0.84).contains(z2), "Fifth pair at Z 2: \(z2)")
        let z4 = gdsp_delay_waveguide_pair_root(4, 1, 3)
        #expect((0.89...0.91).contains(z4), "Fifth pair at Z 4: \(z4)")
        #expect(gdsp_delay_waveguide_pair_root(2, 1.5, 1.5) == 0.5)
        for (a, b) in [(1.5, 2.0), (1.003, 0.997)] {
            let q = a / b
            let lo = min(0.5, 0.5 / q)
            let hi = min(max(0.5, 0.5 / q), 1.0)
            for z in [1.0, 2.0, 4.0] {
                let x = gdsp_delay_waveguide_pair_root(z, a, b)
                #expect(lo < x && x < hi, "(\(a), \(b)) Z \(z): \(x) outside (\(lo), \(hi))")
                #expect(abs(pairF(x, z: z, a: a, b: b)) < 1e-6, "(\(a), \(b)) Z \(z): residual")
            }
        }
    }

    @Test("strongest ring sits at FREQ", arguments: [
        (0, 1.0), (0, 2.0), (0, 4.0), (1, 1.0), (1, 2.0), (1, 4.0),
    ])
    func ringsAtFreq(preset: Int, imped: Double) {
        for freq: Float in [220, 440] {
            let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
            engine.updateParams([
                "dl_freq": Double(freq), "dl_preset": Double(preset), "dl_impedance": imped,
                "dl_loss": lossForDecay(2.0), "dl_drive": 1, "dl_mix": 1
            ])
            let out = ringNoise(engine)
            let lo = freq / Float(2).squareRoot()
            let inWindow = dominant(out, lo: lo, hi: freq * Float(2).squareRoot())
            let found = inWindow.freq
            #expect(abs(found / freq - 1) < 0.03,
                    "preset \(preset) IMPED \(imped) FREQ \(freq): strongest ring at \(found) Hz")
            // The window alone cannot see a ring an octave low (its
            // harmonic at FREQ still wins inside the window), so nothing
            // below the window may ring louder.
            let below = dominant(out, lo: 30, hi: lo)
            #expect(below.power < inWindow.power,
                    "preset \(preset) IMPED \(imped) FREQ \(freq): louder ring below at \(below.freq) Hz")
        }
    }

    @Test("FREQ extremes stay finite and bounded on every preset")
    func extremesStayFinite() {
        for preset in 0..<4 {
            for imped in [1.0, 4.0] {
                for freq in [40.0, 2000.0] {
                    let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
                    engine.updateParams([
                        "dl_freq": freq, "dl_preset": Double(preset), "dl_impedance": imped,
                        "dl_loss": lossForDecay(2.0), "dl_drive": 1, "dl_mix": 1
                    ])
                    let out = ring(engine, seconds: 1)
                    let peak = out.map { abs($0) }.max() ?? 0
                    #expect(out.allSatisfy { $0.isFinite }, "preset \(preset) Z \(imped) FREQ \(freq)")
                    #expect(peak < 4, "preset \(preset) Z \(imped) FREQ \(freq): peak \(peak)")
                }
            }
        }
    }

    @Test("Unison beats: at least 2 distinct resonance peaks above 1 kHz")
    func unisonBeatsAboveOneKilohertz() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        // Unison ratios [1, 1.003, 0.997, 1.006] at FREQ 2000.
        engine.updateParams([
            "dl_freq": 2000, "dl_preset": 0, "dl_loss": lossForDecay(2.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        // Continuous noise keeps the cluster energized; analyse the steady half.
        let out = ringNoise(engine, seconds: 2.0)
        let tail = Array(out[(out.count / 2)..<out.count])
        let n = tail.count
        // The four lines resonate at 2000/2006/1994/2012 Hz; wet L sums lines 0+1
        // (2000 + 2006). Integer-Hz bins over the cluster reveal the beating.
        let loBin = Int(1985 * Float(n) / 44100)
        let hiBin = Int(2015 * Float(n) / 44100)
        var mags: [Float] = []
        var bin = loBin
        while bin <= hiBin {
            mags.append(harmonicAmplitude(signal: tail, bin: bin, fundamental: 0, sr: 44100))
            bin += 1
        }
        let peakMax = mags.max() ?? 0
        let thresh = peakMax * 0.5
        // Count local maxima above threshold, requiring a real dip between them
        // (a single resonance gives exactly one such peak; beating gives >= 2).
        var peaks = 0
        for i in 1..<(mags.count - 1) {
            if mags[i] > thresh && mags[i] > mags[i - 1] && mags[i] >= mags[i + 1] { peaks += 1 }
        }
        // Red: 1 (all 4 ratios round to the same integer length >= 1 kHz, so the
        // cluster collapses to a single resonance). Target: >= 2.
        #expect(peaks >= 2, "Unison at 2 kHz should show >= 2 resonance peaks, found \(peaks)")
    }

    // -- Drive --------------------------------------------------------------

    /// FREQ for the level probes below. They drive a 220 Hz sine and were
    /// calibrated (inputGain, drive normalisation) with the Fifth at FREQ
    /// 220, IMPED 2, whose lowest mode then sat near 183 Hz, off the sine.
    /// Since A4 the pair rings at FREQ itself, so a sine at FREQ is on a
    /// 2 s resonance and pegs the loop clamp at any inputGain (measured:
    /// wet -1.6 dB vs dry -9.0 dB, unchanged from inputGain 2.0 to 0.8).
    /// This FREQ restores the old pair-0 line lengths, so the probes keep
    /// measuring the off-resonance level they were calibrated on.
    static let offResonanceFreq = 220 * gdsp_delay_waveguide_pair_root(2, 1, 3)

    @Test("DRIVE keeps wet level flat across the knob")
    func driveLevelFlat() {
        func wetRms(drive: Double) -> Float {
            let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
            engine.updateParams([
                "dl_freq": Self.offResonanceFreq, "dl_preset": 1, "dl_loss": lossForDecay(2.0),
                "dl_impedance": 2.0, "dl_drive": drive, "dl_mix": 1.0
            ])
            // Sustained excitation so RMS is meaningful.
            let sig = renderSine(freq: 220, amp: 0.5, seconds: 2.0)
            let out = driveDelayEngine(engine, signal: sig)
            return rmsDb(Array(out.suffix(22050)))
        }
        let lo = wetRms(drive: 0.5)
        let mid = wetRms(drive: 1.5)
        let hi = wetRms(drive: 3.0)
        let span = max(lo, max(mid, hi)) - min(lo, min(mid, hi))
        // Red: 14.4 dB span. Target: within +-2 dB (<= 4 dB span).
        #expect(span <= 4.0, "wet RMS span across drive (\(span) dB) must be <= 4 dB")
    }

    // -- Wet level vs dry ---------------------------------------------------

    @Test("Wet level matches dry at mix 1, default drive")
    func wetMatchesDry() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        engine.updateParams([
            "dl_freq": Self.offResonanceFreq, "dl_preset": 1, "dl_loss": lossForDecay(2.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        let sig = renderSine(freq: 220, amp: 0.5, seconds: 2.0)
        let dryRms = rmsDb(Array(sig.suffix(22050)))
        let out = driveDelayEngine(engine, signal: sig)
        let wetRms = rmsDb(Array(out.suffix(22050)))
        // Red: +3 dB. Target: within +-4 dB (resonant gain makes exact match impossible,
        // but the +3 dB systematic stack must go).
        #expect(abs(wetRms - dryRms) < 4.0,
                "wet RMS \(wetRms) dB should be within 4 dB of dry \(dryRms) dB")
    }

    // -- Custom preset ------------------------------------------------------

    @Test("Custom preset differs from Fifth")
    func customDiffersFromFifth() {
        func render(preset: Double) -> [Float] {
            let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
            engine.updateParams([
                "dl_freq": 220, "dl_preset": preset, "dl_loss": 0.995,
                "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
            ])
            return ring(engine, seconds: 0.5)
        }
        let fifth = render(preset: 1)
        let custom = render(preset: 3)
        var diff: Float = 0
        for i in 0..<min(fifth.count, custom.count) { diff += abs(fifth[i] - custom[i]) }
        // Red: 0.0. Target: clearly distinct.
        #expect(diff > 1.0, "Custom preset must differ from Fifth, diff \(diff)")
    }

    // -- Stereo -------------------------------------------------------------

    @Test("Wet tail is stereo (L != R)")
    func wetIsStereo() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 0, "dl_loss": lossForDecay(2.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        let sr = 44100
        let n = sr
        var sigL = [Float](repeating: 0, count: n)
        var sigR = [Float](repeating: 0, count: n)
        sigL[0] = 1.0
        sigR[100] = 0.8   // distinct L/R excitation
        let (outL, outR) = driveDelayEngineStereo(engine, signalL: sigL, signalR: sigR)
        var diff: Float = 0
        let tailStart = n / 2
        for i in tailStart..<n { diff += abs(outL[i] - outR[i]) }
        // Red: bit-identical (diff 0). Target: channels decorrelated.
        #expect(diff > 0.01, "L and R wet tails must differ, diff \(diff)")
    }

    @Test("Mono sum is level-compatible (no hard combing)")
    func monoCompatible() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 1, "dl_loss": lossForDecay(2.0),
            "dl_impedance": 2.0, "dl_drive": 1.0, "dl_mix": 1.0
        ])
        let sr = 44100
        let n = sr
        var sigL = [Float](repeating: 0, count: n)
        var sigR = [Float](repeating: 0, count: n)
        sigL[0] = 1.0
        sigR[0] = 1.0
        let (outL, outR) = driveDelayEngineStereo(engine, signalL: sigL, signalR: sigR)
        let tail = n / 2
        let lRms = rmsDb(Array(outL[tail..<n]))
        let rRms = rmsDb(Array(outR[tail..<n]))
        var mono = [Float](repeating: 0, count: n - tail)
        for i in 0..<mono.count { mono[i] = (outL[tail + i] + outR[tail + i]) * 0.5 }
        let monoRms = rmsDb(mono)
        // Mono sum must be within 3 dB of either channel (no destructive comb).
        #expect(abs(monoRms - lRms) < 3.0 && abs(monoRms - rRms) < 3.0,
                "mono \(monoRms) dB vs L \(lRms) / R \(rRms): must be within 3 dB")
    }

    // -- Ring-out -----------------------------------------------------------

    @Test("Ring-out terminates within 1.5x labeled T60")
    func ringoutTerminates() {
        let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
        let labeledT60 = 2.0
        engine.updateParams([
            "dl_freq": 220, "dl_preset": 2, "dl_loss": lossForDecay(labeledT60),
            "dl_impedance": 1.0, "dl_drive": 3.0, "dl_mix": 1.0
        ])
        let sr = 44100
        // Excite hard for 0.5 s, then go silent and measure decay.
        let exciteN = sr / 2
        var sig = [Float](repeating: 0.8, count: sr * 5)
        for i in exciteN..<sig.count { sig[i] = 0 }
        let out = driveDelayEngine(engine, signal: sig)
        // After 1.5x T60 past input stop, output must be < -40 dBFS.
        let measureStart = exciteN + Int(Float(sr) * Float(labeledT60) * 1.5)
        let probe = Array(out[measureStart..<out.count])
        let db = rmsDb(probe)
        // Red: pegged near 0 dBFS for > 10 s. Target: < -40 dBFS.
        #expect(db < -40, "ring-out RMS \(db) dB must fall below -40 dBFS after 1.5x T60")
    }

    // -- Impedance sanity ---------------------------------------------------

    @Test("Impedance still changes character (1 vs 4)")
    func impedanceChangesCharacter() {
        func render(_ z: Double) -> [Float] {
            let engine = CppDelay(type: Int(GDSP_DELAY_WAVEGUIDE), sampleRate: 44100)
            engine.updateParams([
                "dl_freq": 220, "dl_preset": 1, "dl_loss": lossForDecay(2.0),
                "dl_impedance": z, "dl_drive": 1.0, "dl_mix": 1.0
            ])
            return ring(engine, seconds: 1.0)
        }
        let z1 = render(1.0)
        let z4 = render(4.0)
        var diff: Float = 0
        for i in 0..<min(z1.count, z4.count) { diff += abs(z1[i] - z4[i]) }
        #expect(diff > 1.0, "IMPED 1 vs 4 must audibly differ, diff \(diff)")
    }
}
