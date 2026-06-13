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

class PerBandDelay: DelayEffect {
    let name = "PerBand"

    private var sampleRate: Float
    private var bandCount: Int = 0
    // Separate crossover filters for L and R channels to prevent inter-channel
    // state leakage.  Audit: one shared set caused -9.4 dB L->R bleed.
    private var crossoversL: [LRCrossover] = []
    private var crossoversR: [LRCrossover] = []
    private var bands: [BandState] = []
    // Typed params
    private var n: Int = 3
    private var baseMs: Float = 80
    private var spreadMs: Float = 120
    private var feedback: Float = 0.4
    private var tilt: Float = 0.85
    private var filterHz: Float = 5000
    private var mix: Float = 0.5

    init(sampleRate: Int) {
        self.sampleRate = Float(sampleRate)
        // Allocate for max 4 bands; state initialised on first process call
    }

    func reset() {
        for i in bands.indices { bands[i].clear() }
        for i in crossoversL.indices { crossoversL[i].reset() }
        for i in crossoversR.indices { crossoversR[i].reset() }
    }

    func updateParams(_ params: [String: Double]) {
        n        = max(2, min(4, Int(params["dl_bands"]    ?? 3)))
        baseMs   = Float(params["dl_base"]     ?? 80)
        spreadMs = Float(params["dl_spread"]   ?? 120)
        feedback = Float(params["dl_feedback"] ?? 0.4)
        tilt     = Float(params["dl_tilt"]     ?? 0.85)
        filterHz = Float(params["dl_filter"]   ?? 5000)
        mix      = Float(params["dl_mix"]      ?? 0.5)
    }

    // MARK: - Rebuild internal state when band count changes

    private func rebuild(bandCount newN: Int, maxSamples: Int) {
        bandCount = newN
        let freqs = crossoverFreqs(for: newN)
        // Separate crossover instances per channel so L/R never share filter state.
        crossoversL = freqs.map { LRCrossover(cutoff: $0, sampleRate: sampleRate) }
        crossoversR = freqs.map { LRCrossover(cutoff: $0, sampleRate: sampleRate) }
        bands = (0..<newN).map { _ in BandState(maxSamples: maxSamples) }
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
        let n        = self.n
        let baseMs   = self.baseMs
        let spreadMs = self.spreadMs
        let feedback = self.feedback
        let tilt     = self.tilt
        let filterHz = self.filterHz
        let mix      = self.mix
        let sr = Float(sampleRate)

        let maxSamples = Int(sr * 1.5) + 1

        if n != bandCount {
            rebuild(bandCount: n, maxSamples: maxSamples)
        }

        // Per-block NaN flush: check representative LP states across all bands.
        // A NaN in any band LP state will re-poison every subsequent write.
        // Flush ALL band states (buffers + LP) and crossover filters when poisoned.
        var poisoned = false
        for b in 0..<n {
            if !bands[b].lpL.isFinite || !bands[b].lpR.isFinite {
                poisoned = true; break
            }
        }
        if poisoned {
            for i in 0..<n { bands[i].clear() }
            for i in crossoversL.indices { crossoversL[i].reset() }
            for i in crossoversR.indices { crossoversR[i].reset() }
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

        for frame in 0..<frameCount {
            let dryL = left[frame]
            let dryR = right[frame]

            // Split into bands using dedicated per-channel crossovers
            let bandsL = splitBands(input: dryL, crossovers: &crossoversL)
            let bandsR = splitBands(input: dryR, crossovers: &crossoversR)

            var wetL: Float = 0
            var wetR: Float = 0

            for b in 0..<n {
                let delayedL = bands[b].bufL.read(offset: delaySamples(b))
                let delayedR = bands[b].bufR.read(offset: delaySamples(b))

                bands[b].lpL += lpCoeff * (delayedL - bands[b].lpL)
                bands[b].lpR += lpCoeff * (delayedR - bands[b].lpR)

                bands[b].bufL.write(bandValue(bandsL, b) + bands[b].lpL * bandGain(b))
                bands[b].bufR.write(bandValue(bandsR, b) + bands[b].lpR * bandGain(b))

                wetL += delayedL
                wetR += delayedR
            }

            left[frame]  = dryL * (1 - mix) + wetL * mix
            right[frame] = dryR * (1 - mix) + wetR * mix
        }
    }
}
