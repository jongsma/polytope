import Foundation
import Accelerate
import GroovyDSP

class BusCompressor: MasterBusEffect {
    let name = "Compressor"
    var stageType: Int32 { Int32(GDSP_MASTER_COMPRESSOR) }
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

    // Chunk size of `process` (and, under the DEBUG legacy seam, of the
    // dry scratch buffers of the old vDSP parallel mix).
    private static let scratchCapacity = 8192

    #if DEBUG
    /// Latched at creation from `MasterLegacy.appleForTesting` (ruling 11):
    /// the NY mix runs the `vDSP_vsmul` + `vDSP_vsma` used before FX to C++
    /// item 4. Measuring seam only.
    private let legacyApple: Bool
    // The legacy mix's pre-allocated dry scratch (legacy compressors only).
    private var dryL: [Float]
    private var dryR: [Float]
    #endif

    init() {
        #if DEBUG
        legacyApple = MasterLegacy.appleForTesting
        dryL = [Float](repeating: 0, count: legacyApple ? BusCompressor.scratchCapacity : 0)
        dryR = [Float](repeating: 0, count: legacyApple ? BusCompressor.scratchCapacity : 0)
        #endif
    }

    /// Clear detector state so a re-enabled compressor does not attenuate the
    /// first samples from a charged envelope (a charged envelope dips a quiet
    /// re-enable until it releases).  Covers: fast envelope, slow (auto-release)
    /// envelope.  gainReductionDb is a cosmetic meter -- zeroed for a clean
    /// readout but not signal-path-critical.  Param fields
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
        // NY parallel mix (below 100%): out = dry * dryMix + (x * gain) *
        // wetMix, unfused, in the per-sample loop, written identically in
        // C++ (FX to C++ item 4, ruling 10; it replaced vDSP_vsmul +
        // vDSP_vsma, whose fused multiply-add C++ cannot match).
        let parallel = mix < 0.999
        #if DEBUG
        let legacy = legacyApple && parallel
        #else
        let legacy = false
        #endif
        let plainMix = parallel && !legacy

        // Process input in chunks of at most scratchCapacity (the legacy
        // seam's dry scratch must not overflow). Envelope state (envelope,
        // slowEnvelope) is instance state so it carries across chunk
        // boundaries automatically -- the result is sample-exact regardless
        // of chunk size. In the RT path frameCount <= scratchCapacity so the
        // loop runs once.
        var peakGR: Float = 0
        var offset = 0
        while offset < frameCount {
            let n = min(frameCount - offset, BusCompressor.scratchCapacity)

            #if DEBUG
            // Legacy seam: copy the dry slice into the scratch buffers.
            if legacy {
                left.withUnsafeBufferPointer  { p in vDSP_mmov(p.baseAddress! + offset, &dryL, vDSP_Length(n), 1, vDSP_Length(n), vDSP_Length(n)) }
                right.withUnsafeBufferPointer { p in vDSP_mmov(p.baseAddress! + offset, &dryR, vDSP_Length(n), 1, vDSP_Length(n), vDSP_Length(n)) }
            }
            #endif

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
                if plainMix {
                    let dl = left[offset + i]
                    let dr = right[offset + i]
                    let wl = (dl * gain) * wetMix
                    let wr = (dr * gain) * wetMix
                    left[offset + i] = dl * dryMix + wl
                    right[offset + i] = dr * dryMix + wr
                } else {
                    left[offset + i] *= gain
                    right[offset + i] *= gain
                }
                if dbGain > peakGR { peakGR = dbGain }
            }

            #if DEBUG
            if legacy {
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
            #endif

            offset += n
        }
        gainReductionDb = peakGR
    }
}
