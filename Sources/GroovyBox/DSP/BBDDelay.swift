import Foundation
import Accelerate

// BBD (Bucket Brigade Device) / PT2399 delay emulation.
//
// Models the analog behavior of BBD chips: a shift register clocked at f_clock,
// sample-and-hold between clock ticks, bandwidth compression tracking the clock
// frequency, soft saturation, and LFO clock modulation for chorus/vibrato.
//
// Chip presets:
//   0 = MN3005  (4096 stages) -- vintage Echoplex / Space Echo character
//   1 = MN3205  (2048 stages) -- compact chorus/delay
//   2 = SAD1024 (1024 stages) -- brighter, shorter max delay
//   3 = PT2399  (1024 stages) -- harder clipping, karaoke delay character

class BBDDelay: DelayEffect {
    let name = "BBD"

    // Per-channel state
    private struct ChannelState {
        // Shift register is preallocated to maxStages (4096) once in init.
        // On chip switch the register is zeroed via vDSP_vclr; `stages` is
        // the logical length used for read/write modulo.  This avoids
        // per-chip-switch heap allocation on the audio thread.
        var shiftRegister: [Float]
        var writeIdx: Int = 0
        var clockAccum: Float = 0
        // LFO phases stored persistently so the LFO accumulates across blocks
        // instead of restarting each block (which caused ~86 Hz jitter before).
        var lfoPhase: Float = 0
        var lastOutput: Float = 0
        // Multi-pole anti-alias (before write) and reconstruction (after read)
        // filters.  Each is a cascade of `aaPoles` one-pole lowpasses sharing the
        // same cutoff fClock/3.  A single 6 dB/oct pole left clock-image content
        // poorly rejected (audit 2026-06-12: the sample-and-hold images sit at
        // fClock +- fin).  Cascading 3 poles triples the rolloff slope to 18 dB/oct,
        // rejecting images that fold above the AA/recon cutoff much harder, while
        // PRESERVING the bandwidth-tracks-clock coupling -- the cutoff still tracks
        // fClock, so longer delay is still darker (and now MORE so).
        // Measured (MN3205, 200 ms knob -> fClock 10240, 3.5 kHz in -> image 6740 Hz):
        //   1 pole -9.71 dB / 2 poles -12.95 dB / 3 poles -16.19 dB rel the wet tone.
        //   Stored as fixed-size arrays (preallocated at init, never resized) so the
        //   cascade is allocation-free on the audio thread.
        var aaState: [Float]
        var reconState: [Float]
        // DC-blocker state for the PT2399 wet path.
        // A 5 Hz one-pole HP removes the net-negative DC that the asymmetric
        // hard-clip rails (-1.2/+1.0) inject at high drive settings
        // (audit 2026-06-12: mean = -0.107 at drive=3, mix=1).
        // Only used for chip=3; other chips use symmetric tanh saturation.
        var dcBlockX: Float = 0   // input delay
        var dcBlockY: Float = 0   // output delay

        init(maxStages: Int, aaPoles: Int) {
            shiftRegister = [Float](repeating: 0, count: maxStages)
            aaState = [Float](repeating: 0, count: aaPoles)
            reconState = [Float](repeating: 0, count: aaPoles)
        }

        // Zero out the full allocated register (not just logical stages) and
        // reset all state. Called on chip switch (uses vDSP for RT-safety).
        mutating func clearRegister(maxStages: Int) {
            shiftRegister.withUnsafeMutableBufferPointer { buf in
                vDSP_vclr(buf.baseAddress!, 1, vDSP_Length(maxStages))
            }
            writeIdx = 0
            clockAccum = 0
            lfoPhase = 0
            lastOutput = 0
            for j in aaState.indices { aaState[j] = 0 }
            for j in reconState.indices { reconState[j] = 0 }
            dcBlockX = 0
            dcBlockY = 0
        }

        // Full reset to zero. Called from reset() and on NaN flush.
        mutating func reset(maxStages: Int) {
            clearRegister(maxStages: maxStages)
        }
    }

    private static let maxStages: Int = 4096

    // Anti-alias / reconstruction cascade depth.  3 one-pole sections per stage
    // (18 dB/oct total).  Measured clock-image rejection on a separable fixture
    // (MN3205, 200 ms -> fClock 10240, 3.5 kHz in -> image folds to 6740 Hz, above
    // the fClock/3 cutoff): 1 pole -9.71 dB / 2 poles -12.95 dB / 3 poles -16.19 dB
    // rel the wet tone.  2 poles missed the -14 dB bar; 3 clears it with margin and
    // does NOT invert the bandwidth coupling pin (200 ms stays darker than 50 ms --
    // verified post-fix).  At short delays fClock is high so fClock/3 sits well
    // above the audio band; the extra poles add negligible in-band rolloff there,
    // so the default-tone character is not audibly duller.
    private static let aaPoles: Int = 3

    private var stateL: ChannelState
    private var stateR: ChannelState
    private var cachedChip: Int = -1
    // `stages` is the logical length for the current chip; the shift register
    // is always allocated to maxStages.
    private var stages: Int = 4096

    // Chip table: stages per chip. Shift-register logical length is the only parameter
    // needed at runtime; max delay is bounded only by the shared UI knob range
    // (10--1365 ms). Lower clock rates at long delays just get darker, which is
    // authentic BBD behavior.
    private static let chipTable: [Int] = [
        4096,   // 0: MN3005
        2048,   // 1: MN3205
        1024,   // 2: SAD1024
        1024,   // 3: PT2399
    ]

    // Typed params
    private var chip: Int = 0
    private var delayMs: Float = 200
    private var feedback: Float = 0.5
    private var drive: Float = 1.0
    private var tone: Float = 0.5
    private var lfoRate: Float = 0
    private var lfoDepth: Float = 0
    private var mix: Float = 0.5
    // Tempo sync (for LFO division modulation): `delayMs` already holds the
    // synced time; these let the division offset step the index.
    private var syncOn: Bool = false
    private var divBase: Double = 5
    private var bpm: Double = 120

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var feedback: Double = 0
        var drive: Double = 0
        var tone: Double = 0
        var lfoRate: Double = 0
        var lfoDepth: Double = 0
        var time: Double = 0
        var div: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding delay in samples for TIME modulation (the clock bends).
    private var delaySlew = SlewedLength(200 * 44.1)
    // Unmodulated delay in samples as last seen by process (audio thread).
    // A base change while the slew rests on the old base snaps it, so an
    // unmodulated TIME knob change behaves exactly as before.
    private var slewBase: Float = 200 * 44.1

    init(sampleRate: Int) {
        stages = BBDDelay.chipTable[0]
        // Allocate shift registers to maxStages once; chip switches only zero
        // the used portion, never reallocate.
        stateL = ChannelState(maxStages: BBDDelay.maxStages, aaPoles: BBDDelay.aaPoles)
        stateR = ChannelState(maxStages: BBDDelay.maxStages, aaPoles: BBDDelay.aaPoles)
    }

    func reset() {
        stateL.reset(maxStages: BBDDelay.maxStages)
        stateR.reset(maxStages: BBDDelay.maxStages)
        off = Offsets()
        mixRamp.reset()
        delaySlew.reset(to: slewBase)
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.dlMix]
        off.feedback = mod[.dlFeedback]
        off.drive = mod[.dlDrive]
        off.tone = mod[.dlTone]
        off.lfoRate = mod[.dlLfoRate]
        off.lfoDepth = mod[.dlLfoDepth]
        off.time = mod[.dlTime]
        off.div = mod[.dlDivBBD]
    }

    func updateParams(_ params: [String: Double]) {
        chip     = max(0, min(3, Int(params["dl_chip"]      ?? 0)))
        delayMs  = Float(max(1, params["dl_time"]           ?? 200))
        // `dl_feedback` is shared by every delay type (PITCH runs to 1.2);
        // BBD keeps its own knob maximum.
        feedback = Float(min(0.9, max(0, params["dl_feedback"] ?? 0.5)))
        drive    = Float(max(0.1, params["dl_drive"]        ?? 1.0))
        tone     = Float(max(0, min(1, params["dl_tone"]    ?? 0.5)))
        lfoRate  = Float(max(0, params["dl_lfo_rate"]       ?? 0))
        lfoDepth = Float(max(0, min(0.5, params["dl_lfo_depth"] ?? 0)))
        mix      = Float(max(0, min(1, params["dl_mix"]     ?? 0.5)))
        syncOn   = (params["dl_sync"] ?? 0) != 0
        divBase  = params["dl_div"] ?? 5
        bpm      = params["dl_bpm"] ?? 120
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let chip     = self.chip
        let delayMs  = self.delayMs
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero). The knob ranges sit inside the
        // updateParams clamps, so those still hold.
        let feedback = Float(ModTarget.dlFeedback.modulated(Double(self.feedback), by: off.feedback, delayType: 2))
        let drive    = Float(ModTarget.dlDrive.modulated(Double(self.drive), by: off.drive, delayType: 2))
        let tone     = Float(ModTarget.dlTone.modulated(Double(self.tone), by: off.tone, delayType: 2))
        let lfoRate  = Float(ModTarget.dlLfoRate.modulated(Double(self.lfoRate), by: off.lfoRate, delayType: 2))
        let lfoDepth = Float(ModTarget.dlLfoDepth.modulated(Double(self.lfoDepth), by: off.lfoDepth, delayType: 2))
        let mix      = Float(ModTarget.dlMix.modulated(Double(self.mix), by: off.mix, delayType: 2))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)
        let sr = Float(sampleRate)

        // Chip switch: update logical stage count and zero the register.
        // The register is pre-allocated to maxStages so this is allocation-free;
        // vDSP_vclr zeroes maxStages floats.
        if chip != cachedChip {
            cachedChip = chip
            stages = BBDDelay.chipTable[chip]
            stateL.clearRegister(maxStages: BBDDelay.maxStages)
            stateR.clearRegister(maxStages: BBDDelay.maxStages)
        }

        // Per-block NaN flush: check representative states for non-finite values.
        // Root cause: tanhApprox(NaN) returned NaN for chips 0-2, poisoning the
        // shift register. With the fixed tanhApprox the NaN is deflected to 0, but
        // we still flush if a prior NaN has already spread through the register.
        // We check the last cascade pole of each AA/recon filter as sentinels; if
        // any is non-finite the shift register may be contaminated, so we zero
        // everything. (The final pole accumulates all upstream poles, so it is a
        // sufficient witness for the whole cascade.)
        if !stateL.aaState[BBDDelay.aaPoles - 1].isFinite
            || !stateL.reconState[BBDDelay.aaPoles - 1].isFinite
            || !stateR.aaState[BBDDelay.aaPoles - 1].isFinite
            || !stateR.reconState[BBDDelay.aaPoles - 1].isFinite {
            stateL.reset(maxStages: BBDDelay.maxStages)
            stateR.reset(maxStages: BBDDelay.maxStages)
        }

        // Compute base clock frequency from desired delay time.
        //
        // Physical BBD relationship: delay = stages / f_clock
        // => f_clock = stages / delay_seconds
        //
        // The original code used fClock = stages / (2 * delaySec) which is the
        // datasheet formula for a two-phase clock (each stage needs two phases,
        // so one full stage advance takes 2 clock cycles -> delay = stages/(2*f_clock)).
        // However this implementation advances one shift-register slot per clock
        // tick (the while-loop writes one new sample per clockAccum >= 1 step).
        // With one-advance-per-tick the correct mapping is fClock = stages/delaySec
        // -- the factor-of-2 belongs in a two-clock-phase scheme, not here.
        //
        // Removing the /2 halves the echo time at the same knob value, which is
        // the preset-impacting calibration fix for Task 4 (2026-06-12 plan).
        // Presets saved with the old formula will play back at half their stored
        // delay time; this is intentional and correct per the knob labels.
        //
        // Multi-advance while-loop makes any knob value down to the 10 ms UI
        // minimum reachable on every chip (probe-verified 2026-06-13: knob 10 ->
        // echo 9.98 ms on MN3005, ~9.3 advances/sample). Sub-10 ms produces
        // comb-filter through the anti-alias lowpass; per-chip single-advance floors
        // no longer apply.
        let stagesF = Float(stages)
        let delaySec = delayMs / 1000.0
        let fClockBase = stagesF / delaySec

        // TIME modulation: glide the delay (in samples) toward the modulated
        // value; the clock follows per sample. An unchanged time targets the
        // exact base so the glide settles and hands back to fClockBase.
        let baseDelaySamples = delayMs * sr / 1000
        // Snap only for an unmodulated knob turn; under modulation the
        // glide carries the slew to the new base.
        if baseDelaySamples != slewBase {
            if off.time == 0 && off.div == 0 && delaySlew.isSettled(at: slewBase) {
                delaySlew.reset(to: baseDelaySamples)
            }
            slewBase = baseDelaySamples
        }
        let effMs = DelayDivision.modulatedMs(
            baseMs: Double(delayMs), sync: syncOn, div: divBase, bpm: bpm,
            timeOffset: off.time, divOffset: off.div,
            delayType: 2, divTarget: .dlDivBBD)
        let targetDelaySamples: Float = Float(effMs) == delayMs
            ? baseDelaySamples
            : max(1, Float(effMs) * sr / 1000)
        let glide = targetDelaySamples != baseDelaySamples
            || !delaySlew.isSettled(at: baseDelaySamples)
        if !glide { delaySlew.reset(to: baseDelaySamples) }
        // While gliding, the clock-tracking filter cutoff is computed once per
        // block from where the glide will be at block end (no per-sample exp).
        let glideReach = SlewedLength.maxStepPerSample * Float(frameCount)
        let blockEndDelaySamples = delaySlew.current
            + max(-glideReach, min(glideReach, targetDelaySamples - delaySlew.current))
        let fClockFilter = glide ? stagesF / (blockEndDelaySamples / sr) : fClockBase

        // LFO phase increment per sample.
        let lfoPhaseInc = lfoRate / sr

        // DC-blocker coefficient for the PT2399 path.
        // Pole at 1 - 2*pi*f_hp/sr with f_hp = 5 Hz; pre-computed per block
        // (sampleRate is constant but placed here for clarity).
        // Only applied when chip == 3; allocation-free scalar computation.
        let dcBlockCoeff = 1.0 - (2.0 * Float.pi * 5.0 / sr)

        // Anti-aliasing / reconstruction LP cutoff tracks clock: cutoff = f_clock / 3
        let lpCutoffClock = fClockFilter / 3.0
        let lpCutoffTone = 500 + tone * 7500  // 500 Hz..8 kHz
        let lpCutoff = lpCutoffClock + (lpCutoffTone - lpCutoffClock) * tone
        let lpCoeff = 1 - exp(-2 * Float.pi * min(lpCutoff, sr * 0.49) / sr)

        // Wet makeup, outside the feedback loop. The in-loop saturator is
        // tanh(D*x)/D (slope 1 at every DRIVE), so the loop gain stays at FDBK and
        // the repeats always die away (CLAUDE.md gotcha: gain above 1 inside a
        // feedback loop self-sustains). The level compensation that used to sit
        // in the loop, D / (0.5 * (D + tanh(D))), now scales the wet output, so
        // the first echo keeps its old level. A per-block scalar: under DRIVE
        // modulation the old in-loop denominator stepped per block too.
        let wetGain = drive / (0.5 * (drive + tanhApprox(drive)))

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let mixNow = mixRamping ? mixRamp.next() : mix

            // LFO modulation of clock (persistent phase accumulated across blocks).
            // L and R are synchronized copies; R evaluates at +0.25 offset for stereo width.
            let lfoL = lfoDepth > 0 ? sin(2 * Float.pi * stateL.lfoPhase) * lfoDepth : 0
            let lfoR = lfoDepth > 0 ? sin(2 * Float.pi * (stateR.lfoPhase + 0.25)) * lfoDepth : 0
            stateL.lfoPhase += lfoPhaseInc
            if stateL.lfoPhase >= 1 { stateL.lfoPhase -= 1 }
            stateR.lfoPhase += lfoPhaseInc
            if stateR.lfoPhase >= 1 { stateR.lfoPhase -= 1 }

            let fClock = glide
                ? stagesF / (delaySlew.next(toward: targetDelaySamples) / sr)
                : fClockBase
            let fClockL = fClock * (1.0 + lfoL)
            let fClockR = fClock * (1.0 + lfoR)

            let samplesPerTickL = sr / max(fClockL, 1)
            let samplesPerTickR = sr / max(fClockR, 1)

            // --- Left channel ---
            // Cascade the AA one-poles: pole 0 filters the dry input, each
            // subsequent pole filters the previous pole's output.  All share
            // lpCoeff (cutoff fClock/3 tracks the clock -> coupling preserved).
            var aaInL = dryL
            for p in 0..<BBDDelay.aaPoles {
                stateL.aaState[p] += lpCoeff * (aaInL - stateL.aaState[p])
                aaInL = stateL.aaState[p]
            }
            let aaOutL = aaInL
            stateL.clockAccum += 1.0 / samplesPerTickL
            // Multi-advance loop: when the clock is very fast (short delay times)
            // we must advance the shift register multiple slots per audio sample to
            // reach the target delay.  This loop combined with the corrected
            // fClock = stages/delaySec formula eliminates the dead zone that
            // existed with the old single-advance-only code (Task 4, 2026-06-12).
            while stateL.clockAccum >= 1.0 {
                stateL.clockAccum -= 1.0
                let saturated = saturate(aaOutL + stateL.lastOutput * feedback,
                                         drive: drive, chip: chip)
                stateL.shiftRegister[stateL.writeIdx] = saturated
                stateL.writeIdx = (stateL.writeIdx + 1) % stages
                stateL.lastOutput = stateL.shiftRegister[stateL.writeIdx]
            }
            // Reconstruction cascade: same pole count and cutoff as the AA stage.
            var reconInL = stateL.lastOutput
            for p in 0..<BBDDelay.aaPoles {
                stateL.reconState[p] += lpCoeff * (reconInL - stateL.reconState[p])
                reconInL = stateL.reconState[p]
            }
            // PT2399 DC blocker: remove DC injected by the asymmetric clip rails
            // (-1.2/+1.0).  Applied to the wet signal before mixing so it does
            // not colour the dry path.  5 Hz one-pole HP: coeff = 1 - 2pi*5/sr.
            // Inlined to avoid simultaneous inout access to stateL struct fields
            // (Swift exclusivity check violation when called as separate function).
            let wetL: Float
            if chip == 3 {
                let inL = reconInL
                let yL = inL - stateL.dcBlockX + dcBlockCoeff * stateL.dcBlockY
                stateL.dcBlockX = inL
                stateL.dcBlockY = yL
                wetL = yL
            } else {
                wetL = reconInL
            }
            left[i] = dryL * (1 - mixNow) + wetL * wetGain * mixNow

            // --- Right channel ---
            var aaInR = dryR
            for p in 0..<BBDDelay.aaPoles {
                stateR.aaState[p] += lpCoeff * (aaInR - stateR.aaState[p])
                aaInR = stateR.aaState[p]
            }
            let aaOutR = aaInR
            stateR.clockAccum += 1.0 / samplesPerTickR
            while stateR.clockAccum >= 1.0 {
                stateR.clockAccum -= 1.0
                let saturated = saturate(aaOutR + stateR.lastOutput * feedback,
                                         drive: drive, chip: chip)
                stateR.shiftRegister[stateR.writeIdx] = saturated
                stateR.writeIdx = (stateR.writeIdx + 1) % stages
                stateR.lastOutput = stateR.shiftRegister[stateR.writeIdx]
            }
            var reconInR = stateR.lastOutput
            for p in 0..<BBDDelay.aaPoles {
                stateR.reconState[p] += lpCoeff * (reconInR - stateR.reconState[p])
                reconInR = stateR.reconState[p]
            }
            let wetR: Float
            if chip == 3 {
                let inR = reconInR
                let yR = inR - stateR.dcBlockX + dcBlockCoeff * stateR.dcBlockY
                stateR.dcBlockX = inR
                stateR.dcBlockY = yR
                wetR = yR
            } else {
                wetR = reconInR
            }
            right[i] = dryR * (1 - mixNow) + wetR * wetGain * mixNow
        }
        if mixRamping { mixRamp.land() }
    }

    // MARK: - Saturation

    @inline(__always)
    private func saturate(_ x: Float, drive: Float, chip: Int) -> Float {
        // Guard non-finite input: return 0 so NaN/Inf cannot enter the shift
        // register.  Without this, tanhApprox(NaN) returned NaN for chips 0-2,
        // causing permanent NaN propagation (audit 2026-06-12: chips 0-2 failed,
        // chip 3 survived because its hard-clip path returned -1.2..1.0).
        guard x.isFinite else { return 0 }

        if chip == 3 {
            // PT2399: harder clip with slight asymmetry (-1.2/+1.0 rails model the
            // internal op-amp headroom of the original chip).
            //
            // Slope-1 clip: clip(D*x)/D has slope 1 below the rails at every
            // DRIVE, so the loop gain stays at FDBK and the repeats always die
            // away (CLAUDE.md gotcha: gain above 1 inside a feedback loop
            // self-sustains). DRIVE moves the rails (+1/D, -1.2/D), so it
            // changes the character, not the small-signal gain. The level
            // makeup D / (0.5 * (D + tanh(D))) sits outside the loop on the wet
            // output (wetGain in process()), so the first echo keeps the level
            // it had when the makeup was in the loop.
            //
            // The asymmetric DC offset from the -1.2/+1.0 rails is removed by the
            // 5 Hz HP dc-blocker applied after the reconstruction LP in process().
            // drive >= 0.1 (clamped in updateParams), so the division is safe.
            return max(-1.2, min(1.0, x * drive)) / drive
        } else {
            // MN family (chips 0-2): soft tanh saturation.
            //
            // Slope-1 saturation: tanh(D*x)/D has slope 1 at x = 0 for every
            // DRIVE and below 1 elsewhere, so the loop gain never exceeds FDBK
            // and the repeats always die away (CLAUDE.md gotcha: gain above 1
            // inside a feedback loop self-sustains). DRIVE changes the
            // character (how early it bends), not the small-signal gain.
            //
            // The level makeup D / (0.5 * (D + tanh(D))) used to sit here, in
            // the loop, where it gave up to 1.6x loop gain and the repeats grew
            // into a sustained tone. It now scales the wet output (wetGain in
            // process()), outside the loop, so the first echo keeps its level:
            // tanh(D*x)/D * D/denom == tanh(D*x)/denom, today's in-loop form.
            // drive >= 0.1 (clamped in updateParams), so the division is safe.
            return tanhApprox(x * drive) / drive
        }
    }

    // Pade approximant for tanh -- fast and safe for finite float input.
    // Non-finite inputs are rejected in saturate() before reaching here.
    @inline(__always)
    private func tanhApprox(_ x: Float) -> Float {
        if x > 3 { return 1 }
        if x < -3 { return -1 }
        let x2 = x * x
        return x * (27 + x2) / (27 + 9 * x2)
    }

}

extension BBDDelay {
    var longestDelaySamples: Int { Int(delayMs * Float(Const.sampleRate) / 1000) }
}
