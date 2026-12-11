import Foundation
import Accelerate
import GroovyDSP

class BusLimiter: MasterBusEffect {
    let name = "Limiter"
    var stageType: Int32 { Int32(GDSP_MASTER_LIMITER) }
    var bypass = false
    let bypassParamKey: String? = nil   // safety ceiling -- never bypassed
    let defaultBypassed = false

    let defaultParams: [String: Double] = [
        "lim_ceiling": -0.3,
        "lim_drive": 0
    ]

    // --- Target params (set from UI thread) ---
    private var targetCeilingDb: Float = -0.3
    private var targetDriveDb: Float = 0

    // --- Smoothed working values (ramped per block inside process()) ---
    // A ~5 ms one-pole at 44100 Hz gives tau ~220 samples.
    // Calibrated: at 44100 Hz, exp(-1/(0.005*44100)) = exp(-1/220.5) ~= 0.99547.
    // Initialised to sentinels; snapped to target on first updateParams call so
    // that the limiter starts correctly without a ramp from an arbitrary default.
    private var currentCeilingDb: Float = Float.nan
    private var currentDriveDb: Float = Float.nan

    // --- Envelope state ---
    private var envelope: Float = 0
    var gainReductionDb: Float = 0

    /// Clear the limiter's signal-path state.  The limiter has no
    /// bypassParamKey (it is the never-bypassed safety ceiling), so this is
    /// reached only by an explicit chain-wide reset, not the un-bypass edge --
    /// but it conforms to the protocol so the chain can reset uniformly.
    ///
    /// Subtlety: "clean" for the ceiling/drive SMOOTHERS is NOT zero -- a zero
    /// ceiling/drive would ramp the gain up from -inf dB on re-enable.  The
    /// clean state is current == target (no ramp): snap the smoothers to their
    /// targets so process() begins at the correct operating point immediately.
    /// Only the envelope follower (true signal-path state) and the meter zero.
    func reset() {
        envelope = 0
        gainReductionDb = 0
        currentCeilingDb = targetCeilingDb   // snap-to-target, not zero
        currentDriveDb   = targetDriveDb     // (a zeroed ceiling would ramp up)
    }

    func updateParams(_ params: [String: Double]) {
        // Keep-current-on-missing: only update a target when its key is present.
        // Defaults live in the field initializers (targetCeilingDb = -0.3, etc.).
        // A partial dict from setDynamicsParams (e.g. only comp keys) must not
        // reset the ceiling that the user previously dialed in.
        if let v = params["lim_ceiling"] { targetCeilingDb = Float(v) }
        if let v = params["lim_drive"]   { targetDriveDb   = Float(v) }
        // Snap current values on first call (NaN sentinel) so process()
        // begins from the correct operating point immediately.
        if currentCeilingDb.isNaN { currentCeilingDb = targetCeilingDb }
        if currentDriveDb.isNaN   { currentDriveDb   = targetDriveDb   }
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let sr = Float(sampleRate)

        // One-pole smoothing coefficient for ~5 ms ramp.
        // Calibrated on 44100 Hz: tau = sr * 0.005 = 220.5 samples.
        let smoothCoeff: Float = 1 - exp(-1 / (sr * 0.005))

        // Snap to target on the first process() call if updateParams was
        // never called (NaN sentinel means "not yet initialised").
        if currentCeilingDb.isNaN { currentCeilingDb = targetCeilingDb }
        if currentDriveDb.isNaN   { currentDriveDb   = targetDriveDb   }

        let attackCoeff:  Float = 1 - exp(-1 / (sr * 0.0001))  // 0.1 ms attack
        let releaseCoeff: Float = 1 - exp(-1 / (sr * 0.050))   // 50 ms release
        let kneeWidth:  Float = 3.0
        let kneeHalf = kneeWidth / 2

        var peakGR: Float = 0
        // Linear forms hoisted out of the loop: recomputed only on the
        // samples where the smoothed dB values actually move, so the
        // converged path runs zero pow() calls per sample.
        var lastCeilingDb: Float = currentCeilingDb
        var lastDriveDb: Float = currentDriveDb
        var ceilingLinear: Float = pow(10, currentCeilingDb / 20)
        var driveLinear: Float = pow(10, currentDriveDb / 20)

        for i in 0..<frameCount {
            // Smooth ceiling and drive toward their targets.
            currentCeilingDb += (targetCeilingDb - currentCeilingDb) * smoothCoeff
            currentDriveDb   += (targetDriveDb   - currentDriveDb)   * smoothCoeff

            // Cheap snap when converged: skip pow() calls if stable.
            if abs(targetCeilingDb - currentCeilingDb) < 1e-4 && abs(targetDriveDb - currentDriveDb) < 1e-4 {
                currentCeilingDb = targetCeilingDb
                currentDriveDb = targetDriveDb
            }

            // Recompute linear forms only on samples where the dB moved.
            if currentCeilingDb != lastCeilingDb {
                lastCeilingDb = currentCeilingDb
                ceilingLinear = pow(10, currentCeilingDb / 20)
            }
            if currentDriveDb != lastDriveDb {
                lastDriveDb = currentDriveDb
                driveLinear = pow(10, currentDriveDb / 20)
            }

            let ceilingDb    = currentCeilingDb

            // Apply input drive.
            let drivenL = left[i]  * driveLinear
            let drivenR = right[i] * driveLinear

            // Finiteness-guarded sidechain: a single Inf/NaN sample
            // clamps to a large but finite value (8.0, +18 dBFS -- generous for any
            // real overload) so the envelope follower recovers within ~3 release
            // time constants (~150 ms) rather than being poisoned to NaN permanently.
            let raw: Float = max(abs(drivenL), abs(drivenR))
            let sidechain: Float = raw.isFinite ? min(raw, 8.0) : 8.0

            let coeff = sidechain > envelope ? attackCoeff : releaseCoeff
            envelope += (sidechain - envelope) * coeff

            let dbInput = 20 * log10(max(envelope, 1e-6))

            let gain: Float
            if dbInput < ceilingDb - kneeHalf {
                gain = 1.0
            } else if dbInput > ceilingDb + kneeHalf {
                gain = pow(10, (ceilingDb - dbInput) / 20)
            } else {
                let x = dbInput - (ceilingDb - kneeHalf)
                let dbReduction = (x * x) / (2 * kneeWidth)
                gain = pow(10, -dbReduction / 20)
            }

            if gain < 1.0 {
                let grDb = -20 * log10(gain)
                if grDb > peakGR { peakGR = grDb }
            }

            var outL = drivenL * gain
            var outR = drivenR * gain

            // Hard brickwall clamp: the smoothed envelope does the musical
            // work; this clamp catches the 1-6 sample attack-lag overshoot
            // that the envelope follower hasn't reacted to yet.  At these
            // durations (< 0.14 ms at 44100 Hz) the clamp is inaudible.
            outL = max(-ceilingLinear, min(ceilingLinear, outL))
            outR = max(-ceilingLinear, min(ceilingLinear, outR))

            left[i]  = outL
            right[i] = outR
        }
        gainReductionDb = peakGR
    }
}
