import Foundation
import Accelerate

class PlateReverb: ReverbEffect {
    let name = "Plate"

    // Dattorro-style: 4 input allpass + 2 tank loops
    private var inputAllpass: [CircularBuffer]
    private var tankL: CircularBuffer
    private var tankR: CircularBuffer
    private var tankApL: CircularBuffer
    private var tankApR: CircularBuffer

    // Tank state
    private var prevTankL: Float = 0
    private var prevTankR: Float = 0

    // Filters
    private var hpStateL: Float = 0
    private var hpStateR: Float = 0
    private var dampL: Float = 0
    private var dampR: Float = 0

    // Mod LFO
    private var modPhase: Float = 0
    private var cachedSize: Double = -1
    private var scaledInputLengths: [Int] = [0, 0, 0, 0]
    private var scaledTankLength: Int = 4000
    private var scaledTankApL: Int = 1800
    private var scaledTankApR: Int = 2656

    // Typed params
    private var size: Double = 1.0
    private var decayS: Double = 2.0
    private var damping: Float = 0.35
    private var diffusion: Float = 0.75
    private var mod: Float = 0.25
    private var lowCut: Double = 100
    private var mix: Float = 0.3

    init(sampleRate: Int) {
        let sr = Float(sampleRate)
        // Input allpasses: first 4 in plateAllpassLengths
        inputAllpass = (0..<4).map { i in
            CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[i]) * 2.0 * sr / 44100) + 8)
        }
        // Tank delay lines (longer)
        tankL = CircularBuffer(capacity: Int(Float(6000) * sr / 44100) + 8)
        tankR = CircularBuffer(capacity: Int(Float(6000) * sr / 44100) + 8)
        tankApL = CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[6]) * 2.0 * sr / 44100) + 8)
        tankApR = CircularBuffer(capacity: Int(Float(ReverbPrimes.plateAllpassLengths[7]) * 2.0 * sr / 44100) + 8)
    }

    func reset() {
        for i in 0..<4 { inputAllpass[i].clear() }
        tankL.clear(); tankR.clear()
        tankApL.clear(); tankApR.clear()
        prevTankL = 0; prevTankR = 0
        hpStateL = 0; hpStateR = 0
        dampL = 0; dampR = 0
        modPhase = 0
        cachedSize = -1
    }

    func updateParams(_ params: [String: Double]) {
        size      = max(0.3, min(2.0, params["rv_size"] ?? 1.0))
        decayS    = max(0.3, min(10.0, params["rv_decay"] ?? 2.0))
        damping   = max(0.0, min(1.0, Float(params["rv_damping"] ?? 0.35)))
        diffusion = max(0.0, min(1.0, Float(params["rv_diffusion"] ?? 0.75)))
        mod       = max(0.0, min(1.0, Float(params["rv_mod"] ?? 0.25)))
        lowCut    = max(20.0, min(500.0, params["rv_low_cut"] ?? 100))
        mix       = max(0.0, min(1.0, Float(params["rv_mix"] ?? 0.3)))
    }

    func process(left: inout [Float], right: inout [Float],
                 frameCount: Int, sampleRate: Int) {
        let size = self.size
        let decayS = self.decayS
        let damping = self.damping
        let diffusion = self.diffusion
        let mod = self.mod
        let lowCut = self.lowCut
        let mix = self.mix

        let sr = Float(sampleRate)

        if size != cachedSize {
            cachedSize = size
            for i in 0..<4 {
                scaledInputLengths[i] = min(inputAllpass[i].capacity - 1,
                    Int(Float(ReverbPrimes.plateAllpassLengths[i]) * Float(size) * sr / 44100))
            }
            scaledTankLength = min(tankL.capacity - 1, Int(Float(4000) * Float(size) * sr / 44100))
            scaledTankApL = min(tankApL.capacity - 1,
                Int(Float(ReverbPrimes.plateAllpassLengths[6]) * Float(size) * sr / 44100))
            scaledTankApR = min(tankApR.capacity - 1,
                Int(Float(ReverbPrimes.plateAllpassLengths[7]) * Float(size) * sr / 44100))
        }

        // Tank feedback from RT60
        let tankDelayS = Float(scaledTankLength) / sr
        let tankFb = exp(-6.908 * tankDelayS / Float(decayS))

        let apGain = diffusion * 0.625
        let dampCoeff = 0.05 + damping * 0.7
        let hpCoeff = 1 - exp(-2 * Float.pi * Float(lowCut) / sr)
        let modInc: Float = 0.8 / sr
        let modDepth = mod * 8

        for i in 0..<frameCount {
            let dryL = left[i]
            let dryR = right[i]
            let monoIn = (dryL + dryR) * 0.5

            modPhase += modInc
            if modPhase >= 1 { modPhase -= 1 }
            let modOffset = Int(sin(2 * Float.pi * modPhase) * modDepth)

            // 4-stage input diffusion
            var sig = monoIn
            for a in 0..<4 {
                let delayed = inputAllpass[a].read(offset: scaledInputLengths[a])
                let apIn = sig + delayed * apGain
                inputAllpass[a].write(apIn)
                sig = delayed - apIn * apGain
            }

            // Tank: two cross-coupled loops
            let tankInL = sig + prevTankR * tankFb
            let tankInR = sig + prevTankL * tankFb

            // Read tank lines with modulation
            let tankDelayedL = tankL.read(offset: max(1, scaledTankLength + modOffset))
            let tankDelayedR = tankR.read(offset: max(1, scaledTankLength - modOffset))
            tankL.write(tankInL)
            tankR.write(tankInR)

            // Damping LP on tank output
            dampL += dampCoeff * (tankDelayedL - dampL)
            dampR += dampCoeff * (tankDelayedR - dampR)

            // Tank allpass for extra diffusion
            let tankApOutL = tankApL.read(offset: scaledTankApL)
            let tankApInL = dampL + tankApOutL * apGain
            tankApL.write(tankApInL)
            let afterApL = tankApOutL - tankApInL * apGain

            let tankApOutR = tankApR.read(offset: scaledTankApR)
            let tankApInR = dampR + tankApOutR * apGain
            tankApR.write(tankApInR)
            let afterApR = tankApOutR - tankApInR * apGain

            prevTankL = afterApL
            prevTankR = afterApR

            // Multi-tap output
            let wetL = afterApL + tankR.read(offset: scaledTankLength / 3) * 0.5
            let wetR = afterApR + tankL.read(offset: scaledTankLength / 3) * 0.5

            // High-pass
            hpStateL += hpCoeff * (wetL - hpStateL)
            hpStateR += hpCoeff * (wetR - hpStateR)
            let outL = wetL - hpStateL
            let outR = wetR - hpStateR

            left[i] = dryL * (1 - mix) + outL * mix
            right[i] = dryR * (1 - mix) + outR * mix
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
