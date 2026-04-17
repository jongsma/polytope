import Foundation
import Accelerate

class ConsoleBusAccumulation: MasterBusEffect {
    let name = "Console Bus"
    var bypass = false

    let defaultParams: [String: Double] = [
        "bus_slew": 0.97, "bus_channels": 32, "bus_drive": 1.06,
        "bus_asym": 0.08, "bus_density": 0.005,
        "bus_air_freq": 14000, "bus_air_gain": 1.5, "bus_mix": 1.0
    ]

    // Typed params
    private var slew: Float = 0.97
    private var channels: Int = 32
    private var drive: Float = 1.06
    private var asym: Float = 0.08
    private var density: Float = 0.005
    private var airFreq: Double = 14000
    private var airGain: Double = 1.5
    private var mix: Float = 1.0

    // Slew state per channel
    private var slewPrevL: Float = 0
    private var slewPrevR: Float = 0
    // Density feedback state per channel
    private var densityPrevL: Float = 0
    private var densityPrevR: Float = 0
    // Air shelf filters
    private var airL: BiquadFilter
    private var airR: BiquadFilter
    private var cachedAirFreq: Double = -1
    private var cachedAirGain: Double = -1
    private let sampleRate: Float

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        self.sampleRate = sr
        airL = BiquadFilter.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
        airR = BiquadFilter.highShelf(freq: 14000, gain_dB: 1.5, q: 0.707, sampleRate: sr)
    }

    func updateParams(_ params: [String: Double]) {
        slew     = Float(max(0.85, min(1.0, params["bus_slew"] ?? 0.97)))
        channels = max(8, min(64, Int(params["bus_channels"] ?? 32)))
        drive    = Float(max(1.0, min(1.3, params["bus_drive"] ?? 1.06)))
        asym     = Float(max(0.0, min(0.3, params["bus_asym"] ?? 0.08)))
        density  = Float(max(0.0, min(0.02, params["bus_density"] ?? 0.005)))
        airFreq  = params["bus_air_freq"] ?? 14000
        airGain  = params["bus_air_gain"] ?? 1.5
        mix      = Float(max(0.0, min(1.0, params["bus_mix"] ?? 1.0)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        if bypass { return }

        let slew = self.slew
        let channels = self.channels
        let drive = self.drive
        let asym = self.asym
        let density = self.density
        let airFreq = self.airFreq
        let airGain = self.airGain
        let mix = self.mix

        let sr = self.sampleRate

        // Effective slew rate scales with channel count
        let effectiveSlew = 1.0 - (1.0 - slew) * Float(channels) / 32.0

        // Rebuild air shelf when params change
        if airFreq != cachedAirFreq || airGain != cachedAirGain {
            cachedAirFreq = airFreq
            cachedAirGain = airGain
            airL = BiquadFilter.highShelf(freq: Float(airFreq), gain_dB: Float(airGain),
                                           q: 0.707, sampleRate: sr)
            airR = BiquadFilter.highShelf(freq: Float(airFreq), gain_dB: Float(airGain),
                                           q: 0.707, sampleRate: sr)
        }

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]

            // Slew limiter
            let deltaL = dryL - slewPrevL
            let deltaR = dryR - slewPrevR
            let limitedL = slewPrevL + max(-effectiveSlew, min(effectiveSlew, deltaL))
            let limitedR = slewPrevR + max(-effectiveSlew, min(effectiveSlew, deltaR))
            slewPrevL = limitedL
            slewPrevR = limitedR

            // Low-end density feedback (1-sample IIR)
            let denseL = limitedL + density * densityPrevL
            let denseR = limitedR + density * densityPrevR
            densityPrevL = denseL
            densityPrevR = denseR

            // Summing bus distortion (asymmetric soft sat)
            var satL = denseL * drive
            var satR = denseR * drive
            if satL >= 0 {
                satL = tanh(satL * (1 + asym))
            } else {
                satL = tanh(satL * (1 - asym))
            }
            if satR >= 0 {
                satR = tanh(satR * (1 + asym))
            } else {
                satR = tanh(satR * (1 - asym))
            }

            // Air shelf
            let airOutL = airL.processSample(satL)
            let airOutR = airR.processSample(satR)

            // Safety
            let cL = max(-0.99, min(0.99, airOutL))
            let cR = max(-0.99, min(0.99, airOutR))

            left[i] = dryL * (1 - mix) + cL * mix
            right[i] = dryR * (1 - mix) + cR * mix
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
