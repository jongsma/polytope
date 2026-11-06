import Foundation
import Accelerate

class BusCompressor: MasterBusEffect {
    let name = "Compressor"
    var bypass = false
    let bypassParamKey: String? = "comp_bypass"
    let defaultBypassed = false

    let defaultParams: [String: Double] = [
        "comp_threshold": -12, "comp_ratio": 4, "comp_attack": 3,
        "comp_release": 0, "comp_makeup": 0, "comp_mix": 1.0
    ]

    // Typed params (atomic single-word stores on ARM64)
    private var threshold: Float = -12
    /// The threshold in dB (tests).
    var thresholdForTesting: Float { threshold }
    private var ratio: Float = 4
    private var attackMs: Float = 3
    private var releaseMs: Float = 0
    private var makeupDb: Float = 0
    private var mix: Float = 1.0

    // Internal state
    private var envelope: Float = 0
    private var slowEnvelope: Float = 0
    var gainReductionDb: Float = 0

    // Pre-allocated scratch buffers for the parallel-mix path.
    // Capacity 8192 covers any buffer size the callback will ever request.
    // Allocated once at init; the audio thread never resizes them.
    private var dryL: [Float]
    private var dryR: [Float]
    private static let scratchCapacity = 8192

    init() {
        dryL = [Float](repeating: 0, count: BusCompressor.scratchCapacity)
        dryR = [Float](repeating: 0, count: BusCompressor.scratchCapacity)
    }

    /// Clear detector state so a re-enabled compressor does not attenuate the
    /// first samples from a charged envelope (a charged envelope dips a quiet
    /// re-enable until it releases).  Covers: fast envelope, slow (auto-release)
    /// envelope.  gainReductionDb is a cosmetic meter -- zeroed for a clean
    /// readout but not signal-path-critical.  dryL/dryR scratch is overwritten
    /// before use each block, so it needs no clearing.  Param fields
    /// (threshold/ratio/...) are settings, untouched.
    func reset() {
        envelope = 0
        slowEnvelope = 0
        gainReductionDb = 0
    }

    func updateParams(_ params: [String: Double]) {
        // Keep-current-on-missing: only update a field when its key is present
        // in the dict.  Defaults live exclusively in the field initializers above.
        // A partial dict (e.g. only tape keys from setAnalogParams) must not
        // silently reset compressor fields to hard-coded constants.
        if let v = params["comp_threshold"] { threshold = Float(v) }
        if let v = params["comp_ratio"]     { ratio     = max(Float(v), 1) }
        if let v = params["comp_attack"]    { attackMs  = max(Float(v), 0.1) }
        if let v = params["comp_release"]   { releaseMs = Float(v) }
        // Clamp mix to 0...1 and makeup to 0...24 dB.
        if let v = params["comp_makeup"]    { makeupDb  = min(max(Float(v), 0), 24) }
        if let v = params["comp_mix"]       { mix       = min(max(Float(v), 0), 1) }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let threshold = self.threshold
        let ratio = self.ratio
        let attackMs = self.attackMs
        let releaseMs = self.releaseMs
        let makeupDb = self.makeupDb
        let mix = self.mix

        let sr = Float(sampleRate)
        // Fast attack time constant (short: 3 ms default).
        let attackCoeff = 1 - exp(-1 / (sr * attackMs / 1000))

        let autoRelease = releaseMs < 1
        let fastReleaseMs: Float = 50
        // slowReleaseMs scales with ratio so heavier compression holds longer.
        let slowReleaseMs: Float = 200 * ratio / 4
        // Slow attack: ~30x the fast attack time so the slow envelope
        // takes much longer to charge than the fast one.  After a burst
        // ends, the fast envelope releases at fastReleaseMs while the slow
        // one still holds, causing max(fast, slow) to track the slow state
        // -- genuinely program-dependent auto-release behavior.
        // Calibrated: 30x at 3 ms attack -> ~90 ms slow attack.
        let slowAttackMs: Float = attackMs * 30

        let releaseCoeff: Float
        let slowReleaseCoeff: Float
        let slowAttackCoeff: Float

        if autoRelease {
            releaseCoeff     = 1 - exp(-1 / (sr * fastReleaseMs / 1000))
            slowReleaseCoeff = 1 - exp(-1 / (sr * slowReleaseMs / 1000))
            slowAttackCoeff  = 1 - exp(-1 / (sr * slowAttackMs  / 1000))
        } else {
            releaseCoeff     = 1 - exp(-1 / (sr * releaseMs / 1000))
            slowReleaseCoeff = releaseCoeff
            slowAttackCoeff  = attackCoeff  // unused in manual mode
        }

        let makeupLinear = pow(10, makeupDb / 20)
        let dryMix = 1 - mix
        let wetMix = mix

        // Process input in chunks of at most scratchCapacity so that:
        //   (a) the pre-allocated dry scratch buffers never overflow, and
        //   (b) buffers longer than scratchCapacity (e.g. full-pattern export
        //       calls ~88 200 samples) are fully processed rather than truncated.
        // Envelope state (envelope, slowEnvelope) is instance state so it
        // carries across chunk boundaries automatically -- the result is
        // sample-exact regardless of chunk size.
        // In the RT path frameCount <= scratchCapacity so the loop runs once.
        var peakGR: Float = 0
        var offset = 0
        while offset < frameCount {
            let n = min(frameCount - offset, BusCompressor.scratchCapacity)

            // Copy dry slice into pre-allocated scratch buffers (no allocation).
            // Use pointer arithmetic into the arrays to avoid any temporary copy.
            if mix < 0.999 {
                left.withUnsafeBufferPointer  { p in vDSP_mmov(p.baseAddress! + offset, &dryL, vDSP_Length(n), 1, vDSP_Length(n), vDSP_Length(n)) }
                right.withUnsafeBufferPointer { p in vDSP_mmov(p.baseAddress! + offset, &dryR, vDSP_Length(n), 1, vDSP_Length(n), vDSP_Length(n)) }
            }

            for i in 0..<n {
                let sidechain = max(abs(left[offset + i]), abs(right[offset + i]))

                let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
                envelope += (sidechain - envelope) * coeff

                let dbGain: Float
                if autoRelease {
                    // Slow envelope uses its own slow attack so it charges
                    // much later than the fast envelope.  After a transient,
                    // the fast envelope releases quickly while the slow one
                    // stays up, making max(fast, slow) genuinely program-dependent.
                    let slowCoeff = sidechain > slowEnvelope ? slowAttackCoeff : slowReleaseCoeff
                    slowEnvelope += (sidechain - slowEnvelope) * slowCoeff
                    let effectiveEnv = max(envelope, slowEnvelope)
                    let dbInput = 20 * log10(max(effectiveEnv, 1e-6))
                    let dbOver = max(0, dbInput - threshold)
                    dbGain = dbOver * (1 - 1 / ratio)
                } else {
                    let dbInput = 20 * log10(max(envelope, 1e-6))
                    let dbOver = max(0, dbInput - threshold)
                    dbGain = dbOver * (1 - 1 / ratio)
                }

                let gain = pow(10, -dbGain / 20) * makeupLinear
                left[offset + i] *= gain
                right[offset + i] *= gain
                if dbGain > peakGR { peakGR = dbGain }
            }

            if mix < 0.999 {
                var wet = wetMix
                var dry = dryMix
                left.withUnsafeMutableBufferPointer { p in
                    let ptr = p.baseAddress! + offset
                    vDSP_vsmul(ptr,  1, &wet, ptr,  1, vDSP_Length(n))
                    vDSP_vsma(dryL, 1, &dry, ptr,  1, ptr,  1, vDSP_Length(n))
                }
                right.withUnsafeMutableBufferPointer { p in
                    let ptr = p.baseAddress! + offset
                    vDSP_vsmul(ptr, 1, &wet, ptr, 1, vDSP_Length(n))
                    vDSP_vsma(dryR, 1, &dry, ptr, 1, ptr, 1, vDSP_Length(n))
                }
            }

            offset += n
        }
        gainReductionDb = peakGR
    }
}
