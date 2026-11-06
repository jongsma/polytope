import Foundation

// Linkwitz-Riley crossover: two cascaded Butterworth biquads (LP or HP).
// Each channel (L/R) needs its own instance to avoid cross-channel state leakage.
// Audit 2026-06-12: sharing one crossover set caused -9.4 dB L->R bleed on impulse.
private struct LRCrossover {
    var lp1: BiquadFilter
    var lp2: BiquadFilter

    init(cutoff: Float, sampleRate: Float) {
        lp1 = .lowpass(cutoff: cutoff, sampleRate: sampleRate)
        lp2 = .lowpass(cutoff: cutoff, sampleRate: sampleRate)
    }

    mutating func processLow(_ x: Float) -> Float {
        lp2.processSample(lp1.processSample(x))
    }

    mutating func reset() {
        lp1.reset()
        lp2.reset()
    }
}

// Per-band state: delay buffers + feedback LP for one stereo band.
private struct BandState {
    var bufL: CircularBuffer
    var bufR: CircularBuffer
    var lpL: Float = 0
    var lpR: Float = 0

    init(maxSamples: Int) {
        bufL = CircularBuffer(capacity: maxSamples)
        bufR = CircularBuffer(capacity: maxSamples)
    }

    mutating func clear() {
        bufL.clear(); bufR.clear()
        lpL = 0; lpR = 0
    }
}

// Crossover frequencies for supported band counts.
private func crossoverFreqs(for bands: Int) -> [Float] {
    switch bands {
    case 2: return [1200]
    case 3: return [400, 3000]
    case 4: return [300, 1200, 5000]
    default: return [1200]
    }
}

/// One band count's DSP state: the crossovers and per-band delay lines.
/// Built off the audio thread (in `PerBandDelay.init`, `prepare`, or the
/// standalone `updateParams`); the audio thread mutates its arrays in
/// place and never builds or frees one.
fileprivate final class PerBandBank {
    let count: Int
    // Separate crossover filters for L and R channels to prevent inter-channel
    // state leakage.  Audit: one shared set caused -9.4 dB L->R bleed.
    var crossoversL: [LRCrossover]
    var crossoversR: [LRCrossover]
    var bands: [BandState]

    init(count: Int, sampleRate: Float, maxSamples: Int) {
        self.count = count
        let freqs = crossoverFreqs(for: count)
        crossoversL = freqs.map { LRCrossover(cutoff: $0, sampleRate: sampleRate) }
        crossoversR = freqs.map { LRCrossover(cutoff: $0, sampleRate: sampleRate) }
        bands = (0..<count).map { _ in BandState(maxSamples: maxSamples) }
    }

    /// The delay-line length for `sampleRate` (1.5 s, as `process` clamps).
    static func maxSamples(sampleRate: Float) -> Int { Int(sampleRate * 1.5) + 1 }
}

class PerBandDelay: DelayEffect {
    let name = "PerBand"

    private var sampleRate: Float
    /// The default 3-band bank, built in `init` (UI thread) and freed only
    /// with the effect. Borrowed while no bank was ever prepared for this
    /// instance.
    private let initialBank: PerBandBank
    /// A bank built by the standalone `updateParams(_:)` (off the audio
    /// thread, tests and tools), kept alive here while it is borrowed.
    private var standaloneBank: PerBandBank?
    /// The active bank, borrowed (plan review 1): `initialBank`,
    /// `standaloneBank`, or the prepared bank the delay processor keeps
    /// alive in the adopted config's slot (carried forward in every later
    /// config of this effect). The effect never holds a strong reference
    /// to a bank it did not create, so it never frees one.
    private unowned(unsafe) var bank: PerBandBank
    /// `bank`'s address, compared at adoption instead of the borrowed
    /// reference itself (which may no longer be safe to touch once a new
    /// config was adopted).
    private var bankAddress: UnsafeMutableRawPointer
    /// A different bank was borrowed and `process` has not run since: its
    /// next block snaps the four slews, as a rebuild did.
    private var bankAdopted = true
    // Typed params
    private var n: Int = 3
    private var baseMs: Float = 80
    private var spreadMs: Float = 120
    private var feedback: Float = 0.4
    private var tilt: Float = 0.85
    private var filterHz: Float = 5000
    private var mix: Float = 0.5

    // LFO modulation. `applyModulation` copies this track's offsets here
    // once per block; `process` derives effective values from the bases.
    private struct Offsets {
        var mix: Double = 0
        var feedback: Double = 0
        var tilt: Double = 0
        var filter: Double = 0
        var base: Double = 0
        var spread: Double = 0
    }
    private var off = Offsets()
    // Wet/dry MIX under modulation ramps per sample across the block (a
    // per-block step clicks); settled, the per-block value is used as is.
    private var mixRamp = BlockRamp()

    // Gliding per-band read offsets (samples) for BASE / SPREAD modulation.
    // Four named fields (not an array) so `process` never allocates.
    private var bandSlew0 = SlewedLength(0)
    private var bandSlew1 = SlewedLength(0)
    private var bandSlew2 = SlewedLength(0)
    private var bandSlew3 = SlewedLength(0)
    // Unmodulated per-band lengths as last seen by process (audio thread).
    // A base change while a slew rests on the old length snaps it, so an
    // unmodulated BASE / SPREAD knob change behaves exactly as before.
    private var slewBase0: Float = 0
    private var slewBase1: Float = 0
    private var slewBase2: Float = 0
    private var slewBase3: Float = 0

    init(sampleRate: Int) {
        self.sampleRate = Float(sampleRate)
        let sr = Float(sampleRate)
        initialBank = PerBandBank(count: 3, sampleRate: sr,
                                  maxSamples: PerBandBank.maxSamples(sampleRate: sr))
        bank = initialBank
        bankAddress = Unmanaged.passUnretained(initialBank).toOpaque()
    }

    func reset() {
        for i in bank.bands.indices { bank.bands[i].clear() }
        for i in bank.crossoversL.indices { bank.crossoversL[i].reset() }
        for i in bank.crossoversR.indices { bank.crossoversR[i].reset() }
        off = Offsets()
        mixRamp.reset()
        bandSlew0.reset(to: slewBase0)
        bandSlew1.reset(to: slewBase1)
        bandSlew2.reset(to: slewBase2)
        bandSlew3.reset(to: slewBase3)
    }

    func applyModulation(_ mod: FXModulation) {
        off.mix = mod[.dlMix]
        off.feedback = mod[.dlFeedback]
        off.tilt = mod[.dlTilt]
        off.filter = mod[.dlFilter]
        off.base = mod[.dlBase]
        off.spread = mod[.dlSpread]
    }

    /// The active bank's band count (tests; no render running).
    var activeBandCountForTesting: Int { bank.count }

    /// The borrowed bank's address (tests).
    var borrowedBankAddressForTesting: UnsafeMutableRawPointer { bankAddress }

    /// The clamped band count `params` select.
    private static func bandCount(_ params: [String: Double]) -> Int {
        max(2, min(4, Int(params["dl_bands"] ?? 3)))
    }

    /// UI thread: a new bank when the clamped `dl_bands` differs from
    /// `previous`'s, or for a new effect (`previous` nil) whose band count
    /// is not the 3 of `initialBank`; nil otherwise.
    static func prepare(_ params: [String: Double], previous: [String: Double]?,
                        sampleRate: Int) -> AnyObject? {
        let count = bandCount(params)
        if let previous {
            guard bandCount(previous) != count else { return nil }
        } else {
            guard count != 3 else { return nil }
        }
        let sr = Float(sampleRate)
        return PerBandBank(count: count, sampleRate: sr,
                           maxSamples: PerBandBank.maxSamples(sampleRate: sr))
    }

    /// Audio thread, at adoption: borrow the prepared bank (or
    /// `initialBank` while none was prepared). No allocation or free.
    func updateParams(_ params: [String: Double], prepared: AnyObject?) {
        readParams(params)
        let target = (prepared as? PerBandBank) ?? initialBank
        borrow(target)
    }

    /// Borrow `target` when it is not the bank already borrowed.
    private func borrow(_ target: PerBandBank) {
        let address = Unmanaged.passUnretained(target).toOpaque()
        if address != bankAddress {
            bank = target
            bankAddress = address
            bankAdopted = true
        }
    }

    /// Off the audio thread (tests, tools): builds a bank itself when the
    /// band count changed, and keeps it in `standaloneBank`.
    func updateParams(_ params: [String: Double]) {
        readParams(params)
        if n != bank.count {
            let fresh = PerBandBank(count: n, sampleRate: sampleRate,
                                    maxSamples: PerBandBank.maxSamples(sampleRate: sampleRate))
            standaloneBank = fresh
            borrow(fresh)
        }
    }

    private func readParams(_ params: [String: Double]) {
        n        = Self.bandCount(params)
        baseMs   = Float(params["dl_base"]     ?? 80)
        spreadMs = Float(params["dl_spread"]   ?? 120)
        // `dl_feedback` is shared by every delay type (PITCH runs to 1.2);
        // Per-Band keeps its own knob maximum.
        feedback = Float(min(0.85, params["dl_feedback"] ?? 0.4))
        tilt     = Float(params["dl_tilt"]     ?? 0.85)
        filterHz = Float(params["dl_filter"]   ?? 5000)
        mix      = Float(params["dl_mix"]      ?? 0.5)
    }

    // MARK: - Split input into N band signals using successive crossovers

    private func splitBands(input: Float, crossovers: inout [LRCrossover]) -> (Float, Float, Float, Float) {
        var b0: Float = 0; var b1: Float = 0; var b2: Float = 0; var b3: Float = 0
        var remaining = input
        for i in 0..<crossovers.count {
            let lo = crossovers[i].processLow(remaining)
            remaining -= lo
            switch i {
            case 0: b0 = lo
            case 1: b1 = lo
            case 2: b2 = lo
            default: break
            }
        }
        // Highest band gets the remainder
        switch crossovers.count {
        case 1: b1 = remaining
        case 2: b2 = remaining
        case 3: b3 = remaining
        default: b0 = remaining
        }
        return (b0, b1, b2, b3)
    }

    private func bandValue(_ bands: (Float, Float, Float, Float), _ i: Int) -> Float {
        switch i {
        case 0: return bands.0
        case 1: return bands.1
        case 2: return bands.2
        case 3: return bands.3
        default: return 0
        }
    }

    // MARK: - DelayEffect

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        // The bank's count, not `self.n`: the bank arrives with the params
        // that select it, so the two agree.
        unowned(unsafe) let bank = self.bank
        let n        = bank.count
        let baseMs   = self.baseMs
        let spreadMs = self.spreadMs
        // Effective values: bases moved by the LFO offsets (identical to the
        // bases when the offsets are zero).
        let feedback = Float(ModTarget.dlFeedback.modulated(Double(self.feedback), by: off.feedback, delayType: 3))
        let tilt     = Float(ModTarget.dlTilt.modulated(Double(self.tilt), by: off.tilt, delayType: 3))
        let filterHz = Float(ModTarget.dlFilter.modulated(Double(self.filterHz), by: off.filter, delayType: 3))
        let mix      = Float(ModTarget.dlMix.modulated(Double(self.mix), by: off.mix, delayType: 3))
        let mixRamping = mixRamp.beginBlock(target: mix, modulated: off.mix != 0, frames: frameCount)
        let effBase   = Float(ModTarget.dlBase.modulated(Double(baseMs), by: off.base, delayType: 3))
        let effSpread = Float(ModTarget.dlSpread.modulated(Double(spreadMs), by: off.spread, delayType: 3))
        let sr = Float(sampleRate)

        let maxSamples = Int(sr * 1.5) + 1

        // A newly borrowed bank holds no history: snap the slews below, as
        // the old in-process rebuild did. `process` never builds a bank.
        let rebuilt = bankAdopted
        bankAdopted = false

        // Per-block NaN flush: check representative LP states across all bands.
        // A NaN in any band LP state will re-poison every subsequent write.
        // Flush ALL band states (buffers + LP) and crossover filters when poisoned.
        var poisoned = false
        for b in 0..<n {
            if !bank.bands[b].lpL.isFinite || !bank.bands[b].lpR.isFinite {
                poisoned = true; break
            }
        }
        if poisoned {
            for i in 0..<n { bank.bands[i].clear() }
            for i in bank.crossoversL.indices { bank.crossoversL[i].reset() }
            for i in bank.crossoversR.indices { bank.crossoversR[i].reset() }
        }

        // Delay times in samples per band (preallocated as fixed tuple; no alloc)
        var ds0 = 0; var ds1 = 0; var ds2 = 0; var ds3 = 0
        for i in 0..<n {
            let spread = n > 1 ? spreadMs * Float(i) / Float(n - 1) : 0
            let ms = baseMs + spread
            let ds = min(Int(ms * sr / 1000), maxSamples - 1)
            switch i {
            case 0: ds0 = ds; case 1: ds1 = ds; case 2: ds2 = ds; case 3: ds3 = ds
            default: break
            }
        }

        // BASE / SPREAD modulation: each band's read offset glides toward
        // its modulated length. Unmodulated, the target is the exact integer
        // base length so the glide settles and hands back to the integer read.
        let lengthModulated = off.base != 0 || off.spread != 0
        // Snap only for an unmodulated knob turn; under modulation the
        // glide carries the slew to the new base.
        // Bands >= n have length 0. Fresh buffers after a rebuild hold no
        // history to glide through, so the slews snap there too.
        let fds0 = Float(ds0), fds1 = Float(ds1), fds2 = Float(ds2), fds3 = Float(ds3)
        if rebuilt {
            bandSlew0.reset(to: fds0); bandSlew1.reset(to: fds1)
            bandSlew2.reset(to: fds2); bandSlew3.reset(to: fds3)
            slewBase0 = fds0; slewBase1 = fds1; slewBase2 = fds2; slewBase3 = fds3
        }
        if fds0 != slewBase0 {
            if !lengthModulated && bandSlew0.isSettled(at: slewBase0) { bandSlew0.reset(to: fds0) }
            slewBase0 = fds0
        }
        if fds1 != slewBase1 {
            if !lengthModulated && bandSlew1.isSettled(at: slewBase1) { bandSlew1.reset(to: fds1) }
            slewBase1 = fds1
        }
        if fds2 != slewBase2 {
            if !lengthModulated && bandSlew2.isSettled(at: slewBase2) { bandSlew2.reset(to: fds2) }
            slewBase2 = fds2
        }
        if fds3 != slewBase3 {
            if !lengthModulated && bandSlew3.isSettled(at: slewBase3) { bandSlew3.reset(to: fds3) }
            slewBase3 = fds3
        }
        var tgt0 = fds0, tgt1 = fds1, tgt2 = fds2, tgt3 = fds3
        if lengthModulated {
            for i in 0..<n {
                let spread = n > 1 ? effSpread * Float(i) / Float(n - 1) : 0
                let t = min((effBase + spread) * sr / 1000, Float(maxSamples - 1))
                switch i {
                case 0: tgt0 = t; case 1: tgt1 = t; case 2: tgt2 = t; case 3: tgt3 = t
                default: break
                }
            }
        }
        let glide = lengthModulated
            || !bandSlew0.isSettled(at: fds0) || !bandSlew1.isSettled(at: fds1)
            || !bandSlew2.isSettled(at: fds2) || !bandSlew3.isSettled(at: fds3)
        if !glide {
            bandSlew0.reset(to: fds0); bandSlew1.reset(to: fds1)
            bandSlew2.reset(to: fds2); bandSlew3.reset(to: fds3)
        }

        // Per-band feedback gains clamped to prevent divergence at max-knob settings.
        // Clamp = 0.78 keeps the 10 s stability hammer (peak < 4.0) green without any
        // wet normalisation: at max knobs (feedback=0.99, tilt=0.99, n=4) the highest
        // band gain is 0.99^4 ~ 0.96 -> clamped to 0.78; sustained 0.8-amp input
        // gives steady-state per band ~ 0.8/(1-0.78) ~ 3.64, transient peak measured
        // at ~1.9 (> 50% margin below 4.0).
        // At default settings (feedback=0.4, tilt=0.85) all gains are ~0.29..0.40,
        // well below 0.78, so default-knob behaviour is bit-identical to pre-branch.
        var bg0: Float = 0; var bg1: Float = 0; var bg2: Float = 0; var bg3: Float = 0
        for i in 0..<n {
            let g = min(feedback * pow(tilt, Float(i)), 0.78)
            switch i {
            case 0: bg0 = g; case 1: bg1 = g; case 2: bg2 = g; case 3: bg3 = g
            default: break
            }
        }

        // One-pole LP coefficient for feedback smoothing
        let lpCoeff = 1 - exp(-2 * Float.pi * filterHz / sr)

        func delaySamples(_ i: Int) -> Int {
            switch i { case 0: return ds0; case 1: return ds1; case 2: return ds2; default: return ds3 }
        }
        func bandGain(_ i: Int) -> Float {
            switch i { case 0: return bg0; case 1: return bg1; case 2: return bg2; default: return bg3 }
        }

        // Move the bank's arrays into locals for the sample loop and back
        // after it (swaps, no copy, allocation or free): the loop then
        // touches plain local arrays, not class properties through the
        // borrowed reference, which cost about twice the CPU. Until the
        // `defer` below runs, `bank.bands` and `bank.crossoversL/R` are
        // empty: nothing in this function may touch `bank.*` after the
        // swaps; use the locals.
        var bands: [BandState] = []
        var crossoversL: [LRCrossover] = []
        var crossoversR: [LRCrossover] = []
        swap(&bands, &bank.bands)
        swap(&crossoversL, &bank.crossoversL)
        swap(&crossoversR, &bank.crossoversR)
        defer {
            swap(&bands, &bank.bands)
            swap(&crossoversL, &bank.crossoversL)
            swap(&crossoversR, &bank.crossoversR)
        }

        for frame in 0..<frameCount {
            let dryL = left[frame]
            let dryR = right[frame]

            // Split into bands using dedicated per-channel crossovers
            let bandsL = splitBands(input: dryL, crossovers: &crossoversL)
            let bandsR = splitBands(input: dryR, crossovers: &crossoversR)

            var wetL: Float = 0
            var wetR: Float = 0

            // Advance every band's glide once per sample (unused bands
            // simply rest at length 0).
            var o0: Float = 0, o1: Float = 0, o2: Float = 0, o3: Float = 0
            if glide {
                o0 = bandSlew0.next(toward: tgt0)
                o1 = bandSlew1.next(toward: tgt1)
                o2 = bandSlew2.next(toward: tgt2)
                o3 = bandSlew3.next(toward: tgt3)
            }

            for b in 0..<n {
                let delayedL: Float
                let delayedR: Float
                if glide {
                    let o: Float
                    switch b { case 0: o = o0; case 1: o = o1; case 2: o = o2; default: o = o3 }
                    delayedL = bands[b].bufL.readLinear(offset: o)
                    delayedR = bands[b].bufR.readLinear(offset: o)
                } else {
                    delayedL = bands[b].bufL.read(offset: delaySamples(b))
                    delayedR = bands[b].bufR.read(offset: delaySamples(b))
                }

                bands[b].lpL += lpCoeff * (delayedL - bands[b].lpL)
                bands[b].lpR += lpCoeff * (delayedR - bands[b].lpR)

                bands[b].bufL.write(bandValue(bandsL, b) + bands[b].lpL * bandGain(b))
                bands[b].bufR.write(bandValue(bandsR, b) + bands[b].lpR * bandGain(b))

                wetL += delayedL
                wetR += delayedR
            }

            let mixNow = mixRamping ? mixRamp.next() : mix
            left[frame]  = dryL * (1 - mixNow) + wetL * mixNow
            right[frame] = dryR * (1 - mixNow) + wetR * mixNow
        }
        if mixRamping { mixRamp.land() }
    }
}

extension PerBandDelay {
    /// The slowest band: base plus the full spread.
    var longestDelaySamples: Int { Int((baseMs + spreadMs) * Float(Const.sampleRate) / 1000) }
}
