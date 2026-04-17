import Foundation

// Linkwitz-Riley crossover: two cascaded Butterworth biquads (LP or HP).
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
    private var crossovers: [LRCrossover] = []      // one per (bands-1) crossover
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
        // Reset crossover filter state
        for i in crossovers.indices {
            crossovers[i].lp1.reset()
            crossovers[i].lp2.reset()
        }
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
        crossovers = freqs.map { LRCrossover(cutoff: $0, sampleRate: sampleRate) }
        bands = (0..<newN).map { _ in BandState(maxSamples: maxSamples) }
    }

    // MARK: - Split input into N band signals using successive crossovers

    private func splitBands(input: Float) -> [Float] {
        var result = [Float](repeating: 0, count: bandCount)
        var remaining = input
        for (i, var xover) in crossovers.enumerated() {
            let lo = xover.processLow(remaining)
            crossovers[i] = xover           // store updated filter state
            result[i] = lo
            remaining -= lo                  // HP complement = input - LP output
        }
        result[bandCount - 1] = remaining   // highest band
        return result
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

        // Delay times in samples per band
        var delaySamples = [Int](repeating: 0, count: n)
        for i in 0..<n {
            let spread = n > 1 ? spreadMs * Float(i) / Float(n - 1) : 0
            let ms = baseMs + spread
            delaySamples[i] = min(Int(ms * sr / 1000), maxSamples - 1)
        }

        // Per-band feedback gains using tilt
        var bandGains = [Float](repeating: 0, count: n)
        for i in 0..<n {
            bandGains[i] = feedback * pow(tilt, Float(i))
        }

        // One-pole LP coefficient for feedback smoothing
        let lpCoeff = 1 - exp(-2 * Float.pi * filterHz / sr)

        for frame in 0..<frameCount {
            let dryL = left[frame]
            let dryR = right[frame]

            // Split into bands
            let bandsL = splitBands(input: dryL)
            let bandsR = splitBands(input: dryR)

            var wetL: Float = 0
            var wetR: Float = 0

            for b in 0..<n {
                // Read delayed output for this band
                let delayedL = bands[b].bufL.read(offset: delaySamples[b])
                let delayedR = bands[b].bufR.read(offset: delaySamples[b])

                // One-pole LP on feedback path
                bands[b].lpL += lpCoeff * (delayedL - bands[b].lpL)
                bands[b].lpR += lpCoeff * (delayedR - bands[b].lpR)

                // Write dry band + feedback into delay line
                bands[b].bufL.write(bandsL[b] + bands[b].lpL * bandGains[b])
                bands[b].bufR.write(bandsR[b] + bands[b].lpR * bandGains[b])

                wetL += delayedL
                wetR += delayedR
            }

            left[frame]  = dryL * (1 - mix) + wetL * mix
            right[frame] = dryR * (1 - mix) + wetR * mix
        }
    }

    // Legacy API -- removed in Phase 4.
    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int,
                 params: [String: Double]) {
        updateParams(params)
        process(left: &left, right: &right,
                frameCount: frameCount, sampleRate: sampleRate)
    }
}
