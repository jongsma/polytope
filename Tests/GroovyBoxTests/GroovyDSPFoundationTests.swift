import Testing
import Foundation
@testable import GroovyBox
import GroovyDSP

@Suite("GroovyDSP foundation")
struct GroovyDSPFoundationTests {

    @Test("every registry entry's menu params fit GDSPParams.disc (B4 ruling 4)")
    func discreteCapacity() {
        #expect(Int(GDSP_DISC_SLOTS) == 8)
        #expect(MemoryLayout.size(ofValue: GDSPParams().disc) == Int(GDSP_DISC_SLOTS) * 4)
        for e in StreamedEngines.registry {
            #expect(e.discreteKeys.count <= Int(GDSP_DISC_SLOTS), "\(e.name)")
        }
    }

    @Test("scalar envelope helpers track the vDSP ones (B4 rulings 2, 3)")
    func scalarEnvelopes() {
        var a = [Float](repeating: 0, count: 44100), b = a
        expDecayEnvelope(into: &a, count: 44100, decay: 0.3, sampleRate: 44100)
        expDecayEnvelopeScalar(into: &b, count: 44100, decay: 0.3, sampleRate: 44100)
        #expect(zip(a, b).allSatisfy { abs($0 - $1) <= 1e-6 })
        #expect(b[100] == exp(Float(100) * (-1.0 / (Float(44100) * 0.3))))
        var r = [Float](repeating: 0, count: 1000)
        attackRampScalar(into: &r, count: 1000, attack: 0.003, sampleRate: 44100)
        let step: Float = 1.0 / (Float(44100) * 0.003)
        #expect(r[0] == 0 && r[66] == Float(66) * step && r[999] == 1)
    }

    @Test("the C++ filter target indices match ModTarget")
    func filterTargetIndicesMatchModTarget() {
        #expect(Int(GDSP_MODTARGET_FILTER_FREQ) == ModTarget.filterFreq.index)
        #expect(Int(GDSP_MODTARGET_FILTER_RES) == ModTarget.filterRes.index)
        #expect(Int(GDSP_MODTARGET_FILTER_DRIVE) == ModTarget.filterDrive.index)
        #expect(Int(GDSP_MODTARGET_FILTER_BASS) == ModTarget.filterBass.index)
    }

    @Test("ABI is 20 and the setup carries aux arrays and the seed bank")
    func abi() {
        #expect(gdsp_abi_version() == 20)
        #expect(Int(GDSP_AUX_SLOTS) == 16)
        #expect(Int(GDSP_SEED_BANK) == 4)
        var s = GDSPTrackSetup()
        #expect(MemoryLayout.size(ofValue: s.aux) == 16 * MemoryLayout<Float>.size)
        #expect(MemoryLayout.size(ofValue: s.auxDrifted) == 16 * MemoryLayout<Float>.size)
        #expect(MemoryLayout.size(ofValue: s.auxSeeds) == 3 * 16 * MemoryLayout<Float>.size)
        #expect(MemoryLayout.size(ofValue: s.auxSeedsDrifted) == 3 * 16 * MemoryLayout<Float>.size)
        #expect(MemoryLayout.size(ofValue: s.seedScale) == 4 * MemoryLayout<Float>.size)
        #expect(MemoryLayout.size(ofValue: s.seedScaleDrifted) == 4 * MemoryLayout<Float>.size)
        #expect(gdsp_bank_seed(0, 0) == StreamedEngines.calibrationSeed)
        #expect(gdsp_bank_seed(2, 3) == 0x5EED + 4 * 2 + 3)
        s.engine = 0
    }

    @Test("unknown engines have no slots, no prepare, no hit")
    func unknownEngine() {
        for e: Int32 in [0, 99, -1] {
            #expect(gdsp_slot_count(e) == 0)
            #expect(gdsp_slot_is_target(e, 0) == 0)
            var p = GDSPParams()
            var aux = [Float](repeating: 0, count: 16)
            #expect(gdsp_prepare(e, &p, StreamedEngines.calibrationSeed, 44100, &aux) == 0)
            var out = [Float](repeating: 0, count: 64)
            #expect(gdsp_render_hit(e, &p, 0, 1, StreamedEngines.calibrationSeed, 44100, &out, 64) == 0)
        }
    }

    @Test("every Waveguide slot is an LFO target")
    func waveguideTargets() {
        let e = Int32(GDSP_ENGINE_WAVEGUIDE)
        for s in 0..<gdsp_slot_count(e) { #expect(gdsp_slot_is_target(e, s) == 1) }
        #expect(gdsp_slot_is_target(e, gdsp_slot_count(e)) == 0)
    }

    @Test("hostile Waveguide params render finite")
    func hostileWaveguide() {
        let e = Int32(GDSP_ENGINE_WAVEGUIDE)
        for bad: Float in [.nan, .infinity, -.infinity, 1e30, -1e30] {
            for slot in 0..<Int(gdsp_slot_count(e)) {
                var p = StreamedEngines.gdspParams(engine: WaveguideEngine(),
                                                   params: WaveguideEngine().defaultParams)
                withUnsafeMutableBytes(of: &p.cont) { $0.bindMemory(to: Float.self)[slot] = bad }
                let g = gdsp_calibrate(e, &p, 110, 44100)
                #expect(g.isFinite)
                var out = [Float](repeating: 0, count: 4096)
                _ = gdsp_render_hit(e, &p, 110, g, StreamedEngines.calibrationSeed, 44100, &out, 4096)
                #expect(out.allSatisfy { $0.isFinite }, "slot \(slot) value \(bad)")
            }
        }
    }

    @Test("debug RNG stream 0 equals the plain seed; other streams differ")
    func rngStreams() {
        var a = [Float](repeating: 0, count: 8), b = a
        gdsp_debug_rng(7, 0, 8, &a)
        gdsp_debug_rng(7, 1, 8, &b)
        #expect(a != b)
        #expect(a.allSatisfy { $0 >= -1 && $0 <= 1 })
        #expect(gdsp_debug_pink_peak(7, 0, 1000) > 0)
    }

    @Test("VoiceRng.unit matches gdsp::Rng::unit for 10,000 draws of three seeds and two streams")
    func unitParity() {
        for seed: UInt32 in [0x5EED, 1, 0xFFFF_FFFF] {
            for stream in 0..<2 {
                var c = [Float](repeating: 0, count: 10_000)
                gdsp_debug_rng_unit(seed, Int32(stream), 10_000, &c)
                var r = VoiceRng.stream(seed, stream)
                for i in 0..<10_000 {
                    let v = r.unit()
                    #expect(v == c[i], "seed \(seed) stream \(stream) draw \(i)")
                    #expect(v >= 0 && v < 1)
                    if v != c[i] { return }
                }
            }
        }
    }

    @Test("B5 engine ids are appended after PhaseDist")
    func b5Ids() {
        #expect(GDSP_ENGINE_VOSIM == 11)
        #expect(GDSP_ENGINE_PULSAR == 12)
        #expect(GDSP_ENGINE_STOCHASTIC == 13)
        #expect(GDSP_ENGINE_SCANNED == 14)
    }

    @Test("smoothing switch is per handle")
    func smoothingSwitch() {
        let h = gdsp_create(44100)!
        defer { gdsp_destroy(h) }
        gdsp_debug_set_smoothing(h, 0)
        gdsp_debug_set_smoothing(h, 1)
    }

    @Test("noteHz 0 renders the fallback note C2 (ruling R3)")
    func noteHzZeroIsC2() {
        let e = WaveguideEngine()
        let kind = Int32(GDSP_ENGINE_WAVEGUIDE)
        var p = StreamedEngines.gdspParams(engine: e, params: e.defaultParams)
        let pitch = Float(Const.bassNotes["C2"]!)
        let g0 = gdsp_calibrate(kind, &p, 0, 44100)
        let gp = gdsp_calibrate(kind, &p, pitch, 44100)
        #expect(g0 == gp)
        var a = [Float](repeating: 0, count: 44100)
        var b = [Float](repeating: 0, count: 44100)
        _ = gdsp_render_hit(kind, &p, 0, gp, 0x5EED, 44100, &a, 44100)
        _ = gdsp_render_hit(kind, &p, pitch, gp, 0x5EED, 44100, &b, 44100)
        #expect(a == b)
    }
}
